import XCTest
@testable import WorkStationKit

final class AppInstallerTests: XCTestCase {
    func testInstallsAppIntoUserApplicationsAndReplacesOldVersion() throws {
        let home = try temporaryDirectory()
        let paths = AppPaths(home: home, product: .workStation)
        let downloads = try temporaryDirectory()
        let source = try makeApp(in: downloads, version: "2.0.0")
        let old = try makeApp(in: home.appendingPathComponent("Applications"), version: "1.9.0")
        try Data("old".utf8).write(to: old.appendingPathComponent("Contents/stale"))
        let installer = AppInstaller(paths: paths)

        try installer.install(from: source)

        XCTAssertEqual(installer.installedVersion, "2.0.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.installedApp.appendingPathComponent("Contents/stale").path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: paths.installedBinary.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Applications").path)
        XCTAssertEqual(leftovers, ["WorkStation.app"], "временных .new и .old не остаётся")
    }

    func testRefusesSomethingThatIsNotAnApp() throws {
        let paths = AppPaths(home: try temporaryDirectory(), product: .workStation)

        XCTAssertThrowsError(try AppInstaller(paths: paths).install(from: try temporaryDirectory()))
    }

    private func makeApp(in folder: URL, version: String) throws -> URL {
        let app = folder.appendingPathComponent("WorkStation.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let binary = macOS.appendingPathComponent("workstation")
        try Data("#!/bin/sh\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let plist: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleExecutable": "workstation", "CFBundleIdentifier": "local.workstation"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }
}
