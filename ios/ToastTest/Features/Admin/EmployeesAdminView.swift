import SwiftUI
import POSCore

/// Employee list with add / edit / deactivate / delete. PINs are stored salted and hashed only.
struct EmployeesAdminView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: EmployeeDraft?

    var body: some View {
        List {
            ForEach(EmployeeRole.allCases) { role in
                let people = store.employees.filter { $0.role == role }
                if !people.isEmpty {
                    Section(role.label + "s") {
                        ForEach(people) { e in
                            NavigationLink { EmployeeDetailView(employeeId: e.id) } label: { row(e) }
                                .accessibilityIdentifier("employee.\(e.name)")
                        }
                    }
                }
            }
        }
        .navigationTitle("Employees")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = EmployeeDraft() } label: { Label("Add Employee", systemImage: "person.badge.plus") }
                    .accessibilityIdentifier("employees.add")
            }
        }
        .sheet(item: $editing) { d in EmployeeEditor(draft: d) }
    }

    func row(_ e: Employee) -> some View {
        let results = store.trainingResults.filter { $0.employeeId == e.id }
        return HStack {
            Image(systemName: e.isActive ? "person.crop.circle.fill" : "person.crop.circle.badge.xmark")
                .foregroundStyle(e.isActive ? Theme.Palette.accent : Theme.Palette.textSecondary)
            VStack(alignment: .leading) {
                Text(e.name).font(.headline)
                Text(e.isActive ? e.role.label : "Inactive").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer()
            if !results.isEmpty {
                Text("\(TrainingSummary.of(results).averageAccuracy)% avg").font(.caption.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
    }
}

/// Editable copy of an employee. A new PIN is only applied when entered.
struct EmployeeDraft: Identifiable {
    var id: String
    var isNew: Bool
    var name: String
    var role: EmployeeRole
    var permissions: Permissions
    var isActive: Bool
    var newPIN = ""

    init() {
        id = UUID().uuidString; isNew = true; name = ""; role = .trainee
        permissions = .defaults(for: .trainee); isActive = true
    }

    init(_ e: Employee) {
        id = e.id; isNew = false; name = e.name; role = e.role; permissions = e.permissions; isActive = e.isActive
    }
}

struct EmployeeEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var draft: EmployeeDraft
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Employee") {
                    TextField("Name", text: $draft.name).accessibilityIdentifier("employee.name")
                    Picker("Role", selection: $draft.role) {
                        ForEach(EmployeeRole.allCases) { Text($0.label).tag($0) }
                    }
                    .onChange(of: draft.role) { _, r in draft.permissions = .defaults(for: r) }
                    .accessibilityIdentifier("employee.role")
                    Toggle("Active (can sign in)", isOn: $draft.isActive)
                }
                Section {
                    SecureField(draft.isNew ? "PIN (4–8 digits)" : "New PIN (leave blank to keep)", text: $draft.newPIN)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("employee.pin")
                } header: { Text("PIN") } footer: {
                    Text("PINs are salted and hashed on this device and never shown again. Each PIN must be unique.")
                }
                Section("Permissions") {
                    Toggle("Manager (admin, approvals, resets)", isOn: $draft.permissions.canManage)
                    Toggle("Take payments", isOn: $draft.permissions.canTakePayments)
                    Toggle("Training", isOn: $draft.permissions.canTrain)
                    Toggle("Void without approval", isOn: $draft.permissions.canVoid)
                    Toggle("Refund without approval", isOn: $draft.permissions.canRefund)
                    Toggle("Discount", isOn: $draft.permissions.canDiscount)
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.Palette.danger).accessibilityIdentifier("employee.error") }
                }
            }
            .navigationTitle(draft.isNew ? "New Employee" : "Edit Employee")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("employee.save") }
            }
        }
    }

    func save() {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { error = "Enter a name."; return }
        let pin = draft.newPIN
        if draft.isNew || !pin.isEmpty {
            guard PINHasher.isValidPIN(pin) else { error = "PIN must be 4–8 digits."; return }
            if store.employees.contains(where: { $0.id != draft.id && $0.verify(pin: pin) }) {
                error = "Another employee already uses that PIN."; return
            }
        }
        let existing = store.employees.first { $0.id == draft.id }
        // Never remove the last active manager: the business would be locked out of Admin.
        let otherManagers = store.employees.filter { $0.id != draft.id && $0.isActive && $0.isManager }
        if existing?.isManager == true && (!draft.permissions.canManage || !draft.isActive) && otherManagers.isEmpty {
            error = "Keep at least one active manager."; return
        }
        var e = existing ?? Employee(id: draft.id, name: name, role: draft.role, pin: pin)
        e.name = name
        e.role = draft.role
        e.permissions = draft.permissions
        e.isActive = draft.isActive
        if !draft.isNew && !pin.isEmpty { e.setPIN(pin) }
        store.saveEmployee(e)
        store.audit(.employeeChange, detail: "\(draft.isNew ? "Added" : "Updated") employee \(name) (\(draft.role.label))\(pin.isEmpty || draft.isNew ? "" : ", PIN changed")")
        Haptics.success()
        dismiss()
    }
}

