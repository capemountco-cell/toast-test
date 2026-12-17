import Foundation

/// Read-only import of a restaurant's real menu from the Toast Menus API v2 (`GET /menus/v2/menus`) response.
///
/// This is the only Toast platform integration in Toast Test, and it only ever *reads* menu configuration.
/// Training orders are never sent to a live Toast restaurant. API credentials are held by a backend
/// function (see `ios/supabase/functions/toast-test-toast-menu`), never on the device. A JSON file
/// saved from the same endpoint can also be imported offline.
public enum ToastMenuImport {
    // MARK: Toast Menus v2 wire format (subset used for training)

    public struct Response: Decodable {
        public var restaurantGuid: String?
        public var menus: [ToastMenu]
        public var modifierGroupReferences: [String: ModGroupRef]?
        public var modifierOptionReferences: [String: ModOptionRef]?
    }

    public struct ToastMenu: Decodable {
        public var guid: String?
        public var name: String
        public var menuGroups: [Group]?
    }

    public struct Group: Decodable {
        public var guid: String?
        public var name: String
        public var menuGroups: [Group]?
        public var menuItems: [Item]?
    }

    public struct PricingRules: Decodable {
        public var sizeSpecificPricingGuid: String?
    }

    public struct Item: Decodable {
        public var guid: String?
        public var name: String
        public var description: String?
        public var price: Decimal?
        public var pricingStrategy: String?
        public var pricingRules: PricingRules?
        public var modifierGroupReferences: [Int]?
        public var visibility: [String]?
    }

    public struct ModGroupRef: Decodable {
        public var referenceId: Int?
        public var guid: String?
        public var name: String
        public var minSelections: Int?
        public var maxSelections: Int?
        public var requiredMode: String?
        public var isMultiSelect: Bool?
        public var modifierOptionReferences: [Int]?
    }

    public struct ModOptionRef: Decodable {
        public var referenceId: Int?
        public var guid: String?
        public var name: String
        public var price: Decimal?
        public var isDefault: Bool?
        public var modifierGroupReferences: [Int]?
    }

    public struct Summary: Equatable, Sendable {
        public var categories: Int
        public var items: Int
        public var modifierGroups: Int
        public var sizeTemplates: Int
        public var skipped: [String]
    }

    /// Exact decimal → cents (rounded half-up to the cent). No binary floating point involved.
    public static func money(_ d: Decimal?) -> Money {
        guard var value = d else { return .zero }
        value *= 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return Money(cents: NSDecimalNumber(decimal: rounded).intValue)
    }

    public static func decode(_ data: Data) throws -> Response {
        try JSONDecoder().decode(Response.self, from: data)
    }

