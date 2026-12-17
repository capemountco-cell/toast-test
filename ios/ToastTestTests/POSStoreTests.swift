import XCTest
import SwiftData
@testable import ToastTest
import POSCore

/// App-layer tests: SwiftData persistence, offline sync round-trip, outbox de-duplication,
/// reset isolation, and manager authorization through POSStore.
@MainActor
final class POSStoreTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        try Persistence.makeContainer(inMemory: true, name: "test-\(UUID().uuidString)")
    }

    private func makeStore(_ container: ModelContainer? = nil, device: String = "device-A", seed: Bool = true) throws -> POSStore {
        POSStore(container: try container ?? makeContainer(), deviceId: device, seedIfEmpty: seed)
    }

    /// A simple, valid line: the first demo item whose default selection passes validation.
    private func sampleLine(_ store: POSStore) throws -> OrderLine {
        for item in store.menu.items where item.isAvailable {
            let sel = ModifierEngine.defaultSelection(for: item, in: store.menu)
            if ModifierEngine.validate(item: item, selection: sel, in: store.menu).isEmpty {
                return try ModifierEngine.buildLine(item: item, selection: sel, in: store.menu)
            }
        }
        throw XCTSkip("Demo menu has no item valid with defaults")
    }

    private func closedCashOrder(_ store: POSStore) throws -> Order {
        store.currentEmployee = store.employees.first { $0.role == .cashier }
        var o = store.newOrder(dining: .takeOut)
        _ = try OrderEngine.add(try sampleLine(store), to: &o)
        _ = try OrderEngine.payCash(tendered: Money(dollars: 100), on: &o)
        try OrderEngine.close(&o)
        store.save(o)
        return o
    }

    // MARK: Persistence

    func testSeedsDemoDataAndReloadsFromSameContainer() throws {
        let container = try makeContainer()
        let a = try makeStore(container)
        XCTAssertEqual(a.employees.count, 3)
        XCTAssertFalse(a.menu.items.isEmpty)
        XCTAssertFalse(a.scenarios.isEmpty)

        let b = try makeStore(container, seed: false)
        XCTAssertEqual(b.employees.map(\.id).sorted(), a.employees.map(\.id).sorted())
        XCTAssertEqual(b.menu, a.menu)
        XCTAssertEqual(b.settings.name, a.settings.name)
    }

    func testOrdersPersistAndQuery() throws {
        let container = try makeContainer()
        let store = try makeStore(container)
        let closed = try closedCashOrder(store)
        var open = store.newOrder()
        _ = try OrderEngine.add(try sampleLine(store), to: &open)
        store.save(open)

        XCTAssertEqual(store.openOrders.map(\.id), [open.id])
        XCTAssertEqual(store.orders(matching: .init(status: "closed")).map(\.id), [closed.id])
        XCTAssertEqual(store.orders(matching: .init(status: "open")).map(\.id), [open.id])
        XCTAssertEqual(store.orders(matching: .init(search: "#\(closed.number)")).first?.id, closed.id)
        XCTAssertEqual(closed.number + 1, open.number, "check numbers increase")

        let reloaded = try makeStore(container, seed: false)
        XCTAssertEqual(reloaded.order(id: closed.id)?.totals, closed.totals)
        XCTAssertEqual(reloaded.order(id: closed.id)?.status, .closed)
        XCTAssertEqual(reloaded.openOrders.map(\.id), [open.id])
    }

    // MARK: Sync

    func testOutboxDeduplicatesRepeatedEditsAndAcknowledges() throws {
        let store = try makeStore()
        store.markSynced(operationIds: Set(store.outbox.pending.map(\.operationId)))
        XCTAssertTrue(store.outbox.isEmpty)

        var o = store.newOrder()
        _ = try OrderEngine.add(try sampleLine(store), to: &o)
        store.save(o)
        o.customerName = "Riley"
        o.version += 1
        store.save(o)
        store.save(o) // identical save: same operation id

        let orderRecords = store.outbox.pending.filter { $0.entity == .order && $0.recordId == o.id }
        XCTAssertEqual(orderRecords.count, 1, "edits to one record coalesce")
        XCTAssertEqual(orderRecords.first?.version, o.version)

        store.markSynced(operationIds: [orderRecords[0].operationId])
        XCTAssertFalse(store.outbox.pending.contains { $0.recordId == o.id })
    }

    func testOfflineRoundTripBetweenDevices() throws {
        let a = try makeStore(device: "device-A")
        let order = try closedCashOrder(a)
        var menu = a.menu
        menu.items[0].basePrice = Money(cents: 999)
        a.saveMenu(menu, actor: "Test")

        // Device B starts empty and receives everything A queued while "offline".
        let b = try makeStore(device: "device-B", seed: false)
        XCTAssertTrue(b.employees.isEmpty)
        for r in a.outbox.pending { b.applyRemote(r) }
        b.finishRemoteApply()

        XCTAssertEqual(b.order(id: order.id)?.number, order.number)
        XCTAssertEqual(b.order(id: order.id)?.totals, order.totals)
        XCTAssertEqual(b.menu.items[0].basePrice, Money(cents: 999))
        XCTAssertEqual(Set(b.employees.map(\.id)), Set(a.employees.map(\.id)))
    }

    func testRemoteWithOlderVersionDoesNotOverwrite() throws {
        let store = try makeStore()
        var o = store.newOrder()
        _ = try OrderEngine.add(try sampleLine(store), to: &o)
        o.version = 5
        store.save(o)

        var stale = o
        stale.customerName = "Stale"
        stale.version = 3
        let payload = try Persistence.encoder.encode(stale)
        let changed = store.applyRemote(SyncRecord(entity: .order, recordId: o.id, version: 3, updatedAt: Date(), deviceId: "device-Z", payload: payload))
        XCTAssertFalse(changed)
        XCTAssertEqual(store.order(id: o.id)?.customerName, "")

        var newer = o
        newer.customerName = "Newer"
        newer.version = 6
        XCTAssertTrue(store.applyRemote(SyncRecord(entity: .order, recordId: o.id, version: 6, updatedAt: Date(), deviceId: "device-Z",
                                                   payload: try Persistence.encoder.encode(newer))))
        store.finishRemoteApply()
        XCTAssertEqual(store.order(id: o.id)?.customerName, "Newer")
    }

    func testWireFormatRoundTrips() throws {
        let store = try makeStore()
        let r = try XCTUnwrap(store.outbox.pending.first)
        let wire = SyncService.wire(r)
        XCTAssertEqual(wire["op_id"] as? String, r.operationId)
        let back = try XCTUnwrap(SyncService.unwire(wire))
        XCTAssertEqual(back.entity, r.entity)
        XCTAssertEqual(back.recordId, r.recordId)
        XCTAssertEqual(back.version, r.version)
        XCTAssertEqual(back.operationId, r.operationId)
        let a = try JSONSerialization.jsonObject(with: back.payload) as? NSDictionary
        let b = try JSONSerialization.jsonObject(with: r.payload) as? NSDictionary
        XCTAssertEqual(a, b)
    }

    // MARK: Resets

    func testResetSalesKeepsConfigurationAndTraining() throws {
        let store = try makeStore()
        _ = try closedCashOrder(store)
        let emp = try XCTUnwrap(store.employees.first)
        let result = TrainingResult(scenarioId: nil, scenarioTitle: "Drill", employeeId: emp.id, employeeName: emp.name, kind: .cashHandling,
                                    startedAt: Date(), completedAt: Date(), timeLimitSeconds: nil, accuracyPercent: 100, mistakes: [],
                                    incorrectSelections: 0, cashErrors: 0)
        store.addTrainingResult(result)
        try store.openDrawer(balance: Money(dollars: 150))
        let menu = store.menu, employees = store.employees, scenarios = store.scenarios

        store.resetSalesHistory(actor: "Alex Manager")

        XCTAssertTrue(store.allOrders().isEmpty)
        XCTAssertEqual(store.settings.nextOrderNumber, store.settings.orderNumberResetValue)
        XCTAssertEqual(store.menu, menu)
        XCTAssertEqual(store.employees, employees)
        XCTAssertEqual(store.scenarios, scenarios)
        XCTAssertEqual(store.trainingResults.map(\.id), [result.id])
        XCTAssertNotNil(store.currentShift)
        XCTAssertTrue(store.outbox.pending.contains { $0.entity == .order && $0.deleted }, "sales reset tombstones orders for other devices")
        XCTAssertEqual(store.auditEvents.first?.kind, .trainingReset)
    }

    func testResetTrainingForOneEmployeeOnly() throws {
        let store = try makeStore()
        let e1 = store.employees[0], e2 = store.employees[1]
        for e in [e1, e2] {
            store.addTrainingResult(TrainingResult(scenarioId: nil, scenarioTitle: "Drill", employeeId: e.id, employeeName: e.name, kind: .orderEntry,
                                                   startedAt: Date(), completedAt: Date(), timeLimitSeconds: nil, accuracyPercent: 90,
                                                   mistakes: [], incorrectSelections: 0, cashErrors: 0))
        }
        store.resetTraining(employeeId: e1.id, actor: "Alex Manager")
        XCTAssertEqual(store.trainingResults.map(\.employeeId), [e2.id])

        let reloaded = try makeStore(store.context.container, seed: false)
        XCTAssertEqual(reloaded.trainingResults.map(\.employeeId), [e2.id], "deletion persisted")
    }

    func testResetDrawersKeepsOrders() throws {
        let store = try makeStore()
        let o = try closedCashOrder(store)
        try store.openDrawer(balance: Money(dollars: 100))
        store.resetCashDrawers(actor: "Alex Manager")
        XCTAssertNil(store.currentShift)
        XCTAssertTrue(store.shifts.isEmpty)
        XCTAssertNotNil(store.order(id: o.id))
    }

    // MARK: Manager authorization

    func testManagerApprovalByPIN() throws {
        let store = try makeStore()
        XCTAssertEqual(ManagerAuthorization.approve(pin: "1234", employees: store.employees)?.role, .manager)
        XCTAssertNil(ManagerAuthorization.approve(pin: "1111", employees: store.employees), "cashier PIN cannot approve")
        XCTAssertNil(ManagerAuthorization.approve(pin: "9999", employees: store.employees))

        var mgr = try XCTUnwrap(store.employees.first { $0.isManager })
        mgr.isActive = false
        store.saveEmployee(mgr)
        XCTAssertNil(ManagerAuthorization.approve(pin: "1234", employees: store.employees), "inactive managers cannot approve")
    }

    func testAuthorizeRunsImmediatelyForManagerAndAsksForCashier() throws {
        let store = try makeStore()
        var ran: String?

        store.currentEmployee = store.employees.first { $0.role == .cashier }
        let request = store.authorize(.void, reason: "Void") { ran = $0 }
        XCTAssertNotNil(request, "cashier needs approval to void")
        XCTAssertNil(ran)
        request?.action("Alex Manager")
        XCTAssertEqual(ran, "Alex Manager")

        ran = nil
        store.currentEmployee = store.employees.first { $0.isManager }
        XCTAssertNil(store.authorize(.void, reason: "Void") { ran = $0 })
        XCTAssertEqual(ran, "Alex Manager")
    }

    func testPrintersAreLocalOnlyAndSingleDefault() throws {
        let store = try makeStore()
        store.markSynced(operationIds: Set(store.outbox.pending.map(\.operationId)))
        let p1 = PrinterConfig(name: "Front", connection: .network, host: "192.168.1.50")
        let p2 = PrinterConfig(name: "Back", connection: .network, host: "192.168.1.51")
        store.savePrinter(p1)
        store.savePrinter(p2)
        XCTAssertEqual(store.printers.filter(\.isDefault).map(\.name), ["Back"])
        XCTAssertTrue(store.outbox.isEmpty, "printer config is device-specific and not synced")
    }
}
