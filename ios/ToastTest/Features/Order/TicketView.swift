import SwiftUI
import POSCore

struct TicketActions {
    var onEdit: (OrderLine) -> Void
    var mutate: ((inout Order) throws -> Void) -> Void
    var requestApproval: (ApprovalRequest) -> Void
    var onPay: () -> Void
    var onSend: () -> Void
    var onHold: () -> Void
    var onDone: () -> Void
    var onSplit: (Order) -> Void

    func with(onPay: @escaping () -> Void, onDone: @escaping () -> Void) -> TicketActions {
        var c = self
        c.onPay = onPay
        c.onDone = onDone
        return c
    }
}

/// The live check: line items with modifiers/upcharges, per-line actions, totals, and Send / Hold / Pay.
struct TicketView: View {
    @Environment(POSStore.self) private var store
    var order: Order
    var actions: TicketActions
    @State private var selectedLineId: String?
    @State private var showOptions = false
    @State private var discountTarget: DiscountTarget?
    @State private var noteLine: OrderLine?
    @State private var voidLine: OrderLine?
    @State private var showSplit = false
    @State private var confirmVoidCheck = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if order.lines.isEmpty {
                EmptyStateView(systemImage: "cart", title: "No items yet", message: "Tap a menu item to add it to the check.")
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(order.lines.enumerated()), id: \.element.id) { idx, line in
                            TicketLineRow(line: line, isSelected: selectedLineId == line.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.tap()
                                    selectedLineId = selectedLineId == line.id ? nil : line.id
                                }
                                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                                .listRowBackground(selectedLineId == line.id ? Theme.Palette.selected.opacity(0.08) : Color.clear)
                                .accessibilityIdentifier("ticket.line.\(idx)")
                                .id(line.id)
                        }
                        ForEach(order.orderDiscounts) { d in
                            HStack {
                                Image(systemName: "tag.fill").foregroundStyle(Theme.Palette.success)
                                Text(d.label).font(Theme.Font.ticketMod)
                                Spacer()
                                Button { actions.mutate { try OrderEngine.removeOrderDiscount(id: d.id, from: &$0) } } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(Theme.Palette.textSecondary)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: order.lines.count) { _, _ in
                        if let last = order.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            if let line = order.lines.first(where: { $0.id == selectedLineId }) { lineActions(line) }
            totals
            footer
        }
        .sheet(isPresented: $showOptions) { OrderOptionsSheet(order: order) { updated in actions.mutate { $0 = updated } } }
        .sheet(item: $discountTarget) { t in
            DiscountSheet(target: t) { discount in
                let apply: (String) -> Void = { approver in
                    var d = discount
                    d.approvedBy = approver
                    switch t {
                    case .order: actions.mutate { try OrderEngine.applyOrderDiscount(d, to: &$0) }
                    case let .line(id): actions.mutate { try OrderEngine.applyLineDiscount(d, lineId: id, in: &$0) }
                    }
                    store.audit(.discount, detail: "\(d.label) on #\(order.number)", orderId: order.id, approver: approver)
                }
                if let req = store.authorize(.discount, reason: "Apply discount \(discount.label)", perform: apply) { actions.requestApproval(req) }
            }
        }
        .sheet(item: $noteLine) { line in
            NoteSheet(initial: line.specialInstructions) { note in
                guard let item = store.menu.item(line.menuItemId) else { return }
                var sel = line.selection
                sel.specialInstructions = note
                actions.mutate { o in
                    let rebuilt = try ModifierEngine.buildLine(item: item, selection: sel, in: store.menu)
                    var keep = line
                    keep.specialInstructions = rebuilt.specialInstructions
                    keep.selection = sel
                    try OrderEngine.replace(lineId: line.id, with: keep, in: &o)
                }
            }
        }
        .sheet(item: $voidLine) { line in
            ReasonSheet(title: "Void \(line.name)", reasons: ["Customer changed mind", "Entered in error", "Quality issue", "86'd item"]) { reason in
                let perform: (String) -> Void = { approver in
                    actions.mutate { try OrderEngine.voidLine(lineId: line.id, reason: reason, in: &$0) }
                    store.audit(.lineVoid, detail: "Voided \(line.name) on #\(order.number): \(reason)", orderId: order.id, amount: line.netTotal, approver: approver)
                }
                if let req = store.authorize(.void, reason: "Void \(line.name)", perform: perform) { actions.requestApproval(req) }
            }
        }
        .sheet(isPresented: $showSplit) {
            SplitCheckSheet(order: order) { ids in
                actions.mutate { o in
                    let n = store.newOrder(dining: o.diningOption).number
                    let newOrder = try OrderEngine.split(lineIds: ids, from: &o, newNumber: n)
                    actions.onSplit(newOrder)
                    store.setMessage("Moved \(ids.count) item(s) to check #\(newOrder.number)", .success)
                }
            }
        }
        .confirmationDialog("Void entire check #\(order.number)?", isPresented: $confirmVoidCheck, titleVisibility: .visible) {
            Button("Void Check", role: .destructive) {
                let perform: (String) -> Void = { approver in
                    actions.mutate { try OrderEngine.void(&$0, reason: "Voided from order screen", by: approver) }
                    store.audit(.void, detail: "Voided check #\(order.number)", orderId: order.id, amount: order.totals.total, approver: approver)
                    actions.onDone()
                }
                if let req = store.authorize(.void, reason: "Void check #\(order.number)", perform: perform) { actions.requestApproval(req) }
            }
        }
    }

