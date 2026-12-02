// "Sign in with Microsoft / Google": OAuth 2.0 authorization-code flow with PKCE
// (RFC 7636) for a public mobile client — there is no client secret anywhere.
//
// Flow: ASWebAuthenticationSession shows the provider's own page (ephemeral, so no
// cookies are shared with Safari) → redirect back with ?code&state → we check `state`
// → exchange code + PKCE verifier for tokens at the provider's token endpoint →
// tokens go straight into the Keychain (`OAuthTokenStore`). The access token is then
// used as SASL XOAUTH2 for IMAP and SMTP. No token ever goes to a server of ours.
import Foundation
import CryptoKit
import AuthenticationServices
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// How an account signs in to its mail servers.
enum AuthMethod: String, Codable, CaseIterable {
    case password    // app password via IMAP LOGIN / SMTP AUTH LOGIN
    case microsoft   // OAuth 2.0 → XOAUTH2 (Outlook.com, Hotmail, Microsoft 365)
    case google      // OAuth 2.0 → XOAUTH2 (Gmail)
}

/// OAuth app registrations. Client IDs of public (no-secret) mobile apps are
/// not secrets — they ship inside every app. Fill these in after registering:
///  • Microsoft: Entra portal → App registrations → New (personal + work accounts),
///    platform iOS/macOS, bundle ID com.jamesbaker.greenscreenmail →
///    redirect msauth.com.jamesbaker.greenscreenmail://auth. API permissions (delegated):
///    IMAP.AccessAsUser.All, SMTP.Send, offline_access, openid, email.
///  • Google: Cloud console → OAuth client ID → iOS, same bundle ID. Scope https://mail.google.com/
///    needs Google's restricted-scope verification before public release.
enum OAuthConfig {
    static let microsoftClientID = "596d77eb-ce1d-4adf-a423-7a0efdedb488"   // Entra app "GreenScreen Mail", James's own tenant (scripts/register_microsoft_app.sh)
    static let googleClientID = "437063331687-10rqcubdesb36faaa6s718o3jvo05m8h.apps.googleusercontent.com"   // Google Cloud project greenscreenmail-jbaker, iOS client
    /// Flip to true only after Google approves the restricted-scope verification.
    static let googleVerified = false
    /// Before approval Google allows only the listed test users. App Review ALSO runs as a
    /// sandbox install, so "test build" alone isn't enough: the tester must type GOOGLETEST
    /// (test builds only) to reveal the button. After approval it shows for everyone.
    static let googleTestingKey = "oauth.googleTesting"
    static var googleSignInEnabled: Bool {
        guard !googleClientID.isEmpty else { return false }
        return googleVerified || (Engagement.isTestBuild && UserDefaults.standard.bool(forKey: googleTestingKey))
    }
}

struct OAuthProvider: Equatable {
    let method: AuthMethod
    let displayName: String
    let authorizeURL: URL
    let tokenURL: URL
    let clientID: String
    let redirectURI: String
    let scopes: [String]
    let extraAuthorizeParams: [String: String]
    let imapHost: String, imapPort: Int
    let smtpHost: String, smtpPort: Int

    var callbackScheme: String { String(redirectURI.prefix { $0 != ":" }) }
    var isConfigured: Bool { !clientID.isEmpty }

    static let microsoft = OAuthProvider(
        method: .microsoft, displayName: "Microsoft",
        authorizeURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
        tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
        clientID: OAuthConfig.microsoftClientID,
        redirectURI: "msauth.com.jamesbaker.greenscreenmail://auth",
        scopes: ["https://outlook.office.com/IMAP.AccessAsUser.All", "https://outlook.office.com/SMTP.Send",
                 "offline_access", "openid", "email"],
        extraAuthorizeParams: ["prompt": "select_account"],
        imapHost: "outlook.office365.com", imapPort: 993,
        smtpHost: "smtp.office365.com", smtpPort: 587)

