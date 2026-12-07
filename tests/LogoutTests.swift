// Logout HTTP outcomes with a private URLProtocol. No gateway or real session is accessed.
import Foundation
import Testing
@testable import KVPNCore

private final class LogoutHTTP: URLProtocol {
    static var status = 200
    static var failure: URLError?
    static var redirect: URL?
    static var requests = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests += 1
        #expect(request.url == SessionLogout.endpoint)
        #expect(request.value(forHTTPHeaderField: "Cookie") == "DSID=synthetic-cookie")
        if let error = Self.failure { client?.urlProtocol(self, didFailWithError: error); return }
        let response = HTTPURLResponse(url: SessionLogout.endpoint, statusCode: Self.status,
                                       httpVersion: "HTTP/1.1", headerFields: [:])!
        if let target = Self.redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct LogoutTests {
    /// Checks RNW-3.
    @Test func logoutRecordsHTTPAndNetworkOutcomesWithoutRetrying() async {
        for (code, error, expected): (Int, URLError?, LogoutOutcome) in [
            (200, nil, .succeeded), (403, nil, .rejected), (500, nil, .rejected),
            (0, URLError(.timedOut), .timedOut), (0, URLError(.serverCertificateUntrusted), .certificateRejected),
            (0, URLError(.secureConnectionFailed), .connectionFailed),
            (0, URLError(.cannotFindHost), .dnsFailed), (0, URLError(.dnsLookupFailed), .dnsFailed),
            (0, URLError(.notConnectedToInternet), .connectionFailed), (0, URLError(.networkConnectionLost), .connectionFailed)
        ] {
            LogoutHTTP.status = code
            LogoutHTTP.failure = error
            LogoutHTTP.redirect = nil
            LogoutHTTP.requests = 0
            let result: LogoutResult = await withCheckedContinuation { continuation in
                let config = URLSessionConfiguration.ephemeral
                config.protocolClasses = [LogoutHTTP.self]
                let logout = SessionLogout(anchors: [], completion: { continuation.resume(returning: $0) })
                logout.start(cookie: "synthetic-cookie", configuration: config)
            }
            let detail: LogoutResult.Code = error.map { .url($0.errorCode) } ?? .http(code)
            #expect(result == LogoutResult(expected, code: detail))
            #expect(LogoutHTTP.requests == 1)
        }
    }

    @Test func logoutDoesNotFollowRedirectsOrSendTheCookieToAnotherOrigin() async {
        for (target, expected): (String, LogoutOutcome) in [
            ("https://kvpn.kaist.ac.kr/dana-na/auth/url_default/welcome.cgi", .succeeded),
            ("https://other.invalid/", .rejected), ("http://kvpn.kaist.ac.kr/", .rejected)
        ] {
            LogoutHTTP.status = 302
            LogoutHTTP.failure = nil
            LogoutHTTP.redirect = URL(string: target)!
            LogoutHTTP.requests = 0
            let result: LogoutResult = await withCheckedContinuation { continuation in
                let config = URLSessionConfiguration.ephemeral
                config.protocolClasses = [LogoutHTTP.self]
                let logout = SessionLogout(anchors: [], completion: { continuation.resume(returning: $0) })
                logout.start(cookie: "synthetic-cookie", configuration: config)
            }
            #expect(result == LogoutResult(expected, code: .http(302)))
            #expect(LogoutHTTP.requests == 1)
        }
    }
}
