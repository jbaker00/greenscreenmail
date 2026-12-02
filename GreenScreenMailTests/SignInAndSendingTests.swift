import XCTest
@testable import GreenScreenMail

/// Scripted SMTP server: `respond` maps each line the client writes to the server's reply.
final class FakeSMTPTransport: SMTPTransport, @unchecked Sendable {
    var written: [String] = []
    var events: [String] = []          // "write:<cmd>" / "starttls"
    private var pending: [Data] = []
    let greeting: String
    let respond: (String) -> String?
    init(greeting: String = "220 fake ready\r\n", respond: @escaping (String) -> String?) {
        self.greeting = greeting; self.respond = respond
    }
    func open() async throws { pending.append(Data(greeting.utf8)) }
    func write(_ data: Data) async throws {
        let text = String(decoding: data, as: UTF8.self)
        if text.hasSuffix("\r\n.\r\n") {          // the message body after DATA
            written.append("."); events.append("write:<message>")
            if let r = respond(".") { pending.append(Data(r.utf8)) }
            return
        }
        let line = text.replacingOccurrences(of: "\r\n", with: "")   // "\r\n" is one Character in Swift
        written.append(line); events.append("write:" + line)
        if let r = respond(line) { pending.append(Data(r.utf8)) }
    }
    func read() async throws -> Data { pending.isEmpty ? Data() : pending.removeFirst() }
    func startTLS() async throws { events.append("starttls") }
    func close() {}
}

final class SignInAndSendingTests: XCTestCase {
    private let msg = OutgoingMessage(from: "me@outlook.com", to: ["you@example.com"], subject: "Hi", body: "Body")

    private func client(_ t: FakeSMTPTransport) -> SMTPClient {
        let c = SMTPClient(); c.makeTransport = { _, _, _ in t }; return c
    }

    // MARK: SMTP 587 / STARTTLS

    func testPort587UpgradesBeforeSigningIn() async throws {
        let t = FakeSMTPTransport { line in
            switch true {
            case line.hasPrefix("EHLO"): return "250-fake\r\n250-STARTTLS\r\n250 AUTH LOGIN XOAUTH2\r\n"
            case line == "STARTTLS": return "220 go ahead\r\n"
            case line.hasPrefix("AUTH XOAUTH2"): return "235 ok\r\n"
            case line.hasPrefix("MAIL FROM"), line.hasPrefix("RCPT TO"): return "250 ok\r\n"
            case line == "DATA": return "354 send\r\n"
            case line == ".": return "250 queued\r\n"
            case line == "QUIT": return "221 bye\r\n"
            default: return nil
            }
        }
        try await client(t).send(msg, host: "smtp.office365.com", port: 587, username: "me@outlook.com",
                                 credential: .oauth(accessToken: "tok"))
        let tls = try XCTUnwrap(t.events.firstIndex(of: "starttls"))
        let auth = try XCTUnwrap(t.events.firstIndex { $0.hasPrefix("write:AUTH") })
        XCTAssertLessThan(tls, auth, "credentials must only go out after TLS is up")
        XCTAssertEqual(t.written.filter { $0.hasPrefix("EHLO") }.count, 2, "must re-greet after STARTTLS")
    }

