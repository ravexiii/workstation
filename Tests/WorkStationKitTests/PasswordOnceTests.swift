import XCTest
@testable import WorkStationKit

final class PasswordOnceTests: XCTestCase {
    private var password = PasswordOnce(login: "CORP\\me", password: "secret", host: "mail.example")
    private let task = URLSession.stubbed().dataTask(with: URL(string: "https://mail.example/EWS/Exchange.asmx")!)

    func testGivesPasswordForWindowsLogin() {
        let (disposition, credential) = answer(NSURLAuthenticationMethodNTLM, previousFailures: 0)

        XCTAssertEqual(disposition, .useCredential)
        XCTAssertEqual(credential?.user, "CORP\\me")
        XCTAssertEqual(credential?.password, "secret")
        XCTAssertFalse(password.wasRejected)
        XCTAssertTrue(password.didSendPassword)
    }

    func testKeepsPasswordFromBasicLoginOutsideCompanyNetwork() {
        let (disposition, credential) = answer(NSURLAuthenticationMethodHTTPBasic, previousFailures: 0)

        XCTAssertEqual(disposition, .rejectProtectionSpace)
        XCTAssertNil(credential)
        XCTAssertFalse(password.didSendPassword)
        XCTAssertFalse(password.wasRejected)
    }

    func testNeverGivesPasswordTwiceEvenIfServerAsksAfresh() {
        _ = answer(NSURLAuthenticationMethodNTLM, previousFailures: 0)

        let (disposition, credential) = answer(NSURLAuthenticationMethodNTLM, previousFailures: 0)

        XCTAssertEqual(disposition, .cancelAuthenticationChallenge)
        XCTAssertNil(credential)
        XCTAssertTrue(password.wasRejected)
    }

    func testKeepsPasswordFromProxyAndOtherHosts() {
        let proxy = URLProtectionSpace(proxyHost: "proxy.example", port: 8080, type: NSURLProtectionSpaceHTTPSProxy,
                                       realm: nil, authenticationMethod: NSURLAuthenticationMethodNTLM)
        let otherHost = URLProtectionSpace(host: "evil.example", port: 443, protocol: NSURLProtectionSpaceHTTPS,
                                           realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic)

        for space in [proxy, otherHost] {
            let (disposition, credential) = answer(space, previousFailures: 0)

            XCTAssertEqual(disposition, .performDefaultHandling, space.host)
            XCTAssertNil(credential, space.host)
        }
        XCTAssertFalse(password.didSendPassword)
    }

    func testDoesNotRepeatPasswordServerAskedForAgain() {
        _ = answer(NSURLAuthenticationMethodNTLM, previousFailures: 0)

        let (disposition, credential) = answer(NSURLAuthenticationMethodNTLM, previousFailures: 1)

        XCTAssertEqual(disposition, .cancelAuthenticationChallenge)
        XCTAssertNil(credential)
        XCTAssertTrue(password.wasRejected)
    }

    func testSkipsKerberosSoServerOffersNtlm() {
        let (disposition, credential) = answer(NSURLAuthenticationMethodNegotiate, previousFailures: 0)

        XCTAssertEqual(disposition, .rejectProtectionSpace)
        XCTAssertNil(credential)
    }

    func testLeavesCertificateCheckToSystem() {
        let (disposition, credential) = answer(NSURLAuthenticationMethodServerTrust, previousFailures: 0)

        XCTAssertEqual(disposition, .performDefaultHandling)
        XCTAssertNil(credential)
    }

    func testDoesNotFollowRedirects() {
        var followed: URLRequest? = URLRequest(url: URL(string: "https://example.org/")!)
        let redirect = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!

        password.urlSession(URLSession.stubbed(), task: task, willPerformHTTPRedirection: redirect,
                            newRequest: URLRequest(url: URL(string: "https://evil.example/")!)) { followed = $0 }

        XCTAssertNil(followed)
    }

    private func answer(_ method: String, previousFailures: Int) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = URLProtectionSpace(host: "mail.example", port: 443, protocol: NSURLProtectionSpaceHTTPS,
                                       realm: nil, authenticationMethod: method)
        return answer(space, previousFailures: previousFailures)
    }

    private func answer(_ space: URLProtectionSpace, previousFailures: Int) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil,
                                                   previousFailureCount: previousFailures, failureResponse: nil,
                                                   error: nil, sender: IgnoringChallengeSender())
        var result: (URLSession.AuthChallengeDisposition, URLCredential?) = (.performDefaultHandling, nil)
        password.urlSession(URLSession.stubbed(), task: task, didReceive: challenge) { result = ($0, $1) }
        return result
    }
}

/** URLAuthenticationChallenge требует отправителя; ответ в тестах читается из completionHandler. */
private final class IgnoringChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}
