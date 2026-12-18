import XCTest
@testable import POSCore

/// Shared helpers for ringing in demo items.
enum Fixture {
    static let menu = DemoData.menu
    static let manager = DemoData.employees()[0]
    static let cashier = DemoData.employees()[1]

    static func order(tax: Int = 8250, inclusive: Bool = false) -> Order {
        Order(number: 1, diningOption: .takeOut, employeeId: cashier.id, employeeName: cashier.name,
              taxRate: Rate(thousandthsOfPercent: tax), taxInclusive: inclusive)
    }

    static func line(_ itemId: String, size: String? = nil, toggles: [String] = [], qty: Int = 1, in menu: MenuConfig = menu) throws -> OrderLine {
        let item = try XCTUnwrap(menu.item(itemId))
        var sel = ModifierEngine.defaultSelection(for: item, in: menu)
        if let size { sel.sizeId = size }
        for oid in toggles {
            let groups = ModifierEngine.activeGroups(for: item, selection: sel, in: menu)
            let pair = try XCTUnwrap(groups.first { $0.group.options.contains { $0.id == oid } }, "option \(oid)")
            let o = pair.group.options.first { $0.id == oid }!
            ModifierEngine.toggle(option: o, in: pair.group, selection: &sel, item: item, menu: menu)
        }
        sel.quantity = qty
        return try ModifierEngine.buildLine(item: item, selection: sel, in: menu)
    }
}

final class MoneyTests: XCTestCase {
    func testParsingAndFormatting() {
        XCTAssertEqual(Money(parsing: "5.75")?.cents, 575)
        XCTAssertEqual(Money(parsing: "$1,234.5")?.cents, 123_450)
        XCTAssertEqual(Money(parsing: ".05")?.cents, 5)
        XCTAssertEqual(Money(parsing: "-2")?.cents, -200)
        XCTAssertNil(Money(parsing: "1.234"))
        XCTAssertNil(Money(parsing: "abc"))
        XCTAssertEqual(Money(cents: 123_456_7).formatted(), "$12,345.67")
        XCTAssertEqual(Money(cents: -5).formatted(), "-$0.05")
        XCTAssertEqual(Money(cents: 1005).decimalString, "10.05")
    }

    func testRatesRoundHalfUpWithoutFloats() {
        XCTAssertEqual(Rate(parsing: "8.875")?.thousandthsOfPercent, 8875)
        XCTAssertEqual(Rate(parsing: "7%")?.thousandthsOfPercent, 7000)
        XCTAssertEqual(Rate(thousandthsOfPercent: 8875).displayString, "8.875%")
        // 1000 * 8.25% = 82.5 -> 83
        XCTAssertEqual(Money(cents: 1000).applying(rate: Rate(thousandthsOfPercent: 8250)).cents, 83)
        XCTAssertEqual(Money(cents: 1).applying(rate: .percent(50)).cents, 1)
        // Classic float trap: 0.1 + 0.2
        XCTAssertEqual((Money(parsing: "0.10")! + Money(parsing: "0.20")!).cents, 30)
    }

    func testOperationIdSurvivesMillisecondRoundTrip() {
        for ms: Int64 in [1_797_545_681_484, 1_700_000_000_001, 1_765_432_109_999] {
            let precise = Date(timeIntervalSince1970: TimeInterval(ms) / 1000 + 0.000_4)
            let local = SyncRecord(entity: .order, recordId: "o1", version: 3, updatedAt: precise, deviceId: "A", payload: Data())
            let back = SyncRecord(entity: .order, recordId: "o1", version: 3,
                                  updatedAt: Date(timeIntervalSince1970: TimeInterval(local.updatedAtMilliseconds) / 1000), deviceId: "A", payload: Data())
            XCTAssertEqual(back.updatedAtMilliseconds, local.updatedAtMilliseconds)
            XCTAssertEqual(back.operationId, local.operationId)
        }
    }

