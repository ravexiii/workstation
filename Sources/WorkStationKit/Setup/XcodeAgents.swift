import Foundation

/**
 * Хуки WorkStation для агентов Xcode. Claude и Codex в Xcode — те же Claude Code и Codex, но с настройками из
 * ~/Library/Developer/Xcode/CodingAssistant: хуков из ~/.claude и ~/.codex они не видят, и остров их не замечал.
 * Ставятся рядом с обычными — только тем агентам, чью папку Xcode уже завёл (она появляется с первым разговором):
 * свои папки Xcode создаёт сам. Сессии хуки пишут туда же, куда обычные.
 */

/** Как прошло подключение агента в Xcode. */
public enum XcodeHooksResult: Equatable {
    case connected
    /** Этого агента в Xcode нет — подключать некуда. */
    case noAgent
    case failed(String)
}

/** Есть ли Claude в Xcode: его папку Xcode заводит сам. */
public func hasXcodeClaude(paths: AppPaths) -> Bool {
    FileManager.default.fileExists(atPath: paths.xcodeClaudeConfigDirectory.path)
}

/** Есть ли Codex в Xcode. */
public func hasXcodeCodex(paths: AppPaths) -> Bool {
    FileManager.default.fileExists(atPath: paths.xcodeCodexDirectory.path)
}

/** Хуки Claude Code — в настройки Claude в Xcode, без statusLine: терминала у Xcode нет. */
public func connectXcodeClaude(paths: AppPaths) -> XcodeHooksResult {
    guard hasXcodeClaude(paths: paths) else { return .noAgent }
    return xcodeHooksResult {
        try updateAgentSettings(at: paths.xcodeClaudeSettingsFile) {
            installingClaudeIntegration(into: $0, binary: paths.installedBinary, replaceStatusLine: false, includesStatusLine: false).settings
        }
    }
}

/** @return бэкап прежних настроек; nil — хуков WorkStation там не было */
@discardableResult
public func disconnectXcodeClaude(paths: AppPaths) throws -> URL? {
    try updateAgentSettings(at: paths.xcodeClaudeSettingsFile) { removingClaudeIntegration(from: $0, binary: paths.installedBinary) }
}

/**
 * Хуки Codex — в hooks.json Codex в Xcode. Как и в терминале, Codex запустит их, только когда им доверят в /hooks;
 * своего /hooks у Xcode нет — доверяют в терминальном Codex с CODEX_HOME этой папки.
 */
public func connectXcodeCodex(paths: AppPaths) -> XcodeHooksResult {
    guard hasXcodeCodex(paths: paths) else { return .noAgent }
    return xcodeHooksResult {
        try updateAgentSettings(at: paths.xcodeCodexHooksFile) { installingCodexIntegration(into: $0, binary: paths.installedBinary) }
    }
}

/** @return бэкап прежних настроек; nil — хуков WorkStation там не было */
@discardableResult
public func disconnectXcodeCodex(paths: AppPaths) throws -> URL? {
    try updateAgentSettings(at: paths.xcodeCodexHooksFile) { removingCodexIntegration(from: $0, binary: paths.installedBinary) }
}

/** Команда, которой доверяют хукам Codex в Xcode: терминальный Codex с той же папкой, затем /hooks. */
public func xcodeCodexTrustCommand(paths: AppPaths) -> String {
    "CODEX_HOME=\(shellQuoted(paths.xcodeCodexDirectory.path)) codex"
}

/** Хуки Claude Code подключены — в ~/.claude или в Xcode. */
public func isClaudeIntegrationConnected(paths: AppPaths) -> Bool {
    [paths.claudeSettingsFile, paths.xcodeClaudeSettingsFile].contains { file in
        readAgentSettings(file).map { hasClaudeIntegration($0, binary: paths.installedBinary) } ?? false
    }
}

/** Хуки Codex подключены — в ~/.codex или в Xcode. */
public func isCodexIntegrationConnected(paths: AppPaths) -> Bool {
    [paths.codexHooksFile, paths.xcodeCodexHooksFile].contains { file in
        readAgentSettings(file).map { hasCodexIntegration($0, binary: paths.installedBinary) } ?? false
    }
}

/** Хуки WorkStation у агентов Xcode: «Claude подключён · Codex не подключён»; nil — агентов в Xcode нет. */
public func xcodeAgentsSummary(paths: AppPaths) -> String? {
    let binary = paths.installedBinary
    let claude = hasXcodeClaude(paths: paths)
        ? readAgentSettings(paths.xcodeClaudeSettingsFile).map { hasClaudeIntegration($0, binary: binary) } ?? false : nil
    let codex = hasXcodeCodex(paths: paths)
        ? readAgentSettings(paths.xcodeCodexHooksFile).map { hasCodexIntegration($0, binary: binary) } ?? false : nil
    let parts = [claude.map { "Claude \($0 ? "подключён" : "не подключён")" }, codex.map { "Codex \($0 ? "подключён" : "не подключён")" }]
        .compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

private func xcodeHooksResult(_ install: () throws -> Void) -> XcodeHooksResult {
    do {
        try install()
        return .connected
    } catch {
        return .failed(error.localizedDescription)
    }
}
