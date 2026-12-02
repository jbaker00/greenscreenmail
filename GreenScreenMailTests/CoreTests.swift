import XCTest
@testable import GreenScreenMail

final class CoreTests: XCTestCase {
    func testParseDue() throws {
        XCTAssertFalse(try DueStatus.parseDue("TODAY").isEmpty)
        XCTAssertFalse(try DueStatus.parseDue("+3").isEmpty)
        XCTAssertEqual(try DueStatus.parseDue("2026-11-25"), "2026-11-25")
        XCTAssertEqual(try DueStatus.parseDue(""), "")
        XCTAssertThrowsError(try DueStatus.parseDue("next week"))
    }
    func testDueStatusOverdue() {
        let old = TodoItem(id: 1, title: "x", pri: "B", due: "2000-01-01", cat: "G", done: false)
        XCTAssertEqual(DueStatus.status(of: old).label, "OVERDUE")
        XCTAssertEqual(DueStatus.status(of: old).severity, 2)
        var done = old; done.done = true
        XCTAssertEqual(DueStatus.status(of: done).severity, 0)
    }
    func testMIMEEncodeWord() {
        XCTAssertEqual(MIME.decodeHeader("=?UTF-8?B?SGVsbG8gV29ybGQ=?="), "Hello World")
        XCTAssertEqual(MIME.decodeHeader("Plain subject"), "Plain subject")
    }
    func testPlainTextBase64() {
        let raw = "From: a@b.c\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\nSGVsbG8="
        XCTAssertEqual(MIME.plainText(fromRFC822: raw), "Hello")
    }
    func testParseHeaderResponse() {
        let resp = "* 1 FETCH (UID 42 FLAGS (\\Seen) RFC822.SIZE 999 BODY[HEADER.FIELDS (FROM TO SUBJECT DATE)] {80}\r\nFrom: Alice <a@b.c>\r\nTo: bob@b.c\r\nSubject: =?UTF-8?B?SGk=?=\r\nDate: Mon, 24 Nov 2026 10:00:00 +0000\r\n)\r\nA003 OK done\r\n"
        let msgs = IMAPClient.parseHeaderResponse(resp)
        XCTAssertEqual(msgs.count, 1)
        XCTAssertEqual(msgs.first?.uid, 42)
        XCTAssertEqual(msgs.first?.subject, "Hi")
        XCTAssertTrue(msgs.first?.isSeen ?? false)
    }
}
