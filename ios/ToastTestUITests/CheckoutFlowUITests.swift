import XCTest
import UIKit

/// End-to-end register flow on whatever simulator runs it (CI runs an iPhone and an iPad).
/// `-UITestReset` gives the app a fresh in-memory store seeded with the demo menu and staff.
final class CheckoutFlowUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.launch()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// SwiftUI can put the same identifier on a container and its button; the first match is enough to tap.
    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Taps an element, scrolling down to it if it is in a lazy list/grid that has not rendered it yet.
    private func tap(_ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(id)
        if !e.waitForExistence(timeout: min(timeout, 3)) {
            var swipes = 0
            while !e.exists && swipes < 8 { app.swipeUp(velocity: .slow); swipes += 1 }
        }
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "Missing element \(id)", file: file, line: line)
        if !e.isHittable { e.swipeUpUntilHittable(in: app) }
        e.tap()
    }

    private func snapshot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(isPad ? "iPad" : "iPhone")-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// Waits for the login PIN pad; on failure prints the UI tree so CI logs show what is on screen.
    private func waitForLogin(file: StaticString = #filePath, line: UInt = #line) {
        if !el("pin.1").waitForExistence(timeout: 30) {
            print("UI TREE AT FAILURE:\n\(app.debugDescription)")
            XCTFail("Login PIN pad not shown (app state: \(app.state.rawValue))", file: file, line: line)
        }
    }

    private func signIn(pin: String) {
        waitForLogin()
        snapshot("01-login")
        for d in pin { tap("pin.\(d)") }
        // PINs auto-submit when they match an employee; press OK only if still on the login screen.
        if el("pin.OK").waitForExistence(timeout: 1), !el("start.takeOut").waitForExistence(timeout: 2) { tap("pin.OK") }
    }

    private func navigate(to screen: String, title: String) {
        if isPad {
            // The command bar scrolls horizontally when narrow; bring the button into view first.
            let item = el("nav.\(screen)")
            if item.waitForExistence(timeout: 5) {
                var swipes = 0
                while !item.isHittable && swipes < 3 { el("nav.order").swipeLeft(); swipes += 1 }
            }
            tap("nav.\(screen)")
        } else {
            tap("nav.menu")
            let item = el("nav.\(screen)")
            if item.waitForExistence(timeout: 3) { item.tap() } else { app.buttons[title].firstMatch.tap() }
        }
    }

    func testFullCashCheckoutFlow() throws {
        signIn(pin: "1111")
        tap("start.takeOut", timeout: 15)
        snapshot("02-menu")
        tap("category.Iced Coffee")
        tap("tile.Iced Vanilla Latte")
        tap("size.16 oz")
        tap("opt.Oat Milk")
        tap("opt.Extra Espresso Shot")
        tap("qty.plus")
        XCTAssertEqual(el("qty.value").label, "2")
        snapshot("03-modifiers")
        tap("modifier.done")

        if !isPad { tap("viewCheck") }
        snapshot("04-ticket")
        tap("ticket.pay")
        if el("pay.method.Cash").waitForExistence(timeout: 3) { el("pay.method.Cash").tap() }
        tap("cash.quick.2000")
        snapshot("05-cash")
        tap("cash.tender")

        let change = el("change.due")
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        // 2 × (5.00 + 0.75 size + 0.75 oat + 1.00 shot) = 15.00 + 8.25% tax ≈ 16.24, so change from $20 is $3.7x.
        XCTAssertTrue(change.label.hasPrefix("$3."), "Unexpected change: \(change.label)")
        snapshot("06-change-due")

        tap("receipt.preview")
        XCTAssertTrue(el("receipt.text").waitForExistence(timeout: 5))
        snapshot("07-receipt")
        tap("preview.done")
        tap("complete.newOrder")

        navigate(to: "checks", title: "Checks")
        let tabs = app.segmentedControls["checks.tab"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        tabs.buttons["Closed"].tap()
        tap("check.row.1")
        snapshot("08-closed-check")
    }

    func testWrongPINShowsError() throws {
        waitForLogin()
        for d in "9999" { tap("pin.\(d)") }
        tap("pin.OK")
        XCTAssertTrue(el("login.error").waitForExistence(timeout: 5))
        XCTAssertTrue(el("trainingBanner").exists, "Training banner must always be visible")
    }

    func testAdminRequiresManager() throws {
        signIn(pin: "1111")
        XCTAssertTrue(el("start.takeOut").waitForExistence(timeout: 15))
        navigate(to: "admin", title: "Admin")
        XCTAssertTrue(el("admin.unlock").waitForExistence(timeout: 5), "Cashier must not see Admin without a manager PIN")
        tap("admin.unlock")
        for d in "1234" { tap("mgrpin.\(d)") }
        tap("mgrpin.OK")
        XCTAssertTrue(el("admin.employees").waitForExistence(timeout: 5))
        snapshot("09-admin")
    }
}

private extension XCUIElement {
    func swipeUpUntilHittable(in app: XCUIApplication, maxSwipes: Int = 5) {
        var n = 0
        while !isHittable && n < maxSwipes { app.swipeUp(velocity: .slow); n += 1 }
    }
}