    /// Converts a Toast menus response into a Toast Test menu.
    /// Toast "SIZE_PRICE" items become item-specific size templates (cheapest size = base price, others = upcharges).
    public static func convert(_ r: Response) -> (MenuConfig, Summary) {
        var menu = MenuConfig()
        var skipped: [String] = []
        let groupsByRef = r.modifierGroupReferences ?? [:]
        let optionsByRef = r.modifierOptionReferences ?? [:]
        var convertedGroupIds: [String: String] = [:] // Toast ref -> our id
        let colors: [TileColor] = [.orange, .blue, .green, .purple, .red, .teal, .pink, .brown, .indigo, .olive, .slate]

        func groupId(forRef ref: Int, depth: Int = 0) -> String? {
            let key = String(ref)
            if let existing = convertedGroupIds[key] { return existing }
            guard depth < 6, let g = groupsByRef[key] else { return nil }
            let id = "toast.group." + (g.guid ?? key)
            convertedGroupIds[key] = id
            var options: [ModifierOption] = []
            for oref in g.modifierOptionReferences ?? [] {
                guard let o = optionsByRef[String(oref)] else { continue }
                let nested = (o.modifierGroupReferences ?? []).compactMap { groupId(forRef: $0, depth: depth + 1) }
                options.append(ModifierOption(id: "toast.option." + (o.guid ?? String(oref)), name: o.name, price: money(o.price),
                                              isDefault: o.isDefault ?? false, nestedGroupIds: nested))
            }
            let required = g.requiredMode == "REQUIRED"
            var minSel = max(g.minSelections ?? 0, required ? 1 : 0)
            var maxSel = (g.isMultiSelect ?? false) ? (g.maxSelections ?? 0) : 1
            if maxSel < 0 { maxSel = 0 }
            if maxSel != 0 && minSel > maxSel { minSel = maxSel }
            minSel = min(minSel, options.count)
            menu.modifierGroups.append(ModifierGroup(id: id, name: g.name, minSelections: minSel, maxSelections: maxSel, options: options))
            return id
        }

        func visit(_ group: Group, parent: String?, sort: Int) {
            let catId = "toast.cat." + (group.guid ?? UUID().uuidString)
            menu.categories.append(MenuCategory(id: catId, name: group.name, color: colors[menu.categories.count % colors.count],
                                                parentId: parent, sortOrder: sort))
            for (i, item) in (group.menuItems ?? []).enumerated() {
                let itemId = "toast.item." + (item.guid ?? UUID().uuidString)
                var groupIds: [String] = []
                var sizeTemplateId: String?
                var base = money(item.price)
                let sizeGuid = item.pricingRules?.sizeSpecificPricingGuid
                for ref in item.modifierGroupReferences ?? [] {
                    guard let g = groupsByRef[String(ref)] else { continue }
                    if item.pricingStrategy == "SIZE_PRICE", let sg = sizeGuid, g.guid == sg {
                        let opts = (g.modifierOptionReferences ?? []).compactMap { optionsByRef[String($0)] }
                        guard !opts.isEmpty else { continue }
                        let prices = opts.map { money($0.price) }
                        base = prices.min() ?? .zero
                        let tId = "toast.size." + itemId
                        let sizes = zip(opts, prices).map { o, p in
                            SizeOption(id: tId + "." + (o.guid ?? o.name), name: o.name, ounces: ounces(in: o.name), upcharge: p - base)
                        }
                        let def = zip(opts, sizes).first { $0.0.isDefault == true }?.1.id ?? sizes.first?.id
                        menu.sizeTemplates.append(SizeTemplate(id: tId, name: "\(item.name) Sizes", sizes: sizes, defaultSizeId: def))
                        sizeTemplateId = tId
                    } else if let gid = groupId(forRef: ref) {
                        groupIds.append(gid)
                    }
                }
                if item.price == nil && sizeTemplateId == nil { skipped.append("\(item.name): open price (enter manually)") }
                menu.items.append(MenuItem(id: itemId, categoryId: catId, name: item.name, itemDescription: item.description ?? "",
                                           basePrice: base, sortOrder: i, modifierGroupIds: groupIds,
                                           sizeTemplateId: sizeTemplateId, usesSizes: sizeTemplateId != nil))
            }
            for (j, sub) in (group.menuGroups ?? []).enumerated() { visit(sub, parent: catId, sort: j) }
        }

        for menuDef in r.menus {
            let groups = menuDef.menuGroups ?? []
            if r.menus.count > 1 {
                // Multiple menus (e.g. Brunch, Bar): top-level category per menu, groups as subcategories.
                let mid = "toast.menu." + (menuDef.guid ?? menuDef.name)
                menu.categories.append(MenuCategory(id: mid, name: menuDef.name, color: colors[menu.categories.count % colors.count], sortOrder: menu.categories.count))
                for (j, g) in groups.enumerated() { visit(g, parent: mid, sort: j) }
            } else {
                for (j, g) in groups.enumerated() { visit(g, parent: nil, sort: j) }
            }
        }
        let summary = Summary(categories: menu.categories.count, items: menu.items.count, modifierGroups: menu.modifierGroups.count,
                              sizeTemplates: menu.sizeTemplates.count, skipped: skipped)
        return (menu, summary)
    }

    /// Finds an ounce count in a size name like "16 oz" or "Large (20oz)".
    static func ounces(in name: String) -> Int? {
        let lower = name.lowercased()
        guard let r = lower.range(of: "oz") else { return nil }
        let digits = lower[..<r.lowerBound].reversed().drop { $0 == " " }.prefix { $0.isNumber }
        return Int(String(digits.reversed()))
    }
}
