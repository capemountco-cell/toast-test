import Foundation
import Network
import Observation
import BackgroundTasks
import POSCore

/// Offline-first sync: the device is always the source for its own writes; the outbox is pushed
/// idempotently (operation ids) and remote changes are pulled by server sequence and merged by `SyncResolver`.
@MainActor
@Observable
final class SyncService {
    static let shared = SyncService()
    static let backgroundTaskId = "com.toasttest.trainer.sync"

    enum Status: Equatable { case disabled, idle, syncing, offline, error(String) }

    struct Business: Identifiable, Hashable { var id: String; var name: String; var role: String }

    private(set) var status: Status = .disabled
    private(set) var isOnline = true
    private(set) var lastSyncedAt: Date?
    private(set) var signedInEmail: String?
    private(set) var businesses: [Business] = []
    var businessId: String? {
        didSet { UserDefaults.standard.set(businessId, forKey: "toasttest.businessId") }
    }

    @ObservationIgnored private let client: SupabaseClient
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored weak var store: POSStore?

    init(client: SupabaseClient = .shared) {
        self.client = client
        businessId = UserDefaults.standard.string(forKey: "toasttest.businessId")
    }

    func attach(_ store: POSStore) {
        self.store = store
        Task { await refreshSessionState() }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if !online, self.status != .disabled { self.status = .offline }
                if online && wasOffline { await self.syncNow() }
            }
        }
        m.start(queue: DispatchQueue(label: "toasttest.netmonitor"))
        monitor = m
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor [weak self] in await self?.syncNow() }
        }
    }

    private var cursorKey: String { "toasttest.cursor.\(businessId ?? "none")" }

    func refreshSessionState() async {
        let session = await client.currentSession
        signedInEmail = session?.email
        let configured = await client.isConfigured
        status = (session == nil || !configured) ? .disabled : (isOnline ? .idle : .offline)
        if session != nil { try? await loadBusinesses() }
    }

    func signIn(email: String, password: String) async throws {
        _ = try await client.signIn(email: email, password: password)
        await refreshSessionState()
    }

    /// Returns false when the account must confirm its email before signing in.
    func signUp(email: String, password: String) async throws -> Bool {
        let s = try await client.signUp(email: email, password: password)
        await refreshSessionState()
        return s != nil
    }

    func signOut() async {
        await client.signOut()
        businesses = []
        businessId = nil
        await refreshSessionState()
    }

    func loadBusinesses() async throws {
        let raw = try await client.rpc("toast_test_my_businesses", [:])
        let rows = raw as? [[String: Any]] ?? []
        businesses = rows.compactMap { r in
            guard let id = r["id"] as? String, let name = r["name"] as? String else { return nil }
            return Business(id: id, name: name, role: r["role"] as? String ?? "member")
        }
        if businessId == nil || !businesses.contains(where: { $0.id == businessId }) { businessId = businesses.first?.id }
    }

    func createBusiness(name: String) async throws {
        let raw = try await client.rpc("toast_test_create_business", ["p_name": name])
        try await loadBusinesses()
        if let id = raw as? String { businessId = id }
    }

    func addMember(email: String, role: String) async throws {
        guard let businessId else { throw BackendError.notSignedIn }
        _ = try await client.rpc("toast_test_add_member", ["p_business": businessId, "p_email": email, "p_role": role])
    }

    // MARK: Sync

    static func wire(_ r: SyncRecord) -> [String: Any] {
        [
            "entity": r.entity.rawValue, "record_id": r.recordId, "version": r.version,
            "updated_at_ms": Int64((r.updatedAt.timeIntervalSince1970 * 1000).rounded()),
            "deleted": r.deleted, "device_id": r.deviceId, "op_id": r.operationId,
            "payload": (try? JSONSerialization.jsonObject(with: r.payload, options: [.fragmentsAllowed])) ?? NSNull()
        ]
    }

    static func unwire(_ d: [String: Any]) -> SyncRecord? {
        guard let e = (d["entity"] as? String).flatMap(SyncEntity.init(rawValue:)), let id = d["record_id"] as? String,
              let v = (d["version"] as? NSNumber)?.intValue, let ms = (d["updated_at_ms"] as? NSNumber)?.int64Value else { return nil }
        let payloadObj = d["payload"] ?? NSNull()
        guard let payload = try? JSONSerialization.data(withJSONObject: payloadObj, options: [.fragmentsAllowed]) else { return nil }
        return SyncRecord(entity: e, recordId: id, version: v, updatedAt: Date(timeIntervalSince1970: TimeInterval(ms) / 1000),
                          deleted: d["deleted"] as? Bool ?? false, deviceId: d["device_id"] as? String ?? "", payload: payload)
    }

    @discardableResult
    func syncNow() async -> Bool {
        guard status != .syncing, let store, let businessId else { return false }
        guard await client.currentSession != nil else { status = .disabled; return false }
        guard isOnline else { status = .offline; return false }
        status = .syncing
        do {
            // Push
            var due = store.outbox.due(at: Date(), limit: 50)
            while !due.isEmpty {
                let batch = due
                do {
                    let raw = try await client.rpc("toast_test_push", ["p_business": businessId, "p_records": batch.map(Self.wire)])
                    let acked = Set((raw as? [String: Any])?["acknowledged"] as? [String] ?? [])
                    store.markSynced(operationIds: acked)
                    if acked.isEmpty { break }
                } catch {
                    store.markSyncFailed(batch)
                    throw error
                }
                due = store.outbox.due(at: Date(), limit: 50)
            }
            // Pull
            var cursor = Int64(UserDefaults.standard.integer(forKey: cursorKey))
            var changed = false
            while true {
                let raw = try await client.rpc("toast_test_pull", ["p_business": businessId, "p_since": cursor, "p_limit": 500])
                guard let obj = raw as? [String: Any] else { throw BackendError.decoding }
                let records = (obj["records"] as? [[String: Any]] ?? []).compactMap(Self.unwire)
                for r in records where store.applyRemote(r) { changed = true }
                cursor = (obj["cursor"] as? NSNumber)?.int64Value ?? cursor
                UserDefaults.standard.set(Int(cursor), forKey: cursorKey)
                if (obj["has_more"] as? Bool) != true { break }
            }
            if changed { store.finishRemoteApply() }
            lastSyncedAt = Date()
            status = .idle
            return true
        } catch BackendError.offline {
            status = .offline
        } catch {
            status = .error(error.localizedDescription)
        }
        return false
    }

    /// Resets the pull cursor so the next sync re-downloads everything (used after training resets on another device).
    func resetCursor() { UserDefaults.standard.removeObject(forKey: cursorKey) }

    // MARK: Background refresh

    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundTaskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            scheduleBackgroundRefresh()
            let work = Task { @MainActor in
                let ok = await SyncService.shared.syncNow()
                task.setTaskCompleted(success: ok)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: backgroundTaskId)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    // MARK: Toast menu import (read-only, via backend function)

    func fetchToastMenu(restaurantGuid: String) async throws -> (MenuConfig, ToastMenuImport.Summary) {
        guard let businessId else { throw BackendError.notSignedIn }
        let data = try await client.function("toast-test-toast-menu", ["business_id": businessId, "restaurant_guid": restaurantGuid])
        return ToastMenuImport.convert(try ToastMenuImport.decode(data))
    }
}
