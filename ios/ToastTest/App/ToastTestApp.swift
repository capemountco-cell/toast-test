import SwiftUI
import SwiftData
import POSCore

@main
struct ToastTestApp: App {
    @State private var store: POSStore
    @State private var sync = SyncService.shared
    @State private var printing = PrintService.shared
    private let container: ModelContainer
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let args = ProcessInfo.processInfo.arguments
        let uiTesting = args.contains("-UITestReset")
        let container: ModelContainer
        do {
            container = try Persistence.makeContainer(inMemory: uiTesting)
        } catch {
            // A corrupt store must not brick the register: fall back to memory and tell the user.
            container = try! Persistence.makeContainer(inMemory: true)
            UserDefaults.standard.set("Local database could not be opened; running in temporary mode. (\(error.localizedDescription))", forKey: "toasttest.startupError")
        }
        self.container = container
        let s = POSStore(container: container, deviceId: uiTesting ? "uitest-device" : nil)
        if uiTesting {
            UIView.setAnimationsEnabled(false)
            Timeclock.shared.reset()
        }
        _store = State(initialValue: s)
        if !uiTesting { SyncService.registerBackgroundTask() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(sync)
                .environment(printing)
                .tint(Theme.Palette.accent)
                .task {
                    if !ProcessInfo.processInfo.arguments.contains("-UITestReset") { sync.attach(store) }
                    if let err = UserDefaults.standard.string(forKey: "toasttest.startupError") {
                        store.setMessage(err, .error)
                        UserDefaults.standard.removeObject(forKey: "toasttest.startupError")
                    }
                }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await sync.syncNow() }
            case .background: SyncService.scheduleBackgroundRefresh()
            default: break
            }
        }
    }
}

struct RootView: View {
    @Environment(POSStore.self) private var store

    var body: some View {
        ZStack(alignment: .bottom) {
            if store.currentEmployee == nil {
                PasscodeView()
            } else {
                MainShell()
            }
            if let msg = store.message {
                ToastMessageView(message: msg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: msg.id) {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if store.message?.id == msg.id { store.message = nil }
                    }
                    .onTapGesture { store.message = nil }
            }
        }
        .posAppearance()
    }
}
