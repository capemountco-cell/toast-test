import Foundation

public enum DiningOption: String, Codable, CaseIterable, Sendable, Identifiable {
    case dineIn, takeOut, bar
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .dineIn: return "Dine In"
        case .takeOut: return "Take Out"
        case .bar: return "Bar"
        }
    }
}

public enum DiscountKind: Hashable, Codable, Sendable {
    case percent(Rate)
    case amount(Money)
}

public struct Discount: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var kind: DiscountKind
    public var approvedBy: String?

    public init(id: String = UUID().uuidString, name: String, kind: DiscountKind, approvedBy: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.approvedBy = approvedBy
    }

    /// Discount amount against a base, never exceeding the base.
    public func amount(on base: Money) -> Money {
        guard base.isPositive else { return .zero }
        switch kind {
        case let .percent(rate): return min(base, base.applying(rate: rate))
        case let .amount(m): return min(base, max(.zero, m))
        }
    }

    public var label: String {
        switch kind {
        case let .percent(r): return "\(name) (\(r.displayString))"
        case .amount: return name
        }
    }
}

/// Snapshot of the chosen size. Exactly one per line, so changing size replaces (never stacks) the upcharge.
public struct LineSize: Hashable, Codable, Sendable {
    public var sizeId: String
    public var name: String
    public var ounces: Int?
    public var upcharge: Money
    public var isDefault: Bool

    public init(sizeId: String, name: String, ounces: Int?, upcharge: Money, isDefault: Bool) {
        self.sizeId = sizeId; self.name = name; self.ounces = ounces; self.upcharge = upcharge; self.isDefault = isDefault
    }

    public var displayName: String {
        if let oz = ounces, !name.localizedCaseInsensitiveContains("oz") { return "\(name) \(oz) oz" }
        return name
    }
}

/// Snapshot of a chosen modifier, priced at the time it was rung in.
public struct LineModifier: Hashable, Codable, Sendable, Identifiable {
    public var id: String { groupId + "/" + optionId }
    public var groupId: String
    public var groupName: String
    public var optionId: String
    public var name: String
    public var price: Money
    public var depth: Int
    public var kind: ModifierGroupKind

    public init(groupId: String, groupName: String, optionId: String, name: String, price: Money, depth: Int = 0,
                kind: ModifierGroupKind = .standard) {
        self.groupId = groupId; self.groupName = groupName; self.optionId = optionId; self.name = name
        self.price = price; self.depth = depth; self.kind = kind
    }

    public var displayName: String {
        switch kind {
        case .standard: return name
        case .substitution: return "SUB \(name)"
        case .removal: return "NO \(name)"
        }
    }
}

public struct OrderLine: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var menuItemId: String
    public var name: String
    public var basePrice: Money
    public var quantity: Int
    public var size: LineSize?
    public var modifiers: [LineModifier]
    public var specialInstructions: String
    public var discount: Discount?
    public var isTaxable: Bool
    public var sentAt: Date?
    public var isVoided: Bool
    public var voidReason: String?
    /// Raw selection, kept so the line can be re-opened in the modifier screen.
    public var selection: ItemSelection

    public init(id: String = UUID().uuidString, menuItemId: String, name: String, basePrice: Money, quantity: Int = 1,
                size: LineSize? = nil, modifiers: [LineModifier] = [], specialInstructions: String = "",
                discount: Discount? = nil, isTaxable: Bool = true, sentAt: Date? = nil, isVoided: Bool = false,
                voidReason: String? = nil, selection: ItemSelection) {
        self.id = id; self.menuItemId = menuItemId; self.name = name; self.basePrice = basePrice
        self.quantity = quantity; self.size = size; self.modifiers = modifiers
        self.specialInstructions = specialInstructions; self.discount = discount; self.isTaxable = isTaxable
        self.sentAt = sentAt; self.isVoided = isVoided; self.voidReason = voidReason; self.selection = selection
    }

    public var modifiersTotal: Money { modifiers.map(\.price).sum() }
    public var sizeUpcharge: Money { size?.upcharge ?? .zero }
    /// Price of one unit: base + size upcharge + modifiers.
    public var unitPrice: Money { basePrice + sizeUpcharge + modifiersTotal }
    /// Before discounts. Every component (incl. size upcharge) is multiplied by quantity.
    public var grossTotal: Money { isVoided ? .zero : unitPrice * quantity }
    public var discountAmount: Money { discount?.amount(on: grossTotal) ?? .zero }
    public var netTotal: Money { grossTotal - discountAmount }
    public var isSent: Bool { sentAt != nil }

    /// Lines with the same item but different sizes/modifiers/notes are distinct.
    public var configurationKey: String {
        [menuItemId, size?.sizeId ?? "-", modifiers.map(\.id).sorted().joined(separator: ","), specialInstructions].joined(separator: "|")
    }
}

public enum OrderStatus: String, Codable, Sendable, CaseIterable {
    case open, closed, voided
}

