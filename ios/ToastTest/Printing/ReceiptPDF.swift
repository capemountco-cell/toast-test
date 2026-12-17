import UIKit
import POSCore

/// Renders receipts/reports to PDF: thermal-width roll pages (58/80 mm) or Letter/A4 pages.
enum ReceiptPDF {
    struct Row { var text: String; var bold: Bool; var large: Bool }

    static func rows(for receipt: Receipt, columns: Int) -> [Row] {
        var out: [Row] = []
        for line in receipt.lines {
            let rendered = ReceiptTextRenderer.render(lines: [line], columns: line.isTitle ? max(16, columns / 2) : columns)
            for r in rendered {
                switch line {
                case .title: out.append(Row(text: r, bold: true, large: true))
                case .bold, .banner: out.append(Row(text: r, bold: true, large: false))
                default: out.append(Row(text: r, bold: false, large: false))
                }
            }
        }
        return out
    }

    static let mmToPt: CGFloat = 72.0 / 25.4

    static func pageSize(_ paper: PaperWidth) -> CGSize {
        switch paper {
        case .mm58: return CGSize(width: 58 * mmToPt, height: 0)
        case .mm80: return CGSize(width: 80 * mmToPt, height: 0)
        case .letter: return CGSize(width: 612, height: 792)
        case .a4: return CGSize(width: 595.2, height: 841.8)
        }
    }

    static func render(_ receipt: Receipt, paper: PaperWidth, logo: UIImage? = nil) -> Data {
        let columns = paper.columns
        let allRows = rows(for: receipt, columns: columns)
        let size = pageSize(paper)
        let margin: CGFloat = paper.isThermal ? 6 : 54
        let contentWidth = size.width - margin * 2
        // Pick a monospace size so `columns` characters fill the content width.
        let probe = UIFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let charWidth = ("M" as NSString).size(withAttributes: [.font: probe]).width
        let fontSize = min(paper.isThermal ? 9.5 : 10.5, 10 * contentWidth / (charWidth * CGFloat(columns)))
        let regular = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let bold = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let large = UIFont.monospacedSystemFont(ofSize: fontSize * 1.6, weight: .bold)
        let lineHeight = regular.lineHeight * 1.1
        let logoHeight: CGFloat = logo == nil ? 0 : 48

        func rowHeight(_ r: Row) -> CGFloat { r.large ? large.lineHeight * 1.1 : lineHeight }
        let contentHeight = allRows.map(rowHeight).reduce(0, +) + logoHeight

        let pageHeight = paper.isThermal ? contentHeight + margin * 2 + 24 : size.height
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: pageHeight)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { ctx in
            ctx.beginPage()
            var y = margin
            if let logo {
                let ratio = logo.size.width / max(1, logo.size.height)
                let w = min(contentWidth, logoHeight * ratio)
                logo.draw(in: CGRect(x: (size.width - w) / 2, y: y, width: w, height: logoHeight - 6))
                y += logoHeight
            }
            for r in allRows {
                let h = rowHeight(r)
                if !paper.isThermal && y + h > pageHeight - margin {
                    ctx.beginPage()
                    y = margin
                }
                let font = r.large ? large : (r.bold ? bold : regular)
                let x = paper.isThermal ? margin : (size.width - (charWidth * fontSize / 10) * CGFloat(columns)) / 2
                (r.text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: UIColor.black])
                y += h
            }
        }
    }

    /// Writes the PDF to a temporary file for sharing.
    static func temporaryFile(_ data: Data, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}

extension ReceiptLine {
    var isTitle: Bool { if case .title = self { return true } else { return false } }
}
