import SwiftUI
import POSCore

/// Toast payment screen: check details (left), "Balance due" + amount tendered keypad with quick-cash keys
/// (middle), payment types (right). Card payments go to the guest-facing tip screen; every completed check
/// ends on the receipt-choice screen. All card activity is simulated.
struct PaymentView: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.pos) private var c
    var orderId: String

    enum Stage: Equatable {
        case entry
        case tip(method: PaymentMethod, amount: Money)
        case changeDue(Money)
        case receipt
        case thankYou(printed: Bool)
    }

    @State private var order: Order?
    @State private var stage: Stage = .entry
    @State private var tenderedCents = 0
    @State private var splitWays = 1
    @State private var processing = false
    @State private var declineMessage: String?
    @State private var showSplitPicker = false
    @State private var contactTarget: String?
    @State private var showPreview = false

    var body: some View {
        Group {
            if let order {
                switch stage {
                case .entry: entry(order)
                case let .tip(method, amount):
                    TipScreen(order: order, amount: amount, percents: store.settings.tipPercents) { tip in
                        Task { await processCard(method: method, amount: amount, tip: tip) }
                    } onCancel: { stage = .entry }
                case let .changeDue(change):
                    ChangeDueScreen(change: change, remaining: order.balanceDue) {
                        stage = order.status == .closed ? .receipt : .entry
                    }
                case .receipt:
                    ReceiptChoiceScreen { choice in receiptChosen(choice, order: order) }
                case let .thankYou(printed):
                    ThankYouScreen(printed: printed) { finish() }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(c.screen.ignoresSafeArea())
        .overlay { if processing { processingOverlay } }
        .onAppear {
            order = store.order(id: orderId)
            // Fast $$ arrives already paid: go straight to the receipt screen.
            if let o = order, o.balanceDue.isZero, o.amountPaid.isPositive { closeIfPaid() }
        }
        .alert("Payment not approved", isPresented: Binding(get: { declineMessage != nil }, set: { if !$0 { declineMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(declineMessage ?? "") }
        .confirmationDialog("Split evenly", isPresented: $showSplitPicker, titleVisibility: .visible) {
            ForEach(2...6, id: \.self) { n in Button("\(n) ways") { splitWays = n; tenderedCents = 0 } }
            if splitWays > 1 { Button("Don't split") { splitWays = 1 } }
        }
        .sheet(item: Binding(get: { contactTarget.map(PaymentTarget.init) }, set: { if $0 == nil { contactTarget = nil } })) { t in
            DigitalReceiptSheet(kind: t.id) { stage = .thankYou(printed: false) }
        }
        .sheet(isPresented: $showPreview, onDismiss: { stage = .thankYou(printed: false) }) {
            if let order { ReceiptPreviewView(receipt: ReceiptBuilder.build(order: order, settings: store.settings)) }
        }
    }

    // MARK: Amounts

    var portion: Money {
        guard let o = order else { return .zero }
        if splitWays > 1 {
            let remainingWays = max(1, splitWays - o.approvedPayments.count)
            return PricingEngine.evenSplit(o.balanceDue, ways: remainingWays).first ?? o.balanceDue
        }
        return o.balanceDue
    }

    var tendered: Money { Money(cents: tenderedCents) }

    /// Rounded-up quick cash keys, e.g. $33.18 → $34, $35, $40 (Toast shows three).
    var quickCash: [Money] {
        let due = portion.cents
        guard due > 0 else { return [] }
        var out: [Int] = []
        for step in [100, 500, 1000, 2000, 5000, 10000] {
            let v = ((due + step - 1) / step) * step
            if !out.contains(v) { out.append(v) }
            if out.count == 3 { break }
        }
        return out.map { Money(cents: $0) }
    }

    // MARK: Entry layout

    @ViewBuilder
    func entry(_ o: Order) -> some View {
        if hSize == .regular {
            HStack(alignment: .top, spacing: 18) {
                PaymentCheckPane(order: o) { backToCheck() }
                    .frame(width: 360)
                    .padding(.vertical, 12)
                VStack(alignment: .leading, spacing: 14) {
                    HStack { Spacer(); POSTopActions(showAllChecks: false) }.frame(minHeight: 50)
                    HStack(alignment: .top, spacing: 18) {
                        keypadColumn(o)
                        paymentTypes(o).frame(width: 260)
                            .padding(.top, 74)
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button { backToCheck() } label: { Image(systemName: "arrow.left").font(.system(size: 18, weight: .semibold)) }
                            .accessibilityIdentifier("pay.back")
                        Text("Ch. #\(o.number)").font(.system(size: 18, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(c.text)
                    keypadColumn(o)
                    paymentTypes(o)
                    PaymentTotalsBlock(order: o).padding(12).background(RoundedRectangle(cornerRadius: 10).fill(c.pane))
                }
                .padding(12)
            }
        }
    }

    func keypadColumn(_ o: Order) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Balance due: \(o.balanceDue.display)")
                .font(.system(size: hSize == .regular ? 30 : 24, weight: .bold).monospacedDigit())
                .foregroundStyle(c.text)
                .accessibilityIdentifier("pay.balance")
            if splitWays > 1 {
                Text("Split evenly \(splitWays) ways · this payment \(portion.display)")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(c.primary)
                    .accessibilityIdentifier("pay.splitInfo")
            }
            HStack {
                Text("Balance due")
                Spacer()
                Text("Amount tendered")
            }
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(c.text)
            HStack(spacing: 10) {
                Text(portion.display)
                    .font(.system(size: 16).monospacedDigit())
                    .frame(width: 100, height: 46)
                    .background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
                Text(tenderedCents == 0 ? "" : tendered.display)
                    .font(.system(size: 20).monospacedDigit())
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .trailing)
                    .padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 6).stroke(c.textDim, lineWidth: 1.5))
                    .accessibilityIdentifier("pay.tendered")
            }
            .foregroundStyle(c.text)
            keypad
            HStack(spacing: 8) {
                Button { showSplitPicker = true } label: { Label("Split evenly", systemImage: "arrow.triangle.branch") }
                    .posKey(.alt, height: 46).accessibilityIdentifier("pay.splitEvenly")
                Button { store.setMessage("Rewards aren't set up in this training store.", .info) } label: { Label("Rewards", systemImage: "star.square") }
                    .posKey(.alt, height: 46)
                Button { store.setMessage("No service charges are set up in this training store.", .info) } label: { Label("Service charge", systemImage: "doc.text") }
                    .posKey(.alt, height: 46)
            }
            .font(.system(size: 14))
            .labelStyle(.titleAndIcon)
        }
    }

    var keypad: some View {
        let quick = quickCash
        let rows: [[String]] = [["1", "2", "3", "q0"], ["4", "5", "6", "q1"], ["7", "8", "9", "q2"], ["C", "0", "00", "⌫"]]
        return VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { k in
                        if k.hasPrefix("q") {
                            let i = Int(k.dropFirst())!
                            if i < quick.count {
                                let m = quick[i]
                                Button { tenderCash(m) } label: {
                                    Text(m.cents % 100 == 0 ? "$\(m.cents / 100)" : m.display).font(.system(size: 26, weight: .semibold).monospacedDigit())
                                }
                                .posKey(.alt, height: 70)
                                .accessibilityIdentifier("cash.quick.\(m.cents)")
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 70)
                            }
                        } else {
                            Button { press(k) } label: {
                                if k == "⌫" { Image(systemName: "delete.left").font(.system(size: 24)) }
                                else { Text(k).font(.system(size: 28, weight: .medium)) }
                            }
                            .posKey(.key, height: 70)
                            .accessibilityIdentifier("key.\(k == "⌫" ? "delete" : k)")
                        }
                    }
                }
            }
        }
    }

    func press(_ k: String) {
        Haptics.tap()
        switch k {
        case "C": tenderedCents = 0
        case "⌫": tenderedCents /= 10
        case "00": if tenderedCents * 100 <= 99_999_99 { tenderedCents *= 100 }
        default: if let d = Int(k), tenderedCents * 10 + d <= 99_999_99 { tenderedCents = tenderedCents * 10 + d }
        }
    }

    func paymentTypes(_ o: Order) -> some View {
        let enabled = store.settings.enabledPaymentMethods
        let others = enabled.filter { ![PaymentMethod.credit, .cash, .giftCard].contains($0) }
        let cols = hSize == .regular ? 1 : 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
            if enabled.contains(.credit) || enabled.isEmpty {
                payType("Card", icon: "creditcard", id: "pay.card", primary: true) { startCard(.credit) }
            }
            if enabled.contains(.cash) || enabled.isEmpty {
                payType("Cash", icon: "banknote", id: "pay.cash", iconColor: c.success) { tenderCash(tenderedCents > 0 ? tendered : portion) }
            }
            if enabled.contains(.giftCard) {
                payType("Gift card", icon: "giftcard", id: "pay.giftCard", iconColor: Color(hex: 0xE5A50A)) { startCard(.giftCard) }
            }
            Menu {
                ForEach(others) { m in Button(m.label) { startCard(m) } }
                if others.isEmpty { Text("No other payment types set up") }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.right.circle")
                    Text("Other payments")
                    Spacer()
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(c.text)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(RoundedRectangle(cornerRadius: 6).fill(c.tileAlt))
            }
            .accessibilityIdentifier("pay.other")
        }
        .disabled(o.balanceDue.isZero)
    }

    func payType(_ title: String, icon: String, id: String, primary: Bool = false, iconColor: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(primary ? c.primaryText : (iconColor ?? c.text))
                Text(title)
                Spacer()
            }
            .font(.system(size: 16, weight: .medium))
        }
        .posKey(primary ? .primary : .alt, height: 60, alignment: .leading)
        .accessibilityIdentifier(id)
    }

    // MARK: Cash

    func tenderCash(_ amount: Money) {
        guard var o = order, amount.isPositive, o.balanceDue.isPositive else { return }
        do {
            let p = try OrderEngine.payCash(tendered: amount, portion: portion, on: &o)
            store.recordCashMovement(kind: .cashSale, amount: p.amount, orderId: o.id)
            Haptics.success()
            tenderedCents = 0
            order = o
            store.save(o)
            if o.balanceDue.isZero { closeIfPaid(showReceipt: false) }
            if p.change.isPositive {
                stage = .changeDue(p.change)
            } else if order?.status == .closed {
                stage = .receipt
            } else {
                store.setMessage("Payment applied. Remaining \(o.balanceDue.display)", .info)
            }
        } catch {
            Haptics.error()
            store.setMessage(error.localizedDescription, .error)
        }
    }

    // MARK: Card (simulated)

    func startCard(_ method: PaymentMethod) {
        guard let o = order, o.balanceDue.isPositive else { return }
        let amount = tenderedCents > 0 ? min(tendered, o.balanceDue) : portion
        tenderedCents = 0
        if store.settings.tipsEnabled && method != .giftCard {
            stage = .tip(method: method, amount: amount)
        } else {
            Task { await processCard(method: method, amount: amount, tip: .zero) }
        }
    }

    func processCard(method: PaymentMethod, amount: Money, tip: Money) async {
        guard var o = order else { return }
        stage = .entry
        processing = true
        if case .custom = method {} else {
            try? await Task.sleep(nanoseconds: ProcessInfo.processInfo.arguments.contains("-UITestReset") ? 150_000_000 : 1_400_000_000)
        }
        var scenario = store.settings.paymentScenario
        if case .custom = method { scenario = .alwaysApprove }
        let p = PaymentSimulator.authorize(method: method, amount: amount, tip: tip, scenario: scenario)
        processing = false
        do { try OrderEngine.record(p, on: &o) } catch {
            store.setMessage(error.localizedDescription, .error)
            return
        }
        order = o
        store.save(o)
        if p.status == .approved {
            Haptics.success()
            if o.balanceDue.isZero { closeIfPaid() } else { store.setMessage("Approved. Remaining \(o.balanceDue.display)", .success) }
        } else {
            Haptics.error()
            declineMessage = PaymentSimulator.message(for: p.status)
            store.audit(.managerOverride, detail: "Simulated \(p.method.label) \(p.status.rawValue) on #\(o.number)", orderId: o.id, amount: amount)
        }
    }

    // MARK: Closing

    func closeIfPaid(showReceipt: Bool = true) {
        guard var o = order, o.status == .open, o.balanceDue.isZero else {
            if showReceipt, order?.status == .closed { stage = .receipt }
            return
        }
        do {
            try OrderEngine.close(&o)
            store.save(o)
            order = o
            store.handleClosed(o)
            autoPrint(o)
            if showReceipt { stage = .receipt }
        } catch {
            store.setMessage(error.localizedDescription, .error)
        }
    }

    func autoPrint(_ o: Order) {
        guard let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault && $0.autoPrintReceipts }) else { return }
        let receipt = ReceiptBuilder.build(order: o, settings: store.settings)
        let kick = printer.openDrawerOnCash && o.approvedPayments.contains { $0.method.isCash }
        Task {
            do { try await PrintService.shared.print(receipt, to: printer, kickDrawer: kick) }
            catch { store.setMessage("Receipt print failed: \(error.localizedDescription)", .error) }
        }
    }

    func receiptChosen(_ choice: ReceiptChoiceScreen.Choice, order: Order) {
        switch choice {
        case .none: stage = .thankYou(printed: false)
        case .text: contactTarget = "text"
        case .email: contactTarget = "email"
        case .print:
            if let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault }) ?? store.printers.first(where: { $0.role == .receipt }) {
                let receipt = ReceiptBuilder.build(order: order, settings: store.settings)
                Task {
                    do { try await PrintService.shared.print(receipt, to: printer) }
                    catch { store.setMessage("Receipt print failed: \(error.localizedDescription)", .error) }
                }
                stage = .thankYou(printed: true)
            } else {
                // No printer set up: show the receipt on screen instead.
                showPreview = true
            }
        }
    }

    func backToCheck() {
        check.reload(store)
        check.paymentOrderId = nil
    }

    func finish() {
        check.leave()
        check.paymentOrderId = nil
    }

    var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "wave.3.right.circle").font(.system(size: 54)).foregroundStyle(.white)
                Text("Insert, tap, or swipe card").font(.title2.bold()).foregroundStyle(.white)
                ProgressView().tint(.white)
                Text("Training simulation: no card is read and nothing is charged.").font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
            .padding(30)
        }
        .accessibilityIdentifier("card.processing")
    }
}

