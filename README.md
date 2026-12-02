# GreenScreen Mail — retro green-screen mail & to-dos for iPad & Mac

A native SwiftUI app with a 1980s green-screen terminal look (green-on-black screens,
numbered main menu, PF-key legends, `===>` command line) that also reads
**real email over IMAP**. One codebase, two destinations: iPad and Mac.
Swift was the right call — a single SwiftUI multiplatform target gives a
real Mac app (menus, ⌘1/⌘2, resizable window) instead of a scaled iPad
window on Apple Silicon, while sharing every line of mail/to-do code.

## Run it

```sh
cd GreenScreenMail
xcodegen generate          # only if you change project.yml
open GreenScreenMail.xcodeproj
```

There are two schemes, sharing every source file and the same bundle ID:

| Scheme | What it builds | Run it on |
|---|---|---|
| **GreenScreenMail-iPad** | The shipping iPhone/iPad binary | an iPad or iPhone, a simulator, or **My Mac (Designed for iPad)** |
| **GreenScreenMail** | Native Mac + iPad (multiplatform) | **My Mac** (native Mac app), iPad, simulators |

To run the **iPad binary on your Mac** (the exact binary that ships, so
what you test on the Mac is what users get):

1. In Xcode's scheme menu (top centre, where your screenshot showed
   "GreenScreenMail"), select **GreenScreenMail-iPad**.
2. In the destination menu next to it, select **My Mac (Designed for
   iPad)**. It only appears under this scheme — the multiplatform scheme
   shows plain "My Mac" instead, which is the native Mac build.
3. Press **Run** (⌘R). The same scheme with **James's iPad** as the
   destination puts the identical binary on your iPad.

Use one scheme or the other on your Mac, not both: they share a bundle
ID by design (it is the same app), so the Mac keeps one installed copy.

For the native Mac build instead: select the **GreenScreenMail** scheme and
the **My Mac** destination.

Signing (either scheme): select the matching target (**GreenScreenMailiPad**
for the iPad scheme, **GreenScreenMail** for the native scheme) →
*Signing & Capabilities* → tick *Automatically manage signing* and
choose your Apple ID team. A free Personal Team works for running on
your own iPad/Mac; the app expires after 7 days on a free provisioning
profile and just needs a re-run from Xcode. An Apple Developer Program
membership removes that.

Command-line builds (no signing, for checking it compiles):

```sh
xcodebuild -project GreenScreenMail.xcodeproj -scheme GreenScreenMail \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project GreenScreenMail.xcodeproj -scheme GreenScreenMail \
  -destination 'platform=iOS Simulator,name=iPad (A16),OS=latest' \
  CODE_SIGNING_ALLOWED=NO build
```

## Set up real mail

Main Menu → **7 MAIL ACCOUNT**:

| Field | Value |
|---|---|
| Preset | Gmail / Outlook / iCloud fills the host (Yahoo/AOL not supported in 1.0) |
| Host | e.g. `imap.gmail.com`, port `993`, TLS on |
| User name | Your full email address |
| Password | **App-specific password** for Gmail/iCloud (see below) |
| Folder | `INBOX` (you can switch folders in the inbox screen) |

The setup screen has an **Easy setup** section with one-tap links that
open each provider's official page in Safari — create the password
there, copy it, paste it into the Password field, Save & Connect:

