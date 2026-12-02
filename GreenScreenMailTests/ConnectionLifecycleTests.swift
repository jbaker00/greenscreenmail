import XCTest
@testable import GreenScreenMail

/// Release review 2026-12-01: socket lifecycle fixes in IMAPClient / NetworkConnect.
/// Each test names the bug it guards against.
final class ConnectionLifecycleTests: XCTestCase {

    /// Bug: when the server closed the connection (BYE, idle timeout) readers waited forever.
    func testServerCloseEndsWaitWithError() async {
        let c = IMAPClient()
        c.handleReceive(data: nil, isComplete: true, error: nil, generation: c.currentGenerationForTest)
        do { _ = try await c.readLine(); XCTFail("expected an error") }
        catch { XCTAssertTrue("\(error.localizedDescription)".contains("closed")) }
    }

    /// Lines that arrived before the close are still delivered, then the error.
    func testBufferedLineIsReadBeforeCloseError() async throws {
        let c = IMAPClient()
        let g = c.currentGenerationForTest
        c.handleReceive(data: Data("* BYE bye\r\n".utf8), isComplete: true, error: nil, generation: g)
        let line = try await c.readLine()
        XCTAssertEqual(line, "* BYE bye")
        do { _ = try await c.readLine(); XCTFail("expected an error") } catch {}
    }

    /// Bug: a cancelled socket's late callback could push bytes/errors into the new connection.
    func testStaleConnectionCallbackIsIgnored() async throws {
        let c = IMAPClient()
        let old = c.currentGenerationForTest
        c.disconnect()                                   // a new generation begins
        let keepReading = c.handleReceive(data: Data("A001 OK stale\r\n".utf8), isComplete: false,
                                          error: nil, generation: old)
        XCTAssertFalse(keepReading, "stale receive loop must stop")
        // After disconnect the reader sees "not connected", not the stale line.
        do { let l = try await c.readLine(); XCTFail("read stale line: \(l)") } catch {}
    }

    /// Bug: disconnect() left a reader parked forever.
    func testDisconnectWakesWaitingReader() async {
        let c = IMAPClient()
        let reader = Task { try await c.readLine() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        c.disconnect()
        let result = await reader.result
        if case .success(let l) = result { XCTFail("unexpected line \(l)") }
    }

    /// Bug: with no route to the server NWConnection sat in `.waiting` forever ("Connecting…" spinner).
    func testConnectGivesUpAfterTimeout() async {
        let c = IMAPClient()
        let start = Date()
        do {
            // 10.255.255.1 is a private, normally unroutable address (plaintext allowed for private hosts).
            try await c.connect(host: "10.255.255.1", port: 143, useTLS: false, timeout: 2)
            XCTFail("connect should not succeed")
        } catch {
            XCTAssertLessThan(Date().timeIntervalSince(start), 15, "connect must give up, not hang")
        }
    }
}

/// Release review 2026-12-01: iOS keeps Keychain items after uninstall; a fresh install must not inherit them.
final class FreshInstallKeychainTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "FreshInstallKeychainTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name); return d
    }
    func testFreshInstallPurgesOnceThenNever() {
        let d = defaults()
        XCTAssertTrue(KeychainStore.purgeLeftoversIfFreshInstall(defaults: d))
        XCTAssertFalse(KeychainStore.purgeLeftoversIfFreshInstall(defaults: d), "second launch must not purge")
    }
    func testUpgradeWithSavedAccountKeepsCredentials() {
        let d = defaults()
        d.set(Data("{}".utf8), forKey: "mailAccount.v1")   // account saved by an older build
        XCTAssertFalse(KeychainStore.purgeLeftoversIfFreshInstall(defaults: d))
    }
}

/// Bug reported 2026-11-28: in the demo inbox Delete, Flag and Archive did nothing.
@MainActor
final class DemoInboxActionTests: XCTestCase {
    func testDemoFlagToggleWorksLocally() async {
        let s = MailStore(); s.loadDemo()
        let m = s.messages[0]
        await s.toggleFlag(m)
        XCTAssertEqual(s.messages.first { $0.uid == m.uid }?.isFlagged, !m.isFlagged)
        XCTAssertTrue(s.status.contains("Demo"))
    }
    func testDemoDeleteRemovesAndUndoRestores() async {
        let s = MailStore(); s.loadDemo()
        let n = s.messages.count, m = s.messages[1]
        await s.move([m], archive: false)
        XCTAssertEqual(s.messages.count, n - 1)
        XCTAssertNotNil(s.lastMove)
        XCTAssertTrue(s.status.contains("nothing changed on a real server"))
        await s.undoLastMove()
        XCTAssertEqual(s.messages.count, n)
        XCTAssertTrue(s.messages.contains { $0.uid == m.uid })
        XCTAssertNil(s.lastMove)
    }
    func testDemoArchiveRemovesFromList() async {
        let s = MailStore(); s.loadDemo()
        let m = s.messages[0]
        await s.move([m], archive: true)
        XCTAssertFalse(s.messages.contains { $0.uid == m.uid })
    }
}
