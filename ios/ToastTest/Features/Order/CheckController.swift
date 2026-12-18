import SwiftUI
import POSCore

/// An item being configured in the item-details pane (new item, or a line tapped on the check).
struct ItemDraft: Equatable {
    var item: MenuItem
    var selection: ItemSelection
    /// nil while adding a new item.
    var existingLineId: String?
    /// The modifier group button currently showing its options ("size", a group id, or nil).
    var activeGroupId: String?
    var showIssues = false
}

/// Shared state for the order screen on both layouts (terminal and handheld): the current check,
/// the item being edited, and Toast's Hold / Stay / Send behavior.
@MainActor
@Observable
final class CheckController {
    var order: Order?
    var draft: ItemDraft?
    var paymentOrderId: String?
    /// Dining option applied when the next check is created (Quick Order "Dining option" pill).
    var nextDining: DiningOption = .dineIn
    var approval: ApprovalRequest?

    // MARK: Check lifecycle

    /// Toast starts a check as soon as you ring the first item.
    @discardableResult
    func ensureOrder(_ store: POSStore) -> Order {
        if let order { return order }
        var o = store.newOrder(dining: nextDining)
        if let g = store.guided, g.orderId == o.id {
            for e in g.scenario.startingLines { if let l = try? e.makeLine(in: store.menu) { o.lines.append(l) } }
        }
        store.save(o)
        order = o
        return o
    }

    func open(orderId: String, store: POSStore) {
        guard let o = store.order(id: orderId) else { return }
        draft = nil
        order = o
    }

    /// Leaves the check (it stays open in All checks) and starts fresh.
    func leave() {
        draft = nil
        order = nil
        nextDining = .dineIn
    }

    func reload(_ store: POSStore) {
        if let id = order?.id { order = store.order(id: id) }
        if order?.status != .open { leave() }
    }

    /// Applies an engine mutation, persists the check, and surfaces errors.
    func mutate(_ store: POSStore, _ change: (inout Order) throws -> Void) {
        var o = ensureOrder(store)
        do {
            try change(&o)
            order = o
            store.save(o)
        } catch {
            Haptics.error()
            store.setMessage(error.localizedDescription, .error)
        }
    }

    // MARK: Ringing items

    func tap(item: MenuItem, store: POSStore) {
        guard item.isAvailable else { store.setMessage("\(item.name) is 86'd (out of stock).", .error); return }
        let menu = store.menu
        let needsChoices = menu.resolvedSizes(for: item) != nil || !menu.modifierGroups(for: item).isEmpty
        if needsChoices {
            var d = ItemDraft(item: item, selection: ModifierEngine.defaultSelection(for: item, in: menu))
            d.activeGroupId = firstGroupId(for: d, menu: menu)
            draft = d
        } else {
            draft = nil
            mutate(store) { o in
                let line = try ModifierEngine.buildLine(item: item, selection: ItemSelection(menuItemId: item.id), in: menu)
                if let i = o.lines.lastIndex(where: { !$0.isSent && !$0.isVoided && $0.discount == nil && $0.configurationKey == line.configurationKey }) {
                    try OrderEngine.setQuantity(o.lines[i].quantity + 1, lineId: o.lines[i].id, in: &o)
                } else {
                    try OrderEngine.add(line, to: &o)
                }
            }
        }
    }

    /// Selecting a line on the check opens it in the item-details pane.
    func select(line: OrderLine, store: POSStore) {
        if draft?.existingLineId == line.id { draft = nil; return }
        if let item = store.menu.item(line.menuItemId) {
            var d = ItemDraft(item: item, selection: line.selection, existingLineId: line.id)
            d.activeGroupId = firstGroupId(for: d, menu: store.menu)
            draft = d
        } else {
            // Open items (not on the menu) can still be repeated / removed.
            let stub = MenuItem(id: line.menuItemId, categoryId: "", name: line.name, basePrice: line.basePrice)
            draft = ItemDraft(item: stub, selection: line.selection, existingLineId: line.id)
        }
    }

