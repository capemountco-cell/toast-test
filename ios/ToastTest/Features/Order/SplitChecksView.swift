import SwiftUI
import POSCore

/// "Split checks and items": one column per check. Select items in a check,
/// then tap the dashed "New check" column (or another check) to move them.
struct SplitChecksView: View {
    var orderId: String
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pos) private var c

    /// Checks shown as columns: the original plus any created here.
    @State private var checkIds: [String] = []
    @State private var selected: Set<String> = []
    @State private var sourceId: String?
    @State private var error: String?

    private var checks: [Order] { checkIds.compactMap { store.order(id: $0) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let error {
                Text(error).font(.subheadline).foregroundStyle(c.danger)
                    .padding(.vertical, 6).accessibilityIdentifier("split.error")
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(checks) { o in column(o) }
                    newCheckColumn
                }
                .padding(16)
            }
        }
        .background(c.screen.ignoresSafeArea())
        .onAppear { if checkIds.isEmpty { checkIds = [orderId] } }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .posKey(.clear, height: 44).frame(width: 44)
                .accessibilityIdentifier("split.close")
            Text("Split checks and items").font(.title3.bold()).foregroundStyle(c.text)
            Spacer()
            Text(selected.isEmpty ? "Select items to move" : "\(selected.count) selected")
                .foregroundStyle(c.textDim)
            Button("Done") { dismiss() }
                .posKey(.primary, height: 44).frame(width: 120)
                .accessibilityIdentifier("split.done")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(c.pane)
    }

    private func column(_ o: Order) -> some View {
        let canTarget = sourceId != nil && sourceId != o.id && !selected.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Check #\(o.number)").font(.headline).foregroundStyle(c.text)
                Spacer()
                Text(o.totals.total.display).foregroundStyle(c.textDim)
            }
            .padding(12).background(c.paneHeader)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(o.activeLines) { line in
                        let isOn = selected.contains(line.id)
                        Button { toggle(line, in: o) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(isOn ? c.primary : c.textDim)
                                CheckLineRow(line: line, selected: isOn)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("split.line.\(o.number).\(line.name)")
                        Divider().overlay(c.divider)
                    }
                }
            }
            if canTarget {
                Button("Move here") { move(to: o) }
                    .posKey(.outline, height: 44).padding(10)
                    .accessibilityIdentifier("split.moveTo.\(o.number)")
            }
        }
        .frame(width: 300)
        .frame(minHeight: 360, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(c.pane))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var newCheckColumn: some View {
        Button(action: splitToNew) {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.title)
                Text("New check").font(.headline)
                Text(selected.isEmpty ? "Select items first" : "Move \(selected.count) item\(selected.count == 1 ? "" : "s")")
                    .font(.footnote).foregroundStyle(c.textDim)
            }
            .foregroundStyle(c.text)
            .frame(width: 220, height: 360)
            .background(RoundedRectangle(cornerRadius: 12).strokeBorder(c.textDim, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selected.isEmpty)
        .accessibilityIdentifier("split.newCheck")
    }

    private func toggle(_ line: OrderLine, in o: Order) {
        error = nil
        if sourceId != o.id { selected = []; sourceId = o.id }
        if selected.contains(line.id) { selected.remove(line.id) } else { selected.insert(line.id) }
        if selected.isEmpty { sourceId = nil }
    }

    private func splitToNew() {
        guard let sid = sourceId, var source = store.order(id: sid) else { return }
        do {
            let number = store.newOrder(dining: source.diningOption).number
            let created = try OrderEngine.split(lineIds: selected, from: &source, newNumber: number)
            store.save(source)
            store.save(created)
            store.audit(.managerOverride, detail: "Split \(selected.count) item(s) from #\(source.number) to #\(created.number)", orderId: source.id)
            checkIds.append(created.id)
            selected = []; sourceId = nil
        } catch {
            self.error = "Can't split: every check needs at least one item, and paid checks can't be split."
        }
    }

    /// Moves the selected items into another open, unpaid check.
    private func move(to target: Order) {
        guard let sid = sourceId, var source = store.order(id: sid), var dest = store.order(id: target.id) else { return }
        guard source.amountPaid.isZero, dest.amountPaid.isZero, source.status == .open, dest.status == .open else {
            error = "Paid or closed checks can't be changed."; return
        }
        let moving = source.lines.filter { selected.contains($0.id) }
        guard moving.count < source.lines.count else {
            error = "Leave at least one item on check #\(source.number)."; return
        }
        source.lines.removeAll { selected.contains($0.id) }
        dest.lines.append(contentsOf: moving)
        source.version += 1; source.updatedAt = Date()
        dest.version += 1; dest.updatedAt = Date()
        store.save(source)
        store.save(dest)
        selected = []; sourceId = nil
    }
}