/// Left pane on the payment screen: items (highlighted while unpaid), PAYMENT totals, applied payments, Done.
struct PaymentCheckPane: View {
    var order: Order
    var onDone: () -> Void
    @Environment(\.pos) private var c

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Ch. #\(order.number)").font(.system(size: 20, weight: .semibold))
                if !order.tableName.isEmpty { Text(order.tableName).font(.system(size: 16)).foregroundStyle(c.textDim) }
                Spacer()
            }
            .padding(.horizontal, 16).frame(minHeight: 54)
            HStack {
                Text(order.employeeName)
                Spacer()
                Text("\(order.guestCount) guest\(order.guestCount == 1 ? "" : "s")")
            }
            .font(.system(size: 15)).foregroundStyle(c.text)
            .padding(.horizontal, 16).padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(order.activeLines) { l in
                        CheckLineRow(line: l, selected: false, tint: order.status == .open ? c.unpaidRow : nil)
                    }
                    if let sent = order.activeLines.compactMap(\.sentAt).max() {
                        Text("Sent \(sent.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 13)).foregroundStyle(c.textDim)
                            .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 16).padding(.vertical, 6)
                    }
                    Text("PAYMENT").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.textDim)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).padding(.horizontal, 16)
                        .background(c.paneHeader)
                    PaymentTotalsBlock(order: order).padding(16)
                }
            }
            VStack(spacing: 8) {
                POSTestModeBar()
                Button("Done", action: onDone)
                    .posKey(.neutral, height: 50)
                    .accessibilityIdentifier("pay.done")
            }
            .padding(14)
        }
        .foregroundStyle(c.text)
        .background(RoundedRectangle(cornerRadius: 14).fill(c.pane))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct PaymentTotalsBlock: View {
    var order: Order
    @Environment(\.pos) private var c
    var body: some View {
        let t = order.totals
        VStack(spacing: 5) {
            row("Subtotal:", t.subtotal)
            if t.discountTotal.isPositive { row("Discounts:", -t.discountTotal) }
            row("Tax:", t.tax)
            Divider().overlay(c.divider)
            row("Total:", t.total)
            row("Balance due:", order.balanceDue, bold: true).accessibilityIdentifier("pay.balanceRow")
            ForEach(order.payments) { p in
                VStack(spacing: 3) {
                    HStack(spacing: 8) {
                        Image(systemName: p.method.isCash ? "banknote" : "creditcard").foregroundStyle(p.method.isCash ? c.success : c.primary)
                        Text("\(p.method.label) payment" + (p.cardLast4.map { " ••\($0)" } ?? "") + (p.status == .approved ? "" : " (\(p.status.rawValue))"))
                        Spacer()
                        Text(p.amount.display).monospacedDigit().strikethrough(p.status != .approved)
                    }
                    .font(.system(size: 15, weight: .medium))
                    row("Tip", p.tip, dashIfZero: true)
                    if let tendered = p.tendered, p.change.isPositive {
                        row("Tendered", tendered)
                        row("Change", p.change)
                    }
                }
                .padding(.top, 6)
            }
        }
        .foregroundStyle(c.text)
    }

    func row(_ l: String, _ m: Money, bold: Bool = false, dashIfZero: Bool = false) -> some View {
        HStack {
            Text(l)
            Spacer()
            Text(dashIfZero && m.isZero ? "--" : m.display).monospacedDigit()
        }
        .font(.system(size: 15, weight: bold ? .semibold : .regular))
        .foregroundStyle(bold ? c.text : c.textDim)
    }
}

