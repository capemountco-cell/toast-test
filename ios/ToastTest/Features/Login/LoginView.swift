import SwiftUI
import POSCore

/// Passcode screen. Staff key in their passcode and tap **Go** to start working,
/// or **Timeclock** to clock in, take a break, or clock out.
/// Hourly staff must be clocked in before Go lets them in; managers can always sign in.
struct PasscodeView: View {
    @Environment(POSStore.self) private var store
    @Environment(\.pos) private var c
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var pin = ""
    @State private var error: String?
    @State private var timeclockFor: Employee?
    @State private var clock = Timeclock.shared

    private let maxDigits = 8

    var body: some View {
        VStack(spacing: 0) {
            POSTestModeBar()
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    brandPanel.frame(maxWidth: .infinity, maxHeight: .infinity)
                    entryPanel.frame(width: 420).padding(.vertical, 24)
                    Spacer(minLength: 40)
                }
            } else {
                ScrollView {
                    VStack(spacing: 24) {
                        BrandMark(size: 64).padding(.top, 24)
                        Text(store.settings.name).font(.title3.bold()).foregroundStyle(c.text)
                        entryPanel
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
        .background(c.screen.ignoresSafeArea())
        .sheet(item: $timeclockFor) { emp in
            TimeclockSheet(employee: emp).posAppearance()
        }
    }

    private var brandPanel: some View {
        VStack(spacing: 16) {
            BrandMark(size: 120)
            Text(store.settings.name).font(.largeTitle.bold()).foregroundStyle(c.text)
            Text("POS training simulator · no real payments")
                .font(.subheadline).foregroundStyle(c.textDim)
        }
    }

    private var entryPanel: some View {
        VStack(spacing: 18) {
            Text("Enter your passcode").font(.title3.weight(.semibold)).foregroundStyle(c.text)
            HStack(spacing: 14) {
                ForEach(0..<max(4, pin.count), id: \.self) { i in
                    Circle()
                        .fill(i < pin.count ? c.text : Color.clear)
                        .overlay(Circle().strokeBorder(c.textDim, lineWidth: 1.5))
                        .frame(width: 16, height: 16)
                }
            }
            .frame(height: 20)
            .accessibilityElement()
            .accessibilityIdentifier("login.dots")
            .accessibilityValue("\(pin.count) digits")

            Text(error ?? " ")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(c.danger)
                .accessibilityIdentifier(error == nil ? "login.noError" : "login.error")

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9"], id: \.self) { d in digit(d) }
                Button { pin = ""; error = nil } label: { Image(systemName: "xmark.circle") }
                    .posKey(.key, height: 64)
                    .accessibilityIdentifier("pin.clear").accessibilityLabel("Clear")
                digit("0")
                Button { if !pin.isEmpty { pin.removeLast() } } label: { Image(systemName: "delete.left") }
                    .posKey(.key, height: 64)
                    .accessibilityIdentifier("pin.delete").accessibilityLabel("Delete")
            }

            HStack(spacing: 12) {
                Button("Timeclock") { openTimeclock() }
                    .posKey(.outline, height: 56)
                    .accessibilityIdentifier("login.timeclock")
                Button("Go") { go() }
                    .posKey(.primary, height: 56)
                    .accessibilityIdentifier("login.go")
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 16).fill(c.pane))
    }

    private func digit(_ d: String) -> some View {
        Button(d) {
            error = nil
            if pin.count < maxDigits { pin.append(d) }
        }
        .font(.title2.weight(.medium))
        .posKey(.key, height: 64)
        .accessibilityIdentifier("pin.\(d)")
    }

    private func employeeForPin() -> Employee? {
        store.employees.first { $0.isActive && $0.verify(pin: pin) }
    }

    private func reject(_ message: String) {
        Haptics.error()
        error = message
        pin = ""
    }

    private func openTimeclock() {
        guard let emp = employeeForPin() else { return reject(pin.isEmpty ? "Enter your passcode" : "Invalid passcode") }
        pin = ""; error = nil
        timeclockFor = emp
    }

    private func go() {
        guard let emp = employeeForPin() else { return reject(pin.isEmpty ? "Enter your passcode" : "Invalid passcode") }
        if !emp.isManager && clock.status(emp) == .out {
            return reject("Permission denied: clock in with Timeclock first")
        }
        if clock.status(emp) == .onBreak {
            return reject("You're on break. End your break in Timeclock first")
        }
        Haptics.success()
        error = nil
        pin = ""
        store.currentEmployee = emp
        store.audit(.login, detail: "\(emp.name) signed in", actorName: emp.name)
    }
}

/// Clock in (pick a job), start/end a break, or clock out.
struct TimeclockSheet: View {
    var employee: Employee
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pos) private var c
    @State private var clock = Timeclock.shared
    @State private var job = Timeclock.jobs[0]
    @State private var confirmation: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(employee.name).font(.title2.bold()).foregroundStyle(c.text)
                    Text(statusText).foregroundStyle(c.textDim).accessibilityIdentifier("timeclock.status")
                }
                Spacer()
                Button("Done") { dismiss() }.posKey(.primary, height: 44).frame(width: 110)
                    .accessibilityIdentifier("timeclock.done")
            }
            if let confirmation {
                Label(confirmation, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(c.success).accessibilityIdentifier("timeclock.confirmation")
            }
            switch clock.status(employee) {
            case .out:
                Text("Select a job").font(.headline).foregroundStyle(c.text)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                    ForEach(Timeclock.jobs, id: \.self) { j in
                        Button(j) { job = j }
                            .posKey(job == j ? .primary : .chip, height: 52)
                            .accessibilityIdentifier("timeclock.job.\(j)")
                    }
                }
                Button("Clock in") {
                    clock.clockIn(employee, job: job, store: store)
                    confirmation = "Clocked in as \(job) at \(Date().formatted(date: .omitted, time: .shortened))"
                }
                .posKey(.primary, height: 56)
                .accessibilityIdentifier("timeclock.clockIn")
            case .clockedIn:
                Button("Start break") {
                    clock.startBreak(employee, store: store); confirmation = "Break started"
                }
                .posKey(.outline, height: 56).accessibilityIdentifier("timeclock.startBreak")
                Button("Clock out") {
                    clock.clockOut(employee, store: store); confirmation = "Clocked out"
                }
                .posKey(.danger, height: 56).accessibilityIdentifier("timeclock.clockOut")
                Text("Run your shift review before clocking out so your cash and tips are settled.")
                    .font(.footnote).foregroundStyle(c.textDim)
            case .onBreak:
                Button("End break") {
                    clock.endBreak(employee, store: store); confirmation = "Break ended"
                }
                .posKey(.primary, height: 56).accessibilityIdentifier("timeclock.endBreak")
            }
            Spacer()
        }
        .padding(24)
        .background(c.pane.ignoresSafeArea())
    }

    private var statusText: String {
        guard let p = clock.punch(employee) else { return "Not clocked in" }
        let at = p.clockedInAt.formatted(date: .omitted, time: .shortened)
        return p.breakStartedAt == nil ? "Clocked in as \(p.job) since \(at)" : "On break · clocked in as \(p.job) since \(at)"
    }
}

/// This app's own mark: an orange tile with a check seal (drawn, not a vendor asset).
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
