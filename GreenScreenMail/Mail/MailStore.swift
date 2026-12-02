import Foundation

/// The app's single source of truth for mail: the saved account, the folder list,
/// the loaded message rows, and every mail action the screens can trigger
/// (connect, page older, search, read, flag, move/undo, delete, send, sign in/out).
///
/// Connections:
/// - `client` is the "foreground" IMAP connection used for everything the user does.
///   Each refresh replaces it, and the old one is always closed first (servers cap
///   simultaneous connections — Gmail allows 15 per account).
/// - `idleClient` is a second connection that sits in IMAP IDLE so new mail shows up
///   while the app is open (see `startIdle`).
///
/// Credentials: app passwords and OAuth tokens live only in the Keychain. `password`
/// below is an in-memory copy for the current session, cleared on account switch,
/// sign-out and Erase All.
@MainActor
final class MailStore: ObservableObject {
    @Published var account: MailAccount = AccountStore.load()
    @Published var folders: [String] = ["INBOX"]
    @Published var messages: [MailMessage] = []
    @Published var status: String = ""
    @Published var isBusy = false
    @Published var isConnected = false
    @Published var isDemo = true
    /// Shared inbox search text, so the ===> FIND command can fill it.
    @Published var searchQuery: String = ""
    /// Non-nil while the list shows server search results instead of the folder.
    @Published var serverSearchQuery: String? = nil
    /// Last delete/archive that can be undone (moved by Message-ID back to `from`).
    /// In the demo inbox it refers to `demoRemoved` instead of the server.
    @Published var lastMove: (messageIDs: [String], from: String, to: String)? = nil
    private var client: IMAPClient?
    /// Demo guide messages taken off the list by the last Delete/Archive (for Undo).
    private var demoRemoved: [MailMessage] = []
    /// Session copy of the app password (Keychain holds the real one). Empty for OAuth accounts.
    private var password: String = ""
    /// Every UID in the selected folder (ascending) and how many of the newest are loaded.
    private var allUIDs: [UInt32] = []
    private var loadedCount = 0
    static let pageSize = 50
    var canLoadOlder: Bool { !isDemo && serverSearchQuery == nil && loadedCount < allUIDs.count }
    var olderRemaining: Int { max(0, allUIDs.count - loadedCount) }

    var unreadCount: Int { messages.filter { !$0.isSeen }.count }

    init() {
        KeychainStore.purgeLeftoversIfFreshInstall()
        messages = DemoMailbox.messages(); folders = [DemoMailbox.folderName]
    }

    func saveAccount(_ a: MailAccount, password: String) {
        if a != account { stopIdle() }
        if Self.isDifferentMailbox(account, a) { Self.forgetCredentials(of: account, except: a.authMethod, newUser: a.username); clearMailbox() }
        account = a; AccountStore.save(a)
        let password = AppPassword.clean(password)
        if !password.isEmpty && !a.usesOAuth {
            self.password = password
            if !KeychainStore.savePassword(password, account: a.username) {
                status = "Couldn't save your password to the Keychain — it will be asked for again next time."
            }
        }
    }
    func loadSavedPassword() -> String {
        if !password.isEmpty { return password }
        password = KeychainStore.password(account: account.username) ?? ""
        return password
    }

    /// A different address, server or sign-in method means a different mailbox.
    static func isDifferentMailbox(_ old: MailAccount, _ new: MailAccount) -> Bool {
        old.username.lowercased() != new.username.lowercased() || old.host.lowercased() != new.host.lowercased() || old.authMethod != new.authMethod
    }
    /// Switching accounts: drop the old account's list, folders and undo so none of
    /// its mail shows under the new account while the new one connects.
    func clearMailbox() {
        password = ""
        client?.disconnect(); client = nil
        messages = []; folders = ["INBOX"]; allUIDs = []; loadedCount = 0
        lastMove = nil; serverSearchQuery = nil; searchQuery = ""
        isConnected = false
        status = "Switched account — connecting…"
    }

    func loadDemo() {
        isDemo = true; isConnected = false
        demoRemoved = []; lastMove = nil
        folders = [DemoMailbox.folderName]
        messages = DemoMailbox.messages()
        status = "Demo inbox — 4 guide messages. Set up a real account (menu 7) to read your mail."
    }

