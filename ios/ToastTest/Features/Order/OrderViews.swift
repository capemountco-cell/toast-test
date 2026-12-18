import SwiftUI
import POSCore

/// iPad = Toast terminal (Toast Flex): check details card on the left, menu or item details on the right,
/// "All checks · Switch user · ⋮" across the top right.
struct TerminalOrderView: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(\.pos) private var c

    var body: some View {
        GeometryReader { geo in
            let checkWidth = min(430, max(330, geo.size.width * 0.35))
            let columns = geo.size.width - checkWidth > 640 ? 5 : 4
            HStack(alignment: .top, spacing: 16) {
                CheckPane()
                    .frame(width: checkWidth)
                    .padding(.vertical, 12)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Spacer()
                        POSTopActions()
                    }
                    .frame(minHeight: 50)
                    if store.guided != nil { GuidedScenarioCard() }
                    if check.draft != nil {
                        ItemDetailsPane(columns: 4)
                    } else {
                        MenuPane(columns: columns)
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
        }
        .background(c.screen.ignoresSafeArea())
        .onAppear { check.reload(store) }
    }
}

/// iPhone = Toast Go handheld: check details stacked on top, "Add items" menu sheet below,
/// Hold / Stay / Send locked to the bottom, Print and Pay always visible.
struct HandheldOrderView: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(Navigator.self) private var nav
    @Environment(\.pos) private var c
    @State private var menuExpanded = true
    @State private var showOptions = false
    @State private var showSplit = false
    @State private var discountTarget: DiscountTarget?

    var order: Order? { check.order }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.guided != nil { GuidedScenarioCard().padding(.horizontal, 12).padding(.bottom, 6) }
            details
            HStack(spacing: 8) {
                Button("Print") { printCheck() }
                    .posKey(.outline, height: 44)
                    .disabled(order?.activeLines.isEmpty ?? true)
                    .accessibilityIdentifier("ticket.print")
                Button { check.pay(store) } label: { Text("Pay \((order?.balanceDue ?? .zero).display)").monospacedDigit() }
                    .posKey(.primary, height: 44)
                    .disabled(order?.activeLines.isEmpty ?? true)
                    .accessibilityIdentifier("ticket.pay")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            POSTestModeBar().padding(.horizontal, 12)
            lines
            VStack(spacing: 8) {
                Capsule().fill(c.textDim.opacity(0.5)).frame(width: 40, height: 4).padding(.top, 6)
                MenuPane(columns: 4, tileHeight: 48, handheldExpanded: $menuExpanded)
                    .frame(maxHeight: menuExpanded ? 360 : 44)
                    .padding(.horizontal, 12)
            }
            .background(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).fill(c.pane))
            sendBar
        }
        .background(c.screen.ignoresSafeArea())
        .onAppear { check.reload(store) }
        .fullScreenCover(isPresented: Binding(get: { check.draft != nil }, set: { if !$0 { check.draft = nil } })) {
            VStack(alignment: .leading, spacing: 0) {
                ItemDetailsPane(columns: 3, compact: true)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(c.screen.ignoresSafeArea())
            .environment(store)
            .environment(check)
            .managerApproval(Binding(get: { check.approval }, set: { check.approval = $0 }))
            .posAppearance()
        }
        .sheet(isPresented: $showOptions) {
            if let o = order { OrderOptionsSheet(order: o) { updated in check.mutate(store) { $0 = updated } } }
        }
        .fullScreenCover(isPresented: $showSplit) {
            if let o = order { SplitChecksView(orderId: o.id).posAppearance() }
        }
        .sheet(item: $discountTarget) { t in
            DiscountSheet(target: t) { discount in
                guard let o = order else { return }
                let apply: (String) -> Void = { approver in
                    var d = discount
                    d.approvedBy = approver
                    check.mutate(store) { try OrderEngine.applyOrderDiscount(d, to: &$0) }
                    store.audit(.discount, detail: "\(d.label) on #\(o.number)", orderId: o.id, approver: approver)
                }
                if let req = store.authorize(.discount, reason: "Apply discount \(discount.label)", perform: apply) { check.approval = req }
            }
        }
        .managerApproval(Binding(get: { check.approval }, set: { check.approval = $0 }))
        .onChange(of: order?.lines.count ?? 0) { old, new in if new > old && new > 2 { menuExpanded = false } }
    }

    var header: some View {
        HStack(spacing: 10) {
            Button { check.leave() } label: { Image(systemName: "arrow.left").font(.system(size: 18, weight: .semibold)) }
                .accessibilityIdentifier("check.back")
            Text(order.map { "#\($0.number)" } ?? "New check").font(.system(size: 18, weight: .semibold))
                .accessibilityIdentifier("ticket.number")
            if let o = order, !o.tableName.isEmpty { POSPill(icon: "table.furniture", title: o.tableName) { showOptions = true } }
            Spacer()
            Button { nav.go(.checks) } label: {
                Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 17))
                    .frame(width: 40, height: 36).background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
            }
            .accessibilityIdentifier("top.allChecks")
            .accessibilityLabel("All checks")
            handheldMenu
        }
        .foregroundStyle(c.text)
        .padding(.horizontal, 12)
        .frame(minHeight: 50)
    }

    /// Toast Go consolidates check actions and general POS actions in one ⋮ menu.
    var handheldMenu: some View {
        Menu {
            Section(order.map { "Order #\($0.number)" } ?? "New order") {
                Menu {
                    ForEach(DiningOption.allCases) { d in Button(d.label) { setDining(d) } }
                } label: { Label("\((order?.diningOption ?? check.nextDining).label) (Change)", systemImage: "fork.knife") }
                Button { check.ensureOrder(store); showOptions = true } label: { Label("Tab name / guests", systemImage: "person.crop.circle") }
                Button { showSplit = true } label: { Label("Split", systemImage: "arrow.triangle.branch") }
                    .disabled((order?.activeLines.count ?? 0) < 2)
                Button { discountTarget = .order } label: { Label("Discount", systemImage: "tag") }
                    .disabled(order?.activeLines.isEmpty ?? true)
                Button { check.fastCash(store) } label: { Label("Fast cash (exact)", systemImage: "banknote") }
                    .disabled(order?.activeLines.isEmpty ?? true)
            }
            Section {
                Button { nav.go(.checks) } label: { Label("All checks", systemImage: "list.bullet.rectangle.portrait") }
                Button { nav.go(.drawer) } label: { Label("Cash drawer", systemImage: "dollarsign.square") }
                Button { nav.go(.shiftReview) } label: { Label("Shift review", systemImage: "checklist") }
                    .accessibilityIdentifier("menu.shiftReview")
                Button { nav.go(.training) } label: { Label("Training", systemImage: "graduationcap") }
                    .accessibilityIdentifier("menu.training")
                Button { nav.go(.reports) } label: { Label("Reports", systemImage: "chart.bar.doc.horizontal") }
                Button { nav.go(.admin) } label: { Label("Back office (Admin)", systemImage: "gearshape") }
                    .accessibilityIdentifier("menu.admin")
                Button { nav.go(.printers) } label: { Label("Device setup · Printers", systemImage: "printer") }
                Button { nav.switchUser(store) } label: { Label("Switch user", systemImage: "arrow.left.arrow.right") }
                    .accessibilityIdentifier("top.switchUser")
            }
        } label: {
            Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 16, weight: .bold))
                .foregroundStyle(c.text)
                .frame(width: 40, height: 36).background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
        }
        .accessibilityIdentifier("top.more")
    }

    func setDining(_ d: DiningOption) {
        if order == nil { check.nextDining = d } else { check.mutate(store) { $0.diningOption = d } }
    }

    var details: some View {
        VStack(spacing: 6) {
            HStack {
                POSPill(icon: "person.crop.circle", title: (order?.customerName).flatMap { $0.isEmpty ? nil : $0 } ?? "Tab name") {
                    check.ensureOrder(store); showOptions = true
                }
                .accessibilityIdentifier("check.tabName")
                Spacer()
                POSPill(icon: "person.2", title: "\(order?.guestCount ?? 1) guests") { check.ensureOrder(store); showOptions = true }
            }
            HStack(spacing: 6) {
                POSPill(icon: "person.text.rectangle", title: (order?.diningOption ?? check.nextDining).label) {}
                    .allowsHitTesting(false)
                Spacer()
                POSPill(icon: nil, title: "Split") { showSplit = true }.disabled((order?.activeLines.count ?? 0) < 2)
                POSPill(icon: nil, title: "Discount") { discountTarget = .order }.disabled(order?.activeLines.isEmpty ?? true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    var lines: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let o = order {
                    ForEach(Array(o.lines.enumerated()), id: \.element.id) { idx, line in
                        CheckLineRow(line: line, selected: check.draft?.existingLineId == line.id, tint: line.isSent ? c.sentRow : nil)
                            .contentShape(Rectangle())
                            .onTapGesture { check.select(line: line, store: store) }
                            .accessibilityIdentifier("ticket.line.\(idx)")
                    }
                    if o.totals.tax.isPositive || o.totals.discountTotal.isPositive {
                        HStack {
                            Text("Subtotal \(o.totals.subtotal.display) · Tax \(o.totals.tax.display)")
                            Spacer()
                        }
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(c.textDim)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                    }
                } else {
                    Text("Tap a menu button to start a check.")
                        .font(.system(size: 14)).foregroundStyle(c.textDim)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(c.pane)
    }

    var sendBar: some View {
        HStack(spacing: 8) {
            Button { check.hold(store) } label: { Label("Hold", systemImage: "pause.circle") }
                .posKey(.neutral, height: 46).disabled(order?.lines.isEmpty ?? true).accessibilityIdentifier("ticket.hold")
            Button { check.send(store, stay: true) } label: { Label("Stay", systemImage: "chevron.right.2") }
                .posKey(.neutral, height: 46).disabled(!(order?.hasUnsentItems ?? false)).accessibilityIdentifier("ticket.stay")
            Button { check.send(store, stay: false) } label: { Label("Send", systemImage: "paperplane") }
                .posKey(.neutral, height: 46).disabled(!(order?.hasUnsentItems ?? false)).accessibilityIdentifier("ticket.send")
        }
        .labelStyle(OrangeIconLabelStyle())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(c.pane)
    }

    func printCheck() {
        guard let o = order else { return }
        let receipt = ReceiptBuilder.build(order: o, settings: store.settings)
        Task {
            do {
                if let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault }) ?? store.printers.first(where: { $0.role == .receipt }) {
                    try await PrintService.shared.print(receipt, to: printer)
                    store.setMessage("Check sent to \(printer.name)", .success)
                } else {
                    store.setMessage("No receipt printer set up. Add one in Device setup · Printers.", .info)
                }
            } catch { store.setMessage(error.localizedDescription, .error) }
        }
    }
}

/// Customer order card for Guided Training. Collapsible so it never blocks the POS.
struct GuidedScenarioCard: View {
    @Environment(POSStore.self) private var store
    @Environment(\.pos) private var c
    @State private var expanded = true

    var body: some View {
        if let g = store.guided {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "person.wave.2.fill").foregroundStyle(Theme.Palette.training)
                    Text("\(g.scenario.customerName) · \(g.scenario.title)").font(.subheadline.bold())
                    Spacer()
                    if g.scenario.isTimed {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let elapsed = Int(ctx.date.timeIntervalSince(g.startedAt))
                            let left = g.scenario.difficulty.timeLimit - elapsed
                            Text(left >= 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Over time")
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundStyle(left < 15 ? c.danger : c.text)
                        }
                    }
                    Button(expanded ? "Hide" : "Show") { expanded.toggle() }.font(.caption.bold())
                    Button("End") { store.guided = nil }.font(.caption.bold()).foregroundStyle(c.danger)
                        .accessibilityIdentifier("guided.end")
                }
                if expanded {
                    Text("“\(g.scenario.spokenOrder)”").font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("guided.script")
                }
            }
            .foregroundStyle(c.text)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.training.opacity(0.2)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.Palette.training, lineWidth: 1))
        }
    }
}
