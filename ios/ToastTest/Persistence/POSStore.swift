import Foundation
import SwiftData
import Observation
import POSCore

/// The single source of truth for the UI. Reads/writes SwiftData, records audit events, and queues sync.
@MainActor
@Observable
final class POSStore {
    let context: ModelContext
    let deviceId: String

    private(set) var menu: MenuConfig = MenuConfig()
    private(set) var settings = BusinessSettings()
    private(set) var employees: [Employee] = []
    private(set) var shifts: [DrawerShift] = []
    private(set) var scenarios: [TrainingScenario] = []
    private(set) var trainingResults: [TrainingResult] = []
    private(set) var auditEvents: [AuditEvent] = []
    private(set) var printers: [PrinterConfig] = []
    private(set) var openOrders: [Order] = []
    private(set) var outbox = SyncOutbox()
    /// Bumped on every order write so history views refresh.
    private(set) var ordersRevision = 0

    var currentEmployee: Employee?
    var guided: GuidedSession?
    var lastTrainingResult: TrainingResult?
    var message: ToastMessage?

    struct GuidedSession: Equatable {
        var scenario: TrainingScenario
        var startedAt: Date
        var orderId: String?
        var incorrectTaps: Int = 0
    }

    init(container: ModelContainer, deviceId: String? = nil, seedIfEmpty: Bool = true) {
        context = ModelContext(container)
        context.autosaveEnabled = false
        if let deviceId {
            self.deviceId = deviceId
        } else if let existing = UserDefaults.standard.string(forKey: "toasttest.deviceId") {
            self.deviceId = existing
        } else {
            let id = UUID().uuidString
            UserDefaults.standard.set(id, forKey: "toasttest.deviceId")
            self.deviceId = id
        }
        load()
        if seedIfEmpty && employees.isEmpty { seedDemo() }
    }

    // MARK: Loading