- **Gmail:** [myaccount.google.com/apppasswords](https://myaccount.google.com/apppasswords)
  — requires 2-Step Verification; name it "GreenScreenMail".
- **iCloud:** [account.apple.com](https://account.apple.com/) →
  Sign-In and Security → App-Specific Passwords → Generate.
- **Outlook (personal):** [account.live.com/proofs/manage/additional](https://account.live.com/proofs/manage/additional)
  → App passwords → Create (needs two-step verification), and enable
  IMAP at outlook.live.com → Settings → Mail → Forwarding and IMAP.
- **Outlook (work/school):** [mysignins.microsoft.com/security-info](https://mysignins.microsoft.com/security-info)
  → Add sign-in method → App password, if your admin allows it.

### Why not "sign in with Google / Microsoft" buttons?

There is no generic system UI an app can call into for mail accounts:

- **iCloud** has no OAuth for IMAP at all — app-specific passwords are
  Apple's only route for third-party mail apps, and there is no way to
  read the iCloud account already signed into the device.
- **Gmail / Outlook** OAuth sign-in (Google Sign-In, MSAL) requires
  *this app* to be registered first — a Google Cloud project and an
  Azure app registration with client IDs baked into the app — plus
  XOAUTH2/Graph support in the mail layer. That is the proper v2 for
  work/school accounts whose admins block app passwords, but it cannot
  be switched on without those registrations (they must be yours,
  tied to your bundle ID `com.jamesbaker.greenscreenmail`).

The app-password links above are therefore the easy onboarding that
works today, for all three providers, with no registration.

The password is stored **only in the Keychain**
([KeychainStore.swift](GreenScreenMail/Mail/KeychainStore.swift)); host/user/
folder (no password) are in UserDefaults. To-dos live in
`Documents/greenscreen_todos.json`.

Then Main Menu → **1 MAIL INBOX**: the app connects (TLS), logs in,
lists folders, and fetches the newest 50 messages. Opening a message
fetches its full body and marks it `\Seen` on the server; **F** toggles
`\Flagged`. Read/flag state therefore syncs to your other mail apps.

### Protocols: why IMAP

- **IMAP (chosen):** server-side folders/flags, syncs iPad ↔ Mac ↔ server.
- **POP:** download-and-delete, no flags/folders — cannot sync between
  your iPad and Mac, so it is deliberately not offered.
- **EWS:** legacy Exchange protocol Microsoft is retiring; for a work
  Microsoft 365 account the modern path would be Microsoft Graph + OAuth,
  which is a good v2 addition behind the same UI. This v1 is IMAP, as chosen.

## Using it — mouse, touch, and keys

Keystrokes did **not** have to stay the same, so every action works three ways:

| Action | Mouse/touch | Keyboard |
|---|---|---|
| Choose menu item | Click/tap | `1`–`8`, or `↑↓` + Enter |
| Open mail / to-do | Double-click | Enter |
| Move in a list | Click a row | `↑↓`, PgUp/PgDn |
| Done / Edit / Delete / Flag | Buttons on selected row | `D` / `E` / `X` / `F` |
| Back | Back button | Esc |
| Commands | — | type in `===>` at the bottom, Enter |

`===>` commands (ported from the Python app, plus mail):
`ADD Buy milk +1 A` · `LIST` · `TODAY` · `MAIL` · `DONE 2` ·
`FIND printer` · `ACCOUNT` · `REFRESH` · `HELP` · `EXIT` (to Main Menu).

On Mac there is also a **Mail** menu: ⌘1 Mail, ⌘2 To-Dos, ⌘R Refresh.

## Icon

The icon is a black terminal screen with a cyan title bar, green dot-matrix
`MAIL█` and a cyan `===>` (drawn by `docs/make_icon.py` from an original
pixel font — no font files or third-party marks) — [icon-1024.png](GreenScreenMail/Assets.xcassets/AppIcon.appiconset/icon-1024.png),
with Mac sizes alongside it in the same asset catalog. If you still see
a blank white icon, delete the old install first: a free-provisioning
re-install over a placeholder icon can keep the cached blank one.

## No ads, no analytics, no backend

The app contains no advertising SDK, no analytics or crash-reporting SDK,
and talks to no server of ours. It connects only to the mail servers you
configure and, for "Sign in with Microsoft/Google", to that provider's
sign-in and token endpoints. See [SECURITY.md](SECURITY.md) and the
[privacy policy](https://greenscreenmail.gvtinsider.com/privacy.html).

## What's in v1

- Green-screen Main Menu, To-Do List, Add/Edit note form, Due Today,
  Completed File, Find, Help — logic (sorting, due dates `TODAY/+N`,
  overdue flags, seed items) ported from the author's earlier Python
  terminal to-do script.
- Real IMAP reader: hand-written IMAP4rev1 client over Network.framework
  TLS ([IMAPClient.swift](GreenScreenMail/Mail/IMAPClient.swift) — `LOGIN`,
  `LIST`, `SELECT`, `UID SEARCH/FETCH/STORE`, literal handling, MIME
  encoded-word / base64 / quoted-printable decoding). No third-party
  dependencies, so nothing to install.
- Compose / Reply / Forward and sending over SMTP (port 465 TLS;
  providers that only offer 587/STARTTLS are v1.1), Delete/Archive
  (IMAP UID MOVE, COPY+EXPUNGE fallback), an on-device Address Book
  (menu 9; add senders from any message; Compose suggests matches),
  and a 4-message Demo Inbox that teaches the app before any account
  exists. Replies thread correctly (In-Reply-To/References from the
  original Message-ID); non-ASCII subjects are RFC 2047-encoded and header
  line breaks are stripped (no header injection). Tab/Return moves field-to-field on setup, to-do and compose
  forms. Single tap/click opens; global ← Back bar on every screen.
- Not yet: multiple accounts, attachments (listed, not opened), HTML
  rendering (mail is shown as plain text on purpose), Exchange/Graph.

Rule: every new feature ships with a test naming it in GreenScreenMailTests.

## Tests

```sh
xcodebuild -project GreenScreenMail.xcodeproj -scheme GreenScreenMail \
  -destination 'platform=iOS Simulator,name=iPad (A16),OS=latest' \
  CODE_SIGNING_ALLOWED=NO test
```

Unit tests (GreenScreenMail scheme, macOS or simulator) cover due dates, MIME,
IMAP parsing, address book, demo mailbox, SMTP building, account
migration, sounds, and todo sorting. UI automation (GreenScreenMail-iPad
scheme) tours every screen — main, inbox, message, compose, to-dos,
add-item, address book, account/sounds, help — asserting titles and
attaching a screenshot per screen to the test result for eyeballing.

New-mail sound: Mail Account → NEW MAIL SOUND (default two-tone).
All bundled sounds are original synthesised recordings; the spoken
option uses the device voice. No third-party recordings, product names or slogans are used.

Live-server testing: two opt-in tests (skipped by default) run against a
local Dovecot IMAP server on your LAN — set `GSM_TEST_IMAP_PASS` and point
them at your own test host to enable them.
