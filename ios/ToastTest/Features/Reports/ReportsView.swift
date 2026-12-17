import SwiftUI
import POSCore

/// End-of-day report with print, PDF export, share, and Close Out Day.
struct ReportsView: View {
    @Environment(POSStore.self) private var store
    @State private var day = Date()
    @State private var shareURL: URL?
    @State private var approval: ApprovalRequest?
    @State private var confirmCloseOut = false
    @State private var printing = false

    var bounds: (Date, Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = store.settings.timeZone
        let start = cal.startOfDay(for: day)
        return (start, cal.date(byAdding: .day, value: 1, to: start)!)
    }

    var report: EndOfDayReport {
        _ = store.ordersRevision
        let (s, e) = bounds
        return ReportBuilder.endOfDay(orders: store.allOrders(), shifts: store.shifts, from: s, to: e)
    }

    var body: some View {
        let r = report
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                HStack {
                    DatePicker("Business Day", selection: $day, displayedComponents: .date).labelsHidden()
                    Spacer()
                    Button { Task { await printReport(r) } } label: { Label("Print", systemImage: "printer") }
                        .posButton(.secondary, height: 44).frame(width: 120).disabled(printing)
                    Menu {
                        ForEach(PaperWidth.allCases) { p in Button("PDF · \(p.label)") { exportPDF(r, paper: p) } }
                    } label: { Label("PDF / Share", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
                        .accessibilityIdentifier("report.share")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                    stat("Net Sales", r.netSales.display, id: "report.net")
                    stat("Gross Sales", r.grossSales.display, id: "report.gross")
                    stat("Transactions", "\(r.transactionCount)", id: "report.count")
                    stat("Average Check", r.averageOrderValue.display, id: "report.avg")
                    stat("Tax", r.tax.display, id: "report.tax")
                    stat("Tips", r.tips.display, id: "report.tips")
                }
                section("Sales") {
                    line("Gross sales", r.grossSales)
                    line("Discounts", -r.discounts)
                    line("Refunds", -r.refunds)
                    line("Net sales", r.netSales, bold: true)
                    line("Voids (\(r.voidsCount))", r.voidsAmount)
                }
                section("Payments") {
                    line("Cash", r.cashSales)
                    line("Card (simulated)", r.cardSales)
                    line("Other", r.otherSales)
                    ForEach(r.salesByMethod.sorted { $0.key < $1.key }, id: \.key) { kv in line("   \(kv.key)", kv.value) }
                }
                section("Cash Drawer") {
                    line("Opening balance", r.openingBalance)
                    line("Paid in", r.paidIns)
                    line("Paid out", -r.paidOuts)
                    line("Expected closing", r.expectedClosing, bold: true)
                    HStack { Text("Actual closing"); Spacer(); Text(r.actualClosing?.display ?? "Not counted").monospacedDigit() }
                    HStack {
                        Text("Over / short").bold()
                        Spacer()
                        Text(r.discrepancy.map { ($0.isPositive ? "+" : "") + $0.display } ?? "—").bold().monospacedDigit()
                            .foregroundStyle((r.discrepancy ?? .zero).isZero ? Theme.Palette.textPrimary : Theme.Palette.danger)
                    }
                }
                if !r.itemsSold.isEmpty {
                    section("Top Items") {
                        ForEach(Array(r.itemsSold.prefix(10).enumerated()), id: \.offset) { _, i in line("\(i.quantity) × \(i.name)", i.sales) }
                    }
                }
                Button("Close Out Day") { confirmCloseOut = true }
                    .posButton(.dark, height: 56)
                    .accessibilityIdentifier("report.closeOut")
                Text("Close Out Day resets check numbering to \(store.settings.orderNumberResetValue). \(r.openChecks) open check(s) remain open.")
                    .font(.footnote).foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { if $0 == nil { shareURL = nil } })) { ActivityView(items: [$0.url]) }
        .managerApproval($approval)
        .confirmationDialog("Close out the business day?", isPresented: $confirmCloseOut, titleVisibility: .visible) {
            Button("Close Out Day") {
                let perform: (String) -> Void = { approver in
                    var s = store.settings
                    if s.resetOrderNumbersDaily { s.nextOrderNumber = s.orderNumberResetValue }
                    store.saveSettings(s)
                    store.audit(.drawer, detail: "Closed out day \(day.formatted(date: .abbreviated, time: .omitted))", approver: approver)
                    store.setMessage("Day closed out", .success)
                }
                if let req = store.authorize(.closeDrawer, reason: "Close out day", perform: perform) { approval = req }
            }
        }
    }

    func stat(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
            Text(value).font(.title2.bold().monospacedDigit()).accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.m)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
    }

    func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title)
            content()
        }
        .padding(Theme.Space.m)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
    }

    func line(_ label: String, _ m: Money, bold: Bool = false) -> some View {
        HStack { Text(label); Spacer(); Text(m.display).monospacedDigit() }.font(bold ? .headline : .body)
    }

    func receipt(_ r: EndOfDayReport) -> Receipt {
        ReportReceipt.build(r, settings: store.settings, generatedBy: store.currentEmployee?.name ?? "—")
    }

    func exportPDF(_ r: EndOfDayReport, paper: PaperWidth) {
        let data = ReceiptPDF.render(receipt(r), paper: paper)
        let stamp = day.formatted(.iso8601.year().month().day())
        do { shareURL = try ReceiptPDF.temporaryFile(data, name: "ToastTest-EOD-\(stamp).pdf") }
        catch { store.setMessage(error.localizedDescription, .error) }
    }

    func printReport(_ r: EndOfDayReport) async {
        printing = true
        defer { printing = false }
        do {
            if let p = store.printers.first(where: { $0.role == .receipt && $0.isDefault }) {
                try await PrintService.shared.print(receipt(r), to: p)
            } else {
                try await PrintService.shared.airPrint(ReceiptPDF.render(receipt(r), paper: .letter), jobName: "Toast Test EOD", printerURL: nil, paper: .letter)
            }
            store.setMessage("Report sent to printer", .success)
        } catch PrintError.cancelled {
        } catch {
            store.setMessage(error.localizedDescription, .error)
        }
    }
}
