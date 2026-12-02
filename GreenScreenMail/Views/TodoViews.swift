// To-do list screens (All / Due Today / Completed share `TodoListView`) and the
// read-only detail screen for one item.
import SwiftUI

enum TodoMode { case all, today, done }

struct TodoListView: View {
    let mode: TodoMode
    let go: (Screen) -> Void
    let setMessage: (String, Bool) -> Void
    @EnvironmentObject var todos: TodoStore
    @State private var sel = 0
    @State private var search = ""
    @State private var confirmDelete: TodoItem?
    @FocusState private var focused: Bool
    @Environment(\.termNarrow) private var narrow
    @Environment(\.dynamicTypeSize) private var typeSize

    init(mode: TodoMode, go: @escaping (Screen) -> Void,
         setMessage: @escaping (String, Bool) -> Void) {
        self.mode = mode; self.go = go; self.setMessage = setMessage
    }
    // Convenience so ContentView can pass a 2-arg closure.
    var visible: [TodoItem] {
        var items = todos.sorted()
        if mode == .today { items = items.filter { !$0.done && DueStatus.status(of: $0).severity > 0 } }
        if mode == .done { items = items.filter(\.done) }
        if !search.isEmpty {
            let q = search.lowercased()
            items = items.filter { $0.title.lowercased().contains(q) || $0.cat.lowercased().contains(q) }
        }
        return items
    }
    var title: String { mode == .today ? "DUE TODAY" : mode == .done ? "COMPLETED FILE" : "TO-DO LIST" }

    var body: some View {
        TermScreen(title: title, pfLine: "Esc=Back  Return/click=View  D=Done  E=Edit  X=Delete  A=Add  ↑↓=Move  Page Up/Page Down=Page",
                    message: "", isError: false) {
            VStack(spacing: 4) {
                HStack {
                    Text("FIND:").font(Term.monoSmall).foregroundStyle(Term.cyan)
                    TextField("search titles / categories", text: $search)
                        .font(Term.monoSmall).textFieldStyle(.plain).foregroundStyle(.white)
                    Button("＋ Add (A)") { go(.todoForm(id: nil)) }.buttonStyle(.term)
                }
                if !stacked {
                    HStack(spacing: 0) {
                        Text("   #  PRI DUE        CAT       STATUS   TITLE").bold()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                     .background(Term.cyan).foregroundStyle(.black).font(Term.monoSmall)
                     .accessibilityHidden(true)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { i, t in
                                row(i, t).id(t.id)
                            }
                            if visible.isEmpty {
                                Text("No items to display. Press A or click Add.").foregroundStyle(Term.amber).padding(8)
                            }
                        }
                    }
                    .onChange(of: sel) { _, n in if visible.indices.contains(n) { withAnimation { proxy.scrollTo(visible[n].id) } } }
                }
            }.padding(4)
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { sel = max(0, sel - 1); return .handled }
        .onKeyPress(.downArrow) { sel = min(max(0, visible.count - 1), sel + 1); return .handled }
        .onKeyPress(.pageUp) { sel = max(0, sel - 10); return .handled }
        .onKeyPress(.pageDown) { sel = min(max(0, visible.count - 1), sel + 10); return .handled }
        .onKeyPress(.return) { if visible.indices.contains(sel) { go(.todoDetail(id: visible[sel].id)) }; return .handled }
        .onKeyPress(.escape) { go(.main); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "aAdDeExX")) { p in handleKey(p.characters.lowercased()) }
        .alert("Delete this item?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let t = confirmDelete { todos.delete(t) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: { Text(confirmDelete?.title ?? "") }
    }

    private func handleKey(_ k: String) -> KeyPress.Result {
        guard visible.indices.contains(sel) else { if k == "a" { go(.todoForm(id: nil)); return .handled }; return .ignored }
        let t = visible[sel]
        switch k {
        case "a": go(.todoForm(id: nil))
        case "d": todos.toggleDone(t); setMessage(t.done ? "Item re-opened." : "Item done — find it in 5 COMPLETED FILE.", false)
        case "e": go(.todoForm(id: t.id))
        case "x": confirmDelete = t
        default: return .ignored
        }
        return .handled
    }

