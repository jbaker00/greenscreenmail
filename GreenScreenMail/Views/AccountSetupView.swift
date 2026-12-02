import SwiftUI

/// Flat green-screen form (no system Form cards): black background, cyan
/// section heads with a green rule, labelled fields underlined in green.
struct AccountSetupView: View {
    let go: (Screen) -> Void
    let setMessage: (String, Bool) -> Void
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var todos: TodoStore
    @EnvironmentObject var contacts: AddressBookStore
    @State private var pickedByHand = false
    @State private var autoPickNote = ""
    @State private var draft = MailAccount()
    @State private var password = ""
    @State private var preset = "Gmail"
    @AppStorage(AddressBookStore.autoSaveSentKey) private var autoSaveSent = true
    /// Tab/Return order: User → Password → Folder (common path); Advanced: Host → Port → SMTP Host → SMTP Port → User.
    private enum Field { case host, port, smtpHost, smtpPort, username, password, folder }
    @FocusState private var focus: Field?
    @State private var soundRaw: String = MailSoundStore.selected.rawValue

    @State private var testing = false
    @State private var testResult: (ok: Bool, message: String)? = nil
    @State private var showPassword = false
    @State private var confirmErase = false
    @State private var signingIn = false

    /// The "Sign in with …" provider for the chosen preset, if any.
    private var oauthProvider: OAuthProvider? {
        if preset.hasPrefix("Outlook") { return .microsoft }
        if preset == "Gmail" && OAuthConfig.googleSignInEnabled { return .google }
        return nil
    }
    /// Outlook.com and Microsoft 365 no longer accept passwords from mail apps.
    private var passwordStepsApply: Bool { !preset.hasPrefix("Outlook") && !draft.usesOAuth }

