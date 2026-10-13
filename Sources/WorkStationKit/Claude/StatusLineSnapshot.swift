import Foundation

/**
 * Последний JSON, который Claude Code отдал statusLine (`workstation claude-statusline` сохраняет из него нужные поля).
 * Берём только лимиты подписки и контекст; rate_limits приходят только подписчикам и только после первого ответа API.
 */
struct StatusLineSnapshot: Decodable {
    struct Model: Decodable {
        let displayName: String?
    }

    struct ContextWindow: Decodable {
        let usedPercentage: Double?
    }

    // Claude Code шлёт null, когда в заголовках ответа API нет части окна, — это не повод терять весь снимок
    struct Window: Decodable {
        let usedPercentage: Double?
        let resetsAt: TimeInterval?
    }

    struct RateLimits: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?
    }

    let model: Model?
    let contextWindow: ContextWindow?
    let rateLimits: RateLimits?

    static func decode(_ data: Data) throws -> StatusLineSnapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(StatusLineSnapshot.self, from: data)
    }

    func fiveHourLimit(now: Date) -> UsageLimit? { usageLimit(rateLimits?.fiveHour, now: now) }

    func weeklyLimit(now: Date) -> UsageLimit? { usageLimit(rateLimits?.sevenDay, now: now) }

    var context: ContextUsage? {
        guard let percent = contextWindow?.usedPercentage.flatMap(roundedPercent) else { return nil }
        return ContextUsage(usedPercent: percent, model: model?.displayName.map { displaySafe($0, maxLength: 60) })
    }

    /** Окно, которое уже сбросилось, не показываем: снимок мог устареть, пока сессий не было. */
    private func usageLimit(_ window: Window?, now: Date) -> UsageLimit? {
        guard let percent = window?.usedPercentage.flatMap(roundedPercent),
              let resetsAt = window?.resetsAt, resetsAt.isFinite,
              case let date = Date(timeIntervalSince1970: resetsAt), date > now, date.timeIntervalSince(now) < maxResetDistance
        else { return nil }
        return UsageLimit(usedPercent: percent, resetsAt: date)
    }
}

// Окно лимита — 5 часов или неделя; сброс через годы — мусор, а не лимит
private let maxResetDistance: TimeInterval = 366 * 24 * 60 * 60
private let maxPercent = 999

/**
 * Процент целым числом. Int() на NaN, бесконечности или огромном числе роняет процесс — а этот JSON пишет другая
 * программа, и launchd перезапускал бы упавший агент каждые 30 с на том же файле.
 */
func roundedPercent(_ value: Double) -> Int? {
    guard value.isFinite else { return nil }
    return Int(min(max(value, 0), Double(maxPercent)).rounded())
}

/** Снимок statusLine одной сессии — файл statusline/<id>.json — и когда Claude Code обновил его последний раз. */
struct SessionSnapshot {
    let sessionId: String
    let snapshot: StatusLineSnapshot
    let updatedAt: Date
}

/** Снимки всех сессий, свежие первыми; битые и недописанные пропускает. */
func readStatusLineSnapshots(in directory: URL) -> [SessionSnapshot] {
    jsonFiles(in: directory).compactMap { file -> SessionSnapshot? in
        guard let data = readSmallFile(file.url), let snapshot = try? StatusLineSnapshot.decode(data) else { return nil }
        return SessionSnapshot(sessionId: file.url.deletingPathExtension().lastPathComponent, snapshot: snapshot, updatedAt: file.modifiedAt)
    }
}
