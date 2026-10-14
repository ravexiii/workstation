import AppKit
import SwiftUI
import WorkStationKit

/**
 * Двойной щелчок по WorkStation.app. Установленное и уже работающее — просто открыть окно (агент покажет его);
 * иначе — окно установщика: поставить или обновить приложение, перенести прежнюю версию, включить автозапуск.
 */
enum LaunchMode {
    static func run(paths: AppPaths) -> Never {
        let installer = AppInstaller(paths: paths)
        let isInstalledCopy = AppInstaller.runningApp.map(installer.isInstalled) ?? false
        if isInstalledCopy && FileManager.default.fileExists(atPath: paths.launchAgentFile.path) {
            try? Lifecycle.openWindow(paths: paths)
            exit(0)
        }
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.regular)
            let model = InstallerModel(paths: paths)
            let window = NSWindow(contentViewController: NSHostingController(rootView: InstallerView(model: model)))
            window.title = "\(paths.product.displayName) \(appVersion)"
            window.styleMask = [.titled, .closable]
            window.center()
            model.window = window
            InstallerWindowDelegate.shared.attach(to: window)
            window.makeKeyAndOrderFront(nil)
            Dialogs.bringToFront()
        }
        NSApplication.shared.run()
        exit(0)
    }
}

/** Закрыли окно установщика — выходим: агент, если поставлен, работает отдельно. */
@MainActor
private final class InstallerWindowDelegate: NSObject, NSWindowDelegate {
    static let shared = InstallerWindowDelegate()

    func attach(to window: NSWindow) {
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }
}

@MainActor
final class InstallerModel: ObservableObject {
    enum Stage: Equatable {
        case ready
        case working
        case done
        case failed(String)
    }

    @Published private(set) var stage = Stage.ready
    @Published private(set) var progress: [String] = []
    @Published private(set) var summary: [String] = []
    weak var window: NSWindow?

    let paths: AppPaths
    let installedVersion: String?
    let legacy: AppPaths?
    let legacyBoard: BoardSettings?
    let legacyMail: MailSettings?

    init(paths: AppPaths) {
        self.paths = paths
        installedVersion = AppInstaller(paths: paths).installedVersion
        legacy = findLegacyInstall(home: paths.home)
        legacyBoard = legacy.flatMap { try? loadBoardSettings(paths: $0) }
        legacyMail = legacy.flatMap { (try? loadMailSettings(paths: $0)) ?? nil }
    }

    var actionTitle: String {
        installedVersion == nil ? "Установить" : "Обновить"
    }

    func install() {
        guard stage == .ready else { return }
        stage = .working
        let paths = paths
        // Перенос и установка трогают диск, launchctl и связку ключей — не в главном потоке, окно должно отвечать
        Task.detached {
            do {
                let outcome = try Lifecycle.install(paths: paths) { line in
                    Task { @MainActor in self.progress.append(line) }
                }
                await MainActor.run { self.finish(outcome) }
            } catch {
                await MainActor.run { self.stage = .failed(error.localizedDescription) }
            }
        }
    }

    private func finish(_ outcome: InstallOutcome) {
        var lines = ["\(paths.product.displayName) установлен и запускается сам при входе в систему."]
        if let report = outcome.migration {
            if report.movedBoard { lines.append("Доска перенесена" + (report.movedToken ? " вместе с токеном." : " — токен введите в окне.")) }
            if report.movedMail { lines.append("Почта перенесена" + (report.movedPassword ? " вместе с паролем." : " — войдите заново в окне.")) }
            if report.hadClaudeHooks { lines.append("Claude Code подключён заново.") }
            lines += report.problems.map { "Не перенеслось: \($0)" }
            if !outcome.removedLegacy {
                lines.append("Старые записи \(self.legacy?.product.displayName ?? "прежней версии") в «Связке ключей» можно удалить вручную.")
            }
        }
        summary = lines
        stage = .done
    }

    func close() {
        window?.close()
    }
}

private struct InstallerView: View {
    @ObservedObject var model: InstallerModel

    var body: some View {
        MaterialThemed(theme: MaterialTheme(seed: loadCompanyProfile(paths: model.paths).accentColor ?? defaultSeedColor)) {
            InstallerContent(model: model)
        }
    }
}

private struct InstallerContent: View {
    @ObservedObject var model: InstallerModel
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.paths.product.displayName).font(M3Font.headlineSmall)
                    Text(subtitle).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                }
            }
            content
        }
        .foregroundStyle(Color(m3.onSurface))
        .padding(24)
        .frame(width: 520, alignment: .topLeading)
        .background(Color(m3.surface))
    }

    private var subtitle: String {
        if let installed = model.installedVersion { return "Установлена версия \(installed) → \(appVersion)" }
        return "Доска Jira, почта, Claude Code и Codex — в окне и на USB-дисплее"
    }

    @ViewBuilder private var content: some View {
        switch model.stage {
        case .ready:
            if let legacy = model.legacy {
                MCard {
                    VStack(alignment: .leading, spacing: 8) {
                        CardHeader(title: "Найден \(legacy.product.displayName)", systemImage: "arrow.right.circle")
                        Text("Перенесу его настройки и уберу его самого — двух программ на один LCD быть не должно.")
                            .font(M3Font.bodyMedium)
                        if let board = model.legacyBoard { InfoRow(label: "Доска", value: board.summary) }
                        if let mail = model.legacyMail { InfoRow(label: "Почта", value: mail.summary) }
                        Text("macOS спросит, можно ли взять токен и пароль из связки ключей: разрешите — иначе их нужно будет ввести заново.")
                            .font(M3Font.bodySmall)
                            .foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
            }
            Text("Приложение встанет в ~/Applications и будет запускаться при входе в систему. Права администратора не нужны.")
                .font(M3Font.bodyMedium)
                .foregroundStyle(Color(m3.onSurfaceVariant))
            HStack {
                Spacer()
                Button("Отмена", action: model.close).buttonStyle(.textOnly).keyboardShortcut(.cancelAction)
                Button(model.actionTitle, action: model.install).buttonStyle(.filled).keyboardShortcut(.defaultAction)
            }
        case .working:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView().controlSize(.small)
                ForEach(model.progress, id: \.self) { Text($0).font(M3Font.bodyMedium) }
            }
        case .done:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.summary, id: \.self) { Text($0).font(M3Font.bodyMedium) }
            }
            HStack {
                Spacer()
                Button("Готово", action: model.close).buttonStyle(.filled).keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            MBanner(systemImage: "exclamationmark.triangle", text: message, tone: .error)
            HStack {
                Spacer()
                Button("Закрыть", action: model.close).buttonStyle(.filled).keyboardShortcut(.defaultAction)
            }
        }
    }
}
