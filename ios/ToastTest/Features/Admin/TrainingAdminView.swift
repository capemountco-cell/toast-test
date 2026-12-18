import SwiftUI
import POSCore

/// Manager tools: build/edit scenarios, assign them, review performance, and reset data.
struct TrainingAdminView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: TrainingScenario?
    @State private var approval: ApprovalRequest?
    @State private var pendingReset: ResetKind?
    @State private var resetEmployeeId: String?

    enum ResetKind: String, Identifiable {
        case training, sales, drawers
        var id: String { rawValue }
        var title: String {
            switch self {
            case .training: return "Reset training results"
            case .sales: return "Reset sales history"
            case .drawers: return "Reset cash drawers"
            }
        }
        var warning: String {
            switch self {
            case .training: return "Training results will be deleted. Scenarios, menu and employees are kept."
            case .sales: return "All checks (open and closed) will be deleted and check numbers restart. Menu, settings and employees are kept."
            case .drawers: return "All drawer shifts and cash counts will be deleted."
            }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(store.scenarios) { s in
                    Button { editing = s } label: { scenarioRow(s) }
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .accessibilityIdentifier("scenario.edit.\(s.title)")
                }
                .onDelete { idx in
                    let doomed = idx.map { store.scenarios[$0] }
                    approval = store.authorize(.admin, reason: "Delete \(doomed.count) scenario(s)") { actor in
                        for s in doomed { store.deleteScenario(s) }
                        store.audit(.menuChange, detail: "Deleted scenario(s): " + doomed.map(\.title).joined(separator: ", "), actorName: actor)
                    }
                }
            } header: {
                HStack {
                    Text("Scenarios")
                    Spacer()
                    Button { editing = newScenario() } label: { Label("New", systemImage: "plus") }
                        .accessibilityIdentifier("scenario.new")
                }
            }

            Section("Performance Review") {
                PerformanceSummaryView(results: store.trainingResults)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                ForEach(store.employees.filter(\.isActive)) { e in
                    let r = store.trainingResults.filter { $0.employeeId == e.id }
                    let s = TrainingSummary.of(r)
                    NavigationLink { EmployeeDetailView(employeeId: e.id) } label: {
                        HStack {
                            Text(e.name)
                            Spacer()
                            Text(r.isEmpty ? "—" : "\(s.passed)/\(s.attempts) passed · \(s.averageAccuracy)% · \(s.averageSeconds)s")
                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                }
                let common = commonMistakes()
                if !common.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Most common mistakes").font(.subheadline.bold())
                        ForEach(common.map { "• \($0.0) (\($0.1))" }, id: \.self) { Text($0).font(.caption) }
                    }
                }
            }

            Section {
                Picker("Training reset applies to", selection: $resetEmployeeId) {
                    Text("All employees").tag(String?.none)
                    ForEach(store.employees) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Reset Training Results…", role: .destructive) { pendingReset = .training }
                    .accessibilityIdentifier("reset.training")
                Button("Reset Sales History…", role: .destructive) { pendingReset = .sales }
                    .accessibilityIdentifier("reset.sales")
                Button("Reset Cash Drawers…", role: .destructive) { pendingReset = .drawers }
                    .accessibilityIdentifier("reset.drawers")
            } header: { Text("Resets") } footer: {
                Text("Each reset asks for confirmation and a manager PIN, and is written to the audit trail. Resets never touch the menu, settings, employees, scenarios or printers.")
            }
        }
        .navigationTitle("Training Management")
        .sheet(item: $editing) { ScenarioEditor(scenario: $0) }
        .confirmationDialog(pendingReset?.title ?? "", isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
                            titleVisibility: .visible, presenting: pendingReset) { kind in
            Button(kind.title, role: .destructive) { performReset(kind) }
                .accessibilityIdentifier("reset.confirm")
        } message: { kind in Text(kind.warning) }
        .managerApproval($approval)
    }

    func performReset(_ kind: ResetKind) {
        let who = resetEmployeeId
        // Resets always need a manager PIN, even when a manager is signed in (guards against accidental taps).
        approval = ApprovalRequest(reason: kind.title) { actor in
            switch kind {
            case .training: store.resetTraining(employeeId: who, actor: actor)
            case .sales: store.resetSalesHistory(actor: actor)
            case .drawers: store.resetCashDrawers(actor: actor)
            }
            store.setMessage("\(kind.title.replacingOccurrences(of: "Reset", with: "Reset:")) done", .success)
        }
    }

    func commonMistakes() -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for r in store.trainingResults { for m in r.mistakes { counts[m.category.rawValue, default: 0] += 1 } }
        return counts.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
    }

    func newScenario() -> TrainingScenario {
        TrainingScenario(title: "", customerName: "", expectedLines: [])
    }

    func scenarioRow(_ s: TrainingScenario) -> some View {
        let issues = s.validate(against: store.menu)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(s.title).font(.headline)
                if s.isBuiltIn { Text("Built-in").font(.caption2.bold()).foregroundStyle(Theme.Palette.textSecondary) }
                Spacer()
                Text(s.difficulty.label + (s.isTimed ? " · Timed" : "")).font(.caption)
            }
            Text("\(s.kind.label) · \(s.expectedLines.count) item(s) · " + (s.assignedEmployeeIds.isEmpty ? "Everyone" : "\(s.assignedEmployeeIds.count) assigned"))
                .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            if let first = issues.first { Text(first).font(.caption).foregroundStyle(Theme.Palette.danger) }
        }
    }
}

