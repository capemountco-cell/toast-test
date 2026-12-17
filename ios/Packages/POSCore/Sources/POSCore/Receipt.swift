import Foundation

public enum PaperWidth: String, Codable, CaseIterable, Sendable, Identifiable {
    case mm58, mm80, letter, a4
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .mm58: return "58 mm"
        case .mm80: return "80 mm"
        case .letter: return "US Letter"
        case .a4: return "A4"
        }
    }
    /// Characters per line in Font A on thermal printers; page layouts use a wider monospace column.
    public var columns: Int {
        switch self {
        case .mm58: return 32
        case .mm80: return 48
        case .letter, .a4: return 64
        }
    }
    public var isThermal: Bool { self == .mm58 || self == .mm80 }
}

/// One logical receipt line. Renderers (text, ESC/POS, PDF) decide how to draw it.
public enum ReceiptLine: Hashable, Sendable {
    case title(String)
    case centered(String)
    case text(String)
    case pair(String, String)
    case indentedPair(String, String)
    case bold(String, String)
    case divider
    case blank
    case banner(String)
}

public struct Receipt: Hashable, Sendable {
    public var lines: [ReceiptLine]
    public var orderNumber: Int

    public init(lines: [ReceiptLine], orderNumber: Int) {
        self.lines = lines
        self.orderNumber = orderNumber
    }
}

public enum ReceiptBuilder {
    public static let trainingBanner = "TRAINING RECEIPT — NOT A REAL SALE"

    static func dateString(_ date: Date, tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "MM/dd/yyyy h:mm a"
        return f.string(from: date)
    }

