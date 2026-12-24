import XCTest
@testable import WorkStationKit

final class CompanyProfileTests: XCTestCase {
    private let example = """
        {
          "format": "workstation.profile", "version": 1,
          "name": "Example", "accentColor": "#F14635",
          "jira": {"baseUrl": "https://Jira.Example.com/secure/"},
          "mail": {"serverUrl": "https://mail.example.com/owa/", "loginDomain": "CORP",
                   "exclude": {"subjectPrefixes": ["[JIRA]", "[CI]"], "senderNameContains": ["(Jira)"]}},
          "texts": {"networkHint": "офис или VPN", "boardTitle": "Задачи команды"}
        }
        """

    func testParsesProfileAndNormalizesServers() throws {
        let profile = try parseCompanyProfile(Data(example.utf8))

        XCTAssertEqual(profile.name, "Example")
        XCTAssertEqual(profile.accentColor, Rgb(hex: 0xF14635))
        XCTAssertEqual(profile.jira.baseUrl?.absoluteString, "https://jira.example.com/")
        XCTAssertEqual(profile.mail.serverUrl?.absoluteString, "https://mail.example.com/")
        XCTAssertEqual(profile.mail.loginDomain, "CORP")
        XCTAssertEqual(profile.mail.exclude.subjectPrefixes, ["[JIRA]", "[CI]"])
        XCTAssertEqual(profile.texts.networkHint, "офис или VPN")
        XCTAssertEqual(profile.texts.passwordHint, CompanyProfile.neutral.texts.passwordHint, "чего нет в файле — по умолчанию")
        XCTAssertEqual(profile.hosts, ["jira.example.com", "mail.example.com"])
    }

