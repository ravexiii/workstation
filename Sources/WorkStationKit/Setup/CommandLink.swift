import Foundation

// /usr/local/bin есть в PATH у всех, но на Apple Silicon он обычно root-овый — тогда ~/.local/bin
private let systemBinDirectory = URL(fileURLWithPath: "/usr/local/bin")
private let userBinDirectory = ".local/bin"
private let profilePathLine = #"export PATH="$HOME/.local/bin:$PATH""#

/** Где теперь команда Терминала и что ещё нужно человеку, чтобы она заработала. */
public enum CommandLinkResult: Equatable {
    /** Папка уже в PATH — команда работает сразу. */
    case ready(URL)
    /** Папку дописали в PATH в профиле shell — команда появится в новых окнах Терминала. */
    case readyInNewTerminal(URL, profile: URL)
    /** Профиль shell незнакомый или на месте ссылки чужой файл — команду придётся вызывать по полному пути. */
    case unavailable
}

/**
 * Делает команду Терминала доступной из любой папки: ссылка на установленную копию в папке из PATH.
 * Чужие файлы не трогает: заменяет только ссылки.
 */
public struct CommandLink {
    private let paths: AppPaths
    private let environment: [String: String]
    private let systemBin: URL

    public init(paths: AppPaths, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.init(paths: paths, environment: environment, systemBin: systemBinDirectory)
    }

    init(paths: AppPaths, environment: [String: String], systemBin: URL) {
        self.paths = paths
        self.environment = environment
        self.systemBin = systemBin
    }

    private var commandName: String { paths.product.commandName }
    private var profileMarker: String { pathProfileMarker(paths.product) }

    public func install() throws -> CommandLinkResult {
        if isInPath(systemBin) && FileManager.default.isWritableFile(atPath: systemBin.path) {
            return try link(in: systemBin) ? .ready(systemBin.appendingPathComponent(commandName)) : .unavailable
        }
        let userBin = paths.home.appendingPathComponent(userBinDirectory)
        try FileManager.default.createDirectory(at: userBin, withIntermediateDirectories: true)
        guard try link(in: userBin) else { return .unavailable }
        let command = userBin.appendingPathComponent(commandName)
        if isInPath(userBin) { return .ready(command) }
        guard let profile = shellProfile else { return .unavailable }
        try addToPath(profile: profile)
        return .readyInNewTerminal(command, profile: profile)
    }

    public func uninstall() {
        for directory in [systemBin, paths.home.appendingPathComponent(userBinDirectory)] {
            let link = directory.appendingPathComponent(commandName)
            if isOwnLink(link) { try? FileManager.default.removeItem(at: link) }
        }
        // Профиль из dotfiles бывает ссылкой: правим файл, на который она указывает, а не заменяем её копией
        for profile in [".zprofile", ".bash_profile"].map({ paths.home.appendingPathComponent($0).resolvingSymlinksInPath() }) {
            guard let text = try? String(contentsOf: profile, encoding: .utf8), text.contains(profileMarker) else { continue }
            try? removingPathLines(from: text, product: paths.product).write(to: profile, atomically: true, encoding: .utf8)
        }
    }

    /** @return false — на этом месте чужой файл или чужая ссылка */
    private func link(in directory: URL) throws -> Bool {
        let link = directory.appendingPathComponent(commandName)
        if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) {
            // Своя ссылка — или оставшаяся от старой сборки, которой уже нет; ссылку на живую чужую программу не трогаем
            let target = URL(fileURLWithPath: destination, relativeTo: directory).standardizedFileURL
            let isStale = target.lastPathComponent == commandName && !FileManager.default.fileExists(atPath: target.path)
            guard isOwnLink(link) || isStale else { return false }
            try FileManager.default.removeItem(at: link)
        } else if FileManager.default.fileExists(atPath: link.path) {
            return false
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: paths.installedBinary)
        return true
    }

    private func isOwnLink(_ link: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == paths.installedBinary.path
    }

    private func isInPath(_ directory: URL) -> Bool {
        let entries = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)).standardizedFileURL.path }
        return entries.contains(directory.standardizedFileURL.path)
    }

    /** zsh — стандартный shell macOS; bash — у тех, кто его выбрал. Остальные настраивают PATH сами. */
    private var shellProfile: URL? {
        switch URL(fileURLWithPath: environment["SHELL"] ?? "/bin/zsh").lastPathComponent {
        case "zsh": return paths.home.appendingPathComponent(".zprofile")
        case "bash": return paths.home.appendingPathComponent(".bash_profile")
        default: return nil
        }
    }

    private func addToPath(profile link: URL) throws {
        let profile = link.resolvingSymlinksInPath()
        let text = (try? String(contentsOf: profile, encoding: .utf8)) ?? ""
        guard !text.contains(profileMarker) else { return }
        let separator = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        try (text + separator + "\n\(profileMarker)\n\(profilePathLine)\n").write(to: profile, atomically: true, encoding: .utf8)
    }
}

/** Строка-метка перед дописанным PATH — по ней uninstall находит и убирает свои строки. */
func pathProfileMarker(_ product: ProductIdentity) -> String {
    "# \(product.commandName): команда \(product.commandName) в Терминале"
}

/** Профиль без строк, которые дописала программа, вместе с пустой строкой перед ними. */
func removingPathLines(from text: String, product: ProductIdentity = .current) -> String {
    let block = "\(pathProfileMarker(product))\n\(profilePathLine)\n"
    return text.replacingOccurrences(of: "\n\n" + block, with: "\n")
        .replacingOccurrences(of: "\n" + block, with: "")
        .replacingOccurrences(of: block, with: "")
}
