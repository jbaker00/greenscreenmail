import XCTest
@testable import GreenScreenMail

/// Message text that Gmail-style mail produced as blank/partial bodies (2026-11-27 report).
final class MessageBodyTests: XCTestCase {
    private func crlf(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "\r\n") }

    func testBodyLineStartingWithAIsNotCutOff() {
        let msg = crlf("Subject: hi\nContent-Type: text/plain\n\nHello\nAnd then more text\nAll the way to the end\n")
        let resp = "* 1 FETCH (UID 7 BODY[] {\(msg.utf8.count)}\r\n" + msg + ")\r\nA012 OK FETCH completed\r\n"
        let body = IMAPClient.extractBody(fromFetchResponse: resp)
        XCTAssertTrue(body.contains("All the way to the end"), body)
    }

    func testGmailMultipartAlternativeBase64() {
        let plain = Data("Your package has shipped.\nArriving Tuesday.".utf8).base64EncodedString(options: .lineLength76Characters)
        let msg = crlf("""
        From: Shop <shop@example.com>
        Subject: Shipped
        MIME-Version: 1.0
        Content-Type: multipart/alternative; boundary="000000000000a1b2c3d4"

        --000000000000a1b2c3d4
        Content-Type: text/plain; charset="UTF-8"
        Content-Transfer-Encoding: base64

        \(plain)
        --000000000000a1b2c3d4
        Content-Type: text/html; charset="UTF-8"
        Content-Transfer-Encoding: quoted-printable

        <div dir=3D"ltr">Your package has shipped.</div>
        --000000000000a1b2c3d4--
        """)
        let text = MIME.plainText(fromRFC822: msg)
        XCTAssertTrue(text.contains("Arriving Tuesday."), text)
    }

    func testTabFoldedBoundaryAndHTMLOnlyNewsletter() {
        let msg = crlf("""
        Subject: News
        Content-Type: multipart/related;
        \tboundary="b1"

        --b1
        Content-Type: text/html; charset=utf-8

        <html><head><style>.x{color:red} body{margin:0}</style><title>T</title></head>
        <body><table><tr><td>Big&nbsp;sale&#33; Save 20&#x25;</td></tr></table><p>Tom&apos;s &amp; Co</p></body></html>
        --b1
        Content-Type: image/png
        Content-Disposition: attachment; filename="a.png"
        Content-Transfer-Encoding: base64

        iVBORw0KGgo=
        --b1--
        """)
        let text = MIME.plainText(fromRFC822: msg)
        XCTAssertTrue(text.contains("Big sale! Save 20%"), text)
        XCTAssertTrue(text.contains("Tom's & Co"), text)
        XCTAssertFalse(text.contains("color:red"), text)
        XCTAssertFalse(text.contains("<"), text)
    }

    func testPlainTextKeepsLineBreaks() {
        let msg = crlf("Content-Type: text/plain\n\nline one\nline two\n")
        XCTAssertEqual(MIME.plainText(fromRFC822: msg).components(separatedBy: "\r\n").filter { !$0.isEmpty }.count, 2)
    }

    func testGateRunsOneAtATime() async {
        let gate = AsyncGate()
        actor Log { var events: [String] = []; func add(_ e: String) { events.append(e) } }
        let log = Log()
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<5 {
                g.addTask {
                    await gate.acquire()
                    await log.add("in\(i)"); try? await Task.sleep(nanoseconds: 2_000_000); await log.add("out\(i)")
                    await gate.release()
                }
            }
        }
        let ev = await log.events
        XCTAssertEqual(ev.count, 10)
        for k in stride(from: 0, to: 10, by: 2) {   // every "in" is followed by its own "out"
            XCTAssertEqual(ev[k].dropFirst(2), ev[k + 1].dropFirst(3))
        }
    }
}

