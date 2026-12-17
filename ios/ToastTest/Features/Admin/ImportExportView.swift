import SwiftUI
import UniformTypeIdentifiers
import POSCore

/// Menu import/export: Toast Test JSON, CSV, Toast Menus v2 JSON files, the read-only Toast cloud fetch
/// (through the backend function, which keeps Toast credentials server-side), and restoring the demo menu.
struct ImportExportView: View {
    @Environment(POSStore.self) private var store
    @Environment(SyncService.self) private var sync

    enum ImportKind: String, Identifiable { case json, csv, toastFile; var id: String { rawValue } }

    @State private var importKind: ImportKind?
    @State private var showImporter = false
    @State private var exportJSONURL: URL?
    @State private var exportCSVURL: URL?
    @State private var pending: PendingImport?
    @State private var restaurantGuid = ""
    @State private var fetching = false
    @State private var errorText: String?
    @State private var confirmRestore = false
    @State private var approval: ApprovalRequest?

    struct PendingImport: Identifiable {
        let id = UUID()
        var menu: MenuConfig
        var title: String
        var detail: String
    }

    var body: some View {
        Form {
            Section {
                Button { prepareExports() } label: { Label("Prepare Export Files", systemImage: "square.and.arrow.up.on.square") }
                    .accessibilityIdentifier("export.prepare")
                if let exportJSONURL {
                    ShareLink(item: exportJSONURL) { Label("Share Menu JSON", systemImage: "curlybraces") }
                        .accessibilityIdentifier("export.json")
                }
                if let exportCSVURL {
                    ShareLink(item: exportCSVURL) { Label("Share Menu CSV", systemImage: "tablecells") }
                        .accessibilityIdentifier("export.csv")
                }
            } header: { Text("Export") } footer: {
                Text("JSON keeps everything (categories, sizes, modifiers, nested groups). CSV lists items only and is handy for spreadsheets. Item photos are not exported.")
            }

            Section {
                Button { begin(.json) } label: { Label("Import Toast Test JSON…", systemImage: "doc.badge.arrow.up") }
                    .accessibilityIdentifier("import.json")
                Button { begin(.csv) } label: { Label("Import / Update Items from CSV…", systemImage: "tablecells.badge.ellipsis") }
                    .accessibilityIdentifier("import.csv")
                Button { begin(.toastFile) } label: { Label("Import Toast Menus JSON File…", systemImage: "menucard") }
                    .accessibilityIdentifier("import.toastFile")
            } header: { Text("Import From File") } footer: {
                Text("CSV columns: \(MenuTransfer.csvHeader.joined(separator: ", ")). Category, item and price are required; rows update items with the same category and name. A Toast Menus file is the JSON returned by Toast's Menus API (v2); it is converted into an editable training menu.")
            }

            Section {
                TextField("Restaurant GUID", text: $restaurantGuid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("toast.guid")
                Button {
                    Task { await fetchToast() }
                } label: {
                    HStack {
                        Label("Fetch Menu from Toast", systemImage: "icloud.and.arrow.down")
                        if fetching { Spacer(); ProgressView() }
                    }
                }
                .disabled(fetching || restaurantGuid.trimmingCharacters(in: .whitespaces).isEmpty || sync.businessId == nil)
                .accessibilityIdentifier("toast.fetch")
                if sync.businessId == nil {
                    Text("Sign in under Cloud Sync and select a business first.").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                }
            } header: { Text("Toast Cloud (read-only)") } footer: {
                Text("Reads your menu through the Toast Test backend, which holds the Toast API credentials. Nothing is ever written to Toast, and no orders or payments are sent anywhere.")
            }

            Section {
                Button(role: .destructive) { confirmRestore = true } label: { Label("Restore Demo Menu", systemImage: "arrow.counterclockwise") }
                    .accessibilityIdentifier("import.restoreDemo")
            } footer: {
                Text("Replaces the current menu with the built-in café menu. Checks, employees and training results are kept.")
            }

            if let errorText {
                Section("Problem") {
                    Text(errorText).foregroundStyle(Theme.Palette.danger).font(.callout).accessibilityIdentifier("import.error")
                }
            }
        }
        .navigationTitle("Import / Export")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: allowedTypes) { result in
            handleFile(result)
        }
        .confirmationDialog("Replace the menu with the demo menu?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore Demo Menu", role: .destructive) {
                approval = store.authorize(.admin, reason: "Restore demo menu") { actor in
                    store.saveMenu(DemoData.menu, actor: actor)
                    store.audit(.menuChange, detail: "Demo menu restored", actorName: actor)
                    store.setMessage("Demo menu restored", .success)
                }
            }
        }
        .sheet(item: $pending) { p in
            NavigationStack {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Text(p.title).font(.title2.bold())
                    Text(p.detail).foregroundStyle(Theme.Palette.textSecondary)
                    Text("\(p.menu.categories.count) categories · \(p.menu.items.count) items · \(p.menu.modifierGroups.count) modifier groups · \(p.menu.sizeTemplates.count) size templates")
                        .font(.subheadline.bold())
                    let issues = p.menu.validationIssues()
                    if !issues.isEmpty {
                        Text("Warnings: " + issues.prefix(5).joined(separator: "; ")).font(.caption).foregroundStyle(Theme.Palette.warning)
                    }
                    Spacer()
                    Button("Replace Current Menu") { apply(p) }
                        .posButton(.primary)
                        .accessibilityIdentifier("import.apply")
                }
                .padding()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pending = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
        .managerApproval($approval)
    }

