import SwiftUI
import POSCore

enum AppScreen: String, CaseIterable, Identifiable {
    case order, checks, drawer, reports, training, admin, printers
    var id: String { rawValue }
    var title: String {
        switch self {
        case .order: return "Orders"
        case .checks: return "Checks"
        case .drawer: return "Cash Drawer"
        case .reports: return "Reports"
        case .training: return "Training"
        case .admin: return "Admin"
        case .printers: return "Printers"
        }
    }
    var icon: String {
        switch self {
        case .order: return "square.grid.3x3.fill"
        case .checks: return "list.bullet.rectangle"
        case .drawer: return "dollarsign.square"
        case .reports: return "chart.bar.doc.horizontal"
        case .training: return "graduationcap"
        case .admin: return "gearshape"
        case .printers: return "printer"
        }
    }
}

@MainActor
@Observable
final class Navigator {
    var screen: AppScreen = .order
    /// Set to open a specific check in the order screen.
    var resumeOrderId: String?
}

struct MainShell: View {
    @Environment(POSStore.self) private var store
    @Environment(SyncService.self) private var sync
    @State private var nav = Navigator()
    @State private var approval: ApprovalRequest?
    @State private var adminUnlocked = false
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        VStack(spacing: 0) {
            commandBar
            TrainingBanner()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Palette.canvas)
        }
        .environment(nav)
        .managerApproval($approval)
        .sheet(item: Binding(get: { store.lastTrainingResult }, set: { store.lastTrainingResult = $0 })) { r in
            TrainingResultView(result: r)
        }
        .onChange(of: store.currentEmployee?.id) { _, _ in adminUnlocked = false }
    }

    @ViewBuilder var content: some View {
        switch nav.screen {
        case .order: OrderScreen()
        case .checks: ChecksView()
        case .drawer: DrawerView()
        case .reports: ReportsView()
        case .training: TrainingHubView()
        case .admin:
            if store.currentEmployee?.isManager == true || adminUnlocked {
                AdminView()
            } else {
                VStack(spacing: Theme.Space.l) {
                    EmptyStateView(systemImage: "lock.fill", title: "Manager Access Required", message: "Admin settings require a manager PIN.")
                    Button("Enter Manager PIN") {
                        approval = ApprovalRequest(reason: "Open Admin") { _ in adminUnlocked = true }
                    }
                    .posButton(.primary)
                    .frame(maxWidth: 320)
                    .accessibilityIdentifier("admin.unlock")
                    Spacer()
                }
            }
        case .printers: PrintersView()
        }
    }

    var commandBar: some View {
        HStack(spacing: Theme.Space.s) {
            if hSize == .regular {
                Text("Toast Test").font(.headline.weight(.heavy)).foregroundStyle(Theme.Palette.accent).padding(.trailing, Theme.Space.s)
                    .lineLimit(1).fixedSize()
                // Scrolls horizontally when the bar is narrow (e.g. iPad portrait) instead of wrapping labels letter by letter.
                ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                ForEach(AppScreen.allCases) { s in
                    Button {
                        Haptics.tap()
                        nav.screen = s
                    } label: {
                        Label(s.title, systemImage: s.icon)
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .fixedSize()
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, Theme.Space.m)
                            .frame(minHeight: Theme.minTouch)
                            .background(RoundedRectangle(cornerRadius: 6).fill(nav.screen == s ? Theme.Palette.accent : .clear))
                    }
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("nav.\(s.rawValue)")
                }
                }
                }
            } else {
                Menu {
                    ForEach(AppScreen.allCases) { s in
                        Button { nav.screen = s } label: { Label(s.title, systemImage: s.icon) }
                            .accessibilityIdentifier("nav.\(s.rawValue)")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal")
                        Text(nav.screen.title).font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(minHeight: Theme.minTouch)
                }
                .accessibilityIdentifier("nav.menu")
            }
            Spacer()
            SyncBadge()
            Menu {
                Text(store.currentEmployee?.name ?? "")
                Text(store.currentEmployee?.role.label ?? "")
                Button(role: .destructive) {
                    store.audit(.login, detail: "\(store.currentEmployee?.name ?? "") signed out")
                    store.guided = nil
                    store.currentEmployee = nil
                } label: { Label("Clock Out / Switch User", systemImage: "rectangle.portrait.and.arrow.right") }
                    .accessibilityIdentifier("nav.logout")
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill")
                    if hSize == .regular { Text(store.currentEmployee?.name ?? "").font(.subheadline.weight(.semibold)) }
                }
                .foregroundStyle(.white)
                .frame(minWidth: Theme.minTouch, minHeight: Theme.minTouch)
            }
            .accessibilityIdentifier("nav.user")
        }
        .padding(.horizontal, Theme.Space.m)
        .background(Theme.Palette.commandBar)
    }
}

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
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
            .frame(minHeight: Theme.minTouch)
        }
        .accessibilityIdentifier("syncBadge")
        .accessibilityLabel("Sync status: \(label)")
    }
}
