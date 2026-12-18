import Foundation
import Observation
import POSCore

/// Local-only time clock for training. Punches stay on this device (UserDefaults);
/// each punch is also written to the audit log so managers can review it.
@MainActor
@Observable
final class Timeclock {
    enum Status: String, Codable { case out, clockedIn, onBreak }

    struct Punch: Codable, Hashable {
        var job: String
        var clockedInAt: Date
        var breakStartedAt: Date?
        var breakMinutes: Double
    }

    static let shared = Timeclock()
    static let jobs = ["Server", "Bartender", "Cashier", "Host", "Barista"]

    private let key = "timeclock.punches"
    private(set) var punches: [String: Punch] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let p = try? JSONDecoder().decode([String: Punch].self, from: data) { punches = p }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(punches) { UserDefaults.standard.set(data, forKey: key) }
    }

    func status(_ e: Employee) -> Status {
        guard let p = punches[e.id] else { return .out }
        return p.breakStartedAt == nil ? .clockedIn : .onBreak
    }

    func punch(_ e: Employee) -> Punch? { punches[e.id] }

    func clockIn(_ e: Employee, job: String, store: POSStore) {
        punches[e.id] = Punch(job: job, clockedInAt: Date(), breakStartedAt: nil, breakMinutes: 0)
        persist()
        store.audit(.login, detail: "\(e.name) clocked in as \(job)", actorName: e.name)
    }

    func startBreak(_ e: Employee, store: POSStore) {
        guard var p = punches[e.id], p.breakStartedAt == nil else { return }
        p.breakStartedAt = Date(); punches[e.id] = p; persist()
        store.audit(.login, detail: "\(e.name) started a break", actorName: e.name)
    }

    func endBreak(_ e: Employee, store: POSStore) {
        guard var p = punches[e.id], let start = p.breakStartedAt else { return }
        p.breakMinutes += Date().timeIntervalSince(start) / 60
        p.breakStartedAt = nil; punches[e.id] = p; persist()
        store.audit(.login, detail: "\(e.name) ended a break", actorName: e.name)
    }

    func clockOut(_ e: Employee, store: POSStore) {
        guard let p = punches[e.id] else { return }
        let hours = max(0, Date().timeIntervalSince(p.clockedInAt) / 3600 - p.breakMinutes / 60)
        punches[e.id] = nil; persist()
        store.audit(.login, detail: "\(e.name) clocked out (\(String(format: "%.2f", hours)) h)", actorName: e.name)
    }

    /// Used by UI-test resets.
    func reset() { punches = [:]; persist() }
}