    func groupButtons(for d: ItemDraft, menu: MenuConfig) -> [(id: String, name: String, required: Bool, depth: Int)] {
        var out: [(id: String, name: String, required: Bool, depth: Int)] = []
        if menu.resolvedSizes(for: d.item) != nil { out.append((id: "size", name: "Size", required: true, depth: 0)) }
        for (g, depth) in ModifierEngine.activeGroups(for: d.item, selection: d.selection, in: menu) {
            out.append((id: g.id, name: g.name, required: g.isRequired, depth: depth))
        }
        return out
    }

    func firstGroupId(for d: ItemDraft, menu: MenuConfig) -> String? {
        let issues = Set(ModifierEngine.validate(item: d.item, selection: d.selection, in: menu).map(\.groupId))
        let buttons = groupButtons(for: d, menu: menu)
        return buttons.first(where: { issues.contains($0.id) })?.id ?? buttons.first?.id
    }

    func choose(option: ModifierOption, group: ModifierGroup, store: POSStore) {
        guard var d = draft else { return }
        let menu = store.menu
        let wasValid = ModifierEngine.validate(item: d.item, selection: d.selection, in: menu).isEmpty
        ModifierEngine.toggle(option: option, in: group, selection: &d.selection, item: d.item, menu: menu)
        let issues = ModifierEngine.validate(item: d.item, selection: d.selection, in: menu)
        if store.guided != nil && wasValid && !issues.isEmpty { store.guided?.incorrectTaps += 1 }
        // Like Toast, a single-choice required group advances to the next group that still needs a choice.
        if group.isSingleSelect, d.selection.choices[group.id] != nil, let next = issues.first?.groupId {
            d.activeGroupId = next
        }
        draft = d
        liveUpdateExistingLine(store)
    }

    func choose(sizeId: String, store: POSStore) {
        guard var d = draft else { return }
        d.selection.sizeId = sizeId
        let issues = ModifierEngine.validate(item: d.item, selection: d.selection, in: store.menu)
        if let next = issues.first?.groupId { d.activeGroupId = next }
        else if let firstGroup = groupButtons(for: d, menu: store.menu).first(where: { $0.id != "size" }) { d.activeGroupId = firstGroup.id }
        draft = d
        liveUpdateExistingLine(store)
    }

    func setDraftQuantity(_ q: Int, store: POSStore) {
        guard var d = draft, q >= 1 else { return }
        d.selection.quantity = q
        draft = d
        if let id = d.existingLineId {
            mutate(store) { try OrderEngine.setQuantity(q, lineId: id, in: &$0) }
        }
    }

    /// Edits to an unsent line on the check apply immediately (the check updates as you tap).
    private func liveUpdateExistingLine(_ store: POSStore) {
        guard let d = draft, let id = d.existingLineId,
              order?.lines.first(where: { $0.id == id })?.isSent == false,
              let line = try? ModifierEngine.buildLine(item: d.item, selection: d.selection, in: store.menu, existingId: id) else { return }
        mutate(store) { try OrderEngine.replace(lineId: id, with: line, in: &$0) }
    }

    /// "Done": validates required modifiers, then adds or updates the line.
    @discardableResult
    func commitDraft(_ store: POSStore) -> Bool {
        guard var d = draft else { return true }
        let menu = store.menu
        if let id = d.existingLineId, let line = order?.lines.first(where: { $0.id == id }), line.isSent || store.menu.item(line.menuItemId) == nil {
            draft = nil
            return true
        }
        let issues = ModifierEngine.validate(item: d.item, selection: d.selection, in: menu)
        if let first = issues.first {
            Haptics.error()
            d.showIssues = true
            d.activeGroupId = first.groupId
            draft = d
            if store.guided != nil { store.guided?.incorrectTaps += 1 }
            store.setMessage("Required: \(first.message.replacingOccurrences(of: "Choose ", with: ""))", .error)
            return false
        }
        do {
            let line = try ModifierEngine.buildLine(item: d.item, selection: d.selection, in: menu, existingId: d.existingLineId)
            if let id = d.existingLineId {
                mutate(store) { try OrderEngine.replace(lineId: id, with: line, in: &$0) }
            } else {
                mutate(store) { try OrderEngine.add(line, to: &$0) }
            }
            Haptics.success()
            draft = nil
            return true
        } catch {
            store.setMessage(error.localizedDescription, .error)
            return false
        }
    }

