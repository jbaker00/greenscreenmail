import Foundation
import Network

/// Shared "open a socket and wait until it is usable" step for the IMAP client
/// and the port-465 SMTP transport.
///
/// Why this exists: `NWConnection` never fails on its own when there is no route
/// to the server (airplane mode, captive Wi-Fi, a typo'd host behind a firewall).
/// It sits in `.waiting` and retries forever, which used to leave the app showing
/// "Connecting…" with the busy spinner indefinitely. Here we give up after
/// `timeout` seconds with a readable error instead.
enum NetworkConnect {
    /// Default time allowed for DNS + TCP + TLS handshake.
    static let defaultTimeout: TimeInterval = 30

    /// Starts `conn` and returns once it is `.ready`.
    /// - Throws: `makeError(message)` if the connection fails, is cancelled, or
    ///   does not become ready within `timeout` seconds. The connection is
    ///   cancelled before throwing, so no socket is left half-open.
    static func start(_ conn: NWConnection, timeout: TimeInterval = defaultTimeout,
                      makeError: @escaping @Sendable (String) -> Error) async throws {
        // All state changes and the timeout run on one serial queue, so `Attempt`'s
        // fields are only ever touched from that queue (hence @unchecked Sendable, no lock).
        let queue = DispatchQueue(label: "GreenScreenMail.connect")
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            let attempt = Attempt(conn: conn, continuation: k)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: attempt.finish(nil)
                case .failed(let e): attempt.finish(makeError(e.localizedDescription))
                case .cancelled: attempt.finish(makeError("cancelled"))
                case .waiting(let e): attempt.lastWaitingReason = e.localizedDescription   // keep waiting until the timeout
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                let why = attempt.lastWaitingReason.map { " (\($0))" } ?? ""
                attempt.finish(makeError("timed out after \(Int(timeout)) seconds\(why). Check your internet connection and the server name."))
            }
            conn.start(queue: queue)
        }
    }

    /// One connection attempt's state. Confined to the connect queue.
    private final class Attempt: @unchecked Sendable {
        let conn: NWConnection
        let continuation: CheckedContinuation<Void, Error>
        var finished = false
        var lastWaitingReason: String?
        init(conn: NWConnection, continuation: CheckedContinuation<Void, Error>) {
            self.conn = conn; self.continuation = continuation
        }
        /// Resumes the caller exactly once; on error the socket is cancelled first.
        func finish(_ error: Error?) {
            guard !finished else { return }
            finished = true
            conn.stateUpdateHandler = nil
            if let error { conn.cancel(); continuation.resume(throwing: error) } else { continuation.resume() }
        }
    }
}
