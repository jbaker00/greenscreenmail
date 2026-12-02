import XCTest
@testable import GreenScreenMail

final class FeatureTests: XCTestCase {
    // MARK: Demo mailbox (feature: 4 guide emails)
    func testDemoMailboxHasFourInstructionMessages() {
        let msgs = DemoMailbox.messages()
        XCTAssertEqual(msgs.count, 4)
        XCTAssertEqual(Set(msgs.map(\.uid)).count, 4)
        for m in msgs {
            XCTAssertFalse(m.subject.isEmpty)
            XCTAssertFalse((m.bodyText ?? "").isEmpty, "demo message \(m.uid) must carry its instructions as body")
        }
        XCTAssertTrue(msgs[0].subject.contains("Welcome"))
        XCTAssertTrue(msgs[1].subject.lowercased().contains("replying"))
    }

    @MainActor
    func testMailStoreStartsInDemoWithVisibleMessages() {
        // Regression: the inbox must show the 4 demo messages even with no
        // account configured (a "no account yet" branch once hid them).
        let store = MailStore()
        XCTAssertTrue(store.isDemo)
        XCTAssertEqual(store.messages.count, 4)
        XCTAssertEqual(store.folders, [DemoMailbox.folderName])
    }

    // MARK: Address book (feature: contacts)
    func testContactParseDisplayAndBare() {
        let c = Contact.parse("Alice in Systems <alice@example.com>")
        XCTAssertEqual(c?.name, "Alice in Systems")
        XCTAssertEqual(c?.email, "alice@example.com")
        XCTAssertEqual(Contact.parse("bob@example.com")?.email, "bob@example.com")
        XCTAssertNil(Contact.parse("not an address"))
        XCTAssertNil(Contact.parse(""))
    }

    @MainActor
    func testAddressBookAddDedupeMatchDelete() {
        let book = AddressBookStore()
        let before = book.contacts.count
        let saved = book.add(name: "Test Person", email: "TEST@Example.com", note: "unit")
        XCTAssertNotNil(saved)
        XCTAssertEqual(saved?.email, "test@example.com")
        book.add(name: "Test P.", email: "test@example.com")   // dedupe by email, updates name
        XCTAssertEqual(book.contacts.filter { $0.email == "test@example.com" }.count, 1)
        XCTAssertEqual(book.contacts.first { $0.email == "test@example.com" }?.name, "Test P.")
        XCTAssertTrue(book.matching("test p").contains { $0.email == "test@example.com" })
        XCTAssertTrue(book.matching("example").contains { $0.email == "test@example.com" })
        if let s = saved { book.delete(s) }
        XCTAssertEqual(book.contacts.count, before)
        XCTAssertNil(book.add(name: "Bad", email: "no-at-sign"))
    }

    // MARK: SMTP / compose (feature: create & send email)
    func testOutgoingRFC822HeadersAndBody() {
        let msg = OutgoingMessage(from: "me@example.com", to: ["a@x.com", "b@x.com"], cc: ["c@x.com"],
                                  subject: "Hi", body: "Hello body", inReplyTo: "<orig@x.com>")
        let raw = msg.rfc822(date: Date(timeIntervalSince1970: 0), messageID: "<test@x.com>")
        XCTAssertTrue(raw.contains("From: me@example.com"))
        XCTAssertTrue(raw.contains("To: a@x.com, b@x.com"))
        XCTAssertTrue(raw.contains("Cc: c@x.com"))
        XCTAssertTrue(raw.contains("In-Reply-To: <orig@x.com>"))
        XCTAssertTrue(raw.contains("Message-ID: <test@x.com>"))
        let body = raw.components(separatedBy: "\r\n\r\n").last ?? ""
        let decoded = Data(base64Encoded: body.filter { !$0.isWhitespace }).flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(decoded, "Hello body")
    }
    func testSplitAddresses() {
        XCTAssertEqual(OutgoingMessage.splitAddresses("Alice <a@x.com>, bob@y.com; junk"),
                       ["a@x.com", "bob@y.com"])
        XCTAssertEqual(OutgoingMessage.splitAddresses(""), [])
    }
    func testSMTPRejectsUnknownPort() async {
        do {
            try await SMTPClient().send(OutgoingMessage(from: "a@x.com", to: ["b@y.com"], subject: "s", body: "b"),
                                        host: "localhost", port: 110, username: "a@x.com", password: "x")
            XCTFail("port 110 must be rejected")
        } catch let e as SMTPError {
            if case .unsupportedPort(110) = e {} else { XCTFail("wrong SMTPError: \(e)") }
        } catch { XCTFail("wrong error type: \(error)") }
    }

    // MARK: Account migration (feature: SMTP fields on old saved accounts)
    func testOldAccountJSONDecodesWithSMTPDefaults() throws {
        let old = #"{"host":"imap.mail.me.com","port":993,"useTLS":true,"username":"me@icloud.com","folder":"INBOX"}"#
        let a = try JSONDecoder().decode(MailAccount.self, from: Data(old.utf8))
        XCTAssertEqual(a.smtpHost, "smtp.mail.me.com")
        XCTAssertEqual(a.smtpPort, 465)
        XCTAssertEqual(MailAccount.defaultSMTPHost(forIMAPHost: "imap.gmail.com"), "smtp.gmail.com")
        XCTAssertEqual(MailAccount.defaultSMTPHost(forIMAPHost: "outlook.office365.com"), "smtp.office365.com")
    }

