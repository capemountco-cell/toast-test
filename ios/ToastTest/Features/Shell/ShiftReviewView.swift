import SwiftUI
import POSCore

/// End-of-shift review: a summary of what the signed-in employee took today on the left,
/// and the close-out steps (close checks, declare tips, clock out) on the right.
struct ShiftReviewView: View {
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.pos) private var c
    @State private var clock = Timeclock.shared
    @State private var declaredTips = Money.zero
    @State private var editingTips = false
    @State private var tipsDeclared = false

    private var me: Employee? { store.currentEmployee }

    private var myOrders: [Order] {
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? Date()
        _ = store.ordersRevision
        return store.orders(matching: .init(from: start, to: end)).filter { $0.employeeId == me?.id }
    }

    private var openChecks: [Order] { myOrders.filter { $0.status == .open } }
    private var closedChecks: [Order] { myOrders.filter { $0.status == .closed } }
    private var payments: [Payment] { closedChecks.flatMap(\.approvedPayments) + openChecks.flatMap(\.approvedPayments) }
    private var cashCollected: Money { payments.filter { $0.method.isCash }.map(\.amount).sum() }
    private var nonCashSales: Money { payments.filter { !$0.method.isCash }.map(\.amount).sum() }
    private var nonCashTips: Money { payments.filter { !$0.method.isCash }.map(\.tip).sum() }
    private var cashTips: Money { payments.filter { $0.method.isCash }.map(\.tip).sum() }
    private var netSales: Money { closedChecks.map { $0.totals.subtotal - $0.totals.itemDiscounts - $0.totals.orderDiscounts }.sum() }
    /// Positive: employee owes the restaurant cash. Negative: restaurant owes the employee tips.
    private var cashDue: Money { cashCollected - nonCashTips }

    var body: some View {
        let wide = sizeClass == .regular
        ScrollView {
            if wide {
                HStack(alignment: .top, spacing: 16) {
                    report.frame(maxWidth: .infinity)
                    steps.frame(width: 380)
                }
                .padding(16)
            } else {
                VStack(spacing: 16) { steps; report }.padding(12)
            }
        }
        .background(c.screen)
        .sheet(isPresented: $editingTips) {
            AmountEditorSheet(title: "Declare cash tips", initialCents: declaredTips.cents, maxCents: 1_000_000) { declaredTips = Money(cents: $0); tipsDeclared = true }
        }
    }

    // MARK: Report

    private var report: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(me?.name ?? "") · \(Date().formatted(date: .abbreviated, time: .omitted))")
                .font(.headline).foregroundStyle(c.text).padding(14)
            row("Net sales", netSales, id: "shift.netSales")
            row("Closed checks", count: closedChecks.count)
            row("Open checks", count: openChecks.count, id: "shift.openCount")
            section("Payments")
            row("Cash collected", cashCollected, id: "shift.cash")
            row("Card & other", nonCashSales)
            section("Tips")
            row("Non-cash tips", nonCashTips, id: "shift.cardTips")
            row("Cash tips on checks", cashTips)
            if tipsDeclared { row("Declared cash tips", declaredTips) }
            section("Settle up")
            HStack {
                Text(cashDue.isNegative ? "Owed to you" : "You owe").font(.title3.bold())
                Spacer()
                Text((cashDue.isNegative ? Money.zero - cashDue : cashDue).display).font(.title3.bold())
                    .accessibilityIdentifier("shift.due")
            }
            .foregroundStyle(c.text).padding(14)
            Text("Cash collected minus non-cash tips. Hand this to your manager when you check out.")
                .font(.footnote).foregroundStyle(c.textDim).padding([.horizontal, .bottom], 14)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(c.pane))
    }

    private func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.caption.bold()).foregroundStyle(c.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 8).background(c.paneHeader)
    }

    private func row(_ label: String, _ value: Money, id: String? = nil) -> some View {
        rowView(label, value.display, id: id)
    }

    private func row(_ label: String, count: Int, id: String? = nil) -> some View {
        rowView(label, "\(count)", id: id)
    }

    private func rowView(_ label: String, _ value: String, id: String?) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).monospacedDigit().accessibilityIdentifier(id ?? "shift.\(label)")
        }
        .foregroundStyle(c.text).padding(.horizontal, 14).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(c.divider).frame(height: 1) }
    }

    // MARK: Steps

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Close out your shift").font(.title3.bold()).foregroundStyle(c.text)
            step(1, "Close your checks", done: openChecks.isEmpty,
                 detail: openChecks.isEmpty ? "All checks are closed." : "\(openChecks.count) check(s) still open.") {
                Button("View open checks") { nav.go(.checks) }.posKey(.outline, height: 44)
                    .accessibilityIdentifier("shift.viewChecks")
            }
            step(2, "Declare cash tips", done: tipsDeclared,
                 detail: tipsDeclared ? "Declared \(declaredTips.display)." : "Enter the cash tips you kept.") {
                Button(tipsDeclared ? "Edit" : "Declare tips") { editingTips = true }.posKey(.outline, height: 44)
                    .accessibilityIdentifier("shift.declareTips")
            }
            step(3, "Print your shift review", done: false, detail: "Give the printout to your manager with any cash owed.") {
                Button("Print") { printReview() }.posKey(.outline, height: 44)
                    .accessibilityIdentifier("shift.print")
            }
            step(4, "Clock out", done: me.map { clock.status($0) == .out } ?? false,
                 detail: clockDetail) {
                Button("Clock out") { clockOut() }
                    .posKey(.primary, height: 44)
                    .disabled(!openChecks.isEmpty || me.map { clock.status($0) == .out } ?? true)
                    .accessibilityIdentifier("shift.clockOut")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(c.pane))
    }

    private var clockDetail: String {
        guard let me, let p = clock.punch(me) else { return "You're not clocked in." }
        return "Clocked in as \(p.job) at \(p.clockedInAt.formatted(date: .omitted, time: .shortened))."
    }

    private func step<A: View>(_ n: Int, _ title: String, done: Bool, detail: String, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? c.success : c.chip).frame(width: 28, height: 28)
                if done { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                else { Text("\(n)").font(.caption.bold()).foregroundStyle(c.text) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).foregroundStyle(c.text)
                Text(detail).font(.subheadline).foregroundStyle(c.textDim)
                action()
            }
        }
    }

    private func printReview() {
        store.audit(.login, detail: "\(me?.name ?? "") printed shift review", amount: cashDue)
        store.setMessage("Shift review sent to printer", .success)
    }

    private func clockOut() {
        guard let me else { return }
        clock.clockOut(me, store: store)
        nav.switchUser(store)
    }
}
