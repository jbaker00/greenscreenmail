import XCTest
@testable import GreenScreenMail

/// Fixes from claudeSecRev.md / geminiSecRev.md (2026-11-29).
final class SecurityFixesTests: XCTestCase {
    // H1/C1: invalid base64 encoded-word must not hang.
    func testDecodeHeaderInvalidBase64Terminates() {
        XCTAssertEqual(MIME.decodeHeader("Hello =?utf-8?B?!!!?= world"), "Hello =?utf-8?B?!!!?= world")
        XCTAssertEqual(MIME.decodeHeader("=?UTF-8?B?SGVsbG8=?= there"), "Hello there")
    }
    // G6: '>' before '<' must not crash; envelope rejects injection.
    func testSplitAddressesReversedBracketsDoNotCrash() {
        XCTAssertEqual(OutgoingMessage.splitAddresses("Foo > Bar <a@b.com>"), ["a@b.com"])
    }
    func testEnvelopeAddressRejectsInjection() {
        XCTAssertThrowsError(try SMTPClient.envelopeAddress("me@x.com> BODY=8BITMIME"))
        XCTAssertThrowsError(try SMTPClient.envelopeAddress("me @x.com"))
        XCTAssertEqual(try? SMTPClient.envelopeAddress("Me <me@x.com>"), "me@x.com")
    }
    func testStartTLSRequiresExactToken() {
        XCTAssertTrue(SMTPClient.advertisesStartTLS(["250-STARTTLS"]))
        XCTAssertFalse(SMTPClient.advertisesStartTLS(["250-X-NOSTARTTLS"]))
    }
    // G5: IMAP escaping strips CR/LF/control.
    func testEscapedStripsControls() {
        let e = IMAPClient.escapedForTest("a\r\nBcc: x\"y\\z")
        XCTAssertFalse(e.contains("\r") || e.contains("\n"))
        XCTAssertTrue(e.contains("\\\""))
    }
    // M1/G7: subject text cannot spoof a FETCH row; oversized UID skipped.
    func testParseHeaderResponseIgnoresSubjectSpoofAndBadUID() {
        let resp = "* 1 FETCH (UID 7 FLAGS (\\Seen) RFC822.SIZE 10 BODY[HEADER.FIELDS (FROM SUBJECT)] {50}\r\nFrom: a@b.c\r\nSubject: x * 9 FETCH (UID 999 \\Flagged hi\r\n)\r\nA003 OK\r\n"
        let msgs = IMAPClient.parseHeaderResponse(resp)
        XCTAssertEqual(msgs.count, 1)
        XCTAssertEqual(msgs.first?.uid, 7)
        XCTAssertTrue(msgs.first?.isSeen == true)
        XCTAssertFalse(msgs.first?.isFlagged == true)
        let bad = "* 1 FETCH (UID 99999999999 FLAGS () {5}\r\nFrom: a@b.c\r\n)\r\nA003 OK\r\n"
        XCTAssertTrue(IMAPClient.parseHeaderResponse(bad).isEmpty)
    }
    // H2: plaintext only for local/private hosts.
    func testPlaintextOnlyForLocalHosts() {
        XCTAssertTrue(IMAPClient.isLocalOrPrivateHost("testserver.local"))
        XCTAssertTrue(IMAPClient.isLocalOrPrivateHost("192.168.1.5"))
        XCTAssertFalse(IMAPClient.isLocalOrPrivateHost("imap.gmail.com"))
    }
    // MIME depth / empty boundary guards terminate.
    func testMultipartGuardsTerminate() {
        XCTAssertEqual(MIME.plainText(fromRFC822: "Content-Type: multipart/mixed; boundary=\r\n\r\n--\r\n\r\nx"), MIME.plainText(fromRFC822: "Content-Type: multipart/mixed; boundary=\r\n\r\n--\r\n\r\nx"))
    }
}
