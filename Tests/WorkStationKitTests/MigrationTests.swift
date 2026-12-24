import XCTest
@testable import WorkStationKit

final class MigrationTests: XCTestCase {
    private var home: URL!
    private var legacy: AppPaths!
    private var paths: AppPaths!
    private let legacyJira = MemoryTokenStore()
    private let legacyMail = MemoryTokenStore()
    private let jira = MemoryTokenStore()
    private let mail = MemoryTokenStore()
    private let board = BoardSettings(baseUrl: URL(string: "https://jira.example.com/")!, boardId: 42, quickFilterIds: [7])
    private let mailSettings = MailSettings(serverUrl: URL(string: "https://mail.example.com/")!, login: "CORP\\ivanov")

    override func setUpWithError() throws {
        home = try temporaryDirectory()
        legacy = AppPaths(home: home, product: .previous)
        paths = AppPaths(home: home, product: .workStation)
    }

    private var secrets: SecretStores {
        SecretStores(legacyJira: legacyJira, legacyMail: legacyMail, jira: jira, mail: mail)
    }

    func testFindsLegacyInstallOnlyWhenItExists() throws {
        XCTAssertNil(findLegacyInstall(home: home, product: .previous))

        try saveBoardSettings(board, paths: legacy)

        XCTAssertEqual(findLegacyInstall(home: home, product: .previous)?.supportDirectory, legacy.supportDirectory)
    }

    func testMovesSettingsSecretsAndBuildsCompanyProfile() throws {
        try saveBoardSettings(board, paths: legacy)
        try saveMailSettings(mailSettings, paths: legacy)
        try toggleBoardHidden(paths: legacy)
        try legacyJira.save("pat", account: tokenAccount(board))
        try legacyMail.save("password", account: legacyMailPasswordAccount(mailSettings))

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertEqual(try loadBoardSettings(paths: paths), board)
        XCTAssertEqual(try loadMailSettings(paths: paths), mailSettings)
        XCTAssertTrue(isBoardHidden(paths: paths))
        XCTAssertEqual(try jira.load(account: tokenAccount(board)), "pat")
        XCTAssertEqual(try mail.load(account: mailPasswordAccount(mailSettings)), "password", "пароль — уже под «сервер|логин»")
        XCTAssertTrue(report.movedBoard && report.movedMail && report.movedToken && report.movedPassword)
        let profile = loadCompanyProfile(paths: paths)
        XCTAssertEqual(profile.mail.serverUrl, mailSettings.serverUrl)
        XCTAssertEqual(profile.mail.loginDomain, "CORP")
        XCTAssertEqual(profile.jira.baseUrl, board.baseUrl)
    }

    func testMovesTokenSavedWithoutPort() throws {
        let onPort = BoardSettings(baseUrl: URL(string: "https://jira.example.com:8443/")!, boardId: 42, quickFilterIds: [])
        try saveBoardSettings(onPort, paths: legacy)
        try legacyJira.save("pat", account: "jira.example.com")

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertTrue(report.movedToken)
        XCTAssertEqual(try jira.load(account: "jira.example.com:8443"), "pat")
    }

    func testDoesNotOverwriteWhatIsAlreadyConfigured() throws {
        let mine = BoardSettings(baseUrl: URL(string: "https://acme.atlassian.net/")!, boardId: 1, quickFilterIds: [], deployment: .cloud, email: "me@acme.com")
        try saveBoardSettings(mine, paths: paths)
        try saveBoardSettings(board, paths: legacy)
        try legacyJira.save("pat", account: tokenAccount(board))

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertEqual(try loadBoardSettings(paths: paths), mine)
        XCTAssertFalse(report.movedBoard)
        XCTAssertNil(try jira.load(account: tokenAccount(board)))
    }

    func testRefusedKeychainMeansEnterAgainNotFailure() throws {
        try saveBoardSettings(board, paths: legacy)
        try saveMailSettings(mailSettings, paths: legacy)
        let refusing = FailingTokenStore(status: errSecAuthFailed)

        let report = migrateSettings(
            from: legacy, to: paths,
            secrets: SecretStores(legacyJira: refusing, legacyMail: refusing, jira: jira, mail: mail)
        )

        XCTAssertTrue(report.movedBoard && report.movedMail)
        XCTAssertFalse(report.movedToken || report.movedPassword)
        XCTAssertEqual(report.problems.count, 2)
        XCTAssertTrue(isMailSetupNeeded(paths: paths), "без пароля почта ждёт входа, а не пробует пустой")
    }

    func testUnreadableLegacyConfigKeepsLegacyInstall() throws {
        try FileManager.default.createDirectory(at: legacy.supportDirectory, withIntermediateDirectories: true)
        try Data(#"{"baseUrl": "http://jira.example.com/", "boardId": 1}"#.utf8).write(to: legacy.configFile)

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertFalse(report.isSettingsComplete, "его настройки не перенеслись — удалять прежнюю версию нельзя")
        XCTAssertEqual(report.problems.count, 1)
    }

    func testCompleteMigrationAllowsRemovingLegacyEvenWithoutSecrets() throws {
        try saveBoardSettings(board, paths: legacy)

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertTrue(report.isSettingsComplete)
        XCTAssertFalse(report.movedToken, "токен введут заново — адрес доски уже перенесён")
    }

    func testBlockedMailStaysBlocked() throws {
        try saveMailSettings(mailSettings, paths: legacy)
        try markMailSetupNeeded(paths: legacy)
        try legacyMail.save("old", account: mailPasswordAccount(mailSettings))

        let report = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertFalse(report.movedPassword, "пароль, который почта отклонила, не переносим")
        XCTAssertTrue(isMailSetupNeeded(paths: paths))
    }

    func testKeepsImportedProfile() throws {
        try saveBoardSettings(board, paths: legacy)
        let imported = CompanyProfile(name: "Example", accentColor: Rgb(hex: 0xF14635), jira: .init(baseUrl: nil),
                                      mail: CompanyProfile.neutral.mail, texts: CompanyProfile.neutral.texts)
        try saveCompanyProfile(imported, paths: legacy)

        _ = migrateSettings(from: legacy, to: paths, secrets: secrets)

        XCTAssertEqual(loadCompanyProfile(paths: paths).name, "Example")
    }

    func testRemembersClaudeHooksOfLegacyInstall() throws {
        try saveBoardSettings(board, paths: legacy)
        try FileManager.default.createDirectory(at: legacy.claudeSettingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings = installingClaudeIntegration(into: [:], binary: legacy.installedBinary, replaceStatusLine: false).settings
        try JSONSerialization.data(withJSONObject: settings).write(to: legacy.claudeSettingsFile)

        XCTAssertTrue(migrateSettings(from: legacy, to: paths, secrets: secrets).hadClaudeHooks)
    }
}
