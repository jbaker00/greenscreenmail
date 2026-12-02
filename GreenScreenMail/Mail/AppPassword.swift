import Foundation

/// App passwords copied from a web page often carry invisible extras: a trailing
/// newline or space, a zero-width character, or (in the iCloud "xxxx-xxxx-xxxx-xxxx"
/// shape) a typographic hyphen instead of "-". Inside an IMAP quoted string a newline
/// ends the command early, so iCloud answers "BAD unmatch quote".
/// Cleaning never touches characters a real password could contain: spaces inside
/// the password and every ordinary character are kept.
enum AppPassword {
    private static let dashes: Set<Character> = ["\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", "\u{FE63}", "\u{FF0D}"]

    static func clean(_ s: String) -> String {
        // 1. Drop line breaks, control and zero-width/format characters anywhere; trim end spaces.
        var out = String(s.filter { ch in
            !ch.unicodeScalars.allSatisfy {
                CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0)
                    || $0.properties.generalCategory == .format
            }
        }).trimmingCharacters(in: .whitespaces)
        // 2. iCloud shape (four groups of four joined by a dash-like character): make the dashes ASCII.
        let groups = out.split(whereSeparator: { $0 == "-" || dashes.contains($0) })
        if out.count == 19, groups.count == 4, groups.allSatisfy({ $0.count == 4 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) {
            out = groups.joined(separator: "-")
        }
        return out
    }

    /// User names (email addresses) never contain spaces or invisible characters.
    static func cleanUsername(_ s: String) -> String {
        clean(s).filter { !$0.isWhitespace }
    }
}
