// Mail screens: the inbox list (with local filter, server search and paging),
// `ThreadView` for a whole conversation, and `MailDetailView` for one message.
// Bodies are fetched on demand through `MailStore.loadBody` and shown as plain text.
import SwiftUI

struct MailListView: View {
    let go: (Screen) -> Void
    let setMessage: (String, Bool) -> Void
    @EnvironmentObject var mail: MailStore
    @AppStorage("threadedInbox") private var threaded = true
    @State private var sel = 0
    @State private var confirmPermanent: MailMessage?
    @State private var confirmThread: MailThread?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @FocusState private var searchFocused: Bool

    /// Messages after the local From/Subject filter (server search replaces `mail.messages`).
    var filtered: [MailMessage] {
        let q = mail.searchQuery.lowercased()
        guard !q.isEmpty else { return mail.messages }
        return mail.messages.filter { $0.subject.lowercased().contains(q) || $0.from.lowercased().contains(q) }
    }
    /// One row per conversation (or per message when threads are off).
    var rows: [MailThread] {
        threaded ? MailThreader.threads(filtered)
                 : filtered.map { MailThread(id: "uid:\($0.uid)", messages: [$0]) }
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.termNarrow) private var termNarrow
    @ScaledMetric(relativeTo: .caption) private var dateColumn: CGFloat = 110   // grows with Dynamic Type
    @ScaledMetric(relativeTo: .caption) private var fromColumn: CGFloat = 200
    var body: some View {
        let rows = self.rows
        TermScreen(title: mail.isDemo ? "MAIL INBOX  ─  DEMO" : "MAIL INBOX  ─  \(mail.account.folder)",
                   pfLine: "Esc=Back  Tap/Return=Read  N=New  F=Flag  R=Refresh  T=Threads  U=Undo  /=Search  ↑↓=Move",
                   message: mail.status, isError: false) {
            VStack(spacing: 4) {
                if mail.isDemo {
                    Text("DEMO INBOX — 4 guide messages below. Menu 7 connects real mail.")
                        .font(Term.monoSmall).bold().foregroundStyle(.black)
                        .frame(maxWidth: .infinity).padding(4).background(Term.amber)
                }
                if let q = mail.serverSearchQuery {
                    HStack {
                        Text("SEARCH RESULTS for “\(q)” — whole folder").font(Term.monoSmall).bold().foregroundStyle(.black)
                        Spacer()
                        Button("Clear search") { Task { await mail.clearServerSearch() } }.buttonStyle(.term)
                    }.padding(.horizontal, 4).background(Term.amber)
                }
                toolbar
                searchBar
                if !termNarrow && sizeClass != .compact {
                    HStack { Text("      DATE        FROM                 SUBJECT").bold() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Term.cyan).foregroundStyle(.black).font(Term.monoSmall)
                        .accessibilityHidden(true)
                }
                if rows.isEmpty && !mail.isBusy {
                    Text(mail.isConnected || mail.isDemo ? "No messages to display." : "Press Connect to read \(mail.account.folder) from \(mail.account.host).")
                        .foregroundStyle(Term.amber).padding(8); Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { i, t in row(i, t).id(t.id) }
                                if mail.canLoadOlder && mail.searchQuery.isEmpty {
                                    Button("Load \(min(MailStore.pageSize, mail.olderRemaining)) older messages (\(mail.olderRemaining) more on server)") {
                                        Task { await mail.loadOlder() }
                                    }.buttonStyle(.term).padding(.vertical, 8).disabled(mail.isBusy)
                                }
                            }
                        }
                        .onChange(of: sel) { _, n in if rows.indices.contains(n) { withAnimation { proxy.scrollTo(rows[n].id) } } }
                    }
                }
            }.padding(4)
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true; if mail.account.isConfigured && !mail.isConnected && !mail.isBusy { Task { await mail.connectAndLoad() } } }
        // List keys act only while the list (not a text field) owns focus.
        .onKeyPress(.upArrow) { guard focused else { return .ignored }; sel = max(0, sel - 1); return .handled }
        .onKeyPress(.downArrow) { guard focused else { return .ignored }; sel = min(max(0, rows.count - 1), sel + 1); return .handled }
        .onKeyPress(.pageUp) { guard focused else { return .ignored }; sel = max(0, sel - 10); return .handled }
        .onKeyPress(.pageDown) { guard focused else { return .ignored }; sel = min(max(0, rows.count - 1), sel + 10); return .handled }
        .onKeyPress(.return) { guard focused else { return .ignored }; if rows.indices.contains(sel) { open(rows[sel]) }; return .handled }
        .onKeyPress(.escape) { go(.main); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "fFrRnNtTuU/")) { p in
            guard focused else { return .ignored }
            switch p.characters.lowercased() {
            case "n": go(.compose(prefill: nil))
            case "r": Task { await mail.connectAndLoad() }
            case "t": threaded.toggle(); sel = 0
            case "u": Task { await mail.undoLastMove() }
            case "/": searchFocused = true
            default: if rows.indices.contains(sel) { let m = rows[sel].latest; Task { await mail.toggleFlag(m) } }
            }
            return .handled
        }
        .alert(confirmThread.map { "Delete all \($0.count) messages?" } ?? "",
               isPresented: Binding(get: { confirmThread != nil }, set: { if !$0 { confirmThread = nil } })) {
            Button("Move \(confirmThread?.count ?? 0) to \(mail.trashFolder ?? "Trash")", role: .destructive) {
                if let t = confirmThread { Task { await mail.move(t.messages, archive: false) } }; confirmThread = nil
            }
            Button("Cancel", role: .cancel) { confirmThread = nil }
        } message: { Text("Every message in this conversation moves to \(mail.trashFolder ?? "Trash"). You can Undo right after.") }
        .alert("Permanently delete?", isPresented: Binding(get: { confirmPermanent != nil }, set: { if !$0 { confirmPermanent = nil } })) {
            Button("Delete forever", role: .destructive) { if let m = confirmPermanent { Task { await mail.permanentlyDelete(m) } }; confirmPermanent = nil }
            Button("Cancel", role: .cancel) { confirmPermanent = nil }
        } message: { Text("This server has no Trash folder, so the message can't be recovered.") }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button("✉ New (N)") { go(.compose(prefill: nil)) }.buttonStyle(.term)
            Button(threaded ? "Threads: ON (T)" : "Threads: OFF (T)") { threaded.toggle(); sel = 0 }.buttonStyle(.term)
                .accessibilityLabel("Conversation view \(threaded ? "on" : "off")")
            if mail.lastMove != nil {
                Button("Undo (U)") { Task { await mail.undoLastMove() } }.buttonStyle(.term)
            }
            if !mail.isDemo {
                Picker("Folder", selection: Binding(get: { mail.account.folder },
                                                    set: { f in Task { await mail.changeFolder(f) } })) {
                    ForEach(mail.folders, id: \.self) { Text($0).tag($0) }
                }.frame(maxWidth: 200).font(Term.monoSmall)
            }
            Spacer(minLength: 0)
            Button(mail.isConnected ? "Refresh (R)" : (mail.isDemo && !mail.account.isConfigured ? "Set Up Mail" : "Connect")) {
                if mail.isDemo && !mail.account.isConfigured { go(.account) } else { Task { await mail.connectAndLoad() } }
            }.buttonStyle(.term).disabled(mail.isBusy)
            if mail.isBusy { ProgressView().controlSize(.small) }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Text("FIND:").font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
            TextField("filter loaded mail by sender / subject", text: $mail.searchQuery)
                .font(Term.monoSmall).textFieldStyle(.plain).foregroundStyle(.white)
                .focused($searchFocused).submitLabel(.search)
                .onSubmit { focused = true }
                .accessibilityLabel("Filter loaded messages")
            if !mail.isDemo && !mail.searchQuery.isEmpty {
                Button("Search whole folder") { let q = mail.searchQuery; Task { await mail.searchServer(q) } }
                    .buttonStyle(.term).disabled(mail.isBusy)
            }
        }
    }

    private func open(_ t: MailThread) {
        if t.count > 1 { go(.thread(id: t.id)) } else { go(.mailDetail(uid: t.latest.uid)) }
    }

    private func row(_ i: Int, _ t: MailThread) -> some View {
        let m = t.latest
        let unread = t.unreadCount > 0
        let count = t.count > 1 ? " (\(t.count))" : ""
        // Info part = one tap target / one VoiceOver element. Action buttons sit
        // OUTSIDE it, so a tap on the row can never land on Archive/Delete.
        let info = Group {
            if stacked {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(t.isFlagged ? "⚑" : unread ? "●" : " ").foregroundStyle(sel == i ? Color.black : Term.amber)
                             Text(m.from + count).lineLimit(2).bold(unread); Spacer(); Text(m.listDate()) }
                    Text(t.subject).lineLimit(2).bold(unread)
                }
            } else {
                HStack(spacing: 6) {
                    Text(t.isFlagged ? "⚑" : unread ? "●" : " ").foregroundStyle(sel == i ? Color.black : t.isFlagged ? Term.amber : Term.cyan)
                    Text(String(format: "%-12@", m.listDate() as NSString)).frame(width: dateColumn, alignment: .leading)
                    Text(m.from + count).lineLimit(2).frame(width: fromColumn, alignment: .leading)
                    Text(t.subject).lineLimit(2).bold(unread)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(m.from), \(t.subject)\(t.count > 1 ? ", \(t.count) messages" : ""), \(unread ? "unread" : "read")\(t.isFlagged ? ", flagged" : ""), \(m.listDate())")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(t.count > 1 ? "Opens the conversation" : "Opens the message")
        .onTapGesture { sel = i; open(t) }   // single tap/click opens
        // VoiceOver: swipe up/down on the row to pick Reply/Archive/Delete without opening it.
        .accessibilityAction(named: "Reply") { replyLoaded(m) }
        .accessibilityAction(named: t.isFlagged ? "Unflag" : "Flag") { Task { await mail.toggleFlag(m) } }
        .accessibilityAction(named: "Archive") { Task { await mail.move(t.messages, archive: true) } }
        .accessibilityAction(named: "Delete") { delete(t) }

        return VStack(alignment: .leading, spacing: 2) {
            info
            // Touch: actions are always visible on wide screens (F-016); on narrow screens
            // they show on the selected row, and long-press opens the same menu on any row.
            if sel == i || Self.alwaysShowActions(narrow: stacked) { actionButtons(t) }
        }
        .contextMenu {
            Button("Reply") { replyLoaded(m) }
            Button(t.isFlagged ? "Unflag" : "Flag") { Task { await mail.toggleFlag(m) } }
            Button("Archive") { Task { await mail.move(t.messages, archive: true) } }
            Button(t.count > 1 ? "Delete all \(t.count)" : "Delete", role: .destructive) { delete(t) }
        }
        .font(Term.monoSmall)
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(sel == i ? Term.selectionBg : Color.clear)
        .foregroundStyle(sel == i ? .black : unread ? .white : Term.green)
    }

    /// Always-visible row actions only on touch devices with room for them.
    static func alwaysShowActions(narrow: Bool) -> Bool {
        #if os(iOS)
        return !narrow
        #else
        return false
        #endif
    }

    private func actionButtons(_ t: MailThread) -> some View {
        let m = t.latest
        return HStack(spacing: 8) {
            Button("Reply") { replyLoaded(m) }.buttonStyle(.term)
            Button(t.isFlagged ? "Unflag" : "Flag") { Task { await mail.toggleFlag(m) } }.buttonStyle(.term)
            Button("Archive") { Task { await mail.move(t.messages, archive: true) } }.buttonStyle(.term)
            Spacer().frame(width: 16)
            Button(t.count > 1 ? "Delete all \(t.count)" : "Delete") { delete(t) }.buttonStyle(.termDestructive)
        }.padding(.vertical, 4)
    }

    /// Narrow screens and the largest text sizes use the two-line stacked row (F-019).
    private var stacked: Bool { sizeClass == .compact || termNarrow || typeSize.isAccessibilitySize }

    private func delete(_ t: MailThread) {
        if !mail.isDemo && mail.isConnected && mail.trashFolder == nil && t.count == 1 { confirmPermanent = t.latest }
        else if t.count > 1 { confirmThread = t }   // F-017: whole conversations confirm with the count
        else { Task { await mail.move(t.messages, archive: false) } }
    }

    /// Reply with the real quoted text, loading it first if it isn't cached yet (F-003).
    private func replyLoaded(_ m: MailMessage) {
        Task {
            let body: String
            if let b = m.bodyText { body = b } else if mail.isDemo { body = "" } else { body = await mail.loadBody(for: m) }
            go(.compose(prefill: .reply(to: m, quoting: body)))
        }
    }
}

