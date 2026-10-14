import SwiftUI
import WorkStationKit

// Пороги цвета полос — как на карточке LCD: жёлтый — пора притормозить, красный — почти кончилось
private let warningPercent = 70
private let criticalPercent = 90

/** Claude Code и Codex: что делает сейчас, лимиты и контекст, статус сервиса и подключение хуков. */
struct ClaudeScreen: View {
    @ObservedObject var model: AppModel
    @State private var isConfirmingConnect = false
    @State private var isConfirmingDisconnect = false
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "Claude Code", subtitle: "Карточка на LCD и здесь: сессии, лимиты подписки, контекст, статус сервиса")
            if let claude = model.claude {
                MCard {
                    VStack(alignment: .leading, spacing: 14) {
                        CardHeader(title: "Сейчас", systemImage: "sparkle") {
                            if let activity = claude.activity {
                                HStack(spacing: 6) {
                                    StatusDot(color: activityColor(activity.state, m3))
                                    Text(activityText(activity.state)).font(M3Font.labelMedium)
                                }
                            }
                        }
                        if let activity = claude.activity {
                            InfoRow(label: "Проект", value: activity.place ?? "—")
                            if activity.otherSessions > 0 { InfoRow(label: "Ещё сессий", value: "\(activity.otherSessions)") }
                        } else {
                            Text("Нет открытых сессий").font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                        }
                        ClaudeGauges(status: claude)
                        if let service = claude.service {
                            HStack(spacing: 6) {
                                StatusDot(color: serviceColor(service.level))
                                Text("Claude Code: \(serviceText(service.level))").font(M3Font.bodyMedium)
                            }
                            if let incident = service.incident {
                                Text(incident).font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                            }
                        }
                    }
                }
            }
            MCard(style: .outlined) {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(title: "Подключение", systemImage: "link") {
                        MChip(text: model.isClaudeConnected ? "подключено" : "не подключено", isSelected: model.isClaudeConnected)
                    }
                    Text("Хуки и statusLine в ~/.claude/settings.json сообщают, что делает Claude Code. Claude в Xcode берёт настройки из своей папки — хуки ставятся и туда. Рядом сохраняется бэкап прежних настроек.")
                        .font(M3Font.bodyMedium)
                        .foregroundStyle(Color(m3.onSurfaceVariant))
                    if !model.isClaudeInstalled {
                        Text("Claude Code на этом Mac не найден (нет ~/.claude и Claude в Xcode).").font(M3Font.bodyMedium).foregroundStyle(Color(m3.error))
                    }
                    HStack {
                        Button(model.isClaudeConnected ? "Подключить заново…" : "Подключить…") { isConfirmingConnect = true }
                            .buttonStyle(.filled)
                            .disabled(!model.isClaudeInstalled)
                        if model.isClaudeConnected {
                            Button("Отключить…") { isConfirmingDisconnect = true }.buttonStyle(.textOnly)
                        }
                    }
                }
            }
            CodexConnectionCard(model: model)
        }
        .confirmationDialog("Подключить Claude Code?", isPresented: $isConfirmingConnect) {
            Button("Подключить") { model.connectClaude(replaceStatusLine: false) }
            Button("Подключить и заменить мой statusLine") { model.connectClaude(replaceStatusLine: true) }
        } message: {
            Text("В ~/.claude/settings.json (и в настройки Claude в Xcode, если он есть) добавятся хуки; бэкап — рядом. Свой statusLine можно оставить — тогда на карточке не будет лимитов и контекста.")
        }
        .confirmationDialog("Отключить Claude Code?", isPresented: $isConfirmingDisconnect) {
            Button("Отключить", role: .destructive, action: model.disconnectClaude)
        } message: {
            Text("Хуки уберутся из ~/.claude/settings.json и из настроек Claude в Xcode, бэкап сохранится рядом.")
        }
    }

    private func serviceText(_ level: ServiceLevel) -> String {
        switch level {
        case .operational: return "работает штатно"
        case .maintenance: return "техработы"
        case .degraded: return "работает с задержками"
        case .partialOutage: return "частичный сбой"
        case .majorOutage: return "не работает"
        }
    }

    private func serviceColor(_ level: ServiceLevel) -> Rgb {
        switch level {
        case .operational: return m3.good
        case .maintenance, .degraded: return m3.warning
        case .partialOutage, .majorOutage: return m3.error
        }
    }
}

