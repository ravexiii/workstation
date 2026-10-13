import XCTest
@testable import WorkStationKit

final class CommandLinkTests: XCTestCase {
    private var paths: AppPaths!
    private var systemBin: URL!

    override func setUpWithError() throws {
        paths = AppPaths(home: try temporaryDirectory())
        systemBin = try temporaryDirectory()
    }

    func testUsesWritableSystemBinThatIsInPath() throws {
        let link = CommandLink(paths: paths, environment: ["PATH": "/usr/bin:\(systemBin.path)", "SHELL": "/bin/zsh"], systemBin: systemBin)

        let result = try link.install()

        let command = systemBin.appendingPathComponent("workstation")
        XCTAssertEqual(result, .ready(command))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: command.path), paths.installedBinary.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.home.appendingPathComponent(".zprofile").path))
    }

    func testFallsBackToUserBinAndAddsItToZshPathOnce() throws {
        let profile = paths.home.appendingPathComponent(".zprofile")
        try Data("eval \"$(/opt/homebrew/bin/brew shellenv)\"\n".utf8).write(to: profile)
        let link = CommandLink(paths: paths, environment: ["PATH": "/usr/bin", "SHELL": "/bin/zsh"], systemBin: URL(fileURLWithPath: "/nonexistent"))

        let first = try link.install()
        let second = try link.install()

        let command = paths.home.appendingPathComponent(".local/bin/workstation")
        XCTAssertEqual(first, .readyInNewTerminal(command, profile: profile))
        XCTAssertEqual(second, first)
        XCTAssertEqual(try String(contentsOf: profile, encoding: .utf8), """
            eval "$(/opt/homebrew/bin/brew shellenv)"

            # workstation: команда workstation в Терминале
            export PATH="$HOME/.local/bin:$PATH"

            """)
    }

    func testUninstallRestoresProfileAndRemovesOnlyOwnLink() throws {
        let profile = paths.home.appendingPathComponent(".zprofile")
        let original = "export EDITOR=vim\n"
        try Data(original.utf8).write(to: profile)
        let link = CommandLink(paths: paths, environment: ["PATH": "/usr/bin", "SHELL": "/bin/zsh"], systemBin: systemBin)
        _ = try link.install()
        let foreign = systemBin.appendingPathComponent("workstation")
        try Data("#!/bin/sh\n".utf8).write(to: foreign)

        link.uninstall()

        XCTAssertEqual(try String(contentsOf: profile, encoding: .utf8), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.home.appendingPathComponent(".local/bin/workstation").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
    }

    func testLeavesForeignFileAndUnknownShellAlone() throws {
        try Data("#!/bin/sh\n".utf8).write(to: systemBin.appendingPathComponent("workstation"))
        let taken = CommandLink(paths: paths, environment: ["PATH": systemBin.path], systemBin: systemBin)
        let fish = CommandLink(paths: paths, environment: ["PATH": "/usr/bin", "SHELL": "/opt/homebrew/bin/fish"], systemBin: systemBin)

        XCTAssertEqual(try taken.install(), .unavailable)
        XCTAssertEqual(try fish.install(), .unavailable)
    }

    func testRemovesPathLinesAddedToEmptyProfile() {
        XCTAssertEqual(removingPathLines(from: "\n# workstation: команда workstation в Терминале\nexport PATH=\"$HOME/.local/bin:$PATH\"\n"), "")
    }
}
