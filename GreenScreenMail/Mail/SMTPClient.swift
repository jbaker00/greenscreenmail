import Foundation
import Network

// Outgoing mail: building the RFC 5322 message (`OutgoingMessage`) and speaking SMTP
// (`SMTPClient`) over implicit TLS (465) or STARTTLS (587).
//
// Security notes for reviewers:
// - Credentials are only ever sent after TLS is up. On 587 we refuse to continue if the
//   server doesn't offer STARTTLS (no silent plaintext fallback), and we discard any bytes
//   received before the upgrade (RFC 3207 §6, defends against STARTTLS command injection).
// - Header values have CR/LF removed (`headerSafe`) and envelope addresses are validated
//   (`envelopeAddress`), so user input can't add headers or SMTP parameters.
// - The body is base64-encoded, so no body line can start with "." and end DATA early.

struct OutgoingMessage: Equatable {
    var from: String
    var to: [String]
    var cc: [String] = []
    var subject: String
    var body: String
    var inReplyTo: String? = nil

    var recipients: [String] { to + cc }
    /// RFC 5322 text. Pure and unit-tested.
    func rfc822(date: Date = Date(), messageID: String? = nil) -> String {
        let df = DateFormatter(); df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        df.locale = Locale(identifier: "en_US_POSIX")
        let clean = Self.headerSafe
        var h: [String] = [
            "From: \(clean(from))", "To: \(to.map(clean).joined(separator: ", "))",
            "Subject: \(Self.encodedWord(clean(subject)))", "Date: \(df.string(from: date))",
            "MIME-Version: 1.0", "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: base64",
        ]
        if !cc.isEmpty { h.insert("Cc: \(cc.map(clean).joined(separator: ", "))", at: 2) }
        if let mid = messageID ?? Self.makeMessageID(from: from) { h.append("Message-ID: \(clean(mid))") }
        if let irt = inReplyTo.map(clean), !irt.isEmpty { h.append("In-Reply-To: \(irt)"); h.append("References: \(irt)") }
        let b64 = Data(body.utf8).base64EncodedString()
        let folded = stride(from: 0, to: b64.count, by: 76).map { i -> String in
            let s = b64.index(b64.startIndex, offsetBy: i)
            return String(b64[s..<b64.index(s, offsetBy: min(76, b64.count - i))])
        }.joined(separator: "\r\n")
        return h.joined(separator: "\r\n") + "\r\n\r\n" + folded + "\r\n"
    }
    /// Header values can never contain CR/LF (prevents header injection,
    /// e.g. a subject smuggling in a "Bcc:" line).
    static func headerSafe(_ s: String) -> String {
        s.components(separatedBy: .newlines).joined(separator: " ")
    }
    /// RFC 2047 B-encoding for non-ASCII header text; ASCII passes through.
    /// Each encoded word stays within the 75-char limit (whole characters).
    static func encodedWord(_ s: String) -> String {
        guard !s.allSatisfy(\.isASCII) else { return s }
        var words: [String] = []; var chunk = ""
        for ch in s {
            if (chunk + String(ch)).utf8.count > 45 { words.append(chunk); chunk = "" }
            chunk.append(ch)
        }
        if !chunk.isEmpty { words.append(chunk) }
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }
    static func makeMessageID(from: String) -> String? {
        guard let host = from.split(separator: "@").last else { return nil }
        return "<\(UUID().uuidString.lowercased())@\(host)>"
    }
    static func splitAddresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { s -> String in
                if let lt = s.firstIndex(of: "<"), let gt = s.lastIndex(of: ">"), lt < gt {
                    return String(s[s.index(after: lt)..<gt])
                }
                return s
            }.filter { $0.contains("@") }
    }
}

enum SMTPError: LocalizedError {
    case connection(String), server(String), unsupportedPort(Int), startTLSRefused(String), authentication(String)
    var errorDescription: String? {
        switch self {
        case .connection(let m): return "SMTP connection failed: \(m)"
        case .server(let m): return "SMTP server said: \(m)"
        case .unsupportedPort(let p): return "Sending port \(p) isn't supported — use 465 (secure) or 587 (STARTTLS)."
        case .startTLSRefused(let m): return "The sending server would not switch to a secure connection (\(m)). Nothing was sent and your password was not sent."
        case .authentication(let m): return "Sending sign-in failed: \(m)"
        }
    }
}

/// How the SMTP session proves who you are.
enum SMTPCredential: Equatable {
    case password(String)
    case oauth(accessToken: String)   // SASL XOAUTH2 (Google, Microsoft)
}

