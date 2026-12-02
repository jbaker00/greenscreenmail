// Root view: the green terminal frame, back-stack navigation (`NavStack`), keyboard
// shortcuts, and the `===>` command line (MAIL, LIST, ADD, DONE n, FIND, REFRESH…).
// Screens are plain SwiftUI views switched on `nav.current`; they navigate via `go(_:)`.
import SwiftUI
import StoreKit

struct ContentView: View {
    @EnvironmentObject var todos: TodoStore
    @EnvironmentObject var mail: MailStore
    @State private var nav = NavStack()
    private var screen: Screen { nav.current }
    @State private var message: String = ""
    @State private var isError = false
    @State private var command: String = ""
    @FocusState private var commandFocused: Bool
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var engagement = Engagement.shared

    var body: some View {
        ZStack {
            Term.black.ignoresSafeArea()
            GeometryReader { geo in
                VStack(spacing: 0) {
                    if screen != .main { backBar.layoutPriority(3) }
                    // Content takes whatever height is left (iPhone landscape is
                    // only ~400pt) and clips/scrolls, so it can never push the
                    // Back bar or command line off-screen.
                    content.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped().layoutPriority(0)
                    commandLine.layoutPriority(1)
                }
                .environment(\.termNarrow, geo.size.width < 680)
                .environment(\.termShort, geo.size.height < 500)
            }
        }
        .preferredColorScheme(.dark)   // forms/pickers would otherwise render white cards
        .onAppear { engagement.recordUse() }
        .onChange(of: scenePhase) { _, p in if p == .active { engagement.recordUse() } }
        .onChange(of: engagement.reviewRequestPending) { _, pending in
            guard pending else { return }
            engagement.reviewRequestPending = false
            // Let the screen change (e.g. back to the inbox after Send) settle first.
            Task { try? await Task.sleep(for: .seconds(1.5)); requestReview() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goMail)) { _ in go(.mail) }
        .onReceive(NotificationCenter.default.publisher(for: .goTodos)) { _ in go(.todos) }
        .onReceive(NotificationCenter.default.publisher(for: .refreshMail)) { _ in Task { await mail.connectAndLoad() } }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .main:
            MainMenuView(go: go, message: message, isError: isError)
        case .mail:
            MailListView(go: go, setMessage: setMessage)
        case .todos:
            TodoListView(mode: .all, go: go, setMessage: setMessage)
        case .dueToday:
            TodoListView(mode: .today, go: go, setMessage: setMessage)
        case .completed:
            TodoListView(mode: .done, go: go, setMessage: setMessage)
        case .help:
            HelpView(go: go)
        case .account:
            AccountSetupView(go: go, setMessage: setMessage)
        case .addressBook:
            AddressBookView(go: go, composing: nav.stack.dropLast().last.map { if case .compose = $0 { return true }; return false } ?? false,
                            back: goBack)
        case .compose(let prefill):
            ComposeView(prefill: prefill, go: go)
        case .todoForm(let id):
            TodoFormView(existingId: id, go: go, setMessage: setMessage)
        case .mailDetail(let uid):
            MailDetailView(uid: uid, go: go, setMessage: setMessage)
        case .todoDetail(let id):
            TodoDetailView(id: id, go: go, setMessage: setMessage)
        case .thread(let id):
            ThreadView(id: id, go: go)
        }
    }

    private var commandLine: some View {
        HStack(spacing: 4) {
            Text("===>").font(Term.mono).bold().foregroundStyle(Term.cyan)
            TextField("", text: $command)
                .font(Term.mono).foregroundStyle(.white)
                .textFieldStyle(.plain).focused($commandFocused)
                .onSubmit(runCommand)
                .accessibilityLabel("Command line")
            if mail.isBusy { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: 900, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(6).background(Color(white: 0.08))
    }

    /// Always-visible way back: tap/click it, or Esc, or ⌘. on iPad
    /// keyboards with no Esc. .cancelAction is Esc on Mac and ⌘. on iPad.
    /// Back = one step back; Main Menu = straight home from any depth.
    @Environment(\.verticalSizeClass) private var vClass
    private var short: Bool { vClass == .compact }
    private var backBar: some View {
        HStack(spacing: 8) {
            Button("← Back") { goBack() }
                .buttonStyle(.termProminent)
                .keyboardShortcut(.cancelAction)
                .accessibilityHint("Esc or Command-period also goes back")
            Button("Main Menu") { go(.main) }.buttonStyle(.term)
            if !short { Text("Esc / ⌘. = Back").font(Term.monoSmall).foregroundStyle(Term.cyan).accessibilityHidden(true) }
            Spacer()
        }
        .frame(maxWidth: 900, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 8).padding(.vertical, 2).background(Term.black)
    }

    private func goBack() { nav.back() }

    func go(_ s: Screen) { nav.go(s) }
    func setMessage(_ t: String, error: Bool = false) { message = t; isError = error }

    /// The ===> command line: to-do commands (ported from an earlier Python terminal app) plus MAIL/FIND/REFRESH.
    func runCommand() {
        let raw = command.trimmingCharacters(in: .whitespaces); command = ""
        guard !raw.isEmpty else { return }
        let parts = raw.split(separator: " ", maxSplits: 1).map(String.init)
        let verb = parts[0].uppercased(); let rest = parts.count > 1 ? parts[1] : ""
        switch verb {
        case "EXIT", "QUIT", "Q", "MENU", "HOME": go(.main); setMessage("At Main Menu. (Apps are closed with ⌘Q / Home, not EXIT.)")
        case "MAIL", "INBOX": go(.mail)
        case "LIST", "TODO", "TODOS": go(.todos)
        case "TODAY": go(.dueToday)
        case "COMPLETED", "FILED": go(.completed)
        case "DONE":
            if let n = Int(rest), markDone(atListPosition: n) {
                setMessage("Item #\(n) toggled done/open. Done items are in 5 COMPLETED FILE (or type COMPLETED).")
            } else if rest.isEmpty { go(.completed); setMessage("COMPLETED FILE. (DONE n marks item n done; COMPLETED opens this list.)") }
            else { setMessage("No item #\(rest).", error: true) }
        case "ADD":
            if rest.isEmpty { go(.todoForm(id: nil)) } else { quickAdd(rest) }
        case "FIND", "SEARCH":
            if rest.isEmpty { go(.mail); setMessage("Type FIND <text> — searches your mail on the server.", error: true) }
            else { find(rest) }
        case "HELP", "?": go(.help)
        case "ACCOUNT", "SETUP": go(.account)
        case "REFRESH": Task { await mail.connectAndLoad() }; setMessage("Refreshing mail…")
        case "CLEAR": setMessage("")
        case "GOOGLETEST" where Engagement.isTestBuild:
            let on = !UserDefaults.standard.bool(forKey: OAuthConfig.googleTestingKey)
            UserDefaults.standard.set(on, forKey: OAuthConfig.googleTestingKey)
            go(.account)
            setMessage(on ? "Test build: Sign in with Google shown under Gmail (test users only until Google approves)."
                          : "Sign in with Google hidden again.")
        case "TESTASKS" where Engagement.isTestBuild:
            Engagement.shared.resetForTesting(); go(.main)
            setMessage("Test build: rating rules reset as if used 3 days. TestFlight never shows Apple's rating pop-up.")
        default: setMessage("Unknown command: \(verb). Try HELP.", error: true)
        }
    }

    private func markDone(atListPosition n: Int) -> Bool {
        let items = todos.sorted()
        guard items.indices.contains(n - 1) else { return false }
        todos.toggleDone(items[n - 1]); return true
    }
    private func quickAdd(_ text: String) {
        // ADD Buy milk +1 A  — title, optional due shortcut, optional priority (as in Python)
        var tokens = text.split(separator: " ").map(String.init)
        var pri = "B"; var due = ""
        if let last = tokens.last, ["A", "B", "C"].contains(last.uppercased()) { pri = last.uppercased(); tokens.removeLast() }
        if let last = tokens.last, last.hasPrefix("+") || ["TODAY", "TOMORROW"].contains(last.uppercased()) {
            due = (try? DueStatus.parseDue(last)) ?? ""; tokens.removeLast()
        }
        todos.add(title: tokens.joined(separator: " "), due: due, pri: pri, cat: "GENERAL", note: "")
        setMessage("Added: \(tokens.joined(separator: " "))"); go(.todos)
    }

    /// FIND <text>: search mail (whole folder on the server when connected,
    /// the loaded list otherwise) and say how many to-dos also match.
    private func find(_ text: String) {
        let q = text.lowercased()
        let todoHits = todos.items.filter { $0.title.lowercased().contains(q) || $0.cat.lowercased().contains(q) }.count
        mail.searchQuery = text
        go(.mail)
        if mail.isConnected { Task { await mail.searchServer(text) } }
        setMessage(todoHits > 0 ? "FIND \(text): searching mail. \(todoHits) to-do item(s) also match — type LIST." : "FIND \(text): searching mail.")
    }
}

/// Back-stack navigation (pure, unit-tested). Back always goes one step back;
/// re-visiting a screen already in the stack returns to it instead of piling
/// up duplicates; forms/compose are dropped from history once left.
struct NavStack: Equatable {
    private(set) var stack: [Screen] = [.main]
    var current: Screen { stack.last ?? .main }
    mutating func go(_ s: Screen) {
        if s == .main { stack = [.main]; return }
        // Leaving a form drops it from history — except a detour to the Address
        // Book from Compose, which must come back to the draft.
        if current.isTransient && current != s && s != .addressBook { stack.removeLast() }
        if let i = stack.lastIndex(of: s) { stack = Array(stack[...i]); return }
        stack.append(s)
        if stack.count > 30 { stack.removeSubrange(1..<(stack.count - 29)) }
    }
    mutating func back() { if stack.count > 1 { stack.removeLast() } }
}
