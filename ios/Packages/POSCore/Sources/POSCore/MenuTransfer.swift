import Foundation

/// JSON and CSV import/export of menu configurations.
public enum MenuTransfer {
    public struct Document: Codable, Sendable {
        public var format: String
        public var version: Int
        public var exportedAt: Date
        public var menu: MenuConfig
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func exportJSON(_ menu: MenuConfig, now: Date = Date()) throws -> Data {
        var m = menu
        for i in m.items.indices { m.items[i].imageData = nil } // keep exports portable
        return try encoder().encode(Document(format: "toast-test-menu", version: 1, exportedAt: now, menu: m))
    }

    public static func importJSON(_ data: Data) throws -> MenuConfig {
        let menu: MenuConfig
        if let doc = try? decoder().decode(Document.self, from: data) { menu = doc.menu }
        else { menu = try decoder().decode(MenuConfig.self, from: data) }
        let issues = menu.validationIssues()
        if !issues.isEmpty { throw TransferError.invalid(issues) }
        return menu
    }

    public enum TransferError: Error, LocalizedError, Equatable {
        case invalid([String])
        case badCSV(String)
        public var errorDescription: String? {
            switch self {
            case let .invalid(i): return "Menu has problems:\n" + i.prefix(8).joined(separator: "\n")
            case let .badCSV(m): return "CSV error: \(m)"
            }
        }
    }

    public static let csvHeader = ["category", "subcategory", "item", "description", "price", "color", "available", "size_template", "modifier_groups", "sort", "taxable"]

    static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") { return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return s
    }

    public static func exportCSV(_ menu: MenuConfig) -> String {
        var rows = [csvHeader.joined(separator: ",")]
        for item in menu.items.sorted(by: { ($0.categoryId, $0.sortOrder) < ($1.categoryId, $1.sortOrder) }) {
            guard let cat = menu.category(item.categoryId) else { continue }
            let parent = cat.parentId.flatMap(menu.category)
            let fields = [parent?.name ?? cat.name, parent == nil ? "" : cat.name, item.name, item.itemDescription,
                          item.basePrice.decimalString, (item.color ?? cat.color).rawValue, item.isAvailable ? "yes" : "no",
                          item.sizeTemplateId.flatMap(menu.template)?.name ?? "",
                          menu.modifierGroups(for: item).map(\.name).joined(separator: ";"), String(item.sortOrder),
                          item.isTaxable ? "yes" : "no"]
            rows.append(fields.map(csvEscape).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// RFC 4180-style parser (quoted fields, escaped quotes, embedded newlines).
    public static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\n":
                    row.append(field); field = ""
                    if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                    row = []
                default: field.append(c)
                }
            }
            i += 1
        }
        return rows
    }

    /// Merges CSV items into a menu. Categories are matched by name (created when missing);
    /// items are matched by category + name (updated) or added. Size templates and modifier groups are matched by name.
    public static func importCSV(_ text: String, into base: MenuConfig) throws -> (menu: MenuConfig, added: Int, updated: Int) {
        let rows = parseCSV(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else { throw TransferError.badCSV("empty file") }
        func col(_ n: String) -> Int? { header.firstIndex(of: n) }
        guard let ci = col("category"), let ii = col("item"), let pi = col("price") else {
            throw TransferError.badCSV("header must include category, item, price")
        }
        var menu = base
        var added = 0, updated = 0
        func categoryId(named name: String, parent: String?) -> String {
            if let c = menu.categories.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.parentId == parent }) { return c.id }
            let colors = TileColor.allCases
            let c = MenuCategory(name: name, color: colors[menu.categories.count % colors.count], parentId: parent, sortOrder: menu.categories.count)
            menu.categories.append(c)
            return c.id
        }
        for (n, r) in rows.dropFirst().enumerated() {
            func v(_ i: Int?) -> String { guard let i, i < r.count else { return "" }; return r[i].trimmingCharacters(in: .whitespaces) }
            let catName = v(ci), itemName = v(ii)
            guard !catName.isEmpty, !itemName.isEmpty else { throw TransferError.badCSV("row \(n + 2): category and item are required") }
            guard let price = Money(parsing: v(pi)), !price.isNegative else { throw TransferError.badCSV("row \(n + 2): invalid price '\(v(pi))'") }
            var catId = categoryId(named: catName, parent: nil)
            let sub = v(col("subcategory"))
            if !sub.isEmpty { catId = categoryId(named: sub, parent: catId) }
            let groupNames = v(col("modifier_groups")).split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var groupIds: [String] = []
            for g in groupNames {
                guard let grp = menu.modifierGroups.first(where: { $0.name.caseInsensitiveCompare(g) == .orderedSame }) else {
                    throw TransferError.badCSV("row \(n + 2): unknown modifier group '\(g)'")
                }
                groupIds.append(grp.id)
            }
            let tName = v(col("size_template"))
            var tId: String?
            if !tName.isEmpty {
                guard let t = menu.sizeTemplates.first(where: { $0.name.caseInsensitiveCompare(tName) == .orderedSame }) else {
                    throw TransferError.badCSV("row \(n + 2): unknown size template '\(tName)'")
                }
                tId = t.id
            }
            let avail = v(col("available")).lowercased()
            let taxable = v(col("taxable")).lowercased()
            if let idx = menu.items.firstIndex(where: { $0.categoryId == catId && $0.name.caseInsensitiveCompare(itemName) == .orderedSame }) {
                menu.items[idx].basePrice = price
                menu.items[idx].itemDescription = v(col("description"))
                if let c = TileColor(rawValue: v(col("color")).lowercased()) { menu.items[idx].color = c }
                if !avail.isEmpty { menu.items[idx].isAvailable = !["no", "false", "0"].contains(avail) }
                if !taxable.isEmpty { menu.items[idx].isTaxable = !["no", "false", "0"].contains(taxable) }
                if col("modifier_groups") != nil { menu.items[idx].modifierGroupIds = groupIds }
                if col("size_template") != nil { menu.items[idx].sizeTemplateId = tId }
                if let s = Int(v(col("sort"))) { menu.items[idx].sortOrder = s }
                updated += 1
            } else {
                menu.items.append(MenuItem(categoryId: catId, name: itemName, itemDescription: v(col("description")), basePrice: price,
                                           color: TileColor(rawValue: v(col("color")).lowercased()),
                                           isAvailable: !["no", "false", "0"].contains(avail), sortOrder: Int(v(col("sort"))) ?? n,
                                           modifierGroupIds: groupIds, sizeTemplateId: tId,
                                           isTaxable: !["no", "false", "0"].contains(taxable)))
                added += 1
            }
        }
        return (menu, added, updated)
    }
}
