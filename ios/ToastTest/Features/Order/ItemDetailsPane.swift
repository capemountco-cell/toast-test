import SwiftUI
import POSCore

/// Toast item-details view (replaces the menu while an item is selected):
/// `− 1 +`  Details  Repeat  Remove/Void  ✓ Done, the item name, modifier-group buttons and item options,
/// then the options of the selected group.
struct ItemDetailsPane: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(\.pos) private var c
    var columns = 4
    var compact = false

    @State private var showDetails = false
    @State private var noteFor: OrderLine?
    @State private var discountLineId: String?
    @State private var voidLine: OrderLine?

    var body: some View {
        if let d = check.draft {
            let menu = store.menu
            let line = d.existingLineId.flatMap { id in check.order?.lines.first { $0.id == id } }
            let isSent = line?.isSent ?? false
            let issues = ModifierEngine.validate(item: d.item, selection: d.selection, in: menu)
            let missing = Set(issues.map(\.groupId))
            let grid = Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)
            VStack(alignment: .leading, spacing: 12) {
                actionRow(d, isSent: isSent)
                Text(d.item.name)
                    .font(.system(size: compact ? 22 : 26, weight: .bold))
                    .foregroundStyle(c.text)
                    .accessibilityIdentifier("item.title")
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: grid, spacing: 8) {
                            ForEach(check.groupButtons(for: d, menu: menu), id: \.id) { b in
                                groupButton(b, selected: d.activeGroupId == b.id, missing: d.showIssues && missing.contains(b.id), disabled: isSent)
                            }
                            if let line {
                                optionButton("Special Request", id: "item.specialRequest", disabled: isSent) { noteFor = line }
                                optionButton("Discount Item", id: "item.discount") { discountLineId = line.id }
                            }
                        }
                        Rectangle().fill(c.divider).frame(height: 1)
                        optionsGrid(d, grid: grid, disabled: isSent)
                        if d.showIssues, let first = issues.first {
                            Text("Required: \(first.message.replacingOccurrences(of: "Choose ", with: ""))")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(c.danger)
                                .accessibilityIdentifier("modifier.issue")
                        }
                        if isSent {
                            Text("This item was sent. Changes need a void and re-ring.")
                                .font(.footnote).foregroundStyle(c.textDim)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
            .alert(d.item.name, isPresented: $showDetails) {
                Button("OK", role: .cancel) {}
            } message: {
                Text([d.item.itemDescription, "Price \(d.item.basePrice.display)"].filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            .sheet(item: $noteFor) { l in
                NoteSheet(initial: l.specialInstructions) { note in
                    guard var dd = check.draft else { return }
                    dd.selection.specialInstructions = note
                    check.draft = dd
                    if let rebuilt = try? ModifierEngine.buildLine(item: dd.item, selection: dd.selection, in: store.menu, existingId: l.id) {
                        check.mutate(store) { try OrderEngine.replace(lineId: l.id, with: rebuilt, in: &$0) }
                    }
                }
            }
            .sheet(item: Binding(get: { discountLineId.map(DiscountTarget.line) }, set: { if $0 == nil { discountLineId = nil } })) { t in
                DiscountSheet(target: t) { discount in
                    guard case let .line(id) = t, let o = check.order else { return }
                    let apply: (String) -> Void = { approver in
                        var disc = discount
                        disc.approvedBy = approver
                        check.mutate(store) { try OrderEngine.applyLineDiscount(disc, lineId: id, in: &$0) }
                        store.audit(.discount, detail: "\(disc.label) on #\(o.number)", orderId: o.id, approver: approver)
                    }
                    if let req = store.authorize(.discount, reason: "Apply discount \(discount.label)", perform: apply) { check.approval = req }
                }
            }
            .sheet(item: $voidLine) { l in
                ReasonSheet(title: "Void \(l.name)", reasons: ["Customer changed mind", "Entered in error", "Quality issue", "86'd item"]) { reason in
                    check.removeDraft(store, voidReason: reason)
                }
            }
        }
    }

    /// Quantity and Done always share the first line; Details / Repeat / Remove (or Void) sit beside them
    /// when there is room and wrap onto a second line when the pane is narrow (iPad in portrait).
    func actionRow(_ d: ItemDraft, isSent: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                quantityControls(d, isSent: isSent)
                Spacer(minLength: 4)
                secondaryActions(d, isSent: isSent)
                doneButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    quantityControls(d, isSent: isSent)
                    Spacer(minLength: 4)
                    doneButton
                }
                HStack(spacing: 8) {
                    secondaryActions(d, isSent: isSent)
                    Spacer(minLength: 0)
                }
            }
        }
        .labelStyle(.titleAndIcon)
    }

    func quantityControls(_ d: ItemDraft, isSent: Bool) -> some View {
        HStack(spacing: 6) {
            circleButton("minus") { check.setDraftQuantity(d.selection.quantity - 1, store: store) }
                .disabled(d.selection.quantity <= 1 || isSent)
                .accessibilityIdentifier("qty.minus")
            Text("\(d.selection.quantity)")
                .font(.system(size: 18, weight: .medium).monospacedDigit())
                .frame(width: 46, height: 42)
                .background(RoundedRectangle(cornerRadius: 6).stroke(c.textDim, lineWidth: 1))
                .accessibilityIdentifier("qty.value")
            circleButton("plus") { check.setDraftQuantity(d.selection.quantity + 1, store: store) }
                .disabled(isSent)
                .accessibilityIdentifier("qty.plus")
        }
        .fixedSize()
    }

    @ViewBuilder
    func secondaryActions(_ d: ItemDraft, isSent: Bool) -> some View {
        if !compact {
            Button { showDetails = true } label: { Label("Details", systemImage: "doc.text") }
                .posKey(.outline, height: 42).fixedSize()
                .accessibilityIdentifier("item.details")
        }
        Button { check.repeatDraft(store) } label: { Label("Repeat", systemImage: "arrow.triangle.2.circlepath") }
            .posKey(.outline, height: 42).fixedSize()
            .accessibilityIdentifier("line.duplicate")
        if isSent, let id = d.existingLineId, let l = check.order?.lines.first(where: { $0.id == id }) {
            Button { voidLine = l } label: { Label("Void", systemImage: "nosign") }
                .posKey(.outline, height: 42).fixedSize()
                .disabled(l.isVoided)
                .accessibilityIdentifier("line.void")
        } else {
            Button { check.removeDraft(store) } label: { Label("Remove", systemImage: "nosign") }
                .posKey(.outline, height: 42).fixedSize()
                .accessibilityIdentifier("line.remove")
        }
    }

    var doneButton: some View {
        Button { check.commitDraft(store) } label: { Label("Done", systemImage: "checkmark") }
            .posKey(.primary, height: 42).fixedSize()
            .accessibilityIdentifier("modifier.done")
    }

    func circleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(c.text)
                .frame(width: 40, height: 40)
                .background(Circle().stroke(c.textDim, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    func groupButton(_ b: (id: String, name: String, required: Bool, depth: Int), selected: Bool, missing: Bool, disabled: Bool) -> some View {
        Button {
            Haptics.tap()
            check.draft?.activeGroupId = b.id
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 5).fill(c.isDark ? Color(hex: 0x1E2026) : c.tile)
                VStack(alignment: .leading, spacing: 2) {
                    if b.required { Text("REQUIRED").font(.system(size: 9, weight: .bold)).foregroundStyle(missing ? c.danger : c.textDim) }
                    Text((b.depth > 0 ? "↳ " : "") + b.name).font(.system(size: 15, weight: .medium)).lineLimit(2)
                }
                .foregroundStyle(c.text)
                .padding(10)
            }
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(missing ? c.danger : (selected ? c.text.opacity(0.85) : .clear), lineWidth: 3))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("group.\(b.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func optionButton(_ title: String, id: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(c.text)
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60, alignment: .bottomLeading)
                .background(RoundedRectangle(cornerRadius: 5).fill(c.tileAlt))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    func optionsGrid(_ d: ItemDraft, grid: [GridItem], disabled: Bool) -> some View {
        let menu = store.menu
        if d.activeGroupId == "size", let sizes = menu.resolvedSizes(for: d.item) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(sizes.sizes, id: \.option.id) { rs in
                    optionTile(rs.option.displayName, price: rs.upcharge, selected: d.selection.sizeId == rs.option.id, disabled: disabled) {
                        check.choose(sizeId: rs.option.id, store: store)
                    }
                    .accessibilityIdentifier("size.\(rs.option.name)")
                }
            }
        } else if let gid = d.activeGroupId, let g = menu.group(gid) {
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(g.options.filter(\.isAvailable)) { o in
                    let selected = d.selection.isSelected(group: g.id, option: o.id)
                    optionTile((g.kind == .removal ? "NO " : (g.kind == .substitution ? "SUB " : "")) + o.name, price: o.price, selected: selected, disabled: disabled) {
                        check.choose(option: o, group: g, store: store)
                    }
                    .accessibilityIdentifier("opt.\(o.name)")
                }
            }
            Text(g.ruleDescription).font(.system(size: 13)).foregroundStyle(c.textDim)
        } else {
            Text("No modifiers for this item.").font(.system(size: 14)).foregroundStyle(c.textDim)
        }
    }

    func optionTile(_ title: String, price: Money, selected: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text(title).font(.system(size: 15, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                if price.isPositive { Text("+" + price.display).font(.system(size: 12).monospacedDigit()).foregroundStyle(c.textDim) }
            }
            .foregroundStyle(c.text)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(c.isDark ? Color(hex: 0x1E2026) : c.tile))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? c.text.opacity(0.85) : .clear, lineWidth: 3))
            .shadow(color: .black.opacity(c.isDark ? 0 : 0.12), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
