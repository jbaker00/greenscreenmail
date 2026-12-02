import Foundation
import Network

enum IMAPError: LocalizedError {
    case connection(String), authentication(String), server(String), protocolError(String), notConnected, tokenRejected
    var errorDescription: String? {
        switch self {
        case .connection(let m): return "Connection failed: \(m)"
        case .authentication(let m):
            if m.uppercased().contains(" BAD ") {
                return "Sign-in failed: the server couldn't read the password. Copy the app password again (use the provider's Copy button if it has one) and paste it in."
            }
            return "Sign-in failed: \(m) — for Gmail/iCloud use an app-specific password."
        case .server(let m): return "Server said: \(m)"
        case .protocolError(let m): return "IMAP protocol error: \(m)"
        case .notConnected: return "Not connected."
        case .tokenRejected: return "The mail server refused your sign-in. Open Mail Account (7) and sign in again. Work or school accounts may need IT to allow IMAP."
        }
    }
}

/// Minimal but real IMAP4rev1 client (RFC 3501) over Network.framework, with no
/// third-party dependencies. Supports LOGIN, AUTHENTICATE XOAUTH2, CAPABILITY,
/// LIST, SELECT, UID SEARCH/FETCH/STORE/MOVE/COPY/EXPUNGE, IDLE and LOGOUT.
///
/// Security notes for reviewers:
/// - TLS uses the system trust store (no pinning). Plaintext is refused unless the
///   host is local/private (see `isLocalOrPrivateHost`) — that exists only for a LAN test server.
/// - Every value we put inside an IMAP quoted string goes through `escaped(_:)`, which
///   drops control characters (so CR/LF can't end the command early and inject a second
///   one) and escapes `\` and `"`.
/// - Server literals are capped at `maxLiteralBytes` so a hostile server can't make us
///   allocate without bound.
/// - Passwords and tokens are never logged; the only place they exist is the wire.
///
/// Concurrency model: one connection, one command in flight (`gate`). Bytes arrive on
/// a Network.framework queue and are appended to `buffer` under `lock`; async readers
/// park in `waiters` until more bytes (or an error) arrive.
final class IMAPClient: @unchecked Sendable { // serial use; buffer guarded by lock
    private var connection: NWConnection?
    private var buffer = Data()
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var tagCounter = 0
    /// Set when the socket fails or closes. Readers drain `buffer` first, then see this.
    private var receiveError: Error?
    /// Bumped on every connect/disconnect. A receive callback from an older socket
    /// carries an older number and is ignored, so a cancelled connection can't push
    /// stale bytes or a "cancelled" error into the new one.
    private var generation = 0
    /// One command at a time on this connection. Screens load message bodies
    /// concurrently (e.g. every message in a conversation at once); without this
    /// their responses interleave on the wire and each reader gets the other's bytes.
    private let gate = AsyncGate()