/// SASL XOAUTH2 initial response, base64 (RFC 7628-style format used by Google and Microsoft).
enum XOAuth2 {
    static func initialResponse(user: String, accessToken: String) -> String {
        Data("user=\(user)\u{1}auth=Bearer \(accessToken)\u{1}\u{1}".utf8).base64EncodedString()
    }
}

/// Byte pipe the SMTP dialogue runs over.
protocol SMTPTransport: AnyObject {
    func open() async throws
    func write(_ data: Data) async throws
    /// Next chunk of bytes; empty Data = connection closed.
    func read() async throws -> Data
    /// Upgrade the open plain connection to TLS (STARTTLS).
    func startTLS() async throws
    func close()
}

/// Port 465: TLS from the first byte (Network.framework).
final class ImplicitTLSTransport: SMTPTransport, @unchecked Sendable {
    private let host: String, port: Int
    private var conn: NWConnection?
    init(host: String, port: Int) { self.host = host; self.port = port }
    func open() async throws {
        let c = NWConnection(host: NWEndpoint.Host(host),
                             port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 465, using: .tls)
        conn = c
        try await NetworkConnect.start(c) { SMTPError.connection($0) }
    }
    func write(_ data: Data) async throws {
        guard let c = conn else { throw SMTPError.connection("not connected") }
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { e in
                if let e { k.resume(throwing: SMTPError.connection(e.localizedDescription)) } else { k.resume() }
            })
        }
    }
    func read() async throws -> Data {
        guard let c = conn else { throw SMTPError.connection("not connected") }
        return try await withCheckedThrowingContinuation { (k: CheckedContinuation<Data, Error>) in
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error { k.resume(throwing: SMTPError.connection(error.localizedDescription)); return }
                if let data, !data.isEmpty { k.resume(returning: data); return }
                k.resume(returning: Data())   // closed (or nothing to read): caller treats empty as "connection closed"
            }
        }
    }
    func startTLS() async throws { throw SMTPError.connection("already secure") }
    func close() { conn?.cancel(); conn = nil }
}

/// Port 587: plain TCP, upgraded in place by STARTTLS (URLSessionStreamTask
/// supports a mid-stream TLS upgrade with normal certificate checks).
final class StartTLSTransport: SMTPTransport, @unchecked Sendable {
    private let host: String, port: Int
    private var task: URLSessionStreamTask?
    private let session = URLSession(configuration: .ephemeral)
    init(host: String, port: Int) { self.host = host; self.port = port }
    func open() async throws {
        let t = session.streamTask(withHostName: host, port: port)
        task = t; t.resume()
    }
    func write(_ data: Data) async throws {
        guard let t = task else { throw SMTPError.connection("not connected") }
        do { try await t.write(data, timeout: 60) } catch { throw SMTPError.connection(error.localizedDescription) }
    }
    func read() async throws -> Data {
        guard let t = task else { throw SMTPError.connection("not connected") }
        do {
            let (data, eof) = try await t.readData(ofMinLength: 1, maxLength: 65536, timeout: 60)
            if let data, !data.isEmpty { return data }
            return Data()   // EOF: caller treats empty as "connection closed"
        } catch { throw SMTPError.connection(error.localizedDescription) }
    }
    func startTLS() async throws { task?.startSecureConnection() }
    func close() { task?.cancel(); task = nil; session.invalidateAndCancel() }
}

/// SMTP client: implicit TLS on 465, STARTTLS on 587. Password (AUTH LOGIN)
/// or OAuth (AUTH XOAUTH2). Credentials are never sent before TLS is up.
final class SMTPClient: @unchecked Sendable {
    private var transport: SMTPTransport?
    private var buffer = Data()
    /// Test hook: supply a scripted transport instead of a real socket.
    var makeTransport: ((_ host: String, _ port: Int, _ startTLS: Bool) -> SMTPTransport)? = nil

