import XCTest
@testable import GreenScreenMail

/// Tests for the rename/legal scrub and the release-readiness fixes
/// (2026-11-26). Every feature ships with a test naming it.
final class ReleaseReadinessTests: XCTestCase {

    // MARK: Brand / legal scrub (feature: rename to GreenScreen Mail, no third-party marks)

    /// Words that must never appear in user-visible text: other companies'
    /// product names, model numbers and slogans. Matched case-insensitively.
    static let forbidden = ["profs", "professional office system", "ibm", "3270", "3279", "3090",
                            "vm/cms", "eudora", "aol", "got mail"]

    private func assertClean(_ text: String, _ where_: String, file: StaticString = #filePath, line: UInt = #line) {
        let lower = text.lowercased()
        for word in Self.forbidden where lower.contains(word) {
            XCTFail("‘\(word)’ found in \(where_): \(text)", file: file, line: line)
        }
    }

    func testBrandHasNoThirdPartyMarks() {
        XCTAssertEqual(Brand.name, "GreenScreen Mail")
        for s in [Brand.name, Brand.headerWide, Brand.headerNarrow, Brand.todosFile,
                  Brand.contactsFile, Brand.keychainService] { assertClean(s, "Brand") }
    }

    func testSoundLabelsFilesAndSpokenTextHaveNoThirdPartyMarks() {
        for s in MailSound.allCases {
            assertClean(s.label, "sound label \(s)")
            assertClean(s.rawValue, "sound id \(s)")
            if let r = s.resourceName { assertClean(r, "sound file \(s)") }
        }
        assertClean(MailSoundPlayer.spokenText, "spoken new-mail text")
    }

    func testDemoMailboxHasNoThirdPartyMarks() {
        for m in DemoMailbox.messages() {
            assertClean(m.from, "demo From"); assertClean(m.subject, "demo Subject")
            assertClean(m.bodyText ?? "", "demo body \(m.uid)")
        }
    }

    func testBuiltAppDisplayNameAndBundleID() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "GreenScreen Mail")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.jamesbaker.greenscreenmail")
        // Export compliance answered in the binary: standard OS TLS only.
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
    }

    // MARK: Reply threading (feature: replies carry In-Reply-To / References)

    func testParseHeaderResponseCapturesMessageID() {
        let resp = "* 1 FETCH (UID 7 FLAGS () BODY[HEADER.FIELDS (FROM TO SUBJECT DATE MESSAGE-ID)] {120}\r\nFrom: a@b.c\r\nSubject: Hi\r\nMessage-ID: <abc123@mail.example.com>\r\nDate: Mon, 24 Nov 2026 10:00:00 +0000\r\n)\r\nA003 OK done\r\n"
        let msgs = IMAPClient.parseHeaderResponse(resp)
        XCTAssertEqual(msgs.first?.messageID, "<abc123@mail.example.com>")
    }

    func testReplyPrefillThreadsToOriginal() {
        var m = MailMessage(uid: 1, from: "Alice <alice@example.com>", subject: "Lunch?")
        m.messageID = "<orig@example.com>"
        let p = ComposePrefill.reply(to: m, quoting: "line one\nline two")
        XCTAssertEqual(p.to, "alice@example.com")
        XCTAssertEqual(p.subject, "Re: Lunch?")
        XCTAssertEqual(p.inReplyTo, "<orig@example.com>")
        XCTAssertTrue(p.body.contains("> line one"))
        // Re: is not stacked on an existing reply.
        m.subject = "RE: Lunch?"
        XCTAssertEqual(ComposePrefill.reply(to: m, quoting: "").subject, "RE: Lunch?")
    }

    // MARK: Outgoing header safety (feature: RFC 2047 subjects, no header injection)

    func testNonASCIISubjectIsEncodedWord() {
        let msg = OutgoingMessage(from: "me@example.com", to: ["a@x.com"], subject: "Café ☕ plans", body: "x")
        let raw = msg.rfc822(date: Date(timeIntervalSince1970: 0), messageID: "<t@x>")
        let subjectLine = raw.components(separatedBy: "\r\n").first { $0.hasPrefix("Subject: ") } ?? ""
        XCTAssertTrue(subjectLine.hasPrefix("Subject: =?UTF-8?B?"), subjectLine)
        XCTAssertTrue(subjectLine.allSatisfy(\.isASCII))
        // Round-trips through our own decoder.
        XCTAssertEqual(MIME.decodeHeader(String(subjectLine.dropFirst("Subject: ".count))), "Café ☕ plans")
        // Plain ASCII stays readable.
        let ascii = OutgoingMessage(from: "me@example.com", to: ["a@x.com"], subject: "Hello", body: "x")
        XCTAssertTrue(ascii.rfc822().contains("\r\nSubject: Hello\r\n"))
    }

    func testHeaderInjectionIsBlocked() {
        let msg = OutgoingMessage(from: "me@example.com", to: ["a@x.com"],
                                  subject: "Hi\r\nBcc: victim@evil.com", body: "x")
        let raw = msg.rfc822(date: Date(timeIntervalSince1970: 0), messageID: "<t@x>")
        let headers = raw.components(separatedBy: "\r\n\r\n").first ?? ""
        XCTAssertFalse(headers.components(separatedBy: "\r\n").contains { $0.hasPrefix("Bcc:") })
    }
}
