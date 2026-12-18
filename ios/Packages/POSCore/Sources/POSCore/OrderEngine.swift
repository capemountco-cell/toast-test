import Foundation

/// All check mutations live here so the UI, tests, and training evaluator share one source of truth.
public enum OrderEngine {
    static func touch(_ order: inout Order, _ now: Date = Date()) {
        order.updatedAt = now
        order.version += 1
    }

    static func requireOpen(_ order: Order) throws {
        guard order.status == .open else { throw POSError.orderNotOpen }
    }

    @discardableResult
    public static func add(_ line: OrderLine, to order: inout Order) throws -> OrderLine {
        try requireOpen(order)
        order.lines.append(line)
        touch(&order)
        return line
    }

    /// Replaces an unsent line after editing on the modifier screen. Size is replaced, never stacked.
    public static func replace(lineId: String, with line: OrderLine, in order: inout Order) throws {
        try requireOpen(order)
        guard let idx = order.lines.firstIndex(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        var l = line
        l.id = lineId
        l.discount = order.lines[idx].discount
        l.sentAt = order.lines[idx].sentAt
        order.lines[idx] = l
        touch(&order)
    }

    public static func setQuantity(_ qty: Int, lineId: String, in order: inout Order) throws {
        try requireOpen(order)
        guard let idx = order.lines.firstIndex(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        guard qty >= 1 else { throw POSError.invalidAmount }
        order.lines[idx].quantity = qty
        order.lines[idx].selection.quantity = qty
        touch(&order)
    }

    @discardableResult
    public static func duplicate(lineId: String, in order: inout Order) throws -> OrderLine {
        try requireOpen(order)
        guard let src = order.lines.first(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        var copy = src
        copy.id = UUID().uuidString
        copy.sentAt = nil
        copy.isVoided = false
        copy.voidReason = nil
        order.lines.append(copy)
        touch(&order)
        return copy
    }

    /// Unsent lines are deleted; sent lines must be voided with a reason (kitchen already has them).
    public static func remove(lineId: String, in order: inout Order) throws {
        try requireOpen(order)
        guard let idx = order.lines.firstIndex(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        guard !order.lines[idx].isSent else { throw POSError.alreadySent }
        order.lines.remove(at: idx)
        touch(&order)
    }

    public static func voidLine(lineId: String, reason: String, in order: inout Order) throws {
        try requireOpen(order)
        guard let idx = order.lines.firstIndex(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        order.lines[idx].isVoided = true
        order.lines[idx].voidReason = reason
        touch(&order)
    }

    public static func applyLineDiscount(_ discount: Discount?, lineId: String, in order: inout Order) throws {
        try requireOpen(order)
        guard let idx = order.lines.firstIndex(where: { $0.id == lineId }) else { throw POSError.lineNotFound }
        order.lines[idx].discount = discount
        touch(&order)
    }

    public static func applyOrderDiscount(_ discount: Discount, to order: inout Order) throws {
        try requireOpen(order)
        order.orderDiscounts.append(discount)
        touch(&order)
    }

    public static func removeOrderDiscount(id: String, from order: inout Order) throws {
        try requireOpen(order)
        order.orderDiscounts.removeAll { $0.id == id }
        touch(&order)
    }

    /// Fires unsent items to the kitchen/bar. Returns the lines that were sent (for the kitchen chit).
    @discardableResult
    public static func send(_ order: inout Order, at now: Date = Date()) throws -> [OrderLine] {
        try requireOpen(order)
        guard !order.activeLines.isEmpty else { throw POSError.orderEmpty }
        var sent: [OrderLine] = []
        for i in order.lines.indices where order.lines[i].sentAt == nil && !order.lines[i].isVoided {
            order.lines[i].sentAt = now
            sent.append(order.lines[i])
        }
        order.isHeld = false
        touch(&order, now)
        return sent
    }

    public static func hold(_ order: inout Order) throws {
        try requireOpen(order)
        order.isHeld = true
        touch(&order)
    }

    /// Records a cash payment. Short tenders are allowed as partial payments; the check stays open.
    @discardableResult
    /// `portion` limits how much of the balance this tender covers (split payments); change is computed against it.
    public static func payCash(tendered: Money, tip: Money = .zero, portion: Money? = nil, on order: inout Order) throws -> Payment {
        try requireOpen(order)
        guard !order.activeLines.isEmpty else { throw POSError.orderEmpty }
        let r = try CashMath.tender(tendered, against: min(portion ?? order.balanceDue, order.balanceDue))
        let p = Payment(method: .cash, amount: r.applied, tip: tip, tendered: tendered, change: r.change)
        order.payments.append(p)
        touch(&order)
        return p
    }

    /// Adds an already-authorized simulated payment. Declined attempts are kept for the audit trail.
    public static func record(_ payment: Payment, on order: inout Order) throws {
        try requireOpen(order)
        guard payment.amount.isPositive else { throw POSError.invalidAmount }
        if payment.status == .approved && payment.amount > order.balanceDue { throw POSError.overpayment }
        order.payments.append(payment)
        touch(&order)
    }

    public static func canClose(_ order: Order) -> Bool {
        order.status == .open && !order.activeLines.isEmpty && order.balanceDue.isZero
    }

    public static func close(_ order: inout Order, at now: Date = Date()) throws {
        try requireOpen(order)
        guard !order.activeLines.isEmpty else { throw POSError.orderEmpty }
        let bal = order.balanceDue
        guard bal.isZero else { throw POSError.balanceRemaining(bal) }
        for i in order.lines.indices where order.lines[i].sentAt == nil { order.lines[i].sentAt = now }
        order.status = .closed
        order.isHeld = false
        order.closedAt = now
        touch(&order, now)
    }

    /// Re-opens a closed check that has no refunds so it can be corrected (payments are kept).
    public static func reopen(_ order: inout Order) throws {
        guard order.status == .closed, order.refunds.isEmpty else { throw POSError.orderNotOpen }
        order.status = .open
        order.closedAt = nil
        touch(&order)
    }

    public static func void(_ order: inout Order, reason: String, by manager: String, at now: Date = Date()) throws {
        guard order.status != .voided, order.refunds.isEmpty else { throw POSError.orderNotOpen }
        order.status = .voided
        order.voidReason = reason
        order.voidedBy = manager
        order.voidedAt = now
        touch(&order, now)
    }

    /// Refunds against approved payments, newest first, never beyond what was paid.
    @discardableResult
    public static func refund(amount: Money, reason: String, lineIds: [String] = [], by manager: String,
                              on order: inout Order, at now: Date = Date()) throws -> [Refund] {
        guard order.status == .closed else { throw POSError.orderNotOpen }
        guard amount.isPositive else { throw POSError.invalidAmount }
        let refundable = order.payments.map(\.refundable).sum()
        guard amount <= refundable else { throw POSError.refundExceedsPaid(refundable) }
        var remaining = amount
        var made: [Refund] = []
        for i in order.payments.indices.reversed() where remaining.isPositive {
            let avail = order.payments[i].refundable
            guard avail.isPositive else { continue }
            let take = min(avail, remaining)
            order.payments[i].refundedAmount += take
            let r = Refund(paymentId: order.payments[i].id, method: order.payments[i].method, amount: take,
                           reason: reason, lineIds: lineIds, approvedBy: manager, createdAt: now)
            order.refunds.append(r)
            made.append(r)
            remaining -= take
        }
        touch(&order, now)
        return made
    }

    /// Refund value for specific lines: their share of the total, including proportional tax.
    public static func refundValue(forLines lineIds: Set<String>, in order: Order) -> Money {
        let t = order.totals
        let lines = order.activeLines.filter { lineIds.contains($0.id) }
        let afterItem = t.subtotal - t.itemDiscounts
        guard afterItem.isPositive else { return .zero }
        let net = lines.map(\.netTotal).sum()
        return Money(cents: Rate.roundDiv(net.cents * t.total.cents, afterItem.cents))
    }

    /// Moves lines into a brand-new check (split check). Only unpaid checks can be split.
    public static func split(lineIds: Set<String>, from order: inout Order, newNumber: Int) throws -> Order {
        try requireOpen(order)
        guard order.amountPaid.isZero else { throw POSError.balanceRemaining(order.balanceDue) }
        let moving = order.lines.filter { lineIds.contains($0.id) }
        guard !moving.isEmpty, moving.count < order.lines.count else { throw POSError.lineNotFound }
        var newOrder = Order(number: newNumber, diningOption: order.diningOption, employeeId: order.employeeId,
                             employeeName: order.employeeName, taxRate: order.taxRate, taxInclusive: order.taxInclusive,
                             deviceId: order.deviceId)
        newOrder.tableName = order.tableName
        newOrder.customerName = order.customerName
        newOrder.lines = moving
        newOrder.splitFromOrderId = order.id
        newOrder.trainingSessionId = order.trainingSessionId
        order.lines.removeAll { lineIds.contains($0.id) }
        touch(&order)
        return newOrder
    }
}