/// Opt-in: needs GSM_TEST_IMAP_HOST/GSM_TEST_IMAP_PASS and GSM-BODY-* test messages in that server's INBOX.
final class LiveBodyTests: XCTestCase {
    func testConcurrentBodyLoadsDoNotMixUp() async throws {
        guard let pass = ProcessInfo.processInfo.environment["GSM_TEST_IMAP_PASS"], !pass.isEmpty else { throw XCTSkip("set GSM_TEST_IMAP_PASS") }
        let c = IMAPClient()
        try await c.connect(host: ProcessInfo.processInfo.environment["GSM_TEST_IMAP_HOST"] ?? "testserver.local", port: 143, useTLS: false)
        try await c.login(username: "mailtest", password: pass)
        try await c.select("INBOX")
        let uids = try await c.uidSearch("SUBJECT \"GSM-BODY\"")
        XCTAssertGreaterThanOrEqual(uids.count, 3)
        let headers = try await c.fetchHeaders(uids: uids)
        // Fire every body fetch at once, like the conversation view does.
        let bodies = await withTaskGroup(of: (UInt32, String).self) { g -> [UInt32: String] in
            for u in uids { g.addTask { (u, (try? await c.fetchBody(uid: u)) ?? "ERROR") } }
            var out: [UInt32: String] = [:]; for await (u, b) in g { out[u] = b }; return out
        }
        for h in headers {
            let n = h.subject.components(separatedBy: "GSM-BODY-").last ?? "?"
            XCTAssertTrue(bodies[h.uid]?.contains("MARKER-\(n) end") == true, "uid \(h.uid): \(bodies[h.uid] ?? "nil")")
        }
        await c.logout()
    }
}

final class ProviderDetectTests: XCTestCase {
    func testWellKnownDomainsPickTheirPreset() {
        XCTAssertEqual(MailAccount.preset(forEmail: "me@Hotmail.com")?.host, "outlook.office365.com")
        XCTAssertEqual(MailAccount.preset(forEmail: "me@me.com")?.host, "imap.mail.me.com")
        XCTAssertEqual(MailAccount.preset(forEmail: "me@gmail.com")?.host, "imap.gmail.com")
        XCTAssertNil(MailAccount.preset(forEmail: "me@mycompany.com"))
        XCTAssertNil(MailAccount.preset(forEmail: "me@"))
        XCTAssertEqual(MailAccount.defaultSMTPHost(forIMAPHost: "imap.aol.com"), "smtp.aol.com", "Custom setup still gets the right sending server")
    }

    /// Yahoo/AOL dropped for 1.0 (2026-11-28): no preset button, and their addresses get a plain "not supported yet" note.
    func testYahooAndAOLNotOfferedIn1_0() {
        XCTAssertFalse(MailAccount.presets.contains { $0.name == "Yahoo" || $0.name == "AOL" })
        XCTAssertNil(MailAccount.preset(forEmail: "me@yahoo.com"))
        XCTAssertNil(MailAccount.preset(forEmail: "me@aol.com"))
        XCTAssertEqual(MailAccount.unsupportedProvider(forEmail: "me@yahoo.co.uk"), "Yahoo")
        XCTAssertEqual(MailAccount.unsupportedProvider(forEmail: "me@ymail.com"), "Yahoo")
        XCTAssertEqual(MailAccount.unsupportedProvider(forEmail: "me@AOL.com"), "AOL")
        XCTAssertNil(MailAccount.unsupportedProvider(forEmail: "me@gmail.com"))
    }
}

final class AttachmentListTests: XCTestCase {
    func testAttachmentNamesAreListed() {
        let msg = """
        Content-Type: multipart/mixed; boundary="mx"

        --mx
        Content-Type: text/plain

        See attached.
        --mx
        Content-Type: application/pdf; name="Q4 budget.pdf"
        Content-Disposition: attachment; filename="Q4 budget.pdf"
        Content-Transfer-Encoding: base64

        JVBERi0xLjQKJcfsj6IKNSAwIG9iago8PC9MZW5ndGggNiAwIFIvRmlsdGVyIC9GbGF0ZURlY29kZT4+
        --mx--
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let a = MIME.attachments(fromRFC822: msg)
        XCTAssertEqual(a.map(\.name), ["Q4 budget.pdf"])
        XCTAssertTrue(MIME.attachmentSummary(fromRFC822: msg).contains("Q4 budget.pdf"))
        XCTAssertEqual(MIME.plainText(fromRFC822: msg).trimmingCharacters(in: .whitespacesAndNewlines), "See attached.")
        XCTAssertEqual(MIME.attachmentSummary(fromRFC822: "Content-Type: text/plain\r\n\r\nhi"), "")
    }
}