    public static func build(order: Order, settings: BusinessSettings, isReprint: Bool = false, now: Date = Date()) -> Receipt {
        let sym = settings.currencySymbol
        func m(_ x: Money) -> String { x.formatted(symbol: sym) }
        var L: [ReceiptLine] = []
        L.append(.banner(trainingBanner))
        L.append(.title(settings.name))
        if !settings.addressLine1.isEmpty { L.append(.centered(settings.addressLine1)) }
        if !settings.addressLine2.isEmpty { L.append(.centered(settings.addressLine2)) }
        if !settings.phone.isEmpty { L.append(.centered(settings.phone)) }
        if !settings.website.isEmpty { L.append(.centered(settings.website)) }
        L.append(.blank)
        L.append(.bold("Order #\(order.number)", order.diningOption.label))
        L.append(.pair("Date", dateString(order.closedAt ?? order.createdAt, tz: settings.timeZone)))
        L.append(.pair("Server", order.employeeName))
        if !order.customerName.isEmpty { L.append(.pair("Guest", order.customerName)) }
        if !order.tableName.isEmpty { L.append(.pair("Table", order.tableName)) }
        if isReprint { L.append(.centered("*** REPRINT \(dateString(now, tz: settings.timeZone)) ***")) }
        if order.status == .voided { L.append(.centered("*** VOID ***")) }
        L.append(.divider)

        for line in order.lines {
            let qty = line.quantity
            let label = qty > 1 ? "\(qty) \(line.name)" : line.name
            if line.isVoided {
                L.append(.pair("VOID \(label)", m(.zero)))
                continue
            }
            L.append(.pair(label, m(line.basePrice * qty)))
            if qty > 1 { L.append(.indentedPair("@ \(m(line.basePrice)) ea", "")) }
            if let s = line.size {
                if s.upcharge.isPositive {
                    L.append(.indentedPair("Size upgrade: \(s.displayName)", "+" + m(s.upcharge * qty)))
                } else {
                    L.append(.indentedPair("Size: \(s.displayName)", ""))
                }
            }
            for mod in line.modifiers {
                let indent = String(repeating: "  ", count: mod.depth)
                L.append(.indentedPair(indent + mod.displayName, mod.price.isZero ? "" : "+" + m(mod.price * qty)))
            }
            if !line.specialInstructions.isEmpty { L.append(.indentedPair("Note: \(line.specialInstructions)", "")) }
            if let d = line.discount { L.append(.indentedPair(d.label, "-" + m(line.discountAmount))) }
            if line.size != nil || !line.modifiers.isEmpty || line.discount != nil {
                L.append(.indentedPair("Item Total", m(line.netTotal)))
            }
        }
        L.append(.divider)
        let t = order.totals
        L.append(.pair("Subtotal", m(t.subtotal)))
        if t.itemDiscounts.isPositive { L.append(.pair("Item Discounts", "-" + m(t.itemDiscounts))) }
        var remaining = t.subtotal - t.itemDiscounts
        for d in order.orderDiscounts {
            let a = d.amount(on: remaining); remaining -= a
            L.append(.pair(d.label, "-" + m(a)))
        }
        L.append(.pair(order.taxInclusive ? "Tax (incl. \(order.taxRate.displayString))" : "Tax (\(order.taxRate.displayString))", m(t.tax)))
        L.append(.bold("Total", m(t.total)))
        if order.tipTotal.isPositive {
            L.append(.pair("Tip", m(order.tipTotal)))
            L.append(.bold("Total w/ Tip", m(t.total + order.tipTotal)))
        }
        L.append(.divider)
        for p in order.payments {
            switch p.status {
            case .approved:
                var name = p.method.label
                if let l4 = p.cardLast4 { name += " ****\(l4)" }
                L.append(.pair(name, m(p.amount)))
                if let tendered = p.tendered {
                    L.append(.indentedPair("Cash Tendered", m(tendered)))
                    L.append(.indentedPair("Change Due", m(p.change)))
                }
                if p.tip.isPositive { L.append(.indentedPair("Tip", m(p.tip))) }
                if let a = p.authCode { L.append(.indentedPair("Auth \(a) (simulated)", "")) }
            default:
                L.append(.indentedPair("\(p.method.label) \(p.status == .cancelled ? "CANCELLED" : "DECLINED")", m(p.amount)))
            }
        }
        if order.balanceDue.isPositive && order.status == .open { L.append(.bold("Balance Due", m(order.balanceDue))) }
        for r in order.refunds {
            L.append(.pair("REFUND \(r.method.label)", "-" + m(r.amount)))
            if !r.reason.isEmpty { L.append(.indentedPair(r.reason, "")) }
        }
        L.append(.divider)
        if !settings.receiptFooter.isEmpty {
            for f in settings.receiptFooter.split(separator: "\n") { L.append(.centered(String(f))) }
        }
        L.append(.blank)
        L.append(.banner(trainingBanner))
        L.append(.centered("Toast Test is an independent training simulator."))
        L.append(.centered("No payment was processed."))
        return Receipt(lines: L, orderNumber: order.number)
    }

    /// Kitchen/bar chit for sent items (no prices).
    public static func kitchenTicket(order: Order, lines: [OrderLine], station: String, settings: BusinessSettings, now: Date = Date()) -> Receipt {
        var L: [ReceiptLine] = [.banner("TRAINING"), .title("\(station) — #\(order.number)"),
                                .pair(order.diningOption.label, dateString(now, tz: settings.timeZone)),
                                .pair("Server", order.employeeName)]
        if !order.customerName.isEmpty { L.append(.pair("Guest", order.customerName)) }
        if !order.tableName.isEmpty { L.append(.pair("Table", order.tableName)) }
        L.append(.divider)
        for line in lines {
            L.append(.bold("\(line.quantity) x \(line.name)", ""))
            if let s = line.size { L.append(.indentedPair(s.displayName, "")) }
            for mod in line.modifiers { L.append(.indentedPair(String(repeating: "  ", count: mod.depth) + mod.displayName, "")) }
            if !line.specialInstructions.isEmpty { L.append(.indentedPair("** \(line.specialInstructions)", "")) }
        }
        L.append(.divider)
        return Receipt(lines: L, orderNumber: order.number)
    }
}

