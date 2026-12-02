// Add/edit form for a to-do item, plus `HelpView` (the PF-key and command reference).
import SwiftUI

struct TodoFormView: View {
    let existingId: Int?
    let go: (Screen) -> Void
    let setMessage: (String, Bool) -> Void
    @EnvironmentObject var todos: TodoStore
    @State private var title = ""; @State private var due = ""; @State private var pri = "B"
    @State private var cat = "GENERAL"; @State private var note = ""
    @State private var error = ""
    private enum Field { case title, due, cat, note }
    @FocusState private var focus: Field?

    var body: some View {
        TermScreen(title: existingId == nil ? "ADD ITEM  ─  NOTE FORM" : "EDIT ITEM",
                    pfLine: "Save button saves  Esc=Cancel (discard)  Due: YYYY-MM-DD · TODAY · TOMORROW · +3",
                    message: error, isError: !error.isEmpty) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    formField("TITLE") { TextField("Title", text: $title).accessibilityLabel("Title").focused($focus, equals: .title).submitLabel(.next).onSubmit { focus = .due } }
                    Text("DUE DATE").font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.dueChips, id: \.label) { chip in
                                Button(chip.label) { due = (try? DueStatus.parseDue(chip.code)) ?? "" }
                                    .buttonStyle(TermButtonStyle(prominent: !chip.code.isEmpty && due == ((try? DueStatus.parseDue(chip.code)) ?? "#")))
                            }
                            Button("No date") { due = "" }.buttonStyle(TermButtonStyle(prominent: due.isEmpty))
                        }
                    }.padding(.bottom, 4)
                    formField("OR TYPE A DATE  (YYYY-MM-DD · TODAY · TOMORROW · +3)") {
                        TextField("e.g. +2 or 2026-12-24", text: $due).accessibilityLabel("Due date").focused($focus, equals: .due).submitLabel(.next).onSubmit { focus = .cat }
                            .accessibilityLabel("Due date")
                    }
                    if let shown = duePreview { Text(shown).font(Term.monoSmall).foregroundStyle(Term.dimGreen).padding(.bottom, 8) }
                    Text("PRI").font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
                    HStack(spacing: 6) {
                        ForEach(["A", "B", "C"], id: \.self) { p in
                            Button(p == "A" ? "A — high" : p == "B" ? "B — normal" : "C — low") { pri = p }
                                .buttonStyle(TermButtonStyle(prominent: pri == p))
                                .accessibilityAddTraits(pri == p ? .isSelected : [])
                        }
                    }.padding(.bottom, 12)
                    formField("CATEGORY") { TextField("GENERAL", text: $cat).accessibilityLabel("Category").focused($focus, equals: .cat).submitLabel(.next).onSubmit { focus = .note } }
                    formField("NOTE") { TextField("Note", text: $note, axis: .vertical).lineLimit(3...6).accessibilityLabel("Note").focused($focus, equals: .note) }
                    Button(existingId == nil ? "Save Item (⌘Return)" : "Save Changes (⌘Return)") { save() }
                        .buttonStyle(.termProminent)
                        .keyboardShortcut(.return, modifiers: [.command])
                }.padding(10)
            }
        }
        .onAppear {
            focus = .title
            if let id = existingId, let t = todos.items.first(where: { $0.id == id }) {
                title = t.title; due = t.due; pri = t.pri; cat = t.cat; note = t.note
            }
        }
        .onKeyPress(.escape) { go(.todos); return .handled }
    }

    static let dueChips: [(label: String, code: String)] = [("Today", "TODAY"), ("Tomorrow", "TOMORROW"), ("In 2 days", "+2"), ("In a week", "+7")]
    /// Plain-English echo of what the typed due code means ("Due Fri 28 Nov").
    private var duePreview: String? {
        guard !due.isEmpty, let iso = try? DueStatus.parseDue(due) else { return due.isEmpty ? nil : "Not a date yet — try TODAY, +2 or 2026-12-24." }
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"
        guard let d = inF.date(from: iso) else { return nil }
        return "Due " + d.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    private func formField(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
            content().font(Term.mono).foregroundStyle(.white).textFieldStyle(.plain)
            Rectangle().fill(Term.ruleGreen).frame(height: 1).accessibilityHidden(true)
        }.padding(.bottom, 12)
    }

    private func save() {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { error = "Title is required — item not filed."; return }
        let parsedDue: String
        do { parsedDue = try DueStatus.parseDue(due) } catch { self.error = "Bad due date — use YYYY-MM-DD, TODAY, or +N."; return }
        if let id = existingId, var t = todos.items.first(where: { $0.id == id }) {
            t.title = title; t.due = parsedDue; t.pri = pri; t.cat = cat; t.note = note; todos.update(t)
        } else {
            todos.add(title: title, due: parsedDue, pri: pri, cat: cat, note: note)
        }
        setMessage("Item filed.", false); go(.todos)
    }
}

