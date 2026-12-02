import SwiftUI
import Combine

/// Product identity in one place — change the brand here, not in views.
/// Nothing user-visible may use third-party marks (see docs/LEGAL_APPSTORE_REVIEW.md).
enum Brand {
    static let name = "GreenScreen Mail"
    static let headerWide = "GREENSCREEN MAIL  •  MAIL & TO-DOS"
    static let headerNarrow = "GREENSCREEN MAIL"
    static let todosFile = "greenscreen_todos.json"
    static let contactsFile = "greenscreen_contacts.json"
    static let keychainService = "com.jamesbaker.greenscreenmail"
}

/// Green-screen terminal palette (generic phosphor colours).
enum Term {
    static let green = Color(red: 0.20, green: 1.0, blue: 0.40)
    /// Secondary TEXT green — brightened for WCAG AA headroom (~8:1 on black).
    static let dimGreen = Color(red: 0.30, green: 0.78, blue: 0.42)
    /// Darker green for rules/dividers only (not for text).
    static let ruleGreen = Color(red: 0.15, green: 0.55, blue: 0.25)
    static let cyan = Color(red: 0.30, green: 0.90, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.75, blue: 0.20)
    static let red = Color(red: 1.0, green: 0.30, blue: 0.30)
    static let black = Color.black
    static let selectionBg = Color(red: 0.15, green: 0.80, blue: 0.30)
    static let mono = Font.system(.body, design: .monospaced)
    static let monoSmall = Font.system(.caption, design: .monospaced)
    static let monoLarge = Font.system(.title3, design: .monospaced).bold()
}

/// True when the actual window is narrow (<680pt), regardless of size class —
/// a Designed-for-iPad window on a Mac can be resized below iPad widths.
private struct TermNarrowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var termNarrow: Bool { get { self[TermNarrowKey.self] } set { self[TermNarrowKey.self] = newValue } }
    /// True when the window is short (<500pt, e.g. iPhone landscape): drop the
    /// brand bar and key-hint line so the screen's own content gets the room.
    var termShort: Bool { get { self[TermShortKey.self] } set { self[TermShortKey.self] = newValue } }
}
private struct TermShortKey: EnvironmentKey { static let defaultValue = false }

struct TermHeader: View {
    let title: String
    @EnvironmentObject var todos: TodoStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.termNarrow) private var narrow
    @Environment(\.termShort) private var short
    @State private var now = Date()
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 0) {
            if !short {
            HStack {
                Text(narrow ? " \(Brand.headerNarrow) " : " \(Brand.headerWide) ")
                    .font(Term.mono).bold()
                    .foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                if !narrow {
                    Text(" \(NSUserName().uppercased().prefix(8))  \(Self.df.string(from: now))  \(Self.tf.string(from: now)) ")
                        .font(Term.mono).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.5)
                } else {
                    Text(" \(Self.tf.string(from: now)) ").font(Term.mono).foregroundStyle(.black).lineLimit(1).fixedSize()
                }
            }
            .background(Term.cyan)
            Rectangle().fill(Term.cyan).frame(height: 2)
            }
            HStack {
                Text(title).font(Term.mono).bold().foregroundStyle(Term.cyan).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if sizeClass != .compact && !narrow {
                    Text("OPEN: \(todos.openCount)   OVERDUE: \(todos.overdueCount)   TOTAL: \(todos.items.count)")
                        .font(Term.monoSmall).bold()
                        .foregroundStyle(todos.overdueCount > 0 ? Term.red : Term.amber)
                } else if todos.overdueCount > 0 {
                    Text("OVERDUE: \(todos.overdueCount)").font(Term.monoSmall).bold().foregroundStyle(Term.red)
                }
            }.padding(.vertical, 4)
            Rectangle().fill(Term.green).frame(height: 1)
        }
        .onReceive(timer) { now = $0 }
    }
    static let df: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM/dd/yyyy"; return f }()
    static let tf: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
}

struct TermFooter: View {
    let pfLine: String
    let message: String
    let isError: Bool
    @Environment(\.termShort) private var short
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(Term.green).frame(height: 1)
            if !message.isEmpty {
                Text((isError ? "✕ " : "▸ ") + message)
                    .font(Term.monoSmall).bold()
                    .foregroundStyle(isError ? Term.red : Term.amber)
            }
            if !short { Text(pfLine).font(Term.monoSmall).foregroundStyle(Term.cyan.opacity(0.8)).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct TermScreen<Content: View>: View {
    let title: String; let pfLine: String; let message: String; let isError: Bool
    @ViewBuilder var content: Content
    var body: some View {
        // Cap the terminal column at 900pt and centre it in wider windows.
        // Width measurement lives in ContentView's root GeometryReader
        // (termNarrow) — a GeometryReader here would be greedy and push
        // the command line / ad banner below the window on a Mac.
        VStack(spacing: 0) {
            TermHeader(title: title)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            TermFooter(pfLine: pfLine, message: message, isError: isError)
        }
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(8).background(Term.black).foregroundStyle(Term.green).font(Term.mono)
    }
}

/// Bordered terminal button with a ≥44pt touch target (Apple HIG). Black fill
/// so it stays readable on the green selection bar. `.destructive` = red.
struct TermButtonStyle: ButtonStyle {
    var destructive = false
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let tint: Color = destructive ? Term.red : Term.cyan
        return configuration.label
            .font(Term.monoSmall.bold())
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(prominent ? Color.black : tint)
            .background(prominent ? Term.green : Color.black)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(prominent ? Term.green : tint, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}
extension ButtonStyle where Self == TermButtonStyle {
    static var term: TermButtonStyle { TermButtonStyle() }
    static var termDestructive: TermButtonStyle { TermButtonStyle(destructive: true) }
    static var termProminent: TermButtonStyle { TermButtonStyle(prominent: true) }
}

/// Section heading that VoiceOver can jump to with the rotor.
struct TermSectionHead: View {
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Term.monoSmall).bold().foregroundStyle(Term.cyan)
                .accessibilityAddTraits(.isHeader)
            Rectangle().fill(Term.green).frame(height: 1).accessibilityHidden(true)
        }.padding(.top, 16).padding(.bottom, 8)
    }
}

extension MailMessage {
    /// Short date for this year ("11/26 15:29"), with year for older mail ("03/04/2025").
    func listDate(now: Date = Date()) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        let f = DateFormatter()
        f.dateFormat = cal.isDate(date, equalTo: now, toGranularity: .year) ? "MM/dd HH:mm" : "MM/dd/yyyy"
        return f.string(from: date)
    }
}