    static var google: OAuthProvider {
        // Google's iOS redirect = the client ID reversed, e.g. com.googleusercontent.apps.NNNN-xxxx:/oauth2redirect
        let id = OAuthConfig.googleClientID
        let reversed = id.split(separator: ".").reversed().joined(separator: ".")
        return OAuthProvider(
            method: .google, displayName: "Google",
            authorizeURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
            clientID: id, redirectURI: "\(reversed):/oauth2redirect",
            scopes: ["https://mail.google.com/", "openid", "email"],
            extraAuthorizeParams: ["access_type": "offline", "prompt": "consent"],
            imapHost: "imap.gmail.com", imapPort: 993,
            smtpHost: "smtp.gmail.com", smtpPort: 465)
    }

    static func forMethod(_ m: AuthMethod) -> OAuthProvider? {
        switch m { case .microsoft: return .microsoft; case .google: return .google; case .password: return nil }
    }
}

enum OAuthError: LocalizedError {
    case notConfigured(String), cancelled, badCallback(String), token(String), noRefreshToken, signInAgain
    var errorDescription: String? {
        switch self {
        case .notConfigured(let p): return "Sign in with \(p) isn't set up in this build yet."
        case .cancelled: return "Sign-in was cancelled."
        case .badCallback(let m): return "Sign-in didn't finish: \(m)"
        case .token(let m): return "Sign-in token problem: \(m)"
        case .noRefreshToken: return "The provider didn't allow offline access. Try signing in again."
        case .signInAgain: return "Your sign-in has expired. Open Mail Account (7) and sign in again."
        }
    }
}

struct OAuthTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiry: Date
    var email: String?
}

/// Pure pieces (PKCE, URLs, parsing) — unit-tested.
enum OAuthMath {
    static func randomURLSafe(_ bytes: Int = 32) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        if SecRandomCopyBytes(kSecRandomDefault, bytes, &b) != errSecSuccess {
            b = (0..<bytes).map { _ in UInt8.random(in: .min ... .max) } // system RNG fallback; never zeros
        }
        return base64url(Data(b))
    }
    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    /// RFC 7636 S256 challenge.
    static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
    static func authorizeURL(_ p: OAuthProvider, state: String, challenge: String, loginHint: String?) -> URL {
        var c = URLComponents(url: p.authorizeURL, resolvingAgainstBaseURL: false)!
        var q = [URLQueryItem(name: "client_id", value: p.clientID),
                 URLQueryItem(name: "response_type", value: "code"),
                 URLQueryItem(name: "redirect_uri", value: p.redirectURI),
                 URLQueryItem(name: "scope", value: p.scopes.joined(separator: " ")),
                 URLQueryItem(name: "state", value: state),
                 URLQueryItem(name: "code_challenge", value: challenge),
                 URLQueryItem(name: "code_challenge_method", value: "S256")]
        if let h = loginHint, !h.isEmpty { q.append(URLQueryItem(name: "login_hint", value: h)) }
        for (k, v) in p.extraAuthorizeParams.sorted(by: { $0.key < $1.key }) { q.append(URLQueryItem(name: k, value: v)) }
        c.queryItems = q
        return c.url!
    }
    /// Returns the authorization code from the redirect, checking `state`.
    static func code(fromCallback url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let err = v("error") { throw OAuthError.badCallback(v("error_description") ?? err) }
        guard v("state") == expectedState else { throw OAuthError.badCallback("state mismatch") }
        guard let code = v("code"), !code.isEmpty else { throw OAuthError.badCallback("no code") }
        return code
    }
    static func formBody(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return Data(pairs.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }
    /// Parses a token endpoint response. Keeps `previousRefresh` when the server doesn't rotate it.
    static func parseTokenResponse(_ data: Data, now: Date = Date(), previousRefresh: String? = nil) throws -> OAuthTokens {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OAuthError.token("unreadable response")
        }
        if let e = j["error"] as? String { throw OAuthError.token((j["error_description"] as? String) ?? e) }
        guard let access = j["access_token"] as? String else { throw OAuthError.token("no access token") }
        guard let refresh = (j["refresh_token"] as? String) ?? previousRefresh else { throw OAuthError.noRefreshToken }
        let secs = (j["expires_in"] as? Double) ?? Double((j["expires_in"] as? String) ?? "") ?? 3600
        let email = (j["id_token"] as? String).flatMap(unverifiedEmailHintFromIDToken)
        return OAuthTokens(accessToken: access, refreshToken: refresh, expiry: now.addingTimeInterval(secs), email: email)
    }
    /// Back-compat name; prefer unverifiedEmailHintFromIDToken.
    static func emailFromIDToken(_ jwt: String) -> String? { unverifiedEmailHintFromIDToken(jwt) }
    /// Reads the email claim from an ID token we just received over TLS from the token
    /// endpoint (used only to fill in the user name, never for authorization).
    static func unverifiedEmailHintFromIDToken(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var s = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let d = Data(base64Encoded: s),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return (j["email"] as? String) ?? (j["preferred_username"] as? String)
    }
}

