# Security policy

## Reporting a vulnerability

Please **do not** open a public issue for a security problem —
especially anything involving mail passwords, sign-in tokens, or
another person's email.

Use GitHub's private reporting: **Security → Report a vulnerability**
on this repository. If that is unavailable, contact the maintainer
through the support page linked from the repository README.

Please include: what you found, the app version and device/OS, steps
to reproduce, and what an attacker could do with it. Do not include
real passwords, tokens, or anyone else's email in the report.

We aim to acknowledge reports within 7 days. This is a small
volunteer project, so fixes are best-effort and there is no bug
bounty.

## Supported versions

Only the latest release receives security fixes. Please reproduce
on the latest release before reporting.

## How the app handles sensitive data (summary)

- Mail passwords and OAuth refresh/access tokens are stored only in
  the device Keychain and sent only to the mail server the user
  configured, over TLS. See `GreenScreenMail/Mail/KeychainStore.swift`
  and `GreenScreenMail/Mail/OAuthSignIn.swift`.
- The app has no backend, no advertising SDK and no analytics SDK.
  It collects no usage data. See `THIRD_PARTY_NOTICES.md`.
- Mail is fetched and sent directly between the device and the
  user's own provider over IMAP/SMTP.
