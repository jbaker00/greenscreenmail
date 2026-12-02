import XCTest
@testable import GreenScreenMail

/// Fixes from docs/UX_EXPERT_REVIEW_2026-11-28.md (X-01 … X-07).
@MainActor
final class UXReviewFixesTests: XCTestCase {
    // X-01: the setup screen shows only the picked provider's app-password help.
    func testAppPasswordHelpMatchesPickedProvider() {
        XCTAssertEqual(AccountSetupView.appPasswordHelp(forPreset: "Gmail"), ["gmail"])
        XCTAssertEqual(AccountSetupView.appPasswordHelp(forPreset: "iCloud"), ["icloud"])
        XCTAssertEqual(AccountSetupView.appPasswordHelp(forPreset: "Custom"), ["custom"])
    }

    // X-04 / X-06: no server jargon or stale "Easy Setup" wording in first-run copy.
    func testFirstRunCopyHasNoStaleJargon() throws {
        let demo = DemoMailbox.messages().compactMap(\.bodyText).joined(separator: "\n")
        XCTAssertFalse(demo.contains("Easy Setup"))
        XCTAssertFalse(demo.contains("Host → User name"))
        XCTAssertTrue(demo.contains("Sign in with Microsoft"))
    }

}

/// iCloud "A001 BAD unmatch quote" (TestFlight build 12, 2026-11-28): pasted app passwords
/// carried invisible characters that broke the IMAP quoted string.
final class AppPasswordCleanupTests: XCTestCase {
    func testTrailingNewlineAndSpacesRemoved() {
        XCTAssertEqual(AppPassword.clean("abcd-efgh-ijkl-mnop\n"), "abcd-efgh-ijkl-mnop")
        XCTAssertEqual(AppPassword.clean("  abcd-efgh-ijkl-mnop \r\n"), "abcd-efgh-ijkl-mnop")
    }
    func testZeroWidthAndTypographicHyphensFixed() {
        XCTAssertEqual(AppPassword.clean("\u{200B}abcd\u{2011}efgh\u{2010}ijkl\u{2013}mnop\u{FEFF}"), "abcd-efgh-ijkl-mnop")
    }
    func testRealPasswordCharactersKept() {
        XCTAssertEqual(AppPassword.clean("abcd efgh ijkl mnop"), "abcd efgh ijkl mnop", "Gmail-style groups keep their spaces")
        XCTAssertEqual(AppPassword.clean("p@ss wörd–1"), "p@ss wörd–1", "custom-server passwords are not rewritten")
    }
    func testUsernameTrimmed() {
        XCTAssertEqual(AppPassword.cleanUsername(" you@icloud.com\n"), "you@icloud.com")
    }
    func testBadResponseExplainedInPlainWords() {
        let msg = IMAPError.authentication("A001 BAD unmatch quote").errorDescription ?? ""
        XCTAssertTrue(msg.contains("couldn't read the password"), msg)
    }
}

/// Google-video run, build 14 (2026-11-28): Gmail after iCloud after Outlook still listed old
/// messages; returning to menu 7 brought up the Passwords pop-up over the email field.
@MainActor
final class AccountSwitchListTests: XCTestCase {
    func testDifferentMailboxDetected() {
        var a = MailAccount(); a.username = "me@outlook.com"; a.host = "outlook.office365.com"; a.authMethod = .microsoft
        var b = a; b.username = "me@gmail.com"; b.host = "imap.gmail.com"; b.authMethod = .google
        XCTAssertTrue(MailStore.isDifferentMailbox(a, b))
        var c = a; c.username = "ME@outlook.com"; c.folder = "Archive"
        XCTAssertFalse(MailStore.isDifferentMailbox(a, c), "same mailbox: case and folder don't matter")
        var d = a; d.authMethod = .password
        XCTAssertTrue(MailStore.isDifferentMailbox(a, d))
    }
    func testClearMailboxDropsOldAccountsMail() {
        let s = MailStore()
        XCTAssertFalse(s.messages.isEmpty, "starts with the demo messages")
        s.lastMove = (["<x@y>"], "INBOX", "Trash")
        s.clearMailbox()
        XCTAssertTrue(s.messages.isEmpty); XCTAssertNil(s.lastMove); XCTAssertEqual(s.folders, ["INBOX"]); XCTAssertFalse(s.isConnected)
    }
    func testEmailFieldOnlyAutoFocusedOnFirstSetup() {
        XCTAssertTrue(AccountSetupView.autoFocusEmail(configured: false))
        XCTAssertFalse(AccountSetupView.autoFocusEmail(configured: true))
    }
}

/// Google-video run (2026-11-28): Delete in Gmail moved mail to "INBOX/Deleted Items",
/// a label left by an old Outlook import, instead of [Gmail]/Trash.
final class SpecialFolderPreferenceTests: XCTestCase {
    let gmail = ["Backup/Work", "INBOX", "INBOX/Deleted Items", "INBOX/Junk E-mail", "Technical", "Trash ideas",
                 "[Gmail]", "[Gmail]/All Mail", "[Gmail]/Spam", "[Gmail]/Trash", "[Imap]/Deleted Items"]
    func testGmailTrashAndAllMailWin() {
        XCTAssertEqual(IMAPClient.specialFolder(gmail, matching: ["trash", "deleted", "bin"], preferring: IMAPClient.standardTrash), "[Gmail]/Trash")
        XCTAssertEqual(IMAPClient.specialFolder(gmail, matching: ["archive", "all mail"], preferring: IMAPClient.standardArchive), "[Gmail]/All Mail")
    }
    func testOtherServersStillWork() {
        XCTAssertEqual(IMAPClient.specialFolder(["INBOX", "Archive", "Deleted Items"], matching: ["trash", "deleted", "bin"], preferring: IMAPClient.standardTrash), "Deleted Items")
        XCTAssertEqual(IMAPClient.specialFolder(["INBOX", "Deleted Messages"], matching: ["trash", "deleted", "bin"], preferring: IMAPClient.standardTrash), "Deleted Messages")
        XCTAssertEqual(IMAPClient.specialFolder(["INBOX", "INBOX/Old Trash", "INBOX.Trash2"], matching: ["trash"], preferring: IMAPClient.standardTrash), "INBOX/Old Trash", "nested only as a last resort")
    }
}
