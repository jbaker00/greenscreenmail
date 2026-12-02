// Compose/reply/forward screen, the auto-saved `ComposeDraft` (kept in UserDefaults on
// this device until sent or discarded; Erase All clears it) and the Address Book screen.
import SwiftUI

struct ComposeView: View {
    let prefill: ComposePrefill?
    let go: (Screen) -> Void
    @EnvironmentObject var mail: MailStore
    @EnvironmentObject var contacts: AddressBookStore
    @State private var to = ""; @State private var cc = ""
    @State private var subject = ""; @State private var bodyText = ""
    @State private var status = ""; @State private var sending = false
    @State private var inReplyTo: String? = nil
    @State private var restored = false; @State private var draftAge = ""
    @State private var confirmDiscard = false
    private enum Field { case to, cc, subject, body }
    @FocusState private var focus: Field?

    var body: some View {
        TermScreen(title: "COMPOSE  ─  NEW MESSAGE", pfLine: "Tab/Return moves To → Cc → Subject → Body  ⌘Return = Send  Esc = Back",
                    message: status, isError: status.hasPrefix("Could")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if mail.isDemo {
                        Text("DEMO MODE — sending needs a real account. You can practice filling this in; Send is replaced by Set Up Mail below.")
                            .font(Term.monoSmall).bold().foregroundStyle(.black).padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading).background(Term.amber).padding(.bottom, 8)
                    }
                    if restored {
                        Text("Restored your unsent draft from \(draftAge).").font(Term.monoSmall).foregroundStyle(Term.amber).padding(.bottom, 6)
                    }
                    field("TO") {
                        TextField("name@example.com", text: $to).focused($focus, equals: .to).accessibilityLabel("To")
                            .submitLabel(.next).onSubmit { focus = .cc }
                    }
                    if !contacts.matching(to).isEmpty && focus == .to {
                        ForEach(contacts.matching(to).prefix(4)) { c in
                            Button(c.displayLine) { to = c.email; focus = .cc }
                                .font(Term.monoSmall).foregroundStyle(Term.cyan)
                        }.padding(.bottom, 6)
                    }
                    field("CC") {
                        TextField("", text: $cc).focused($focus, equals: .cc).accessibilityLabel("Cc")
                            .submitLabel(.next).onSubmit { focus = .subject }
                    }
                    field("SUBJECT") {
                        TextField("", text: $subject).focused($focus, equals: .subject).accessibilityLabel("Subject")
                            .submitLabel(.next).onSubmit { focus = .body }
                    }
                    field("BODY") {
                        TextField("", text: $bodyText, axis: .vertical).lineLimit(6...14).accessibilityLabel("Message")
                            .focused($focus, equals: .body)
                    }
                    HStack(spacing: 8) {
                        if mail.isDemo {
                            Button("Set Up Mail to Send") { saveDraft(); go(.account) }.buttonStyle(.termProminent)
                        } else {
                            Button(sending ? "Sending…" : "Send (⌘Return)") { send() }
                                .buttonStyle(.termProminent)
                                .keyboardShortcut(.return, modifiers: [.command]).disabled(sending)
                        }
                        Button("Address Book") { saveDraft(); go(.addressBook) }.buttonStyle(.term)
                        Spacer().frame(width: 16)
                        Button("Discard Draft") {
                            // F-016: typed work is never one stray tap from gone.
                            if [to, cc, subject, bodyText].allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { discard() }
                            else { confirmDiscard = true }
                        }
                            .buttonStyle(.termDestructive)
                            .alert("Discard this draft?", isPresented: $confirmDiscard) {
                                Button("Discard", role: .destructive) { discard() }
                                Button("Keep Editing", role: .cancel) {}
                            } message: { Text("What you typed in To, Subject and the message will be deleted.") }
                    }.padding(.top, 10)
                }.padding(10)
            }
        }
        .onAppear {
            if let d = ComposeDraft.load(), !d.isEmpty, d.origin == ComposeDraft.origin(of: prefill) {
                // Same compose session (e.g. back from Address Book, or app relaunch): keep edits.
                to = d.to; cc = d.cc; subject = d.subject; bodyText = d.body; inReplyTo = d.inReplyTo
                restored = true; draftAge = d.saved.formatted(date: .omitted, time: .shortened)
            } else if let p = prefill { to = p.to; subject = p.subject; bodyText = p.body; inReplyTo = p.inReplyTo }
            focus = .to
        }
        // Autosave on every change so an interruption never loses the draft.
        .onChange(of: to) { _, _ in saveDraft() }
        .onChange(of: cc) { _, _ in saveDraft() }
        .onChange(of: subject) { _, _ in saveDraft() }
        .onChange(of: bodyText) { _, _ in saveDraft() }
    }

    private func discard() { ComposeDraft.clear(); to = ""; cc = ""; subject = ""; bodyText = ""; go(.mail) }
    private func saveDraft() {
        ComposeDraft(to: to, cc: cc, subject: subject, body: bodyText, inReplyTo: inReplyTo, saved: Date(),
                     origin: ComposeDraft.origin(of: prefill)).save()
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
            content().font(Term.mono).foregroundStyle(.white).textFieldStyle(.plain)
            Rectangle().fill(Term.ruleGreen).frame(height: 1)
        }.padding(.bottom, 10)
    }

    private func send() {
        let tos = OutgoingMessage.splitAddresses(to)
        guard !tos.isEmpty else { status = "Could not send: add a valid To address."; return }
        let msg = OutgoingMessage(from: mail.account.username, to: tos,
                                  cc: OutgoingMessage.splitAddresses(cc), subject: subject,
                                  body: bodyText, inReplyTo: inReplyTo)
        sending = true
        Task {
            do {
                try await mail.send(msg); ComposeDraft.clear(); status = "Sent."
                if AddressBookStore.autoSaveSent {
                    let n = contacts.addRecipients(msg.to + msg.cc, excluding: mail.account.username)
                    if n > 0 { mail.status = "Sent. Added \(n) new name\(n == 1 ? "" : "s") to the Address Book." }
                }
                go(.mail)
                Engagement.shared.recordGoodMoment("mail_sent")
            } catch { status = "Could not send: \(error.localizedDescription)"; Engagement.shared.recordError() }
            sending = false
        }
    }
}

