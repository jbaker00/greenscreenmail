import Foundation

/// One conversation: messages oldest → newest.
struct MailThread: Identifiable, Equatable {
    let id: String              // stable: root message id, or "uid:<n>" of its oldest message
    let messages: [MailMessage]
    var latest: MailMessage { messages[messages.count - 1] }
    var oldest: MailMessage { messages[0] }
    var subject: String { oldest.subject }
    var unreadCount: Int { messages.filter { !$0.isSeen }.count }
    var isFlagged: Bool { messages.contains { $0.isFlagged } }
    var count: Int { messages.count }
}

/// Groups messages into conversations, JWZ-style but simplified:
/// 1. Union every message with the ids in its Message-ID, In-Reply-To and
///    References headers (so replies whose parent isn't loaded still join).
/// 2. Fallback for servers/clients that drop those headers: a message whose
///    subject starts with Re:/Fwd: joins the thread with the same base
///    subject. Non-replies are never merged on subject alone ("Hello" ≠ "Hello").
enum MailThreader {
    static func ids(in header: String) -> [String] {
        let pattern = #"<[^<>\s]+>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = header as NSString
        return re.matches(in: header, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    private static let prefix = try! NSRegularExpression(pattern: #"^\s*((re|fwd?|aw|wg|sv|antw)\s*(\[\d+\])?\s*:\s*)+"#, options: .caseInsensitive)
    static func isReply(_ subject: String) -> Bool {
        prefix.firstMatch(in: subject, range: NSRange(location: 0, length: (subject as NSString).length)) != nil
    }
    static func baseSubject(_ subject: String) -> String {
        let ns = subject as NSString
        return prefix.stringByReplacingMatches(in: subject, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func threads(_ messages: [MailMessage]) -> [MailThread] {
        var parent = Array(0..<messages.count)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[rb] = ra } }

        var owner: [String: Int] = [:]   // header id → first message index that mentions it
        for (i, m) in messages.enumerated() {
            var related = m.references
            if let r = m.inReplyTo { related.append(r) }
            if let own = m.messageID.flatMap({ ids(in: $0).first }) { related.append(own) }
            for id in related {
                if let j = owner[id] { union(j, i) } else { owner[id] = i }
            }
        }
        // Subject fallback for replies.
        var bySubject: [String: Int] = [:]
        for (i, m) in messages.enumerated().sorted(by: { ($0.element.date ?? .distantPast) < ($1.element.date ?? .distantPast) }) {
            let base = baseSubject(m.subject)
            guard !base.isEmpty, base != "(no subject)" else { continue }
            if let j = bySubject[base], isReply(m.subject) { union(j, i) }
            else if bySubject[base] == nil { bySubject[base] = i }
        }

        var groups: [Int: [MailMessage]] = [:]
        for (i, m) in messages.enumerated() { groups[find(i), default: []].append(m) }
        return groups.values.map { group in
            let sorted = group.sorted { ($0.date ?? .distantPast, $0.uid) < ($1.date ?? .distantPast, $1.uid) }
            let rootID = sorted.first?.messageID.flatMap { ids(in: $0).first } ?? "uid:\(sorted[0].uid)"
            return MailThread(id: rootID, messages: sorted)
        }
        .sorted { ($0.latest.date ?? .distantPast, $0.latest.uid) > ($1.latest.date ?? .distantPast, $1.latest.uid) }
    }
}