    /// Largest literal (`{n}` block) we accept from the server: 32 MB.
    static let maxLiteralBytes = 32 * 1024 * 1024
    /// Plaintext is allowed only for local test servers (.local, localhost, private IPs).
    static func isLocalOrPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") { return true }
        let octets = h.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 10 || octets[0] == 127 || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 172 && (16...31).contains(octets[1]))
    }

    deinit { connection?.cancel() }   // never leave a socket open when the client goes away

    /// Opens the connection and reads the server greeting.
    /// - Parameters:
    ///   - useTLS: implicit TLS (port 993). `false` is only honoured for local/private hosts
    ///     unless `allowInsecure` is set (tests only).
    ///   - timeout: seconds allowed for DNS + TCP + TLS before giving up.
    func connect(host: String, port: Int, useTLS: Bool, allowInsecure: Bool = false,
                 timeout: TimeInterval = NetworkConnect.defaultTimeout) async throws {
        if !useTLS && !allowInsecure && !Self.isLocalOrPrivateHost(host) {
            throw IMAPError.connection("Plaintext mail connection refused for \(host) — enable TLS. Plaintext is only allowed for local test servers.")
        }
        disconnect()
        let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 993
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: useTLS ? .tls : .tcp)
        let gen = beginGeneration(conn)
        try await NetworkConnect.start(conn, timeout: timeout) { IMAPError.connection($0) }
        startReceiveLoop(conn, generation: gen)
        let greeting = try await readLine()
        guard greeting.hasPrefix("* OK") else { throw IMAPError.protocolError(greeting) }
    }

    /// Closes the socket. Anyone waiting for a response gets an error instead of hanging.
    func disconnect() {
        lock.lock()
        generation += 1
        let conn = connection; connection = nil
        buffer.removeAll()
        receiveError = IMAPError.notConnected
        let pending = waiters; waiters.removeAll()
        lock.unlock()
        conn?.cancel()
        pending.forEach { $0.resume() }
    }

    private func beginGeneration(_ conn: NWConnection) -> Int {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        connection = conn; buffer.removeAll(); receiveError = nil
        return generation
    }

    private func startReceiveLoop(_ conn: NWConnection, generation gen: Int) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if self.handleReceive(data: data, isComplete: isComplete, error: error, generation: gen) {
                self.startReceiveLoop(conn, generation: gen)
            }
        }
    }

    /// Applies one receive callback. Returns true if the loop should keep reading.
    /// Internal (not private) so tests can drive it without a socket.
    @discardableResult
    func handleReceive(data: Data?, isComplete: Bool, error: Error?, generation gen: Int) -> Bool {
        lock.lock()
        guard gen == generation else { lock.unlock(); return false }   // stale socket: ignore
        if let data, !data.isEmpty { buffer.append(data) }
        if let error { receiveError = IMAPError.connection(error.localizedDescription) }
        // The server closed the connection (e.g. after "* BYE" or an idle timeout).
        // Without this, readers waited forever for bytes that would never come.
        else if isComplete { receiveError = IMAPError.connection("the server closed the connection") }
        let pending = waiters; waiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume() }
        return !isComplete && error == nil
    }
    /// Test hook: the generation a fresh `handleReceive` call must carry.
    var currentGenerationForTest: Int { lock.lock(); defer { lock.unlock() }; return generation }

    // Locking happens only inside these synchronous helpers — NSLock's
    // lock()/unlock() are unavailable directly in async contexts (Swift 6).
    private func registerWaiter(_ c: CheckedContinuation<Void, Never>) {
        lock.lock(); waiters.append(c); lock.unlock()
    }
    private func tryPopLine() -> Result<String, Error>? {
        lock.lock(); defer { lock.unlock() }
        if let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[..<nl]
            buffer.removeSubrange(...nl)
            var s = String(decoding: lineData, as: UTF8.self)
            if s.hasSuffix("\r") { s.removeLast() }
            return .success(s)
        }
        if let e = receiveError { return .failure(IMAPError.connection(e.localizedDescription)) }
        return nil
    }
    private func tryPopBytes(_ count: Int) -> Result<Data, Error>? {
        lock.lock(); defer { lock.unlock() }
        if buffer.count >= count {
            let d = buffer.prefix(count); buffer.removeFirst(count)
            return .success(Data(d))
        }
        if let e = receiveError { return .failure(IMAPError.connection(e.localizedDescription)) }
        return nil
    }

    private func waitForData() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in registerWaiter(c) }
    }

    /// Read one CRLF-terminated line (returned without CRLF).
    /// Internal so tests can check that a closed socket ends the wait with an error.
    func readLine() async throws -> String {
        while true {
            if let r = tryPopLine() { return try r.get() }
            await waitForData()
        }
    }

    private func readBytes(_ count: Int) async throws -> Data {
        while true {
            if let r = tryPopBytes(count) { return try r.get() }
            await waitForData()
        }
    }

    /// Send a tagged command; returns full response text (literals expanded inline)
    /// up to and including the tagged completion line.
    private func command(_ text: String, answerContinuation: Bool = false) async throws -> String {
        try await commandWithLiterals(text, answerContinuation: answerContinuation).text
    }

    /// Like `command`, but also hands back each literal's exact bytes
    /// (e.g. the raw message for BODY[]), so callers never have to re-find them in the text.
    private func commandWithLiterals(_ text: String, answerContinuation: Bool = false) async throws -> (text: String, literals: [Data]) {
        await gate.acquire()
        do {
            let r = try await commandUnlocked(text, answerContinuation: answerContinuation)
            await gate.release(); return r
        } catch { await gate.release(); throw error }
    }

    private func commandUnlocked(_ text: String, answerContinuation: Bool) async throws -> (text: String, literals: [Data]) {
        guard let conn = connection else { throw IMAPError.notConnected }
        tagCounter += 1
        let tag = String(format: "A%03d", tagCounter)
        let wire = "\(tag) \(text)\r\n"
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: Data(wire.utf8), completion: .contentProcessed { e in
                if let e { c.resume(throwing: IMAPError.connection(e.localizedDescription)) } else { c.resume() }
            })
        }
        var response = ""
        var literals: [Data] = []
        while true {
            let line = try await readLine()
            // Literal: line ends with {n}
            if let open = line.lastIndex(of: "{"), line.hasSuffix("}"),
               let n = Int(line[line.index(after: open)..<line.index(before: line.endIndex)]), n >= 0 {
                guard n <= Self.maxLiteralBytes else { throw IMAPError.protocolError("server literal too large (\(n) bytes)") }
                response += line + "\r\n"
                let literal = try await readBytes(n)
                literals.append(literal)
                response += String(decoding: literal, as: UTF8.self)
                continue // remainder of this logical line follows
            }
            // SASL error challenge ("+ <base64 json>"): reply with an empty line so the server finishes with NO.
            if answerContinuation && line.hasPrefix("+") {
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                    conn.send(content: Data("\r\n".utf8), completion: .contentProcessed { e in
                        if let e { c.resume(throwing: IMAPError.connection(e.localizedDescription)) } else { c.resume() }
                    })
                }
                continue
            }
            response += line + "\r\n"
            if line.hasPrefix(tag + " ") || line == tag {
                let status = line.dropFirst(tag.count + 1).prefix(2).uppercased()
                if status == "OK" { return (response, literals) }
                if text.hasPrefix("LOGIN") { throw IMAPError.authentication(line) }
                if text.hasPrefix("AUTHENTICATE") { throw IMAPError.tokenRejected }
                throw IMAPError.server(line)
            }
        }
    }

    /// Makes `s` safe inside an IMAP quoted string: control characters (including CR/LF)
    /// are removed so the value can never end the command line, then `\` and `"` are escaped.
    private func escaped(_ s: String) -> String {
        let clean = s.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }
        return String(String.UnicodeScalarView(clean))
            .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
    static func escapedForTest(_ s: String) -> String {
        let c = IMAPClient(); return c.escaped(s)
    }

    func login(username: String, password: String) async throws {
        let user = AppPassword.cleanUsername(username), pass = AppPassword.clean(password)
        _ = try await command("LOGIN \"\(escaped(user))\" \"\(escaped(pass))\"")
    }
    /// OAuth sign-in (SASL XOAUTH2 with initial response) — Gmail and Microsoft.
    func authenticateXOAuth2(username: String, accessToken: String) async throws {
        _ = try await command("AUTHENTICATE XOAUTH2 " + XOAuth2.initialResponse(user: username, accessToken: accessToken),
                              answerContinuation: true)
    }
    func capabilities() async throws -> Set<String> {
        Self.parseCapabilities(try await command("CAPABILITY"))
    }
    static func parseCapabilities(_ resp: String) -> Set<String> {
        for line in resp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") where line.uppercased().hasPrefix("* CAPABILITY") {
            return Set(line.dropFirst(12).split(separator: " ").map { $0.uppercased() })
        }
        return []
    }
    /// True when an untagged IDLE line means the mailbox changed (new mail or expunge).
    static func idleLineSignalsChange(_ line: String) -> Bool {
        let u = line.uppercased()
        return u.hasPrefix("* ") && (u.hasSuffix(" EXISTS") || u.hasSuffix(" EXPUNGE") || u.hasSuffix(" RECENT"))
    }

    /// RFC 2177 IDLE on the selected folder. Returns true when the server reports a change,
    /// false when `timeout` passes first (servers drop IDLE after ~29 min, so re-issue).
    func idleOnce(timeout: TimeInterval) async throws -> Bool {
        await gate.acquire()
        do { let r = try await idleUnlocked(timeout: timeout); await gate.release(); return r }
        catch { await gate.release(); throw error }
    }
    private func idleUnlocked(timeout: TimeInterval) async throws -> Bool {
        guard let conn = connection else { throw IMAPError.notConnected }
        tagCounter += 1
        let tag = String(format: "A%03d", tagCounter)
        try await raw(conn, "\(tag) IDLE\r\n")
        let first = try await readLine()
        guard first.hasPrefix("+") else { throw IMAPError.server(first) }
        var changed = false, doneSent = false
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled, let self, let c = self.connection { try? await self.raw(c, "DONE\r\n") }
        }
        defer { timer.cancel() }
        while true {
            let line = try await readLine()
            if line.hasPrefix(tag + " ") { return changed }
            if Self.idleLineSignalsChange(line) && !doneSent {
                changed = true; doneSent = true; timer.cancel()
                try await raw(conn, "DONE\r\n")
            }
        }
    }
    private func raw(_ conn: NWConnection, _ text: String) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: Data(text.utf8), completion: .contentProcessed { e in
                if let e { c.resume(throwing: IMAPError.connection(e.localizedDescription)) } else { c.resume() }
            })
        }
    }

    func logout() async { _ = try? await command("LOGOUT"); disconnect() }

    func listFolders() async throws -> [String] {
        let resp = try await command("LIST \"\" \"*\"")
        let folders = Self.parseListResponse(resp)
        return folders.isEmpty ? ["INBOX"] : folders
    }

    @discardableResult
    func select(_ folder: String) async throws -> Int {
        let resp = try await command("SELECT \"\(escaped(folder))\"")
        for line in resp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") where line.contains("EXISTS") {
            let n = line.split(separator: " ").compactMap { Int($0) }.first
            if let n { return n }
        }
        return 0
    }

    func searchAllUIDs() async throws -> [UInt32] { try await uidSearch("ALL") }

    /// UID SEARCH with raw criteria (build criteria with the static helpers).
    func uidSearch(_ criteria: String) async throws -> [UInt32] {
        Self.parseSearchResponse(try await command("UID SEARCH \(criteria)"))
    }

    static func parseSearchResponse(_ resp: String) -> [UInt32] {
        for line in resp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") where line.hasPrefix("* SEARCH") {
            return line.dropFirst(8).split(separator: " ").compactMap { UInt32($0) }.sorted()
        }
        return []
    }

    /// Server-side full-text search (headers + body) for a user query.
    /// Quotes/backslashes are escaped and CR/LF stripped so a query can't inject commands.
    static func textSearchCriteria(_ query: String) -> String {
        let q = query.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let esc = q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return (q.allSatisfy(\.isASCII) ? "" : "CHARSET UTF-8 ") + "TEXT \"\(esc)\""
    }
    static func messageIDCriteria(_ messageID: String) -> String {
        let id = messageID.filter { $0 != "\"" && $0 != "\\" && !$0.isNewline }
        return "HEADER Message-ID \"\(id)\""
    }

    func fetchHeaders(uids: [UInt32]) async throws -> [MailMessage] {
        guard !uids.isEmpty else { return [] }
        let set = uids.map(String.init).joined(separator: ",")
        let resp = try await command(
            "UID FETCH \(set) (UID FLAGS RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM TO SUBJECT DATE MESSAGE-ID IN-REPLY-TO REFERENCES)])")
        return Self.parseHeaderResponse(resp)
    }

    func fetchBody(uid: UInt32) async throws -> String {
        let r = try await commandWithLiterals("UID FETCH \(uid) (UID BODY.PEEK[])")
        // The message is the BODY[] literal. Take the largest one so an unsolicited
        // literal (rare) can't stand in for it; fall back to text parsing.
        if let raw = r.literals.max(by: { $0.count < $1.count }) {
            let text = String(decoding: raw, as: UTF8.self)
            return MIME.attachmentSummary(fromRFC822: text) + MIME.plainText(fromRFC822: text)
        }
        return Self.extractBody(fromFetchResponse: r.text)
    }

    func store(uid: UInt32, flag: String, add: Bool) async throws {
        _ = try await command("UID STORE \(uid) \(add ? "+" : "-")FLAGS (\(flag))")
    }

    /// Move via UID MOVE, falling back to COPY + \Deleted + EXPUNGE (RFC 3501 servers).
    func move(uid: UInt32, to folder: String) async throws {
        do { _ = try await command("UID MOVE \(uid) \"\(escaped(folder))\"") }
        catch {
            _ = try await command("UID COPY \(uid) \"\(escaped(folder))\"")
            _ = try await command("UID STORE \(uid) +FLAGS (\\Deleted)")
            try await expunge(uid: uid)
        }
    }

    /// Prefer UID EXPUNGE (RFC 4315) so only THIS message is removed; plain
    /// EXPUNGE would also purge anything else already flagged \Deleted.
    private func expunge(uid: UInt32) async throws {
        do { _ = try await command("UID EXPUNGE \(uid)") } catch { _ = try await command("EXPUNGE") }
    }

    func delete(uid: UInt32) async throws {
        _ = try await command("UID STORE \(uid) +FLAGS (\\Deleted)")
        try await expunge(uid: uid)
    }

    static func parseListResponse(_ resp: String) -> [String] {
        var folders: [String] = []
        for line in resp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") where line.hasPrefix("* LIST") {
            let parts = line.split(separator: "\"")
            if let last = parts.last {
                let name = last.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { folders.append(name) }
            }
        }
        return folders
    }

    /// Standard Trash / Archive names, best first. Checked before the loose match so Gmail's
    /// "[Gmail]/Trash" wins over a user label like "INBOX/Deleted Items" left by an old import.
    static let standardTrash = ["[gmail]/trash", "[google mail]/trash", "[gmail]/bin", "[google mail]/bin",
                                "trash", "deleted items", "deleted messages", "deleted", "bin"]
    static let standardArchive = ["[gmail]/all mail", "[google mail]/all mail", "archive"]

    static func specialFolder(_ folders: [String], matching needles: [String], preferring standard: [String] = []) -> String? {
        for name in standard { if let f = folders.first(where: { $0.lowercased() == name }) { return f } }
        // Loose match: top-level folders before nested ones (INBOX/Deleted Items is usually a user label).
        let hits = folders.filter { f in needles.contains { f.lowercased().contains($0) } }
        return hits.first { !$0.contains("/") && !$0.contains(".") } ?? hits.first
    }

    // MARK: - Response parsing (pure, unit-tested)

    static func parseHeaderResponse(_ resp: String) -> [MailMessage] {
        var messages: [MailMessage] = []
        // Blocks start only at a line start ("* n FETCH (") so the same text
        // inside a Subject cannot spoof a row. Flags are read only from the
        // envelope FLAGS (...) segment before the header literal.
        var blocks: [String] = []
        for line in resp.components(separatedBy: "\r\n") {
            if line.range(of: #"^\* \d+ FETCH \("#, options: .regularExpression) != nil { blocks.append(line) }
            else if !blocks.isEmpty { blocks[blocks.count - 1] += "\r\n" + line }
        }
        for block in blocks {
            guard let uidInt = firstInt(after: "UID ", in: block), let uid = UInt32(exactly: uidInt) else { continue }
            var msg = MailMessage(uid: uid)
            let envelope = block.components(separatedBy: "{").first ?? block
            if let fr = envelope.range(of: "FLAGS (") {
                let tail = envelope[fr.upperBound...]
                let flags = String(tail[..<(tail.firstIndex(of: ")") ?? tail.endIndex)])
                msg.isSeen = flags.contains("\\Seen"); msg.isFlagged = flags.contains("\\Flagged")
            }
            if let size = firstInt(after: "RFC822.SIZE ", in: block) { msg.size = size }
            // Header text follows the "{n}\r\n" marker line.
            if let marker = block.range(of: "}\r\n") {
                let headerText = String(block[marker.upperBound...])
                msg.from = MIME.decodeHeader(MIME.headerValue(headerText, "From") ?? "")
                msg.to = MIME.decodeHeader(MIME.headerValue(headerText, "To") ?? "")
                msg.subject = MIME.decodeHeader(MIME.headerValue(headerText, "Subject") ?? "(no subject)")
                if msg.subject.isEmpty { msg.subject = "(no subject)" }
                if let ds = MIME.headerValue(headerText, "Date") { msg.date = parseIMAPDate(ds) }
                if let mid = MIME.headerValue(headerText, "Message-ID"), !mid.isEmpty { msg.messageID = mid }
                msg.inReplyTo = MIME.headerValue(headerText, "In-Reply-To").flatMap { MailThreader.ids(in: $0).first }
                msg.references = MIME.headerValue(headerText, "References").map(MailThreader.ids(in:)) ?? []
            }
            messages.append(msg)
        }
        return messages.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    static func extractBody(fromFetchResponse resp: String) -> String {
        guard let marker = resp.range(of: "}\r\n") else { return resp }
        var raw = String(resp[marker.upperBound...])
        // Drop trailing FETCH close + tagged line.
        if let close = raw.range(of: "\r\n)\r\n", options: .backwards) { raw = String(raw[..<close.lowerBound]) }
        else if let tag = raw.range(of: #"\r\n\)?\r\nA\d{3,} (OK|NO|BAD)"#, options: [.regularExpression, .backwards]) {
            raw = String(raw[..<tag.lowerBound])   // only the real tagged line, never a body line starting with "A"
        }
        return MIME.plainText(fromRFC822: raw)
    }

    private static func firstInt(after prefix: String, in s: String) -> Int? {
        guard let r = s.range(of: prefix) else { return nil }
        let digits = s[r.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }

    /// RFC 5322 date formats seen in the wild, most common first. Built once:
    /// creating DateFormatters is expensive and this runs for every header row.
    private static let headerDateFormatters: [DateFormatter] =
        ["EEE, dd MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z",
         "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss zzz"].map { f in
            let df = DateFormatter(); df.dateFormat = f; df.locale = Locale(identifier: "en_US_POSIX"); return df
        }

    /// Parses a message's Date: header; nil if no known format matches.
    static func parseIMAPDate(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        for df in headerDateFormatters { if let d = df.date(from: t) { return d } }
        return nil
    }
}


/// FIFO async mutex: one IMAP command in flight per connection.
actor AsyncGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }
}