    func connectAndLoad() async {
        guard account.isConfigured else { loadDemo(); return }
        if !account.usesOAuth && loadSavedPassword().isEmpty {
            status = "No password saved — open Mail Account (7) and enter it."; return
        }
        isBusy = true; status = "Connecting to \(account.host)…"
        defer { isBusy = false }
        do {
            // Close the previous connection before opening a new one. Dropping the
            // reference alone left the old socket open until the server timed it out,
            // so repeated refreshes hit the provider's simultaneous-connection limit.
            client?.disconnect()
            let c = IMAPClient(); client = c
            try await c.connect(host: account.host, port: account.port, useTLS: account.useTLS)
            try await signIn(c, account)
            folders = try await c.listFolders()
            let folder = Self.resolveFolder(selected: account.folder, available: folders)
            if folder != account.folder { account.folder = folder; AccountStore.save(account) }
            try await c.select(folder)
            allUIDs = try await c.searchAllUIDs()
            let latest = Array(allUIDs.suffix(Self.pageSize))
            loadedCount = latest.count
            let prevUnread = isDemo ? nil : unreadCount
            messages = try await c.fetchHeaders(uids: latest)
            serverSearchQuery = nil
            isConnected = true; isDemo = false
            if let prevUnread, unreadCount > prevUnread { MailSoundPlayer.shared.play() }
            status = "\(account.folder): newest \(messages.count) of \(allUIDs.count), \(unreadCount) unread."
            if idleTask == nil { startIdle() }
        } catch {
            isConnected = false; status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Engagement.shared.recordError()
        }
    }

