import SwiftUI
import POSCore

/// Check management: open / closed / voided / refunded checks with search and filters.
struct ChecksView: View {
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @State private var tab = "open"
    @State private var search = ""
    @State private var range = DateRange.today
    @State private var method: String? = nil
    @State private var selected: Order?

    enum DateRange: String, CaseIterable, Identifiable {
        case today, yesterday, week, all
        var id: String { rawValue }
        var label: String { ["today": "Today", "yesterday": "Yesterday", "week": "Last 7 Days", "all": "All Dates"][rawValue]! }
        func bounds(_ tz: TimeZone) -> (Date, Date)? {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let start = cal.startOfDay(for: Date())
            switch self {
            case .today: return (start, cal.date(byAdding: .day, value: 1, to: start)!)
            case .yesterday: return (cal.date(byAdding: .day, value: -1, to: start)!, start)
            case .week: return (cal.date(byAdding: .day, value: -6, to: start)!, cal.date(byAdding: .day, value: 1, to: start)!)
            case .all: return nil
            }
        }
    }

    var results: [Order] {
        _ = store.ordersRevision
        let b = range.bounds(store.settings.timeZone)
        return store.orders(matching: .init(status: tab, search: search, from: tab == "open" ? nil : b?.0, to: tab == "open" ? nil : b?.1, paymentMethod: method))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Theme.Space.s) {
                Picker("Status", selection: $tab) {
                    Text("Open").tag("open"); Text("Closed").tag("closed"); Text("Voided").tag("voided"); Text("Refunded").tag("refunded")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("checks.tab")
                HStack(spacing: Theme.Space.s) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.textSecondary)
                        TextField("Search # / employee / customer / table", text: $search)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("checks.search")
                    }
                    .padding(.horizontal, Theme.Space.s)
                    .frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.surface))
                    Menu {
                        ForEach(DateRange.allCases) { r in Button(r.label) { range = r } }
                    } label: { Label(range.label, systemImage: "calendar").frame(minHeight: 44) }
                        .disabled(tab == "open")
                        .accessibilityIdentifier("checks.range")
                    Menu {
                        Button("All Payments") { method = nil }
                        ForEach(store.settings.enabledPaymentMethods) { m in Button(m.label) { method = m.label } }
                    } label: { Label(method ?? "Payment", systemImage: "creditcard").frame(minHeight: 44) }
                }
            }
            .padding(Theme.Space.m)
            .background(Theme.Palette.surface)
            let rows = results
            if rows.isEmpty {
                EmptyStateView(systemImage: "doc.text.magnifyingglass", title: "No checks", message: search.isEmpty ? "Nothing here for this filter yet." : "No checks match “\(search)”.")
            } else {
                List(rows) { o in
                    Button { selected = o } label: { CheckRow(order: o) }
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .accessibilityIdentifier("check.row.\(o.number)")
                }
                .listStyle(.plain)
            }
        }
        .sheet(item: $selected) { o in
            CheckDetailView(orderId: o.id) { resumeId in
                selected = nil
                nav.resumeOrderId = resumeId
                nav.screen = .order
            }
        }
    }
}

struct CheckRow: View {
    var order: Order
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("#\(order.number)").font(.headline)
                    if !order.customerName.isEmpty { Text(order.customerName).font(.subheadline) }
                    if !order.tableName.isEmpty { Text("Table \(order.tableName)").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary) }
                }
                Text("\(order.employeeName) · \(order.diningOption.label) · \((order.closedAt ?? order.createdAt).formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                if !order.paymentMethodsSummary.isEmpty {
                    Text(order.paymentMethodsSummary).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(order.totals.total.display).font(Theme.Font.money)
                Text(order.displayStatus).font(.caption.bold())
                    .foregroundStyle(order.status == .voided ? Theme.Palette.danger : (order.refundedTotal.isPositive ? Theme.Palette.warning : Theme.Palette.textSecondary))
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: Theme.minTouch)
    }
}

