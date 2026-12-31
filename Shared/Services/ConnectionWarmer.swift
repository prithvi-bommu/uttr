import Foundation
import OSLog

/// Opens the HTTPS connection to a cloud provider while the user is still
/// speaking, so the DNS lookup and TLS handshake are done by the time the
/// recording is uploaded. Idle connections are closed after a while, so
/// without this every dictation paid the setup cost after the key release.
protocol ConnectionWarming: Sendable {
    func warm(_ url: URL)
}

/// Sends an unauthenticated `HEAD` to the provider's host through the same
/// `URLSession.shared` the transcription request uses (so the connection is
/// reused). No key, audio or text is sent; the response is ignored.
final class ConnectionWarmer: ConnectionWarming, @unchecked Sendable {
    /// Skip re-warming a host touched this recently: its connection is
    /// still open, and a burst of dictations should not add requests.
    static let minimumInterval: TimeInterval = 20

    private let lock = NSLock()
    private var lastWarmed: [String: Date] = [:]
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let logger = Logger(subsystem: "com.uttr.app", category: "transcription")

    init(session: URLSession = .shared, now: @escaping @Sendable () -> Date = Date.init) {
        self.session = session
        self.now = now
    }

    func warm(_ url: URL) {
        guard shouldWarm(url) else { return }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        let host = url.host ?? "?"
        session.dataTask(with: request) { [logger] _, _, error in
            if let error {
                logger.debug(
                    "Warm-up to \(host, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }.resume()
    }

    /// Throttle per host. Pure apart from the clock; unit-tested.
    func shouldWarm(_ url: URL) -> Bool {
        guard let host = url.host else { return false }
        let current = now()
        return lock.withLock {
            if let last = lastWarmed[host], current.timeIntervalSince(last) < Self.minimumInterval {
                return false
            }
            lastWarmed[host] = current
            return true
        }
    }
}