    /// Page in the next 50 older messages of the current folder.
    func loadOlder() async {
        guard canLoadOlder, let c = client else { return }
        let end = allUIDs.count - loadedCount
        let page = Array(allUIDs[max(0, end - Self.pageSize)..<end])
        isBusy = true; defer { isBusy = false }
        do {
            let older = try await c.fetchHeaders(uids: page)
            loadedCount += page.count
            let known = Set(messages.map(\.uid))
            messages += older.filter { !known.contains($0.uid) }
            messages.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            status = "\(account.folder): showing \(messages.count) of \(allUIDs.count)."
        } catch { status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    /// Search the WHOLE folder on the server (headers + body), newest 100 hits.
    /// Demo mode searches the 4 local guide messages.
    func searchServer(_ query: String) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        searchQuery = q
        guard !q.isEmpty else { await clearServerSearch(); return }
        if isDemo { status = "Demo: searched the 4 guide messages."; return }
        guard let c = client, isConnected else { status = "Not connected — press Connect, then search again."; return }
        isBusy = true; defer { isBusy = false }
        do {
            let hits = try await c.uidSearch(IMAPClient.textSearchCriteria(q))
            let newest = Array(hits.suffix(100))
            messages = try await c.fetchHeaders(uids: newest)
            serverSearchQuery = q
            searchQuery = ""   // results ARE the filter; don't double-filter locally
            status = hits.isEmpty ? "No messages in \(account.folder) contain “\(q)”."
                : "Found \(hits.count) in \(account.folder)\(hits.count > 100 ? " (newest 100 shown)" : "")."
        } catch { status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    func clearServerSearch() async {
        serverSearchQuery = nil; searchQuery = ""
        if !isDemo { await connectAndLoad() }
    }

    /// Sign in with the given settings WITHOUT saving or changing the inbox,
    /// so the setup screen can report success/failure in place.
    func testSignIn(_ a: MailAccount, password pw: String) async -> (ok: Bool, message: String) {
        let matchesSaved = a.username.lowercased() == account.username.lowercased()
            && a.host.lowercased() == account.host.lowercased() && a.authMethod == account.authMethod
        let pass = pw.isEmpty ? (matchesSaved ? loadSavedPassword() : "") : pw
        guard !a.host.isEmpty, !a.username.isEmpty else { return (false, "Enter the server and your user name first.") }
        guard a.usesOAuth || !pass.isEmpty else { return (false, "Paste your app password first.") }
        let c = IMAPClient()
        do {
            try await c.connect(host: a.host, port: a.port, useTLS: a.useTLS)
            try await signIn(c, a, password: pass)
            let n = (try? await c.listFolders().count) ?? 0
            await c.logout()
            return (true, "Signed in to \(a.host) — \(n) folder(s) found. Press Save & Connect.")
        } catch {
            c.disconnect()
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// The folder to SELECT: the saved one if the server has it, else INBOX.
    /// Guards against the demo folder name (or a stale folder) being saved.
    static func resolveFolder(selected: String, available: [String]) -> String {
        if available.contains(selected) { return selected }
        if let inbox = available.first(where: { $0.lowercased() == "inbox" }) { return inbox }
        return available.first ?? "INBOX"
    }

    func changeFolder(_ folder: String) async {
        guard !isDemo else { return }   // demo folder must never reach the saved account
        account.folder = folder; AccountStore.save(account)
        stopIdle()
        await connectAndLoad()
    }

    func loadBody(for message: MailMessage) async -> String {
        if let cached = message.bodyText { return cached }
        guard let c = client, isConnected else { return "Not connected — press Refresh in Mail." }
        do {
            let body = try await c.fetchBody(uid: message.uid)
            try? await c.store(uid: message.uid, flag: "\\Seen", add: true)
            let shown = body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(no text body)" : body
            if let i = messages.firstIndex(where: { $0.uid == message.uid }) { messages[i].isSeen = true; messages[i].bodyText = shown }
            return shown
        } catch { return "Could not load message: \(error.localizedDescription)" }
    }

    func toggleFlag(_ message: MailMessage) async {
        if isDemo {   // demo guide messages: flag on this list only
            if let i = messages.firstIndex(where: { $0.uid == message.uid }) { messages[i].isFlagged.toggle() }
            status = "Demo: \(message.isFlagged ? "unflagged" : "flagged") here only — nothing changed on a real server."
            return
        }
        guard let c = client else { return }
        do {
            try await c.store(uid: message.uid, flag: "\\Flagged", add: !message.isFlagged)
            if let i = messages.firstIndex(where: { $0.uid == message.uid }) { messages[i].isFlagged.toggle() }
        } catch { status = error.localizedDescription }
    }

    var trashFolder: String? { IMAPClient.specialFolder(folders, matching: ["trash", "deleted", "bin"], preferring: IMAPClient.standardTrash) }
    var archiveFolder: String? { IMAPClient.specialFolder(folders, matching: ["archive", "all mail"], preferring: IMAPClient.standardArchive) }

    /// Delete = move to Trash (undoable). Archive = move to Archive/All Mail.
    /// Never expunges permanently — use `permanentlyDelete` after the user confirms.
    func moveToSpecial(_ message: MailMessage, archive: Bool) async {
        await move([message], archive: archive)
    }
    func move(_ batch: [MailMessage], archive: Bool) async {
        if isDemo {   // demo: take them off the list, with Undo; no server involved
            let moved = Set(batch.map(\.uid))
            demoRemoved = messages.filter { moved.contains($0.uid) }
            messages.removeAll { moved.contains($0.uid) }
            lastMove = (batch.compactMap(\.messageID), DemoMailbox.folderName, archive ? "Archive" : "Trash")
            status = "Demo: \(batch.count == 1 ? "message" : "\(batch.count) messages") \(archive ? "archived" : "deleted") here only — nothing changed on a real server. Press Undo (U) to put it back."
            return
        }
        guard let c = client else { status = "Not connected — press Connect first."; return }
        guard let target = archive ? archiveFolder : trashFolder, target != account.folder else {
            status = archive ? "No Archive/All Mail folder on this server." : "No Trash folder on this server."; return
        }
        do {
            for m in batch { try await c.move(uid: m.uid, to: target) }
            let moved = Set(batch.map(\.uid))
            messages.removeAll { moved.contains($0.uid) }
            let ids = batch.compactMap(\.messageID)
            lastMove = ids.isEmpty ? nil : (ids, account.folder, target)
            let what = batch.count == 1 ? "Message" : "\(batch.count) messages"
            status = "\(what) moved to \(target).\(lastMove == nil ? "" : " Press Undo (U) to put it back.")"
        } catch { status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    /// Puts the last deleted/archived message(s) back where they came from.
    func undoLastMove() async {
        if isDemo, lastMove != nil {
            let known = Set(messages.map(\.uid))
            messages += demoRemoved.filter { !known.contains($0.uid) }
            messages.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            demoRemoved = []; lastMove = nil
            status = "Demo: put back."
            return
        }
        guard let mv = lastMove, let c = client else { return }
        isBusy = true; defer { isBusy = false }
        do {
            try await c.select(mv.to)
            var restored = 0
            for id in mv.messageIDs {
                for uid in try await c.uidSearch(IMAPClient.messageIDCriteria(id)) { try await c.move(uid: uid, to: mv.from); restored += 1 }
            }
            lastMove = nil
            await connectAndLoad()
            status = restored > 0 ? "Undone — \(restored) message(s) back in \(mv.from)." : "Could not find the message in \(mv.to) to undo."
        } catch {
            _ = try? await c.select(account.folder)
            status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Permanent delete (\Deleted + UID EXPUNGE). Only call after explicit confirmation.
    func permanentlyDelete(_ message: MailMessage) async {
        if isDemo { await move([message], archive: false); return }   // demo: same as Delete, undoable
        guard let c = client else { return }
        do {
            try await c.delete(uid: message.uid)
            messages.removeAll { $0.uid == message.uid }
            status = "Message permanently deleted."
        } catch { status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    func send(_ msg: OutgoingMessage) async throws {
        if isDemo || !isConnected { throw SMTPError.server("Demo mode — set up a real account (menu 7) to send mail.") }
        let cred: SMTPCredential
        if account.usesOAuth {
            cred = .oauth(accessToken: try await OAuthSignIn.accessToken(method: account.authMethod, user: account.username))
        } else {
            let pw = loadSavedPassword()
            guard !pw.isEmpty else { throw SMTPError.server("No saved password. Open Mail Account and Save first.") }
            cred = .password(pw)
        }
        try await SMTPClient().send(msg, host: account.smtpHost, port: account.smtpPort, username: account.username, credential: cred)
    }

    /// IMAP sign-in with the account's method: app password, or a fresh OAuth token.
    private func signIn(_ c: IMAPClient, _ a: MailAccount, password: String? = nil) async throws {
        if a.usesOAuth {
            let token = try await OAuthSignIn.accessToken(method: a.authMethod, user: a.username)
            try await c.authenticateXOAuth2(username: a.username, accessToken: token)
        } else {
            try await c.login(username: a.username, password: password ?? loadSavedPassword())
        }
    }

    /// "Sign in with Microsoft/Google": provider page → tokens in Keychain → account saved → connect.
    func signInWithProvider(_ p: OAuthProvider, loginHint: String?) async -> (ok: Bool, message: String) {
        do {
            let t = try await OAuthSignIn.shared.signIn(p, loginHint: loginHint)
            guard let email = t.email ?? loginHint, !email.isEmpty else {
                return (false, "Signed in, but \(p.displayName) didn't share your email address. Type it in and try again.")
            }
            var a = MailAccount()
            a.authMethod = p.method; a.username = email
            a.host = p.imapHost; a.port = p.imapPort; a.useTLS = true
            a.smtpHost = p.smtpHost; a.smtpPort = p.smtpPort
            // Replace the old account completely: its app password and any other provider's
            // tokens are never used again, so they shouldn't stay in the Keychain.
            Self.forgetCredentials(of: account, except: p.method, newUser: email)
            guard OAuthTokenStore.save(t, method: p.method, user: email) else {
                return (false, "Signed in, but the sign-in couldn't be saved to the Keychain. Try again.")
            }
            stopIdle()
            if Self.isDifferentMailbox(account, a) { clearMailbox() }
            account = a; AccountStore.save(a); password = ""
            return (true, "Signed in as \(email).")
        } catch {
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Deletes everything stored for `old` except the tokens for (`keep`, `newUser`), which are about to be saved.
    static func forgetCredentials(of old: MailAccount, except keep: AuthMethod, newUser: String) {
        guard !old.username.isEmpty else { return }
        KeychainStore.deletePassword(account: old.username)
        for m in AuthMethod.allCases where m != .password && !(m == keep && old.username == newUser) {
            OAuthTokenStore.delete(method: m, user: old.username)
        }
    }

    func forgetSavedPassword() {
        KeychainStore.deletePassword(account: account.username); password = ""
    }
    func eraseAllData() {
        stopIdle()
        client?.disconnect(); client = nil; idleClient?.disconnect()
        KeychainStore.deleteAll()
        UserDefaults.standard.removeObject(forKey: "mailAccount.v1")
        ComposeDraft.clear()
        account = MailAccount(); password = ""
        loadDemo()
    }

    // MARK: Instant new mail (IMAP IDLE) on a second connection, while the app is open.
    private var idleTask: Task<Void, Never>?
    private var idleClient: IMAPClient?
    private(set) var idleActive = false

    func startIdle() {
        stopIdle()
        guard !isDemo, account.isConfigured else { return }
        let a = account
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let c = IMAPClient(); self.idleClient = c
                do {
                    try await c.connect(host: a.host, port: a.port, useTLS: a.useTLS)
                    try await self.signIn(c, a)
                    guard try await c.capabilities().contains("IDLE") else { c.disconnect(); self.idleActive = false; return }
                    try await c.select(a.folder)
                    self.idleActive = true
                    while !Task.isCancelled {
                        if try await c.idleOnce(timeout: 25 * 60), self.serverSearchQuery == nil, !self.isBusy {
                            await self.connectAndLoad()
                        }
                    }
                } catch {
                    self.idleActive = false; c.disconnect()
                    try? await Task.sleep(nanoseconds: 60_000_000_000)   // network dropped / app was in background: retry
                }
            }
        }
    }
    func stopIdle() {
        idleTask?.cancel(); idleTask = nil
        idleClient?.disconnect(); idleClient = nil; idleActive = false
    }

    func disconnect() async {
        stopIdle(); await client?.logout(); client = nil; password = ""; isConnected = false; messages = []; loadDemo() }
}
