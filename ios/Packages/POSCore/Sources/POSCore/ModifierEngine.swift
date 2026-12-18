import Foundation

/// The raw choices made on the modifier screen for one item.
public struct ItemSelection: Hashable, Codable, Sendable {
    public var menuItemId: String
    public var sizeId: String?
    /// groupId -> selected option ids (ordered as tapped).
    public var choices: [String: [String]]
    public var specialInstructions: String
    public var quantity: Int

    public init(menuItemId: String, sizeId: String? = nil, choices: [String: [String]] = [:],
                specialInstructions: String = "", quantity: Int = 1) {
        self.menuItemId = menuItemId; self.sizeId = sizeId; self.choices = choices
        self.specialInstructions = specialInstructions; self.quantity = quantity
    }

    public func isSelected(group: String, option: String) -> Bool { choices[group]?.contains(option) ?? false }
}

public struct ModifierValidationIssue: Hashable, Sendable {
    public var groupId: String
    public var message: String
}

public enum ModifierEngine {
    /// A fresh selection with the default size and default modifier options pre-selected.
    public static func defaultSelection(for item: MenuItem, in menu: MenuConfig) -> ItemSelection {
        var sel = ItemSelection(menuItemId: item.id)
        sel.sizeId = menu.resolvedSizes(for: item)?.defaultSizeId
        var queue = menu.modifierGroups(for: item)
        var visited = Set<String>()
        while let g = queue.first {
            queue.removeFirst()
            guard visited.insert(g.id).inserted else { continue }
            let defaults = g.options.filter { $0.isDefault && $0.isAvailable }
            let limited = g.maxSelections == 0 ? defaults : Array(defaults.prefix(g.maxSelections))
            if !limited.isEmpty {
                sel.choices[g.id] = limited.map(\.id)
                for o in limited { queue.append(contentsOf: o.nestedGroupIds.compactMap(menu.group)) }
            }
        }
        return sel
    }

    /// Groups currently visible for a selection, with nesting depth. Nested groups appear only under chosen options.
    public static func activeGroups(for item: MenuItem, selection: ItemSelection, in menu: MenuConfig) -> [(group: ModifierGroup, depth: Int)] {
        var result: [(ModifierGroup, Int)] = []
        var visited = Set<String>()
        func visit(_ g: ModifierGroup, _ depth: Int) {
            guard depth < 8, visited.insert(g.id).inserted else { return }
            result.append((g, depth))
            for oid in selection.choices[g.id] ?? [] {
                guard let o = g.options.first(where: { $0.id == oid }) else { continue }
                for nid in o.nestedGroupIds { if let ng = menu.group(nid) { visit(ng, depth + 1) } }
            }
        }
        for g in menu.modifierGroups(for: item) { visit(g, 0) }
        return result
    }

    /// Toggles an option, honoring single/multi select and max rules. Deselecting prunes now-hidden nested choices.
    public static func toggle(option: ModifierOption, in group: ModifierGroup, selection: inout ItemSelection,
                              item: MenuItem, menu: MenuConfig) {
        var current = selection.choices[group.id] ?? []
        if let idx = current.firstIndex(of: option.id) {
            current.remove(at: idx)
        } else if group.isSingleSelect {
            current = [option.id]
        } else if group.maxSelections == 0 || current.count < group.maxSelections {
            current.append(option.id)
        } else {
            // At the limit: replace the oldest choice (Toast-style rolling selection).
            current.removeFirst()
            current.append(option.id)
        }
        selection.choices[group.id] = current.isEmpty ? nil : current
        prune(selection: &selection, item: item, menu: menu)
    }

    /// Drops choices for groups that are no longer reachable.
    public static func prune(selection: inout ItemSelection, item: MenuItem, menu: MenuConfig) {
        let active = Set(activeGroups(for: item, selection: selection, in: menu).map(\.group.id))
        for key in selection.choices.keys where !active.contains(key) { selection.choices[key] = nil }
    }

    public static func validate(item: MenuItem, selection: ItemSelection, in menu: MenuConfig) -> [ModifierValidationIssue] {
        var issues: [ModifierValidationIssue] = []
        if let sizes = menu.resolvedSizes(for: item) {
            if selection.sizeId == nil || !sizes.sizes.contains(where: { $0.option.id == selection.sizeId }) {
                issues.append(.init(groupId: "size", message: "Choose a size"))
            }
        }
        for (g, _) in activeGroups(for: item, selection: selection, in: menu) {
            let n = selection.choices[g.id]?.count ?? 0
            if n < g.minSelections {
                issues.append(.init(groupId: g.id, message: g.minSelections == 1 ? "Choose \(g.name)" : "Choose at least \(g.minSelections) \(g.name)"))
            }
            if g.maxSelections > 0 && n > g.maxSelections {
                issues.append(.init(groupId: g.id, message: "Choose at most \(g.maxSelections) \(g.name)"))
            }
        }
        if selection.quantity < 1 { issues.append(.init(groupId: "qty", message: "Quantity must be at least 1")) }
        return issues
    }

    /// Builds an order line, snapshotting current prices so later menu changes never alter it.
    public static func buildLine(item: MenuItem, selection: ItemSelection, in menu: MenuConfig, existingId: String? = nil) throws -> OrderLine {
        let issues = validate(item: item, selection: selection, in: menu)
        if let first = issues.first { throw POSError.modifiersIncomplete(first.message) }
        var size: LineSize?
        if let sizes = menu.resolvedSizes(for: item), let sid = selection.sizeId, let rs = sizes.sizes.first(where: { $0.option.id == sid }) {
            size = LineSize(sizeId: sid, name: rs.option.name, ounces: rs.option.ounces, upcharge: rs.upcharge,
                            isDefault: sid == sizes.defaultSizeId)
        }
        var mods: [LineModifier] = []
        for (g, depth) in activeGroups(for: item, selection: selection, in: menu) {
            for oid in selection.choices[g.id] ?? [] {
                guard let o = g.options.first(where: { $0.id == oid }) else { continue }
                mods.append(LineModifier(groupId: g.id, groupName: g.name, optionId: o.id, name: o.name, price: o.price, depth: depth, kind: g.kind))
            }
        }
        return OrderLine(id: existingId ?? UUID().uuidString, menuItemId: item.id, name: item.name, basePrice: item.basePrice,
                         quantity: selection.quantity, size: size, modifiers: mods,
                         specialInstructions: selection.specialInstructions.trimmingCharacters(in: .whitespacesAndNewlines),
                         isTaxable: item.isTaxable, selection: selection)
    }
}