/** Три полосы: 5 часов, неделя, контекст — те, о которых есть данные. */
struct ClaudeGauges: View {
    let status: ClaudeStatus
    @Environment(\.m3) private var m3

    var body: some View {
        let gauges = items
        if gauges.isEmpty {
            Text("Лимиты и контекст появятся, когда Claude Code ответит в сессии").font(M3Font.bodySmall)
                .foregroundStyle(Color(m3.onSurfaceVariant))
        } else {
            HStack(alignment: .top, spacing: 16) {
                ForEach(gauges, id: \.label) { gauge in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(gauge.label).font(M3Font.labelMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                            Spacer()
                            Text("\(gauge.percent)%").font(M3Font.labelLarge).foregroundStyle(Color(m3.onSurface))
                        }
                        LinearGauge(fraction: Double(gauge.percent) / 100, color: color(gauge.percent))
                        if let note = gauge.note {
                            Text(note).font(M3Font.bodySmall).foregroundStyle(Color(m3.onSurfaceVariant))
                        }
                    }
                }
            }
        }
    }

    private var items: [(label: String, percent: Int, note: String?)] {
        var result: [(String, Int, String?)] = []
        if let limit = status.fiveHourLimit { result.append(("5 часов", limit.usedPercent, "сброс \(time(limit.resetsAt, format: "HH:mm"))")) }
        if let limit = status.weeklyLimit { result.append(("Неделя", limit.usedPercent, "сброс \(time(limit.resetsAt, format: "EE HH:mm"))")) }
        if let context = status.context { result.append(("Контекст", context.usedPercent, context.model)) }
        return result
    }

    private func color(_ percent: Int) -> Rgb {
        if percent >= criticalPercent { return m3.error }
        if percent >= warningPercent { return m3.warning }
        return m3.good
    }

    private func time(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

/** Codex: хуки в ~/.codex/hooks.json — его сессии, лимиты и запросы разрешений в острове, как у Claude Code. */
private struct CodexConnectionCard: View {
    @ObservedObject var model: AppModel
    @State private var isConfirmingConnect = false
    @State private var isConfirmingDisconnect = false
    @Environment(\.m3) private var m3

    var body: some View {
        MCard(style: .outlined) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Codex", systemImage: "terminal") {
                    MChip(text: model.isCodexConnected ? "подключено" : "не подключено", isSelected: model.isCodexConnected)
                }
                // Два «~» в строке SwiftUI принял бы за зачёркивание — путь показываем как есть
                Text(verbatim: "Хуки в ~/.codex/hooks.json (и в Codex в Xcode, если он есть) сообщают острову, что делает Codex, его лимиты и запросы разрешений. Codex запускает новые хуки только после проверки: в Codex наберите /hooks и доверьте хукам WorkStation. Для Codex в Xcode — в Терминале запустите codex с CODEX_HOME=~/Library/Developer/Xcode/CodingAssistant/codex и там /hooks.")
                    .font(M3Font.bodyMedium)
                    .foregroundStyle(Color(m3.onSurfaceVariant))
                if !model.isCodexInstalled {
                    Text("Codex на этом Mac не найден (нет ~/.codex и Codex в Xcode).").font(M3Font.bodyMedium).foregroundStyle(Color(m3.error))
                }
                HStack {
                    Button(model.isCodexConnected ? "Подключить заново…" : "Подключить…") { isConfirmingConnect = true }
                        .buttonStyle(.filled)
                        .disabled(!model.isCodexInstalled)
                    if model.isCodexConnected {
                        Button("Отключить…") { isConfirmingDisconnect = true }.buttonStyle(.textOnly)
                    }
                }
            }
        }
        .confirmationDialog("Подключить Codex?", isPresented: $isConfirmingConnect) {
            Button("Подключить", action: model.connectCodex)
        } message: {
            Text("В ~/.codex/hooks.json (и в Codex в Xcode, если он есть) добавятся хуки; бэкап — рядом. Потом в Codex: /hooks → доверить хукам WorkStation.")
        }
        .confirmationDialog("Отключить Codex?", isPresented: $isConfirmingDisconnect) {
            Button("Отключить", role: .destructive, action: model.disconnectCodex)
        } message: {
            Text("Хуки уберутся из ~/.codex/hooks.json и из Codex в Xcode, бэкап сохранится рядом.")
        }
    }
}