    /// Two-line rows in narrow windows and at accessibility text sizes.
    private var stacked: Bool { narrow || typeSize.isAccessibilitySize }

    private func row(_ i: Int, _ t: TodoItem) -> some View {
        let st = DueStatus.status(of: t)
        let status = t.done ? "DONE" : (st.label.isEmpty ? "OPEN" : st.label)
        let colour: Color = sel == i ? .black : t.done ? Term.dimGreen : st.severity == 2 ? Term.red : st.severity == 1 ? Term.amber : Term.green
        return VStack(alignment: .leading, spacing: 2) {
            if stacked {
                Text("\(i + 1). \(t.title)").bold().lineLimit(3)
                Text("PRI \(t.pri) · \(t.due.isEmpty ? "no date" : t.due) · \(t.cat) · \(status)")
            } else {
                Text(String(format: " %3d  %-3@ %-10@ %-9@ %-8@ %@", i + 1, t.pri as NSString, (t.due.isEmpty ? "----------" : t.due) as NSString, t.cat as NSString, status as NSString, t.title))
                    .lineLimit(2)
            }
            // Same rule as the inbox (F-016 / X-03): actions always visible on wide touch screens.
            if sel == i || MailListView.alwaysShowActions(narrow: stacked) {
                HStack(spacing: 8) {
                    Button(t.done ? "Re-open" : "Done") { todos.toggleDone(t); setMessage(t.done ? "Item re-opened." : "Item done — find it in 5 COMPLETED FILE.", false) }.buttonStyle(.term)
                    Button("Edit") { go(.todoForm(id: t.id)) }.buttonStyle(.term)
                    Spacer().frame(width: 16)
                    Button("Delete") { confirmDelete = t }.buttonStyle(.termDestructive)
                }.padding(.vertical, 4)
            }
        }
        .font(Term.monoSmall)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(sel == i ? Term.selectionBg : Color.clear)
        .foregroundStyle(colour)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(t.title), priority \(t.pri), \(t.due.isEmpty ? "no due date" : "due \(t.due)"), \(t.cat), \(status)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the item")
        .onTapGesture { sel = i; go(.todoDetail(id: t.id)) }   // single tap/click opens
    }
}

struct TodoDetailView: View {
    let id: Int; let go: (Screen) -> Void; let setMessage: (String, Bool) -> Void
    @EnvironmentObject var todos: TodoStore
    var item: TodoItem? { todos.items.first { $0.id == id } }
    var body: some View {
        TermScreen(title: "ITEM DETAIL", pfLine: "Esc=Back  D=Toggle done  E=Edit", message: "", isError: false) {
            if let t = item {
                VStack(alignment: .leading, spacing: 6) {
                    field("TITLE", t.title); field("PRIORITY", "\(t.pri)  (A high · B normal · C low)")
                    field("DUE", (t.due.isEmpty ? "—" : t.due) + (DueStatus.status(of: t).label.isEmpty ? "" : "  [\(DueStatus.status(of: t).label)]"))
                    field("CATEGORY", t.cat); field("STATUS", t.done ? "DONE" : "OPEN")
                    if !t.note.isEmpty { Text("NOTE").bold().foregroundStyle(Term.cyan); Text(t.note).foregroundStyle(Term.green) }
                    HStack {
                        Button(t.done ? "Reopen (D)" : "Mark Done (D)") { todos.toggleDone(t) }
                        Button("Edit (E)") { go(.todoForm(id: t.id)) }
                        Button("Back (Esc)") { go(.todos) }
                    }.font(Term.monoSmall).padding(.top, 8)
                    Spacer()
                }.padding(8)
            } else { Text("Item no longer exists.").foregroundStyle(Term.red).padding(8) }
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.escape) { go(.todos); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "dDeE")) { p in
            guard let t = item else { return .ignored }
            if p.characters.lowercased() == "d" { todos.toggleDone(t) } else { go(.todoForm(id: t.id)) }
            return .handled
        }
    }
    private func field(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) { Text(k).bold().foregroundStyle(Term.cyan).frame(width: 90, alignment: .leading); Text(v).foregroundStyle(Term.green) }.font(Term.monoSmall)
    }
}
