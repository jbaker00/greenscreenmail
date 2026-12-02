import XCTest
@testable import GreenScreenMail

/// Feature: conversation (threaded) view — inbox groups a conversation into
/// one row; the thread screen shows every message oldest → newest.
final class ConversationViewTests: XCTestCase {
    private func msg(_ uid: UInt32, _ subject: String, id: String?, inReplyTo: String? = nil,
                     refs: [String] = [], daysAgo: Double, seen: Bool = true, from: String = "a@x.com") -> MailMessage {
        var m = MailMessage(uid: uid, from: from, subject: subject,
                            date: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86400), isSeen: seen)
        m.messageID = id; m.inReplyTo = inReplyTo; m.references = refs
        return m
    }

    func testIdsParsing() {
        XCTAssertEqual(MailThreader.ids(in: "<a@x> <b@y>\r\n <c@z>"), ["<a@x>", "<b@y>", "<c@z>"])
        XCTAssertEqual(MailThreader.ids(in: "garbage"), [])
    }

    func testParseHeaderResponseCapturesThreadHeaders() {
        let resp = "* 1 FETCH (UID 9 FLAGS () BODY[HEADER.FIELDS (FROM TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO REFERENCES)] {200}\r\nFrom: a@b.c\r\nSubject: Re: Hi\r\nMessage-ID: <m3@x>\r\nIn-Reply-To: <m2@x>\r\nReferences: <m1@x>\r\n <m2@x>\r\nDate: Mon, 24 Nov 2026 10:00:00 +0000\r\n)\r\nA003 OK done\r\n"
        let m = IMAPClient.parseHeaderResponse(resp).first
        XCTAssertEqual(m?.inReplyTo, "<m2@x>")
        XCTAssertEqual(m?.references, ["<m1@x>", "<m2@x>"])
    }

    func testGroupsByHeadersAndOrdersNewestThreadFirst() {
        let a1 = msg(1, "Lunch", id: "<a1@x>", daysAgo: 5)
        let a2 = msg(2, "Re: Lunch", id: "<a2@x>", inReplyTo: "<a1@x>", daysAgo: 4, seen: false)
        let a3 = msg(3, "Re: Lunch", id: "<a3@x>", refs: ["<a1@x>", "<a2@x>"], daysAgo: 1)
        let b = msg(4, "Invoice", id: "<b@x>", daysAgo: 2)
        let threads = MailThreader.threads([b, a3, a1, a2])
        XCTAssertEqual(threads.count, 2)
        XCTAssertEqual(threads[0].messages.map(\.uid), [1, 2, 3], "oldest → newest inside a thread")
        XCTAssertEqual(threads[0].latest.uid, 3)
        XCTAssertEqual(threads[0].unreadCount, 1)
        XCTAssertEqual(threads[1].messages.map(\.uid), [4])
    }

    func testMissingParentStillJoinsViaSharedReference() {
        // Root is outside the loaded 50 — both replies reference it.
        let r1 = msg(1, "Re: Plan", id: "<r1@x>", inReplyTo: "<root@x>", daysAgo: 2)
        let r2 = msg(2, "Re: Plan", id: "<r2@x>", refs: ["<root@x>"], daysAgo: 1)
        XCTAssertEqual(MailThreader.threads([r1, r2]).count, 1)
    }

    func testSubjectFallbackOnlyForReplies() {
        // No threading headers (some servers strip them): a "Re:" joins its base subject...
        let orig = msg(1, "Budget", id: nil, daysAgo: 3)
        let re = msg(2, "RE: Budget", id: nil, daysAgo: 1)
        XCTAssertEqual(MailThreader.threads([orig, re]).count, 1)
        // ...but two unrelated non-replies with the same generic subject stay apart.
        let h1 = msg(3, "Hello", id: "<h1@x>", daysAgo: 3)
        let h2 = msg(4, "Hello", id: "<h2@x>", daysAgo: 1)
        XCTAssertEqual(MailThreader.threads([h1, h2]).count, 2)
    }

    func testNormalizedSubject() {
        XCTAssertEqual(MailThreader.baseSubject("Re: Fwd: RE: AW: Budget  "), "budget")
        XCTAssertEqual(MailThreader.baseSubject("Fw: [List] Hi"), "[list] hi")
    }

    func testDemoMessagesAreSeparateThreads() {
        XCTAssertEqual(MailThreader.threads(DemoMailbox.messages()).count, 4)
    }

}
