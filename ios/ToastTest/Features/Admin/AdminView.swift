import SwiftUI
import PhotosUI
import POSCore

struct AdminView: View {
    @Environment(POSStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section("Business") {
                    NavigationLink { BusinessSettingsView() } label: { Label("Business & Receipts", systemImage: "building.2") }
                        .accessibilityIdentifier("admin.business")
                    NavigationLink { PaymentSettingsView() } label: { Label("Payments, Tips & Approvals", systemImage: "creditcard") }
                        .accessibilityIdentifier("admin.payments")
                }
                Section("Menu") {
                    NavigationLink { CategoriesAdminView() } label: { Label("Categories & Items", systemImage: "square.grid.2x2") }
                        .accessibilityIdentifier("admin.menu")
                    NavigationLink { ModifierGroupsAdminView() } label: { Label("Modifier Groups", systemImage: "slider.horizontal.3") }
                        .accessibilityIdentifier("admin.modifiers")
                    NavigationLink { SizeTemplatesAdminView() } label: { Label("Sizes & Upcharges", systemImage: "cup.and.saucer") }
                        .accessibilityIdentifier("admin.sizes")
                    NavigationLink { ImportExportView() } label: { Label("Import / Export", systemImage: "arrow.up.arrow.down.square") }
                        .accessibilityIdentifier("admin.importExport")
                    let issues = store.menu.validationIssues()
                    if !issues.isEmpty {
                        Label("\(issues.count) menu issue(s): \(issues[0])", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.Palette.danger)
                    }
                }
                Section("People & Training") {
                    NavigationLink { EmployeesAdminView() } label: { Label("Employees", systemImage: "person.3") }
                        .accessibilityIdentifier("admin.employees")
                    NavigationLink { TrainingAdminView() } label: { Label("Training Management", systemImage: "graduationcap") }
                        .accessibilityIdentifier("admin.training")
                    NavigationLink { AuditLogView() } label: { Label("Audit Trail", systemImage: "list.bullet.clipboard") }
                        .accessibilityIdentifier("admin.audit")
                }
                Section("Cloud") {
                    NavigationLink { CloudSyncView() } label: { Label("Cloud Sync (Supabase)", systemImage: "icloud") }
                        .accessibilityIdentifier("admin.cloud")
                }
                Section {
                    Text("Toast Test is an independent POS training simulator. It never connects to a payment processor or charges money.")
                        .font(.footnote).foregroundStyle(Theme.Palette.textSecondary)
                    LabeledContent("Version", value: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—")
                    LabeledContent("Device ID", value: String(store.deviceId.prefix(8)))
                }
            }
            .navigationTitle("Admin")
        }
    }
}

struct BusinessSettingsView: View {
    @Environment(POSStore.self) private var store
    @State private var s = BusinessSettings()
    @State private var taxText = ""
    @State private var logoItem: PhotosPickerItem?
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Business") {
                TextField("Business name", text: $s.name).accessibilityIdentifier("settings.name")
                TextField("Address line 1", text: $s.addressLine1)
                TextField("Address line 2", text: $s.addressLine2)
                TextField("Phone (optional)", text: $s.phone)
                TextField("Website (optional)", text: $s.website)
                HStack {
                    if let data = s.logoPNG, let img = UIImage(data: data) {
                        Image(uiImage: img).resizable().scaledToFit().frame(height: 44)
                        Button("Remove", role: .destructive) { s.logoPNG = nil }
                    }
                    PhotosPicker(s.logoPNG == nil ? "Add Logo" : "Change Logo", selection: $logoItem, matching: .images)
                }
            }
            Section("Tax & Currency") {
                TextField("Sales tax rate (%)", text: $taxText).keyboardType(.decimalPad).accessibilityIdentifier("settings.tax")
                Toggle("Prices include tax (tax-inclusive)", isOn: $s.taxInclusive)
                TextField("Currency code", text: $s.currencyCode).textInputAutocapitalization(.characters)
                TextField("Currency symbol", text: $s.currencySymbol)
                Picker("Time zone", selection: $s.timeZoneId) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                }
            }
            Section("Order Numbering") {
                Stepper("Next check number: \(s.nextOrderNumber)", value: $s.nextOrderNumber, in: 1...99_999)
                Stepper("Restart at: \(s.orderNumberResetValue)", value: $s.orderNumberResetValue, in: 1...9_999)
                Toggle("Restart numbering at Close Out Day", isOn: $s.resetOrderNumbersDaily)
            }
            Section("Receipt Footer") {
                TextField("Footer", text: $s.receiptFooter, axis: .vertical).lineLimit(2...5)
                Text("Every receipt also prints “\(ReceiptBuilder.trainingBanner)”.").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .navigationTitle("Business & Receipts")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("settings.save") } }
        .onAppear {
            guard !loaded else { return }
            s = store.settings
            taxText = String(s.taxRate.displayString.dropLast())
            loaded = true
        }
        .onChange(of: logoItem) { _, item in
            Task {
                guard let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
                let max: CGFloat = 400
                let scale = min(1, max / Swift.max(img.size.width, img.size.height))
                let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                let png = UIGraphicsImageRenderer(size: size).pngData { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                s.logoPNG = png
            }
        }
    }

    func save() {
        guard let rate = Rate(parsing: taxText), rate <= .percent(50) else {
            store.setMessage("Enter a valid tax rate (e.g. 8.25).", .error)
            return
        }
        s.taxRate = rate
        s.name = s.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Toast Test Café" : s.name
        store.saveSettings(s, actor: store.currentEmployee?.name ?? "Manager")
        store.setMessage("Settings saved", .success)
    }
}