// MARK: - Guest-facing screens

/// "Would you like to leave a tip?" with the highest suggestion first, Custom tip / No tip, signature, Continue.
struct TipScreen: View {
    var order: Order
    var amount: Money
    var percents: [Int]
    var onContinue: (Money) -> Void
    var onCancel: () -> Void
    @State private var tip: Money?
    @State private var showCustom = false
    @State private var strokes: [[CGPoint]] = []
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        let top = Array(percents.sorted(by: >).prefix(3))
        VStack(spacing: 22) {
            HStack {
                Button("Cancel", action: onCancel).foregroundStyle(.white.opacity(0.7)).accessibilityIdentifier("tip.cancel")
                Spacer()
            }
            Text("Would you like to leave a tip?").font(.system(size: hSize == .regular ? 40 : 26))
            Text("Total: \((amount + (tip ?? .zero)).display)").font(.system(size: hSize == .regular ? 40 : 26).monospacedDigit())
                .accessibilityIdentifier("tip.total")
            HStack(spacing: 12) {
                ForEach(top, id: \.self) { p in
                    let a = amount.applying(rate: .percent(p))
                    Button { tip = a } label: {
                        VStack(spacing: 4) {
                            Text("\(p)%").font(.system(size: hSize == .regular ? 44 : 28, weight: .medium))
                            Text(a.display).font(.system(size: hSize == .regular ? 28 : 18).monospacedDigit())
                        }
                        .frame(maxWidth: .infinity, minHeight: hSize == .regular ? 150 : 100)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x262626)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(tip == a ? Color.white : .clear, lineWidth: 3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tip.\(p)")
                }
            }
            HStack(spacing: 12) {
                Button { showCustom = true } label: { Text("Custom tip").frame(maxWidth: .infinity, minHeight: 80) }
                    .buttonStyle(.plain).background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x262626)))
                    .accessibilityIdentifier("tip.custom")
                Button { tip = .zero } label: { Text("No tip").frame(maxWidth: .infinity, minHeight: 80) }
                    .buttonStyle(.plain).background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x262626)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(tip == .zero ? Color.white : .clear, lineWidth: 3))
                    .accessibilityIdentifier("tip.none")
            }
            .font(.system(size: hSize == .regular ? 30 : 20, weight: .medium))
            Spacer(minLength: 10)
            signature
            Text("I agree to pay the above total amount according to my card issuer agreement. Training simulation: no card is charged.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            Button { onContinue(tip ?? .zero) } label: {
                Text("Continue").font(.system(size: 26, weight: .medium)).frame(maxWidth: .infinity, minHeight: 80)
                    .foregroundStyle(tip == nil ? .white.opacity(0.4) : .white)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x262626)))
            }
            .buttonStyle(.plain)
            .disabled(tip == nil)
            .accessibilityIdentifier("tip.continue")
        }
        .foregroundStyle(.white)
        .padding(hSize == .regular ? 40 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showCustom) {
            AmountEditorSheet(title: "Custom Tip", initialCents: tip?.cents ?? 0, maxCents: 100_000) { tip = Money(cents: $0) }
        }
    }

    var signature: some View {
        ZStack(alignment: .bottomTrailing) {
            Canvas { ctx, _ in
                for s in strokes where s.count > 1 {
                    var p = Path()
                    p.addLines(s)
                    ctx.stroke(p, with: .color(.white), lineWidth: 2.5)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if v.translation == .zero || strokes.isEmpty { strokes.append([v.location]) } else { strokes[strokes.count - 1].append(v.location) }
            })
            if strokes.isEmpty {
                Text("Sign here").font(.system(size: 36)).foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
            }
            Button { strokes = [] } label: { Image(systemName: "xmark").font(.system(size: 26)).foregroundStyle(.white.opacity(0.6)) }
                .padding(8)
        }
        .frame(height: 90)
        .overlay(Rectangle().fill(Color.white.opacity(0.5)).frame(height: 1), alignment: .bottom)
        .accessibilityIdentifier("tip.signature")
    }
}

