import SwiftUI
import POSCore

/// Simulated cash drawer: open with a bank, paid in/out, cash tips, blind close count and reconciliation.
struct DrawerView: View {
    @Environment(POSStore.self) private var store
    @State private var entry: DrawerEntry?
    @State private var approval: ApprovalRequest?
    @State private var showHistory = false

    enum DrawerEntry: String, Identifiable {
        case open, paidIn, paidOut, cashTip, close
        var id: String { rawValue }
        var title: String {
            switch self {
            case .open: return "Opening Balance"
            case .paidIn: return "Paid In"
            case .paidOut: return "Paid Out"
            case .cashTip: return "Cash Tip"
            case .close: return "Count Drawer"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if let shift = store.currentShift {
                    openShift(shift)
                } else {
                    EmptyStateView(systemImage: "tray", title: "Drawer Closed", message: "Open the cash drawer with a starting bank before taking cash.")
                        .frame(height: 220)
                    Button("Open Drawer") { entry = .open }.posButton(.primary, height: 60).accessibilityIdentifier("drawer.open")
                }
                SectionHeader(title: "Shift History")
                let closed = store.shifts.filter { !$0.isOpen }
                if closed.isEmpty {
                    Text("No closed shifts yet.").foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    ForEach(closed) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(s.openedAt.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                                Spacer()
                                if let d = s.discrepancy {
                                    Text(d.isZero ? "Balanced" : (d.isPositive ? "Over \(d.display)" : "Short \(d.magnitude.display)"))
                                        .font(.subheadline.bold())
                                        .foregroundStyle(d.isZero ? Theme.Palette.success : Theme.Palette.danger)
                                }
                            }
                            Text("Opened by \(s.openedBy) · Closed by \(s.closedBy ?? "—") · Expected \(s.expectedBalance.display) · Counted \(s.countedBalance?.display ?? "—")")
                                .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                        }
                        .padding(Theme.Space.m)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
                    }
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $entry) { e in
            DrawerEntrySheet(kind: e) { amount, note in handle(e, amount: amount, note: note) }
        }
        .managerApproval($approval)
    }

