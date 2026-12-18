import SwiftUI
import POSCore

/// Toast "All checks" (Order Manager / Payment Terminal): Open / Paid / Closed tabs with counts, check cards with
/// an item preview and start time, the selected check's details on the left, and Update / Print / Pay.
struct AllChecksView: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(Navigator.self) private var nav
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.pos) private var c

    enum Tab: String, CaseIterable { case open = "Open", paid = "Paid", closed = "Closed" }

    @State private var tab: Tab = .open
    @State private var search = ""
    @State private var searching = false
    @State private var selectedId: String?
    @State private var manageId: String?
    @State private var mineOnly = false

    var todays: [Order] {
        _ = store.ordersRevision
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = store.settings.timeZone
        let start = cal.startOfDay(for: Date())
        let all = store.orders(matching: .init(status: nil, search: search, from: start, to: cal.date(byAdding: .day, value: 1, to: start)))
        // Open checks from earlier days still belong on the Open tab.
        let olderOpen = store.openOrders.filter { $0.createdAt < start && (search.isEmpty || "\($0.number)".contains(search) || $0.customerName.localizedCaseInsensitiveContains(search)) }
        return (all + olderOpen).filter { !mineOnly || $0.employeeId == store.currentEmployee?.id }
    }

    func checks(_ t: Tab, in all: [Order]) -> [Order] {
        switch t {
        case .open: return all.filter { $0.status == .open && !($0.balanceDue.isZero && $0.amountPaid.isPositive) }
        case .paid: return all.filter { $0.status == .open && $0.balanceDue.isZero && $0.amountPaid.isPositive }
        case .closed: return all.filter { $0.status != .open }
        }
    }

    var body: some View {
        let all = todays
        let rows = checks(tab, in: all)
        let selected = selectedId.flatMap { id in all.first { $0.id == id } } ?? (hSize == .regular ? rows.first : nil)
        Group {
            if hSize == .regular {
                HStack(alignment: .top, spacing: 16) {
                    Group {
                        if let selected { SelectedCheckPane(order: selected, onUpdate: { update(selected) }, onPay: { pay(selected) }, onManage: { manageId = selected.id }) }
                        else { EmptyStateView(systemImage: "doc.text", title: "No check selected", message: "Select a check to see its details.").background(RoundedRectangle(cornerRadius: 14).fill(c.pane)) }
                    }
                    .frame(width: 360)
                    .padding(.vertical, 12)
                    VStack(spacing: 12) {
                        HStack { Spacer(); POSTopActions(showAllChecks: false, showNewOrder: true) { newOrder() } }.frame(minHeight: 50)
                        tabBar(all)
                        list(rows, columns: 2, selected: selected)
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button { nav.go(.order) } label: { Image(systemName: "arrow.left").font(.system(size: 18, weight: .semibold)) }
                            .accessibilityIdentifier("screen.back")
                        Text("Payment Terminal").font(.system(size: 19, weight: .semibold))
                        Spacer()
                        Button { searching.toggle() } label: { Image(systemName: "magnifyingglass") }.frame(width: 40, height: 36).background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
                        Button { newOrder() } label: { Image(systemName: "plus") }.frame(width: 40, height: 36).background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
                            .accessibilityIdentifier("top.newOrder")
                        POSMainMenu()
                    }
                    .foregroundStyle(c.text)
                    tabBar(all)
                    list(rows, columns: 1, selected: nil)
                }
                .padding(.horizontal, 12)
            }
        }
        .background(c.screen.ignoresSafeArea())
        .sheet(item: Binding(get: { manageId.map(PaymentTarget.init) }, set: { if $0 == nil { manageId = nil } })) { t in
            CheckDetailView(orderId: t.id) { resumeId in
                manageId = nil
                nav.resumeOrderId = resumeId
                nav.go(.order)
            }
        }
    }

    func tabBar(_ all: [Order]) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Button {
                            tab = t
                            selectedId = nil
                        } label: {
                            HStack(spacing: 6) {
                                Text(t.rawValue)
                                Text("\(checks(t, in: all).count)")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Capsule().fill(tab == t ? Color.black.opacity(0.15) : c.chip))
                            }
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(tab == t ? Color.black : c.text)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 40)
                            .background(Capsule().fill(tab == t ? Color(hex: 0xE4E4E4) : .clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("checks.tab.\(t.rawValue)")
                    }
                    Spacer(minLength: 0)
                }
                .padding(4)
                .background(Capsule().fill(c.pane))
                Menu {
                    Toggle("My checks only", isOn: $mineOnly)
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 46, height: 46).background(Circle().fill(c.pane))
                }
                .foregroundStyle(c.text)
                .accessibilityIdentifier("checks.filter")
                if hSize == .regular {
                    Button { searching.toggle() } label: {
                        Image(systemName: "magnifyingglass").frame(width: 46, height: 46).background(Circle().fill(c.pane))
                    }
                    .foregroundStyle(c.text)
                    .accessibilityIdentifier("checks.searchButton")
                }
            }
            if searching {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(c.textDim)
                    TextField("Check number, tab name, server…", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .foregroundStyle(c.text)
                        .accessibilityIdentifier("checks.search")
                }
                .padding(.horizontal, 14).frame(minHeight: 42)
                .background(Capsule().fill(c.chip))
            }
        }
    }

    func list(_ rows: [Order], columns: Int, selected: Order?) -> some View {
        ScrollView {
            if rows.isEmpty {
                Text(tab == .open ? "No open checks." : "No \(tab.rawValue.lowercased()) checks today.")
                    .foregroundStyle(c.textDim).frame(maxWidth: .infinity, minHeight: 120)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(rows) { o in
                    CheckCard(order: o, mine: o.employeeId == store.currentEmployee?.id, selected: o.id == selected?.id)
                        .onTapGesture(count: 2) { update(o) }
                        .onTapGesture {
                            if columns > 1 { selectedId = o.id } else if o.status == .open { update(o) } else { manageId = o.id }
                        }
                        .accessibilityIdentifier("check.row.\(o.number)")
                }
            }
            .padding(.bottom, 16)
        }
    }

    func newOrder() {
        check.leave()
        nav.go(.order)
    }

    func update(_ o: Order) {
        guard o.status == .open else { manageId = o.id; return }
        check.open(orderId: o.id, store: store)
        nav.go(.order)
    }

    func pay(_ o: Order) {
        check.open(orderId: o.id, store: store)
        check.paymentOrderId = o.id
    }
}

