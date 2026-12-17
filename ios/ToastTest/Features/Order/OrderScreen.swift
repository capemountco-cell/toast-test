import SwiftUI
import POSCore

/// Order entry: check on the left, menu groups and item grid on the right (stacked on iPhone).
struct OrderScreen: View {
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var order: Order?
    @State private var modifierTarget: ModifierTarget?
    @State private var showTicketSheet = false
    @State private var showPayment = false
    @State private var approval: ApprovalRequest?

    var body: some View {
        Group {
            if let order {
                entry(order)
            } else {
                StartOrderView { dining in startOrder(dining) } resume: { o in self.order = o }
            }
        }
        .sheet(item: $modifierTarget) { target in
            ModifierSheet(target: target) { line in
                if let existing = target.existingLineId {
                    mutate { try OrderEngine.replace(lineId: existing, with: line, in: &$0) }
                } else {
                    mutate { try OrderEngine.add(line, to: &$0) }
                }
            }
        }
        .fullScreenCover(isPresented: $showPayment) {
            if let current = order {
                PaymentScreen(order: current) { updated in
                    order = updated
                } onFinished: {
                    showPayment = false
                    order = nil
                }
            }
        }
        .managerApproval($approval)
        .onAppear(perform: consumeResume)
        .onChange(of: nav.resumeOrderId) { _, _ in consumeResume() }
        .onChange(of: store.guided) { _, g in
            // Starting a guided scenario from the Training hub resets the screen to a fresh check.
            if let g, g.orderId == nil, order?.trainingSessionId != g.scenario.id { order = nil }
        }
    }

    func consumeResume() {
        if let id = nav.resumeOrderId, let o = store.order(id: id) {
            order = o
            nav.resumeOrderId = nil
        }
    }

    func startOrder(_ dining: DiningOption) {
        var o = store.newOrder(dining: dining)
        if let g = store.guided, g.orderId == o.id {
            for e in g.scenario.startingLines { if let l = try? e.makeLine(in: store.menu) { o.lines.append(l) } }
        }
        store.save(o)
        order = o
    }

    /// Applies an engine mutation, persists the check, and surfaces errors.
    func mutate(_ change: (inout Order) throws -> Void) {
        guard var o = order else { return }
        do {
            try change(&o)
            order = o
            store.save(o)
        } catch {
            Haptics.error()
            store.setMessage(error.localizedDescription, .error)
        }
    }

    @ViewBuilder
    func entry(_ order: Order) -> some View {
        let actions = TicketActions(
            onEdit: { line in
                guard let item = store.menu.item(line.menuItemId) else { return }
                modifierTarget = ModifierTarget(item: item, selection: line.selection, existingLineId: line.id)
            },
            mutate: { mutate($0) },
            requestApproval: { approval = $0 },
            onPay: { beginPayment() },
            onSend: { send() },
            onHold: { hold() },
            onDone: { self.order = nil },
            onSplit: { newOrder in store.save(newOrder) })
        if hSize == .regular {
            HStack(spacing: 0) {
                TicketView(order: order, actions: actions)
                    .frame(width: 380)
                    .background(Theme.Palette.ticket)
                Divider()
                menuPanel
            }
        } else {
            VStack(spacing: 0) {
                menuPanel
                Button {
                    showTicketSheet = true
                } label: {
                    HStack {
                        Image(systemName: "list.bullet.rectangle.portrait")
                        Text("View Check #\(order.number) · \(order.itemCount) item\(order.itemCount == 1 ? "" : "s")")
                        Spacer()
                        Text(order.totals.total.display).font(Theme.Font.money)
                    }
                    .padding(.horizontal, Theme.Space.l)
                }
                .posButton(.dark, height: 56)
                .padding(Theme.Space.s)
                .accessibilityIdentifier("viewCheck")
            }
            .sheet(isPresented: $showTicketSheet) {
                NavigationStack {
                    TicketView(order: self.order ?? order, actions: actions.with(onPay: {
                        showTicketSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { beginPayment() }
                    }, onDone: {
                        showTicketSheet = false
                        self.order = nil
                    }))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Menu") { showTicketSheet = false }.accessibilityIdentifier("ticket.backToMenu") } }
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.large])
            }
        }
    }

    var menuPanel: some View {
        VStack(spacing: 0) {
            if store.guided != nil { GuidedScenarioCard() }
            MenuGridView { item in tapped(item) }
        }
    }

    func tapped(_ item: MenuItem) {
        guard item.isAvailable else { store.setMessage("\(item.name) is 86'd (unavailable).", .error); return }
        let menu = store.menu
        let needsChoices = menu.resolvedSizes(for: item) != nil || !menu.modifierGroups(for: item).isEmpty
        if needsChoices {
            modifierTarget = ModifierTarget(item: item, selection: ModifierEngine.defaultSelection(for: item, in: menu), existingLineId: nil)
        } else {
            // Simple items: re-tapping increments the matching unsent line.
            mutate { o in
                let line = try ModifierEngine.buildLine(item: item, selection: ItemSelection(menuItemId: item.id), in: menu)
                if let i = o.lines.lastIndex(where: { !$0.isSent && !$0.isVoided && $0.discount == nil && $0.configurationKey == line.configurationKey }) {
                    try OrderEngine.setQuantity(o.lines[i].quantity + 1, lineId: o.lines[i].id, in: &o)
                } else {
                    try OrderEngine.add(line, to: &o)
                }
            }
        }
    }

    func beginPayment() {
        guard let o = order, !o.activeLines.isEmpty else { store.setMessage("Add items before paying.", .error); return }
        showPayment = true
    }

    func send() {
        guard let o = order else { return }
        guard o.hasUnsentItems else { store.setMessage("Nothing new to send.", .info); return }
        var sentLines: [OrderLine] = []
        mutate { sentLines = try OrderEngine.send(&$0) }
        guard let updated = order, !sentLines.isEmpty else { return }
        Haptics.success()
        store.setMessage("Sent \(sentLines.count) item\(sentLines.count == 1 ? "" : "s") to kitchen/bar", .success)
        if let kitchen = store.printers.first(where: { $0.role == .kitchen && $0.isDefault }) {
            let chit = ReceiptBuilder.kitchenTicket(order: updated, lines: sentLines, station: "KITCHEN", settings: store.settings)
            Task {
                do { try await PrintService.shared.print(chit, to: kitchen) }
                catch { store.setMessage("Kitchen print failed: \(error.localizedDescription)", .error) }
            }
        }
        self.order = nil
    }

    func hold() {
        mutate { try OrderEngine.hold(&$0) }
        store.setMessage("Check #\(order?.number ?? 0) held", .info)
        order = nil
    }
}

