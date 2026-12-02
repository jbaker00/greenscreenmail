// App entry point: creates the three stores (to-dos, mail, address book), injects them
// into ContentView, and on the Mac adds menu shortcuts and a native Settings window.
// Also defines `Screen` (every screen the app can show) and reply prefill logic.
import SwiftUI

@main
struct GreenScreenMailApp: App {
    @StateObject private var todos = TodoStore()
    @StateObject private var mail = MailStore()
    @StateObject private var contacts = AddressBookStore()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(todos)
                .environmentObject(mail)
                .environmentObject(contacts)
                #if os(macOS)
                .frame(minWidth: 320, minHeight: 420)   // Mac window minimum only — iPhone landscape is ~400pt tall
                #endif
        }
        #if os(macOS)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandMenu("Mail") {
                Button("Mail Inbox") { NotificationCenter.default.post(name: .goMail, object: nil) }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("To-Do List") { NotificationCenter.default.post(name: .goTodos, object: nil) }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Refresh Mail") { NotificationCenter.default.post(name: .refreshMail, object: nil) }
                    .keyboardShortcut("r", modifiers: [.command])
            }
        }
        #endif
        #if os(macOS)
        Settings {
            AppSettingsView().environmentObject(mail)
        }
        #endif
    }
}

extension Notification.Name {
    static let goMail = Notification.Name("goMail")
    static let goTodos = Notification.Name("goTodos")
    static let refreshMail = Notification.Name("refreshMail")
}

enum Screen: Equatable {
    case main, mail, todos, dueToday, completed, help, account, addressBook
    case todoForm(id: Int?)        // nil = add
    case mailDetail(uid: UInt32)
    case todoDetail(id: Int)
    case compose(prefill: ComposePrefill?)
    case thread(id: String)

    /// Screens that are forms/drafts: never returned to via Back once left.
    var isTransient: Bool {
        switch self { case .todoForm, .compose: return true; default: return false }
    }
}

struct ComposePrefill: Equatable {
    var to: String = ""
    var subject: String = ""
    var body: String = ""
    var inReplyTo: String? = nil

    /// Reply to `m`: address the sender, add "Re:" once, quote the body,
    /// and thread it (In-Reply-To/References) via the original Message-ID.
    static func reply(to m: MailMessage, quoting body: String) -> ComposePrefill {
        let subject = m.subject.lowercased().hasPrefix("re:") ? m.subject : "Re: " + m.subject
        let limit = 4000
        let trimmed = body.count > limit
        let quoted = body.isEmpty ? "" : "\n\n— On \(m.listDate()), \(m.from) wrote:\n" +
            body.prefix(limit).split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> " + $0 }.joined(separator: "\n") +
            (trimmed ? "\n> [… quote trimmed to \(limit) characters — the full message is in your mailbox]" : "")
        return ComposePrefill(to: OutgoingMessage.splitAddresses(m.from).first ?? m.from,
                              subject: subject, body: quoted, inReplyTo: m.messageID)
    }
}
