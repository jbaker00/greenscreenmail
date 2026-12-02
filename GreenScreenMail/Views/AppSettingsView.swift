import SwiftUI

/// Native Settings window (macOS: GreenScreen Mail ▸ Settings…, ⌘,).
/// This is the SAME account data as the in-app green MAIL ACCOUNT screen —
/// two doors, one store (AccountStore + Keychain via MailStore). The green
/// screen remains the only settings surface in the iPad binary and on iOS,
/// where apps have no Settings menu.
struct AppSettingsView: View {
    @EnvironmentObject var mail: MailStore
    @State private var draft = MailAccount()
    @State private var password = ""
    @State private var preset = "Gmail"
    @State private var soundRaw: String = MailSoundStore.selected.rawValue
    @State private var savedNote = ""

    var body: some View {
        Form {
            Section("Provider") {
                Picker("Preset", selection: $preset) {
                    ForEach(MailAccount.presets, id: \.name) { Text($0.name).tag($0.name) }
                }
                .onChange(of: preset) { _, name in
                    if let p = MailAccount.presets.first(where: { $0.name == name }), !p.host.isEmpty {
                        draft.host = p.host; draft.port = 993; draft.useTLS = true
                        draft.smtpHost = MailAccount.defaultSMTPHost(forIMAPHost: p.host); draft.smtpPort = 465
                    }
                }
                Text("Gmail and iCloud need an app password (Outlook uses Sign in with Microsoft). The Mail Account screen (menu 7) shows the steps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("IMAP (reading)") {
                TextField("Host", text: $draft.host)
                TextField("Port", value: $draft.port, format: .number)
                Toggle("Use TLS (993)", isOn: $draft.useTLS)
                TextField("Starting folder", text: $draft.folder)
            }
            Section("SMTP (sending)") {
                TextField("Host", text: $draft.smtpHost)
                TextField("Port (465 TLS in v1)", value: $draft.smtpPort, format: .number)
            }
            Section("Account") {
                TextField("User name", text: $draft.username)
                SecureField("Password / app password", text: $password)
                Text("Stored only in the Keychain; sent only to your mail server.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("New mail sound") {
                Picker("Sound", selection: Binding(get: { soundRaw },
                        set: { soundRaw = $0; MailSoundStore.selected = MailSound(rawValue: $0) ?? .twoToneDrop })) {
                    ForEach(MailSound.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Button("Play Test Sound") { MailSoundPlayer.shared.play(MailSound(rawValue: soundRaw) ?? .twoToneDrop) }
            }
            Section {
                Button("Save") {
                    if draft.smtpHost.isEmpty { draft.smtpHost = MailAccount.defaultSMTPHost(forIMAPHost: draft.host) }
                    mail.saveAccount(draft, password: password)
                    savedNote = "Saved. The green Mail Account screen shows the same settings."
                }
                .keyboardShortcut(.return, modifiers: [.command])
                if !savedNote.isEmpty { Text(savedNote).font(.caption).foregroundStyle(.secondary) }
                Button("Forget Saved Password", role: .destructive) {
                    mail.forgetSavedPassword(); password = ""
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear {
            draft = mail.account; password = mail.loadSavedPassword()
            preset = MailAccount.presets.first(where: { $0.host == draft.host })?.name ?? "Custom"
        }
    }
}
