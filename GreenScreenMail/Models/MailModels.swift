// Mail data types and parsing that is pure (no I/O) and unit-tested:
// - `MailAccount`: saved server settings + provider presets.
// - `MailMessage`: one row in the inbox.
// - `MIME`: RFC 2047 header decoding, quoted-printable/base64 bodies, multipart walking,
//   HTML-to-text and attachment listing. Mail is shown as plain text only: no HTML
//   rendering, no remote images, no scripts, so a message can't track or attack the reader.
//   Recursion is capped (depth 20) so a hostile message can't blow the stack.
import Foundation

struct MailAccount: Codable, Equatable {
    var host: String = "imap.gmail.com"
    var port: Int = 993
    var useTLS: Bool = true
    var username: String = ""
    var folder: String = "INBOX"
    var smtpHost: String = "smtp.gmail.com"
    var smtpPort: Int = 465
    var authMethod: AuthMethod = .password
    // Tolerate accounts saved before SMTP fields / sign-in method existed.
    enum CodingKeys: String, CodingKey { case host, port, useTLS, username, folder, smtpHost, smtpPort, authMethod }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "imap.gmail.com"
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 993
        useTLS = try c.decodeIfPresent(Bool.self, forKey: .useTLS) ?? true
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? "INBOX"
        smtpHost = try c.decodeIfPresent(String.self, forKey: .smtpHost) ?? Self.defaultSMTPHost(forIMAPHost: host)
        smtpPort = try c.decodeIfPresent(Int.self, forKey: .smtpPort) ?? 465
        authMethod = (try? c.decodeIfPresent(AuthMethod.self, forKey: .authMethod)) ?? .password
    }
    var usesOAuth: Bool { authMethod != .password }
    static func defaultSMTPHost(forIMAPHost host: String) -> String {
        switch host {
        case "imap.gmail.com": return "smtp.gmail.com"
        case "outlook.office365.com": return "smtp.office365.com"   // 587 STARTTLS
        case "imap.mail.me.com": return "smtp.mail.me.com"
        case "imap.mail.yahoo.com": return "smtp.mail.yahoo.com"
        case "imap.aol.com": return "smtp.aol.com"
        default: return host.replacingOccurrences(of: "imap.", with: "smtp.")
        }
    }
    /// Microsoft's sending server only offers 587 (STARTTLS); the others take 465.
    static func defaultSMTPPort(forIMAPHost host: String) -> Int {
        host == "outlook.office365.com" ? 587 : 465
    }
    static let presets: [(name: String, host: String)] = [
        ("Gmail", "imap.gmail.com"),
        ("Outlook / Microsoft 365", "outlook.office365.com"),
        ("iCloud", "imap.mail.me.com"),
        ("Custom", ""),
    ]
    /// Picks the preset from the address people type, so they don't have to know server names.
    /// Yahoo and AOL (2026-11-28): not supported in 1.0. Many accounts can no longer make
    /// app passwords and Yahoo's own sign-in needs a partner agreement (docs/YAHOO_OAUTH_ACCESS.md).
    static func unsupportedProvider(forEmail email: String) -> String? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        let d = email[email.index(after: at)...].lowercased().trimmingCharacters(in: .whitespaces)
        if d.hasPrefix("yahoo.") || ["ymail.com", "rocketmail.com"].contains(d) { return "Yahoo" }
        if ["aol.com", "aim.com", "verizon.net"].contains(d) { return "AOL" }
        return nil
    }

    static func preset(forEmail email: String) -> (name: String, host: String)? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        let d = email[email.index(after: at)...].lowercased().trimmingCharacters(in: .whitespaces)
        let name: String?
        switch d {
        case "gmail.com", "googlemail.com": name = "Gmail"
        case "outlook.com", "hotmail.com", "live.com", "msn.com", "passport.com": name = "Outlook / Microsoft 365"
        case "icloud.com", "me.com", "mac.com": name = "iCloud"
        default:
            if d.hasPrefix("outlook.") || d.hasPrefix("hotmail.") || d.hasPrefix("live.") { name = "Outlook / Microsoft 365" }
            else { name = nil }
        }
        return name.flatMap { n in presets.first { $0.name == n } }
    }
    var isConfigured: Bool { !host.isEmpty && !username.isEmpty }
}