    private func documents(_ entity: String) -> [StoredDocument] {
        let d = FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.entityName == entity && !$0.isTombstone })
        return (try? context.fetch(d)) ?? []
    }

    private func decodeAll<T: Decodable>(_ entity: String, as: T.Type) -> [T] {
        documents(entity).compactMap { try? Persistence.decoder.decode(T.self, from: $0.payload) }
    }

    func load() {
        menu = decodeAll(SyncEntity.menu.rawValue, as: MenuConfig.self).first ?? MenuConfig()
        settings = decodeAll(SyncEntity.settings.rawValue, as: BusinessSettings.self).first ?? BusinessSettings()
        employees = decodeAll(SyncEntity.employee.rawValue, as: Employee.self).sorted { $0.name < $1.name }
        shifts = decodeAll(SyncEntity.drawerShift.rawValue, as: DrawerShift.self).sorted { $0.openedAt > $1.openedAt }
        scenarios = decodeAll(SyncEntity.trainingScenario.rawValue, as: TrainingScenario.self).sorted { ($0.isBuiltIn ? 0 : 1, $0.title) < ($1.isBuiltIn ? 0 : 1, $1.title) }
        trainingResults = decodeAll(SyncEntity.trainingResult.rawValue, as: TrainingResult.self).sorted { $0.completedAt > $1.completedAt }
        auditEvents = decodeAll(SyncEntity.auditEvent.rawValue, as: AuditEvent.self).sorted { $0.createdAt > $1.createdAt }
        printers = decodeAll("printer", as: PrinterConfig.self).sorted { $0.name < $1.name }
        outbox = decodeAll("outbox", as: SyncOutbox.self).first ?? SyncOutbox()
        reloadOpenOrders()
    }

    func reloadOpenOrders() {
        let open = OrderStatus.open.rawValue
        let d = FetchDescriptor<StoredOrder>(predicate: #Predicate { $0.status == open }, sortBy: [SortDescriptor(\.createdAt)])
        openOrders = ((try? context.fetch(d)) ?? []).compactMap { try? Persistence.decoder.decode(Order.self, from: $0.payload) }
        ordersRevision += 1
    }

    /// Seeds the editable demo menu, sample staff, settings, and built-in training scenarios.
    func seedDemo() {
        let m = DemoData.menu
        writeDocument(.menu, id: "menu", value: m)
        writeDocument(.settings, id: "settings", value: BusinessSettings())
        for e in DemoData.employees() { writeDocument(.employee, id: e.id, value: e) }
        for s in DemoData.scenarios(for: m) { writeDocument(.trainingScenario, id: s.id, value: s) }
        commit()
        load()
    }

    // MARK: Writing

    private func existingDocument(entity: String, id: String) -> StoredDocument? {
        let key = entity + ":" + id
        var d = FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    @discardableResult
    private func writeDocument<T: Encodable>(_ entity: SyncEntity, id: String, value: T, deleted: Bool = false, sync: Bool = true) -> StoredDocument? {
        writeRaw(entity: entity.rawValue, id: id, value: value, deleted: deleted, syncEntity: sync ? entity : nil)
    }

    @discardableResult
    private func writeRaw<T: Encodable>(entity: String, id: String, value: T, deleted: Bool = false, syncEntity: SyncEntity?) -> StoredDocument? {
        guard let data = try? Persistence.encoder.encode(value) else { return nil }
        let now = Date()
        let doc: StoredDocument
        if let existing = existingDocument(entity: entity, id: id) {
            existing.version += 1
            existing.updatedAt = now
            existing.payload = data
            existing.isTombstone = deleted
            doc = existing
        } else {
            doc = StoredDocument(entity: entity, recordId: id, updatedAt: now, deleted: deleted, payload: data)
            context.insert(doc)
        }
        if let syncEntity {
            outbox.enqueue(SyncRecord(entity: syncEntity, recordId: id, version: doc.version, updatedAt: now, deleted: deleted, deviceId: deviceId, payload: data))
            persistOutbox()
        }
        return doc
    }

    private func persistOutbox() {
        writeRaw(entity: "outbox", id: "main", value: outbox, syncEntity: nil)
    }

    func commit() {
        do { try context.save() } catch { message = ToastMessage(text: "Save failed: \(error.localizedDescription)", style: .error) }
    }

    // MARK: Orders

    func newOrder(dining: DiningOption = .dineIn) -> Order {
        let emp = currentEmployee ?? employees.first!
        let n = settings.takeOrderNumber()
        writeDocument(.settings, id: "settings", value: settings)
        var o = Order(number: n, diningOption: dining, employeeId: emp.id, employeeName: emp.name,
                      taxRate: settings.taxRate, taxInclusive: settings.taxInclusive, deviceId: deviceId)
        if let g = guided, g.orderId == nil {
            o.trainingSessionId = g.scenario.id
            o.customerName = g.scenario.customerName
            guided?.orderId = o.id
        }
        return o
    }

    func save(_ order: Order, sync: Bool = true) {
        guard let data = try? Persistence.encoder.encode(order) else { return }
        let id = order.id
        var d = FetchDescriptor<StoredOrder>(predicate: #Predicate { $0.orderId == id })
        d.fetchLimit = 1
        if let existing = try? context.fetch(d).first {
            existing.update(from: order, payload: data)
        } else {
            context.insert(StoredOrder(order: order, payload: data))
        }
        if sync {
            outbox.enqueue(SyncRecord(entity: .order, recordId: order.id, version: order.version, updatedAt: order.updatedAt, deviceId: deviceId, payload: data))
            persistOutbox()
        }
        commit()
        if let idx = openOrders.firstIndex(where: { $0.id == order.id }) {
            if order.status == .open { openOrders[idx] = order } else { openOrders.remove(at: idx) }
        } else if order.status == .open {
            openOrders.append(order)
        }
        ordersRevision += 1
    }

    func order(id: String) -> Order? {
        var d = FetchDescriptor<StoredOrder>(predicate: #Predicate { $0.orderId == id })
        d.fetchLimit = 1
        return (try? context.fetch(d).first).flatMap { try? Persistence.decoder.decode(Order.self, from: $0.payload) }
    }

    struct OrderQuery {
        var status: String? // "open", "closed", "voided", "refunded"
        var search: String = ""
        var from: Date?
        var to: Date?
        var paymentMethod: String?
    }

    func orders(matching q: OrderQuery) -> [Order] {
        var d = FetchDescriptor<StoredOrder>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        if let from = q.from, let to = q.to {
            d.predicate = #Predicate { $0.createdAt >= from && $0.createdAt < to }
        }
        let rows = (try? context.fetch(d)) ?? []
        let term = q.search.trimmingCharacters(in: .whitespaces).lowercased()
        return rows.compactMap { row -> Order? in
            if let s = q.status {
                switch s {
                case "refunded": if !row.displayStatus.contains("Refunded") { return nil }
                case "closed": if row.status != "closed" || row.displayStatus.contains("Refunded") { return nil }
                default: if row.status != s { return nil }
                }
            }
            if !term.isEmpty {
                let hay = "#\(row.number) \(row.number) \(row.employeeName) \(row.customerName) \(row.tableName)".lowercased()
                if !hay.contains(term) { return nil }
            }
            if let pm = q.paymentMethod, !row.paymentMethods.contains(pm) { return nil }
            return try? Persistence.decoder.decode(Order.self, from: row.payload)
        }
    }

    func allOrders() -> [Order] { orders(matching: OrderQuery()) }

    /// Records cash movement in the open drawer for a cash payment/refund.
    func recordCashMovement(kind: DrawerEvent.Kind, amount: Money, orderId: String?, note: String = "") {
        guard amount.isPositive, var shift = currentShift else { return }
        try? shift.record(DrawerEvent(kind: kind, amount: amount, note: note, orderId: orderId, employeeName: currentEmployee?.name ?? "—"))
        saveShift(shift)
    }

    // MARK: Training session hooks

    /// Called after a check closes; evaluates a guided scenario if this check belongs to one.
    func handleClosed(_ order: Order) {
        guard let g = guided, g.orderId == order.id, let emp = currentEmployee else { return }
        let result = TrainingEvaluator.evaluate(order: order, scenario: g.scenario, employee: emp, startedAt: g.startedAt,
                                                completedAt: Date(), incorrectTaps: g.incorrectTaps)
        addTrainingResult(result)
        lastTrainingResult = result
        guided = nil
    }

    func addTrainingResult(_ r: TrainingResult) {
        writeDocument(.trainingResult, id: r.id, value: r)
        commit()
        trainingResults.insert(r, at: 0)
    }

    // MARK: Config

    func saveMenu(_ new: MenuConfig, actor: String) {
        let changes = AuditDiff.priceChanges(from: menu, to: new, actor: actor)
        writeDocument(.menu, id: "menu", value: new)
        for e in changes { writeDocument(.auditEvent, id: e.id, value: e) }
        commit()
        menu = new
        auditEvents.insert(contentsOf: changes, at: 0)
    }

    func saveSettings(_ s: BusinessSettings, actor: String? = nil) {
        writeDocument(.settings, id: "settings", value: s)
        commit()
        if let actor, s.taxRate != settings.taxRate || s.taxInclusive != settings.taxInclusive {
            audit(.settingsChange, detail: "Tax \(settings.taxRate.displayString) → \(s.taxRate.displayString)\(s.taxInclusive ? " (inclusive)" : "")", actorName: actor)
        }
        settings = s
    }

    func saveEmployee(_ e: Employee) {
        writeDocument(.employee, id: e.id, value: e)
        commit()
        if let i = employees.firstIndex(where: { $0.id == e.id }) { employees[i] = e } else { employees.append(e) }
        employees.sort { $0.name < $1.name }
        if currentEmployee?.id == e.id { currentEmployee = e }
    }

    /// Removes an employee (tombstoned so other devices drop it). Their past checks and training results are kept.
    func deleteEmployee(_ e: Employee) {
        writeDocument(.employee, id: e.id, value: e, deleted: true)
        commit()
        employees.removeAll { $0.id == e.id }
    }

    func saveScenario(_ s: TrainingScenario) {
        writeDocument(.trainingScenario, id: s.id, value: s)
        commit()
        if let i = scenarios.firstIndex(where: { $0.id == s.id }) { scenarios[i] = s } else { scenarios.append(s) }
    }

    func deleteScenario(_ s: TrainingScenario) {
        writeDocument(.trainingScenario, id: s.id, value: s, deleted: true)
        commit()
        scenarios.removeAll { $0.id == s.id }
    }

    func savePrinter(_ p: PrinterConfig) {
        if p.isDefault {
            for var other in printers where other.id != p.id && other.isDefault && other.role == p.role {
                other.isDefault = false
                writeRaw(entity: "printer", id: other.id, value: other, syncEntity: nil)
            }
        }
        writeRaw(entity: "printer", id: p.id, value: p, syncEntity: nil)
        commit()
        printers = decodeAll("printer", as: PrinterConfig.self).sorted { $0.name < $1.name }
    }

    func deletePrinter(_ p: PrinterConfig) {
        writeRaw(entity: "printer", id: p.id, value: p, deleted: true, syncEntity: nil)
        commit()
        printers.removeAll { $0.id == p.id }
    }

    func audit(_ kind: AuditEvent.Kind, detail: String, orderId: String? = nil, amount: Money? = nil, approver: String? = nil, actorName: String? = nil) {
        let e = AuditEvent(kind: kind, actorName: actorName ?? currentEmployee?.name ?? "System", approverName: approver,
                           orderId: orderId, detail: detail, amount: amount)
        writeDocument(.auditEvent, id: e.id, value: e)
        commit()
        auditEvents.insert(e, at: 0)
    }

    // MARK: Drawer

    var currentShift: DrawerShift? { shifts.first { $0.isOpen } }

    func saveShift(_ s: DrawerShift) {
        writeDocument(.drawerShift, id: s.id, value: s)
        commit()
        if let i = shifts.firstIndex(where: { $0.id == s.id }) { shifts[i] = s } else { shifts.insert(s, at: 0) }
    }

    func openDrawer(balance: Money) throws {
        guard currentShift == nil else { throw POSError.drawerAlreadyOpen }
        saveShift(DrawerShift(openedBy: currentEmployee?.name ?? "—", openingBalance: balance))
        audit(.drawer, detail: "Drawer opened with \(balance.formatted())", amount: balance)
    }

    // MARK: Resets (never touch menu, settings, employees, scenarios, or printers)

    func resetSalesHistory(actor: String) {
        let orders = (try? context.fetch(FetchDescriptor<StoredOrder>())) ?? []
        for o in orders {
            if let order = try? Persistence.decoder.decode(Order.self, from: o.payload) {
                // Tombstone so other devices drop it too.
                outbox.enqueue(SyncRecord(entity: .order, recordId: order.id, version: order.version + 1, updatedAt: Date(), deleted: true, deviceId: deviceId, payload: o.payload))
            }
            context.delete(o)
        }
        settings.nextOrderNumber = settings.orderNumberResetValue
        writeDocument(.settings, id: "settings", value: settings)
        persistOutbox()
        commit()
        audit(.trainingReset, detail: "Sales history reset (\(orders.count) checks)", actorName: actor)
        reloadOpenOrders()
    }

    func resetCashDrawers(actor: String) {
        for s in shifts { writeDocument(.drawerShift, id: s.id, value: s, deleted: true) }
        commit()
        shifts = []
        audit(.trainingReset, detail: "Cash drawers reset", actorName: actor)
    }

    func resetTraining(employeeId: String?, actor: String) {
        let doomed = trainingResults.filter { employeeId == nil || $0.employeeId == employeeId }
        for r in doomed { writeDocument(.trainingResult, id: r.id, value: r, deleted: true) }
        commit()
        trainingResults.removeAll { r in doomed.contains { $0.id == r.id } }
        let who = employeeId.flatMap { id in employees.first { $0.id == id }?.name } ?? "all employees"
        audit(.trainingReset, detail: "Training results reset for \(who) (\(doomed.count))", actorName: actor)
    }

    // MARK: Sync support

    func markSynced(operationIds: Set<String>) {
        outbox.acknowledge(operationIds: operationIds)
        persistOutbox()
        commit()
    }

    func markSyncFailed(_ records: [SyncRecord]) {
        outbox.markFailed(records, at: Date())
        persistOutbox()
        commit()
    }

    func localRecord(entity: SyncEntity, id: String) -> SyncRecord? {
        if entity == .order {
            var d = FetchDescriptor<StoredOrder>(predicate: #Predicate { $0.orderId == id })
            d.fetchLimit = 1
            guard let row = try? context.fetch(d).first else { return nil }
            return SyncRecord(entity: .order, recordId: id, version: row.version, updatedAt: row.updatedAt, deviceId: deviceId, payload: row.payload)
        }
        guard let doc = existingDocument(entity: entity.rawValue, id: id) else { return nil }
        return SyncRecord(entity: entity, recordId: id, version: doc.version, updatedAt: doc.updatedAt, deleted: doc.isTombstone, deviceId: deviceId, payload: doc.payload)
    }

    /// Applies a remote record when the resolver says it wins. Returns true if local data changed.
    @discardableResult
    func applyRemote(_ r: SyncRecord) -> Bool {
        guard SyncResolver.resolve(local: localRecord(entity: r.entity, id: r.recordId), remote: r) == .takeRemote else { return false }
        if r.entity == .order {
            let id = r.recordId
            var d = FetchDescriptor<StoredOrder>(predicate: #Predicate { $0.orderId == id })
            d.fetchLimit = 1
            let existing = try? context.fetch(d).first
            if r.deleted {
                if let existing { context.delete(existing) }
            } else if let order = try? Persistence.decoder.decode(Order.self, from: r.payload) {
                if let existing { existing.update(from: order, payload: r.payload) } else { context.insert(StoredOrder(order: order, payload: r.payload)) }
            }
        } else {
            if let doc = existingDocument(entity: r.entity.rawValue, id: r.recordId) {
                doc.version = r.version; doc.updatedAt = r.updatedAt; doc.payload = r.payload; doc.isTombstone = r.deleted
            } else {
                context.insert(StoredDocument(entity: r.entity.rawValue, recordId: r.recordId, version: r.version, updatedAt: r.updatedAt, deleted: r.deleted, payload: r.payload))
            }
        }
        return true
    }

    func finishRemoteApply() {
        commit()
        let current = currentEmployee?.id
        load()
        if let current { currentEmployee = employees.first { $0.id == current } }
    }

    func setMessage(_ text: String, _ style: ToastMessage.Style = .info) { message = ToastMessage(text: text, style: style) }
}