    func openShift(_ s: DrawerShift) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Drawer Open").font(.title2.bold())
                    Text("Since \(s.openedAt.formatted(date: .omitted, time: .shortened)) · \(s.openedBy)").foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Expected in Drawer").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
                    Text(s.expectedBalance.display).font(Theme.Font.display).accessibilityIdentifier("drawer.expected")
                }
            }
            Grid(alignment: .leading, horizontalSpacing: Theme.Space.l, verticalSpacing: 6) {
                row("Opening balance", s.openingBalance)
                row("Cash sales", s.cashSales)
                row("Cash refunds", -s.cashRefunds)
                row("Paid in", s.paidIns)
                row("Paid out", -s.paidOuts)
                row("Cash tips (recorded)", s.cashTips)
            }
            .padding(Theme.Space.m)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                Button("Paid In") { entry = .paidIn }.posButton(.secondary, height: 56).accessibilityIdentifier("drawer.paidIn")
                Button("Paid Out") { entry = .paidOut }.posButton(.secondary, height: 56).accessibilityIdentifier("drawer.paidOut")
                Button("Cash Tip") { entry = .cashTip }.posButton(.secondary, height: 56)
                Button("No Sale") {
                    var shift = s
                    try? shift.record(DrawerEvent(kind: .noSale, amount: .zero, employeeName: store.currentEmployee?.name ?? "—"))
                    store.saveShift(shift)
                    store.audit(.drawer, detail: "No sale (drawer opened)")
                    Task {
                        if let p = store.printers.first(where: { $0.role == .receipt && $0.openDrawerOnCash && $0.connection != .airPrint }) {
                            try? await PrintService.shared.print(Receipt(lines: [.centered("NO SALE")], orderNumber: 0), to: p, kickDrawer: true)
                        }
                    }
                }.posButton(.secondary, height: 56)
                Button("Close Drawer") { entry = .close }.posButton(.dark, height: 56).accessibilityIdentifier("drawer.close")
            }
            if !s.events.isEmpty {
                SectionHeader(title: "Activity")
                ForEach(s.events.reversed()) { e in
                    HStack {
                        Text(e.kind.label).bold()
                        if !e.note.isEmpty { Text(e.note).foregroundStyle(Theme.Palette.textSecondary) }
                        Spacer()
                        Text(e.createdAt.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                        Text((e.amount * (e.kind.sign == 0 ? 1 : e.kind.sign)).display).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    func row(_ label: String, _ m: Money) -> some View {
        GridRow {
            Text(label)
            Text(m.display).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    func handle(_ kind: DrawerEntry, amount: Money, note: String) {
        do {
            switch kind {
            case .open:
                try store.openDrawer(balance: amount)
            case .paidIn, .paidOut, .cashTip:
                guard amount.isPositive, var shift = store.currentShift else { return }
                let k: DrawerEvent.Kind = kind == .paidIn ? .paidIn : (kind == .paidOut ? .paidOut : .cashTip)
                let perform: (String) -> Void = { approver in
                    do {
                        try shift.record(DrawerEvent(kind: k, amount: amount, note: note, employeeName: store.currentEmployee?.name ?? "—"))
                        store.saveShift(shift)
                        store.audit(.drawer, detail: "\(k.label) \(amount.display) \(note)", amount: amount, approver: approver)
                    } catch { store.setMessage(error.localizedDescription, .error) }
                }
                if k == .paidOut, let req = store.authorize(.paidOut, reason: "Paid out \(amount.display)", perform: perform) { approval = req }
                else if k != .paidOut { perform(store.currentEmployee?.name ?? "—") }
            case .close:
                guard var shift = store.currentShift else { return }
                let perform: (String) -> Void = { approver in
                    do {
                        try shift.close(counted: amount, by: approver, note: note)
                        store.saveShift(shift)
                        let d = shift.discrepancy ?? .zero
                        store.audit(.drawer, detail: "Drawer closed. Expected \(shift.expectedBalance.display), counted \(amount.display), \(d.isZero ? "balanced" : (d.isPositive ? "over" : "short")) \(d.magnitude.display)", amount: d, approver: approver)
                        store.setMessage(d.isZero ? "Drawer balanced" : (d.isPositive ? "Drawer over by \(d.display)" : "Drawer short by \(d.magnitude.display)"), d.isZero ? .success : .error)
                    } catch { store.setMessage(error.localizedDescription, .error) }
                }
                if let req = store.authorize(.closeDrawer, reason: "Close cash drawer", perform: perform) { approval = req }
            }
        } catch {
            store.setMessage(error.localizedDescription, .error)
        }
    }
}

struct DrawerEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    var kind: DrawerView.DrawerEntry
    var onSave: (Money, String) -> Void
    @State private var cents = 0
    @State private var note = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.l) {
                if kind == .close {
                    Text("Count all cash in the drawer and enter the total. The expected amount is hidden for a blind count.")
                        .font(.callout).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center)
                }
                Text(Money(cents: cents).display).font(Theme.Font.display).accessibilityIdentifier("drawerEntry.value")
                if kind != .open {
                    TextField(kind == .close ? "Closing note (optional)" : "Reason (e.g. ice, change order)", text: $note)
                        .textFieldStyle(.roundedBorder)
                }
                AmountKeypad(cents: $cents, idPrefix: "drawerkey").frame(maxWidth: 420)
                if kind == .open {
                    HStack {
                        ForEach([100, 150, 200, 300], id: \.self) { d in
                            Button("$\(d)") { cents = d * 100 }.posButton(.secondary, height: 44)
                        }
                    }
                    .frame(maxWidth: 420)
                }
                Button(kind == .close ? "Close Drawer" : "Save") {
                    onSave(Money(cents: cents), note)
                    dismiss()
                }
                .posButton(.primary, height: 56)
                .frame(maxWidth: 420)
                .disabled(kind != .open && kind != .close && cents == 0)
                .accessibilityIdentifier("drawerEntry.save")
            }
            .padding()
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