    func testPort587RefusesWhenServerHasNoSTARTTLS() async {
        let t = FakeSMTPTransport { $0.hasPrefix("EHLO") ? "250-fake\r\n250 AUTH LOGIN\r\n" : "250 ok\r\n" }
        do {
            try await client(t).send(msg, host: "h", port: 587, username: "u", password: "secret")
            XCTFail("must refuse")
        } catch SMTPError.startTLSRefused {
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertFalse(t.written.contains { $0.hasPrefix("AUTH") || $0.contains(Data("secret".utf8).base64EncodedString()) })
    }

    func testPort587RefusesWhenSTARTTLSRejected() async {
        let t = FakeSMTPTransport { line in
            if line.hasPrefix("EHLO") { return "250-fake\r\n250 STARTTLS\r\n" }
            if line == "STARTTLS" { return "454 TLS not available\r\n" }
            return "250 ok\r\n"
        }
        do {
            try await client(t).send(msg, host: "h", port: 587, username: "u", password: "secret")
            XCTFail("must refuse")
        } catch SMTPError.startTLSRefused {
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertFalse(t.events.contains("starttls"))
        XCTAssertFalse(t.written.contains { $0.hasPrefix("AUTH") })
    }

    func testLinesSentBeforeTLSAreDiscarded() async {
        // A man-in-the-middle appends "235" before TLS; the client must not treat it as a reply after the upgrade.
        var ehlo = 0
        let t = FakeSMTPTransport { line in
            if line.hasPrefix("EHLO") { ehlo += 1; return ehlo == 1 ? "250 STARTTLS\r\n" : "250 ok\r\n" }
            if line == "STARTTLS" { return "220 go\r\n235 injected\r\n" }
            if line.hasPrefix("AUTH LOGIN") { return "334 VXNlcm5hbWU6\r\n" }
            if line == "QUIT" { return "221 bye\r\n" }
            return "535 no\r\n"
        }
        do {
            try await client(t).send(msg, host: "h", port: 587, username: "u", password: "p")
            XCTFail("must fail on 535, not be fooled by the injected 235")
        } catch {}
        XCTAssertFalse(t.written.contains { $0.hasPrefix("MAIL FROM") }, "the pre-TLS 235 must not count as a successful sign-in")
    }

    func testPort465NeverSendsSTARTTLS() async throws {
        let t = FakeSMTPTransport { line in
            switch true {
            case line.hasPrefix("EHLO"): return "250 AUTH LOGIN\r\n"
            case line == "AUTH LOGIN", line.hasPrefix("dQ=="): return "334 x\r\n"
            case line.hasPrefix("AUTH"): return "334 x\r\n"
            case line == Data("p".utf8).base64EncodedString(): return "235 ok\r\n"
            case line.hasPrefix("MAIL"), line.hasPrefix("RCPT"): return "250 ok\r\n"
            case line == "DATA": return "354 go\r\n"
            case line == ".": return "250 ok\r\n"
            case line == "QUIT": return "221 bye\r\n"
            default: return "334 x\r\n"
            }
        }
        try await client(t).send(msg, host: "h", port: 465, username: "u", password: "p")
        XCTAssertFalse(t.written.contains("STARTTLS"))
        XCTAssertFalse(t.events.contains("starttls"))
    }

    func testXOAuth2RejectedTokenFinishesExchange() async {
        let t = FakeSMTPTransport { line in
            if line.hasPrefix("EHLO") { return "250 STARTTLS\r\n" }
            if line == "STARTTLS" { return "220 go\r\n" }
            if line.hasPrefix("AUTH XOAUTH2") { return "334 eyJzdGF0dXMiOiI0MDEifQ==\r\n" }
            if line.isEmpty { return "535 5.7.3 Authentication unsuccessful\r\n" }
            return nil
        }
        do {
            try await client(t).send(msg, host: "h", port: 587, username: "u", credential: .oauth(accessToken: "bad"))
            XCTFail("must fail")
        } catch SMTPError.authentication {
        } catch { XCTFail("wrong error \(error)") }
        XCTAssertTrue(t.written.contains(""), "client answers the error challenge with an empty line")
    }

    func testStartTLSPorts() {
        XCTAssertTrue(SMTPClient.usesStartTLS(port: 587))
        XCTAssertFalse(SMTPClient.usesStartTLS(port: 465))
    }

    // MARK: OAuth pieces

    func testXOAuth2Format() {
        let decoded = String(decoding: Data(base64Encoded: XOAuth2.initialResponse(user: "a@b.com", accessToken: "T"))!, as: UTF8.self)
        XCTAssertEqual(decoded, "user=a@b.com\u{1}auth=Bearer T\u{1}\u{1}")
    }

    func testPKCEChallengeMatchesRFC7636Vector() {
        XCTAssertEqual(OAuthMath.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertNotEqual(OAuthMath.randomURLSafe(), OAuthMath.randomURLSafe())
    }

    func testAuthorizeURLCarriesPKCEAndScopes() {
        let u = OAuthMath.authorizeURL(.microsoft, state: "S", challenge: "C", loginHint: "me@outlook.com")
        let q = Dictionary(uniqueKeysWithValues: URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["code_challenge_method"], "S256")
        XCTAssertEqual(q["state"], "S")
        XCTAssertEqual(q["login_hint"], "me@outlook.com")
        XCTAssertTrue(q["scope"]!.contains("IMAP.AccessAsUser.All"))
        XCTAssertTrue(q["scope"]!.contains("SMTP.Send"))
        XCTAssertTrue(q["scope"]!.contains("offline_access"))
        XCTAssertEqual(OAuthProvider.microsoft.callbackScheme, "msauth.com.jamesbaker.greenscreenmail")
    }

    func testCallbackChecksState() throws {
        let good = URL(string: "msauth.x://auth?code=abc&state=S")!
        XCTAssertEqual(try OAuthMath.code(fromCallback: good, expectedState: "S"), "abc")
        XCTAssertThrowsError(try OAuthMath.code(fromCallback: good, expectedState: "other"))
        XCTAssertThrowsError(try OAuthMath.code(fromCallback: URL(string: "msauth.x://auth?error=access_denied&state=S")!, expectedState: "S"))
    }

    func testTokenResponseParsing() throws {
        let payload = OAuthMath.base64url(Data(#"{"email":"me@outlook.com"}"#.utf8))
        let json = #"{"access_token":"A","refresh_token":"R","expires_in":3600,"id_token":"h.\#(payload).s"}"#
        let now = Date(timeIntervalSince1970: 1000)
        let t = try OAuthMath.parseTokenResponse(Data(json.utf8), now: now)
        XCTAssertEqual(t.accessToken, "A"); XCTAssertEqual(t.refreshToken, "R")
        XCTAssertEqual(t.expiry, now.addingTimeInterval(3600)); XCTAssertEqual(t.email, "me@outlook.com")
        // Refresh responses may omit refresh_token: keep the old one.
        let r = try OAuthMath.parseTokenResponse(Data(#"{"access_token":"B","expires_in":60}"#.utf8), previousRefresh: "R")
        XCTAssertEqual(r.refreshToken, "R")
        XCTAssertThrowsError(try OAuthMath.parseTokenResponse(Data(#"{"error":"invalid_grant"}"#.utf8)))
        XCTAssertThrowsError(try OAuthMath.parseTokenResponse(Data(#"{"access_token":"A"}"#.utf8)))
    }

    func testFormBodyEncodesReservedCharacters() {
        XCTAssertEqual(String(decoding: OAuthMath.formBody([("a", "x y&z=1+2")]), as: UTF8.self), "a=x%20y%26z%3D1%2B2")
    }

    func testGoogleSignInStaysOffUntilApproved() {
        XCTAssertFalse(OAuthConfig.googleVerified, "flip only after Google's restricted-scope review")
        if OAuthConfig.googleClientID.isEmpty { XCTAssertFalse(OAuthConfig.googleSignInEnabled, "no client ID → no button") }
        else {
            // With an ID but before approval: hidden until a tester types GOOGLETEST (App Review never does).
            let d = UserDefaults.standard, k = OAuthConfig.googleTestingKey, saved = d.bool(forKey: k)
            defer { d.set(saved, forKey: k) }
            d.set(false, forKey: k); XCTAssertFalse(OAuthConfig.googleSignInEnabled, "hidden by default, even in test builds")
            d.set(true, forKey: k); XCTAssertEqual(OAuthConfig.googleSignInEnabled, Engagement.isTestBuild)
            XCTAssertTrue(OAuthConfig.googleClientID.hasSuffix(".apps.googleusercontent.com"))
            XCTAssertEqual(OAuthProvider.google.redirectURI,
                           "com.googleusercontent.apps.437063331687-10rqcubdesb36faaa6s718o3jvo05m8h:/oauth2redirect")
        }
    }

    // MARK: IMAP IDLE

    func testCapabilityParsing() {
        let caps = IMAPClient.parseCapabilities("* CAPABILITY IMAP4rev1 IDLE AUTH=XOAUTH2 SASL-IR\r\nA001 OK done\r\n")
        XCTAssertTrue(caps.contains("IDLE")); XCTAssertTrue(caps.contains("AUTH=XOAUTH2"))
        XCTAssertTrue(IMAPClient.parseCapabilities("A001 OK").isEmpty)
    }

    func testIdleLinesThatMeanNewMail() {
        XCTAssertTrue(IMAPClient.idleLineSignalsChange("* 42 EXISTS"))
        XCTAssertTrue(IMAPClient.idleLineSignalsChange("* 7 EXPUNGE"))
        XCTAssertFalse(IMAPClient.idleLineSignalsChange("* OK Still here"))
        XCTAssertFalse(IMAPClient.idleLineSignalsChange("+ idling"))
    }

    func testRowActionsAlwaysVisibleOnlyOnWideTouchScreens() {
        #if os(iOS)
        XCTAssertTrue(MailListView.alwaysShowActions(narrow: false))
        XCTAssertFalse(MailListView.alwaysShowActions(narrow: true))
        #else
        XCTAssertFalse(MailListView.alwaysShowActions(narrow: false))
        #endif
    }

    // MARK: Account model

    func testOldAccountsDefaultToPasswordAndOutlookUses587() throws {
        let old = #"{"host":"imap.gmail.com","port":993,"useTLS":true,"username":"a@b.com","folder":"INBOX","smtpHost":"smtp.gmail.com","smtpPort":465}"#
        let a = try JSONDecoder().decode(MailAccount.self, from: Data(old.utf8))
        XCTAssertEqual(a.authMethod, .password)
        var m = a; m.authMethod = .microsoft
        XCTAssertEqual(try JSONDecoder().decode(MailAccount.self, from: JSONEncoder().encode(m)).authMethod, .microsoft)
        XCTAssertEqual(MailAccount.defaultSMTPPort(forIMAPHost: "outlook.office365.com"), 587)
        XCTAssertEqual(MailAccount.defaultSMTPPort(forIMAPHost: "imap.gmail.com"), 465)
        XCTAssertEqual(OAuthProvider.microsoft.smtpPort, 587)
    }
}

/// Opt-in network check: TEST_RUNNER_GSM_LIVE_NET=1 xcodebuild … test.
/// Connects, upgrades with STARTTLS and re-greets — never signs in or sends.
final class LiveStartTLSTests: XCTestCase {
    func testRealServersUpgradeOn587() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GSM_LIVE_NET"] == "1", "set GSM_LIVE_NET=1 to run")
        for host in ["smtp.gmail.com", "smtp.office365.com", "smtp-mail.outlook.com"] {
            do { try await SMTPClient().openSession(host: host, port: 587) }
            catch { XCTFail("\(host): \(error.localizedDescription)") }
        }
    }
}

/// Opt-in LAN check against your own Dovecot test server (plaintext 143, user "mailtest").
/// Set GSM_TEST_IMAP_HOST and GSM_TEST_IMAP_PASS in the environment — never commit them.
final class LiveIdleTests: XCTestCase {
    func testIdleWakesOnNewMail() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pass = env["GSM_TEST_IMAP_PASS"], !pass.isEmpty else { throw XCTSkip("set GSM_TEST_IMAP_PASS") }
        let c = IMAPClient()
        try await c.connect(host: ProcessInfo.processInfo.environment["GSM_TEST_IMAP_HOST"] ?? "testserver.local", port: 143, useTLS: false)
        try await c.login(username: "mailtest", password: pass)
        let caps = try await c.capabilities()
        XCTAssertTrue(caps.contains("IDLE"))
        try await c.select("INBOX")
        let start = Date()
        let changed = try await c.idleOnce(timeout: 40)   // a helper drops a message in within ~10 s
        XCTAssertTrue(changed, "IDLE should report the new message before the timeout")
        XCTAssertLessThan(Date().timeIntervalSince(start), 35)
        await c.logout()
    }
}
