import XCTest
@testable import WorkStationKit

final class MailLoginTests: XCTestCase {
    private let old = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "CORP\\old")
    private let new = MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "CORP\\new")
    private let passwords = MemoryTokenStore()
    private var paths: AppPaths!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        try saveMailSettings(old, paths: paths)
        try passwords.save("old-secret", account: mailPasswordAccount(old))
        try markMailSetupNeeded(paths: paths)
    }

    func testSavesLoginClearsBlockAndForgetsOldPassword() throws {
        try saveMailLogin(new, previous: old, paths: paths, passwords: passwords) {
            try passwords.save("new-secret", account: mailPasswordAccount(new))
        }

        XCTAssertEqual(try loadMailSettings(paths: paths), new)
        XCTAssertFalse(isMailSetupNeeded(paths: paths))
        XCTAssertNil(try passwords.load(account: mailPasswordAccount(old)))
        XCTAssertEqual(try passwords.load(account: mailPasswordAccount(new)), "new-secret")
    }

    func testPasswordBelongsToServerAndLogin() {
        let otherServer = MailSettings(serverUrl: URL(string: "https://MAIL.other:8443/owa/")!, login: "CORP\\old")

        XCTAssertEqual(mailPasswordAccount(old), "mail.example|CORP\\old")
        XCTAssertEqual(mailPasswordAccount(otherServer), "mail.other:8443|CORP\\old")
    }

    func testKeepsEverythingIfPasswordWasNotSaved() {
        XCTAssertThrowsError(try saveMailLogin(new, previous: old, paths: paths, passwords: passwords) {
            throw TokenStoreError.keychain(errSecAuthFailed)
        })

        XCTAssertEqual(try loadMailSettings(paths: paths), old)
        XCTAssertTrue(isMailSetupNeeded(paths: paths))
        XCTAssertEqual(try passwords.load(account: mailPasswordAccount(old)), "old-secret")
    }

    func testAddsCompanyDomainOnlyWhenKnownAndMissing() {
        XCTAssertEqual(mailLoginWithDomain("me", defaultDomain: "CORP"), "CORP\\me")
        XCTAssertEqual(mailLoginWithDomain("OTHER\\me", defaultDomain: "CORP"), "OTHER\\me")
        XCTAssertEqual(mailLoginWithDomain("me@corp.local", defaultDomain: "CORP"), "me@corp.local")
        XCTAssertEqual(mailLoginWithDomain("me", defaultDomain: nil), "me")
    }
}
