# Changelog

All notable changes are recorded here. This project has not yet
made its first open-source release; the entry below describes that
release when it is tagged.

## [Unreleased]

### Removed

- Google Ads (Google Mobile Ads SDK, banner, AdMob identifiers) —
  the app now ships with no advertising.
- "Remove Ads" in-app purchase and reminder — there are no ads to
  remove. Anyone who bought it previously now simply has the
  standard ad-free app.
- Firebase Analytics and Crashlytics (Firebase SDKs,
  `GoogleService-Info.plist`, symbol-upload build phase).
- All usage counting / telemetry — the app collects no usage data,
  on-device or otherwise.

### Fixed (release review, build 18)

- Mail no longer hangs on "Connecting…" when there is no route to the
  server: connections give up after 30 seconds with a clear message.
- A server closing the connection (BYE, idle timeout) now ends the
  wait with an error instead of hanging the screen.
- Each refresh closed the previous IMAP connection only when the server
  timed it out; repeated refreshes could hit the provider's limit on
  simultaneous connections (Gmail: 15). The old connection is now closed
  first.
- A cancelled connection's late callback can no longer leak bytes or
  errors into the next connection.
- Keychain write failures are reported instead of silently losing the
  password or sign-in.
- iOS keeps Keychain items after an app is deleted; a fresh install now
  erases any left over, so deleting the app really removes your
  credentials.
- Demo inbox: Flag, Delete and Archive now work on the guide messages
  (on this device only, with Undo) instead of doing nothing.

### Changed

- Open-source preparation: MIT licence, notices, security and
  contributing docs; signing team and personal identifiers removed
  from committed configuration.