/// One check in the list: number + dining badge | guest or tab name, total, item preview, "Started 6:25 • Server".
struct CheckCard: View {
    var order: Order
    var mine: Bool
    var selected: Bool
    @Environment(\.pos) private var c

    var badge: (String, Color) {
        switch order.diningOption {
        case .dineIn: return ("DINE IN", Color(hex: 0x8A4B12))
        case .takeOut: return ("T-OUT", Color(hex: 0x4A5568))
        case .bar: return ("BAR", Color(hex: 0x5B3C88))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(mine ? Color(hex: 0x3B82F6) : .clear).frame(width: 4)
            VStack(spacing: 6) {
                Text("#\(order.number)").font(.system(size: 20, weight: .semibold))
                Text(badge.0).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 3).fill(badge.1))
            }
            .frame(width: 86)
            Rectangle().fill(c.divider).frame(width: 1).padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(order.customerName.isEmpty ? (order.tableName.isEmpty ? order.employeeName : "Table \(order.tableName)") : order.customerName)
                        .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Text((order.status == .open ? order.balanceDue : order.totals.total).display).font(.system(size: 16, weight: .medium).monospacedDigit())
                }
                Text(order.activeLines.map { $0.name.uppercased() }.joined(separator: ", "))
                    .font(.system(size: 14)).lineLimit(1).foregroundStyle(c.text.opacity(0.85))
                HStack(spacing: 6) {
                    Image(systemName: order.status == .voided ? "nosign" : "paperplane").font(.system(size: 12))
                    Text(statusLine).lineLimit(1)
                }
                .font(.system(size: 13)).foregroundStyle(c.textDim)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .foregroundStyle(c.text)
        .frame(minHeight: 88)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? c.selectedRow : c.pane))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? c.text.opacity(0.6) : .clear, lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    var statusLine: String {
        let server = order.employeeName.split(separator: " ").enumerated().map { $0.offset == 0 ? String($0.element) : String($0.element.prefix(1)) }.joined(separator: " ")
        switch order.status {
        case .open: return "Started \(order.createdAt.formatted(date: .omitted, time: .shortened)) • \(server)" + (order.isHeld ? " • Held" : "")
        case .closed: return "Closed \((order.closedAt ?? order.updatedAt).formatted(date: .omitted, time: .shortened)) • \(server)" + (order.refundedTotal.isPositive ? " • Refunded" : "")
        case .voided: return "Voided • \(server)"
        }
    }
}