    var body: some View {
        TermScreen(title: "MAIL ACCOUNT  ─  SETUP",
                   pfLine: "Esc=Back  Tab/Return=Next field  ⌘Return=Save & Connect  Password is kept only in the Keychain",
                   message: "", isError: false) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    #if os(macOS)
                    Text("Same settings as the Mac app menu: GreenScreen Mail ▸ Settings… (⌘,) — two places, one saved account.")
                        .font(Term.monoSmall).foregroundStyle(Term.cyan)
                    #endif
                    Text(oauthProvider != nil
                         ? "Pick your provider, then sign in on its own page."
                         : "Three steps: 1 pick your provider · 2 get an app password · 3 paste it and Test Sign-In.")
                        .font(Term.monoSmall).bold().foregroundStyle(.white)
                    sectionHead("1  PROVIDER — WHO RUNS YOUR EMAIL?")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(MailAccount.presets, id: \.name) { p in
                                Button(p.name) { choose(p) }
                                    .buttonStyle(TermButtonStyle(prominent: preset == p.name))
                                    .accessibilityAddTraits(preset == p.name ? .isSelected : [])
                            }
                        }
                    }.padding(.bottom, 4)
                    if !autoPickNote.isEmpty {
                        Text(autoPickNote).font(Term.monoSmall).foregroundStyle(Term.amber)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if !draft.host.isEmpty && oauthProvider == nil {
                        Text("Filled in for you: reading server \(draft.host):\(draft.port), sending server \(draft.smtpHost):\(draft.smtpPort).")
                            .font(Term.monoSmall).foregroundStyle(Term.dimGreen)
                    }

                    if draft.usesOAuth, let p = OAuthProvider.forMethod(draft.authMethod) {
                        signedInPanel(p)
                    } else if let p = oauthProvider {
                        oauthPanel(p)
                    }
                    if passwordStepsApply {
                    sectionHead(oauthProvider != nil ? "OR USE AN APP PASSWORD" : "2  APP PASSWORD — A SPECIAL PASSWORD JUST FOR THIS APP (OPENS SAFARI)")
                    Text("Your provider makes a separate password for mail apps. Your normal password will NOT work. Open the link for your provider, create one, copy it, then come back here.")
                        .font(Term.monoSmall).foregroundStyle(Term.amber).padding(.bottom, 8)
                    Group {
                        // X-01: only the picked provider's help, so there is one obvious next step.
                        ForEach(Self.appPasswordHelp(forPreset: preset), id: \.self) { key in
                            switch key {
                            case "gmail":
                                helpLink("Gmail — create an app password", "https://myaccount.google.com/apppasswords",
                                         "Needs 2-Step Verification on. Name it “GreenScreen Mail”, copy the 16-letter code.")
                            case "icloud":
                                helpLink("iCloud — create an app-specific password", "https://account.apple.com/",
                                         "Sign in → Sign-In and Security → App-Specific Passwords → Generate.")
                            default:
                                Text("Custom server: use the password your mail provider or IT department gives you for mail apps (often called an app password).")
                                    .font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 12)
                            }
                        }
                    }

                    sectionHead("3  SIGN IN")
                    field("Email address (user name)") {
                        TextField("you@example.com", text: $draft.username).textContentType(.emailAddress)   // not .username: that pairs with Password AutoFill, which offers the NORMAL password
                            #if os(iOS)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .password }
                            .onChange(of: draft.username) { _, new in
                                // Typed a well-known address under the wrong (or default) provider → switch to the right one.
                                if !pickedByHand, let p = MailAccount.preset(forEmail: new), p.name != preset, !draft.usesOAuth {
                                    choose(p, keepFocus: true, byHand: false)
                                    autoPickNote = "Provider set to \(p.name) from your address. Tap another provider above to change it."
                                    AccessibilityNotification.Announcement(autoPickNote).post()
                                }
                                if let u = MailAccount.unsupportedProvider(forEmail: new) {
                                    autoPickNote = "\(u) Mail isn't supported yet: \(u) no longer lets most accounts make the app password this app needs. Gmail, Outlook and iCloud work."
                                } else if autoPickNote.contains("isn't supported") { autoPickNote = "" }
                            }
                    }
                    field("App password (\(password.filter { !$0.isWhitespace }.count) characters)") {
                        HStack {
                            Group {
                                if showPassword { TextField("paste the app password", text: $password) }
                                else { SecureField("paste the app password", text: $password) }
                            }
                            // .oneTimeCode keeps Password AutoFill (and its Touch ID prompt) away: it would fill
                            // the account's normal password, which mail servers reject. App passwords are pasted.
                            .textContentType(.oneTimeCode).autocorrectionDisabled()
                            .focused($focus, equals: .password).submitLabel(.next).onSubmit { focus = .folder }
                            .accessibilityLabel("App password")
                            Button(showPassword ? "Hide" : "Show") { showPassword.toggle() }.buttonStyle(.term)
                            #if os(iOS)
                            Button("Paste") {
                                if let p = UIPasteboard.general.string { password = p.trimmingCharacters(in: .whitespacesAndNewlines) }
                            }.buttonStyle(.term)
                            #endif
                        }
                    }
                    HStack(spacing: 10) {
                        Button(testing ? "Testing…" : "Test Sign-In") { test() }.buttonStyle(.term).disabled(testing)
                        Button("Save & Connect") { saveAndConnect() }
                            .buttonStyle(.termProminent)
                            .keyboardShortcut(.return, modifiers: [.command])
                        if testing { ProgressView().controlSize(.small) }
                    }.padding(.bottom, 6)
                    if let r = testResult {
                        Text((r.ok ? "✓ " : "✕ ") + r.message).font(Term.monoSmall).bold()
                            .foregroundStyle(r.ok ? Term.green : Term.red)
                            .accessibilityLabel((r.ok ? "Success: " : "Problem: ") + r.message)
                    }
                    }   // passwordStepsApply

                    sectionHead("NEW MAIL SOUND")
                    HStack {
                        Picker("Sound", selection: Binding(get: { soundRaw }, set: { soundRaw = $0; MailSoundStore.selected = MailSound(rawValue: $0) ?? .twoToneDrop })) {
                            ForEach(MailSound.allCases) { s in Text(s.label).tag(s.rawValue) }
                        }.font(Term.monoSmall).foregroundStyle(Term.green)
                        Button("Play") { MailSoundPlayer.shared.play(MailSound(rawValue: soundRaw) ?? .twoToneDrop) }.buttonStyle(.term)
                    }
                    Text("Choose “None (silent)” for no sound. All sounds are original recordings made for this app.")
                        .font(Term.monoSmall).foregroundStyle(Term.dimGreen)

                    sectionHead("ADDRESS BOOK")
                    Toggle(isOn: $autoSaveSent) {
                        Text("Save people I send mail to in the Address Book").font(Term.monoSmall).foregroundStyle(.white)
                    }.tint(Term.green).frame(minHeight: 44)
                    Text("New addresses only. Names you already saved are never changed. Kept on this device.")
                        .font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 8)

                    sectionHead("ADVANCED — SERVER DETAILS (FILLED IN BY THE PROVIDER BUTTON)")
                    field("Reading mail server (IMAP host)") {
                        TextField("imap.gmail.com", text: $draft.host).textContentType(.URL)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .host).submitLabel(.next).onSubmit { focus = .port }
                    }
                    field("Reading port") {
                        TextField("993", value: $draft.port, format: .number)
                            .focused($focus, equals: .port).submitLabel(.next).onSubmit { focus = .smtpHost }
                    }
                    field("Encryption") {
                        Toggle("Use TLS (secure connection, port 993)", isOn: $draft.useTLS).font(Term.monoSmall).foregroundStyle(Term.green)
                    }
                    if !draft.useTLS {
                        Text("WARNING: without TLS your password is sent unencrypted. The app only allows this for local test servers (.local / private network addresses).")
                            .font(Term.monoSmall).bold().foregroundStyle(Term.amber).padding(.bottom, 6)
                    }
                    field("Sending mail server (SMTP host)") {
                        TextField("smtp.gmail.com", text: $draft.smtpHost).textContentType(.URL)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .smtpHost).submitLabel(.next).onSubmit { focus = .smtpPort }
                    }
                    field("Sending port (465 = secure, 587 = STARTTLS)") {
                        TextField("465", value: $draft.smtpPort, format: .number)
                            .focused($focus, equals: .smtpPort).submitLabel(.next).onSubmit { focus = .username }
                    }
                    if draft.smtpPort != 465 && !SMTPClient.usesStartTLS(port: draft.smtpPort) {
                        Text("Sending works on port 465 or 587. Set one of those or replies will fail.")
                            .font(Term.monoSmall).bold().foregroundStyle(Term.amber).padding(.bottom, 6)
                    }
                    field("Starting folder") {
                        TextField("INBOX", text: $draft.folder)
                            .focused($focus, equals: .folder).submitLabel(.done).onSubmit { saveAndConnect() }
                    }

                    sectionHead("LIKE THE APP?")
                    Link("Rate GreenScreen Mail on the App Store", destination: Engagement.writeReviewURL)
                        .font(Term.monoSmall).foregroundStyle(Term.green).frame(minHeight: 44).padding(.bottom, 4)

                    sectionHead("YOUR DATA")
                    Text("Your app password stays in this device's Keychain and is sent only to your mail provider. To-dos and names stay on this device.")
                        .font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 8)
                    HStack(spacing: 10) {
                        if mail.account.isConfigured {
                            Button("Forget Saved Password") {
                                mail.forgetSavedPassword(); password = ""
                                setMessage("Saved password removed from the Keychain.", false)
                            }.buttonStyle(.term)
                        }
                        Spacer().frame(width: 24)
                        Button("Erase All App Data…") { confirmErase = true }.buttonStyle(.termDestructive)
                    }.padding(.bottom, 14)
                }.padding(10)
            }
        }
        .onAppear { draft = mail.account
                    if draft.folder == DemoMailbox.folderName { draft.folder = "INBOX" }
                    password = mail.loadSavedPassword()
                    preset = MailAccount.presets.first(where: { $0.host == draft.host })?.name ?? "Custom"
                    // Only jump into the email field on first setup. Focusing it on every visit
                    // made the system Passwords (Touch ID) pop-up appear when people came back
                    // just to sign out or change the sound.
                    if Self.autoFocusEmail(configured: mail.account.isConfigured) { focus = .username } }
        .onKeyPress(.escape) { go(.main); return .handled }
        .alert("Erase all app data?", isPresented: $confirmErase) {
            Button("Erase Everything", role: .destructive) { eraseAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your saved app password (Keychain), account settings, unsent draft, all to-dos and all Address Book names from this device. Your email on the server is not touched. This can't be undone.")
        }
    }

    private func choose(_ p: (name: String, host: String), keepFocus: Bool = false, byHand: Bool = true) {
        preset = p.name; testResult = nil
        if byHand { pickedByHand = true; autoPickNote = "" }
        if !p.host.isEmpty { draft.host = p.host; draft.port = 993; draft.useTLS = true; draft.smtpHost = MailAccount.defaultSMTPHost(forIMAPHost: p.host); draft.smtpPort = MailAccount.defaultSMTPPort(forIMAPHost: p.host) }
        if draft.usesOAuth && OAuthProvider.forMethod(draft.authMethod)?.imapHost != p.host { draft.authMethod = .password }
        if !keepFocus { focus = .username }
    }

    private func test() {
        testing = true; testResult = nil
        let a = draft; let pw = password
        Task { testResult = await mail.testSignIn(a, password: pw); testing = false }
    }

    private func eraseAll() {
        mail.eraseAllData()
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(Brand.todosFile))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(Brand.contactsFile))
        todos.items = []; todos.save()          // F-005: gone now, not after a relaunch
        contacts.contacts = []; contacts.save()
        draft = MailAccount(); password = ""; testResult = nil
        setMessage("All app data erased from this device.", false)
    }

    private func saveAndConnect() {
        if draft.smtpHost.isEmpty { draft.smtpHost = MailAccount.defaultSMTPHost(forIMAPHost: draft.host) }
        mail.saveAccount(draft, password: password)
        setMessage("Account saved. Connecting…", false)
        go(.mail)
    }

    private func sectionHead(_ title: String) -> some View { TermSectionHead(title: title) }

    @ViewBuilder private func oauthPanel(_ p: OAuthProvider) -> some View {
        sectionHead("2  SIGN IN WITH \(p.displayName.uppercased())")
        if p.isConfigured {
            Text("Opens \(p.displayName)'s own sign-in page. GreenScreen Mail never sees your password; it keeps only a sign-in token in this device's Keychain.")
                .font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 6)
            field("Email address (optional — fills in the sign-in page)") {
                TextField("you@example.com", text: $draft.username)
                    #if os(iOS)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
            }
            HStack(spacing: 10) {
                Button(signingIn ? "Waiting for \(p.displayName)…" : "Sign in with \(p.displayName)") { oauthSignIn(p) }
                    .buttonStyle(.termProminent).disabled(signingIn)
                if signingIn { ProgressView().controlSize(.small) }
            }.padding(.bottom, 6)
            if p.method == .microsoft {
                Text("Work or school account: your IT department may need to approve GreenScreen Mail the first time.")
                    .font(Term.monoSmall).foregroundStyle(Term.dimGreen)
            }
        } else {
            Text("\(p.displayName) accounts need Sign in with \(p.displayName), which isn't switched on in this build yet. Passwords no longer work for them.")
                .font(Term.monoSmall).bold().foregroundStyle(.black).padding(6)
                .frame(maxWidth: .infinity, alignment: .leading).background(Term.amber)
        }
        if let r = testResult {
            Text((r.ok ? "✓ " : "✕ ") + r.message).font(Term.monoSmall).bold()
                .foregroundStyle(r.ok ? Term.green : Term.red).padding(.top, 4)
        }
    }

    @ViewBuilder private func signedInPanel(_ p: OAuthProvider) -> some View {
        sectionHead("2  SIGNED IN")
        Text("Signed in with \(p.displayName) as \(draft.username).")
            .font(Term.mono).foregroundStyle(.white)
        HStack(spacing: 10) {
            Button("Open Inbox") { go(.mail) }.buttonStyle(.termProminent)
            Button("Sign Out") {
                OAuthTokenStore.delete(method: draft.authMethod, user: draft.username)
                draft.authMethod = .password; mail.saveAccount(draft, password: "")
                testResult = nil; focus = nil   // don't land in the email field: that brings up the Passwords pop-up
                setMessage("Signed out of \(p.displayName). The sign-in token was removed from this device.", false)
            }.buttonStyle(.term)
        }.padding(.vertical, 6)
        if let r = testResult {
            Text((r.ok ? "✓ " : "✕ ") + r.message).font(Term.monoSmall).bold()
                .foregroundStyle(r.ok ? Term.green : Term.red)
        }
    }

    private func oauthSignIn(_ p: OAuthProvider) {
        signingIn = true; testResult = nil
        let hint = draft.username.contains("@") ? draft.username : nil
        Task {
            let r = await mail.signInWithProvider(p, loginHint: hint)
            signingIn = false; testResult = r
            if r.ok { draft = mail.account; setMessage(r.message + " Connecting…", false); go(.mail) }
        }
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
            content().font(Term.mono).foregroundStyle(.white).textFieldStyle(.plain)
            Rectangle().fill(Term.ruleGreen).frame(height: 1).accessibilityHidden(true)
        }.padding(.bottom, 10)
    }

    static func autoFocusEmail(configured: Bool) -> Bool { !configured }

    /// Which app-password help to show for a preset (X-01).
    static func appPasswordHelp(forPreset preset: String) -> [String] {
        switch preset {
        case "Gmail": return ["gmail"]
        case "iCloud": return ["icloud"]
        default: return ["custom"]
        }
    }

    private func helpLink(_ title: String, _ url: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Link(destination: URL(string: url)!) {
                Text(title + "  ↗").font(Term.mono).foregroundStyle(Term.green).underline()
            }
            Text(note).font(Term.monoSmall).foregroundStyle(Term.dimGreen)
        }.padding(.bottom, 12)
    }
}