    static func usesStartTLS(port: Int) -> Bool { port == 587 || port == 25 || port == 2525 }
    /// Envelope address: bare addr-spec only — no brackets, spaces or controls
    /// (prevents SMTP parameter injection like "a@b> BODY=8BITMIME").
    static func envelopeAddress(_ raw: String) throws -> String {
        let a = OutgoingMessage.splitAddresses(raw).first ?? raw.trimmingCharacters(in: .whitespaces)
        guard a.contains("@"), !a.contains("<"), !a.contains(">"),
              a.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              a.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw SMTPError.server("Invalid email address: \(raw)")
        }
        return a
    }
    static func advertisesStartTLS(_ ehloLines: [String]) -> Bool {
        ehloLines.contains { line in
            line.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted).contains("STARTTLS")
        }
    }

    func send(_ msg: OutgoingMessage, host: String, port: Int, username: String, password: String) async throws {
        try await send(msg, host: host, port: port, username: username, credential: .password(password))
    }

    func send(_ msg: OutgoingMessage, host: String, port: Int, username: String, credential: SMTPCredential) async throws {
        try await openSession(host: host, port: port)
        defer { transport?.close() }
        try await authenticate(username: username, credential: credential)
        _ = try await command("MAIL FROM:<\(try Self.envelopeAddress(msg.from))>", expect: 250)
        for r in msg.recipients { _ = try await command("RCPT TO:<\(try Self.envelopeAddress(r))>", expect: 250) }
        _ = try await command("DATA", expect: 354)
        let payload = msg.rfc822().replacingOccurrences(of: "\r\n.", with: "\r\n..") + "\r\n.\r\n"
        try await sendRaw(payload)
        _ = try await readResponse(expect: 250)
        _ = try? await command("QUIT", expect: 221)
    }

    /// Connect, greet, and (on 587) upgrade to TLS. Ends ready for AUTH.
    func openSession(host: String, port: Int) async throws {
        let startTLS = Self.usesStartTLS(port: port)
        guard port == 465 || startTLS else { throw SMTPError.unsupportedPort(port) }
        let t: SMTPTransport
        if let make = makeTransport { t = make(host, port, startTLS) }
        else if startTLS { t = StartTLSTransport(host: host, port: port) }
        else { t = ImplicitTLSTransport(host: host, port: port) }
        transport = t
        try await t.open()
        _ = try await readResponse(expect: 220)            // greeting
        let ehlo = try await commandLines("EHLO [127.0.0.1]", expect: 250)
        if startTLS {
            guard Self.advertisesStartTLS(ehlo) else {
                throw SMTPError.startTLSRefused("server does not offer STARTTLS")
            }
            do { _ = try await command("STARTTLS", expect: 220) }
            catch { throw SMTPError.startTLSRefused(error.localizedDescription) }
            buffer.removeAll()                              // drop anything sent before TLS (RFC 3207 §6)
            try await t.startTLS()
            _ = try await command("EHLO [127.0.0.1]", expect: 250)   // re-greet over TLS
        }
    }

    private func authenticate(username: String, credential: SMTPCredential) async throws {
        switch credential {
        case .password(let pw):
            _ = try await command("AUTH LOGIN", expect: 334)
            _ = try await command(Data(AppPassword.cleanUsername(username).utf8).base64EncodedString(), expect: 334)
            do { _ = try await command(Data(AppPassword.clean(pw).utf8).base64EncodedString(), expect: 235) }
            catch { throw SMTPError.authentication("the server rejected the user name or app password") }
        case .oauth(let token):
            let code = try await command("AUTH XOAUTH2 " + XOAuth2.initialResponse(user: username, accessToken: token), expect: nil)
            if code == 235 { return }
            if code == 334 { _ = try? await command("", expect: nil) }   // server sent an error challenge; finish the exchange
            throw SMTPError.authentication("the sign-in token was refused — sign in again in Mail Account")
        }
    }

    // MARK: line I/O
    private func readLine() async throws -> String {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let d = buffer[buffer.startIndex..<nl]; buffer.removeSubrange(buffer.startIndex...nl)
                var s = String(decoding: d, as: UTF8.self); if s.hasSuffix("\r") { s.removeLast() }
                return s
            }
            guard let t = transport else { throw SMTPError.connection("not connected") }
            let chunk = try await t.read()
            if chunk.isEmpty { throw SMTPError.connection("the server closed the connection") }
            buffer.append(chunk)
        }
    }
    /// Reads a (possibly multi-line "250-…") response; returns code and text lines.
    private func readFull() async throws -> (code: Int, lines: [String]) {
        var lines: [String] = []; var code = 0
        while true {
            let line = try await readLine()
            lines.append(line)
            code = Int(line.prefix(3)) ?? 0
            if line.count < 4 || line[line.index(line.startIndex, offsetBy: 3)] != "-" { break }
        }
        return (code, lines)
    }
    @discardableResult
    private func readResponse(expect: Int? = nil) async throws -> Int {
        let r = try await readFull()
        if let expect, r.code != expect { throw SMTPError.server(r.lines.last ?? "\(r.code)") }
        return r.code
    }
    @discardableResult
    private func command(_ text: String, expect: Int?) async throws -> Int {
        try await sendRaw(text + "\r\n")
        return try await readResponse(expect: expect)
    }
    private func commandLines(_ text: String, expect: Int) async throws -> [String] {
        try await sendRaw(text + "\r\n")
        let r = try await readFull()
        if r.code != expect { throw SMTPError.server(r.lines.last ?? "\(r.code)") }
        return r.lines
    }
    private func sendRaw(_ text: String) async throws {
        guard let t = transport else { throw SMTPError.connection("not connected") }
        try await t.write(Data(text.utf8))
    }
}
