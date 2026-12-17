import Foundation

public struct BusinessSettings: Hashable, Codable, Sendable {
    public var name: String
    public var addressLine1: String
    public var addressLine2: String
    public var phone: String
    public var website: String
    public var currencyCode: String
    public var currencySymbol: String
    public var taxRate: Rate
    public var taxInclusive: Bool
    public var receiptFooter: String
    public var timeZoneId: String
    public var nextOrderNumber: Int
    /// Order numbers restart at this value when the day is closed out.
    public var orderNumberResetValue: Int
    public var resetOrderNumbersDaily: Bool
    public var enabledPaymentMethods: [PaymentMethod]
    public var paymentScenario: PaymentScenario
    public var tipPercents: [Int]
    public var tipsEnabled: Bool
    public var requireManagerForVoids: Bool
    public var requireManagerForRefunds: Bool
    public var requireManagerForDiscounts: Bool
    public var requireManagerForReopen: Bool
    public var logoPNG: Data?

    public init(name: String = "Toast Test Café", addressLine1: String = "123 Training Way",
                addressLine2: String = "Springfield, USA 00000", phone: String = "(555) 010-0100", website: String = "",
                currencyCode: String = "USD", currencySymbol: String = "$", taxRate: Rate = Rate(thousandthsOfPercent: 8250),
                taxInclusive: Bool = false, receiptFooter: String = "Thanks for practicing with Toast Test!",
                timeZoneId: String = TimeZone.current.identifier, nextOrderNumber: Int = 1, orderNumberResetValue: Int = 1,
                resetOrderNumbersDaily: Bool = true, enabledPaymentMethods: [PaymentMethod] = PaymentMethod.builtIn,
                paymentScenario: PaymentScenario = .alwaysApprove, tipPercents: [Int] = [15, 18, 20, 25],
                tipsEnabled: Bool = true, requireManagerForVoids: Bool = true, requireManagerForRefunds: Bool = true,
                requireManagerForDiscounts: Bool = false, requireManagerForReopen: Bool = true, logoPNG: Data? = nil) {
        self.name = name; self.addressLine1 = addressLine1; self.addressLine2 = addressLine2; self.phone = phone
        self.website = website; self.currencyCode = currencyCode; self.currencySymbol = currencySymbol
        self.taxRate = taxRate; self.taxInclusive = taxInclusive; self.receiptFooter = receiptFooter
        self.timeZoneId = timeZoneId; self.nextOrderNumber = nextOrderNumber; self.orderNumberResetValue = orderNumberResetValue
        self.resetOrderNumbersDaily = resetOrderNumbersDaily; self.enabledPaymentMethods = enabledPaymentMethods
        self.paymentScenario = paymentScenario; self.tipPercents = tipPercents; self.tipsEnabled = tipsEnabled
        self.requireManagerForVoids = requireManagerForVoids; self.requireManagerForRefunds = requireManagerForRefunds
        self.requireManagerForDiscounts = requireManagerForDiscounts; self.requireManagerForReopen = requireManagerForReopen
        self.logoPNG = logoPNG
    }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneId) ?? .current }

    /// Takes the next order number and advances the counter.
    public mutating func takeOrderNumber() -> Int {
        let n = nextOrderNumber
        nextOrderNumber += 1
        return n
    }
}

public enum EmployeeRole: String, Codable, CaseIterable, Sendable, Identifiable {
    case manager, cashier, trainee
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct Permissions: Hashable, Codable, Sendable {
    public var canManage: Bool
    public var canTakePayments: Bool
    public var canTrain: Bool
    public var canVoid: Bool
    public var canRefund: Bool
    public var canDiscount: Bool

    public init(canManage: Bool, canTakePayments: Bool, canTrain: Bool, canVoid: Bool, canRefund: Bool, canDiscount: Bool) {
        self.canManage = canManage; self.canTakePayments = canTakePayments; self.canTrain = canTrain
        self.canVoid = canVoid; self.canRefund = canRefund; self.canDiscount = canDiscount
    }

    public static func defaults(for role: EmployeeRole) -> Permissions {
        switch role {
        case .manager: return Permissions(canManage: true, canTakePayments: true, canTrain: true, canVoid: true, canRefund: true, canDiscount: true)
        case .cashier: return Permissions(canManage: false, canTakePayments: true, canTrain: true, canVoid: false, canRefund: false, canDiscount: true)
        case .trainee: return Permissions(canManage: false, canTakePayments: true, canTrain: true, canVoid: false, canRefund: false, canDiscount: false)
        }
    }
}

public struct Employee: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var role: EmployeeRole
    public var permissions: Permissions
    public var pinHash: String
    public var pinSalt: String
    public var isActive: Bool
    public var createdAt: Date

