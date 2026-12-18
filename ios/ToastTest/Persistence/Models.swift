import Foundation
import SwiftData
import POSCore

/// A check, with indexed columns for search/filter and the full domain value as JSON.
@Model
final class StoredOrder {
    @Attribute(.unique) var orderId: String
    var number: Int
    var status: String
    var displayStatus: String
    var employeeName: String
    var customerName: String
    var tableName: String
    var createdAt: Date
    var closedAt: Date?
    var paymentMethods: String
    var totalCents: Int
    var version: Int
    var updatedAt: Date
    var payload: Data

    init(order: Order, payload: Data) {
        orderId = order.id
        number = order.number
        status = order.status.rawValue
        displayStatus = order.displayStatus
        employeeName = order.employeeName
        customerName = order.customerName
        tableName = order.tableName
        createdAt = order.createdAt
        closedAt = order.closedAt
        paymentMethods = order.paymentMethodsSummary
        totalCents = order.totals.total.cents
        version = order.version
        updatedAt = order.updatedAt
        self.payload = payload
    }

    func update(from order: Order, payload: Data) {
        number = order.number
        status = order.status.rawValue
        displayStatus = order.displayStatus
        employeeName = order.employeeName
        customerName = order.customerName
        tableName = order.tableName
        closedAt = order.closedAt
        paymentMethods = order.paymentMethodsSummary
        totalCents = order.totals.total.cents
        version = order.version
        updatedAt = order.updatedAt
        self.payload = payload
    }
}

/// Generic versioned JSON document: menu, settings, employees, drawer shifts, training data, audit events, device config.
@Model
final class StoredDocument {
    @Attribute(.unique) var key: String
    // Not named `entity` / `deleted`: those clash with Core Data's own NSManagedObject properties.
    var entityName: String
    var recordId: String
    var version: Int
    var updatedAt: Date
    var isTombstone: Bool
    var payload: Data

    init(entity: String, recordId: String, version: Int = 1, updatedAt: Date = Date(), deleted: Bool = false, payload: Data) {
        self.key = entity + ":" + recordId
        self.entityName = entity
        self.recordId = recordId
        self.version = version
        self.updatedAt = updatedAt
        self.isTombstone = deleted
        self.payload = payload
    }
}

enum Persistence {
    static let schema = Schema([StoredOrder.self, StoredDocument.self])

    /// `name` lets tests create isolated in-memory stores.
    static func makeContainer(inMemory: Bool, name: String = "ToastTest") throws -> ModelContainer {
        let config = ModelConfiguration(name, schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [config])
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()
}
