import SwiftUI
import POSCore

/// Checkout: payment type, cash keypad with quick tenders, simulated card flow with tips, split payments,
/// then change due and receipt options.
struct PaymentScreen: View {
    @Environment(POSStore.self) private var store
    @Environment(\.horizontalSizeClass) private var hSize
    @State var order: Order
    var onUpdate: (Order) -> Void
    var onFinished: () -> Void

    enum Phase: Equatable { case entry, processing, complete(change: Money) }

    @State private var method: PaymentMethod = .cash
    @State private var tenderCents = 0
    @State private var tipCents = 0
    @State private var tipChoice: Int? = nil // percent, -1 custom, nil none
    @State private var splitWays = 1
    @State private var customAmountCents: Int?
    @State private var phase: Phase = .entry
    @State private var declineMessage: String?
    @State private var showAmountEditor = false
    @State private var showCustomTip = false
    @State private var lastChange = Money.zero

    /// Amount this payment covers: custom partial amount, an even split share, or the whole balance.
    var portion: Money {
        if let c = customAmountCents { return min(Money(cents: c), order.balanceDue) }
        if splitWays > 1 {
            let remainingWays = max(1, splitWays - order.approvedPayments.count)
            return PricingEngine.evenSplit(order.balanceDue, ways: remainingWays).first ?? order.balanceDue
        }
        return order.balanceDue
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .complete(let change):
                    PaymentCompleteView(order: order, change: change, onDone: onFinished)
                default:
                    if hSize == .regular {
                        HStack(spacing: 0) {
                            CheckSummaryView(order: order).frame(width: 360).background(Theme.Palette.surface)
                            Divider()
                            paymentPanel
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: 0) {
                                CheckSummaryView(order: order, compact: true).background(Theme.Palette.surface)
                                paymentPanel
                            }
                        }
                    }
                }
            }
            .background(Theme.Palette.canvas)
            .navigationTitle(isComplete ? "Payment Complete" : "Payment · Check #\(order.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isComplete {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back to Check") { backToCheck() }.disabled(phase == .processing)
                            .accessibilityIdentifier("pay.back")
                    }
                }
            }
            .overlay { if phase == .processing { processingOverlay } }
            .alert("Payment Not Approved", isPresented: Binding(get: { declineMessage != nil }, set: { if !$0 { declineMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(declineMessage ?? "") }
            .sheet(isPresented: $showAmountEditor) {
                AmountEditorSheet(title: "Amount to Pay", initialCents: portion.cents, maxCents: order.balanceDue.cents) { c in
                    customAmountCents = c
                    splitWays = 1
                }
            }
            .sheet(isPresented: $showCustomTip) {
                AmountEditorSheet(title: "Custom Tip", initialCents: tipCents, maxCents: 100_000) { c in
                    tipCents = c
                    tipChoice = -1
                }
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    var isComplete: Bool { if case .complete = phase { return true } else { return false } }

    /// Leaving payment keeps any applied payments; the check stays open with its balance.
    func backToCheck() {
        onUpdate(order)
        dismiss()
    }

    var paymentPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Balance Due").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
                    Text(order.balanceDue.display).font(Theme.Font.display).accessibilityIdentifier("pay.balance")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("This Payment").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
                    Button { showAmountEditor = true } label: {
                        HStack(spacing: 4) { Text(portion.display).font(.title2.bold().monospacedDigit()); Image(systemName: "pencil") }
                    }
                    .accessibilityIdentifier("pay.portion")
                }
            }
            splitControl
            methodPicker
            if method.isCash { cashPanel } else { cardPanel }
        }
        .padding(Theme.Space.l)
    }

    var splitControl: some View {
        HStack(spacing: Theme.Space.s) {
            Text("Split").font(.subheadline.bold())
            ForEach([1, 2, 3, 4], id: \.self) { n in
                Button(n == 1 ? "Full" : "\(n) ways") {
                    splitWays = n
                    customAmountCents = nil
                }
                .posButton(splitWays == n && customAmountCents == nil ? .dark : .secondary, height: 40)
                .accessibilityIdentifier("split.\(n)")
            }
        }
    }

    var methodPicker: some View {
        let methods = store.settings.enabledPaymentMethods.isEmpty ? [PaymentMethod.cash] : store.settings.enabledPaymentMethods
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
            ForEach(methods) { m in
                Button {
                    Haptics.tap()
                    method = m
                    tenderCents = 0
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: icon(for: m)).font(.title3)
                        Text(m.label).font(.subheadline.bold())
                    }
                }
                .posButton(method == m ? .primary : .secondary, height: 64)
                .accessibilityIdentifier("pay.method.\(m.label)")
            }
        }
    }

    func icon(for m: PaymentMethod) -> String {
        switch m {
        case .cash: return "banknote"
        case .credit: return "creditcard"
        case .debit: return "creditcard.and.123"
        case .contactless: return "wave.3.right"
        case .giftCard: return "giftcard"
        case .custom: return "square.and.pencil"
        }
    }

    // MARK: Cash

    var cashPanel: some View {
        let tender = Money(cents: tenderCents)
        let change = max(.zero, tender - portion)
        let short = portion - tender
        return VStack(spacing: Theme.Space.m) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Cash Received").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
                    Text(tender.display).font(Theme.Font.display).accessibilityIdentifier("cash.received")
                }
                Spacer()
                VStack(alignment: .trailing) {
                    if tenderCents == 0 {
                        Text(" ").font(.subheadline)
                    } else if short.isPositive {
                        Text("Remaining after tender").font(.subheadline).foregroundStyle(Theme.Palette.warning)
                        Text(short.display).font(.title.bold().monospacedDigit()).foregroundStyle(Theme.Palette.warning)
                            .accessibilityIdentifier("cash.remaining")
                    } else {
                        Text("Change Due").font(.subheadline).foregroundStyle(Theme.Palette.success)
                        Text(change.display).font(.title.bold().monospacedDigit()).foregroundStyle(Theme.Palette.success)
                            .accessibilityIdentifier("cash.changePreview")
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    Button("Exact") { tenderCash(portion) }.posButton(.success, height: 52).frame(width: 96)
                        .accessibilityIdentifier("cash.exact")
                    ForEach(quickBills, id: \.self) { bill in
                        Button(bill.cents % 100 == 0 ? "$\(bill.cents / 100)" : bill.display) { tenderCents = bill.cents }
                            .posButton(.secondary, height: 52).frame(width: 88)
                            .accessibilityIdentifier("cash.quick.\(bill.cents)")
                    }
                }
            }
            AmountKeypad(cents: $tenderCents, idPrefix: "cash")
            Button {
                tenderCash(tender)
            } label: {
                Text(tenderCents == 0 ? "Enter Cash Received" : (short.isPositive ? "Apply \(tender.display) (Partial)" : "Tender \(tender.display)"))
            }
            .posButton(.primary, height: 60)
            .disabled(tenderCents == 0)
            .accessibilityIdentifier("cash.tender")
        }
    }

    /// Quick buttons: next whole dollar, then $5, $10, $20, $50, $100.
    var quickBills: [Money] {
        var out: [Money] = []
        let next = Money(cents: ((portion.cents + 99) / 100) * 100)
        if next != portion && next.isPositive { out.append(next) }
        for b in [5, 10, 20, 50, 100] where !out.contains(Money(dollars: b)) { out.append(Money(dollars: b)) }
        return out
    }

    func tenderCash(_ tendered: Money) {
        guard tendered.isPositive else { return }
        do {
            let p = try OrderEngine.payCash(tendered: tendered, portion: portion, on: &order)
            store.recordCashMovement(kind: .cashSale, amount: p.amount, orderId: order.id)
            lastChange = p.change
            Haptics.success()
            afterPayment()
        } catch {
            Haptics.error()
            store.setMessage(error.localizedDescription, .error)
        }
        tenderCents = 0
    }

    // MARK: Card / other

    var cardPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if store.settings.tipsEnabled {
                SectionHeader(title: "Tip")
                let suggestions = tipSuggestions
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                    Button("No Tip") { tipChoice = nil; tipCents = 0 }
                        .posButton(tipChoice == nil ? .dark : .secondary, height: 52).accessibilityIdentifier("tip.none")
                    ForEach(suggestions, id: \.0) { s in
                        let pct = s.0, amt = s.1
                        Button {
                            tipChoice = pct
                            tipCents = amt.cents
                        } label: {
                            VStack(spacing: 0) { Text("\(pct)%").bold(); Text(amt.display).font(.caption.monospacedDigit()) }
                        }
                        .posButton(tipChoice == pct ? .dark : .secondary, height: 52)
                        .accessibilityIdentifier("tip.\(pct)")
                    }
                    Button("Custom") { showCustomTip = true }
                        .posButton(tipChoice == -1 ? .dark : .secondary, height: 52).accessibilityIdentifier("tip.custom")
                }
            }
            HStack {
                Text("Charge").font(.headline)
                Spacer()
                Text((portion + Money(cents: tipCents)).display).font(.title2.bold().monospacedDigit())
            }
            Text(cardInstructions).font(.callout).foregroundStyle(Theme.Palette.textSecondary)
            Button {
                Task { await processCard() }
            } label: {
                Label(cardButtonTitle, systemImage: icon(for: method))
            }
            .posButton(.primary, height: 60)
            .accessibilityIdentifier("card.process")
            Text("Simulation only — no card data is collected and no money moves. Outcome: \(store.settings.paymentScenario.label).")
                .font(.footnote).foregroundStyle(Theme.Palette.textSecondary)
        }
    }

    var tipSuggestions: [(Int, Money)] {
        let base = portion
        return store.settings.tipPercents.map { ($0, base.applying(rate: .percent($0))) }
    }

    var cardInstructions: String {
        switch method {
        case .credit, .debit: return "Ask the guest to insert, swipe, or tap their card on the reader."
        case .contactless: return "Ask the guest to hold their phone or card near the reader."
        case .giftCard: return "Swipe or scan the gift card."
        case .custom(let n): return "Record a \(n) payment."
        case .cash: return ""
        }
    }

    var cardButtonTitle: String {
        if case .custom = method { return "Record \(method.label) Payment" }
        return "Process \(method.label) (Simulated)"
    }

    func processCard() async {
        let amount = portion
        let tip = Money(cents: tipCents)
        phase = .processing
        if case .custom = method {} else { try? await Task.sleep(nanoseconds: ProcessInfo.processInfo.arguments.contains("-UITestReset") ? 100_000_000 : 1_200_000_000) }
        var scenario = store.settings.paymentScenario
        if case .custom = method { scenario = .alwaysApprove }
        let p = PaymentSimulator.authorize(method: method, amount: amount, tip: tip, scenario: scenario)
        phase = .entry
        do {
            try OrderEngine.record(p, on: &order)
        } catch {
            store.setMessage(error.localizedDescription, .error)
            return
        }
        if p.status == .approved {
            Haptics.success()
            lastChange = .zero
            tipCents = 0
            tipChoice = nil
            afterPayment()
        } else {
            Haptics.error()
            onUpdate(order)
            store.save(order)
            declineMessage = PaymentSimulator.message(for: p.status)
            store.audit(.managerOverride, detail: "Simulated \(p.method.label) \(p.status.rawValue) on #\(order.number)", orderId: order.id, amount: amount)
        }
    }

    func afterPayment() {
        customAmountCents = nil
        if order.balanceDue.isZero {
            do {
                try OrderEngine.close(&order)
                store.save(order)
                onUpdate(order)
                store.handleClosed(order)
                autoPrint()
                phase = .complete(change: lastChange)
            } catch {
                store.setMessage(error.localizedDescription, .error)
            }
        } else {
            store.save(order)
            onUpdate(order)
            store.setMessage("Payment applied. Remaining balance \(order.balanceDue.display)", .info)
            if lastChange.isPositive { store.setMessage("Give change \(lastChange.display). Remaining balance \(order.balanceDue.display)", .info) }
        }
    }

    func autoPrint() {
        guard let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault && $0.autoPrintReceipts }) else { return }
        let receipt = ReceiptBuilder.build(order: order, settings: store.settings)
        let kick = printer.openDrawerOnCash && order.approvedPayments.contains { $0.method.isCash }
        Task {
            do { try await PrintService.shared.print(receipt, to: printer, kickDrawer: kick) }
            catch { store.setMessage("Receipt print failed: \(error.localizedDescription)", .error) }
        }
    }

    var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: Theme.Space.m) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Waiting for card reader…").font(.headline).foregroundStyle(.white)
                Text("Simulated transaction").font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
            .padding(Theme.Space.xl)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.commandBar))
        }
        .accessibilityIdentifier("card.processing")
    }
}

