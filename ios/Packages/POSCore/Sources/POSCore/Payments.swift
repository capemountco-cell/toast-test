import Foundation

public enum POSError: Error, Equatable, LocalizedError, Sendable {
    case modifiersIncomplete(String)
    case orderNotOpen
    case orderEmpty
    case insufficientTender(due: Money, tendered: Money)
    case invalidAmount
    case overpayment
    case balanceRemaining(Money)
    case paymentDeclined(String)
    case refundExceedsPaid(Money)
    case managerApprovalRequired
    case invalidPIN
    case lineNotFound
    case drawerNotOpen
    case drawerAlreadyOpen
    case alreadySent

    public var errorDescription: String? {
        switch self {
        case let .modifiersIncomplete(m): return m
        case .orderNotOpen: return "This check is not open."
        case .orderEmpty: return "Add at least one item."
        case let .insufficientTender(due, t): return "Tendered \(t.formatted()) is less than \(due.formatted()) due."
        case .invalidAmount: return "Enter a valid amount."
        case .overpayment: return "Amount exceeds the balance due."
        case let .balanceRemaining(b): return "Balance remaining: \(b.formatted())"
        case let .paymentDeclined(r): return r
        case let .refundExceedsPaid(m): return "Refund cannot exceed \(m.formatted())."
        case .managerApprovalRequired: return "Manager approval required."
        case .invalidPIN: return "Invalid PIN."
        case .lineNotFound: return "Item not found on check."
        case .drawerNotOpen: return "Open the cash drawer first."
        case .drawerAlreadyOpen: return "A drawer is already open."
        case .alreadySent: return "Item was already sent; void it instead."
        }
    }
}

public enum PaymentMethod: Hashable, Codable, Sendable, Identifiable {
    case cash, credit, debit, contactless, giftCard
    case custom(String)

    public var id: String { label }
    public var label: String {
        switch self {
        case .cash: return "Cash"
        case .credit: return "Credit"
        case .debit: return "Debit"
        case .contactless: return "Contactless"
        case .giftCard: return "Gift Card"
        case let .custom(n): return n
        }
    }
    public var isCash: Bool { self == .cash }
    public var isCard: Bool { [.credit, .debit, .contactless].contains(self) }
    public static let builtIn: [PaymentMethod] = [.cash, .credit, .debit, .contactless, .giftCard]
}

public enum PaymentStatus: String, Codable, Sendable {
    case approved, declined, insufficientFunds, cancelled
}

public struct Payment: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var method: PaymentMethod
    /// Amount applied to the check (excludes tip and change).
    public var amount: Money
    public var tip: Money
    /// Cash handed over (cash only).
    public var tendered: Money?
    public var change: Money
    public var status: PaymentStatus
    public var cardLast4: String?
    public var authCode: String?
    public var createdAt: Date
    public var refundedAmount: Money

    public init(id: String = UUID().uuidString, method: PaymentMethod, amount: Money, tip: Money = .zero,
                tendered: Money? = nil, change: Money = .zero, status: PaymentStatus = .approved,
                cardLast4: String? = nil, authCode: String? = nil, createdAt: Date = Date()) {
        self.id = id; self.method = method; self.amount = amount; self.tip = tip; self.tendered = tendered
        self.change = change; self.status = status; self.cardLast4 = cardLast4; self.authCode = authCode
        self.createdAt = createdAt; self.refundedAmount = .zero
    }

    public var refundable: Money { status == .approved ? amount - refundedAmount : .zero }
}

public struct Refund: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var paymentId: String
    public var method: PaymentMethod
    public var amount: Money
    public var reason: String
    public var lineIds: [String]
    public var approvedBy: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, paymentId: String, method: PaymentMethod, amount: Money, reason: String,
                lineIds: [String] = [], approvedBy: String, createdAt: Date = Date()) {
        self.id = id; self.paymentId = paymentId; self.method = method; self.amount = amount; self.reason = reason
        self.lineIds = lineIds; self.approvedBy = approvedBy; self.createdAt = createdAt
    }
}

/// Result of processing cash tender against a balance.
public struct CashTenderResult: Hashable, Sendable {
    public var applied: Money
    public var change: Money
    public var remainingBalance: Money
}

public enum CashMath {
    /// Applies a cash tender to a balance. Short tenders apply partially and leave a remaining balance.
    public static func tender(_ tendered: Money, against balance: Money) throws -> CashTenderResult {
        guard tendered.isPositive, !balance.isNegative else { throw POSError.invalidAmount }
        let applied = min(tendered, balance)
        return CashTenderResult(applied: applied, change: tendered - applied, remainingBalance: balance - applied)
    }

    /// Quick tender buttons: Exact, then the next round dollar and bills that cover the balance.
    public static func quickTenders(for due: Money) -> [Money] {
        guard due.isPositive else { return [] }
        var result: [Money] = [due]
        let nextDollar = Money(cents: ((due.cents + 99) / 100) * 100)
        if nextDollar != due { result.append(nextDollar) }
        for bill in [5, 10, 20, 50, 100] {
            let b = Money(dollars: bill)
            if b > due && !result.contains(b) { result.append(b) }
        }
        return result
    }

    /// Denomination breakdown for making change, largest bills first.
    public static func changeBreakdown(_ change: Money) -> [(Money, Int)] {
        var rem = change.cents
        var out: [(Money, Int)] = []
        for d in [10000, 5000, 2000, 1000, 500, 100, 25, 10, 5, 1] where rem >= d {
            out.append((Money(cents: d), rem / d)); rem %= d
        }
        return out
    }
}

/// Manager-configured outcome for simulated card transactions.
public enum PaymentScenario: String, Codable, CaseIterable, Sendable, Identifiable {
    case alwaysApprove, alwaysDecline, insufficientFunds, customerCancels, random
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .alwaysApprove: return "Always Approve"
        case .alwaysDecline: return "Always Decline"
        case .insufficientFunds: return "Insufficient Funds"
        case .customerCancels: return "Customer Cancels"
        case .random: return "Random (80% approve)"
        }
    }
}

public enum PaymentSimulator {
    /// Simulates an authorization. Never contacts a processor. `roll` (0..<100) is injectable for tests.
    public static func authorize(method: PaymentMethod, amount: Money, tip: Money, scenario: PaymentScenario,
                                 roll: Int = Int.random(in: 0..<100)) -> Payment {
        let status: PaymentStatus
        if method.isCash {
            status = .approved
        } else {
            switch scenario {
            case .alwaysApprove: status = .approved
            case .alwaysDecline: status = .declined
            case .insufficientFunds: status = .insufficientFunds
            case .customerCancels: status = .cancelled
            case .random:
                status = roll < 80 ? .approved : (roll < 90 ? .declined : (roll < 95 ? .insufficientFunds : .cancelled))
            }
        }
        let last4 = method.isCash ? nil : String(format: "%04d", (amount.cents * 7 + 1234) % 10000)
        let auth = status == .approved && !method.isCash ? String(format: "SIM%03d", (amount.cents + tip.cents) % 1000) : nil
        return Payment(method: method, amount: amount, tip: tip, status: status, cardLast4: last4, authCode: auth)
    }

    public static func message(for status: PaymentStatus) -> String {
        switch status {
        case .approved: return "Approved"
        case .declined: return "Card declined. Ask for another form of payment."
        case .insufficientFunds: return "Declined: insufficient funds."
        case .cancelled: return "Transaction cancelled by customer."
        }
    }
}