public enum ReceiptTextRenderer {
    /// Wraps text to a column width, breaking on spaces where possible.
    public static func wrap(_ s: String, width: Int) -> [String] {
        guard width > 0 else { return [s] }
        var out: [String] = []
        var current = ""
        for word in s.split(separator: " ", omittingEmptySubsequences: false) {
            var w = String(word)
            while w.count > width {
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(w.prefix(width))); w = String(w.dropFirst(width))
            }
            if current.isEmpty { current = w }
            else if current.count + 1 + w.count <= width { current += " " + w }
            else { out.append(current); current = w }
        }
        if !current.isEmpty || out.isEmpty { out.append(current) }
        return out
    }

    public static func pair(_ l: String, _ r: String, width: Int, indent: Int = 0) -> [String] {
        let pad = String(repeating: " ", count: indent)
        let leftWidth = max(1, width - r.count - 1 - indent)
        var rows = wrap(l, width: leftWidth).map { pad + $0 }
        if r.isEmpty { return rows }
        let last = rows.removeLast()
        let spaces = max(1, width - last.count - r.count)
        rows.append(last + String(repeating: " ", count: spaces) + r)
        return rows
    }

    public static func center(_ s: String, width: Int) -> [String] {
        wrap(s, width: width).map { line in
            let pad = max(0, (width - line.count) / 2)
            return String(repeating: " ", count: pad) + line
        }
    }

    public static func render(_ receipt: Receipt, columns: Int) -> String {
        render(lines: receipt.lines, columns: columns).joined(separator: "\n")
    }

    public static func render(lines: [ReceiptLine], columns: Int) -> [String] {
        var out: [String] = []
        for line in lines {
            switch line {
            case let .title(s), let .centered(s): out += center(s, width: columns)
            case let .banner(s): out += center("*" + s + "*", width: columns)
            case let .text(s): out += wrap(s, width: columns)
            case let .pair(l, r), let .bold(l, r): out += pair(l, r, width: columns)
            case let .indentedPair(l, r): out += pair(l, r, width: columns, indent: 2)
            case .divider: out.append(String(repeating: "-", count: columns))
            case .blank: out.append("")
            }
        }
        return out
    }
}

/// Encodes receipts with the documented Epson ESC/POS command subset supported by most 58/80 mm thermal printers.
public enum ESCPOSEncoder {
    public static let initialize: [UInt8] = [0x1B, 0x40]
    public static let alignLeft: [UInt8] = [0x1B, 0x61, 0x00]
    public static let alignCenter: [UInt8] = [0x1B, 0x61, 0x01]
    public static let boldOn: [UInt8] = [0x1B, 0x45, 0x01]
    public static let boldOff: [UInt8] = [0x1B, 0x45, 0x00]
    public static let doubleSize: [UInt8] = [0x1D, 0x21, 0x11]
    public static let normalSize: [UInt8] = [0x1D, 0x21, 0x00]
    public static let feedAndCut: [UInt8] = [0x1B, 0x64, 0x04, 0x1D, 0x56, 0x42, 0x00]
    public static let openDrawer: [UInt8] = [0x1B, 0x70, 0x00, 0x19, 0xFA]

    /// Thermal printers use code page 437/ASCII, so replace non-ASCII characters.
    public static func ascii(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        for scalar in s.unicodeScalars {
            switch scalar {
            case "—", "–": out.append(UInt8(ascii: "-"))
            case "·": out.append(UInt8(ascii: "."))
            case "é", "è", "ê": out.append(UInt8(ascii: "e"))
            case "→": out += Array("->".utf8)
            case "’", "‘": out.append(UInt8(ascii: "'"))
            case "“", "”": out.append(UInt8(ascii: "\""))
            default: out.append(scalar.isASCII ? UInt8(scalar.value) : UInt8(ascii: "?"))
            }
        }
        return out
    }

