import SwiftUI
import POSCore

struct PaymentCompleteView: View {
    @Environment(POSStore.self) private var store
    var order: Order
    var change: Money
    var onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.l) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Theme.Palette.success)
                Text("Check #\(order.number) Closed").font(.title2.bold()).accessibilityIdentifier("complete.title")
                VStack(spacing: 4) {
                    Text("Change Due").font(.headline).foregroundStyle(Theme.Palette.textSecondary)
                    Text(change.display).font(.system(size: 64, weight: .heavy).monospacedDigit())
                        .accessibilityIdentifier("change.due")
                    if change.isPositive {
                        Text(CashMath.changeBreakdown(change).map { "\($0.1) × \($0.0.display)" }.joined(separator: "  ·  "))
                            .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(Theme.Space.l)
                .frame(maxWidth: 520)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
                Text("Receipt Options").font(.headline)
                ReceiptActionsView(order: order, showNoReceipt: true, onNoReceipt: onDone)
                    .frame(maxWidth: 520)
                Button("New Order") { onDone() }
                    .posButton(.dark, height: 56)
                    .frame(maxWidth: 520)
                    .accessibilityIdentifier("complete.newOrder")
            }
            .padding(Theme.Space.xl)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Print / share-PDF / preview controls used after payment and in check history (reprint).
struct ReceiptActionsView: View {
    @Environment(POSStore.self) private var store
    var order: Order
    var isReprint = false
    var showNoReceipt = false
    var onNoReceipt: () -> Void = {}
    @State private var printing = false
    @State private var shareURL: URL?
    @State private var showPreview = false
    @State private var pdfPaper: PaperWidth = .letter

    var receipt: Receipt { ReceiptBuilder.build(order: order, settings: store.settings, isReprint: isReprint) }

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                Button { Task { await printReceipt() } } label: {
                    if printing { ProgressView() } else { Label(isReprint ? "Reprint" : "Print", systemImage: "printer") }
                }
                .posButton(.primary, height: 56).disabled(printing)
                .accessibilityIdentifier("receipt.print")
                Button { showPreview = true } label: { Label("Preview", systemImage: "doc.text.magnifyingglass") }
                    .posButton(.secondary, height: 56)
                    .accessibilityIdentifier("receipt.preview")
            }
            HStack(spacing: Theme.Space.s) {
                Menu {
                    ForEach(PaperWidth.allCases) { p in
                        Button(p.label) { makePDF(p) }
                    }
                } label: {
                    Label("Share / PDF", systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.Palette.divider))
                }
                .accessibilityIdentifier("receipt.share")
                if showNoReceipt {
                    Button("No Receipt") { onNoReceipt() }
                        .posButton(.secondary, height: 56)
                        .accessibilityIdentifier("receipt.none")
                }
            }
        }
        .sheet(isPresented: $showPreview) { ReceiptPreviewView(receipt: receipt) }
        .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { if $0 == nil { shareURL = nil } })) { item in
            ActivityView(items: [item.url])
        }
    }

    func makePDF(_ paper: PaperWidth) {
        let data = ReceiptPDF.render(receipt, paper: paper, logo: store.settings.logoPNG.flatMap(UIImage.init(data:)))
        do { shareURL = try ReceiptPDF.temporaryFile(data, name: "ToastTest-Receipt-\(order.number).pdf") }
        catch { store.setMessage("Could not create PDF: \(error.localizedDescription)", .error) }
    }

    func printReceipt() async {
        printing = true
        defer { printing = false }
        let logo = store.settings.logoPNG.flatMap(UIImage.init(data:))
        do {
            if let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault }) ?? store.printers.first(where: { $0.role == .receipt }) {
                try await PrintService.shared.print(receipt, to: printer, logo: logo)
                store.setMessage("Receipt sent to \(printer.name)", .success)
            } else {
                // No printer configured: use the system AirPrint dialog with a full-page layout.
                let pdf = ReceiptPDF.render(receipt, paper: .letter, logo: logo)
                try await PrintService.shared.airPrint(pdf, jobName: "Toast Test #\(order.number)", printerURL: nil, paper: .letter)
                store.setMessage("Receipt sent to printer", .success)
            }
            if isReprint { store.audit(.managerOverride, detail: "Reprinted receipt #\(order.number)", orderId: order.id) }
        } catch PrintError.cancelled {
            store.setMessage("Printing cancelled", .info)
        } catch {
            store.setMessage(error.localizedDescription, .error)
        }
    }
}

struct ShareItem: Identifiable { var url: URL; var id: String { url.absoluteString } }

struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// On-screen preview of the exact text layout a thermal printer receives.
struct ReceiptPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    var receipt: Receipt
    @State private var paper: PaperWidth = .mm80

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Paper", selection: $paper) {
                    ForEach(PaperWidth.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding()
                ScrollView([.vertical, .horizontal]) {
                    Text(ReceiptTextRenderer.render(receipt, columns: paper.columns))
                        .font(.system(size: paper.columns > 48 ? 10 : 12, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(Theme.Space.l)
                        .background(Color.white.shadow(.drop(radius: 3)))
                        .padding()
                        .textSelection(.enabled)
                        .accessibilityIdentifier("receipt.text")
                }
                .background(Theme.Palette.canvas)
            }
            .navigationTitle("Receipt Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("preview.done") } }
        }
    }
}
