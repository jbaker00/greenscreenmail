// The numbered main menu (1 Mail Inbox … 9 Address Book). Tap a row, press its number
// key, or move with the arrow keys and press Return.
import SwiftUI

struct MainMenuView: View {
    let go: (Screen) -> Void
    let message: String; let isError: Bool
    @EnvironmentObject var todos: TodoStore
    @EnvironmentObject var mail: MailStore
    @State private var sel = 0
    @FocusState private var focused: Bool
    @Environment(\.termNarrow) private var narrow
    @ObservedObject private var engagement = Engagement.shared

    var items: [(num: String, name: String, desc: String, screen: Screen)] {
        var list = Self.baseItems
        if !mail.account.isConfigured {
            list[0] = ("1", "MAIL INBOX (DEMO)", "Try 4 guide messages — then choose 7 to connect your mail", .mail)
        }
        return list
    }
    static let baseItems: [(num: String, name: String, desc: String, screen: Screen)] = [
        ("1", "MAIL INBOX", "Read, reply and file your email", .mail),
        ("2", "TO-DO LIST", "View, check off, and file your items", .todos),
        ("3", "ADD ITEM", "Enter a new to-do on the note form", .todoForm(id: nil)),
        ("4", "DUE TODAY", "Only items due today or overdue", .dueToday),
        ("5", "COMPLETED FILE", "Review finished items", .completed),
        ("6", "FIND MAIL", "Search your mail (type FIND <text> on the ===> line)", .mail),
        ("7", "MAIL ACCOUNT", "Connect your email, sounds, and your data", .account),
        ("8", "HELP", "Mouse, arrow keys and keyboard shortcuts", .help),
        ("9", "ADDRESS BOOK", "Names for Compose — add and pick recipients", .addressBook),
    ]

    var body: some View {
        TermScreen(title: "MAIN MENU  ─  SELECT AN ACTIVITY",
                    pfLine: "↑↓=Move  Return/tap=Select  1-9=Select  6=Find  8=Help  Type commands in ===> below",
                    message: mail.status.isEmpty ? message : message, isError: isError) {
            ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Type a number, click an item, or move with ↑/↓ and press Return.")
                    .font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 6)
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    Group {
                        if narrow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(sel == i ? "▸" : " ") \(item.num)   \(item.name)").bold()
                                Text(item.desc).font(Term.monoSmall).foregroundStyle(sel == i ? .black : Term.green).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack(spacing: 12) {
                                Text("\(sel == i ? "▸" : " ") \(item.num)   \(item.name)")
                                    .bold().frame(minWidth: 150, alignment: .leading)
                                Text(item.desc).foregroundStyle(sel == i ? .black : Term.green).fixedSize(horizontal: false, vertical: true)
                                if item.num == "1" && mail.account.isConfigured && mail.unreadCount > 0 {
                                    Text("(\(mail.unreadCount) unread)").foregroundStyle(Term.amber).bold()
                                }
                            }
                        }
                    }
                    .frame(minHeight: 44)
                    .padding(.vertical, 5).padding(.horizontal, 6)
                    .background(sel == i ? Term.selectionBg : Color.clear)
                    .foregroundStyle(sel == i ? .black : .white)
                    .contentShape(Rectangle())
                    .onTapGesture { sel = i; go(item.screen) }   // mouse / touch
                    .accessibilityAddTraits(.isButton)
                }
                Spacer(minLength: 12)
                Text("You have \(todos.openCount) open to-do item(s).")
                    .foregroundStyle(Term.amber).bold().font(Term.monoSmall)
                if mail.account.isConfigured {
                    Text(mail.isConnected
                         ? "Mail: \(mail.account.username) @ \(mail.account.host) — \(mail.messages.count) messages"
                         : "Mail: \(mail.account.username) @ \(mail.account.host) — choose 1 to connect")
                        .foregroundStyle(Term.cyan).font(Term.monoSmall)
                } else {
                    Text("Mail not set up yet — choose 7 MAIL ACCOUNT to connect Gmail, Outlook, iCloud or other email.")
                        .foregroundStyle(Term.amber).font(Term.monoSmall)
                }
            }.padding(6)
            }   // ScrollView: iPhone landscape is too short for all 9 items
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true; if !mail.account.isConfigured && sel == 0 { sel = 6 } }   // first run: highlight 7 MAIL ACCOUNT
        .onKeyPress(.upArrow) { sel = max(0, sel - 1); return .handled }
        .onKeyPress(.downArrow) { sel = min(items.count - 1, sel + 1); return .handled }
        .onKeyPress(.return) { go(items[sel].screen); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "123456789")) { press in
            if let n = Int(press.characters), items.indices.contains(n - 1) { go(items[n - 1].screen); return .handled }
            return .ignored
        }
    }

}