/// One on-device unsent draft (UserDefaults; never leaves the device).
struct ComposeDraft: Codable, Equatable {
    var to = "", cc = "", subject = "", body = ""
    var inReplyTo: String? = nil
    var saved = Date()
    /// Which compose session this draft belongs to: "new", or the reply/forward it started from.
    var origin = "new"
    static func origin(of p: ComposePrefill?) -> String {
        guard let p else { return "new" }
        return "\(p.inReplyTo ?? "")|\(p.subject)|\(p.to)"
    }
    var isEmpty: Bool { [to, cc, subject, body].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    static var defaults: UserDefaults = .standard
    private static let key = "composeDraft.v1"
    func save() {
        if isEmpty { Self.clear(); return }
        if let d = try? JSONEncoder().encode(self) { Self.defaults.set(d, forKey: Self.key) }
    }
    static func load() -> ComposeDraft? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ComposeDraft.self, from: $0) }
    }
    static func clear() { defaults.removeObject(forKey: key) }
}

struct AddressBookView: View {
    let go: (Screen) -> Void
    /// True when opened from Compose: rows offer "Use" to fill the draft's To field.
    var composing: Bool = false
    var back: () -> Void = {}
    @EnvironmentObject var contacts: AddressBookStore
    @State private var name = ""; @State private var email = ""; @State private var note = ""
    @State private var status = ""
    @State private var confirmDelete: Contact?
    private enum Field { case name, email, note }
    @FocusState private var focus: Field?

    var body: some View {
        TermScreen(title: composing ? "ADDRESS BOOK  ─  PICK A RECIPIENT" : "ADDRESS BOOK",
                   pfLine: composing ? "Tap Use to add a name to your draft  Esc = Back to the draft"
                                     : "Tab/Return moves Name → Email → Note  Delete removes a name  Esc = Back",
                   message: status, isError: status.hasPrefix("Could")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if contacts.contacts.isEmpty {
                        Text("No names yet. Add one here, or open any message and tap Add Sender to Address Book.")
                            .font(Term.monoSmall).foregroundStyle(Term.amber)
                        addForm
                    }
                    ForEach(contacts.sorted()) { c in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading) {
                                Text(c.name.isEmpty ? c.email : c.name).font(Term.mono).bold().foregroundStyle(Term.green)
                                Text(c.email).font(Term.monoSmall).foregroundStyle(Term.cyan)
                                if !c.note.isEmpty { Text(c.note).font(Term.monoSmall).foregroundStyle(Term.dimGreen) }
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            if composing {
                                Button("Use") { use(c) }.buttonStyle(.termProminent)
                                    .accessibilityLabel("Add \(c.name.isEmpty ? c.email : c.name) to the draft")
                            } else {
                                Button("Write") { go(.compose(prefill: ComposePrefill(to: c.email))) }.buttonStyle(.term)
                                    .accessibilityLabel("Write to \(c.name.isEmpty ? c.email : c.name)")
                            }
                            Button("Delete") { confirmDelete = c }.buttonStyle(.termDestructive)
                                .accessibilityLabel("Delete \(c.name.isEmpty ? c.email : c.name)")
                        }.frame(minHeight: 44)
                        Rectangle().fill(Term.ruleGreen.opacity(0.6)).frame(height: 1).accessibilityHidden(true)
                    }
                    if !contacts.contacts.isEmpty {
                        TermSectionHead(title: "ADD A NAME")
                        addForm
                    }
                }.padding(10)
            }
        }
        .onAppear { if contacts.contacts.isEmpty { focus = .name } }
        .alert("Delete this name?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let c = confirmDelete { contacts.delete(c) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: { Text(confirmDelete?.displayLine ?? "") }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 0) {
            formField("NAME") { TextField("Alice in Systems", text: $name).focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .email }.accessibilityLabel("Name") }
            formField("EMAIL") { TextField("alice@example.com", text: $email).focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .note }.accessibilityLabel("Email address") }
            formField("NOTE") { TextField("", text: $note).focused($focus, equals: .note).submitLabel(.done).onSubmit { add() }.accessibilityLabel("Note") }
            Button("Save Name") { add() }.buttonStyle(.termProminent)
        }
    }

    /// Append the address to the saved draft's To field and return to Compose.
    private func use(_ c: Contact) {
        var d = ComposeDraft.load() ?? ComposeDraft()
        let existing = OutgoingMessage.splitAddresses(d.to)
        if !existing.contains(c.email) { d.to = (existing + [c.email]).joined(separator: ", ") }
        d.saved = Date(); d.save()
        back()
    }

    private func add() {
        if contacts.add(name: name, email: email, note: note) != nil {
            status = "Saved \(email)."; name = ""; email = ""; note = ""; focus = .name
        } else { status = "Could not save: email must contain @." }
    }
    private func formField(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Term.monoSmall).bold().foregroundStyle(Term.cyan).accessibilityHidden(true)
            content().font(Term.mono).foregroundStyle(.white).textFieldStyle(.plain)
            Rectangle().fill(Term.ruleGreen).frame(height: 1).accessibilityHidden(true)
        }.padding(.bottom, 8)
    }
}
