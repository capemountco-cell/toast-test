import Foundation

/// Entities replicated to the backend. Each is stored as a versioned JSON document.
public enum SyncEntity: String, Codable, CaseIterable, Sendable {
    case order, menu, settings, employee, drawerShift, trainingResult, trainingScenario, auditEvent
}

/// A versioned record moving between the device and the backend.
public struct SyncRecord: Hashable, Codable, Sendable {
    public var entity: SyncEntity
    public var recordId: String
    public var version: Int
    public var updatedAt: Date
    public var deleted: Bool
    public var deviceId: String
    public var payload: Data

    public init(entity: SyncEntity, recordId: String, version: Int, updatedAt: Date, deleted: Bool = false, deviceId: String, payload: Data) {
        self.entity = entity; self.recordId = recordId; self.version = version; self.updatedAt = updatedAt
        self.deleted = deleted; self.deviceId = deviceId; self.payload = payload
    }

    /// Milliseconds since 1970, rounded the same way as the wire format so ids survive a server round trip.
    public var updatedAtMilliseconds: Int64 { Int64((updatedAt.timeIntervalSince1970 * 1000).rounded()) }

    /// Stable idempotency key: the same change pushed twice is applied once.
    public var operationId: String {
        TTSHA256.hex("\(entity.rawValue)|\(recordId)|\(version)|\(deviceId)|\(updatedAtMilliseconds)")
    }
}

public enum SyncResolver {
    public enum Decision: Equatable, Sendable { case keepLocal, takeRemote, same }

    /// Higher version wins; ties break on later updatedAt, then device id (deterministic on every device).
    /// Append-only entities (audit, training results) never conflict because ids are unique.
    public static func resolve(local: SyncRecord?, remote: SyncRecord) -> Decision {
        guard let local else { return .takeRemote }
        if local.version != remote.version { return remote.version > local.version ? .takeRemote : .keepLocal }
        if local.updatedAt != remote.updatedAt { return remote.updatedAt > local.updatedAt ? .takeRemote : .keepLocal }
        if local.payload == remote.payload { return .same }
        return remote.deviceId > local.deviceId ? .takeRemote : .keepLocal
    }
}

/// Pending outbound changes. Coalesces multiple edits to the same record and de-duplicates by operation id.
public struct SyncOutbox: Codable, Sendable, Equatable {
    public private(set) var pending: [SyncRecord] = []
    public private(set) var attempts: [String: Int] = [:]
    public private(set) var nextAttemptAt: [String: Date] = [:]

    public init() {}

    public static func key(_ r: SyncRecord) -> String { r.entity.rawValue + ":" + r.recordId }

    public mutating func enqueue(_ record: SyncRecord) {
        if let idx = pending.firstIndex(where: { Self.key($0) == Self.key(record) }) {
            if record.version >= pending[idx].version { pending[idx] = record }
        } else {
            pending.append(record)
        }
    }

    /// Records due for upload, oldest first.
    public func due(at now: Date, limit: Int = 100) -> [SyncRecord] {
        Array(pending.filter { (nextAttemptAt[Self.key($0)] ?? .distantPast) <= now }.prefix(limit))
    }

    /// Server acknowledged these operation ids (applied now or previously): drop them.
    public mutating func acknowledge(operationIds: Set<String>) {
        let acked = pending.filter { operationIds.contains($0.operationId) }
        for r in acked { attempts[Self.key(r)] = nil; nextAttemptAt[Self.key(r)] = nil }
        pending.removeAll { operationIds.contains($0.operationId) }
    }

    /// Exponential backoff: 5s, 10s, 20s … capped at 15 minutes.
    public mutating func markFailed(_ records: [SyncRecord], at now: Date) {
        for r in records {
            let k = Self.key(r)
            let n = (attempts[k] ?? 0) + 1
            attempts[k] = n
            let delay = min(900.0, 5.0 * pow(2.0, Double(min(n - 1, 10))))
            nextAttemptAt[k] = now.addingTimeInterval(delay)
        }
    }

    public var isEmpty: Bool { pending.isEmpty }
    public var count: Int { pending.count }
}
