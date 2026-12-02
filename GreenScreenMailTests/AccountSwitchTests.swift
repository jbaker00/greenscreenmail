import XCTest
@testable import GreenScreenMail

/// Switching accounts must not leave the old account's secrets in the Keychain.
@MainActor
final class AccountSwitchTests: XCTestCase {
    private let user = "switch-test-\(UUID().uuidString)@example.com"
    private let tok = OAuthTokens(accessToken: "a", refreshToken: "r", expiry: .distantFuture, email: nil)

    override func tearDown() {
        KeychainStore.deletePassword(account: user)
        for m in AuthMethod.allCases where m != .password { OAuthTokenStore.delete(method: m, user: user) }
    }

    private func account(_ m: AuthMethod) -> MailAccount { var a = MailAccount(); a.username = user; a.authMethod = m; return a }

    func testSameAddressAppPasswordToGoogleDropsPassword() throws {
        KeychainStore.savePassword("old-app-password", account: user)
        guard KeychainStore.password(account: user) != nil else { throw XCTSkip("Keychain unavailable in this test host") }
        MailStore.forgetCredentials(of: account(.password), except: .google, newUser: user)
        XCTAssertNil(KeychainStore.password(account: user), "unused app password removed")
    }

    func testOutlookToGoogleDropsMicrosoftTokens() throws {
        OAuthTokenStore.save(tok, method: .microsoft, user: user)
        guard OAuthTokenStore.load(method: .microsoft, user: user) != nil else { throw XCTSkip("Keychain unavailable in this test host") }
        MailStore.forgetCredentials(of: account(.microsoft), except: .google, newUser: "someone-else@example.com")
        XCTAssertNil(OAuthTokenStore.load(method: .microsoft, user: user))
    }

    func testReSigningInSameProviderKeepsNothingStaleButIsHarmless() throws {
        OAuthTokenStore.save(tok, method: .google, user: user)
        guard OAuthTokenStore.load(method: .google, user: user) != nil else { throw XCTSkip("Keychain unavailable in this test host") }
        MailStore.forgetCredentials(of: account(.google), except: .google, newUser: user)
        XCTAssertNotNil(OAuthTokenStore.load(method: .google, user: user), "same provider + same user: left for the new save to overwrite")
    }
}