struct ChangeDueScreen: View {
    var change: Money
    var remaining: Money
    var onDone: () -> Void
    @Environment(\.pos) private var c

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("Change due").font(.system(size: 30, weight: .medium))
            Text(change.display).font(.system(size: 80, weight: .bold).monospacedDigit())
                .accessibilityIdentifier("change.due")
            Text(CashMath.changeBreakdown(change).map { "\($0.1) × \($0.0.display)" }.joined(separator: "   "))
                .font(.system(size: 16).monospacedDigit()).foregroundStyle(c.textDim)
            if remaining.isPositive {
                Text("Remaining balance \(remaining.display)").font(.system(size: 18, weight: .semibold)).foregroundStyle(c.danger)
            }
            Button("Done", action: onDone)
                .posKey(.primary, height: 60)
                .frame(maxWidth: 420)
                .accessibilityIdentifier("change.done")
            Spacer()
        }
        .foregroundStyle(c.text)
        .padding(24)
    }
}

/// "How would you like to receive your receipt?" — No receipt (prioritized), then Print / Text / Email.
struct ReceiptChoiceScreen: View {
    enum Choice { case none, print, text, email }
    var onChoose: (Choice) -> Void
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("How would you like to receive your receipt?")
                .font(.system(size: hSize == .regular ? 28 : 22))
                .multilineTextAlignment(.center)
                .padding(.bottom, 26)
            button("No receipt", icon: "nosign", id: "receipt.none") { onChoose(.none) }
            HStack(spacing: 12) {
                button("Print", icon: "printer", id: "receipt.print") { onChoose(.print) }
                button("Text", icon: "phone", id: "receipt.text") { onChoose(.text) }
                button("Email", icon: "envelope", id: "receipt.email") { onChoose(.email) }
            }
            Spacer()
            Text("Training simulation: text and email receipts are not actually sent.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }
        .foregroundStyle(.white)
        .padding(hSize == .regular ? 80 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    func button(_ t: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon)
                .font(.system(size: hSize == .regular ? 28 : 18, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: hSize == .regular ? 72 : 56)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x2A2A2A)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct ThankYouScreen: View {
    var printed: Bool
    var onNewOrder: () -> Void
    @Environment(\.pos) private var c

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle").font(.system(size: 64)).foregroundStyle(c.success)
            Text("Thank you!").font(.system(size: 34, weight: .semibold)).accessibilityIdentifier("complete.title")
            if printed { Text("Receipt is being printed").font(.system(size: 18)).foregroundStyle(c.textDim) }
            Button("New order", action: onNewOrder)
                .posKey(.primary, height: 60)
                .frame(maxWidth: 420)
                .accessibilityIdentifier("complete.newOrder")
            Spacer()
        }
        .foregroundStyle(c.text)
        .padding(24)
    }
}

/// Text / Email receipt entry. Training only: nothing is sent.
struct DigitalReceiptSheet: View {
    var kind: String
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField(kind == "text" ? "Phone number" : "Email address", text: $value)
                    .keyboardType(kind == "text" ? .phonePad : .emailAddress)
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("receipt.contact")
                Text("Training simulation: the receipt is not actually sent, and nothing you type here is stored.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(kind == "text" ? "Text receipt" : "Email receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { dismiss(); onDone() }.disabled(value.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("receipt.send")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Numeric amount entry sheet (custom tip, custom amounts).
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
                    .posButton(.primary, height: 56)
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