/// Whole conversation, oldest → newest, each message expanded.
struct ThreadView: View {
    let id: String; let go: (Screen) -> Void
    @EnvironmentObject var mail: MailStore
    @State private var bodies: [UInt32: String] = [:]
    @State private var confirmDelete = false
    var thread: MailThread? { MailThreader.threads(mail.messages).first { $0.id == id } }

    var body: some View {
        TermScreen(title: "CONVERSATION", pfLine: "Esc=Back  R=Reply to latest", message: mail.status, isError: false) {
            if let t = thread {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(t.subject)  —  \(t.count) messages").bold().foregroundStyle(.white)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: 8) {
                            Button("Reply to latest") { reply(t.latest) }.buttonStyle(.termProminent)
                            Button("Archive conversation") { Task { await mail.move(t.messages, archive: true); go(.mail) } }.buttonStyle(.term)
                            Spacer().frame(width: 16)
                            Button("Delete conversation") { confirmDelete = true }.buttonStyle(.termDestructive)
                        }
                        ForEach(t.messages) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                Rectangle().fill(Term.green).frame(height: 1).accessibilityHidden(true)
                                HStack {
                                    Text(m.from).bold().foregroundStyle(Term.cyan).accessibilityAddTraits(.isHeader)
                                    Spacer(); Text(m.listDate()).foregroundStyle(Term.dimGreen)
                                }
                                Text(bodies[m.uid] ?? "Loading…").foregroundStyle(Term.green).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 8) {
                                    Button("Reply") { reply(m) }.buttonStyle(.term)
                                    Button("Forward") { go(.compose(prefill: ComposePrefill(subject: "Fwd: " + m.subject, body: "— Forwarded from \(m.from):\n\n" + (bodies[m.uid] ?? "")))) }.buttonStyle(.term)
                                }
                            }
                            .task { if bodies[m.uid] == nil { bodies[m.uid] = await mail.loadBody(for: m) } }
                        }
                    }.font(Term.monoSmall).padding(8)
                }
            } else {
                Text("This conversation is no longer loaded.").foregroundStyle(Term.amber).padding(8)
            }
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.escape) { go(.mail); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "rR")) { _ in if let t = thread { reply(t.latest) }; return .handled }
        .alert("Delete all \(thread?.count ?? 0) messages?", isPresented: $confirmDelete) {
            Button("Move \(thread?.count ?? 0) to \(mail.trashFolder ?? "Trash")", role: .destructive) {
                if let t = thread { Task { await mail.move(t.messages, archive: false); go(.mail) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Every message in this conversation moves to \(mail.trashFolder ?? "Trash"). You can Undo right after.") }
    }
    private func reply(_ m: MailMessage) {
        Task {
            let body: String
            if let b = bodies[m.uid] { body = b } else { body = await mail.loadBody(for: m) }
            go(.compose(prefill: .reply(to: m, quoting: body)))
        }
    }
}

struct MailDetailView: View {
    let uid: UInt32; let go: (Screen) -> Void; let setMessage: (String, Bool) -> Void
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var contacts: AddressBookStore
    @State private var bodyText: String = "Loading…"
    @State private var note = ""
    var message: MailMessage? { mail.messages.first { $0.uid == uid } }
    var body: some View {
        TermScreen(title: "MESSAGE", pfLine: "Esc=Back  F=Flag  R=Reply", message: mail.status, isError: false) {
            VStack(alignment: .leading, spacing: 5) {
                if !mail.isDemo && !mail.isConnected {
                    HStack {
                        Text("Not connected — the message text and actions need the server.").foregroundStyle(.black)
                        Spacer()
                        Button("Connect & retry") {
                            Task { await mail.connectAndLoad(); if let m = message { bodyText = await mail.loadBody(for: m) } }
                        }.buttonStyle(.term)
                    }.font(Term.monoSmall).padding(4).background(Term.amber)
                }
                if let m = message {
                    field("FROM", m.from); field("TO", m.to); field("SUBJECT", m.subject); field("DATE", m.listDate())
                    let loading = bodyText == "Loading…"
                    let primary = HStack(spacing: 8) {
                        Button(loading ? "Reply (loading…)" : "Reply") { go(.compose(prefill: .reply(to: m, quoting: bodyText))) }
                            .buttonStyle(.termProminent).disabled(loading)
                        Button("Forward") { go(.compose(prefill: ComposePrefill(subject: "Fwd: " + m.subject, body: "— Forwarded from \(m.from):\n\n" + bodyText))) }
                            .buttonStyle(.term).disabled(loading)
                        Button(m.isFlagged ? "Unflag" : "Flag") { Task { await mail.toggleFlag(m) } }.buttonStyle(.term)
                    }
                    let secondary = HStack(spacing: 8) {
                        Button("Archive") { Task { await mail.moveToSpecial(m, archive: true); go(.mail) } }.buttonStyle(.term)
                        Button("Add Sender") {
                            note = contacts.addFromAddress(m.from) != nil ? "Saved to Address Book." : "Could not read the sender's address."
                        }.buttonStyle(.term).accessibilityLabel("Add Sender to Address Book")
                        Spacer().frame(width: 16)
                        Button("Delete") { Task { await mail.moveToSpecial(m, archive: false); go(.mail) } }.buttonStyle(.termDestructive)
                    }
                    // One row when it fits, otherwise two — never scrolled out of sight (F-013).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { primary; secondary }
                        VStack(alignment: .leading, spacing: 6) { primary; secondary }
                    }
                    if !note.isEmpty { Text(note).font(Term.monoSmall).foregroundStyle(Term.amber) }
                }
                Rectangle().fill(Term.green).frame(height: 1).accessibilityHidden(true)
                ScrollView { Text(bodyText).font(Term.monoSmall).foregroundStyle(Term.green)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
            }.padding(8)
        }
        .task { if let m = message { bodyText = await mail.loadBody(for: m) } }
        .focusable().focusEffectDisabled()
        .onKeyPress(.escape) { go(.mail); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "fFrR")) { p in
            guard let m = message else { return .ignored }
            if p.characters.lowercased() == "r" { go(.compose(prefill: .reply(to: m, quoting: bodyText))) }
            else { Task { await mail.toggleFlag(m) } }
            return .handled
        }
    }
    private func field(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) { Text(k).bold().foregroundStyle(Term.cyan).frame(width: 80, alignment: .leading); Text(v).foregroundStyle(.white) }
            .font(Term.monoSmall).accessibilityElement(children: .combine)
    }
}
