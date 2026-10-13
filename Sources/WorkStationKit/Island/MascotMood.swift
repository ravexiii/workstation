import Foundation

// Радость «Claude закончил» и реакция на письмо — короткие: дальше маскот снова показывает, что идёт сейчас
private let finishedDuration: TimeInterval = 4
private let newMailDuration: TimeInterval = 4
// Как на карточке Claude: с 90% лимита 5 часов пора притормозить
private let tiredLimitPercent = 90

/** Настроение маскота — по срочности для человека у экрана, от спокойного к срочному. */
public enum MascotMood: Int, CaseIterable, Comparable, Sendable {
    case idle
    case working
    /** Лимит 5 часов почти кончился. */
    case tired
    /** Нужен вход в почту или новый токен Jira. */
    case problem
    case newMail
    /** Claude закончил и ждёт вас. */
    case finished
    /** Claude ждёт разрешения. */
    case attention

    public static func < (lhs: MascotMood, rhs: MascotMood) -> Bool { lhs.rawValue < rhs.rawValue }
}

/** Что недавно случилось — из этого получаются короткие реакции; время — монотонное, в секундах. */
public struct MascotEvents: Equatable, Sendable {
    public let claudeState: SessionState?
    public let finishedAt: TimeInterval?
    public let newMailAt: TimeInterval?

    public static let none = MascotEvents(claudeState: nil, finishedAt: nil, newMailAt: nil)

    /** Было «работает», стало «ждёт» — Claude закончил. Сессию просто закрыли — не праздник. */
    public func noting(claudeState state: SessionState?, now: TimeInterval) -> MascotEvents {
        let isFinished = claudeState == .working && state == .waiting
        return MascotEvents(claudeState: state, finishedAt: isFinished ? now : finishedAt, newMailAt: newMailAt)
    }

    public func notingNewMail(now: TimeInterval) -> MascotEvents {
        MascotEvents(claudeState: claudeState, finishedAt: finishedAt, newMailAt: now)
    }
}

/** Самое срочное из того, что знает WorkStation. */
public func mascotMood(claude: ClaudeStatus?, status: AgentStatus, events: MascotEvents, now: TimeInterval) -> MascotMood {
    let state = claude?.activity?.state
    var moods: [MascotMood] = [.idle]
    if state == .attention { moods.append(.attention) }
    if state == .working { moods.append(.working) }
    if let at = events.finishedAt, now - at < finishedDuration { moods.append(.finished) }
    if let at = events.newMailAt, now - at < newMailDuration { moods.append(.newMail) }
    if status.needsAttention { moods.append(.problem) }
    if let limit = claude?.fiveHourLimit, limit.usedPercent >= tiredLimitPercent { moods.append(.tired) }
    return moods.max() ?? .idle
}

public enum MascotEyes: Equatable, Sendable {
    case open
    case wide
    /** ^ ^ */
    case happy
    /** — — */
    case flat
    /** Полуприкрытые. */
    case tired
}

public enum MascotBadge: Equatable, Sendable {
    /** Бегущие точки: работает. */
    case dots
    case exclamation
    case envelope
}

/** Как выглядит настроение: глаза, их цвет и значок над маскотом. */
public struct MascotStyle: Equatable, Sendable {
    public let eyes: MascotEyes
    public let color: Rgb
    public let badge: MascotBadge?

    /** [idleColor] — цвет компании, светлый тон: глаза светятся им в покое. */
    public init(mood: MascotMood, idleColor: Rgb) {
        switch mood {
        case .idle: (eyes, color, badge) = (.open, idleColor, nil)
        case .working: (eyes, color, badge) = (.open, Rgb(hex: 0x4DA3FF), .dots)
        case .tired: (eyes, color, badge) = (.tired, Rgb(hex: 0xFB923C), nil)
        case .problem: (eyes, color, badge) = (.flat, Rgb(hex: 0xF4505E), .exclamation)
        case .newMail: (eyes, color, badge) = (.wide, idleColor, .envelope)
        case .finished: (eyes, color, badge) = (.happy, Rgb(hex: 0x34D399), nil)
        case .attention: (eyes, color, badge) = (.wide, Rgb(hex: 0xF5A524), .exclamation)
        }
    }
}
