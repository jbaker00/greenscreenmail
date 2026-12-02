import Foundation

/// Four built-in sample messages shown before any real account exists
/// (and what App Review can be pointed at). Bodies are the user manual.
enum DemoMailbox {
    static let folderName = "DEMO INBOX"
    static func messages() -> [MailMessage] {
        let now = Date()
        func d(_ daysAgo: Double) -> Date { now.addingTimeInterval(-daysAgo * 86400) }
        return [
            MailMessage(uid: 900004, from: "GreenScreen Mail Guide <guide@example.com>", to: "you@example.com",
                        subject: "1 · Welcome — start here", date: d(0), isSeen: false, bodyText: """
                        Welcome to GreenScreen Mail — email and to-dos on a retro green terminal screen.

                        WHAT YOU ARE LOOKING AT
                        This is the DEMO inbox: four built-in messages that teach the app. \
                        They are not real email and nothing here can be sent or deleted for real.

                        GET REAL MAIL (2 minutes)
                        1. Go back (← Back bar at the top, or Esc / ⌘. on a keyboard).
                        2. Main Menu → 7 MAIL ACCOUNT.
                        3. Pick your provider (or just type your email address: \
                        the servers are filled in for you).
                        4. Outlook: tap Sign in with Microsoft. Others: follow the \
                        steps on that screen to make an app password in Safari, \
                        paste it in, then Save & Connect.
                        5. Main Menu → 1 MAIL INBOX. Your newest 50 messages load.

                        NEXT: read message 2 for reading, replying and sending.
                        """),
            MailMessage(uid: 900003, from: "GreenScreen Mail Guide <guide@example.com>", to: "you@example.com",
                        subject: "2 · Reading, replying, forwarding, deleting", date: d(0.1), isSeen: false, bodyText: """
                        READING
                        Tap (or click) a message once to open it. Arrow keys ↑/↓ move, \
                        Return opens. Opening a real message marks it read on the server.

                        REPLY / FORWARD / NEW MAIL
                        In a message: Reply, Forward, or New Mail in Mail. The Address \
                        Book button fills the To field from names you saved (message 3).
                        Sending is filled in for you when you pick your provider: port \
                        465 or 587, always encrypted. Outlook and Hotmail sign in with \
                        Microsoft instead of a password.

                        ORGANISING
                        Flag (F) stars a message. Delete moves it to Trash, Archive \
                        moves it to Archive/All Mail. On the selected row those buttons \
                        appear too — big tap targets.

                        FIND
                        Type in the search box above the inbox (searches From and \
                        Subject of the loaded messages), or type FIND <text> on the \
                        ===> line at the bottom.

                        KEYS (Mac / iPad keyboard)
                        ↑/↓ move · Return open · Esc or ⌘. back (there is a ← Back bar \
                        at the top too — keyboards with no Esc are fine) · D/E/X in \
                        to-dos · F flag · R refresh · ⌘Return sends from Compose.
                        """),
            MailMessage(uid: 900002, from: "Alice in Systems <alice@example.com>", to: "you@example.com",
                        subject: "3 · Address book and to-dos", date: d(1), isSeen: true, bodyText: """
                        ADDRESS BOOK
                        Main Menu has an Address Book: add names by hand, or open any \
                        real message and tap "Add Sender to Address Book". In Compose, \
                        start typing a name and tap a match — or the book button — to \
                        fill the To field. Names live only on this device \
                        (nothing is uploaded).

                        TO-DOS
                        Menu 2 is the to-do list: A add, D done, E edit, X delete, \
                        Enter/Return view. Menu 4 shows things due today or overdue. \
                        Due dates accept TODAY, TOMORROW, +3, or 2026-11-25.

                        ===> COMMAND LINE (bottom of every screen)
                        Try:  ADD Buy milk +1 A      LIST      TODAY      MAIL
                              DONE 2                 FIND printer   ACCOUNT   HELP

                        Try replying to this demo message — Compose will explain \
                        that demo mail cannot be sent, and how to set up for real.
                        """),
            MailMessage(uid: 900001, from: "GreenScreen Mail Guide <guide@example.com>", to: "you@example.com",
                        subject: "4 · Your data and passwords", date: d(2), isSeen: true, bodyText: """
                        YOUR DATA
                        • Mail password: only in the device Keychain, sent only to \
                        your own mail server over TLS. Never type your main Gmail/\
                        Apple/Microsoft password — use an app password (menu 7 shows how).
                        • To-dos and Address Book names are stored only on this device. \
                        There is no sign-up, no ads, no analytics and we run no servers.
                        • Mail Account screen has "Forget Saved Password" and \
                        "Erase all app data" (Keychain + settings + to-dos + contacts).

                        FEEDBACK LOOP
                        Everything in these four messages works the same with real \
                        mail once an account is saved. Start with message 1 again \
                        when you are ready to connect.
                        """),
        ]
    }
}