    var allowedTypes: [UTType] {
        switch importKind {
        case .csv: return [.commaSeparatedText, .plainText, .text]
        default: return [.json, .plainText, .data]
        }
    }

    func begin(_ kind: ImportKind) {
        errorText = nil
        importKind = kind
        showImporter = true
    }

    func prepareExports() {
        errorText = nil
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let stamp = Date().formatted(.iso8601.year().month().day())
            let json = dir.appendingPathComponent("toast-test-menu-\(stamp).json")
            try MenuTransfer.exportJSON(store.menu).write(to: json, options: .atomic)
            let csv = dir.appendingPathComponent("toast-test-menu-\(stamp).csv")
            try Data(MenuTransfer.exportCSV(store.menu).utf8).write(to: csv, options: .atomic)
            exportJSONURL = json
            exportCSVURL = csv
        } catch {
            errorText = "Export failed: \(error.localizedDescription)"
        }
    }

    func handleFile(_ result: Result<URL, Error>) {
        switch result {
        case let .failure(e): errorText = e.localizedDescription
        case let .success(url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard data.count < 20_000_000 else { errorText = "File is too large (max 20 MB)."; return }
                switch importKind {
                case .json:
                    let menu = try MenuTransfer.importJSON(data)
                    pending = PendingImport(menu: menu, title: "Import Menu", detail: url.lastPathComponent)
                case .csv:
                    guard let text = String(data: data, encoding: .utf8) else { errorText = "CSV must be UTF-8 text."; return }
                    let r = try MenuTransfer.importCSV(text, into: store.menu)
                    pending = PendingImport(menu: r.menu, title: "Update From CSV", detail: "\(r.added) new item(s), \(r.updated) updated item(s).")
                case .toastFile:
                    let (menu, summary) = ToastMenuImport.convert(try ToastMenuImport.decode(data))
                    pending = PendingImport(menu: menu, title: "Import Toast Menu", detail: describe(summary))
                case nil: break
                }
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? "Could not read file: \(error.localizedDescription)"
            }
        }
    }

    func describe(_ s: ToastMenuImport.Summary) -> String {
        var t = "Converted \(s.items) items in \(s.categories) categories, \(s.modifierGroups) modifier groups, \(s.sizeTemplates) size templates."
        if !s.skipped.isEmpty { t += " Skipped: " + s.skipped.prefix(5).joined(separator: "; ") + (s.skipped.count > 5 ? "…" : "") }
        return t
    }

    func fetchToast() async {
        errorText = nil
        fetching = true
        defer { fetching = false }
        do {
            let (menu, summary) = try await sync.fetchToastMenu(restaurantGuid: restaurantGuid.trimmingCharacters(in: .whitespaces))
            pending = PendingImport(menu: menu, title: "Toast Menu", detail: describe(summary))
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func apply(_ p: PendingImport) {
        let menu = p.menu
        pending = nil
        approval = store.authorize(.admin, reason: "Replace menu (\(p.title))") { actor in
            store.saveMenu(menu, actor: actor)
            store.audit(.menuChange, detail: "\(p.title): \(menu.items.count) items", actorName: actor)
            store.setMessage("Menu imported", .success)
        }
    }
}
