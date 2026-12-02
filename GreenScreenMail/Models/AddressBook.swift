// On-device address book: `Contact` parsing ("Name <a@b.c>") and `AddressBookStore`,
// a JSON file in Documents. Optionally learns recipients after a successful send.
// Never synced or uploaded anywhere.
import Foundation

struct Contact: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var email: String
    var note: String = ""
    var displayLine: String { name.isEmpty ? email : "\(name) <\(email)>" }
    /// "Alice <a@b.c>" or bare address -> Contact (name may be "").
    static func parse(_ text: String) -> Contact? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let lt = t.firstIndex(of: "<"), let gt = t.firstIndex(of: ">"), lt < gt {
            let name = String(t[..<lt]).trimmingCharacters(in: .init(charactersIn: "\" "))
            let email = String(t[t.index(after: lt)..<gt]).trimmingCharacters(in: .whitespaces)
            guard email.contains("@") else { return nil }
            return Contact(name: name, email: email)
        }
        guard t.contains("@"), !t.contains(" ") else { return nil }
        return Contact(name: "", email: t)
    }
}

@MainActor
final class AddressBookStore: ObservableObject {
    @Published var contacts: [Contact] = []
    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Brand.contactsFile)
    }
    init() { load() }
    func load() {
        if let d = try? Data(contentsOf: fileURL),
           let c = try? JSONDecoder().decode([Contact].self, from: d) { contacts = c }
    }
    func save() { if let d = try? JSONEncoder().encode(contacts) { try? d.write(to: fileURL, options: .atomic) } }
    @discardableResult
    func add(name: String, email: String, note: String = "") -> Contact? {
        let e = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard e.contains("@") else { return nil }
        if let i = contacts.firstIndex(where: { $0.email.lowercased() == e }) {
            if !name.isEmpty { contacts[i].name = name }
            save(); return contacts[i]
        }
        let c = Contact(name: name.trimmingCharacters(in: .whitespaces), email: e, note: note)
        contacts.append(c); sort(); save(); return c
    }
    static let autoSaveSentKey = "addressBook.autoSaveSent"
    /// On by default; switched in Mail Account → ADDRESS BOOK.
    static var autoSaveSent: Bool { UserDefaults.standard.object(forKey: autoSaveSentKey) as? Bool ?? true }

    /// After a successful send: add recipients we don't know yet. Existing entries are left
    /// exactly as the user saved them. Returns how many were added.
    @discardableResult
    func addRecipients(_ addresses: [String], excluding own: String = "") -> Int {
        var added = 0
        let mine = own.lowercased()
        for a in addresses {
            guard let p = Contact.parse(a) else { continue }
            let e = p.email.lowercased()
            guard e != mine, !contacts.contains(where: { $0.email.lowercased() == e }) else { continue }
            if add(name: p.name, email: p.email) != nil { added += 1 }
        }
        return added
    }

    @discardableResult
    func addFromAddress(_ text: String) -> Contact? {
        guard let p = Contact.parse(text) else { return nil }
        return add(name: p.name, email: p.email)
    }
    func delete(_ c: Contact) { contacts.removeAll { $0.id == c.id }; save() }
    func sorted() -> [Contact] {
        contacts.sorted { ($0.name.isEmpty ? $0.email : $0.name).lowercased() < ($1.name.isEmpty ? $1.email : $1.name).lowercased() }
    }
    func matching(_ query: String) -> [Contact] {
        guard !query.isEmpty else { return sorted() }
        let q = query.lowercased()
        return sorted().filter { $0.name.lowercased().contains(q) || $0.email.lowercased().contains(q) }
    }
    private func sort() { contacts = sorted() }
}
