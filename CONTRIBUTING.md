# Contributing

Thanks for your interest. This is a small volunteer project —
please keep changes focused and be patient with review.

## Build and test

You need Xcode with the iOS 17 / macOS 14 SDKs and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd GreenScreenMail
xcodegen generate -s project.yml -p .
xcodebuild -project GreenScreenMail.xcodeproj -scheme GreenScreenMail \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
xcodebuild -project GreenScreenMail.xcodeproj -scheme 'GreenScreenMail-iPad' \
  -destination 'platform=iOS Simulator,name=iPad (A16),OS=latest' \
  CODE_SIGNING_ALLOWED=NO build
```

No secrets are needed to build: signing is disabled in the commands
above, and mail sign-in works with an app password and no developer
registration. OAuth sign-in needs your own Google/Microsoft app
registration (see `docs/OAUTH_SETUP.md` when present); empty client
IDs simply hide those buttons.

## House rules

- Every new feature ships with a test in `GreenScreenMailTests/`
  that names the feature. Do not weaken existing tests.
- Passwords and tokens only in the Keychain — never in
  `UserDefaults`, files, logs, or test fixtures with real values.
- No third-party SDKs, recordings, product names or slogans.
- Keep the green-screen UI style: no system `Form` cards.

## Pull requests

One topic per PR. Say what changed, why, and which tests you ran.
Contributions are licensed under the MIT Licence (inbound =
outbound); there is no CLA.
