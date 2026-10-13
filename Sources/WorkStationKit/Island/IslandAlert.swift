import Foundation

// Сколько остров держит оповещение раскрытым. Запрос разрешения — дольше, но не до ответа: ответить из острова
// пока нельзя, а карточка, закрывающая меню часами, мешала бы; дальше напоминает оранжевый маскот
private let permissionDuration: TimeInterval = 15
private let finishedDuration: TimeInterval = 5
private let newMailDuration: TimeInterval = 6

/** По какому событию остров раскрывается сам. */
public enum IslandAlertKind: String, Codable, CaseIterable, Sendable {
    /** Claude ждёт разрешения. */
    case permission
    /** Claude закончил и ждёт вас. */
    case finished
    case newMail
}

/** Оповещение на острове; одно и то же событие — то же значение, поэтому закрытое не всплывает снова. */
public struct IslandAlert: Hashable, Sendable {
    public let kind: IslandAlertKind
    /** Когда случилось событие — монотонное время в секундах. */
    public let startedAt: TimeInterval

    public init(kind: IslandAlertKind, startedAt: TimeInterval) {
        self.kind = kind
        self.startedAt = startedAt
    }
}

/**
 * Свежие события, включённые в настройках, — от самого срочного. Список, а не одно: закрытое оповещение не должно
 * заслонять следующее (это решает IslandPresence).
 */
public func freshIslandAlerts(events: MascotEvents, kinds: Set<IslandAlertKind>, now: TimeInterval) -> [IslandAlert] {
    let candidates: [(IslandAlertKind, TimeInterval?, TimeInterval)] = [
        (.permission, events.claudeState == .attention ? events.attentionAt : nil, permissionDuration),
        (.finished, events.finishedAt, finishedDuration),
        (.newMail, events.newMailAt, newMailDuration),
    ]
    return candidates.compactMap { kind, startedAt, duration in
        guard kinds.contains(kind), let startedAt, now >= startedAt, now - startedAt < duration else { return nil }
        return IslandAlert(kind: kind, startedAt: startedAt)
    }
}