/// Per-employee training stats, recent results, checks rung, and drawer shift history.
struct EmployeeDetailView: View {
    @Environment(POSStore.self) private var store
    var employeeId: String
    @State private var editing: EmployeeDraft?
    @State private var confirmDelete = false
    @State private var approval: ApprovalRequest?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let e = store.employees.first(where: { $0.id == employeeId }) {
            let results = store.trainingResults.filter { $0.employeeId == e.id }
            let shifts = store.shifts.filter { $0.openedBy == e.name || $0.closedBy == e.name }
            let checks = store.allOrders().filter { $0.employeeId == e.id }
            List {
                Section("Profile") {
                    LabeledContent("Role", value: e.role.label)
                    LabeledContent("Status", value: e.isActive ? "Active" : "Inactive")
                    LabeledContent("Added", value: e.createdAt.formatted(date: .abbreviated, time: .omitted))
                    LabeledContent("Checks rung", value: "\(checks.count)")
                    LabeledContent("Sales (closed)", value: checks.filter { $0.status == .closed }.map(\.totals.total).sum().display)
                }
                Section("Training") {
                    PerformanceSummaryView(results: results)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    ForEach(results.prefix(25)) { ResultRow(result: $0) }
                    if results.isEmpty { Text("No training exercises yet.").foregroundStyle(Theme.Palette.textSecondary) }
                }
                Section("Drawer Shifts") {
                    if shifts.isEmpty { Text("No drawer shifts.").foregroundStyle(Theme.Palette.textSecondary) }
                    ForEach(shifts.prefix(25)) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.openedAt.formatted(date: .abbreviated, time: .shortened) + (s.closedAt.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? " (open)"))
                                .font(.subheadline.bold())
                            Text("Opening \(s.openingBalance.display) · Expected \(s.expectedBalance.display)" + (s.discrepancy.map { " · Over/short \($0.display)" } ?? ""))
                                .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                }
                Section {
                    Button("Delete Employee", role: .destructive) { confirmDelete = true }
                        .disabled(e.id == store.currentEmployee?.id)
                        .accessibilityIdentifier("employee.delete")
                } footer: {
                    Text("Deleting keeps their past checks and training results. To block sign-in but keep the profile, mark them inactive instead.")
                }
            }
            .navigationTitle(e.name)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = EmployeeDraft(e) }.accessibilityIdentifier("employee.edit") }
            }
            .sheet(item: $editing) { EmployeeEditor(draft: $0) }
            .confirmationDialog("Delete \(e.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete(e) }
            }
            .managerApproval($approval)
        } else {
            EmptyStateView(systemImage: "person.slash", title: "Employee removed", message: "")
        }
    }

    func delete(_ e: Employee) {
        if e.isManager && !store.employees.contains(where: { $0.id != e.id && $0.isActive && $0.isManager }) {
            store.setMessage("Keep at least one active manager.", .error)
            return
        }
        approval = store.authorize(.admin, reason: "Delete employee \(e.name)") { actor in
            store.deleteEmployee(e)
            store.audit(.employeeChange, detail: "Deleted employee \(e.name)", actorName: actor)
            dismiss()
        }
    }
}