    func testPlatformSHA256MatchesPortable() {
        for input in ["", "abc", "salt:1234", String(repeating: "x", count: 200)] {
            let bytes = Array(input.utf8)
            XCTAssertEqual(TTSHA256.hash(bytes), TTSHA256.portableHash(bytes), input)
        }
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(TTSHA256.hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(TTSHA256.hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

final class PricingTests: XCTestCase {
    func testBasePriceAndQuantity() throws {
        var o = Fixture.order(tax: 0)
        try OrderEngine.add(Fixture.line("item.croissant", qty: 3), to: &o)
        XCTAssertEqual(o.totals.subtotal.cents, 3 * 375)
        try OrderEngine.setQuantity(2, lineId: o.lines[0].id, in: &o)
        XCTAssertEqual(o.totals.subtotal.cents, 750)
        XCTAssertThrowsError(try OrderEngine.setQuantity(0, lineId: o.lines[0].id, in: &o))
    }

    func testSpecExampleIcedVanillaLatte() throws {
        let l = try Fixture.line("item.icedvanillalatte", size: "size.iced.16", toggles: ["mod.milk.oat", "mod.shots.extra"])
        XCTAssertEqual(l.basePrice.cents, 500)
        XCTAssertEqual(l.size?.upcharge.cents, 75)
        XCTAssertEqual(l.size?.name, "16 oz")
        XCTAssertEqual(l.modifiers.first { $0.optionId == "mod.milk.oat" }?.price.cents, 75)
        XCTAssertEqual(l.modifiers.first { $0.optionId == "mod.shots.extra" }?.price.cents, 100)
        XCTAssertEqual(l.unitPrice.cents, 750)
    }

    func testSizeUpchargeTable() throws {
        let expected = ["size.iced.12": 500, "size.iced.16": 575, "size.iced.20": 650, "size.iced.24": 725]
        for (size, cents) in expected {
            let l = try Fixture.line("item.icedvanillalatte", size: size)
            XCTAssertEqual(l.unitPrice.cents, cents, size)
        }
    }

    func testUpchargeMultipliedByQuantity() throws {
        let l = try Fixture.line("item.icedvanillalatte", size: "size.iced.24", qty: 3)
        XCTAssertEqual(l.grossTotal.cents, 3 * 725)
    }

    func testChangingSizeDoesNotDuplicateUpcharge() throws {
        var o = Fixture.order(tax: 0)
        let first = try Fixture.line("item.icedvanillalatte", size: "size.iced.24")
        try OrderEngine.add(first, to: &o)
        // Edit: 24 oz -> 16 oz -> 20 oz on the same line.
        for size in ["size.iced.16", "size.iced.20"] {
            var sel = o.lines[0].selection
            sel.sizeId = size
            let rebuilt = try ModifierEngine.buildLine(item: Fixture.menu.item("item.icedvanillalatte")!, selection: sel, in: Fixture.menu)
            try OrderEngine.replace(lineId: first.id, with: rebuilt, in: &o)
        }
        XCTAssertEqual(o.lines.count, 1)
        XCTAssertEqual(o.lines[0].id, first.id)
        XCTAssertEqual(o.totals.subtotal.cents, 650)
    }

    func testPerOunceRuleAndItemOverride() throws {
        let menu = Fixture.menu
        let rs = try XCTUnwrap(menu.resolvedSizes(for: menu.item("item.lemonade")!))
        XCTAssertEqual(rs.sizes.map(\.upcharge.cents), [0, 96, 168])
        let pinot = try XCTUnwrap(menu.resolvedSizes(for: menu.item("item.pinot")!))
        XCTAssertEqual(pinot.sizes.last?.upcharge.cents, 3600)
        let red = try XCTUnwrap(menu.resolvedSizes(for: menu.item("item.housered")!))
        XCTAssertEqual(red.sizes.last?.upcharge.cents, 2800)
    }

    func testTemplatePrecedence() throws {
        var menu = Fixture.menu
        // Item template beats category
        XCTAssertEqual(menu.sizeTemplate(for: menu.item("item.icedcaramelmacchiato")!)?.id, "size.iced")
        XCTAssertEqual(menu.sizeTemplate(for: menu.item("item.mocha")!)?.id, "size.hot")
        // Category with no template falls to global; usesSizes=false suppresses
        XCTAssertNil(menu.sizeTemplate(for: menu.item("item.negroni")!))
        menu.sizeTemplates[0].isGlobal = true
        XCTAssertEqual(menu.sizeTemplate(for: menu.item("item.negroni")!)?.id, "size.hot")
        var noSizes = menu.item("item.negroni")!
        noSizes.usesSizes = false
        XCTAssertNil(menu.sizeTemplate(for: noSizes))
        // Default size override
        var latte = menu.item("item.latte")!
        latte.defaultSizeIdOverride = "size.hot.20"
        XCTAssertEqual(menu.resolvedSizes(for: latte)?.defaultSizeId, "size.hot.20")
    }

    func testTaxExclusiveAndInclusive() throws {
        var o = Fixture.order(tax: 8250)
        try OrderEngine.add(Fixture.line("item.turkeyclub"), to: &o) // 11.50
        XCTAssertEqual(o.totals.tax.cents, 95) // 0.94875 -> 0.95
        XCTAssertEqual(o.totals.total.cents, 1245)
        var inc = Fixture.order(tax: 10000, inclusive: true)
        try OrderEngine.add(Fixture.line("item.turkeyclub"), to: &inc)
        XCTAssertEqual(inc.totals.total.cents, 1150)
        XCTAssertEqual(inc.totals.tax.cents, 105) // 1150 * 10/110 = 104.5 -> 105
    }

    func testNonTaxableItems() throws {
        var o = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.beans"), to: &o)
        XCTAssertEqual(o.totals.tax, .zero)
        XCTAssertEqual(o.totals.total.cents, 1600)
    }

    func testDiscounts() throws {
        var o = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.latte", size: "size.hot.12"), to: &o) // 5.50
        try OrderEngine.add(Fixture.line("item.turkeyclub"), to: &o) // 11.50
        try OrderEngine.applyLineDiscount(Discount(name: "Comp", kind: .amount(Money(cents: 100))), lineId: o.lines[0].id, in: &o)
        try OrderEngine.applyOrderDiscount(Discount(name: "Staff", kind: .percent(.percent(50))), to: &o)
        let t = o.totals
        XCTAssertEqual(t.subtotal.cents, 1700)
        XCTAssertEqual(t.itemDiscounts.cents, 100)
        XCTAssertEqual(t.orderDiscounts.cents, 800)
        XCTAssertEqual(t.tax.cents, 80)
        XCTAssertEqual(t.total.cents, 880)
        // Amount discounts never exceed the base
        XCTAssertEqual(Discount(name: "x", kind: .amount(Money(cents: 99999))).amount(on: Money(cents: 500)).cents, 500)
    }

    func testDistinctModifierLinesStayDistinct() throws {
        let a = try Fixture.line("item.latte", toggles: ["mod.milk.oat"])
        let b = try Fixture.line("item.latte", toggles: ["mod.milk.almond"])
        XCTAssertNotEqual(a.configurationKey, b.configurationKey)
    }

    func testHistoricalPricePreservation() throws {
        var menu = Fixture.menu
        var o = Fixture.order(tax: 0)
        try OrderEngine.add(Fixture.line("item.icedvanillalatte", size: "size.iced.16", in: menu), to: &o)
        let before = o.totals.total
        menu.items[menu.items.firstIndex { $0.id == "item.icedvanillalatte" }!].basePrice = Money(cents: 900)
        menu.sizeTemplates[1].sizes[1].upcharge = Money(cents: 300)
        XCTAssertEqual(o.totals.total, before)
        let fresh = try Fixture.line("item.icedvanillalatte", size: "size.iced.16", in: menu)
        XCTAssertEqual(fresh.unitPrice.cents, 1200)
        let audit = AuditDiff.priceChanges(from: Fixture.menu, to: menu, actor: "Alex")
        XCTAssertEqual(audit.count, 2)
    }

    func testEvenSplitAddsUp() {
        let parts = PricingEngine.evenSplit(Money(cents: 1001), ways: 3)
        XCTAssertEqual(parts.map(\.cents), [334, 334, 333])
        XCTAssertEqual(parts.sum().cents, 1001)
    }
}

final class ModifierTests: XCTestCase {
    func testRequiredGroupsAndDefaults() throws {
        let menu = Fixture.menu
        let item = menu.item("item.hottea")!
        var sel = ModifierEngine.defaultSelection(for: item, in: menu)
        XCTAssertFalse(ModifierEngine.validate(item: item, selection: sel, in: menu).isEmpty, "tea choice required")
        XCTAssertThrowsError(try ModifierEngine.buildLine(item: item, selection: sel, in: menu))
        let g = menu.group("mod.teatype")!
        ModifierEngine.toggle(option: g.options[1], in: g, selection: &sel, item: item, menu: menu)
        XCTAssertTrue(ModifierEngine.validate(item: item, selection: sel, in: menu).isEmpty)
        // Default milk is pre-selected
        let latte = ModifierEngine.defaultSelection(for: menu.item("item.latte")!, in: menu)
        XCTAssertEqual(latte.choices["mod.milk"], ["mod.milk.whole"])
        XCTAssertEqual(latte.sizeId, "size.hot.12")
    }

    func testSingleSelectReplacesAndMaxRolls() throws {
        let menu = Fixture.menu
        let item = menu.item("item.latte")!
        var sel = ModifierEngine.defaultSelection(for: item, in: menu)
        let milk = menu.group("mod.milk")!
        ModifierEngine.toggle(option: milk.options[3], in: milk, selection: &sel, item: item, menu: menu)
        XCTAssertEqual(sel.choices["mod.milk"], ["mod.milk.oat"])
        let syrup = menu.group("mod.syrup")!
        for o in syrup.options.prefix(4) { ModifierEngine.toggle(option: o, in: syrup, selection: &sel, item: item, menu: menu) }
        XCTAssertEqual(sel.choices["mod.syrup"]?.count, 3)
        XCTAssertEqual(sel.choices["mod.syrup"]?.first, "mod.syrup.caramel")
    }

    func testNestedGroupsAppearAndPrune() throws {
        let menu = Fixture.menu
        let item = menu.item("item.coldbrew")!
        var sel = ModifierEngine.defaultSelection(for: item, in: menu)
        XCTAssertFalse(ModifierEngine.activeGroups(for: item, selection: sel, in: menu).contains { $0.group.id == "mod.foamflavor" })
        let top = menu.group("mod.top")!
        let foam = top.options.first { $0.id == "mod.top.coldfoam" }!
        ModifierEngine.toggle(option: foam, in: top, selection: &sel, item: item, menu: menu)
        let active = ModifierEngine.activeGroups(for: item, selection: sel, in: menu)
        XCTAssertEqual(active.first { $0.group.id == "mod.foamflavor" }?.depth, 1)
        sel.choices["mod.foamflavor"] = ["mod.foam.saltedcaramel"]
        let line = try ModifierEngine.buildLine(item: item, selection: sel, in: menu)
        XCTAssertEqual(line.modifiersTotal.cents, 150)
        ModifierEngine.toggle(option: foam, in: top, selection: &sel, item: item, menu: menu)
        XCTAssertNil(sel.choices["mod.foamflavor"])
    }

    func testSubstitutionAndRemovalLabels() throws {
        let l = try Fixture.line("item.turkeyclub", toggles: ["mod.remove.onion", "mod.side.fruit"])
        let names = l.modifiers.map(\.displayName)
        XCTAssertTrue(names.contains("NO Onion"))
        XCTAssertTrue(names.contains("SUB Fruit Cup for Chips"))
    }

    func testDemoMenuIsValid() {
        XCTAssertEqual(Fixture.menu.validationIssues(), [])
        XCTAssertEqual(Fixture.menu.topLevelCategories.map(\.name),
                       ["Coffee & Tea", "Bar", "Food", "Add-ons"])
        XCTAssertEqual(Fixture.menu.subcategories(of: "menu.coffee").map(\.name),
                       ["Espresso", "Coffee", "Iced Coffee", "Specialty Coffee", "Matcha", "Tea", "Refreshers"])
        XCTAssertEqual(Fixture.menu.subcategories(of: "menu.bar").count, 3)
        XCTAssertEqual(Fixture.menu.subcategories(of: "cat.food").count, 3)
    }
}

final class PaymentTests: XCTestCase {
    func makeOrder() throws -> Order {
        var o = Fixture.order(tax: 0)
        try OrderEngine.add(Fixture.line("item.icedvanillalatte", size: "size.iced.16", toggles: ["mod.milk.oat", "mod.shots.extra"]), to: &o)
        return o // $7.50
    }

    func testCashTenderAndChange() throws {
        var o = try makeOrder()
        let p = try OrderEngine.payCash(tendered: Money(dollars: 20), on: &o)
        XCTAssertEqual(p.amount.cents, 750)
        XCTAssertEqual(p.change.cents, 1250)
        XCTAssertTrue(OrderEngine.canClose(o))
        try OrderEngine.close(&o)
        XCTAssertEqual(o.status, .closed)
        XCTAssertNotNil(o.closedAt)
    }

    func testInsufficientTenderKeepsCheckOpen() throws {
        var o = try makeOrder()
        try OrderEngine.payCash(tendered: Money(dollars: 5), on: &o)
        XCTAssertEqual(o.balanceDue.cents, 250)
        XCTAssertFalse(OrderEngine.canClose(o))
        XCTAssertThrowsError(try OrderEngine.close(&o)) { XCTAssertEqual($0 as? POSError, .balanceRemaining(Money(cents: 250))) }
        // Another payment completes the remaining balance.
        let card = PaymentSimulator.authorize(method: .credit, amount: o.balanceDue, tip: Money(cents: 100), scenario: .alwaysApprove)
        try OrderEngine.record(card, on: &o)
        try OrderEngine.close(&o)
        XCTAssertEqual(o.tipTotal.cents, 100)
    }

    func testCashPortionForSplit() throws {
        var o = try makeOrder() // 7.50
        let half = PricingEngine.evenSplit(o.balanceDue, ways: 2)[0] // 3.75
        let p = try OrderEngine.payCash(tendered: Money(dollars: 5), portion: half, on: &o)
        XCTAssertEqual(p.amount.cents, 375)
        XCTAssertEqual(p.change.cents, 125)
        XCTAssertEqual(o.balanceDue.cents, 375)
    }

    func testQuickTenders() {
        XCTAssertEqual(CashMath.quickTenders(for: Money(cents: 750)).map(\.cents), [750, 800, 1000, 2000, 5000, 10000])
        XCTAssertEqual(CashMath.quickTenders(for: Money(cents: 2000)).map(\.cents), [2000, 5000, 10000])
        XCTAssertEqual(CashMath.changeBreakdown(Money(cents: 1266)).map { $0.1 }, [1, 2, 2, 1, 1, 1])
    }

    func testDeclinedCardDoesNotPay() throws {
        var o = try makeOrder()
        for scenario in [PaymentScenario.alwaysDecline, .insufficientFunds, .customerCancels] {
            let p = PaymentSimulator.authorize(method: .debit, amount: o.balanceDue, tip: .zero, scenario: scenario)
            XCTAssertNotEqual(p.status, .approved)
            try OrderEngine.record(p, on: &o)
        }
        XCTAssertEqual(o.balanceDue.cents, 750)
        XCTAssertEqual(PaymentSimulator.authorize(method: .credit, amount: Money(cents: 1), tip: .zero, scenario: .random, roll: 85).status, .declined)
    }

    func testSplitPaymentsAndOverpaymentGuard() throws {
        var o = try makeOrder()
        let shares = PricingEngine.evenSplit(o.balanceDue, ways: 2)
        try OrderEngine.record(PaymentSimulator.authorize(method: .credit, amount: shares[0], tip: .zero, scenario: .alwaysApprove), on: &o)
        XCTAssertThrowsError(try OrderEngine.record(Payment(method: .giftCard, amount: Money(dollars: 100)), on: &o))
        try OrderEngine.record(PaymentSimulator.authorize(method: .giftCard, amount: shares[1], tip: .zero, scenario: .alwaysApprove), on: &o)
        try OrderEngine.close(&o)
        XCTAssertEqual(o.paymentMethodsSummary, "Credit, Gift Card")
    }

    func testSplitCheck() throws {
        var o = Fixture.order(tax: 0)
        try OrderEngine.add(Fixture.line("item.latte"), to: &o)
        try OrderEngine.add(Fixture.line("item.muffin"), to: &o)
        let new = try OrderEngine.split(lineIds: [o.lines[1].id], from: &o, newNumber: 2)
        XCTAssertEqual(o.lines.count, 1)
        XCTAssertEqual(new.lines.first?.name, "Blueberry Muffin")
        XCTAssertEqual(new.splitFromOrderId, o.id)
    }

    func testSendHoldVoidLineAndRemove() throws {
        var o = Fixture.order(tax: 0)
        try OrderEngine.add(Fixture.line("item.latte"), to: &o)
        try OrderEngine.add(Fixture.line("item.muffin"), to: &o)
        try OrderEngine.hold(&o)
        XCTAssertTrue(o.isHeld)
        let sent = try OrderEngine.send(&o)
        XCTAssertEqual(sent.count, 2)
        XCTAssertFalse(o.isHeld)
        XCTAssertThrowsError(try OrderEngine.remove(lineId: o.lines[0].id, in: &o))
        try OrderEngine.voidLine(lineId: o.lines[0].id, reason: "Customer changed mind", in: &o)
        XCTAssertEqual(o.totals.subtotal.cents, 350)
        let dup = try OrderEngine.duplicate(lineId: o.lines[1].id, in: &o)
        XCTAssertNil(dup.sentAt)
        try OrderEngine.remove(lineId: dup.id, in: &o)
        XCTAssertEqual(o.activeLines.count, 1)
    }

    func testVoidAndRefunds() throws {
        var o = try makeOrder()
        try OrderEngine.payCash(tendered: Money(dollars: 10), on: &o)
        try OrderEngine.close(&o)
        XCTAssertThrowsError(try OrderEngine.refund(amount: Money(dollars: 8), reason: "x", by: "Alex", on: &o))
        try OrderEngine.refund(amount: Money(cents: 250), reason: "Wrong milk", by: "Alex", on: &o)
        XCTAssertTrue(o.isPartiallyRefunded)
        XCTAssertEqual(o.displayStatus, "Partially Refunded")
        try OrderEngine.refund(amount: Money(cents: 500), reason: "Rest", by: "Alex", on: &o)
        XCTAssertTrue(o.isFullyRefunded)
        XCTAssertThrowsError(try OrderEngine.void(&o, reason: "x", by: "Alex"), "refunded checks cannot be voided")

        var v = try makeOrder()
        try OrderEngine.void(&v, reason: "Test", by: "Alex")
        XCTAssertEqual(v.status, .voided)
        XCTAssertThrowsError(try OrderEngine.add(Fixture.line("item.muffin"), to: &v))
    }

    func testLineRefundValueIncludesTax() throws {
        var o = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.muffin"), to: &o) // 3.50
        try OrderEngine.add(Fixture.line("item.cookie"), to: &o) // 2.75
        XCTAssertEqual(OrderEngine.refundValue(forLines: [o.lines[0].id], in: o).cents, 385)
    }

    func testReopenClosedCheck() throws {
        var o = try makeOrder()
        try OrderEngine.payCash(tendered: Money(dollars: 10), on: &o)
        try OrderEngine.close(&o)
        try OrderEngine.reopen(&o)
        XCTAssertEqual(o.status, .open)
        XCTAssertEqual(o.amountPaid.cents, 750)
    }
}

final class DrawerAndReportTests: XCTestCase {
    func testDrawerReconciliation() throws {
        var s = DrawerShift(openedBy: "Alex", openingBalance: Money(dollars: 200))
        try s.record(DrawerEvent(kind: .cashSale, amount: Money(cents: 1250), employeeName: "Jordan"))
        try s.record(DrawerEvent(kind: .paidIn, amount: Money(dollars: 20), employeeName: "Alex"))
        try s.record(DrawerEvent(kind: .paidOut, amount: Money(dollars: 15), note: "Ice", employeeName: "Alex"))
        try s.record(DrawerEvent(kind: .cashRefund, amount: Money(cents: 250), employeeName: "Alex"))
        try s.record(DrawerEvent(kind: .cashTip, amount: Money(dollars: 3), employeeName: "Jordan"))
        XCTAssertEqual(s.expectedBalance.cents, 20000 + 1250 + 2000 - 1500 - 250)
        XCTAssertThrowsError(try s.record(DrawerEvent(kind: .paidIn, amount: Money(cents: -1), employeeName: "x")))
        try s.close(counted: Money(cents: 21400), by: "Alex")
        XCTAssertEqual(s.discrepancy?.cents, -100)
        XCTAssertThrowsError(try s.record(DrawerEvent(kind: .cashSale, amount: Money(cents: 1), employeeName: "x")))
    }

    func testEndOfDayReport() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var a = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.turkeyclub"), to: &a) // 11.50 + 1.15
        try OrderEngine.payCash(tendered: Money(dollars: 20), on: &a)
        try OrderEngine.close(&a, at: start.addingTimeInterval(60))
        var b = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.muffin"), to: &b) // 3.50 + .35
        try OrderEngine.record(Payment(method: .credit, amount: Money(cents: 385), tip: Money(cents: 100)), on: &b)
        try OrderEngine.close(&b, at: start.addingTimeInterval(120))
        try OrderEngine.refund(amount: Money(cents: 100), reason: "x", by: "Alex", on: &b)
        var c = Fixture.order(tax: 10000)
        try OrderEngine.add(Fixture.line("item.cookie"), to: &c)
        try OrderEngine.void(&c, reason: "x", by: "Alex", at: start.addingTimeInterval(30))
        var shift = DrawerShift(openedBy: "Alex", openingBalance: Money(dollars: 100), openedAt: start)
        try shift.record(DrawerEvent(kind: .cashSale, amount: Money(cents: 1265), employeeName: "J"))
        try shift.close(counted: Money(cents: 11265), by: "Alex", at: start.addingTimeInterval(3600))

        let r = ReportBuilder.endOfDay(orders: [a, b, c], shifts: [shift], from: start, to: start.addingTimeInterval(86400))
        XCTAssertEqual(r.grossSales.cents, 1500)
        XCTAssertEqual(r.tax.cents, 150)
        XCTAssertEqual(r.tips.cents, 100)
        XCTAssertEqual(r.refunds.cents, 100)
        XCTAssertEqual(r.netSales.cents, 1400)
        XCTAssertEqual(r.cashSales.cents, 1265)
        XCTAssertEqual(r.cardSales.cents, 385)
        XCTAssertEqual(r.transactionCount, 2)
        XCTAssertEqual(r.averageOrderValue.cents, 750)
        XCTAssertEqual(r.voidsCount, 1)
        XCTAssertEqual(r.expectedClosing.cents, 11265)
        XCTAssertEqual(r.discrepancy, .zero)
    }
}

final class ReceiptTests: XCTestCase {
    func testReceiptContainsRequiredFields() throws {
        var o = Fixture.order(tax: 8250)
        o.customerName = "Maya"
        try OrderEngine.add(Fixture.line("item.icedvanillalatte", size: "size.iced.16", toggles: ["mod.milk.oat", "mod.shots.extra"]), to: &o)
        try OrderEngine.applyOrderDiscount(Discount(name: "Happy Hour", kind: .percent(.percent(10))), to: &o)
        try OrderEngine.payCash(tendered: Money(dollars: 20), tip: Money(cents: 100), on: &o)
        try OrderEngine.close(&o)
        let settings = BusinessSettings(name: "Corner Café", receiptFooter: "See you soon")
        let text = ReceiptTextRenderer.render(ReceiptBuilder.build(order: o, settings: settings), columns: 48)
        for needle in ["TRAINING RECEIPT", "Corner Café", "Order #1", "Take Out", "Jordan Cashier", "Iced Vanilla Latte", "$5.00",
                       "Size upgrade: 16 oz", "+$0.75", "SUB Oat Milk", "Extra Espresso Shot", "+$1.00", "Item Total", "$7.50",
                       "Subtotal", "Happy Hour", "Tax (8.25%)", "Total", "Cash", "Cash Tendered", "$20.00", "Change Due", "Tip", "See you soon", "Maya"] {
            XCTAssertTrue(text.contains(needle), "missing \(needle)\n\(text)")
        }
        for line in text.split(separator: "\n") { XCTAssertLessThanOrEqual(line.count, 48, String(line)) }
        let narrow = ReceiptTextRenderer.render(ReceiptBuilder.build(order: o, settings: settings), columns: 32)
        for line in narrow.split(separator: "\n") { XCTAssertLessThanOrEqual(line.count, 32, String(line)) }
    }

    func testESCPOSEncoding() throws {
        var o = Fixture.order()
        try OrderEngine.add(Fixture.line("item.aulait"), to: &o)
        let bytes = ESCPOSEncoder.encode(ReceiptBuilder.build(order: o, settings: BusinessSettings()), columns: 32)
        XCTAssertEqual(Array(bytes.prefix(2)), [0x1B, 0x40])
        XCTAssertEqual(Array(bytes.suffix(3)), [0x56, 0x42, 0x00])
        XCTAssertTrue(bytes.allSatisfy { $0 < 0x80 }, "ASCII only")
        XCTAssertEqual(ESCPOSEncoder.ascii("Café — ok"), Array("Cafe - ok".utf8))
    }

    func testKitchenTicketHasNoPrices() throws {
        var o = Fixture.order()
        try OrderEngine.add(Fixture.line("item.latte", toggles: ["mod.milk.oat"]), to: &o)
        let sent = try OrderEngine.send(&o)
        let text = ReceiptTextRenderer.render(ReceiptBuilder.kitchenTicket(order: o, lines: sent, station: "BAR", settings: BusinessSettings()), columns: 42)
        XCTAssertTrue(text.contains("1 x Latte"))
        XCTAssertFalse(text.contains("$"))
    }
}

final class AuthTests: XCTestCase {
    func testPINHashingAndManagerApproval() {
        let emps = DemoData.employees()
        XCTAssertTrue(emps[0].verify(pin: "1234"))
        XCTAssertFalse(emps[0].verify(pin: "9999"))
        XCTAssertFalse(emps[0].pinHash.contains("1234"))
        XCTAssertEqual(ManagerAuthorization.approve(pin: "1234", employees: emps)?.name, "Alex Manager")
        XCTAssertNil(ManagerAuthorization.approve(pin: "1111", employees: emps), "cashier PIN cannot approve")
        var inactive = emps
        inactive[0].isActive = false
        XCTAssertNil(ManagerAuthorization.approve(pin: "1234", employees: inactive))
        let s = BusinessSettings()
        XCTAssertTrue(ManagerAuthorization.requiresApproval(.void, settings: s))
        XCTAssertFalse(ManagerAuthorization.actorMayPerform(.refund, employee: emps[1]))
        XCTAssertTrue(ManagerAuthorization.actorMayPerform(.refund, employee: emps[0]))
        XCTAssertTrue(PINHasher.isValidPIN("0042"))
        XCTAssertFalse(PINHasher.isValidPIN("12a4"))
        var e = emps[2]
        e.setPIN("7777")
        XCTAssertTrue(e.verify(pin: "7777"))
    }

    func testOrderNumbering() {
        var s = BusinessSettings(nextOrderNumber: 41)
        XCTAssertEqual(s.takeOrderNumber(), 41)
        XCTAssertEqual(s.takeOrderNumber(), 42)
    }
}

final class TrainingTests: XCTestCase {
    func testBuiltInScenariosAreValid() {
        let scenarios = DemoData.scenarios()
        XCTAssertEqual(scenarios.count, 9)
        let fix = scenarios.first { $0.id == "scn.fix-order" }!
        XCTAssertEqual(try fix.startingLines.map { try $0.makeLine(in: Fixture.menu).name }, ["Latte", "Blueberry Muffin"])
        for s in scenarios {
            XCTAssertFalse(s.expectedLines.isEmpty, s.title)
            XCTAssertEqual(s.validate(against: Fixture.menu), [], s.title)
        }
        XCTAssertTrue(scenarios[1].spokenOrder.contains("16 oz Iced Vanilla Latte with SUB Oat Milk, Extra Espresso Shot"), scenarios[1].spokenOrder)
    }

    func testScenarioInvalidAfterMenuChange() {
        var menu = Fixture.menu
        menu.items.removeAll { $0.id == "item.latte" }
        XCTAssertFalse(DemoData.scenarios()[0].validate(against: menu).isEmpty)
    }

    func testPerfectAndFlawedAttempts() throws {
        let scenario = DemoData.scenarios()[1] // iced vanilla 16 oz, oat, extra shot, $20 cash
        let emp = Fixture.cashier
        let t0 = Date()
        var good = Fixture.order()
        try OrderEngine.add(Fixture.line("item.icedvanillalatte", size: "size.iced.16", toggles: ["mod.milk.oat", "mod.shots.extra"]), to: &good)
        try OrderEngine.payCash(tendered: Money(dollars: 20), on: &good)
        try OrderEngine.close(&good)
        let r1 = TrainingEvaluator.evaluate(order: good, scenario: scenario, employee: emp, startedAt: t0, completedAt: t0.addingTimeInterval(40))
        XCTAssertEqual(r1.accuracyPercent, 100, "\(r1.mistakes)")
        XCTAssertTrue(r1.passed)

        var bad = Fixture.order()
        bad.diningOption = .dineIn
        try OrderEngine.add(Fixture.line("item.icedvanillalatte", size: "size.iced.24", toggles: ["mod.milk.almond"]), to: &bad)
        try OrderEngine.add(Fixture.line("item.muffin"), to: &bad)
        try OrderEngine.payCash(tendered: Money(dollars: 50), on: &bad)
        try OrderEngine.close(&bad)
        let r2 = TrainingEvaluator.evaluate(order: bad, scenario: scenario, employee: emp, startedAt: t0, completedAt: t0.addingTimeInterval(40))
        XCTAssertFalse(r2.passed)
        let cats = Set(r2.mistakes.map(\.category))
        XCTAssertEqual(cats, [.wrongSize, .wrongModifier, .extraItem, .wrongDiningOption, .cashHandling])
        XCTAssertEqual(r2.cashErrors, 1)
        XCTAssertLessThan(r2.accuracyPercent, 60)
    }

    func testTimedScenarioFailsWhenSlow() throws {
        var s = DemoData.scenarios()[0]
        s.isTimed = true
        var o = Fixture.order()
        try OrderEngine.add(Fixture.line("item.latte", size: "size.hot.16"), to: &o)
        try OrderEngine.payCash(tendered: Money(dollars: 10), on: &o)
        try OrderEngine.close(&o)
        let t0 = Date()
        let r = TrainingEvaluator.evaluate(order: o, scenario: s, employee: Fixture.cashier, startedAt: t0, completedAt: t0.addingTimeInterval(500))
        XCTAssertEqual(r.accuracyPercent, 100)
        XCTAssertFalse(r.passed)
    }

    func testChangeExercisesAreDeterministicAndCorrect() {
        for seed in UInt64(1)...50 {
            for d in TrainingDifficulty.allCases {
                let e = ChangeExercise.generate(seed: seed, difficulty: d)
                XCTAssertEqual(e, ChangeExercise(id: e.id, total: e.total, tendered: e.tendered))
                XCTAssertGreaterThanOrEqual(e.tendered, e.total)
                XCTAssertTrue(e.check(answer: e.tendered - e.total))
                XCTAssertEqual(ChangeExercise.generate(seed: seed, difficulty: d).total, e.total)
            }
        }
    }

    func testSummary() {
        let t = Date()
        let rs = [TrainingResult(scenarioId: nil, scenarioTitle: "a", employeeId: "e", employeeName: "E", kind: .cashHandling, startedAt: t, completedAt: t.addingTimeInterval(10), timeLimitSeconds: nil, accuracyPercent: 100, mistakes: [], incorrectSelections: 0, cashErrors: 0),
                  TrainingResult(scenarioId: nil, scenarioTitle: "b", employeeId: "e", employeeName: "E", kind: .orderEntry, startedAt: t, completedAt: t.addingTimeInterval(30), timeLimitSeconds: nil, accuracyPercent: 50, mistakes: [.init(category: .extraItem, detail: "x")], incorrectSelections: 1, cashErrors: 0)]
        let s = TrainingSummary.of(rs)
        XCTAssertEqual(s.attempts, 2)
        XCTAssertEqual(s.passed, 1)
        XCTAssertEqual(s.averageAccuracy, 75)
        XCTAssertEqual(s.averageSeconds, 20)
    }
}

final class TransferTests: XCTestCase {
    func testJSONRoundTrip() throws {
        let data = try MenuTransfer.exportJSON(Fixture.menu)
        XCTAssertEqual(try MenuTransfer.importJSON(data), Fixture.menu)
        XCTAssertThrowsError(try MenuTransfer.importJSON(Data("{\"categories\":[],\"items\":[{\"id\":\"x\",\"categoryId\":\"nope\",\"name\":\"X\",\"itemDescription\":\"\",\"basePrice\":{\"cents\":1},\"isAvailable\":true,\"sortOrder\":0,\"modifierGroupIds\":[],\"sizeUpchargeOverrides\":{},\"usesSizes\":true,\"isTaxable\":true}],\"modifierGroups\":[],\"sizeTemplates\":[]}".utf8)))
    }

    func testCSVRoundTripAndMerge() throws {
        let csv = MenuTransfer.exportCSV(Fixture.menu)
        XCTAssertTrue(csv.hasPrefix("category,subcategory,item"))
        let (same, added, updated) = try MenuTransfer.importCSV(csv, into: Fixture.menu)
        XCTAssertEqual(added, 0)
        XCTAssertEqual(updated, Fixture.menu.items.count)
        XCTAssertEqual(same.items.count, Fixture.menu.items.count)
        let extra = "category,item,price,description,modifier_groups,size_template\nBakery,\"Scone, Cranberry\",3.25,\"Fresh \"\"daily\"\"\",Preparation,\nIced Coffee,Iced Latte,5.95,,,Iced Cup\n"
        let (merged, a2, u2) = try MenuTransfer.importCSV(extra, into: Fixture.menu)
        XCTAssertEqual(a2, 1); XCTAssertEqual(u2, 1)
        let scone = try XCTUnwrap(merged.items.first { $0.name == "Scone, Cranberry" })
        XCTAssertEqual(scone.itemDescription, "Fresh \"daily\"")
        XCTAssertEqual(scone.basePrice.cents, 325)
        XCTAssertEqual(merged.items.first { $0.id == "item.icedlatte" }?.basePrice.cents, 595)
        XCTAssertThrowsError(try MenuTransfer.importCSV("category,item,price\nX,Y,abc\n", into: Fixture.menu))
        XCTAssertThrowsError(try MenuTransfer.importCSV("category,item,price,modifier_groups\nX,Y,1,Nope\n", into: Fixture.menu))
    }

    func testToastMenusV2Import() throws {
        let json = """
        {"restaurantGuid":"r1","menus":[{"guid":"m1","name":"All Day","menuGroups":[
          {"guid":"g1","name":"Coffee","menuItems":[
            {"guid":"i1","name":"Latte","price":null,"pricingStrategy":"SIZE_PRICE","pricingRules":{"sizeSpecificPricingGuid":"sg"},"modifierGroupReferences":[1,2]},
            {"guid":"i2","name":"Drip","price":2.95,"pricingStrategy":"BASE_PRICE","modifierGroupReferences":[]}
          ],"menuGroups":[{"guid":"g2","name":"Seasonal","menuItems":[{"guid":"i3","name":"Cider","price":4.1}]}]}]}],
         "modifierGroupReferences":{
           "1":{"referenceId":1,"guid":"sg","name":"Size","minSelections":1,"maxSelections":1,"requiredMode":"REQUIRED","isMultiSelect":false,"modifierOptionReferences":[10,11]},
           "2":{"referenceId":2,"guid":"milk","name":"Milk","minSelections":0,"maxSelections":1,"requiredMode":"OPTIONAL","isMultiSelect":false,"modifierOptionReferences":[12]},
           "3":{"referenceId":3,"guid":"syr","name":"Oat Flavor","minSelections":0,"maxSelections":2,"requiredMode":"OPTIONAL","isMultiSelect":true,"modifierOptionReferences":[13]}},
         "modifierOptionReferences":{
           "10":{"referenceId":10,"guid":"s12","name":"12 oz","price":4.75,"isDefault":true},
           "11":{"referenceId":11,"guid":"s16","name":"Large (16oz)","price":5.5},
           "12":{"referenceId":12,"guid":"oat","name":"Oat","price":0.7,"modifierGroupReferences":[3]},
           "13":{"referenceId":13,"guid":"van","name":"Vanilla","price":0.6}}}
        """
        let (menu, summary) = ToastMenuImport.convert(try ToastMenuImport.decode(Data(json.utf8)))
        XCTAssertEqual(menu.validationIssues(), [])
        XCTAssertEqual(summary.items, 3)
        XCTAssertEqual(summary.categories, 2)
        let latte = try XCTUnwrap(menu.items.first { $0.name == "Latte" })
        XCTAssertEqual(latte.basePrice.cents, 475)
        let sizes = try XCTUnwrap(menu.resolvedSizes(for: latte))
        XCTAssertEqual(sizes.sizes.map(\.upcharge.cents), [0, 75])
        XCTAssertEqual(sizes.sizes.map(\.option.ounces), [12, 16])
        XCTAssertEqual(menu.items.first { $0.name == "Drip" }?.basePrice.cents, 295)
        XCTAssertEqual(menu.items.first { $0.name == "Cider" }?.basePrice.cents, 410)
        let milk = try XCTUnwrap(menu.modifierGroups.first { $0.name == "Milk" })
        XCTAssertEqual(milk.options.first?.price.cents, 70)
        XCTAssertEqual(milk.options.first?.nestedGroupIds.count, 1)
        XCTAssertEqual(menu.modifierGroups.first { $0.name == "Oat Flavor" }?.maxSelections, 2)
        // A rung-in imported item prices correctly.
        var sel = ModifierEngine.defaultSelection(for: latte, in: menu)
        sel.sizeId = sizes.sizes[1].option.id
        XCTAssertEqual(try ModifierEngine.buildLine(item: latte, selection: sel, in: menu).unitPrice.cents, 550)
    }
}

final class SyncTests: XCTestCase {
    func rec(_ v: Int, _ t: TimeInterval, device: String = "A", payload: String = "x") -> SyncRecord {
        SyncRecord(entity: .order, recordId: "o1", version: v, updatedAt: Date(timeIntervalSince1970: t), deviceId: device, payload: Data(payload.utf8))
    }

    func testConflictResolution() {
        XCTAssertEqual(SyncResolver.resolve(local: nil, remote: rec(1, 0)), .takeRemote)
        XCTAssertEqual(SyncResolver.resolve(local: rec(3, 0), remote: rec(2, 99)), .keepLocal)
        XCTAssertEqual(SyncResolver.resolve(local: rec(2, 0), remote: rec(3, 0)), .takeRemote)
        XCTAssertEqual(SyncResolver.resolve(local: rec(2, 10), remote: rec(2, 20)), .takeRemote)
        XCTAssertEqual(SyncResolver.resolve(local: rec(2, 10), remote: rec(2, 10)), .same)
        XCTAssertEqual(SyncResolver.resolve(local: rec(2, 10, device: "A", payload: "a"), remote: rec(2, 10, device: "B", payload: "b")), .takeRemote)
        XCTAssertEqual(SyncResolver.resolve(local: rec(2, 10, device: "B", payload: "b"), remote: rec(2, 10, device: "A", payload: "a")), .keepLocal)
    }

    func testOutboxCoalescesAndIsIdempotent() {
        var box = SyncOutbox()
        box.enqueue(rec(1, 0))
        box.enqueue(rec(2, 1))
        box.enqueue(rec(1, 0)) // stale re-enqueue ignored
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(box.pending.first?.version, 2)
        XCTAssertEqual(rec(2, 1).operationId, rec(2, 1).operationId)
        XCTAssertNotEqual(rec(2, 1).operationId, rec(3, 1).operationId)
        // Ack of an older op does not drop the newer pending change.
        box.acknowledge(operationIds: [rec(1, 0).operationId])
        XCTAssertEqual(box.count, 1)
        box.acknowledge(operationIds: [rec(2, 1).operationId])
        XCTAssertTrue(box.isEmpty)
        box.acknowledge(operationIds: [rec(2, 1).operationId]) // duplicate ack is harmless
        XCTAssertTrue(box.isEmpty)
    }

    func testBackoff() {
        var box = SyncOutbox()
        let now = Date(timeIntervalSince1970: 1000)
        box.enqueue(rec(1, 0))
        box.markFailed(box.pending, at: now)
        XCTAssertTrue(box.due(at: now.addingTimeInterval(4)).isEmpty)
        XCTAssertEqual(box.due(at: now.addingTimeInterval(5)).count, 1)
        box.markFailed(box.pending, at: now)
        XCTAssertTrue(box.due(at: now.addingTimeInterval(9)).isEmpty)
        for _ in 0..<20 { box.markFailed(box.pending, at: now) }
        XCTAssertEqual(box.due(at: now.addingTimeInterval(900)).count, 1)
    }
}

final class ReportReceiptTests: XCTestCase {
    func testReportFormatting() {
        let now = Date()
        let r = ReportBuilder.endOfDay(orders: [], shifts: [], from: now.addingTimeInterval(-86400), to: now)
        let text = ReceiptTextRenderer.render(ReportReceipt.build(r, settings: BusinessSettings(), generatedBy: "Alex"), columns: 48)
        for needle in ["End of Day Report", "Gross Sales", "Net Sales", "Expected Closing", "Not counted", "TRAINING REPORT"] {
            XCTAssertTrue(text.contains(needle), needle)
        }
    }
}
