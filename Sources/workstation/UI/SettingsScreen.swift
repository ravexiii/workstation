import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WorkStationKit

private let atlassianTokensUrl = URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!

/** Как выбирать тип Jira: по адресу или явно — у облака бывает свой домен. */
private enum DeploymentChoice: String, CaseIterable, Identifiable {
    case automatic
    case server
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "По адресу"
        case .server: return "Свой сервер"
        case .cloud: return "Jira Cloud"
        }
    }

    var deployment: JiraDeployment? {
        switch self {
        case .automatic: return nil
        case .server: return .server
        case .cloud: return .cloud
        }
    }
}

/** Настройки: доска Jira, профиль компании, о программе. */
struct SettingsScreen: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "Настройки")
            JiraSettingsCard(model: model)
            IslandSettingsCard(model: model)
            ProfileCard(model: model)
            AboutCard(model: model)
        }
    }
}

private struct JiraSettingsCard: View {
    @ObservedObject var model: AppModel
    @State private var url = ""
    @State private var choice = DeploymentChoice.automatic
    @State private var email = ""
    @State private var token = ""
    @Environment(\.m3) private var m3

    var body: some View {
        MCard(style: .outlined) {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: "Доска Jira", systemImage: "checklist") {
                    if let settings = model.boardSettings {
                        MChip(text: settings.deployment == .cloud ? "Jira Cloud" : "свой сервер")
                    }
                }
                if let summary = model.boardSettings?.summary {
                    Text("Сейчас: \(summary)").font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                }
                MTextField(
                    label: "Ссылка на доску",
                    text: $url,
                    prompt: model.profile.jira.baseUrl.map { "\($0.absoluteString)secure/RapidBoard.jspa?rapidView=…" } ?? "https://…/RapidBoard.jspa?rapidView=… или …/boards/…",
                    caption: "Откройте доску в браузере, включите нужный быстрый фильтр и скопируйте адрес"
                )
                Picker("Где Jira", selection: $choice) {
                    ForEach(DeploymentChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                if isCloud {
                    MTextField(label: "Почта учётки Atlassian", text: $email, prompt: "name@company.com")
                }
                MTextField(
                    label: isCloud ? "API-токен Atlassian" : "Персональный токен Jira",
                    text: $token,
                    prompt: tokenPrompt,
                    isSecure: true,
                    caption: isCloud
                        ? "Создаётся на id.atlassian.com → Security → API tokens. Хранится только в связке ключей."
                        : "В Jira: аватар → Профиль → Персональные токены доступа → Создать. Хранится только в связке ключей."
                )
                HStack {
                    Button("Проверить и сохранить") {
                        Task { if await model.saveBoard(url: url, deployment: choice.deployment, email: email, token: token) { token = "" } }
                    }
                    .buttonStyle(.filled)
                    .disabled(url.isEmpty || model.isBusy)
                    if isCloud {
                        Button("Создать API-токен") { NSWorkspace.shared.open(atlassianTokensUrl) }.buttonStyle(.textOnly)
                    }
                }
            }
        }
        .onAppear(perform: fill)
    }

