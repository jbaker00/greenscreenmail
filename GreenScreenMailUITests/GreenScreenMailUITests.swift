import XCTest

/// Screen-tour automation: launches the app and visits every screen,
/// asserting the expected title is present and attaching a screenshot
/// of each so a human (or agent) can eyeball the layout. Run with:
/// xcodebuild ... -scheme GreenScreenMail-iPad test  (iPad simulator)
final class GreenScreenMailUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func tapText(_ needle: String, timeout: TimeInterval = 8) {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", needle)).firstMatch
        XCTAssertTrue(q.waitForExistence(timeout: timeout), "could not find element containing '\(needle)'")
        q.tap()
    }
    private func assertText(_ needle: String, timeout: TimeInterval = 8) {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", needle)).firstMatch
        XCTAssertTrue(q.waitForExistence(timeout: timeout), "expected text '\(needle)' on screen")
    }
    private func back() {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "Back")).firstMatch
        if !q.waitForExistence(timeout: 8) { print("HIERARCHY:\n" + app.debugDescription) }
        XCTAssertTrue(q.exists, "could not find Back button")
        q.tap()
    }

    func testScreenTour() throws {
        // Main menu
        assertText("MAIL INBOX"); assertText("ADDRESS BOOK"); shot("01-main-menu")
        // Inbox (demo first run) -> message -> back
        tapText("MAIL INBOX"); assertText("DEMO"); shot("02-inbox-demo")
        tapText("Welcome"); assertText("Reply"); assertText("Forward"); shot("03-message")
        back(); assertText("DEMO")
        // Conversation view toggle (feature: threaded inbox)
        tapText("Conversation view on"); assertText("Conversation view off"); tapText("Conversation view off"); assertText("Conversation view on")
        // Compose -> back (demo: Send is replaced by Set Up Mail)
        tapText("New (N)"); assertText("COMPOSE"); assertText("Set Up Mail to Send"); shot("04-compose")
        back()
        // To-dos -> detail -> back
        back(); tapText("TO-DO LIST"); shot("05-todos")
        back()
        // Add item form
        tapText("ADD ITEM"); assertText("NOTE FORM"); shot("06-add-item")
        back(); assertText("MAIL INBOX")   // form Back returns to Main Menu
        // Address book
        tapText("ADDRESS BOOK"); assertText("ADDRESS BOOK"); assertText("NAME"); shot("07-address-book")
        back()
        // Account + sounds
        tapText("MAIL ACCOUNT"); assertText("APP PASSWORD"); assertText("Test Sign-In"); assertText("NEW MAIL SOUND"); shot("08-account-sounds")
        back()
        // Help
        tapText("Mouse, arrow keys"); assertText("KEYS AND COMMANDS"); shot("09-help")
        back(); assertText("MAIL INBOX"); shot("10-back-at-main")
    }

    /// Yahoo/AOL aren't offered in 1.0: no buttons, and a Yahoo address explains why.
    func testYahooNotOffered() throws {
        tapText("MAIL ACCOUNT"); assertText("APP PASSWORD")
        XCTAssertTrue(app.buttons["iCloud"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Yahoo"].exists); XCTAssertFalse(app.buttons["AOL"].exists)
        let field = app.textFields["you@example.com"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8)); field.tap(); field.typeText("me@yahoo.com")
        assertText("isn't supported yet")
        shot("yahoo-not-supported")
    }

    func testDemoMessagesReadable() throws {
        tapText("MAIL INBOX")
        for subject in ["Welcome", "Reading, replying", "Address book", "Your data"] {
            assertText(subject)
        }
        shot("demo-list")
    }

    func testLandscapeTour() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        assertText("MAIL INBOX"); shot("L1-main-menu")
        tapText("MAIL INBOX"); assertText("DEMO"); shot("L2-inbox")
        tapText("Welcome"); assertText("Forward"); shot("L3-message")
        back(); tapText("New (N)"); assertText("COMPOSE"); shot("L4-compose")
        back(); back(); tapText("TO-DO LIST"); shot("L5-todos")
    }

    /// Xcode accessibility audit (VoiceOver labels, hit regions, contrast, Dynamic Type,
    /// clipped text) on every main screen. Prints each issue as "A11Y <screen> <type>: <detail>".
    /// Known terminal-style exceptions are listed in docs/ACCESSIBILITY_AUDIT.md.
    func testAccessibilityAudit() throws {
        var issues: [String] = []
        func audit(_ screen: String) throws {
            try app.performAccessibilityAudit { issue in
                let line = "A11Y \(screen) \(issue.auditType): \(issue.compactDescription) — \(issue.element?.label ?? "-")"
                print(line); issues.append(line)
                return true   // collect, don't stop
            }
        }
        try audit("main-menu")
        tapText("MAIL INBOX"); assertText("DEMO"); try audit("inbox")
        tapText("Welcome"); assertText("Reply"); try audit("message"); back()
        tapText("New (N)"); assertText("COMPOSE"); try audit("compose"); back(); back()
        tapText("TO-DO LIST"); try audit("todos"); back()
        tapText("ADD ITEM"); assertText("NOTE FORM"); try audit("add-item"); back()
        tapText("ADDRESS BOOK"); assertText("NAME"); try audit("address-book"); back()
        tapText("MAIL ACCOUNT"); assertText("Test Sign-In"); try audit("account"); back()
        let a = XCTAttachment(string: issues.joined(separator: "\n")); a.name = "a11y-issues"; a.lifetime = .keepAlways; add(a)
        print("A11Y TOTAL \(issues.count)")
    }

    /// App Store screenshots (no ad banner). Opt-in: TEST_RUNNER_GSM_STORE_SHOTS=1.
    func testAppStoreScreenshots() throws {
        guard ProcessInfo.processInfo.environment["GSM_STORE_SHOTS"] == "1" else { throw XCTSkip("set GSM_STORE_SHOTS=1") }
        app.terminate(); app.launchArguments = ["-storeScreenshots"]; app.launch()
        assertText("MAIL INBOX"); sleep(1); shot("store-1-main-menu")
        tapText("MAIL INBOX"); assertText("DEMO"); sleep(1); shot("store-2-inbox")
        tapText("Welcome"); assertText("Reply"); sleep(1); shot("store-3-message")
        back(); back(); tapText("TO-DO LIST"); sleep(1); shot("store-4-todos")
        back(); tapText("ADDRESS BOOK"); assertText("NAME"); sleep(1); shot("store-5-address-book")
        back(); tapText("Mouse, arrow keys"); assertText("KEYS AND COMMANDS"); sleep(1); shot("store-6-help")
    }
}