struct PaymentSettingsView: View {
    @Environment(POSStore.self) private var store
    @State private var s = BusinessSettings()
    @State private var newMethod = ""
    @State private var tipText = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Payment Methods") {
                ForEach(PaymentMethod.builtIn) { m in
                    Toggle(m.label, isOn: Binding(get: { s.enabledPaymentMethods.contains(m) }, set: { on in
                        if on { if !s.enabledPaymentMethods.contains(m) { s.enabledPaymentMethods.append(m) } } else { s.enabledPaymentMethods.removeAll { $0 == m } }
                    }))
                }
                ForEach(s.enabledPaymentMethods.filter { if case .custom = $0 { return true } else { return false } }) { m in
                    HStack { Text(m.label); Spacer(); Button("Remove", role: .destructive) { s.enabledPaymentMethods.removeAll { $0 == m } } }
                }
                HStack {
                    TextField("Custom method (e.g. House Account)", text: $newMethod)
                    Button("Add") {
                        let n = newMethod.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        s.enabledPaymentMethods.append(.custom(n))
                        newMethod = ""
                    }
                }
            }
            Section {
                Picker("Simulated card outcome", selection: $s.paymentScenario) {
                    ForEach(PaymentScenario.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("settings.scenario")
            } header: { Text("Card Simulation") } footer: {
                Text("Practice declined, insufficient-funds, and cancelled card transactions. No real card is ever read or charged.")
            }
            Section("Tips") {
                Toggle("Prompt for tips on card payments", isOn: $s.tipsEnabled)
                TextField("Tip percentages (comma separated)", text: $tipText).keyboardType(.numbersAndPunctuation)
            }
            Section("Manager Approval Required For") {
                Toggle("Voids", isOn: $s.requireManagerForVoids)
                Toggle("Refunds", isOn: $s.requireManagerForRefunds)
                Toggle("Discounts", isOn: $s.requireManagerForDiscounts)
                Toggle("Reopening closed checks", isOn: $s.requireManagerForReopen)
                Text("Paid-outs, drawer close, admin and training resets always require a manager.").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .navigationTitle("Payments & Approvals")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("payments.save") } }
        .onAppear {
            guard !loaded else { return }
            s = store.settings
            tipText = s.tipPercents.map(String.init).joined(separator: ", ")
            loaded = true
        }
    }

    func save() {
        let tips = tipText.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1...100).contains($0) }
        if !tips.isEmpty { s.tipPercents = Array(tips.prefix(5)) }
        if s.enabledPaymentMethods.isEmpty { s.enabledPaymentMethods = [.cash] }
        store.saveSettings(s, actor: store.currentEmployee?.name ?? "Manager")
        store.audit(.settingsChange, detail: "Payment settings updated (card outcome: \(s.paymentScenario.label))")
        store.setMessage("Payment settings saved", .success)
    }
}

struct AuditLogView: View {
    @Environment(POSStore.self) private var store
    @State private var kind: AuditEvent.Kind?
    var body: some View {
        List {
            Picker("Type", selection: $kind) {
                Text("All").tag(AuditEvent.Kind?.none)
                ForEach(AuditEvent.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            ForEach(store.auditEvents.filter { kind == nil || $0.kind == kind }.prefix(500)) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(e.kind.rawValue.uppercased()).font(.caption2.bold()).foregroundStyle(Theme.Palette.accent)
                        Spacer()
                        Text(e.createdAt.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    Text(e.detail).font(.subheadline)
                    Text("By \(e.actorName)" + (e.approverName.map { " · Approved by \($0)" } ?? "")).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
        }
        .navigationTitle("Audit Trail")
    }
}