    var header: some View {
        HStack(spacing: Theme.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Check #\(order.number)").font(.headline).accessibilityIdentifier("ticket.number")
                Text([order.diningOption.label, order.customerName, order.tableName.isEmpty ? "" : "Table \(order.tableName)", order.employeeName]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            }
            Spacer()
            Button { showOptions = true } label: { Image(systemName: "person.text.rectangle").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("Order options").accessibilityIdentifier("ticket.options")
            Menu {
                Button { discountTarget = .order } label: { Label("Discount Check", systemImage: "tag") }
                Button { showSplit = true } label: { Label("Split Check", systemImage: "rectangle.split.2x1") }
                    .disabled(order.lines.count < 2 || order.amountPaid.isPositive)
                Button(role: .destructive) { confirmVoidCheck = true } label: { Label("Void Check", systemImage: "xmark.octagon") }
                    .disabled(order.lines.isEmpty)
                Button { actions.onDone() } label: { Label("Close Without Paying", systemImage: "arrow.uturn.backward") }
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                .accessibilityIdentifier("ticket.more")
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s)
    }

    func lineActions(_ line: OrderLine) -> some View {
        VStack(spacing: Theme.Space.s) {
            if !line.isVoided {
                HStack(spacing: Theme.Space.s) {
                    Button { actions.mutate { try OrderEngine.setQuantity(line.quantity - 1, lineId: line.id, in: &$0) } } label: { Image(systemName: "minus") }
                        .posButton(.secondary, height: 44).disabled(line.quantity <= 1 || line.isSent)
                        .accessibilityIdentifier("line.minus")
                    Text("\(line.quantity)").font(.title3.bold().monospacedDigit()).frame(minWidth: 36)
                        .accessibilityIdentifier("line.quantity")
                    Button { actions.mutate { try OrderEngine.setQuantity(line.quantity + 1, lineId: line.id, in: &$0) } } label: { Image(systemName: "plus") }
                        .posButton(.secondary, height: 44).disabled(line.isSent)
                        .accessibilityIdentifier("line.plus")
                    Button { actions.onEdit(line) } label: { Text("Edit") }
                        .posButton(.secondary, height: 44).disabled(line.isSent)
                        .accessibilityIdentifier("line.edit")
                }
                HStack(spacing: Theme.Space.s) {
                    Button { actions.mutate { _ = try OrderEngine.duplicate(lineId: line.id, in: &$0) } } label: { Text("Repeat") }
                        .posButton(.secondary, height: 44).accessibilityIdentifier("line.duplicate")
                    Button { noteLine = line } label: { Text("Note") }
                        .posButton(.secondary, height: 44).disabled(line.isSent).accessibilityIdentifier("line.note")
                    Button { discountTarget = .line(line.id) } label: { Text("Disc.") }
                        .posButton(.secondary, height: 44).accessibilityIdentifier("line.discount")
                    if line.isSent {
                        Button { voidLine = line } label: { Text("Void") }
                            .posButton(.destructive, height: 44).accessibilityIdentifier("line.void")
                    } else {
                        Button {
                            actions.mutate { try OrderEngine.remove(lineId: line.id, in: &$0) }
                            selectedLineId = nil
                        } label: { Text("Remove") }
                            .posButton(.destructive, height: 44).accessibilityIdentifier("line.remove")
                    }
                }
            }
        }
        .padding(Theme.Space.s)
        .background(Theme.Palette.canvas)
    }

    var totals: some View {
        let t = order.totals
        return VStack(spacing: 4) {
            Divider()
            totalRow("Subtotal", t.subtotal)
            if t.discountTotal.isPositive { totalRow("Discounts", -t.discountTotal, color: Theme.Palette.success) }
            totalRow(order.taxInclusive ? "Tax (included)" : "Tax", t.tax)
            HStack {
                Text("Total").font(Theme.Font.total)
                Spacer()
                Text(t.total.display).font(Theme.Font.total).accessibilityIdentifier("ticket.total")
            }
            if order.amountPaid.isPositive {
                totalRow("Paid", -order.amountPaid)
                HStack {
                    Text("Balance Due").font(.headline)
                    Spacer()
                    Text(order.balanceDue.display).font(.headline.monospacedDigit()).accessibilityIdentifier("ticket.balance")
                }
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s)
    }

    func totalRow(_ label: String, _ amount: Money, color: Color = Theme.Palette.textSecondary) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(amount.display).monospacedDigit()
        }
        .font(.subheadline)
        .foregroundStyle(color)
    }

    var footer: some View {
        HStack(spacing: Theme.Space.s) {
            Button("Hold") { actions.onHold() }
                .posButton(.secondary, height: 56).disabled(order.lines.isEmpty)
                .accessibilityIdentifier("ticket.hold")
            Button("Send") { actions.onSend() }
                .posButton(.dark, height: 56).disabled(!order.hasUnsentItems)
                .accessibilityIdentifier("ticket.send")
            Button { actions.onPay() } label: {
                VStack(spacing: 0) {
                    Text("Pay")
                    Text(order.balanceDue.display).font(.caption.monospacedDigit())
                }
            }
            .posButton(.primary, height: 56).disabled(order.activeLines.isEmpty)
            .accessibilityIdentifier("ticket.pay")
        }
        .padding(Theme.Space.m)
        .background(Theme.Palette.surface)
    }
}

struct TicketLineRow: View {
    var line: OrderLine
    var isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(line.quantity > 1 ? "\(line.quantity)" : "").font(Theme.Font.ticketItem).frame(width: 22, alignment: .leading)
                Text(line.name).font(Theme.Font.ticketItem).strikethrough(line.isVoided)
                if line.isSent { Image(systemName: "paperplane.fill").font(.caption2).foregroundStyle(Theme.Palette.textSecondary).accessibilityLabel("Sent") }
                Spacer()
                Text((line.basePrice * line.quantity).display).font(Theme.Font.money).strikethrough(line.isVoided)
            }
            Group {
                if let s = line.size {
                    modRow(s.upcharge.isPositive ? "Size upgrade: \(s.displayName)" : s.displayName,
                           s.upcharge.isPositive ? "+" + (s.upcharge * line.quantity).display : nil)
                }
                ForEach(line.modifiers) { m in
                    modRow(String(repeating: "  ", count: m.depth) + m.displayName, m.price.isZero ? nil : "+" + (m.price * line.quantity).display)
                }
                if !line.specialInstructions.isEmpty { modRow("Note: \(line.specialInstructions)", nil).italic() }
                if let d = line.discount { modRow(d.label, "-" + line.discountAmount.display).foregroundStyle(Theme.Palette.success) }
                if line.isVoided { modRow("VOID: \(line.voidReason ?? "")", nil).foregroundStyle(Theme.Palette.danger) }
                if (line.size?.upcharge.isPositive ?? false) || line.modifiersTotal.isPositive || line.discount != nil {
                    HStack {
                        Spacer()
                        Text("Item Total \(line.netTotal.display)").font(.caption.bold().monospacedDigit())
                    }
                }
            }
            .padding(.leading, 22)
        }
        .foregroundStyle(line.isVoided ? Theme.Palette.textSecondary : Theme.Palette.textPrimary)
        .accessibilityElement(children: .combine)
    }

    func modRow(_ label: String, _ price: String?) -> some View {
        HStack {
            Text(label).font(Theme.Font.ticketMod).foregroundStyle(Theme.Palette.textSecondary)
            Spacer()
            if let price { Text(price).font(Theme.Font.ticketMod.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary) }
        }
    }
}
