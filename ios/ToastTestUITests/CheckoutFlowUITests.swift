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

    /// Taps an element, scrolling to it if it is in a lazy list/grid that has not rendered it yet.
    /// Scrolls the menu panel when it is on screen (the handheld's Add items area), else the whole screen.
    private func tap(_ id: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(id)
        if !e.waitForExistence(timeout: min(timeout, 3)) {
            var swipes = 0
            while !e.exists && swipes < 8 {
                let menuScroll = el("menu.scroll")
                if menuScroll.exists && menuScroll.isHittable { menuScroll.swipeUp(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                swipes += 1
            }
        }
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "Missing element \(id)", file: file, line: line)
        if e.isHittable {
            e.tap()
        } else {
            // On iPad, XCUITest sometimes can't "scroll to visible" an element that is already on screen
            // (kAXErrorCannotComplete). Tap its centre directly when its frame is inside the window.
            let frame = e.frame, window = app.windows.firstMatch.frame
            if !window.contains(CGPoint(x: frame.midX, y: frame.midY)) { e.swipeUpUntilHittable(in: app) }
            // Never tap blind: a control laid out past the edge of the screen is a layout bug, not a test problem.
            let f = e.frame
            XCTAssertTrue(window.contains(f), "\(id) is outside the screen (\(f) vs window \(window))", file: file, line: line)
            e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func snapshot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(isPad ? "iPad" : "iPhone")-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// Waits for the passcode keypad; on failure prints the UI tree so CI logs show what is on screen.
    private func waitForLogin(file: StaticString = #filePath, line: UInt = #line) {
        if !el("pin.1").waitForExistence(timeout: 30) {
            print("UI TREE AT FAILURE:\n\(app.debugDescription)")
            XCTFail("Passcode keypad not shown (app state: \(app.state.rawValue))", file: file, line: line)
        }
    }

    private func enter(_ pin: String) { for d in pin { tap("pin.\(d)") } }

    /// Hourly staff clock in through Timeclock, then sign in with Go.
    private func clockInAndSignIn(pin: String) {
        waitForLogin()
        snapshot("01-passcode")
        enter(pin)
        tap("login.timeclock")
        tap("timeclock.clockIn")
        XCTAssertTrue(el("timeclock.confirmation").waitForExistence(timeout: 5))
        tap("timeclock.done")
        enter(pin)
        tap("login.go")
        XCTAssertTrue(el("top.more").waitForExistence(timeout: 15), "Order screen not shown after Go")
    }

    /// Opens the ⋮ menu and picks an entry.
    private func menu(_ id: String, title: String) {
        tap("top.more")
        let item = el(id)
        if item.waitForExistence(timeout: 3) { item.tap() } else { app.buttons[title].firstMatch.tap() }
    }

    func testFullCashCheckoutFlow() throws {
        clockInAndSignIn(pin: "1111")
        snapshot("02-menu")
        tap("menu.Coffee & Tea")
        tap("group.Iced Coffee")
        tap("tile.Iced Vanilla Latte")
        tap("size.16 oz")
        tap("group.Milk")
        tap("opt.Oat Milk")
        tap("group.Espresso Shots")
        tap("opt.Extra Espresso Shot")
        tap("qty.plus")
        XCTAssertEqual(el("qty.value").label, "2")
        snapshot("03-item-details")
        tap("modifier.done")

        if !el("ticket.line.0").waitForExistence(timeout: 5) {
            // The job log only carries failure messages, so put a compact picture of the screen in the message.
            let ids = app.descendants(matching: .any).allElementsBoundByIndex
                .map(\.identifier).filter { !$0.isEmpty && ($0.hasPrefix("ticket") || $0.hasPrefix("modifier") || $0.hasPrefix("group.") || $0.hasPrefix("item.") || $0.hasPrefix("qty")) }
            let issue = el("modifier.issue").exists ? el("modifier.issue").label : "none"
            XCTFail("Rung item missing from the check. done exists=\(el("modifier.done").exists) issue=\(issue) ids=\(Array(Set(ids)).sorted())")
        }
        snapshot("04-check")
        tap("ticket.pay")
        snapshot("05-payment")
        tap("cash.quick.2000")

        let change = el("change.due")
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        // 2 × (5.00 + 0.75 size + 0.75 oat + 1.00 shot) = 15.00 + 8.25% tax ≈ 16.24, so change from $20 is $3.7x.
        XCTAssertTrue(change.label.contains("$3."), "Unexpected change: \(change.label)")
        snapshot("06-change-due")
        tap("change.done")

        XCTAssertTrue(el("receipt.none").waitForExistence(timeout: 5))
        snapshot("07-receipt-choice")
        tap("receipt.none")
        tap("complete.newOrder")

        tap("top.allChecks")
        tap("checks.tab.Closed")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'check.row.'")).firstMatch
            .waitForExistence(timeout: 10), "Closed check not listed")
        snapshot("08-all-checks")
    }

    func testWrongPasscodeShowsError() throws {
        waitForLogin()
        enter("9999")
        tap("login.go")
        XCTAssertTrue(el("login.error").waitForExistence(timeout: 5))
        XCTAssertTrue(el("trainingBanner").exists, "Training banner must always be visible")
    }

    func testGoRequiresClockInForHourlyStaff() throws {
        waitForLogin()
        enter("1111")
        tap("login.go")
        let err = el("login.error")
        XCTAssertTrue(err.waitForExistence(timeout: 5))
        XCTAssertTrue(err.label.lowercased().contains("permission denied"), "Unexpected error: \(err.label)")
    }

    func testBackOfficeRequiresManager() throws {
        clockInAndSignIn(pin: "1111")
        menu("menu.admin", title: "Back office")
        XCTAssertTrue(el("admin.unlock").waitForExistence(timeout: 5), "Cashier must not see Back office without a manager passcode")
        tap("admin.unlock")
        for d in "1234" { tap("mgrpin.\(d)") }
        tap("mgrpin.OK")
        XCTAssertTrue(el("admin.employees").waitForExistence(timeout: 5))
        snapshot("09-back-office")
    }
}

private extension XCUIElement {
    func swipeUpUntilHittable(in app: XCUIApplication, maxSwipes: Int = 5) {
        var n = 0
        while !isHittable && n < maxSwipes { app.swipeUp(velocity: .slow); n += 1 }
    }
}