/// Tokens live only in the Keychain.
enum OAuthTokenStore {
    private static func key(_ m: AuthMethod, _ user: String) -> String { "oauth:\(m.rawValue):\(user.lowercased())" }
    /// Returns false if the Keychain refused the write.
    @discardableResult
    static func save(_ t: OAuthTokens, method: AuthMethod, user: String) -> Bool {
        guard let d = try? JSONEncoder().encode(t) else { return false }
        return KeychainStore.saveData(d, key: key(method, user))
    }
    static func load(method: AuthMethod, user: String) -> OAuthTokens? {
        KeychainStore.data(key: key(method, user)).flatMap { try? JSONDecoder().decode(OAuthTokens.self, from: $0) }
    }
    static func delete(method: AuthMethod, user: String) { KeychainStore.deleteData(key: key(method, user)) }
}

@MainActor
final class OAuthSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthSignIn()
    private var session: ASWebAuthenticationSession?

    /// Shows the provider's own sign-in page and returns tokens.
    func signIn(_ p: OAuthProvider, loginHint: String? = nil) async throws -> OAuthTokens {
        guard p.isConfigured else { throw OAuthError.notConfigured(p.displayName) }
        let verifier = OAuthMath.randomURLSafe(48), state = OAuthMath.randomURLSafe(16)
        let url = OAuthMath.authorizeURL(p, state: state, challenge: OAuthMath.challenge(for: verifier), loginHint: loginHint)
        let callback: URL = try await withCheckedThrowingContinuation { k in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: p.callbackScheme) { url, error in
                if let url { k.resume(returning: url); return }
                if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { k.resume(throwing: OAuthError.cancelled); return }
                k.resume(throwing: OAuthError.badCallback(error?.localizedDescription ?? "unknown"))
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = true
            session = s
            if !s.start() { k.resume(throwing: OAuthError.badCallback("could not open the sign-in page")) }
        }
        let code = try OAuthMath.code(fromCallback: callback, expectedState: state)
        return try await Self.tokenRequest(p, [("grant_type", "authorization_code"), ("code", code),
                                              ("redirect_uri", p.redirectURI), ("client_id", p.clientID),
                                              ("code_verifier", verifier)], previousRefresh: nil)
    }

    /// A valid access token for the account, refreshing (and saving) when it expires within 2 minutes.
    static func accessToken(method: AuthMethod, user: String, now: Date = Date()) async throws -> String {
        guard let p = OAuthProvider.forMethod(method) else { throw OAuthError.signInAgain }
        guard var t = OAuthTokenStore.load(method: method, user: user) else { throw OAuthError.signInAgain }
        if t.expiry.timeIntervalSince(now) > 120 { return t.accessToken }
        do {
            t = try await tokenRequest(p, [("grant_type", "refresh_token"), ("refresh_token", t.refreshToken),
                                           ("client_id", p.clientID)], previousRefresh: t.refreshToken)
        } catch OAuthError.token { throw OAuthError.signInAgain }
        OAuthTokenStore.save(t, method: method, user: user)
        return t.accessToken
    }

    private static func tokenRequest(_ p: OAuthProvider, _ form: [(String, String)], previousRefresh: String?) async throws -> OAuthTokens {
        var req = URLRequest(url: p.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = OAuthMath.formBody(form)
        let (data, _) = try await URLSession(configuration: .ephemeral).data(for: req)
        return try OAuthMath.parseTokenResponse(data, previousRefresh: previousRefresh)
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(iOS)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
            #else
            return NSApplication.shared.keyWindow ?? ASPresentationAnchor()
            #endif
        }
    }
}