struct HelpView: View {
    let go: (Screen) -> Void
    @Environment(\.termNarrow) private var narrow
    static let sections: [(String, [(String, String)])] = [
        ("GETTING AROUND", [
            ("BACK", "Tap ← Back (top left), or Esc, or ⌘. on an iPad keyboard with no Esc. Main Menu button goes straight home."),
            ("OPEN", "Tap or click a row once. Keyboard: ↑/↓ then Return."),
            ("1–9", "Jump straight to a Main Menu item. 6 = Find mail, 8 = this Help."),
            ("⌘1 / ⌘2  (Mac)", "Mail Inbox / To-Do List (Mac menu: Mail)."),
        ]),
        ("MAIL", [
            ("READ / REPLY", "Open a message, then Reply, Forward, Flag, Archive or Delete. R replies, F flags."),
            ("CONVERSATIONS", "Replies are grouped into one row with a count, e.g. “(3)”. T turns grouping on/off."),
            ("FIND", "Type in FIND at the top of the inbox, then Search whole folder — or type FIND dentist on the ===> line."),
            ("OLDER MAIL", "The newest 50 load first; “Load older messages” at the end of the list fetches more."),
            ("UNDO", "Delete and Archive move mail to Trash / Archive. Undo (U) puts it back."),
            ("SET UP", "Main Menu 7: pick your provider, then Sign in with Microsoft (Outlook) or paste an app password and Test Sign-In."),
            ("SOUNDS", "Main Menu 7, NEW MAIL SOUND section: pick a sound or None, Play to hear it."),
        ]),
        ("TO-DOS", [
            ("KEYS", "In lists: A add · D done/undone · E edit · X delete (asks first) · Page Up/Down."),
            ("DUE DATES", "Tap Today / Tomorrow / In 2 days, or type 2026-12-24 · TODAY · TOMORROW · +3."),
            ("DONE ITEMS", "D or DONE 2 marks item 2 done. Finished items are in 5 COMPLETED FILE (or type COMPLETED)."),
        ]),
        ("===> COMMAND LINE", [
            ("COMMANDS", "ADD Buy milk +1 A · LIST · TODAY · COMPLETED · MAIL · DONE 2 · FIND printer · ACCOUNT · HELP · MENU"),
        ]),
        ("YOUR DATA", [
            ("PRIVACY", "App password: Keychain only, sent only to your mail provider. To-dos, names and drafts stay on this device."),
        ]),
    ]
    var body: some View {
        TermScreen(title: "HELP  ─  KEYS AND COMMANDS", pfLine: "Esc=Back  Return=Back", message: "", isError: false) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(Self.sections.enumerated()), id: \.offset) { _, section in
                        TermSectionHead(title: section.0)
                        ForEach(Array(section.1.enumerated()), id: \.offset) { _, pair in
                            Group {
                                if narrow {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(pair.0).bold().foregroundStyle(Term.cyan)
                                        Text(pair.1).foregroundStyle(Term.green)
                                    }
                                } else {
                                    HStack(alignment: .top) {
                                        Text(pair.0).bold().foregroundStyle(Term.cyan).frame(width: 160, alignment: .leading)
                                        Text(pair.1).foregroundStyle(Term.green)
                                    }
                                }
                            }
                            .font(Term.monoSmall).accessibilityElement(children: .combine)
                        }
                    }
                }.padding(8)
            }
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.escape) { go(.main); return .handled }
        .onKeyPress(.return) { go(.main); return .handled }
    }
}