struct MailMessage: Identifiable, Hashable {
    var uid: UInt32
    var id: UInt32 { uid }
    var from: String = ""
    var to: String = ""
    var subject: String = "(no subject)"
    var date: Date?
    var isSeen: Bool = false
    var isFlagged: Bool = false
    var size: Int = 0
    var bodyText: String? = nil   // loaded on demand in detail view
    var messageID: String? = nil  // RFC 5322 Message-ID, used to thread replies
    var inReplyTo: String? = nil  // In-Reply-To header (conversation view)
    var references: [String] = [] // References header ids (conversation view)
    var dateString: String {
        guard let date else { return "" }
        let f = DateFormatter(); f.dateFormat = "MM/dd HH:mm"; return f.string(from: date)
    }
}

/// RFC 2047 encoded-word + header unfolding, shared by IMAP header parsing.
enum MIME {
    static func decodeHeader(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "\r\n", with: " ")
        // Single forward pass: never re-scan decoded output (invalid base64
        // previously looped forever, freezing the app on one bad Subject).
        let pattern = #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#
        var out = ""; var cursor = s.startIndex
        while let r = s.range(of: pattern, options: .regularExpression, range: cursor..<s.endIndex) {
            out += s[cursor..<r.lowerBound]
            let m = String(s[r])
            let parts = m.dropFirst(2).dropLast(2).split(separator: "?", maxSplits: 2).map(String.init)
            var decoded = m
            if parts.count == 3 {
                if parts[1].uppercased() == "B", let d = Data(base64Encoded: parts[2]) {
                    decoded = decode(data: d, charset: parts[0])
                } else if parts[1].uppercased() == "Q" {
                    decoded = decodeQP(parts[2].replacingOccurrences(of: "_", with: " "), charset: parts[0])
                }
            }
            out += decoded
            cursor = r.upperBound
        }
        out += s[cursor...]
        return out.trimmingCharacters(in: .whitespaces)
    }
    static func decode(data: Data, charset: String) -> String {
        let cs = charset.lowercased()
        if cs.contains("utf-8") || cs.contains("utf8") { return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self) }
        if cs.contains("iso-8859") || cs.contains("latin") { return String(data: data, encoding: .isoLatin1) ?? "" }
        if cs.contains("windows-1252") { return String(data: data, encoding: .windowsCP1252) ?? "" }
        if cs.contains("us-ascii") || cs.contains("ascii") { return String(data: data, encoding: .ascii) ?? "" }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }
    static func decodeQP(_ s: String, charset: String) -> String {
        var bytes: [UInt8] = []; var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "=", let j = s.index(i, offsetBy: 3, limitedBy: s.endIndex),
               let b = UInt8(s[s.index(after: i)..<j], radix: 16) {
                bytes.append(b); i = j
            } else { bytes.append(contentsOf: s[i].utf8); i = s.index(after: i) }
        }
        return decode(data: Data(bytes), charset: charset)
    }
    static func decodeBody(data: Data, encoding: String, charset: String) -> String {
        let enc = encoding.lowercased()
        var bytes = data
        if enc.contains("base64") {
            let text = String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
            if let d = Data(base64Encoded: text) { bytes = d }
        } else if enc.contains("quoted-printable") {
            var out: [UInt8] = []; let raw = [UInt8](data); var k = 0
            while k < raw.count {
                if raw[k] == 0x3D, k + 2 < raw.count, raw[k + 1] == 0x0D { k += 3 } // soft break =\r\n
                else if raw[k] == 0x3D, k + 1 < raw.count, raw[k + 1] == 0x0A { k += 2 }
                else if raw[k] == 0x3D, k + 2 < raw.count,
                        let b = UInt8(String(decoding: raw[(k+1)...(k+2)], as: UTF8.self), radix: 16) {
                    out.append(b); k += 3
                } else { out.append(raw[k]); k += 1 }
            }
            bytes = Data(out)
        }
        return decode(data: bytes, charset: charset.isEmpty ? "utf-8" : charset)
    }
    static func stripHTML(_ html: String) -> String {
        var s = html
        // Drop whole blocks whose text is never meant to be read (newsletters put pages of CSS here).
        for tag in ["head", "style", "script", "title"] {
            s = s.replacingOccurrences(of: "(?is)<\(tag)\\b[^>]*>.*?</\(tag)\\s*>", with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)   // HTML whitespace is not layout
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</(p|div|tr|h[1-6]|li|table)>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = decodeEntities(s)
        let lines = s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        for l in lines where !(l.isEmpty && (out.last?.isEmpty ?? true)) { out.append(l) }   // at most one blank line
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func decodeEntities(_ s: String) -> String {
        let named: [(String, String)] = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
            ("&apos;", "'"), ("&rsquo;", "\u{2019}"), ("&lsquo;", "\u{2018}"), ("&ldquo;", "\u{201C}"),
            ("&rdquo;", "\u{201D}"), ("&mdash;", "\u{2014}"), ("&ndash;", "\u{2013}"), ("&hellip;", "\u{2026}"),
            ("&copy;", "\u{00A9}"), ("&reg;", "\u{00AE}"), ("&trade;", "\u{2122}"), ("&zwnj;", ""), ("&zwj;", ""),
            ("&amp;", "&")]   // &amp; last so "&amp;lt;" stays "&lt;"
        var out = s
        while let r = out.range(of: "&#[xX]?[0-9a-fA-F]+;", options: .regularExpression) {
            let body = out[r].dropFirst(2).dropLast()
            let v = body.first == "x" || body.first == "X" ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            out.replaceSubrange(r, with: v.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "")
        }
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        return out.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{034F}", with: "")
    }
    /// Best-effort plain-text extraction from a raw RFC822 message.
    static func plainText(fromRFC822 raw: String) -> String {
        guard let sep = raw.range(of: "\r\n\r\n") ?? raw.range(of: "\n\n") else { return decodeHeader(raw) }
        let headers = String(raw[..<sep.lowerBound]); let body = String(raw[sep.upperBound...])
        let ctype = headerValue(headers, "Content-Type") ?? "text/plain"
        if ctype.lowercased().contains("multipart/") {
            if let boundary = parameter(ctype, "boundary") { return multipartText(body, boundary: boundary) }
            return body
        }
        let enc = headerValue(headers, "Content-Transfer-Encoding") ?? "7bit"
        let charset = parameter(ctype, "charset") ?? "utf-8"
        let text = decodeBody(data: Data(body.utf8), encoding: enc, charset: charset)
        return ctype.lowercased().contains("text/html") || looksLikeHTML(text) ? stripHTML(text) : text
    }
    private static func multipartText(_ body: String, boundary: String, depth: Int = 0) -> String {
        guard depth < 20, !boundary.isEmpty else { return "" }
        let parts = body.components(separatedBy: "--" + boundary)
        var plain = ""; var html = ""
        for part in parts where part.rangeOfCharacter(from: .newlines) != nil {
            guard let sep = part.range(of: "\r\n\r\n") ?? part.range(of: "\n\n") else { continue }
            let h = String(part[..<sep.lowerBound]); let b = String(part[sep.upperBound...])
            let ctype = (headerValue(h, "Content-Type") ?? "text/plain").lowercased()
            let enc = headerValue(h, "Content-Transfer-Encoding") ?? "7bit"
            let charset = parameter(headerValue(h, "Content-Type") ?? "", "charset") ?? "utf-8"
            if ctype.contains("multipart/"), let nb = parameter(headerValue(h, "Content-Type") ?? "", "boundary") {
                let nested = multipartText(b, boundary: nb, depth: depth + 1)
                if !nested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && plain.isEmpty { plain = nested }
            } else if ctype.contains("text/plain") && !isAttachment(h) {
                let t = decodeBody(data: Data(b.utf8), encoding: enc, charset: charset)
                if plain.isEmpty { plain = looksLikeHTML(t) ? stripHTML(t) : t }
            }
            else if ctype.contains("text/html") && !isAttachment(h) && html.isEmpty {
                html = stripHTML(decodeBody(data: Data(b.utf8), encoding: enc, charset: charset))
            }
        }
        let p = plain.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? html : plain
    }
    /// Attachment names and rough sizes (F-018), so the reader at least knows they exist.
    static func attachments(fromRFC822 raw: String, depth: Int = 0) -> [(name: String, bytes: Int)] {
        guard depth < 20 else { return [] }
        guard let sep = raw.range(of: "\r\n\r\n") ?? raw.range(of: "\n\n") else { return [] }
        let headers = String(raw[..<sep.lowerBound]); let body = String(raw[sep.upperBound...])
        guard let ctype = headerValue(headers, "Content-Type"), ctype.lowercased().contains("multipart/"),
              let boundary = parameter(ctype, "boundary") else { return [] }
        var out: [(String, Int)] = []
        for part in body.components(separatedBy: "--" + boundary) {
            guard let ps = part.range(of: "\r\n\r\n") ?? part.range(of: "\n\n") else { continue }
            let h = String(part[..<ps.lowerBound]); let b = String(part[ps.upperBound...])
            let ct = headerValue(h, "Content-Type") ?? ""
            if ct.lowercased().contains("multipart/") { out += attachments(fromRFC822: h + "\r\n\r\n" + b, depth: depth + 1); continue }
            let disp = headerValue(h, "Content-Disposition") ?? ""
            let name = parameter(disp, "filename") ?? parameter(ct, "name")
            guard disp.lowercased().hasPrefix("attachment") || (name != nil && !disp.lowercased().hasPrefix("inline")) else { continue }
            let enc = (headerValue(h, "Content-Transfer-Encoding") ?? "").lowercased()
            let len = b.filter { !$0.isWhitespace }.count
            out.append((decodeHeader(name ?? "unnamed attachment"), enc.contains("base64") ? len * 3 / 4 : len))
        }
        return out
    }
    static func attachmentSummary(fromRFC822 raw: String) -> String {
        let a = attachments(fromRFC822: raw)
        guard !a.isEmpty else { return "" }
        let list = a.map { "  \($0.name) (\(ByteCountFormatter.string(fromByteCount: Int64($0.bytes), countStyle: .file)))" }
        return "ATTACHMENTS — GreenScreen Mail can't open these yet; use another mail app:\n" + list.joined(separator: "\n") + "\n\n"
    }
    static func looksLikeHTML(_ t: String) -> Bool {
        let l = t.prefix(4000).lowercased()
        return l.contains("<html") || l.contains("<body") || l.contains("<div") || l.contains("<table")
    }
    private static func isAttachment(_ headers: String) -> Bool {
        (headerValue(headers, "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
    }
    static func headerValue(_ headers: String, _ name: String) -> String? {
        // Normalise first: in Swift "\r\n" is a single Character, so
        // split(separator: "\n") never matches a CRLF line ending.
        let unfolded = headers.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: " ")
            .replacingOccurrences(of: "\n\t", with: " ")   // folded with a tab (Outlook, Apple Mail…)
        for line in unfolded.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .init(charactersIn: "\r"))
            if l.lowercased().hasPrefix(name.lowercased() + ":") {
                return String(l.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
    static func parameter(_ header: String, _ name: String) -> String? {
        for part in header.split(separator: ";") {
            let p = part.trimmingCharacters(in: .whitespaces)
            if p.lowercased().hasPrefix(name.lowercased() + "=") {
                return String(p.dropFirst(name.count + 1)).trimmingCharacters(in: .init(charactersIn: "\" "))
            }
        }
        return nil
    }
}
