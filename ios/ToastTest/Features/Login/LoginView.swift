import SwiftUI
import POSCore

/// Employee sign-in by PIN (POS "clock in" screen).
struct LoginView: View {
    @Environment(POSStore.self) private var store
    @State private var pin = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            TrainingBanner()
            GeometryReader { geo in
                let wide = geo.size.width > 700
                ScrollView {
                    VStack(spacing: Theme.Space.xl) {
                        VStack(spacing: Theme.Space.s) {
                            BrandMark(size: 72)
                            Text(store.settings.name).font(.title.bold())
                            Text("Toast Test · POS Training Simulator").foregroundStyle(Theme.Palette.textSecondary)
                        }
                        .padding(.top, Theme.Space.xl)
                        VStack(spacing: Theme.Space.m) {
                            Text("Enter your employee PIN").font(.headline)
                            PINPad(pin: $pin, onSubmit: submit)
                            if let error {
                                Text(error).foregroundStyle(Theme.Palette.danger).accessibilityIdentifier("login.error")
                            }
                        }
                        .frame(maxWidth: 380)
                        .padding(Theme.Space.l)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
                        Text("Independent training simulator. Not affiliated with any POS vendor. No real payments are processed.")
                            .font(.footnote)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(wide ? Theme.Space.xl : Theme.Space.l)
                }
            }
            .background(Theme.Palette.canvas)
        }
        .onChange(of: pin) { _, new in
            if new.count >= 4, store.employees.contains(where: { $0.isActive && $0.verify(pin: new) }) { submit() }
        }
    }

    func submit() {
        guard let emp = store.employees.first(where: { $0.isActive && $0.verify(pin: pin) }) else {
            Haptics.error()
            error = pin.isEmpty ? "Enter a PIN." : "PIN not recognized."
            pin = ""
            return
        }
        Haptics.success()
        error = nil
        pin = ""
        store.currentEmployee = emp
        store.audit(.login, detail: "\(emp.name) signed in", actorName: emp.name)
    }
}

/// Toast Test's own mark: an orange slice with a check mark (drawn, not a vendor asset).
struct BrandMark: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22).fill(Theme.Palette.commandBar)
            Image(systemName: "checkmark.seal.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Theme.Palette.accent)
                .padding(size * 0.2)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
