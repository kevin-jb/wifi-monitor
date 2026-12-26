import CryptoKit
import Foundation
import WifiCore

struct UntrustedCertificate: LocalizedError, Equatable {
    var fingerprint: String
    /// True when a different certificate was trusted before.
    var changed: Bool

    var errorDescription: String? {
        changed ? "The console's certificate has changed since you trusted it."
                : "The console uses its own certificate, which this Mac doesn't know yet."
    }
}

/// HTTPS GET requests to the UniFi console or Ubiquiti's cloud, and nothing else.
///
/// Consoles normally have a self-signed certificate. Rather than turning checks
/// off, the user approves its fingerprint once and only that certificate is
/// accepted afterwards.
final class ConsoleTransport: NSObject, ReadOnlyTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let trusted: String?
    private let isCloud: Bool
    private let lock = NSLock()
    private var rejected: String?
    private var session: URLSession!

    /// For Ubiquiti's cloud, whose certificate must pass the normal checks. Nobody is asked to approve another.
    static func cloud() -> ConsoleTransport { ConsoleTransport(trustedFingerprint: nil, isCloud: true) }

    init(trustedFingerprint: String?, isCloud: Bool = false) {
        trusted = trustedFingerprint
        self.isCloud = isCloud
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        // The cloud gives the console 25 seconds to answer.
        configuration.timeoutIntervalForRequest = isCloud ? 30 : 10
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// The session keeps its delegate alive until this is called.
    func close() { session.finishTasksAndInvalidate() }

    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw UniFiError.unexpectedResponse }
            return (http.statusCode, data)
        } catch {
            if let fingerprint = lock.withLock({ rejected }) {
                throw UntrustedCertificate(fingerprint: fingerprint, changed: trusted != nil)
            }
            throw error
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard !isCloud, challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            return completionHandler(.performDefaultHandling, nil)
        }
        if trusted == nil, SecTrustEvaluateWithError(trust, nil) { return completionHandler(.performDefaultHandling, nil) }
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined(separator: ":")
        if fingerprint == trusted { return completionHandler(.useCredential, URLCredential(trust: trust)) }
        lock.withLock { rejected = fingerprint }
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    /// Following a redirect would send the API key to another address.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