public struct Order: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var number: Int
    public var status: OrderStatus
    public var diningOption: DiningOption
    public var tableName: String
    public var customerName: String
    public var guestCount: Int
    public var employeeId: String
    public var employeeName: String
    public var lines: [OrderLine]
    public var orderDiscounts: [Discount]
    public var payments: [Payment]
    public var refunds: [Refund]
    public var taxRate: Rate
    public var taxInclusive: Bool
    public var isHeld: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var closedAt: Date?
    public var voidedAt: Date?
    public var voidReason: String?
    public var voidedBy: String?
    public var splitFromOrderId: String?
    public var trainingSessionId: String?
    public var deviceId: String
    /// Monotonic per-record version used for sync conflict resolution.
    public var version: Int

    public init(id: String = UUID().uuidString, number: Int, diningOption: DiningOption = .dineIn,
                employeeId: String, employeeName: String, taxRate: Rate, taxInclusive: Bool = false,
                createdAt: Date = Date(), deviceId: String = "local") {
        self.id = id; self.number = number; self.status = .open; self.diningOption = diningOption
        self.tableName = ""; self.customerName = ""; self.guestCount = 1
        self.employeeId = employeeId; self.employeeName = employeeName
        self.lines = []; self.orderDiscounts = []; self.payments = []; self.refunds = []
        self.taxRate = taxRate; self.taxInclusive = taxInclusive; self.isHeld = false
        self.createdAt = createdAt; self.updatedAt = createdAt; self.deviceId = deviceId; self.version = 1
    }

    public var activeLines: [OrderLine] { lines.filter { !$0.isVoided } }
    public var itemCount: Int { activeLines.reduce(0) { $0 + $1.quantity } }
    public var totals: OrderTotals { PricingEngine.totals(for: self) }
    public var approvedPayments: [Payment] { payments.filter { $0.status == .approved } }
    public var amountPaid: Money { approvedPayments.map(\.amount).sum() }
    public var tipTotal: Money { approvedPayments.map(\.tip).sum() }
    public var balanceDue: Money { max(.zero, totals.total - amountPaid) }
    public var refundedTotal: Money { refunds.map(\.amount).sum() }
    public var isFullyRefunded: Bool { status == .closed && refundedTotal >= amountPaid && amountPaid.isPositive }
    public var isPartiallyRefunded: Bool { refundedTotal.isPositive && !isFullyRefunded }
    public var hasUnsentItems: Bool { activeLines.contains { !$0.isSent } }

    public var displayStatus: String {
        switch status {
        case .open: return isHeld ? "Held" : (amountPaid.isPositive ? "Partially Paid" : "Open")
        case .voided: return "Voided"
        case .closed:
            if isFullyRefunded { return "Refunded" }
            if isPartiallyRefunded { return "Partially Refunded" }
            return "Closed"
        }
    }

    public var paymentMethodsSummary: String {
        let names = approvedPayments.map(\.method.label)
        var seen = Set<String>(); return names.filter { seen.insert($0).inserted }.joined(separator: ", ")
    }

    public var title: String {
        var parts = ["#\(number)"]
        if !customerName.isEmpty { parts.append(customerName) }
        if !tableName.isEmpty { parts.append("Table \(tableName)") }
        return parts.joined(separator: " · ")
    }
}

public struct OrderTotals: Hashable, Sendable {
    public var subtotal: Money
    public var itemDiscounts: Money
    public var orderDiscounts: Money
    public var discountTotal: Money { itemDiscounts + orderDiscounts }
    public var tax: Money
    public var total: Money
}

public enum PricingEngine {
    /// Subtotal = sum of line gross; discounts apply before tax; tax rounds once at the check level.
    public static func totals(for order: Order) -> OrderTotals {
        let lines = order.activeLines
        let subtotal = lines.map(\.grossTotal).sum()
        let itemDiscounts = lines.map(\.discountAmount).sum()
        let afterItem = subtotal - itemDiscounts

        var orderDisc = Money.zero
        var remaining = afterItem
        for d in order.orderDiscounts {
            let a = d.amount(on: remaining)
            orderDisc += a; remaining -= a
        }
        let net = afterItem - orderDisc

        let taxableBeforeOrderDisc = lines.filter(\.isTaxable).map(\.netTotal).sum()
        var taxable = taxableBeforeOrderDisc
        if afterItem.isPositive && orderDisc.isPositive {
            // Allocate the order-level discount proportionally to the taxable portion.
            let share = Rate.roundDiv(orderDisc.cents * taxableBeforeOrderDisc.cents, afterItem.cents)
            taxable = taxableBeforeOrderDisc - Money(cents: share)
        }
        taxable = max(.zero, taxable)

        let r = order.taxRate.thousandthsOfPercent
        let tax: Money
        let total: Money
        if order.taxInclusive {
            tax = Money(cents: Rate.roundDiv(taxable.cents * r, 100_000 + r))
            total = net
        } else {
            tax = taxable.applying(rate: order.taxRate)
            total = net + tax
        }
        return OrderTotals(subtotal: subtotal, itemDiscounts: itemDiscounts, orderDiscounts: orderDisc, tax: tax, total: total)
    }

    /// Divides an amount into `ways` shares that add back exactly (remainder pennies go to the first shares).
    public static func evenSplit(_ amount: Money, ways: Int) -> [Money] {
        guard ways > 0 else { return [] }
        let base = amount.cents / ways
        let rem = amount.cents % ways
        return (0..<ways).map { Money(cents: base + ($0 < rem ? 1 : 0)) }
    }

    /// Standard tip suggestions computed on the pre-tax subtotal after discounts.
    public static func tipSuggestions(for order: Order, percents: [Int] = [15, 18, 20, 25]) -> [(Int, Money)] {
        let t = order.totals
        let base = t.subtotal - t.discountTotal
        return percents.map { ($0, base.applying(rate: .percent($0))) }
    }
}
