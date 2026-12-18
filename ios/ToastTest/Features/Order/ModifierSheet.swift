import SwiftUI
import POSCore

/// Item + selection being configured in the modifier sheet (used by the training scenario editor).
struct ModifierTarget: Identifiable {
    var id: String { existingLineId ?? item.id + "-new" }
    var item: MenuItem
    var selection: ItemSelection
    var existingLineId: String?
}

/// Modifier screen: size (bump pricing), required/optional groups incl. nested groups, quantity, special request.
struct ModifierSheet: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var target: ModifierTarget
    var onDone: (OrderLine) -> Void
    @State private var selection: ItemSelection
    @State private var showIssues = false

    init(target: ModifierTarget, onDone: @escaping (OrderLine) -> Void) {
        self.target = target
        self.onDone = onDone
        _selection = State(initialValue: target.selection)
    }

    var body: some View {
        let menu = store.menu
        let item = target.item
        let issues = ModifierEngine.validate(item: item, selection: selection, in: menu)
        let preview = try? ModifierEngine.buildLine(item: item, selection: selection, in: menu)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    if !item.itemDescription.isEmpty {
                        Text(item.itemDescription).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    if let sizes = menu.resolvedSizes(for: item) {
                        groupHeader("Size", rule: "Required · Choose 1", missing: showIssues && issues.contains { $0.groupId == "size" })
                        grid {
                            ForEach(sizes.sizes, id: \.option.id) { rs in
                                OptionTile(title: rs.option.displayName,
                                           price: rs.upcharge.isPositive ? "+" + rs.upcharge.display : (rs.option.id == sizes.defaultSizeId ? "Default" : nil),
                                           selected: selection.sizeId == rs.option.id) {
                                    selection.sizeId = rs.option.id
                                }
                                .accessibilityIdentifier("size.\(rs.option.name)")
                            }
                        }
                    }
                    ForEach(ModifierEngine.activeGroups(for: item, selection: selection, in: menu), id: \.group.id) { pair in
                        let g = pair.group
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            groupHeader((pair.depth > 0 ? "↳ " : "") + g.name, rule: g.ruleDescription,
                                        missing: showIssues && issues.contains { $0.groupId == g.id })
                            grid {
                                ForEach(g.options.filter(\.isAvailable)) { o in
                                    OptionTile(title: o.name, price: o.price.isPositive ? "+" + o.price.display : nil,
                                               selected: selection.isSelected(group: g.id, option: o.id),
                                               prefix: g.kind == .removal ? "NO" : (g.kind == .substitution ? "SUB" : nil)) {
                                        let wasValid = ModifierEngine.validate(item: item, selection: selection, in: menu).isEmpty
                                        ModifierEngine.toggle(option: o, in: g, selection: &selection, item: item, menu: menu)
                                        trackTap(wasValid: wasValid)
                                    }
                                    .accessibilityIdentifier("opt.\(o.name)")
                                }
                            }
                        }
                        .padding(.leading, CGFloat(pair.depth) * Theme.Space.l)
                    }
                    groupHeader("Special Request", rule: "Optional", missing: false)
                    TextField("e.g. extra hot, allergy note", text: $selection.specialInstructions, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("modifier.note")
                    HStack {
                        Text("Quantity").font(.headline)
                        Spacer()
                        Button { selection.quantity = max(1, selection.quantity - 1) } label: { Image(systemName: "minus") }
                            .posButton(.secondary, height: 48).frame(width: 64).accessibilityIdentifier("qty.minus")
                        Text("\(selection.quantity)").font(.title2.bold().monospacedDigit()).frame(minWidth: 44)
                            .accessibilityIdentifier("qty.value")
                        Button { selection.quantity += 1 } label: { Image(systemName: "plus") }
                            .posButton(.secondary, height: 48).frame(width: 64).accessibilityIdentifier("qty.plus")
                    }
                }
                .padding(Theme.Space.l)
            }
            .background(Theme.Palette.canvas)
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("modifier.cancel") }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 4) {
                    if showIssues, let first = issues.first {
                        Text(first.message).font(.subheadline.bold()).foregroundStyle(Theme.Palette.danger)
                            .accessibilityIdentifier("modifier.issue")
                    }
                    Button {
                        guard let line = preview, issues.isEmpty else {
                            Haptics.error()
                            showIssues = true
                            if store.guided != nil { store.guided?.incorrectTaps += 1 }
                            return
                        }
                        Haptics.success()
                        onDone(line)
                        dismiss()
                    } label: {
                        HStack {
                            Text(target.existingLineId == nil ? "Add to Check" : "Update Item")
                            Spacer()
                            Text(preview.map { $0.grossTotal.display } ?? "—").monospacedDigit()
                        }
                        .padding(.horizontal, Theme.Space.l)
                    }
                    .posButton(issues.isEmpty ? .primary : .dark, height: 56)
                    .accessibilityIdentifier("modifier.done")
                }
                .padding(Theme.Space.m)
                .background(.bar)
            }
        }
    }

    /// In guided training, count selections that make a previously-valid item invalid as incorrect taps.
    func trackTap(wasValid: Bool) {
        guard store.guided != nil else { return }
        let nowValid = ModifierEngine.validate(item: target.item, selection: selection, in: store.menu).isEmpty
        if wasValid && !nowValid { store.guided?.incorrectTaps += 1 }
    }

    func groupHeader(_ title: String, rule: String, missing: Bool) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Text(rule).font(.caption.bold())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(missing ? .white : (rule.hasPrefix("Required") ? Theme.Palette.danger : Theme.Palette.textSecondary))
                .background(Capsule().fill(missing ? Theme.Palette.danger : Theme.Palette.surface))
        }
    }

    func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: Theme.Space.s)], spacing: Theme.Space.s, content: content)
    }
}

struct OptionTile: View {
    var title: String
    var price: String?
    var selected: Bool
    var prefix: String? = nil
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    if let prefix, selected { Text(prefix).font(.caption2.bold()) }
                    Text(title).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.leading)
                    if let price { Text(price).font(.caption.monospacedDigit()) }
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3)
            }
            .padding(Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .foregroundStyle(selected ? .white : Theme.Palette.textPrimary)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(selected ? Theme.Palette.selected : Theme.Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).stroke(selected ? Theme.Palette.selected : Theme.Palette.divider, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
