import SwiftUI
import POSCore

/// POS-style amount entry: digits shift in from the right as cents (typing 2-0-0-0 = $20.00).
struct AmountKeypad: View {
    @Binding var cents: Int
    var maxCents: Int = 99_999_99
    var idPrefix: String = "key"

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "⌫"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s), count: 3), spacing: Theme.Space.s) {
            ForEach(keys, id: \.self) { k in
                Button {
                    Haptics.tap()
                    press(k)
                } label: {
                    Text(k).font(Theme.Font.keypad)
                }
                .posButton(.secondary, height: 56)
                .accessibilityIdentifier("\(idPrefix).\(k == "⌫" ? "delete" : k)")
                .accessibilityLabel(k == "⌫" ? "Delete" : k)
            }
        }
    }

    func press(_ k: String) {
        switch k {
        case "⌫": cents /= 10
        case "00": if cents * 100 <= maxCents { cents *= 100 }
        default:
            if let d = Int(k), cents * 10 + d <= maxCents { cents = cents * 10 + d }
        }
    }
}

/// PIN entry with masked dots.
struct PINPad: View {
    @Binding var pin: String
    var length: Int = 4
    var maxLength: Int = 8
    var onSubmit: () -> Void
    var idPrefix: String = "pin"

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.m) {
                ForEach(0..<max(length, pin.count), id: \.self) { i in
                    Circle()
                        .fill(i < pin.count ? Theme.Palette.textPrimary : Color.clear)
                        .overlay(Circle().stroke(Theme.Palette.textSecondary, lineWidth: 2))
                        .frame(width: 18, height: 18)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(pin.count) digits entered")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s), count: 3), spacing: Theme.Space.s) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "C", "0", "OK"], id: \.self) { k in
                    Button {
                        Haptics.tap()
                        switch k {
                        case "C": pin = ""
                        case "OK": onSubmit()
                        default: if pin.count < maxLength { pin.append(k) }
                        }
                    } label: {
                        Text(k).font(Theme.Font.keypad)
                    }
                    .posButton(k == "OK" ? .primary : .secondary, height: 60)
                    .accessibilityIdentifier("\(idPrefix).\(k)")
                }
            }
        }
    }
}

/// A modal that asks a manager to enter their PIN to approve a sensitive action.
struct ManagerApprovalView: View {
    var reason: String
    var onApproved: (Employee) -> Void
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.l) {
                Image(systemName: "lock.shield.fill").font(.system(size: 40)).foregroundStyle(Theme.Palette.accent)
                Text("Manager Approval").font(.title2.bold())
                Text(reason).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center)
                PINPad(pin: $pin, onSubmit: submit, idPrefix: "mgrpin")
                    .frame(maxWidth: 360)
                if let error { Text(error).foregroundStyle(Theme.Palette.danger).accessibilityIdentifier("mgrpin.error") }
            }
            .padding()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    func submit() {
        if let mgr = ManagerAuthorization.approve(pin: pin, employees: store.employees) {
            Haptics.success()
            store.audit(.managerOverride, detail: "Approved: \(reason)", approver: mgr.name)
            dismiss()
            onApproved(mgr)
        } else {
            Haptics.error()
            error = "PIN not recognized as a manager."
            pin = ""
        }
    }
}

/// Wraps an action so it runs immediately when the current employee may perform it,
/// otherwise after manager approval (per business settings).
struct ApprovalRequest: Identifiable {
    let id = UUID()
    var reason: String
    var action: (String) -> Void
}

extension POSStore {
    /// Returns nil when approval is not needed (action ran immediately), otherwise a request to present.
    func authorize(_ kind: ManagerAuthorization.Action, reason: String, perform: @escaping (String) -> Void) -> ApprovalRequest? {
        guard let emp = currentEmployee else { return ApprovalRequest(reason: reason, action: perform) }
        let permitted = ManagerAuthorization.actorMayPerform(kind, employee: emp)
        // Managers approve their own actions; others need approval when the setting requires it or they lack the permission.
        if permitted && (emp.isManager || !ManagerAuthorization.requiresApproval(kind, settings: settings)) {
            perform(emp.name)
            return nil
        }
        return ApprovalRequest(reason: reason, action: perform)
    }
}

struct ApprovalSheetModifier: ViewModifier {
    @Binding var request: ApprovalRequest?
    func body(content: Content) -> some View {
        content.sheet(item: $request) { req in
            ManagerApprovalView(reason: req.reason) { mgr in req.action(mgr.name) }
                .presentationDetents([.large])
        }
    }
}

extension View {
    func managerApproval(_ request: Binding<ApprovalRequest?>) -> some View { modifier(ApprovalSheetModifier(request: request)) }
}