    // MARK: IMAP folders (feature: delete/archive plumbing)
    func testParseListAndSpecialFolders() {
        let resp = "* LIST (\\HasNoChildren) \"/\" INBOX\r\n* LIST (\\HasChildren) \"/\" Archive\r\n* LIST (\\HasNoChildren) \"/\" Trash\r\nA001 OK done\r\n"
        XCTAssertEqual(IMAPClient.parseListResponse(resp), ["INBOX", "Archive", "Trash"])
        XCTAssertEqual(IMAPClient.specialFolder(["INBOX", "Archive"], matching: ["archive", "all mail"]), "Archive")
        XCTAssertEqual(IMAPClient.specialFolder(["INBOX", "Deleted Items"], matching: ["trash", "deleted", "bin"]), "Deleted Items")
        XCTAssertNil(IMAPClient.specialFolder(["INBOX"], matching: ["trash"]))
    }

    // MARK: MIME extras (feature support: reply quoting / bodies)
    func testQEncodingAndMultipartPreference() {
        XCTAssertEqual(MIME.decodeHeader("=?UTF-8?Q?Hello_World?="), "Hello World")
        let raw = "Content-Type: multipart/alternative; boundary=\"B\"\r\n\r\n--B\r\nContent-Type: text/plain\r\n\r\nplain text\r\n--B\r\nContent-Type: text/html\r\n\r\n<p>html</p>\r\n--B--\r\n"
        XCTAssertTrue(MIME.plainText(fromRFC822: raw).contains("plain text"))
    }
    func testDueAliasesAndBadDates() throws {
        XCTAssertEqual(try DueStatus.parseDue("+0"), try DueStatus.parseDue("TODAY"))
        XCTAssertThrowsError(try DueStatus.parseDue("+x"))
        XCTAssertThrowsError(try DueStatus.parseDue("2026-13-40"))
        let today = TodoItem(id: 9, title: "t", pri: "B", due: (try DueStatus.parseDue("TODAY")), cat: "G")
        XCTAssertEqual(DueStatus.status(of: today).severity, 1)
    }

    @MainActor
    func testTodoSortingOrder() {
        let store = TodoStore()
        store.items = [
            TodoItem(id: 1, title: "low", pri: "C", due: "2030-01-01", cat: "G"),
            TodoItem(id: 2, title: "high", pri: "A", due: "2030-01-02", cat: "G"),
            TodoItem(id: 3, title: "done high", pri: "A", due: "2020-01-01", cat: "G", done: true),
        ]
        XCTAssertEqual(store.sorted().map(\.id), [2, 1, 3])
        XCTAssertEqual(store.sorted(includeDone: false).map(\.id), [2, 1])
    }
}

final class MailSoundTests: XCTestCase {
    func testSoundOptionsAndResources() {
        XCTAssertEqual(MailSound.allCases.count, 5)
        XCTAssertEqual(MailSound(rawValue: "spoken")?.label.contains("device voice"), true)
        // Every tone option must resolve to a bundled wav in the built app.
        for s in MailSound.allCases {
            guard let name = s.resourceName else { continue }
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "wav"), "missing \(name).wav")
        }
    }
    func testSoundStoreRoundTrip() {
        MailSoundStore.selected = .terminalBeep
        XCTAssertEqual(MailSoundStore.selected, .terminalBeep)
        MailSoundStore.selected = .twoToneDrop
    }
}

final class SharedSettingsTests: XCTestCase {
    @MainActor
    func testSaveAccountSharedByBothSettingsSurfaces() {
        let store = MailStore()
        var a = MailAccount()
        a.host = "testserver.local"; a.port = 143; a.useTLS = false
        a.username = "settings-test@example.com"; a.folder = "INBOX"
        store.saveAccount(a, password: "secret1")
        XCTAssertEqual(KeychainStore.password(account: "settings-test@example.com"), "secret1")
        store.saveAccount(a, password: "")
        XCTAssertEqual(KeychainStore.password(account: "settings-test@example.com"), "secret1")
        KeychainStore.deletePassword(account: "settings-test@example.com")
    }
}

final class FolderResolutionTests: XCTestCase {
    @MainActor
    func testResolveFolderFallsBackToInbox() {
        // Regression: DEMO INBOX got saved as the account folder and SELECT failed.
        XCTAssertEqual(MailStore.resolveFolder(selected: "DEMO INBOX", available: ["INBOX", "Trash"]), "INBOX")
        XCTAssertEqual(MailStore.resolveFolder(selected: "Trash", available: ["INBOX", "Trash"]), "Trash")
        XCTAssertEqual(MailStore.resolveFolder(selected: "INBOX", available: ["INBOX"]), "INBOX")
        XCTAssertEqual(MailStore.resolveFolder(selected: "", available: []), "INBOX")
    }
}
