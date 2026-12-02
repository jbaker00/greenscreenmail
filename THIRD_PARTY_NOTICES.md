# Third-party notices

## Bundled dependencies: none

GreenScreen Mail bundles **no third-party SDKs or libraries**.
`project.yml` declares no Swift packages. The IMAP, SMTP and MIME code
is hand-written in this repository (`GreenScreenMail/Mail/`,
`GreenScreenMail/Models/`) under the MIT Licence.

Earlier builds linked Google Mobile Ads and Firebase Analytics /
Crashlytics. Those were removed for the open-source release (no ads,
no analytics SDKs); no Google code ships in the app any more.

## System frameworks only

The app links only Apple system frameworks provided with iOS/macOS,
including SwiftUI, Foundation, Network, Security (Keychain),
AuthenticationServices, StoreKit and CryptoKit. Those remain under
Apple's terms and are not redistributed here.

## Build-time tool

The Xcode project is generated with XcodeGen (`project.yml` is the
source of truth). XcodeGen is a build tool only; none of its code
ships in the app.
