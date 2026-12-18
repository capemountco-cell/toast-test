import SwiftUI
import POSCore

enum AppScreen: String, CaseIterable, Identifiable {
    case order, checks, drawer, shiftReview, reports, training, admin, printers
    var id: String { rawValue }
    var title: String {
        switch self {
        case .order: return "Quick Order"
        case .checks: return "All checks"
        case .drawer: return "Cash drawer"
        case .shiftReview: return "Shift review"
        case .reports: return "Reports"
        case .training: return "Training"
        case .admin: return "Back office"
        case .printers: return "Device setup · Printers"
        }
    }
}

@MainActor
@Observable
final class Navigator {
    var screen: AppScreen = .order
    /// Set to open a specific check in the order screen.
    var resumeOrderId: String?

    func go(_ s: AppScreen) {
        Haptics.tap()
        screen = s
    }

    /// Returns to the passcode screen (Toast "Switch user").
    func switchUser(_ store: POSStore) {
        store.audit(.login, detail: "\(store.currentEmployee?.name ?? "") switched user")
        store.guided = nil
        store.currentEmployee = nil
        screen = .order
    }
}

/// Signed-in POS. Like a Toast terminal there is no tab bar: the order screen fills the display and
/// everything else is reached from "All checks", "Switch user", and the ⋮ menu.
struct MainShell: View {
    @Environment(POSStore.self) private var store
    @Environment(\.pos) private var c
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var nav = Navigator()
    @State private var check = CheckController()
    @State private var approval: ApprovalRequest?
    @State private var adminUnlocked = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(c.screen.ignoresSafeArea())
            .environment(nav)
            .environment(check)
            .managerApproval($approval)
            .fullScreenCover(item: Binding(get: { check.paymentOrderId.map(PaymentTarget.init) }, set: { if $0 == nil { check.paymentOrderId = nil } })) { t in
                PaymentView(orderId: t.id)
                    .environment(nav)
                    .environment(check)
                    .posAppearance()
            }
            .sheet(item: Binding(get: { store.lastTrainingResult }, set: { store.lastTrainingResult = $0 })) { r in
                TrainingResultView(result: r)
            }
            .onChange(of: store.currentEmployee?.id) { _, _ in adminUnlocked = false }
            .onChange(of: nav.resumeOrderId) { _, id in
                guard let id else { return }
                check.open(orderId: id, store: store)
                nav.resumeOrderId = nil
            }
    }

    @ViewBuilder var content: some View {
        switch nav.screen {
        case .order:
            if hSize == .regular { TerminalOrderView() } else { HandheldOrderView() }
        case .checks:
            AllChecksView()
        case .drawer:
            backOffice(.drawer) { DrawerView() }
        case .shiftReview:
            ShiftReviewView()
        case .reports:
            backOffice(.reports) { ReportsView() }
        case .training:
            backOffice(.training) { TrainingHubView() }
        case .admin:
            backOffice(.admin) {
                if store.currentEmployee?.isManager == true || adminUnlocked {
                    AdminView()
                } else {
                    VStack(spacing: Theme.Space.l) {
                        EmptyStateView(systemImage: "lock.fill", title: "Manager Access Required", message: "Back office settings require a manager passcode.")
                        Button("Enter Manager Passcode") {
                            approval = ApprovalRequest(reason: "Open Back office") { _ in adminUnlocked = true }
                        }
                        .posKey(.primary, height: 52)
                        .frame(maxWidth: 320)
                        .accessibilityIdentifier("admin.unlock")
                        Spacer()
                    }
                }
            }
        case .printers:
            backOffice(.printers) { PrintersView() }
        }
    }

    /// Back-office screens keep their own (system) styling under a Toast-style header.
    func backOffice<V: View>(_ s: AppScreen, @ViewBuilder _ body: () -> V) -> some View {
        VStack(spacing: 0) {
            POSScreenHeader(title: s.title)
            body()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))
        }
    }
}

struct PaymentTarget: Identifiable { var id: String }

struct SyncBadge: View {
    @Environment(SyncService.self) private var sync
    @Environment(POSStore.self) private var store
    var body: some View {
        let (icon, color, label): (String, Color, String) = {
            switch sync.status {
            case .disabled: return ("iphone", .gray, "Local only")
            case .idle: return store.outbox.isEmpty ? ("checkmark.icloud", .green, "Synced") : ("icloud.and.arrow.up", .yellow, "\(store.outbox.count) pending")
            case .syncing: return ("arrow.triangle.2.circlepath.icloud", .white, "Syncing")
            case .offline: return ("icloud.slash", .orange, "Offline · \(store.outbox.count) pending")
            case .error: return ("exclamationmark.icloud", .red, "Sync error")
            }
        }()
        Button {
            Task { await sync.syncNow() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(color)
                Text(label).font(.caption.weight(.semibold)).lineLimit(1)
            }
            .frame(minHeight: Theme.minTouch)
        }
        .accessibilityIdentifier("syncBadge")
        .accessibilityLabel("Sync status: \(label)")
    }
}
