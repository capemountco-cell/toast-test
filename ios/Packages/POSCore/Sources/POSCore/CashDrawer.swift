import Foundation

public struct DrawerEvent: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case cashSale, cashRefund, paidIn, paidOut, cashTip, noSale
        public var label: String {
            switch self {
            case .cashSale: return "Cash Sale"
            case .cashRefund: return "Cash Refund"
            case .paidIn: return "Paid In"
            case .paidOut: return "Paid Out"
            case .cashTip: return "Cash Tip"
            case .noSale: return "No Sale"
            }
        }
        /// Direction of the cash movement in the drawer.
        public var sign: Int {
            switch self {
            case .cashSale, .paidIn: return 1
            case .cashRefund, .paidOut: return -1
            // Cash tips are paid out to staff, so they leave the drawer; tracked for reporting.
            case .cashTip: return 0
            case .noSale: return 0
            }
        }
    }
    public var id: String
    public var kind: Kind
    public var amount: Money
    public var note: String
    public var orderId: String?
    public var employeeName: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, kind: Kind, amount: Money, note: String = "", orderId: String? = nil,
                employeeName: String, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.amount = amount; self.note = note; self.orderId = orderId
        self.employeeName = employeeName; self.createdAt = createdAt
    }
}

/// A cash drawer shift: opened with a starting bank, closed with a blind count.
public struct DrawerShift: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var openedBy: String
    public var openedAt: Date
    public var openingBalance: Money
    public var events: [DrawerEvent]
    public var closedBy: String?
    public var closedAt: Date?
    public var countedBalance: Money?
    public var closingNote: String
    public var version: Int

    public init(id: String = UUID().uuidString, openedBy: String, openingBalance: Money, openedAt: Date = Date()) {
        self.id = id; self.openedBy = openedBy; self.openedAt = openedAt; self.openingBalance = openingBalance
        self.events = []; self.closingNote = ""; self.version = 1
    }

    public var isOpen: Bool { closedAt == nil }
    public func total(_ kind: DrawerEvent.Kind) -> Money { events.filter { $0.kind == kind }.map(\.amount).sum() }
    public var cashSales: Money { total(.cashSale) }
    public var cashRefunds: Money { total(.cashRefund) }
    public var paidIns: Money { total(.paidIn) }
    public var paidOuts: Money { total(.paidOut) }
    public var cashTips: Money { total(.cashTip) }

    /// Opening + sales + paid-ins - refunds - paid-outs.
    public var expectedBalance: Money {
        events.reduce(openingBalance) { $0 + $1.amount * $1.kind.sign }
    }

    /// Positive = over, negative = short. nil until counted.
    public var discrepancy: Money? { countedBalance.map { $0 - expectedBalance } }

    public mutating func record(_ event: DrawerEvent) throws {
        guard isOpen else { throw POSError.drawerNotOpen }
        guard !event.amount.isNegative else { throw POSError.invalidAmount }
        events.append(event)
        version += 1
    }

    public mutating func close(counted: Money, by name: String, note: String = "", at now: Date = Date()) throws {
        guard isOpen else { throw POSError.drawerNotOpen }
        guard !counted.isNegative else { throw POSError.invalidAmount }
        countedBalance = counted
        closedBy = name
        closedAt = now
        closingNote = note
        version += 1
    }
}

/// End-of-day summary computed from orders and drawer shifts.
public struct EndOfDayReport: Hashable, Sendable {
    public var periodStart: Date
    public var periodEnd: Date
    public var grossSales: Money
    public var discounts: Money
    public var netSales: Money
    public var tax: Money
    public var tips: Money
    public var refunds: Money
    public var voidsCount: Int
    public var voidsAmount: Money
    public var cashSales: Money
    public var cardSales: Money
    public var otherSales: Money
    public var salesByMethod: [String: Money]
    public var transactionCount: Int
    public var averageOrderValue: Money
    public var openingBalance: Money
    public var expectedClosing: Money
    public var actualClosing: Money?
    public var discrepancy: Money?
    public var paidIns: Money
    public var paidOuts: Money
    public var openChecks: Int
    public var itemsSold: [(name: String, quantity: Int, sales: Money)]

    public static func == (l: EndOfDayReport, r: EndOfDayReport) -> Bool {
        l.periodStart == r.periodStart && l.periodEnd == r.periodEnd && l.grossSales == r.grossSales && l.netSales == r.netSales
    }
    public func hash(into h: inout Hasher) { h.combine(periodStart); h.combine(grossSales) }
}

public enum ReportBuilder {
    public static func endOfDay(orders: [Order], shifts: [DrawerShift], from start: Date, to end: Date) -> EndOfDayReport {
        let inPeriod = orders.filter { ($0.closedAt ?? $0.voidedAt ?? $0.createdAt) >= start && ($0.closedAt ?? $0.voidedAt ?? $0.createdAt) < end }
        let closed = inPeriod.filter { $0.status == .closed }
        let voided = inPeriod.filter { $0.status == .voided }
        let open = orders.filter { $0.status == .open }

        var gross = Money.zero, disc = Money.zero, tax = Money.zero, tips = Money.zero, refunds = Money.zero
        var cash = Money.zero, card = Money.zero, other = Money.zero
        var byMethod: [String: Money] = [:]
        var items: [String: (Int, Money)] = [:]
        for o in closed {
            let t = o.totals
            gross += t.subtotal; disc += t.discountTotal; tax += t.tax; tips += o.tipTotal
            refunds += o.refundedTotal
            for p in o.approvedPayments {
                byMethod[p.method.label, default: .zero] += p.amount
                if p.method.isCash { cash += p.amount } else if p.method.isCard { card += p.amount } else { other += p.amount }
            }
            for l in o.activeLines {
                let cur = items[l.name] ?? (0, .zero)
                items[l.name] = (cur.0 + l.quantity, cur.1 + l.netTotal)
            }
        }
        let net = gross - disc - refunds
        let count = closed.count
        let shiftsInPeriod = shifts.filter { $0.openedAt < end && ($0.closedAt ?? end) >= start }
        let opening = shiftsInPeriod.map(\.openingBalance).sum()
        let expected = shiftsInPeriod.map(\.expectedBalance).sum()
        let counted: Money? = shiftsInPeriod.isEmpty || shiftsInPeriod.contains { $0.countedBalance == nil } ? nil : shiftsInPeriod.compactMap(\.countedBalance).sum()
        return EndOfDayReport(
            periodStart: start, periodEnd: end, grossSales: gross, discounts: disc, netSales: net, tax: tax, tips: tips,
            refunds: refunds, voidsCount: voided.count, voidsAmount: voided.map { $0.totals.total }.sum(),
            cashSales: cash, cardSales: card, otherSales: other, salesByMethod: byMethod, transactionCount: count,
            averageOrderValue: count > 0 ? Money(cents: Rate.roundDiv((gross - disc).cents, count)) : .zero,
            openingBalance: opening, expectedClosing: expected, actualClosing: counted,
            discrepancy: counted.map { $0 - expected },
            paidIns: shiftsInPeriod.map(\.paidIns).sum(), paidOuts: shiftsInPeriod.map(\.paidOuts).sum(),
            openChecks: open.count,
            itemsSold: items.map { (name: $0.key, quantity: $0.value.0, sales: $0.value.1) }.sorted { $0.quantity > $1.quantity })
    }
}