/// Left side of checkout: condensed check, totals, and payments applied so far.
struct CheckSummaryView: View {
    var order: Order
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Check #\(order.number) · \(order.diningOption.label)").font(.headline)
            if !compact {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(order.activeLines) { l in
                            HStack(alignment: .top) {
                                Text("\(l.quantity)").frame(width: 22, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(l.name)
                                    if let s = l.size { Text(s.displayName).font(.caption).foregroundStyle(Theme.Palette.textSecondary) }
                                    ForEach(l.modifiers) { m in Text(m.displayName).font(.caption).foregroundStyle(Theme.Palette.textSecondary) }
                                }
                                Spacer()
                                Text(l.netTotal.display).monospacedDigit()
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }
            Divider()
            let t = order.totals
            row("Subtotal", t.subtotal)
            if t.discountTotal.isPositive { row("Discounts", -t.discountTotal) }
            row("Tax", t.tax)
            row("Total", t.total, bold: true)
            ForEach(order.payments) { p in
                HStack {
                    Image(systemName: p.status == .approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(p.status == .approved ? Theme.Palette.success : Theme.Palette.danger)
                    Text(p.method.label + (p.cardLast4.map { " ••\($0)" } ?? "") + (p.status == .approved ? "" : " (\(p.status.rawValue))"))
                    Spacer()
                    Text(p.amount.display).monospacedDigit().strikethrough(p.status != .approved)
                }
                .font(.subheadline)
                if p.tip.isPositive { row("  Tip", p.tip) }
            }
        }
        .padding(Theme.Space.l)
    }

    func row(_ l: String, _ m: Money, bold: Bool = false) -> some View {
        HStack { Text(l); Spacer(); Text(m.display).monospacedDigit() }
            .font(bold ? .headline : .subheadline)
    }
}

struct AmountEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    @State var initialCents: Int
    var maxCents: Int
    var onSave: (Int) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.l) {
                Text(Money(cents: initialCents).display).font(Theme.Font.display).accessibilityIdentifier("amountEditor.value")
                AmountKeypad(cents: $initialCents, maxCents: maxCents, idPrefix: "amount")
                Button("Done") { onSave(initialCents); dismiss() }
                    .posButton(.primary, height: 56).disabled(initialCents <= 0 && title != "Custom Tip")
                    .accessibilityIdentifier("amountEditor.done")
            }
            .padding()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}
