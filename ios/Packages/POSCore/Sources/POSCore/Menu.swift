import Foundation

/// Named tile colors used for menu buttons (Toast-style color coding).
public enum TileColor: String, Codable, CaseIterable, Sendable {
    case orange, red, pink, purple, indigo, blue, teal, green, olive, brown, gray, slate
}

public struct MenuCategory: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var color: TileColor
    /// Set for subcategories (menu "subgroups").
    public var parentId: String?
    public var sortOrder: Int
    /// Category-level size pricing template, used when an item has none of its own.
    public var sizeTemplateId: String?
    public var isVisible: Bool

    public init(id: String = UUID().uuidString, name: String, color: TileColor, parentId: String? = nil,
                sortOrder: Int = 0, sizeTemplateId: String? = nil, isVisible: Bool = true) {
        self.id = id; self.name = name; self.color = color; self.parentId = parentId
        self.sortOrder = sortOrder; self.sizeTemplateId = sizeTemplateId; self.isVisible = isVisible
    }
}

/// How a size's upcharge is computed.
public enum SizePricingRule: Hashable, Codable, Sendable {
    /// Every size carries its own fixed upcharge.
    case fixed
    /// Upcharge = (size ounces - base ounces) * centsPerOunce, never below zero.
    case perOunce(baseOunces: Int, centsPerOunce: Int)
}

public struct SizeOption: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    /// Fluid ounces; nil for non-volume sizes (e.g. "Half", "Full").
    public var ounces: Int?
    public var upcharge: Money

    public init(id: String = UUID().uuidString, name: String, ounces: Int? = nil, upcharge: Money = .zero) {
        self.id = id; self.name = name; self.ounces = ounces; self.upcharge = upcharge
    }

    public var displayName: String {
        if let oz = ounces, !name.localizedCaseInsensitiveContains("oz") { return "\(name) (\(oz) oz)" }
        return name
    }
}

/// A reusable list of sizes with prices ("bump pricing" template).
public struct SizeTemplate: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var sizes: [SizeOption]
    public var defaultSizeId: String?
    public var rule: SizePricingRule
    /// The global template applies to every item that has no category or item template.
    public var isGlobal: Bool

    public init(id: String = UUID().uuidString, name: String, sizes: [SizeOption], defaultSizeId: String? = nil,
                rule: SizePricingRule = .fixed, isGlobal: Bool = false) {
        self.id = id; self.name = name; self.sizes = sizes; self.defaultSizeId = defaultSizeId
        self.rule = rule; self.isGlobal = isGlobal
    }

    public func upcharge(for size: SizeOption) -> Money {
        switch rule {
        case .fixed: return size.upcharge
        case let .perOunce(base, perOz):
            guard let oz = size.ounces else { return size.upcharge }
            return Money(cents: max(0, (oz - base) * perOz))
        }
    }

    public var defaultSize: SizeOption? {
        sizes.first { $0.id == defaultSizeId } ?? sizes.first
    }
}

public struct ModifierOption: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var price: Money
    public var isDefault: Bool
    /// Groups that open when this option is chosen (nested modifiers).
    public var nestedGroupIds: [String]
    public var isAvailable: Bool

    public init(id: String = UUID().uuidString, name: String, price: Money = .zero, isDefault: Bool = false,
                nestedGroupIds: [String] = [], isAvailable: Bool = true) {
        self.id = id; self.name = name; self.price = price; self.isDefault = isDefault
        self.nestedGroupIds = nestedGroupIds; self.isAvailable = isAvailable
    }
}

public enum ModifierGroupKind: String, Codable, Sendable, CaseIterable {
    case standard
    /// Substitutions print as "SUB <option>".
    case substitution
    /// Removals print as "NO <option>".
    case removal
}

public struct ModifierGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var minSelections: Int
    /// 0 means unlimited.
    public var maxSelections: Int
    public var options: [ModifierOption]
    public var kind: ModifierGroupKind

    public init(id: String = UUID().uuidString, name: String, minSelections: Int = 0, maxSelections: Int = 1,
                options: [ModifierOption], kind: ModifierGroupKind = .standard) {
        self.id = id; self.name = name; self.minSelections = minSelections; self.maxSelections = maxSelections
        self.options = options; self.kind = kind
    }

    public var isRequired: Bool { minSelections > 0 }
    public var isSingleSelect: Bool { maxSelections == 1 }

    public var ruleDescription: String {
        if minSelections == 1 && maxSelections == 1 { return "Required · Choose 1" }
        if minSelections > 0 && maxSelections == 0 { return "Required · Choose at least \(minSelections)" }
        if minSelections > 0 { return "Required · Choose \(minSelections)–\(maxSelections)" }
        if maxSelections == 0 { return "Optional · Choose any" }
        if maxSelections == 1 { return "Optional · Choose up to 1" }
        return "Optional · Choose up to \(maxSelections)"
    }
}

