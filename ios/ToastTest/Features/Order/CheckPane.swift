import SwiftUI
import POSCore

/// Toast "check details" card: header (← Ch. #, tab name, ⋮), detail pills, item rows grouped by menu group,
/// then the training stripe, Hold / Stay / Send, Subtotal / Tax, and Fast $$ / Discount / Pay.
struct CheckPane: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(Navigator.self) private var nav
    @Environment(\.pos) private var c
    var compact = false

    @State private var showOptions = false
    @State private var discountTarget: DiscountTarget?
    @State private var showSplit = false
    @State private var confirmVoidCheck = false

    var order: Order? { check.order }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(c.divider)
            detailRows
            lineList
            footer
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(c.pane))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .sheet(isPresented: $showOptions) {
            if let o = order {
                OrderOptionsSheet(order: o) { updated in check.mutate(store) { $0 = updated } }
            }
        }
        .sheet(item: $discountTarget) { t in discountSheet(t) }
        .fullScreenCover(isPresented: $showSplit) {
            if let o = order { SplitChecksView(orderId: o.id).posAppearance() }
        }
        .confirmationDialog("Void order #\(order?.number ?? 0)?", isPresented: $confirmVoidCheck, titleVisibility: .visible) {
            Button("Void order", role: .destructive) { voidCheck() }
        }
        .managerApproval(Binding(get: { check.approval }, set: { check.approval = $0 }))
    }

    // MARK: Header

    var header: some View {
        HStack(spacing: 10) {
            Button { check.leave() } label: { Image(systemName: "arrow.left").font(.system(size: 19, weight: .semibold)) }
                .accessibilityIdentifier("check.back")
                .accessibilityLabel("Back")
            Text(order.map { "Ch. #\($0.number)" } ?? "New check")
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
                .accessibilityIdentifier("ticket.number")
            if let o = order, !o.tableName.isEmpty {
                POSPill(icon: "table.furniture", title: o.tableName) { showOptions = true }
            } else {
                POSPill(icon: "person.crop.circle", title: order.map { $0.customerName.isEmpty ? "Set tab name" : $0.customerName } ?? "Set tab name") {
                    check.ensureOrder(store)
                    showOptions = true
                }
                .accessibilityIdentifier("check.tabName")
            }
            Spacer(minLength: 0)
            checkOverflow
        }
        .foregroundStyle(c.text)
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
    }

    var checkOverflow: some View {
        Menu {
            Section(order.map { "Order #\($0.number)" } ?? "New order") {
                Menu {
                    ForEach(DiningOption.allCases) { d in
                        Button(d.label) { setDining(d) }
                    }
                } label: { Label("\(currentDining.label) (Change)", systemImage: "fork.knife") }
                Button { check.ensureOrder(store); showOptions = true } label: { Label("Change customer", systemImage: "person.crop.circle") }
                Button { check.ensureOrder(store); showOptions = true } label: { Label("Guest count", systemImage: "person.2") }
                Button { discountTarget = .order } label: { Label("Discount", systemImage: "tag") }
                    .disabled(order?.activeLines.isEmpty ?? true)
                Button { showSplit = true } label: { Label("Split", systemImage: "arrow.triangle.branch") }
                    .disabled((order?.activeLines.count ?? 0) < 2)
                Button { printCheck() } label: { Label("Print check", systemImage: "printer") }
                    .disabled(order?.activeLines.isEmpty ?? true)
                Button(role: .destructive) { confirmVoidCheck = true } label: { Label("Void order", systemImage: "nosign") }
                    .disabled(order?.lines.isEmpty ?? true)
            }
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(c.text)
                .frame(width: 40, height: 36)
                .background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
        }
        .accessibilityIdentifier("ticket.more")
    }

    var currentDining: DiningOption { order?.diningOption ?? check.nextDining }

    func setDining(_ d: DiningOption) {
        if order == nil { check.nextDining = d } else { check.mutate(store) { $0.diningOption = d } }
    }

    // MARK: Detail pills

    var detailRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(DiningOption.allCases) { d in Button(d.label) { setDining(d) } }
                } label: {
                    pillLabel(icon: "fork.knife", title: currentDining.label)
                }
                .accessibilityIdentifier("check.dining")
                Spacer(minLength: 0)
                if let o = order {
                    POSPill(icon: "person.2", title: "\(o.guestCount) guest\(o.guestCount == 1 ? "" : "s")") { showOptions = true }
                }
            }
            HStack(spacing: 8) {
                pillLabel(icon: "person.text.rectangle", title: shortName(order?.employeeName ?? store.currentEmployee?.name ?? ""))
                Spacer(minLength: 0)
                if !compact {
                    POSPill(icon: nil, title: "Split") { showSplit = true }
                        .disabled((order?.activeLines.count ?? 0) < 2)
                        .accessibilityIdentifier("check.split")
                    POSPill(icon: nil, title: "Discount") { discountTarget = .order }
                        .disabled(order?.activeLines.isEmpty ?? true)
                        .accessibilityIdentifier("check.discount")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    func pillLabel(icon: String, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 14))
            Text(title).font(.system(size: 15)).lineLimit(1)
        }
        .foregroundStyle(c.text)
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
    }

    /// "Mariana Diaz" → "Mariana D" (Toast shows first name + last initial).
    func shortName(_ n: String) -> String {
        let parts = n.split(separator: " ")
        guard parts.count > 1, let last = parts.last?.first else { return n }
        return "\(parts[0]) \(last)"
    }

    // MARK: Lines

    var lineList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let o = order {
                        ForEach(sections(o), id: \.id) { s in
                            if !s.title.isEmpty {
                                Text(s.title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(c.textDim)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .background(c.paneHeader)
                            }
                            ForEach(s.lines) { line in
                                CheckLineRow(line: line, selected: check.draft?.existingLineId == line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { check.select(line: line, store: store) }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityIdentifier("ticket.line.\(o.lines.firstIndex(where: { $0.id == line.id }) ?? 0)")
                                    .id(line.id)
                            }
                            if let sent = s.sentAt {
                                Text("Sent \(sent.formatted(date: .omitted, time: .shortened))")
                                    .font(.system(size: 13))
                                    .foregroundStyle(c.textDim)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                            }
                        }
                        ForEach(o.orderDiscounts) { d in
                            HStack {
                                Image(systemName: "tag").foregroundStyle(c.success)
                                Text(d.label).font(.system(size: 14))
                                Spacer()
                                Button { check.mutate(store) { try OrderEngine.removeOrderDiscount(id: d.id, from: &$0) } } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(c.textDim)
                            }
                            .foregroundStyle(c.text)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                        }
                    }
                    if let d = check.draft, d.existingLineId == nil {
                        DraftLineRow(draft: d)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .onChange(of: order?.lines.count) { _, _ in
                if let last = order?.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }

    struct LineSection { var id: String; var title: String; var lines: [OrderLine]; var sentAt: Date? }

    /// Group rows under their menu group header (Toast shows "Drinks", "Entree"…); a send stamp follows sent groups.
    func sections(_ o: Order) -> [LineSection] {
        var out: [LineSection] = []
        for line in o.lines {
            let title = store.menu.item(line.menuItemId).flatMap { store.menu.category($0.categoryId)?.name } ?? (line.menuItemId == "open-item" ? "Open items" : "")
            let key = title + "|" + (line.sentAt.map { "\(Int($0.timeIntervalSince1970))" } ?? "unsent")
            if let last = out.last, last.id.hasPrefix(key) {
                out[out.count - 1].lines.append(line)
            } else {
                out.append(LineSection(id: key + "|\(out.count)", title: title, lines: [line], sentAt: line.sentAt))
            }
        }
        return out
    }

    // MARK: Footer

    var footer: some View {
        VStack(spacing: 10) {
            POSTestModeBar()
            if let o = order, !o.lines.isEmpty {
                HStack(spacing: 8) {
                    Button { check.hold(store) } label: { Label("Hold", systemImage: "pause.circle") }
                        .posKey(.neutral, height: 50).accessibilityIdentifier("ticket.hold")
                    Button { check.send(store, stay: true) } label: { Label("Stay", systemImage: "chevron.right.2") }
                        .posKey(.neutral, height: 50).disabled(!o.hasUnsentItems).accessibilityIdentifier("ticket.stay")
                    Button { check.send(store, stay: false) } label: { Label("Send", systemImage: "paperplane") }
                        .posKey(.neutral, height: 50).disabled(!o.hasUnsentItems).accessibilityIdentifier("ticket.send")
                }
                .labelStyle(OrangeIconLabelStyle())
                totals(o)
            } else {
                totals(nil)
            }
            HStack(spacing: 8) {
                Button("Fast $$") { check.fastCash(store) }
                    .posKey(.outline, height: 50)
                    .frame(maxWidth: 110)
                    .disabled(order?.activeLines.isEmpty ?? true)
                    .accessibilityIdentifier("ticket.fastCash")
                Button("Discount") { discountTarget = .order }
                    .posKey(.outline, height: 50)
                    .frame(maxWidth: 110)
                    .disabled(order?.activeLines.isEmpty ?? true)
                    .accessibilityIdentifier("ticket.discount")
                Button { check.pay(store) } label: {
                    Text("Pay \((order?.balanceDue ?? .zero).display)").font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }
                .posKey(.primary, height: 50)
                .disabled(order?.activeLines.isEmpty ?? true)
                .accessibilityIdentifier("ticket.pay")
            }
        }
        .padding(14)
        .background(c.pane)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(c.divider), alignment: .top)
    }

    func totals(_ o: Order?) -> some View {
        let t = o?.totals
        return VStack(spacing: 4) {
            if let t, t.discountTotal.isPositive { totalRow("Discounts:", -t.discountTotal) }
            totalRow("Subtotal:", t?.subtotal ?? .zero)
            totalRow(o?.taxInclusive == true ? "Tax (included):" : "Tax:", t?.tax ?? .zero)
            if let o, o.amountPaid.isPositive { totalRow("Paid:", -o.amountPaid) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ticket.totals")
    }

    func totalRow(_ l: String, _ m: Money) -> some View {
        HStack {
            Text(l)
            Spacer()
            Text(m.display).monospacedDigit()
        }
        .font(.system(size: 15))
        .foregroundStyle(c.textDim)
    }

    // MARK: Actions

    @ViewBuilder func discountSheet(_ t: DiscountTarget) -> some View {
        DiscountSheet(target: t) { discount in
            guard let o = order else { return }
            let apply: (String) -> Void = { approver in
                var d = discount
                d.approvedBy = approver
                switch t {
                case .order: check.mutate(store) { try OrderEngine.applyOrderDiscount(d, to: &$0) }
                case let .line(id): check.mutate(store) { try OrderEngine.applyLineDiscount(d, lineId: id, in: &$0) }
                }
                store.audit(.discount, detail: "\(d.label) on #\(o.number)", orderId: o.id, approver: approver)
            }
            if let req = store.authorize(.discount, reason: "Apply discount \(discount.label)", perform: apply) { check.approval = req }
        }
    }

    func voidCheck() {
        guard let o = order else { return }
        let perform: (String) -> Void = { approver in
            check.mutate(store) { try OrderEngine.void(&$0, reason: "Voided from order screen", by: approver) }
            store.audit(.void, detail: "Voided check #\(o.number)", orderId: o.id, amount: o.totals.total, approver: approver)
            check.leave()
        }
        if let req = store.authorize(.void, reason: "Void order #\(o.number)", perform: perform) { check.approval = req }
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

/// Orange icon + label, as on Toast's Hold / Stay / Send buttons.
struct OrangeIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(Color(hex: 0xF2A23A))
            configuration.title
        }
    }
}

/// One item on the check: quantity box, name, unit price, line total, then modifiers in grey.
struct CheckLineRow: View {
    var line: OrderLine
    var selected: Bool
    var tint: Color? = nil
    @Environment(\.pos) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(line.quantity)")
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .frame(minWidth: 30, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(c.chip))
                Text(line.name)
                    .font(.system(size: 15, weight: .semibold))
                    .strikethrough(line.isVoided)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(line.unitPrice.display).font(.system(size: 14).monospacedDigit()).foregroundStyle(c.textDim)
                Text(line.grossTotal.display).font(.system(size: 15, weight: .semibold).monospacedDigit()).frame(minWidth: 62, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let s = line.size { mod(s.displayName, s.upcharge) }
                ForEach(line.modifiers) { m in mod(String(repeating: "  ", count: m.depth) + m.displayName, m.price) }
                if !line.specialInstructions.isEmpty { Text(line.specialInstructions).italic() }
                if let d = line.discount { Text("\(d.label)  -\(line.discountAmount.display)").foregroundStyle(c.success) }
                if line.isVoided { Text("VOID: \(line.voidReason ?? "")").foregroundStyle(c.danger) }
            }
            .font(.system(size: 13))
            .foregroundStyle(c.textDim)
            .padding(.leading, 40)
        }
        .foregroundStyle(line.isVoided ? c.textDim : c.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(selected ? c.selectedRow : (tint ?? .clear))
        .overlay(alignment: .leading) { if selected { Rectangle().fill(c.primary).frame(width: 3) } }
        .accessibilityElement(children: .combine)
    }

    func mod(_ name: String, _ price: Money) -> some View {
        HStack {
            Text(name)
            Spacer()
            if price.isPositive { Text(price.display).monospacedDigit() }
        }
    }
}

/// The item being configured shows on the check while its modifiers are chosen.
struct DraftLineRow: View {
    var draft: ItemDraft
    @Environment(POSStore.self) private var store
    @Environment(\.pos) private var c

    var body: some View {
        let menu = store.menu
        let names: [String] = {
            var n: [String] = []
            if let sizes = menu.resolvedSizes(for: draft.item), let s = sizes.sizes.first(where: { $0.option.id == draft.selection.sizeId }) { n.append(s.option.displayName) }
            for (g, _) in ModifierEngine.activeGroups(for: draft.item, selection: draft.selection, in: menu) {
                for oid in draft.selection.choices[g.id] ?? [] { if let o = g.options.first(where: { $0.id == oid }) { n.append(o.name) } }
            }
            return n
        }()
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text("\(draft.selection.quantity)")
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .frame(minWidth: 30, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(c.chip))
                Text(draft.item.name).font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            ForEach(names, id: \.self) { Text($0).font(.system(size: 13)).foregroundStyle(c.textDim).padding(.leading, 40) }
        }
        .foregroundStyle(c.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(c.selectedRow)
        .overlay(alignment: .leading) { Rectangle().fill(c.primary).frame(width: 3) }
        .accessibilityIdentifier("ticket.draft")
    }
}
