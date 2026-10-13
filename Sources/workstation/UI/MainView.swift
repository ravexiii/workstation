import SwiftUI
import WorkStationKit

// Плашка с итогом действия исчезает сама — ошибка висит дольше
private let resultShowSeconds: UInt64 = 6
private let errorShowSeconds: UInt64 = 12

/** Окно: навигация слева (Material 3 navigation rail), раздел справа, итог последнего действия — плашкой внизу. */
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        MaterialThemed(theme: model.theme) {
            WindowContent(model: model)
        }
    }
}

private struct WindowContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        HStack(spacing: 0) {
            NavRail(selection: $model.section, attention: attention)
            ScrollView {
                screen
                    .padding(24)
                    .frame(maxWidth: 1100, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(m3.surface))
        }
        .background(Color(m3.surfaceContainer))
        .overlay(alignment: .bottom) { snackbar }
        .sheet(isPresented: isConfirmingProfile) {
            if let profile = model.pendingProfile {
                ProfileImportSheet(profile: profile, confirm: model.confirmProfileImport) { model.pendingProfile = nil }
                    .environment(\.m3, m3)
            }
        }
        .onAppear { model.reloadSettings() }
    }

    @ViewBuilder private var screen: some View {
        switch model.section {
        case .overview: OverviewScreen(model: model)
        case .board: BoardScreen(model: model)
        case .mail: MailScreen(model: model)
        case .claude: ClaudeScreen(model: model)
        case .lcd: LcdScreenView(model: model)
        case .settings: SettingsScreen(model: model)
        }
    }

    /** Разделы, где ждут человека, — точка на значке. */
    private var attention: Set<AppSection> {
        var sections: Set<AppSection> = []
        if model.status.board == .tokenRejected || !model.isBoardConfigured { sections.insert(.settings) }
        if model.status.mail == .status(.loginRequired) { sections.insert(.mail) }
        return sections
    }

    private var isConfirmingProfile: Binding<Bool> {
        Binding(get: { model.pendingProfile != nil }, set: { if !$0 { model.pendingProfile = nil } })
    }

    @ViewBuilder private var snackbar: some View {
        if let result = model.result {
            HStack(spacing: 12) {
                if result.isError { Image(systemName: "exclamationmark.circle") }
                Text(result.text).font(M3Font.bodyMedium).fixedSize(horizontal: false, vertical: true)
                Button("Закрыть") { model.result = nil }.buttonStyle(.plain).font(M3Font.labelLarge)
                    .foregroundStyle(Color(m3.primary).opacity(0.9))
            }
            .foregroundStyle(Color(m3.inverseOnSurface))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: M3Shape.extraSmall).fill(Color(m3.inverseSurface)))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
            .frame(maxWidth: 560)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: result) {
                try? await Task.sleep(nanoseconds: (result.isError ? errorShowSeconds : resultShowSeconds) * 1_000_000_000)
                if model.result == result { withAnimation { model.result = nil } }
            }
        }
    }
}

// MARK: - Навигация

private struct NavRail: View {
    @Binding var selection: AppSection
    let attention: Set<AppSection>
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(spacing: 14) {
            ForEach(AppSection.allCases) { section in
                RailItem(section: section, isSelected: selection == section, hasAttention: attention.contains(section)) {
                    selection = section
                }
            }
            Spacer()
        }
        // Сверху — место под кнопки окна: заголовок прозрачный, навигация идёт до верхнего края
        .padding(.top, 44)
        .frame(width: 88)
        .background(Color(m3.surfaceContainer))
    }
}

private struct RailItem: View {
    let section: AppSection
    let isSelected: Bool
    let hasAttention: Bool
    let action: () -> Void
    @Environment(\.m3) private var m3

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Capsule()
                        .fill(Color(isSelected ? m3.secondaryContainer : m3.surfaceContainer))
                        .frame(width: 56, height: 32)
                    Image(systemName: section.symbol)
                        .symbolVariant(isSelected ? .fill : .none)
                        .font(.system(size: 16))
                        .foregroundStyle(Color(isSelected ? m3.onSecondaryContainer : m3.onSurfaceVariant))
                        .frame(width: 56, height: 32)
                    if hasAttention {
                        Circle().fill(Color(m3.error)).frame(width: 8, height: 8).offset(x: -12, y: 4)
                    }
                }
                Text(section.title)
                    .font(M3Font.labelMedium)
                    .foregroundStyle(Color(isSelected ? m3.onSurface : m3.onSurfaceVariant))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(section.title)
    }
}

extension AppSection {
    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .board: return "Доска"
        case .mail: return "Почта"
        case .claude: return "Claude"
        case .lcd: return "LCD"
        case .settings: return "Настройки"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .board: return "checklist"
        case .mail: return "envelope"
        case .claude: return "sparkle"
        case .lcd: return "display"
        case .settings: return "gearshape"
        }
    }
}

// MARK: - Подтверждение профиля

/** Перед импортом — какие серверы профиль предлагает и что будет уходить на них. */
private struct ProfileImportSheet: View {
    let profile: CompanyProfile
    let confirm: () -> Void
    let cancel: () -> Void
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Подключить профиль «\(profile.name ?? "компании")»?").font(M3Font.titleLarge)
            VStack(alignment: .leading, spacing: 8) {
                if let jira = profile.jiraServerName {
                    Label("Jira: \(jira) — подсказка для ссылки на доску", systemImage: "checklist")
                }
                if let mail = profile.mailServerName {
                    Label("Почта: \(mail) — сюда будет уходить вход с паролем учётки, когда вы подключите почту", systemImage: "envelope")
                }
                if let domain = profile.mail.loginDomain {
                    Label("Домен учёток: \(domain)", systemImage: "person.badge.key")
                }
                Label("Не считать письма: \(describe(profile.mail.exclude))", systemImage: "line.3.horizontal.decrease")
            }
            .font(M3Font.bodyMedium)
            Text("Уже подключённые доска и почта не изменятся. Секретов в профиле нет.")
                .font(M3Font.bodySmall)
                .foregroundStyle(Color(m3.onSurfaceVariant))
            HStack {
                Spacer()
                Button("Отмена", action: cancel).buttonStyle(.textOnly).keyboardShortcut(.cancelAction)
                Button("Подключить", action: confirm).buttonStyle(.filled).keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(Color(m3.onSurface))
        .padding(24)
        .frame(width: 480)
        .background(Color(m3.surfaceContainerHigh))
    }
}

func describe(_ rules: MailFilterRules) -> String {
    let parts = rules.subjectPrefixes.map { "тема «\($0)…»" } + rules.senderNameContains.map { "отправитель «…\($0)…»" }
    return parts.isEmpty ? "все письма считаются" : parts.joined(separator: ", ")
}