/// Item + selection being configured in the modifier screen.
struct ModifierTarget: Identifiable {
    var id: String { existingLineId ?? item.id + "-new" }
    var item: MenuItem
    var selection: ItemSelection
    var existingLineId: String?
}

/// Start screen: choose a dining option for a new check, or resume an open one.
struct StartOrderView: View {
    @Environment(POSStore.self) private var store
    var start: (DiningOption) -> Void
    var resume: (Order) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if store.guided != nil { GuidedScenarioCard() }
                SectionHeader(title: "New Order")
                HStack(spacing: Theme.Space.m) {
                    ForEach(DiningOption.allCases) { d in
                        Button {
                            Haptics.tap()
                            start(d)
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: d == .dineIn ? "fork.knife" : (d == .takeOut ? "bag" : "wineglass"))
                                    .font(.title2)
                                Text(d.label)
                            }
                        }
                        .posButton(.primary, height: 96)
                        .accessibilityIdentifier("start.\(d.rawValue)")
                    }
                }
                SectionHeader(title: "Open Checks (\(store.openOrders.count))")
                if store.openOrders.isEmpty {
                    Text("No open checks. Held and partially-paid checks appear here.")
                        .foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                        ForEach(store.openOrders) { o in
                            Button { resume(o) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("#\(o.number)").font(.headline)
                                        Spacer()
                                        Text(o.displayStatus).font(.caption.bold())
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Capsule().fill(o.isHeld ? Theme.Palette.warning.opacity(0.25) : Theme.Palette.canvas))
                                    }
                                    Text([o.diningOption.label, o.customerName, o.tableName.isEmpty ? "" : "Table \(o.tableName)"].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                                    HStack {
                                        Text(o.employeeName).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                                        Spacer()
                                        Text(o.balanceDue.display).font(Theme.Font.money)
                                    }
                                }
                                .foregroundStyle(Theme.Palette.textPrimary)
                                .padding(Theme.Space.m)
                                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("openCheck.\(o.number)")
                        }
                    }
                }
            }
            .padding(Theme.Space.l)
        }
    }
}

/// Customer order card for Guided Training. Collapsible so it never blocks the POS.
struct GuidedScenarioCard: View {
    @Environment(POSStore.self) private var store
    @State private var expanded = true

    var body: some View {
        if let g = store.guided {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "person.wave.2.fill").foregroundStyle(Theme.Palette.accent)
                    Text("\(g.scenario.customerName) · \(g.scenario.title)").font(.subheadline.bold())
                    Spacer()
                    if g.scenario.isTimed {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let elapsed = Int(ctx.date.timeIntervalSince(g.startedAt))
                            let left = g.scenario.difficulty.timeLimit - elapsed
                            Text(left >= 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Over time")
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundStyle(left < 15 ? Theme.Palette.danger : Theme.Palette.textPrimary)
                        }
                    }
                    Button(expanded ? "Hide" : "Show") { expanded.toggle() }.font(.caption.bold())
                    Button("End") { store.guided = nil }.font(.caption.bold()).foregroundStyle(Theme.Palette.danger)
                        .accessibilityIdentifier("guided.end")
                }
                if expanded {
                    Text("“\(g.scenario.spokenOrder)”").font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("guided.script")
                }
            }
            .padding(Theme.Space.m)
            .background(Theme.Palette.training.opacity(0.18))
            .overlay(Rectangle().frame(height: 1).foregroundStyle(Theme.Palette.training), alignment: .bottom)
        }
    }
}