struct CheckDetailView: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var orderId: String
    var onResume: (String) -> Void
    @State private var order: Order?
    @State private var approval: ApprovalRequest?
    @State private var showVoidReason = false
    @State private var showRefund = false

    var body: some View {
        NavigationStack {
            Group {
                if let order {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Space.l) {
                            Text(ReceiptTextRenderer.render(ReceiptBuilder.build(order: order, settings: store.settings), columns: 42))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(Color.white)
                                .accessibilityIdentifier("checkDetail.receipt")
                            if order.status == .closed || order.status == .voided {
                                ReceiptActionsView(order: order, isReprint: true)
                            }
                            actions(order)
                            if order.voidReason != nil || !order.refunds.isEmpty {
                                SectionHeader(title: "Audit")
                                if let r = order.voidReason { Text("Voided by \(order.voidedBy ?? "?"): \(r)").font(.subheadline) }
                                ForEach(order.refunds) { r in
                                    Text("Refund \(r.amount.display) to \(r.method.label) by \(r.approvedBy): \(r.reason)").font(.subheadline)
                                }
                            }
                        }
                        .padding()
                    }
                    .background(Theme.Palette.canvas)
                } else {
                    EmptyStateView(systemImage: "exclamationmark.triangle", title: "Check not found", message: "It may have been reset or removed by sync.")
                }
            }
            .navigationTitle(order.map { "Check #\($0.number) · \($0.displayStatus)" } ?? "Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("checkDetail.done") } }
        }
        .onAppear { order = store.order(id: orderId) }
        .managerApproval($approval)
        .sheet(isPresented: $showVoidReason) {
            ReasonSheet(title: "Void Check", reasons: ["Entered in error", "Customer walked out", "Test transaction", "Duplicate check"]) { reason in
                let perform: (String) -> Void = { approver in
                    guard var o = order else { return }
                    do {
                        try OrderEngine.void(&o, reason: reason, by: approver)
                        // Reverse cash that was taken on this check.
                        let cash = o.approvedPayments.filter(\.method.isCash).map(\.amount).sum()
                        store.recordCashMovement(kind: .cashRefund, amount: cash, orderId: o.id, note: "Void #\(o.number)")
                        store.save(o)
                        store.audit(.void, detail: "Voided check #\(o.number): \(reason)", orderId: o.id, amount: o.totals.total, approver: approver)
                        order = o
                    } catch { store.setMessage(error.localizedDescription, .error) }
                }
                if let req = store.authorize(.void, reason: "Void check #\(order?.number ?? 0)", perform: perform) { approval = req }
            }
        }
        .sheet(isPresented: $showRefund) {
            if let order {
                RefundSheet(order: order) { amount, lineIds, reason in
                    let perform: (String) -> Void = { approver in
                        guard var o = self.order else { return }
                        do {
                            let refunds = try OrderEngine.refund(amount: amount, reason: reason, lineIds: lineIds, by: approver, on: &o)
                            for r in refunds where r.method.isCash {
                                store.recordCashMovement(kind: .cashRefund, amount: r.amount, orderId: o.id, note: reason)
                            }
                            store.save(o)
                            store.audit(.refund, detail: "Refunded \(amount.display) on #\(o.number): \(reason)", orderId: o.id, amount: amount, approver: approver)
                            self.order = o
                            store.setMessage("Refunded \(amount.display) (simulated)", .success)
                        } catch { store.setMessage(error.localizedDescription, .error) }
                    }
                    if let req = store.authorize(.refund, reason: "Refund \(amount.display) on #\(order.number)", perform: perform) { approval = req }
                }
            }
        }
    }

    @ViewBuilder
    func actions(_ order: Order) -> some View {
        VStack(spacing: Theme.Space.s) {
            switch order.status {
            case .open:
                Button("Resume Check") { onResume(order.id) }.posButton(.primary).accessibilityIdentifier("checkDetail.resume")
                Button("Void Check") { showVoidReason = true }.posButton(.destructive).accessibilityIdentifier("checkDetail.void")
            case .closed:
                Button("Refund") { showRefund = true }.posButton(.secondary)
                    .disabled(order.payments.map(\.refundable).sum().isZero)
                    .accessibilityIdentifier("checkDetail.refund")
                if order.refunds.isEmpty {
                    Button("Reopen Check") {
                        let perform: (String) -> Void = { approver in
                            guard var o = self.order else { return }
                            do {
                                try OrderEngine.reopen(&o)
                                store.save(o)
                                store.audit(.reopen, detail: "Reopened check #\(o.number)", orderId: o.id, approver: approver)
                                onResume(o.id)
                            } catch { store.setMessage(error.localizedDescription, .error) }
                        }
                        if let req = store.authorize(.reopen, reason: "Reopen check #\(order.number)", perform: perform) { approval = req }
                    }
                    .posButton(.secondary)
                    .accessibilityIdentifier("checkDetail.reopen")
                    Button("Void Check") { showVoidReason = true }.posButton(.destructive).accessibilityIdentifier("checkDetail.void")
                }
            case .voided:
                EmptyView()
            }
        }
    }
}

/// Full or partial refund: by selected items (incl. proportional tax) or by a typed amount.
struct RefundSheet: View {
    @Environment(\.dismiss) private var dismiss
    var order: Order
    var onRefund: (Money, [String], String) -> Void
    @State private var mode = 0
    @State private var selectedLines: Set<String> = []
    @State private var cents = 0
    @State private var reason = "Customer complaint"

    var refundable: Money { order.payments.map(\.refundable).sum() }
    var amount: Money {
        switch mode {
        case 0: return refundable
        case 1: return min(refundable, OrderEngine.refundValue(forLines: selectedLines, in: order))
        default: return min(refundable, Money(cents: cents))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Refund", selection: $mode) { Text("Full").tag(0); Text("Items").tag(1); Text("Amount").tag(2) }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("refund.mode")
                if mode == 1 {
                    Section("Items") {
                        ForEach(order.activeLines) { l in
                            Button {
                                if selectedLines.contains(l.id) { selectedLines.remove(l.id) } else { selectedLines.insert(l.id) }
                            } label: {
                                HStack {
                                    Image(systemName: selectedLines.contains(l.id) ? "checkmark.square.fill" : "square")
                                    Text("\(l.quantity) \(l.name)")
                                    Spacer()
                                    Text(l.netTotal.display).monospacedDigit()
                                }
                            }
                            .foregroundStyle(Theme.Palette.textPrimary)
                        }
                    }
                } else if mode == 2 {
                    Section("Amount") {
                        Text(Money(cents: cents).display).font(Theme.Font.display).frame(maxWidth: .infinity)
                        AmountKeypad(cents: $cents, maxCents: refundable.cents, idPrefix: "refund")
                    }
                }
                Section("Reason") {
                    Picker("Reason", selection: $reason) {
                        ForEach(["Customer complaint", "Wrong item", "Overcharged", "Quality issue", "Training exercise"], id: \.self) { Text($0) }
                    }
                }
                Section {
                    HStack { Text("Refund to original payment"); Spacer(); Text(amount.display).bold().monospacedDigit() }
                    Text("Refundable remaining: \(refundable.display)").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .navigationTitle("Refund #\(order.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Refund") {
                        let a = amount, ids = Array(selectedLines), r = reason
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { onRefund(a, ids, r) }
                    }
                    .disabled(!amount.isPositive)
                    .accessibilityIdentifier("refund.confirm")
                }
            }
        }
    }
}