    private var tokenPrompt: String {
        guard let parsed = try? parseBoardUrl(url) else { return "Сначала укажите доску" }
        let destination = parsed.with(deployment: isCloud ? .cloud : .server)
            .with(email: isCloud ? email.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        return model.canReuseToken(for: destination)
            ? "Можно оставить пустым для \(destination.serverName)"
            : "Введите токен для \(destination.serverName)"
    }

    private var isCloud: Bool {
        choice == .cloud || (choice == .automatic && (try? parseBoardUrl(url))?.deployment == .cloud)
    }

    /** Поля — из сохранённой доски: адрес в том виде, что понимает parseBoardUrl. */
    private func fill() {
        guard let settings = model.boardSettings else { return }
        var components = URLComponents(url: settings.baseUrl.appendingPathComponent("secure/RapidBoard.jspa"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "rapidView", value: String(settings.boardId))]
            + settings.quickFilterIds.map { URLQueryItem(name: "quickFilter", value: String($0)) }
        url = components?.url?.absoluteString ?? ""
        email = settings.email ?? ""
        choice = settings.deployment == JiraDeployment(host: settings.baseUrl.host ?? "") ? .automatic
            : (settings.deployment == .cloud ? .cloud : .server)
    }
}

/** Остров у выреза: маскот и сводка у верхнего края экрана. */
private struct IslandSettingsCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard(style: .outlined) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Остров у выреза", systemImage: "capsule.portrait")
                Toggle(isOn: Binding(get: { model.islandSettings.isEnabled }, set: { model.saveIsland(model.islandSettings.with(isEnabled: $0)) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Показывать маскота и сводку").font(M3Font.bodyLarge)
                        Text("У выреза камеры — маскот слева и счётчики справа; наведите курсор — Claude, почта и доска. Без выреза — полоса сверху посередине.")
                            .font(M3Font.bodySmall)
                            .foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
                .toggleStyle(.switch)
                .tint(Color(m3.primary))
                Picker("Экран", selection: Binding(get: { model.islandSettings.display }, set: { model.saveIsland(model.islandSettings.with(display: $0)) })) {
                    ForEach(IslandDisplay.allCases, id: \.self) { Text(displayTitle($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 520)
                .disabled(!model.islandSettings.isEnabled)
                Toggle(isOn: Binding(get: { model.islandSettings.answersPermissions }, set: { model.saveIsland(model.islandSettings.with(answersPermissions: $0)) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Отвечать на запросы разрешений Claude Code и Codex в острове").font(M3Font.bodyLarge)
                        Text("На ответ в острове есть минута. Длинный запрос пролистайте до конца и удерживайте «Разрешить». Если часть данных недоступна, верните его в Codex или Claude и ответьте в исходной сессии. Для опасных команд удерживайте кнопку.")
                            .font(M3Font.bodySmall)
                            .foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
                .toggleStyle(.switch)
                .tint(Color(m3.primary))
                .disabled(!model.islandSettings.isEnabled)
                Toggle(isOn: Binding(get: { model.islandSettings.yieldsNotch }, set: { model.saveIsland(model.islandSettings.with(yieldsNotch: $0)) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Уступать вырез другим программам").font(M3Font.bodyLarge)
                        Text(model.isNotchTaken
                            ? "Сейчас у выреза остров другой программы — WorkStation прячется и появляется только с запросами разрешений."
                            : "Если у выреза свой остров у NotchNook, Boring Notch или похожей программы, WorkStation прячется и появляется только с запросами разрешений.")
                            .font(M3Font.bodySmall)
                            .foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
                .toggleStyle(.switch)
                .tint(Color(m3.primary))
                .disabled(!model.islandSettings.isEnabled)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Раскрываться самому, когда").font(M3Font.bodyMedium)
                    ForEach(IslandAlertKind.allCases, id: \.self) { kind in
                        Toggle(alertTitle(kind), isOn: Binding(
                            get: { model.islandSettings.alerts.contains(kind) },
                            set: { model.saveIsland(model.islandSettings.with(alert: kind, isOn: $0)) }
                        ))
                        .toggleStyle(.checkbox)
                        .font(M3Font.bodyMedium)
                    }
                }
                .disabled(!model.islandSettings.isEnabled)
            }
        }
    }

    private func alertTitle(_ kind: IslandAlertKind) -> String {
        switch kind {
        case .permission: return "Claude или Codex ждёт разрешения"
        case .finished: return "Claude или Codex закончил"
        case .newMail: return "пришло письмо"
        }
    }

    private func displayTitle(_ display: IslandDisplay) -> String {
        switch display {
        case .notch: return "С вырезом"
        case .menuBar: return "Со строкой меню"
        case .pointer: return "Где курсор"
        }
    }
}

private struct ProfileCard: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        MCard(style: .outlined) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Профиль компании", systemImage: "building.2") {
                    MChip(text: model.profile.name ?? "по умолчанию", isSelected: model.profile.name != nil)
                }
                Text("Адреса Jira и почты, домен учёток, цвет и какие письма не считать — чтобы коллегам не настраивать это руками. Секретов в профиле нет.")
                    .font(M3Font.bodyMedium)
                    .foregroundStyle(Color(m3.onSurfaceVariant))
                if !model.profile.hosts.isEmpty {
                    InfoRow(label: "Серверы", value: model.profile.hosts.joined(separator: ", "))
                }
                if let domain = model.profile.mail.loginDomain { InfoRow(label: "Домен учёток", value: domain) }
                HStack(spacing: 8) {
                    if let accent = model.profile.accentColor {
                        RoundedRectangle(cornerRadius: 4).fill(Color(accent)).frame(width: 16, height: 16)
                        Text(accent.hexString).font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                    }
                }
                HStack {
                    Button("Импортировать…", action: chooseFile).buttonStyle(.tonal)
                    Button("Экспортировать для коллег…", action: exportFile).buttonStyle(.textOnly)
                    if model.profile.name != nil || !model.profile.hosts.isEmpty {
                        Button("Сбросить", action: model.resetProfile).buttonStyle(.textOnly)
                    }
                }
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Профиль компании (.json)"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        model.chooseProfile(file)
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(model.profile.name ?? "company").json"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        model.exportProfile(to: file)
    }
}

private struct AboutCard: View {
    @ObservedObject var model: AppModel
    @State private var isConfirmingUninstall = false
    @Environment(\.m3) private var m3

    var body: some View {
        MCard {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "О программе", systemImage: "info.circle")
                InfoRow(label: "Версия", value: appVersion)
                InfoRow(label: "Автозапуск", value: "при входе в систему")
                HStack {
                    Button("Обновить сейчас", action: model.refreshNow).buttonStyle(.tonal)
                    Button("Открыть лог", action: model.openLog).buttonStyle(.textOnly)
                    Spacer()
                    Button("Удалить WorkStation…") { isConfirmingUninstall = true }.buttonStyle(.textOnly)
                }
            }
        }
        .confirmationDialog("Удалить WorkStation?", isPresented: $isConfirmingUninstall) {
            Button("Удалить", role: .destructive, action: model.uninstall)
        } message: {
            Text("Уберутся автозапуск, настройки, токен и пароль из связки ключей, хуки Claude Code и Codex, лог и само приложение.")
        }
    }
}