    public init(id: String = UUID().uuidString, name: String, role: EmployeeRole, pin: String, isActive: Bool = true,
                createdAt: Date = Date()) {
        self.id = id; self.name = name; self.role = role; self.permissions = .defaults(for: role)
        let salt = UUID().uuidString
        self.pinSalt = salt; self.pinHash = PINHasher.hash(pin: pin, salt: salt)
        self.isActive = isActive; self.createdAt = createdAt
    }

    public func verify(pin: String) -> Bool { PINHasher.hash(pin: pin, salt: pinSalt) == pinHash }

    public mutating func setPIN(_ pin: String) {
        pinSalt = UUID().uuidString
        pinHash = PINHasher.hash(pin: pin, salt: pinSalt)
    }

    public var isManager: Bool { permissions.canManage }
}

public enum PINHasher {
    public static let iterations = 2_000

    /// Salted, iterated SHA-256. PINs are never stored in clear text.
    public static func hash(pin: String, salt: String) -> String {
        var digest = TTSHA256.hash(Array((salt + ":" + pin).utf8))
        for _ in 0..<iterations { digest = TTSHA256.hash(digest + Array(salt.utf8)) }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func isValidPIN(_ pin: String) -> Bool { (4...8).contains(pin.count) && pin.allSatisfy(\.isNumber) }
}

/// Resolves who may approve sensitive actions.
public enum ManagerAuthorization {
    public enum Action: String, Codable, Sendable { case void, refund, discount, reopen, admin, paidOut, resetTraining, closeDrawer }

    public static func requiresApproval(_ action: Action, settings: BusinessSettings) -> Bool {
        switch action {
        case .void: return settings.requireManagerForVoids
        case .refund: return settings.requireManagerForRefunds
        case .discount: return settings.requireManagerForDiscounts
        case .reopen: return settings.requireManagerForReopen
        case .admin, .resetTraining, .paidOut, .closeDrawer: return true
        }
    }

    /// True when the acting employee already holds the permission for the action.
    public static func actorMayPerform(_ action: Action, employee: Employee) -> Bool {
        switch action {
        case .void: return employee.permissions.canVoid
        case .refund: return employee.permissions.canRefund
        case .discount: return employee.permissions.canDiscount
        case .reopen, .admin, .resetTraining, .paidOut, .closeDrawer: return employee.permissions.canManage
        }
    }

    /// Finds an active manager matching the PIN.
    public static func approve(pin: String, employees: [Employee]) -> Employee? {
        employees.first { $0.isActive && $0.isManager && $0.verify(pin: pin) }
    }
}

public struct AuditEvent: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case void, lineVoid, refund, discount, reopen, priceChange, menuChange, managerOverride, drawer, trainingReset, settingsChange, employeeChange, login
    }
    public var id: String
    public var kind: Kind
    public var actorName: String
    public var approverName: String?
    public var orderId: String?
    public var detail: String
    public var amount: Money?
    public var createdAt: Date

    public init(id: String = UUID().uuidString, kind: Kind, actorName: String, approverName: String? = nil,
                orderId: String? = nil, detail: String, amount: Money? = nil, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.actorName = actorName; self.approverName = approverName
        self.orderId = orderId; self.detail = detail; self.amount = amount; self.createdAt = createdAt
    }
}

public enum AuditDiff {
    /// Produces audit events for price changes between two menu configs.
    public static func priceChanges(from old: MenuConfig, to new: MenuConfig, actor: String) -> [AuditEvent] {
        var events: [AuditEvent] = []
        for item in new.items {
            if let o = old.item(item.id), o.basePrice != item.basePrice {
                events.append(AuditEvent(kind: .priceChange, actorName: actor,
                                         detail: "\(item.name): \(o.basePrice.formatted()) → \(item.basePrice.formatted())", amount: item.basePrice))
            }
            if let o = old.item(item.id), o.sizeUpchargeOverrides != item.sizeUpchargeOverrides {
                events.append(AuditEvent(kind: .priceChange, actorName: actor, detail: "\(item.name): size upcharge overrides changed"))
            }
        }
        for t in new.sizeTemplates {
            guard let o = old.template(t.id) else { continue }
            for s in t.sizes {
                if let os = o.sizes.first(where: { $0.id == s.id }), os.upcharge != s.upcharge {
                    events.append(AuditEvent(kind: .priceChange, actorName: actor,
                                             detail: "\(t.name) \(s.name) upcharge: \(os.upcharge.formatted()) → \(s.upcharge.formatted())", amount: s.upcharge))
                }
            }
            if o.rule != t.rule { events.append(AuditEvent(kind: .priceChange, actorName: actor, detail: "\(t.name): pricing rule changed")) }
        }
        for g in new.modifierGroups {
            guard let og = old.group(g.id) else { continue }
            for opt in g.options {
                if let oo = og.options.first(where: { $0.id == opt.id }), oo.price != opt.price {
                    events.append(AuditEvent(kind: .priceChange, actorName: actor,
                                             detail: "\(g.name) / \(opt.name): \(oo.price.formatted()) → \(opt.price.formatted())", amount: opt.price))
                }
            }
        }
        return events
    }
}