/// Scenario builder. Items are added with the same modifier screen used at the register, so expectations are always valid.
struct ScenarioEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var scenario: TrainingScenario
    @State private var pickingItem = false
    @State private var modifierTarget: ModifierTarget?
    @State private var cashTendered: Money = .zero
    @State private var payInCash = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Scenario") {
                    TextField("Title", text: $scenario.title).accessibilityIdentifier("scenario.title")
                    TextField("Customer name", text: $scenario.customerName)
                    TextField("Customer opening line (optional)", text: $scenario.customerScript, axis: .vertical)
                    Picker("Exercise", selection: $scenario.kind) { ForEach(ExerciseKind.allCases) { Text($0.label).tag($0) } }
                    Picker("Difficulty", selection: $scenario.difficulty) { ForEach(TrainingDifficulty.allCases) { Text($0.label).tag($0) } }
                    Toggle("Timed (\(scenario.difficulty.timeLimit)s limit)", isOn: $scenario.isTimed)
                    Picker("Dining option", selection: $scenario.diningOption) { ForEach(DiningOption.allCases) { Text($0.label).tag($0) } }
                }
                Section {
                    ForEach(scenario.expectedLines) { l in
                        Text(l.spoken).font(.subheadline)
                    }
                    .onDelete { scenario.expectedLines.remove(atOffsets: $0) }
                    Button { pickingItem = true } label: { Label("Add Item", systemImage: "plus.circle") }
                        .accessibilityIdentifier("scenario.addItem")
                } header: { Text("Expected Order") } footer: {
                    Text("Pick an item, then choose its size and modifiers exactly as the customer asks.")
                }
                Section("Payment") {
                    Picker("Method", selection: $scenario.payment.method) {
                        ForEach(store.settings.enabledPaymentMethods) { Text($0.label).tag($0) }
                    }
                    if scenario.payment.method == .cash {
                        Toggle("Customer hands over a set amount", isOn: $payInCash)
                        if payInCash { MoneyField(title: "Cash tendered", value: $cashTendered) }
                    }
                    Stepper("Split \(scenario.payment.splitWays) way(s)", value: $scenario.payment.splitWays, in: 1...6)
                }
                Section {
                    ForEach(store.employees.filter(\.isActive)) { e in
                        Toggle(e.name, isOn: Binding(get: { scenario.assignedEmployeeIds.contains(e.id) }, set: { on in
                            if on { scenario.assignedEmployeeIds.append(e.id) } else { scenario.assignedEmployeeIds.removeAll { $0 == e.id } }
                        }))
                    }
                } header: { Text("Assign To") } footer: { Text("Leave all off to offer it to everyone.") }
                if !scenario.spokenOrder.isEmpty && !scenario.expectedLines.isEmpty {
                    Section("Preview") { Text("“\(scenario.spokenOrder)”").italic() }
                }
                if let error { Section { Text(error).foregroundStyle(Theme.Palette.danger).accessibilityIdentifier("scenario.error") } }
            }
            .navigationTitle(scenario.title.isEmpty ? "New Scenario" : scenario.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("scenario.save") }
            }
            .onAppear {
                if let c = scenario.payment.cashTendered { cashTendered = c; payInCash = true }
                else { payInCash = scenario.isBuiltIn ? false : true }
            }
            .sheet(isPresented: $pickingItem) { itemPicker }
            .sheet(item: $modifierTarget) { t in
                ModifierSheet(target: t) { line in addExpected(line, item: t.item) }
            }
        }
    }

    var itemPicker: some View {
        NavigationStack {
            List {
                ForEach(store.menu.categories.sorted { $0.sortOrder < $1.sortOrder }) { c in
                    let items = store.menu.items(in: c.id)
                    if !items.isEmpty {
                        Section(c.name) {
                            ForEach(items) { item in
                                Button(item.name) {
                                    pickingItem = false
                                    let sel = ModifierEngine.defaultSelection(for: item, in: store.menu)
                                    // Let the picker sheet finish dismissing before presenting the modifier sheet.
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                        modifierTarget = ModifierTarget(item: item, selection: sel, existingLineId: nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Choose Item")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingItem = false } } }
        }
    }

    /// Rebuilds the selection from the finished line and captures it as an expectation.
    func addExpected(_ line: OrderLine, item: MenuItem) {
        var sel = ItemSelection(menuItemId: item.id, sizeId: line.size?.sizeId, quantity: line.quantity)
        for m in line.modifiers { sel.choices[m.groupId, default: []].append(m.optionId) }
        do {
            scenario.expectedLines.append(try ExpectedLine.from(selection: sel, item: item, menu: store.menu))
        } catch {
            self.error = "Could not add item: \(error.localizedDescription)"
        }
    }

    func save() {
        scenario.title = scenario.title.trimmingCharacters(in: .whitespaces)
        guard !scenario.title.isEmpty else { error = "Enter a title."; return }
        if scenario.customerName.trimmingCharacters(in: .whitespaces).isEmpty { scenario.customerName = "Guest" }
        scenario.payment.cashTendered = (scenario.payment.method == .cash && payInCash) ? cashTendered : nil
        let issues = scenario.validate(against: store.menu)
        if let first = issues.first { error = first; return }
        if let c = scenario.payment.cashTendered, scenario.payment.splitWays == 1 {
            // The tender must cover the total or the drill cannot be completed.
            let lines = scenario.expectedLines.compactMap { try? $0.makeLine(in: store.menu) }
            var probe = Order(number: 0, diningOption: scenario.diningOption, employeeId: "", employeeName: "",
                              taxRate: store.settings.taxRate, taxInclusive: store.settings.taxInclusive, deviceId: store.deviceId)
            for l in lines { _ = try? OrderEngine.add(l, to: &probe) }
            if c < probe.totals.total { error = "Cash tendered (\(c.display)) is less than the check total (\(probe.totals.total.display))."; return }
        }
        store.saveScenario(scenario)
        store.audit(.menuChange, detail: "Saved training scenario “\(scenario.title)”")
        dismiss()
    }
}
