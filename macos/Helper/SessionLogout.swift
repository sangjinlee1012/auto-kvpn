// A bounded logout of the helper's own KAIST session after its transport and routes are closed.
import Foundation
import Security

/// One logout request of the helper's session cookie to KAIST, trusting only the installed system roots.
final class SessionLogout: NSObject, URLSessionDataDelegate {
    static let endpoint = URL(string: "https://kvpn.kaist.ac.kr/dana-na/auth/logout.cgi")!
    private let completion: (LogoutResult) -> Void
    private let anchors: [SecCertificate]
    private var session: URLSession?
    private var finished = false

    init(anchors: [SecCertificate], completion: @escaping (LogoutResult) -> Void) {
        self.anchors = anchors
        self.completion = completion
    }

    /// Neither the destination nor trust roots can be supplied by a local client.
    static func start(cookie: String, completion: @escaping (LogoutResult) -> Void) {
        guard validCookie(cookie),
              let pem = try? String(contentsOfFile: helperRoot + "/ca.pem", encoding: .utf8) else {
            completion(LogoutResult(.failed))
            return
        }
        let anchors = pem.components(separatedBy: "-----BEGIN CERTIFICATE-----").dropFirst().compactMap { block -> SecCertificate? in
            guard let body = block.components(separatedBy: "-----END CERTIFICATE-----").first,
                  let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return nil }
            return SecCertificateCreateWithData(nil, data as CFData)
        }
        guard !anchors.isEmpty else { completion(LogoutResult(.failed)); return }
        let logout = SessionLogout(anchors: anchors, completion: completion)
        logout.start(cookie: cookie)
    }

    func start(cookie: String, configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        var request = URLRequest(url: Self.endpoint)
        request.setValue("DSID=" + cookie, forHTTPHeaderField: "Cookie")
        request.setValue("close", forHTTPHeaderField: "Connection")
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        session.dataTask(with: request).resume()
    }

    /// Header acceptance is sufficient. Do not download, retain or log gateway HTML.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(.cancel)
        guard let code = (response as? HTTPURLResponse)?.statusCode else {
            finish(.rejected)
            return
        }
        finish((200..<300).contains(code) ? .succeeded : .rejected, code: .http(code))
    }

    /// Logout commonly redirects to sign-in. Never follow a redirect with the session cookie.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
        let target = request.url
        let sameOrigin = target?.scheme == "https" && target?.host == Self.endpoint.host
            && (target?.port ?? 443) == 443
        finish(sameOrigin ? .succeeded : .rejected, code: .http(response.statusCode))
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            finish(.rejected)
            return
        }
        guard let trust = challenge.protectionSpace.serverTrust,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, Self.endpoint.host! as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, anchors as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            finish(.certificateRejected)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let outcome: LogoutOutcome
        let code = (error as? URLError)?.code
        switch code {
        case .timedOut: outcome = .timedOut
        case .cannotFindHost, .dnsLookupFailed: outcome = .dnsFailed
        case .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost,
             .secureConnectionFailed: outcome = .connectionFailed
        case .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: outcome = .certificateRejected
        default: outcome = .failed
        }
        finish(outcome, code: code.map { .url($0.rawValue) })
    }

    private func finish(_ outcome: LogoutOutcome, code: LogoutResult.Code? = nil) {
        guard !finished else { return }
        finished = true
        session?.invalidateAndCancel()
        session = nil
        completion(LogoutResult(outcome, code: code))
    }
}