    func testShowsServerPortWherePasswordGoes() throws {
        let profile = try parseCompanyProfile(Data(#"{"format": "workstation.profile", "version": 1, "mail": {"serverUrl": "https://mail.example.com:8443/"}}"#.utf8))

        XCTAssertEqual(profile.mailServerName, "mail.example.com:8443")
        XCTAssertEqual(profile.hosts, ["mail.example.com:8443"])
    }

    func testExportedProfileReadsBackTheSame() throws {
        let profile = try parseCompanyProfile(Data(example.utf8))

        XCTAssertEqual(try parseCompanyProfile(encodeCompanyProfile(profile)), profile)
    }

    func testRejectsUnsafeProfiles() {
        let cases: [(String, ProfileError)] = [
            (#"{"format": "other", "version": 1}"#, .notProfile),
            (#"{"format": "workstation.profile", "version": 2}"#, .unsupportedVersion(2)),
            (profile(mail: #"{"serverUrl": "http://mail.example.com/"}"#), .invalid(field: "mail.serverUrl", reason: "нужен адрес https://…")),
            (profile(mail: #"{"serverUrl": "https://user:pass@mail.example.com/"}"#),
             .invalid(field: "mail.serverUrl", reason: "в адресе не должно быть логина, пароля и параметров")),
            (profile(mail: #"{"loginDomain": "CORP\\x"}"#), .invalid(field: "mail.loginDomain", reason: "только латиница, цифры, точка, дефис")),
            (#"{"format": "workstation.profile", "version": 1, "name": "Acme‮emca"}"#,
             .invalid(field: "name", reason: "служебные символы недопустимы")),
            (#"{"format": "workstation.profile", "version": 1, "accentColor": "red"}"#,
             .invalid(field: "accentColor", reason: "нужен цвет вида #F14635")),
        ]
        for (json, expected) in cases {
            XCTAssertThrowsError(try parseCompanyProfile(Data(json.utf8)), json) { error in
                XCTAssertEqual(error as? ProfileError, expected, json)
            }
        }
        XCTAssertThrowsError(try parseCompanyProfile(Data(repeating: 32, count: 70 * 1024))) { error in
            XCTAssertEqual(error as? ProfileError, .tooLarge)
        }
        let manyRules = (0...20).map { "\"r\($0)\"" }.joined(separator: ",")
        XCTAssertThrowsError(try parseCompanyProfile(Data(profile(mail: #"{"exclude": {"subjectPrefixes": [\#(manyRules)], "senderNameContains": []}}"#).utf8)))
    }

    func testMissingOrBrokenProfileFileIsNeutral() throws {
        let paths = AppPaths(home: try temporaryDirectory())
        XCTAssertEqual(loadCompanyProfile(paths: paths), .neutral)

        try saveCompanyProfile(try parseCompanyProfile(Data(example.utf8)), paths: paths)
        XCTAssertEqual(loadCompanyProfile(paths: paths).name, "Example")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: paths.profileFile.path)[.posixPermissions] as? Int, 0o600)

        try Data("not json".utf8).write(to: paths.profileFile)
        XCTAssertEqual(loadCompanyProfile(paths: paths), .neutral)
    }

    func testProfileFromWorkingSettingsHasNoPersonalData() throws {
        let board = BoardSettings(baseUrl: URL(string: "https://jira.example.com/")!, boardId: 42, quickFilterIds: [7])
        let mail = MailSettings(serverUrl: URL(string: "https://mail.example.com/")!, login: "CORP\\ivanov")

        let profile = profileFromSettings(board: board, mail: mail, base: .neutral)
        let exported = String(decoding: try encodeCompanyProfile(profile), as: UTF8.self)

        XCTAssertEqual(profile.mail.loginDomain, "CORP")
        XCTAssertEqual(profile.jira.baseUrl, board.baseUrl)
        XCTAssertFalse(exported.contains("ivanov"))
        XCTAssertFalse(exported.contains("42"))
    }

    func testExportRejectsCredentialsAndParametersAndOmitsPaths() throws {
        let mail = MailSettings(serverUrl: URL(string: "https://user:pass@mail.example.com/")!, login: "me")
        let board = BoardSettings(baseUrl: URL(string: "https://jira.example.com/?key=value")!, boardId: 1, quickFilterIds: [])
        XCTAssertThrowsError(try encodeCompanyProfile(profileFromSettings(board: nil, mail: mail, base: .neutral)))
        XCTAssertThrowsError(try encodeCompanyProfile(profileFromSettings(board: board, mail: nil, base: .neutral)))
        let clean = MailSettings(serverUrl: URL(string: "https://mail.example.com:8443/owa/me")!, login: "me")
        let data = try encodeCompanyProfile(profileFromSettings(board: nil, mail: clean, base: .neutral))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("https://mail.example.com:8443/"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("/owa/me"))
    }

    private func profile(mail: String) -> String {
        #"{"format": "workstation.profile", "version": 1, "mail": \#(mail)}"#
    }
}

/**
 * В репозитории нет ничего о конкретной компании — всё такое живёт в профиле. Список слов — в локальном файле
 * `.company-denylist` в корне репозитория (по слову в строке, в git он не попадает: сам список выдал бы то, что
 * прячет). Нет файла — проверка пропускается.
 */
final class NoCompanyLiteralsTests: XCTestCase {
    func testRepositoryDoesNotMentionCompanySpecifics() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let list = try? String(contentsOf: root.appendingPathComponent(".company-denylist"), encoding: .utf8) else {
            throw XCTSkip("нет .company-denylist — проверять нечего")
        }
        let words = list.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let checked = ["Sources", "Tests", "scripts", "docs"].flatMap { folder in
            (FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL } ?? []).filter { ["swift", "sh", "md"].contains($0.pathExtension) }
        } + ["README.md", "LICENSE", "install.sh", "Package.swift", ".gitignore"].map(root.appendingPathComponent)
        XCTAssertFalse(words.isEmpty)
        for file in checked {
            guard let text = try? String(contentsOf: file, encoding: .utf8).lowercased() else { continue }
            for word in words where text.contains(word) {
                XCTFail("\(file.lastPathComponent): слово из .company-denylist")
            }
        }
    }
}
