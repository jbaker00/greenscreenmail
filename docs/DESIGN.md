# GreenScreenMail — design document

Audience: any engineer or AI agent picking this app up cold. For “what to do
next” see `docs/V1_FEATURE_GAPS.md`; for legal constraints `LEGAL_APPSTORE_REVIEW.md`.

## 1. Product
A retro green-screen-terminal-styled (green-on-black, numbered menu, `===>` command line) mail +
to-do app that reads and sends real email. Personality is nostalgia; function
is a small, honest mail client. Ship target: iPad binary (also runs on Apple
Silicon Mac as Designed-for-iPad); native Mac build is internal for v1.

## 2. Targets & schemes (XcodeGen is the source of truth)
`project.yml` generates `GreenScreenMail.xcodeproj`. **Run `xcodegen generate` after
adding/removing files** — file lists are explicit in the generated project.
- `GreenScreenMailiPad`: iOS-only (iPad family), bundle `com.jamesbaker.greenscreenmail`,
  compile flag `IPAD_TARGET`, explicit `Info-iPad.plist`.
- `GreenScreenMail`: iOS+macOS multiplatform, same bundle ID/sources. Settings scene
  (`⌘,`) exists only here (`#if os(macOS)`).
- `GreenScreenMailTests` (unit, hosts in the app) and `GreenScreenMailUITests` (iPad scheme;
  screen tour + screenshots). UI tests are NOT in the Mac scheme — both app
  targets emit `GreenScreenMail.app` and collide in one build directory.
Signing: `DEVELOPMENT_TEAM` is empty in project.yml by design; the owner picks
their team in Xcode. Builds above use `CODE_SIGNING_ALLOWED=NO`.

## 3. Architecture
SwiftUI, three `@MainActor` stores injected as environment objects:
- `TodoStore` (Models/TodoItem.swift): to-dos, JSON at `Documents/greenscreen_todos.json`
  seed-on-first-run, due logic in `DueStatus`.
- `AddressBookStore` (Models/AddressBook.swift): contacts JSON, dedupe by email.
- `MailStore` (Mail/MailStore.swift): account, folders, messages, demo mode,
  send/delete/archive orchestration, new-mail sound trigger.
Navigation is a single enum (`Screen` in GreenScreenMailApp.swift) switched in
ContentView — deliberately no NavigationStack, to keep the terminal metaphor
(and to make Back deterministic: global ← Back bar, Esc/⌘. via `.cancelAction`).
Layout: terminal column capped at 900pt centered; width <680pt (measured at the
root, `termNarrow`) switches headers/menus/mail rows to stacked compact forms.
System Form is banned in the green UI (light-mode cards unreadable); forms are
flat labelled fields with `FocusState` tab chains.

## 4. Mail protocols (hand-written, no third-party mail deps)
- IMAP (Mail/IMAPClient.swift): LOGIN, LIST, SELECT, UID SEARCH (latest 50),
  FETCH headers/body with literal handling, STORE \Seen/\Flagged, MOVE with
  COPY+\Deleted+EXPUNGE fallback. TLS 993 default; plaintext allowed for LAN
  test servers. Guards: demo folder can never be SELECTed; unknown saved folder
  resolves to INBOX (`MailStore.resolveFolder`).
- SMTP (Mail/SMTPClient.swift): implicit TLS 465 only, AUTH LOGIN, RFC 5322
  building in `OutgoingMessage.rfc822` (pure, tested). 587/STARTTLS explicitly
  rejected with a user-facing explanation (v1.1 item).
- MIME (Models/MailModels.swift): RFC 2047 words, base64/QP, charsets,
  multipart/alternative+nested, HTML stripping. Known limit: no attachment UI.
- POP3: not in the app (no sync semantics). A POP server exists on the test LAN only.
Demo Inbox (Models/DemoMailbox.swift): 4 static messages; bodies are the manual.
MailStore starts in demo; a real connect replaces it.

## 5. Sounds (no ads, no analytics)
The app ships no ad, analytics or crash-reporting SDK and has no third-party
package dependencies. Sounds (Mail/MailSound.swift + Sounds/*.wav) are synthesised
tones + device-voice speech; they play when a refresh increases the unread count.
No third-party recordings, ever.

## 6. Data & security
Keychain-only passwords and OAuth tokens (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: not in backups, never leaves the device), account
settings (no password) in UserDefaults as one Codable blob with forward-
compatible decoding (old JSON gains SMTP defaults). Erase-All wipes Keychain +
settings + both JSON files. PrivacyInfo.xcprivacy declares UserDefaults/FileTimestamp
reasons; App Privacy label still must be done in App Store Connect.

## 7. Testing
Unit (19+ cases): parsing, MIME, IMAP/SMTP builders, address book, demo,
folder resolution, account migration, sounds, shared settings save, todo sort.
UI: full screen tour with screenshot attachments — export and inspect them;
simulator shots do NOT prove Mac-window resizing behaviour.
Live: a LAN Dovecot test server (opt-in tests), 10 edge-case messages,
verified end-to-end (headers, bodies, flags, POP STAT). Real-provider live
sign-off is still outstanding (needs owner accounts).

## 8. Known limitations (honest list)
Latest-50 window; search is client-side From/Subject; no attachments UI, drafts,
multiple accounts, push/IDLE, OAuth, STARTTLS; Outlook work accounts often block
app passwords; iPhone layout is best-effort (native scheme only); name/branding
is a legal blocker for public release (see legal memo); simulated usability
severities are unvalidated by real users.