public struct MenuItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var categoryId: String
    public var name: String
    public var itemDescription: String
    public var basePrice: Money
    /// nil inherits the category color.
    public var color: TileColor?
    public var isAvailable: Bool
    public var sortOrder: Int
    public var modifierGroupIds: [String]
    /// Item-level template; overrides category/global templates.
    public var sizeTemplateId: String?
    /// Item-specific per-size upcharge overrides keyed by SizeOption.id.
    public var sizeUpchargeOverrides: [String: Money]
    /// Item-specific default size override.
    public var defaultSizeIdOverride: String?
    /// Set to false to suppress any inherited sizes (e.g. a muffin in a category with sizes).
    public var usesSizes: Bool
    public var imageData: Data?
    public var isTaxable: Bool

    public init(id: String = UUID().uuidString, categoryId: String, name: String, itemDescription: String = "",
                basePrice: Money, color: TileColor? = nil, isAvailable: Bool = true, sortOrder: Int = 0,
                modifierGroupIds: [String] = [], sizeTemplateId: String? = nil,
                sizeUpchargeOverrides: [String: Money] = [:], defaultSizeIdOverride: String? = nil,
                usesSizes: Bool = true, imageData: Data? = nil, isTaxable: Bool = true) {
        self.id = id; self.categoryId = categoryId; self.name = name; self.itemDescription = itemDescription
        self.basePrice = basePrice; self.color = color; self.isAvailable = isAvailable; self.sortOrder = sortOrder
        self.modifierGroupIds = modifierGroupIds; self.sizeTemplateId = sizeTemplateId
        self.sizeUpchargeOverrides = sizeUpchargeOverrides; self.defaultSizeIdOverride = defaultSizeIdOverride
        self.usesSizes = usesSizes; self.imageData = imageData; self.isTaxable = isTaxable
    }
}

/// Resolved size choices for a specific item after applying template precedence and overrides.
public struct ResolvedSize: Hashable, Sendable {
    public var option: SizeOption
    public var upcharge: Money
}

public struct ResolvedSizes: Hashable, Sendable {
    public var templateId: String
    public var sizes: [ResolvedSize]
    public var defaultSizeId: String?
    public var defaultSize: ResolvedSize? { sizes.first { $0.option.id == defaultSizeId } ?? sizes.first }
}

/// The complete configurable menu. Serialized for import/export and sync.
public struct MenuConfig: Hashable, Codable, Sendable {
    public var categories: [MenuCategory]
    public var items: [MenuItem]
    public var modifierGroups: [ModifierGroup]
    public var sizeTemplates: [SizeTemplate]

    public init(categories: [MenuCategory] = [], items: [MenuItem] = [], modifierGroups: [ModifierGroup] = [],
                sizeTemplates: [SizeTemplate] = []) {
        self.categories = categories; self.items = items; self.modifierGroups = modifierGroups
        self.sizeTemplates = sizeTemplates
    }

    public func category(_ id: String) -> MenuCategory? { categories.first { $0.id == id } }
    public func item(_ id: String) -> MenuItem? { items.first { $0.id == id } }
    public func group(_ id: String) -> ModifierGroup? { modifierGroups.first { $0.id == id } }
    public func template(_ id: String) -> SizeTemplate? { sizeTemplates.first { $0.id == id } }

    public var topLevelCategories: [MenuCategory] {
        categories.filter { $0.parentId == nil && $0.isVisible }.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    public func subcategories(of id: String) -> [MenuCategory] {
        categories.filter { $0.parentId == id && $0.isVisible }.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    public func items(in categoryId: String) -> [MenuItem] {
        items.filter { $0.categoryId == categoryId }.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    public func color(for item: MenuItem) -> TileColor {
        item.color ?? category(item.categoryId)?.color ?? .gray
    }

    /// Template precedence: item template > category (walking up parents) > global template.
    public func sizeTemplate(for item: MenuItem) -> SizeTemplate? {
        guard item.usesSizes else { return nil }
        if let t = item.sizeTemplateId.flatMap(template) { return t }
        var cat = category(item.categoryId)
        var guardCount = 0
        while let c = cat, guardCount < 16 {
            if let t = c.sizeTemplateId.flatMap(template) { return t }
            cat = c.parentId.flatMap(category)
            guardCount += 1
        }
        return sizeTemplates.first { $0.isGlobal }
    }

    public func resolvedSizes(for item: MenuItem) -> ResolvedSizes? {
        guard let t = sizeTemplate(for: item), !t.sizes.isEmpty else { return nil }
        let sizes = t.sizes.map { s in
            ResolvedSize(option: s, upcharge: item.sizeUpchargeOverrides[s.id] ?? t.upcharge(for: s))
        }
        let def = item.defaultSizeIdOverride.flatMap { id in t.sizes.contains { $0.id == id } ? id : nil } ?? t.defaultSize?.id
        return ResolvedSizes(templateId: t.id, sizes: sizes, defaultSizeId: def)
    }

    public func modifierGroups(for item: MenuItem) -> [ModifierGroup] {
        item.modifierGroupIds.compactMap(group)
    }

    /// Validation problems an admin should fix (dangling references, impossible rules).
    public func validationIssues() -> [String] {
        var issues: [String] = []
        let catIds = Set(categories.map(\.id)), groupIds = Set(modifierGroups.map(\.id)), tIds = Set(sizeTemplates.map(\.id))
        for i in items {
            if !catIds.contains(i.categoryId) { issues.append("\(i.name): unknown category") }
            for g in i.modifierGroupIds where !groupIds.contains(g) { issues.append("\(i.name): unknown modifier group \(g)") }
            if let t = i.sizeTemplateId, !tIds.contains(t) { issues.append("\(i.name): unknown size template") }
            if i.basePrice.isNegative { issues.append("\(i.name): negative price") }
        }
        for g in modifierGroups {
            if g.maxSelections != 0 && g.minSelections > g.maxSelections { issues.append("\(g.name): minimum exceeds maximum") }
            if g.minSelections > g.options.count { issues.append("\(g.name): requires more options than exist") }
            for o in g.options { for n in o.nestedGroupIds where !groupIds.contains(n) { issues.append("\(g.name)/\(o.name): unknown nested group") } }
        }
        if sizeTemplates.filter(\.isGlobal).count > 1 { issues.append("More than one global size template") }
        return issues
    }
}
