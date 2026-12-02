// To-do data: `TodoItem` (title, due date, priority A/B/C, category, note),
// `DueStatus` (due labels/severity and "+3"/"TODAY"/"TOMORROW" shortcut parsing) and `TodoStore`,
// which keeps the list as JSON in the app's Documents folder. Never leaves the device.
import Foundation

struct TodoItem: Codable, Identifiable, Hashable {
    var id: Int
    var title: String
    var pri: String = "B"       // A high, B normal, C low
    var due: String = ""        // yyyy-MM-dd or ""
    var cat: String = "GENERAL"
    var done: Bool = false
    var note: String = ""
}

enum DueStatus {
    static func parseDue(_ text: String) throws -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        let today = Calendar.current.startOfDay(for: Date())
        switch t.lowercased() {
        case "today", "tod": return fmt(today)
        case "tomorrow", "tom", "tmrw": return fmt(Calendar.current.date(byAdding: .day, value: 1, to: today)!)
        default: break
        }
        if t.hasPrefix("+"), let n = Int(t.dropFirst()) {
            return fmt(Calendar.current.date(byAdding: .day, value: n, to: today)!)
        }
        for f in ["yyyy-MM-dd", "MM/dd/yyyy", "MM/dd/yy", "MM-dd-yyyy"] {
            let df = DateFormatter(); df.dateFormat = f; df.locale = Locale(identifier: "en_US_POSIX")
            if let d = df.date(from: t) { return fmt(d) }
        }
        throw NSError(domain: "GreenScreenMail", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "use YYYY-MM-DD, TODAY, TOMORROW, or +N"])
    }
    private static func fmt(_ d: Date) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: d)
    }
    /// (label, severity) 2 overdue, 1 today, 0 future/none — same as due_status() in Python.
    static func status(of item: TodoItem) -> (label: String, severity: Int) {
        if item.done || item.due.isEmpty { return ("", 0) }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.locale = Locale(identifier: "en_US_POSIX")
        guard let due = df.date(from: item.due) else { return ("", 0) }
        let today = Calendar.current.startOfDay(for: Date())
        if due < today { return ("OVERDUE", 2) }
        if Calendar.current.isDate(due, inSameDayAs: today) { return ("TODAY", 1) }
        return ("", 0)
    }
}

@MainActor
final class TodoStore: ObservableObject {
    @Published var items: [TodoItem] = []
    var openCount: Int { items.filter { !$0.done }.count }
    var overdueCount: Int { items.filter { DueStatus.status(of: $0).severity == 2 }.count }
    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent(Brand.todosFile)
    }
    init() { load() }

    func sorted(includeDone: Bool = true) -> [TodoItem] {
        let rank = ["A": 0, "B": 1, "C": 2]
        return items.filter { includeDone || !$0.done }.sorted {
            ($0.done ? 1 : 0, rank[$0.pri] ?? 1, $0.due.isEmpty ? "9999-99-99" : $0.due, $0.id)
            < ($1.done ? 1 : 0, rank[$1.pri] ?? 1, $1.due.isEmpty ? "9999-99-99" : $1.due, $1.id)
        }
    }
    func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([TodoItem].self, from: data) {
            items = decoded; return
        }
        items = Self.seed(); save()
    }
    func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: fileURL, options: .atomic) }
    }
    func add(title: String, due: String, pri: String, cat: String, note: String) {
        let id = (items.map(\.id).max() ?? 0) + 1
        items.append(TodoItem(id: id, title: title, pri: pri, due: due,
                              cat: cat.uppercased().prefix(9).description, done: false, note: note))
        save()
    }
    func update(_ item: TodoItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item; save() }
    }
    func toggleDone(_ item: TodoItem) {
        var c = item; c.done.toggle(); update(c)
        if c.done { Engagement.shared.recordGoodMoment("todo_done") }
    }
    func delete(_ item: TodoItem) { items.removeAll { $0.id == item.id }; save() }

    static func seed() -> [TodoItem] {
        func d(_ off: Int) -> String {
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
            return df.string(from: Calendar.current.date(byAdding: .day, value: off, to: Date())!)
        }
        return [
            TodoItem(id: 1, title: "Review Q4 budget worksheet", pri: "A", due: d(0), cat: "FINANCE", note: "Check travel line against October actuals."),
            TodoItem(id: 2, title: "Return call to Alice in Systems", pri: "A", due: d(0), cat: "CALLS", note: "Re: terminal emulation settings on the new host."),
            TodoItem(id: 3, title: "Prepare slides for Thursday staff meeting", pri: "B", due: d(2), cat: "MEETING"),
            TodoItem(id: 4, title: "Order toner for the department printer", pri: "C", due: d(5), cat: "OFFICE"),
            TodoItem(id: 5, title: "File October expense report", pri: "B", due: d(-1), cat: "FINANCE", done: true),
        ]
    }
}
