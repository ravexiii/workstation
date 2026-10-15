import XCTest
@testable import WorkStationKit

final class IslandSettingsTests: XCTestCase {
    private var paths: AppPaths!

    override func setUpWithError() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("island-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = AppPaths(home: home, product: .workStation)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: paths.home)
    }

    func testShownAtNotchByDefault() {
        XCTAssertEqual(loadIslandSettings(paths: paths), .standard)
        XCTAssertTrue(IslandSettings.standard.isEnabled)
        XCTAssertEqual(IslandSettings.standard.display, .notch)
    }

    func testSavesAndLoadsChoice() throws {
        let settings = IslandSettings(isEnabled: false, display: .pointer)

        try saveIslandSettings(settings, paths: paths)

        XCTAssertEqual(loadIslandSettings(paths: paths), settings)
        let permissions = try FileManager.default.attributesOfItem(atPath: paths.islandSettingsFile.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testBrokenOrHandEditedFileFallsBackToDefaults() throws {
        try ensurePrivateDirectory(paths.supportDirectory)
        try Data("not json".utf8).write(to: paths.islandSettingsFile)
        XCTAssertEqual(loadIslandSettings(paths: paths), .standard)

        try Data(#"{"isEnabled": false, "display": "projector"}"#.utf8).write(to: paths.islandSettingsFile)
        XCTAssertEqual(loadIslandSettings(paths: paths), IslandSettings(isEnabled: false, display: .notch))
    }

    func testOpensForEveryAlertByDefaultAndRemembersChoice() throws {
        XCTAssertEqual(IslandSettings.standard.alerts, Set(IslandAlertKind.allCases))

        let quiet = IslandSettings.standard.with(alert: .newMail, isOn: false)
        try saveIslandSettings(quiet, paths: paths)

        XCTAssertEqual(loadIslandSettings(paths: paths).alerts, [.permission, .finished])
        XCTAssertEqual(quiet.with(alert: .newMail, isOn: true), .standard)
    }

    func testYieldsNotchToOtherAppsByDefaultAndCanBeTurnedOff() throws {
        XCTAssertTrue(IslandSettings.standard.yieldsNotch)

        try saveIslandSettings(IslandSettings.standard.with(yieldsNotch: false), paths: paths)

        XCTAssertFalse(loadIslandSettings(paths: paths).yieldsNotch)
        XCTAssertEqual(loadIslandSettings(paths: paths).with(yieldsNotch: true), .standard)
        // Файл прежней версии — без этой настройки
        try Data(#"{"isEnabled": true, "display": "notch"}"#.utf8).write(to: paths.islandSettingsFile)
        XCTAssertTrue(loadIslandSettings(paths: paths).yieldsNotch)
    }

    func testAnswersPermissionsFromIslandByDefaultAndCanBeTurnedOff() throws {
        XCTAssertTrue(IslandSettings.standard.answersPermissions)

        try saveIslandSettings(IslandSettings.standard.with(answersPermissions: false), paths: paths)

        XCTAssertFalse(loadIslandSettings(paths: paths).answersPermissions)
        XCTAssertEqual(loadIslandSettings(paths: paths).alerts, IslandSettings.standard.alerts)
    }

    func testUnknownAlertKindsInFileAreIgnored() throws {
        try ensurePrivateDirectory(paths.supportDirectory)
        try Data(#"{"alerts": ["finished", "fireworks"]}"#.utf8).write(to: paths.islandSettingsFile)

        XCTAssertEqual(loadIslandSettings(paths: paths).alerts, [.finished])
    }
}