/// Left pane of All checks: the selected check with Update / Print and Pay (open) or Receipt / Manage (closed).
struct SelectedCheckPane: View {
    @Environment(POSStore.self) private var store
    @Environment(\.pos) private var c
    var order: Order
    var onUpdate: () -> Void
    var onPay: () -> Void
    var onManage: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("#\(order.number)").font(.system(size: 20, weight: .semibold))
                Text("• \(order.diningOption.label)").font(.system(size: 15)).foregroundStyle(c.textDim)
                Spacer()
                Button(action: onManage) {
                    Image(systemName: "ellipsis").rotationEffect(.degrees(90)).frame(width: 40, height: 36)
                        .background(RoundedRectangle(cornerRadius: 6).fill(c.chip))
                }
                .accessibilityIdentifier("checkDetail.more")
            }
            .foregroundStyle(c.text)
            .padding(.horizontal, 14).frame(minHeight: 56)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(order.lines) { l in CheckLineRow(line: l, selected: false) }
                    PaymentTotalsBlock(order: order).padding(14)
                }
            }
            VStack(spacing: 8) {
                if order.status == .open {
                    HStack(spacing: 8) {
                        Button(action: onUpdate) { Label("Update", systemImage: "pencil") }.posKey(.neutral, height: 50)
                            .accessibilityIdentifier("checkDetail.resume")
                        Button { printReceipt() } label: { Label("Print", systemImage: "printer") }.posKey(.neutral, height: 50)
                    }
                    Button(action: onPay) { Text("Pay \(order.balanceDue.display)").monospacedDigit() }
                        .posKey(.primary, height: 50)
                        .accessibilityIdentifier("checkDetail.pay")
                } else {
                    HStack(spacing: 8) {
                        Button(action: onManage) { Label("Receipt", systemImage: "doc.text") }.posKey(.neutral, height: 50)
                        Button(action: onManage) { Label(order.status == .voided ? "Details" : "Refund / Reopen", systemImage: "arrow.uturn.backward") }
                            .posKey(.neutral, height: 50)
                            .accessibilityIdentifier("checkDetail.manage")
                    }
                }
            }
            .padding(14)
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(c.pane))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    func printReceipt() {
        let receipt = ReceiptBuilder.build(order: order, settings: store.settings)
        Task {
            do {
                if let printer = store.printers.first(where: { $0.role == .receipt && $0.isDefault }) ?? store.printers.first(where: { $0.role == .receipt }) {
                    try await PrintService.shared.print(receipt, to: printer)
                    store.setMessage("Check sent to \(printer.name)", .success)
                } else {
                    store.setMessage("No receipt printer set up. Add one in Device setup · Printers.", .info)
                }
            } catch { store.setMessage(error.localizedDescription, .error) }
        }
    }
}
