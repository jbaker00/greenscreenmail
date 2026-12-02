import XCTest
@testable import GreenScreenMail

/// One test (or more) per usability finding fixed from
/// docs/feedback/USABILITY_FEEDBACK_2026-11-26.txt.
final class UsabilityFixesTests: XCTestCase {

    // F-011: Back is a real stack; Main Menu resets; forms drop out of history.
    func testBackStackReturnsToPreviousScreen() {
        var n = NavStack()
        n.go(.mail); n.go(.mailDetail(uid: 7))
        n.back(); XCTAssertEqual(n.current, .mail)
        n.back(); XCTAssertEqual(n.current, .main)
        n.back(); XCTAssertEqual(n.current, .main, "Back at Main Menu stays put")
    }
    func testComposeIsDroppedFromHistoryButAddressBookDetourReturnsToIt() {
        var n = NavStack()
        n.go(.mail); n.go(.compose(prefill: nil)); n.go(.addressBook)
        n.back(); XCTAssertEqual(n.current, .compose(prefill: nil), "Address Book detour returns to the draft")
        n.go(.mail); XCTAssertEqual(n.stack, [.main, .mail], "re-visit pops back, compose dropped")
        n.go(.todos); n.go(.todoForm(id: nil)); n.go(.todos)
        XCTAssertEqual(n.stack, [.main, .mail, .todos])
        n.go(.main); XCTAssertEqual(n.stack, [.main])
    }

    // F-001: server search can't inject IMAP commands.
    func testSearchCriteriaEscapesAndStripsNewlines() {
        XCTAssertEqual(IMAPClient.textSearchCriteria("dentist"), "TEXT \"dentist\"")
        let c = IMAPClient.textSearchCriteria("a\"b\\c\r\nA999 LOGOUT")
        XCTAssertFalse(c.contains("\r") || c.contains("\n"))
        XCTAssertTrue(c.hasPrefix("TEXT \"a\\\"b\\\\c"))
        XCTAssertTrue(IMAPClient.textSearchCriteria("café").hasPrefix("CHARSET UTF-8 TEXT"))
        XCTAssertEqual(IMAPClient.messageIDCriteria("<a\"b@x>\r\n"), "HEADER Message-ID \"<ab@x>\"")
    }
    func testParseSearchResponse() {
        XCTAssertEqual(IMAPClient.parseSearchResponse("* SEARCH 9 2 5\r\nA004 OK done\r\n"), [2, 5, 9])
        XCTAssertEqual(IMAPClient.parseSearchResponse("* SEARCH\r\nA004 OK\r\n"), [])
    }

    // F-013: drafts survive interruption; a different compose doesn't steal them.
    func testDraftRoundTripAndOrigin() {
        let d = UserDefaults(suiteName: "draft-test-\(UUID())")!
        ComposeDraft.defaults = d; defer { ComposeDraft.defaults = .standard }
        XCTAssertNil(ComposeDraft.load())
        ComposeDraft(to: "a@x.com", subject: "Hi", body: "text", origin: "new").save()
        XCTAssertEqual(ComposeDraft.load()?.body, "text")
        XCTAssertNotEqual(ComposeDraft.origin(of: ComposePrefill(subject: "Re: X", inReplyTo: "<1@x>")), "new")
        ComposeDraft().save()   // empty draft clears
        XCTAssertNil(ComposeDraft.load())
    }

    // F-026: year shown for older mail; F-027: trimmed quotes say so.
    func testListDateShowsYearOnlyForOlderMail() {
        let now = ISO8601DateFormatter().date(from: "2026-11-26T12:00:00Z")!
        let thisYear = MailMessage(uid: 1, from: "a", subject: "s", date: now.addingTimeInterval(-86400), isSeen: true)
        let old = MailMessage(uid: 2, from: "a", subject: "s", date: ISO8601DateFormatter().date(from: "2024-03-04T12:00:00Z"), isSeen: true)
        XCTAssertFalse(thisYear.listDate(now: now).contains("2026"))
        XCTAssertTrue(old.listDate(now: now).contains("2024"))
    }
    func testLongQuoteIsMarkedTrimmed() {
        let m = MailMessage(uid: 1, from: "a@x.com", subject: "Long", date: Date(), isSeen: true)
        XCTAssertTrue(ComposePrefill.reply(to: m, quoting: String(repeating: "x", count: 5000)).body.contains("quote trimmed"))
        XCTAssertFalse(ComposePrefill.reply(to: m, quoting: "short").body.contains("quote trimmed"))
    }

    // F-025: secondary text green meets WCAG AA (4.5:1) with headroom (≥7:1) on black.
    func testDimGreenContrast() {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(0.30) + 0.7152 * lin(0.78) + 0.0722 * lin(0.42)
        XCTAssertGreaterThanOrEqual((l + 0.05) / 0.05, 7.0)
    }

    // F-009: due chips map to real dates.
    func testDueChipsParse() {
        for chip in TodoFormView.dueChips { XCTAssertNoThrow(try DueStatus.parseDue(chip.code), chip.label) }
    }

    // F-008/F-017/F-021: menu item 6 is FIND MAIL (not a second Help); Help sections exist.
    func testMenuHasNoDuplicateHelpAndFindIsMail() {
        let items = MainMenuView.baseItems
        XCTAssertEqual(items.filter { $0.screen == .help }.count, 1)
        XCTAssertEqual(items.first { $0.num == "6" }?.screen, .mail)
        XCTAssertTrue(HelpView.sections.map(\.0).contains("MAIL"))
    }
}