    func repeatDraft(_ store: POSStore) {
        guard let d = draft else { return }
        if let id = d.existingLineId {
            mutate(store) { _ = try OrderEngine.duplicate(lineId: id, in: &$0) }
        } else if commitDraft(store) {
            // Ring the same item again with the same choices.
            var again = d
            again.showIssues = false
            draft = again
            _ = commitDraft(store)
        }
    }

    /// Remove (unsent) or Void (sent, needs a reason and possibly a manager).
    func removeDraft(_ store: POSStore, voidReason: String? = nil) {
        guard let d = draft else { return }
        guard let id = d.existingLineId, let line = order?.lines.first(where: { $0.id == id }) else { draft = nil; return }
        if line.isSent {
            guard let reason = voidReason, let o = order else { return }
            let perform: (String) -> Void = { [weak self] approver in
                guard let self else { return }
                self.mutate(store) { try OrderEngine.voidLine(lineId: id, reason: reason, in: &$0) }
                store.audit(.lineVoid, detail: "Voided \(line.name) on #\(o.number): \(reason)", orderId: o.id, amount: line.netTotal, approver: approver)
                self.draft = nil
            }
            if let req = store.authorize(.void, reason: "Void \(line.name)", perform: perform) { approval = req }
        } else {
            mutate(store) { try OrderEngine.remove(lineId: id, in: &$0) }
            draft = nil
        }
    }

    // MARK: Hold / Stay / Send

    func send(_ store: POSStore, stay: Bool) {
        if draft != nil, !commitDraft(store) { return }
        guard let o = order else { return }
        guard o.hasUnsentItems else { store.setMessage("Nothing new to send.", .info); return }
        var sentLines: [OrderLine] = []
        mutate(store) { sentLines = try OrderEngine.send(&$0) }
        guard let updated = order, !sentLines.isEmpty else { return }
        Haptics.success()
        store.setMessage("Sent \(sentLines.count) item\(sentLines.count == 1 ? "" : "s")", .success)
        if let kitchen = store.printers.first(where: { $0.role == .kitchen && $0.isDefault }) {
            let chit = ReceiptBuilder.kitchenTicket(order: updated, lines: sentLines, station: "KITCHEN", settings: store.settings)
            Task {
                do { try await PrintService.shared.print(chit, to: kitchen) }
                catch { store.setMessage("Kitchen print failed: \(error.localizedDescription)", .error) }
            }
        }
        if !stay { leave() }
    }

    func hold(_ store: POSStore) {
        if draft != nil, !commitDraft(store) { return }
        guard let o = order else { return }
        mutate(store) { try OrderEngine.hold(&$0) }
        store.setMessage("Check #\(o.number) held", .info)
        leave()
    }

    func pay(_ store: POSStore) {
        if draft != nil, !commitDraft(store) { return }
        guard let o = order, !o.activeLines.isEmpty else { store.setMessage("Add items before paying.", .error); return }
        paymentOrderId = o.id
    }

    /// Fast $$: exact cash for the whole balance, then the receipt screen.
    func fastCash(_ store: POSStore) {
        if draft != nil, !commitDraft(store) { return }
        guard var o = order, o.balanceDue.isPositive else { return }
        do {
            let due = o.balanceDue
            let p = try OrderEngine.payCash(tendered: due, on: &o)
            store.recordCashMovement(kind: .cashSale, amount: p.amount, orderId: o.id)
            store.save(o)
            order = o
            paymentOrderId = o.id
        } catch {
            store.setMessage(error.localizedDescription, .error)
        }
    }

    func addOpenItem(name: String, price: Money, store: POSStore) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !price.isNegative else { return }
        let line = OrderLine(menuItemId: "open-item", name: trimmed, basePrice: price, selection: ItemSelection(menuItemId: "open-item"))
        mutate(store) { try OrderEngine.add(line, to: &$0) }
    }
}
