import XCTest
@testable import WorkStationKit

final class MailSettingsTests: XCTestCase {
    func testMessageLinkKeepsExchangePortAndEncodesItemIdOnce() throws {
        let server = try parseMailUrl("https://mail.example:8443/owa/#path=/mail/inbox")
        let settings = MailSettings(serverUrl: server, login: "CORP\\me")
        let link = try XCTUnwrap(settings.messageLink(itemId: "AAMk+/A=="))
        let url = try XCTUnwrap(link.url(for: settings))
        XCTAssertEqual(url.absoluteString, "https://mail.example:8443/owa/?ItemID=AAMk%2B%2FA%3D%3D&exvsurl=1&viewmodel=ReadMessageItem")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "AAMk+/A==")
    }

    func testMessageLinkRequiresOriginalAccountServerAndPort() throws {
        let settings = MailSettings(serverUrl: try parseMailUrl("https://mail.example/"), login: "me")
        let link = try XCTUnwrap(settings.messageLink(itemId: "AAMk"))
        XCTAssertNil(link.url(for: MailSettings(serverUrl: settings.serverUrl, login: "other")))
        XCTAssertNil(link.url(for: MailSettings(serverUrl: try parseMailUrl("https://other.example/"), login: "me")))
        XCTAssertNil(link.url(for: MailSettings(serverUrl: try parseMailUrl("https://mail.example:8443/"), login: "me")))
    }

    func testMessageLinkRejectsInvalidIdsAndUnsafeServerUrls() throws {
        let settings = MailSettings(serverUrl: try parseMailUrl("https://mail.example/"), login: "me")
        for id in ["", " ", "ABC\n", "ABC&next=other", "ABC#fragment", "https://other.example", "ABC%2F", "A=B"] {
            XCTAssertNil(settings.messageLink(itemId: id))
        }
        for server in ["http://mail.example/", "https://user:pass@mail.example/", "https://mail.example/?next=other",
                       "https://mail.example/#fragment", "file:///tmp/mail"] {
            let url = try XCTUnwrap(URL(string: server))
            XCTAssertNil(MailSettings(serverUrl: url, login: "me").messageLink(itemId: "AAMk"))
        }
    }

    func testTakesServerFromOwaLink() throws {
        let server = try parseMailUrl("https://mail.example.com/owa/#path=/mail/inbox")

        XCTAssertEqual(server.absoluteString, "https://mail.example.com/")
        XCTAssertEqual(MailSettings(serverUrl: server, login: "me").ewsUrl.absoluteString, "https://mail.example.com/EWS/Exchange.asmx")
    }

    func testRefusesHttpBecausePasswordWouldGoInPlainText() {
        XCTAssertThrowsError(try parseMailUrl("http://mail.example/owa/")) { error in
            XCTAssertEqual(error as? MailConfigError, .insecureMailUrl("http://mail.example/owa/"))
        }
    }

    func testRefusesTextThatIsNotLink() {
        XCTAssertThrowsError(try parseMailUrl("почта")) { error in
            XCTAssertEqual(error as? MailConfigError, .invalidMailUrl("почта"))
        }
    }

    func testRefusesLoginThatBasicAuthCannotCarry() {
        XCTAssertEqual(try parseMailLogin("  CORP\\me "), "CORP\\me")
        XCTAssertThrowsError(try parseMailLogin(" "))
        XCTAssertThrowsError(try parseMailLogin("me:you"))
    }

    func testSavesAndLoadsSettings() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        let settings = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me@example")
        XCTAssertNil(try loadMailSettings(paths: paths))

        try saveMailSettings(settings, paths: paths)

        XCTAssertEqual(try loadMailSettings(paths: paths), settings)
    }

    func testRefusesHandEditedHttpSettings() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
        try Data(#"{"serverUrl": "http://mail.example/", "login": "me"}"#.utf8).write(to: paths.mailConfigFile)

        XCTAssertThrowsError(try loadMailSettings(paths: paths)) { error in
            XCTAssertEqual(error as? MailConfigError, .insecureMailUrl("http://mail.example/"))
        }
    }

    func testAddsDefaultDomainOnlyToBareLogin() {
        XCTAssertEqual(mailLoginWithDomain("ivanov", defaultDomain: "CORP"), "CORP\\ivanov")
        XCTAssertEqual(mailLoginWithDomain("OTHER\\ivanov", defaultDomain: "CORP"), "OTHER\\ivanov")
        XCTAssertEqual(mailLoginWithDomain("ivanov@corp.local", defaultDomain: "CORP"), "ivanov@corp.local")
    }

    func testRemovingSettingsForgetsPendingSetup() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        try saveMailSettings(MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me"), paths: paths)
        try markMailSetupNeeded(paths: paths)
        XCTAssertTrue(isMailSetupNeeded(paths: paths))

        try removeMailSettings(paths: paths)

        XCTAssertNil(try loadMailSettings(paths: paths))
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
    }
}
