import SwiftUI
import POSCore

/// Optional cloud sync. The register always works offline; signing in lets several devices share one business.
struct CloudSyncView: View {
    @Environment(POSStore.self) private var store
    @Environment(SyncService.self) private var sync
    @State private var email = ""
    @State private var password = ""
    @State private var newBusiness = ""
    @State private var memberEmail = ""
    @State private var memberRole = "member"
    @State private var busy = false
    @State private var info: String?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Sync", value: statusText)
                    .accessibilityIdentifier("cloud.status")
                LabeledContent("Pending changes", value: "\(store.outbox.count)")
                if let last = sync.lastSyncedAt { LabeledContent("Last synced", value: last.formatted(date: .abbreviated, time: .standard)) }
                LabeledContent("Network", value: sync.isOnline ? "Online" : "Offline")
            }

            if let signedIn = sync.signedInEmail {
                Section("Account") {
                    LabeledContent("Signed in as", value: signedIn)
                    Button("Sign Out", role: .destructive) { run { await sync.signOut() } }
                        .accessibilityIdentifier("cloud.signOut")
                }
                Section {
                    if sync.businesses.isEmpty {
                        Text("No businesses yet. Create one below, or ask a manager to add your email.").foregroundStyle(Theme.Palette.textSecondary)
                    } else {
                        Picker("Business", selection: Binding(get: { sync.businessId }, set: { id in
                            sync.businessId = id
                            sync.resetCursor()
                        })) {
                            ForEach(sync.businesses) { b in Text("\(b.name) (\(b.role))").tag(Optional(b.id)) }
                        }
                        .accessibilityIdentifier("cloud.business")
                    }
                    HStack {
                        TextField("New business name", text: $newBusiness).accessibilityIdentifier("cloud.newBusiness")
                        Button("Create") {
                            let name = newBusiness.trimmingCharacters(in: .whitespaces)
                            run {
                                try await sync.createBusiness(name: name)
                                newBusiness = ""
                                info = "Created “\(name)”."
                            }
                        }
                        .disabled(newBusiness.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                        .accessibilityIdentifier("cloud.createBusiness")
                    }
                    Button("Refresh List") { run { try await sync.loadBusinesses() } }
                } header: { Text("Business") } footer: {
                    Text("Every device signed in to the same business shares menu, settings, employees, checks, drawers and training results. Switching business re-downloads its data.")
                }
                if let current = sync.businesses.first(where: { $0.id == sync.businessId }), current.role == "owner" || current.role == "manager" {
                    Section {
                        TextField("Member email", text: $memberEmail)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("cloud.memberEmail")
                        Picker("Role", selection: $memberRole) {
                            Text("Member").tag("member")
                            Text("Manager").tag("manager")
                        }
                        Button("Add Member") {
                            let e = memberEmail.trimmingCharacters(in: .whitespaces).lowercased()
                            run {
                                try await sync.addMember(email: e, role: memberRole)
                                memberEmail = ""
                                info = "Added \(e)."
                            }
                        }
                        .disabled(!memberEmail.contains("@") || busy)
                        .accessibilityIdentifier("cloud.addMember")
                    } header: { Text("Members") } footer: {
                        Text("The person must already have signed up with that email.")
                    }
                }
                Section {
                    Button {
                        run {
                            let ok = await sync.syncNow()
                            info = ok ? "Sync complete." : nil
                            if !ok, case let .error(m) = sync.status { errorText = m }
                        }
                    } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(sync.businessId == nil || busy)
                    .accessibilityIdentifier("cloud.syncNow")
                    Button("Re-download Everything") {
                        sync.resetCursor()
                        run { _ = await sync.syncNow() }
                    }
                    .disabled(sync.businessId == nil || busy)
                }
            } else {
                Section {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.username)
                        .accessibilityIdentifier("cloud.email")
                    SecureField("Password (8+ characters)", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("cloud.password")
                    Button("Sign In") {
                        run { try await sync.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password); password = "" }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("cloud.signIn")
                    Button("Create Account") {
                        run {
                            let signedIn = try await sync.signUp(email: email.trimmingCharacters(in: .whitespaces), password: password)
                            password = ""
                            info = signedIn ? "Account created." : "Check your email to confirm the account, then sign in."
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("cloud.signUp")
                } header: { Text("Manager Account") } footer: {
                    Text("Cloud sync is optional. Without it, everything stays on this device. Your password is sent only to the sync server over HTTPS; the session is kept in the Keychain.")
                }
            }

            if busy { Section { HStack { ProgressView(); Text("Working…") } } }
            if let info { Section { Text(info).foregroundStyle(Theme.Palette.success).accessibilityIdentifier("cloud.info") } }
            if let errorText { Section { Text(errorText).foregroundStyle(Theme.Palette.danger).accessibilityIdentifier("cloud.error") } }
        }
        .navigationTitle("Cloud Sync")
        .task { await sync.refreshSessionState() }
    }

    var canSubmit: Bool { email.contains("@") && password.count >= 8 && !busy }

    var statusText: String {
        switch sync.status {
        case .disabled: return "Off (local only)"
        case .idle: return "Ready"
        case .syncing: return "Syncing…"
        case .offline: return "Offline – will retry"
        case let .error(m): return "Error: \(m)"
        }
    }

    func run(_ work: @escaping () async throws -> Void) {
        busy = true
        info = nil
        errorText = nil
        Task {
            do { try await work() } catch { errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            busy = false
        }
    }
}