    public static func encode(_ receipt: Receipt, columns: Int, cut: Bool = true, kickDrawer: Bool = false) -> [UInt8] {
        var b: [UInt8] = initialize
        for line in receipt.lines {
            switch line {
            case let .title(s):
                b += alignCenter + boldOn + doubleSize
                for row in ReceiptTextRenderer.wrap(s, width: columns / 2) { b += ascii(row) + [0x0A] }
                b += normalSize + boldOff + alignLeft
            case let .banner(s):
                b += alignCenter + boldOn
                for row in ReceiptTextRenderer.wrap(s, width: columns) { b += ascii(row) + [0x0A] }
                b += boldOff + alignLeft
            case let .bold(l, r):
                b += boldOn
                for row in ReceiptTextRenderer.pair(l, r, width: columns) { b += ascii(row) + [0x0A] }
                b += boldOff
            default:
                for row in ReceiptTextRenderer.render(lines: [line], columns: columns) { b += ascii(row) + [0x0A] }
            }
        }
        if kickDrawer { b += openDrawer }
        if cut { b += feedAndCut }
        return b
    }

    public static func testPage(columns: Int, printerName: String) -> [UInt8] {
        let r = Receipt(lines: [.banner("TOAST TEST PRINTER CHECK"), .title("Test Print"), .pair("Printer", printerName),
                                .pair("Columns", "\(columns)"), .divider, .text(String(repeating: "1234567890", count: 7)),
                                .centered("If this text is centered and"), .centered("the line above wraps cleanly,"),
                                .centered("your paper width is correct."), .blank], orderNumber: 0)
        return encode(r, columns: columns)
    }
}

/// Formats the end-of-day report for print/PDF/share using the same renderers as receipts.
public enum ReportReceipt {
    public static func build(_ r: EndOfDayReport, settings: BusinessSettings, generatedBy: String, now: Date = Date()) -> Receipt {
        let sym = settings.currencySymbol
        func m(_ x: Money) -> String { x.formatted(symbol: sym) }
        let tz = settings.timeZone
        var L: [ReceiptLine] = [.banner("TRAINING REPORT — NOT REAL SALES"), .title(settings.name), .centered("End of Day Report"),
                                .pair("From", ReceiptBuilder.dateString(r.periodStart, tz: tz)),
                                .pair("To", ReceiptBuilder.dateString(r.periodEnd, tz: tz)),
                                .pair("Printed by", generatedBy), .divider,
                                .bold("SALES", ""),
                                .pair("Gross Sales", m(r.grossSales)), .pair("Discounts", "-" + m(r.discounts)),
                                .pair("Refunds", "-" + m(r.refunds)), .bold("Net Sales", m(r.netSales)),
                                .pair("Tax Collected", m(r.tax)), .pair("Tips", m(r.tips)),
                                .pair("Voids (\(r.voidsCount))", m(r.voidsAmount)), .divider,
                                .bold("PAYMENTS", ""),
                                .pair("Cash", m(r.cashSales)), .pair("Card (simulated)", m(r.cardSales)), .pair("Other", m(r.otherSales))]
        for (k, v) in r.salesByMethod.sorted(by: { $0.key < $1.key }) { L.append(.indentedPair(k, m(v))) }
        L += [.pair("Transactions", "\(r.transactionCount)"), .pair("Average Check", m(r.averageOrderValue)),
              .pair("Open Checks", "\(r.openChecks)"), .divider, .bold("CASH DRAWER", ""),
              .pair("Opening Balance", m(r.openingBalance)), .pair("Paid In", m(r.paidIns)), .pair("Paid Out", "-" + m(r.paidOuts)),
              .pair("Expected Closing", m(r.expectedClosing)),
              .pair("Actual Closing", r.actualClosing.map(m) ?? "Not counted"),
              .bold("Over / Short", r.discrepancy.map { ($0.isPositive ? "+" : "") + m($0) } ?? "—")]
        if !r.itemsSold.isEmpty {
            L += [.divider, .bold("TOP ITEMS", "")]
            for i in r.itemsSold.prefix(15) { L.append(.pair("\(i.quantity) \(i.name)", m(i.sales))) }
        }
        L += [.divider, .centered("Generated \(ReceiptBuilder.dateString(now, tz: tz))"), .banner("TRAINING REPORT — NOT REAL SALES")]
        return Receipt(lines: L, orderNumber: 0)
    }
}
