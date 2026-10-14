import Foundation

// Радость «Claude закончил» и реакция на письмо — короткие: дальше маскот снова показывает, что идёт сейчас
private let finishedDuration: TimeInterval = 4
private let newMailDuration: TimeInterval = 4
// Как в макете: устала, когда контекст почти заполнен; и когда кончается лимит 5 часов
private let tiredContextPercent = 85
private let tiredLimitPercent = 90
// Ни Claude, ни почта ничего не делали столько времени — кошечка засыпает
private let sleepAfter: TimeInterval = 5 * 60

/**
 * Настроение маскота, от наименее важного к самому срочному. Порядок — как в макете: уведомление › работает ›
 * устала › следит › отдыхает; короткие реакции (письмо, «закончил») — поверх работы, проблемы со входом — под ней.
 */
public enum MascotMood: Int, CaseIterable, Comparable, Sendable {
    /** Отдыхает: давно ничего не происходит. */
    case sleeping
    /** Следит за курсором. */
    case idle
    /** Контекст или лимит 5 часов почти кончились. */
    case tired
    /** Нужен вход в почту или новый токен Jira. */
    case problem
    case working
    case newMail
    /** Claude закончил и ждёт вас. */
    case finished
    /** Claude ждёт разрешения. */
    case attention

    public static func < (lhs: MascotMood, rhs: MascotMood) -> Bool { lhs.rawValue < rhs.rawValue }
}

/** Что недавно случилось — из этого получаются короткие реакции и сон; время — монотонное, в секундах. */
public struct MascotEvents: Equatable, Sendable {
    public let claudeState: SessionState?
    public let finishedAt: TimeInterval?
    public let newMailAt: TimeInterval?
    /** Когда Claude начал ждать разрешения; nil — сейчас не ждёт. */
    public let attentionAt: TimeInterval?
    /** Последнее событие — смена состояния Claude или письмо; nil — пока ничего не знаем. */
    public let lastActivityAt: TimeInterval?

    public static let none = MascotEvents(claudeState: nil, finishedAt: nil, newMailAt: nil, attentionAt: nil, lastActivityAt: nil)

    /**
     * Было «работает», стало «ждёт» — Claude закончил; [didFinish] — закончила другая сессия, пока эта работает
     * (из FinishWatch). Сессию просто закрыли — не праздник.
     */
    public func noting(claudeState state: SessionState?, didFinish: Bool = false, now: TimeInterval) -> MascotEvents {
        let isFinished = (claudeState == .working && state == .waiting) || didFinish
        // Пока запрос висит, его начало не сдвигается — иначе остров раскрывался бы на каждом опросе
        let attention = state == .attention ? (claudeState == .attention ? attentionAt : now) : nil
        let isChange = state != claudeState || lastActivityAt == nil
        return MascotEvents(
            claudeState: state,
            finishedAt: isFinished ? now : finishedAt,
            newMailAt: newMailAt,
            attentionAt: attention,
            lastActivityAt: isChange ? now : lastActivityAt
        )
    }

    public func notingNewMail(now: TimeInterval) -> MascotEvents {
        MascotEvents(claudeState: claudeState, finishedAt: finishedAt, newMailAt: now, attentionAt: attentionAt, lastActivityAt: now)
    }
}

/**
 * Следит за временем последнего законченного хода любой сессии. Ходы, кончившиеся до запуска WorkStation, не в счёт.
 */
public struct FinishWatch: Equatable, Sendable {
    private let isPrimed: Bool
    private let latest: Date?

    public static let initial = FinishWatch(isPrimed: false, latest: nil)

    private init(isPrimed: Bool, latest: Date?) {
        self.isPrimed = isPrimed
        self.latest = latest
    }

    /** [finishedAt] — ClaudeActivity.lastFinishedAt. @return новое состояние и кончился ли ход только что */
    public func observing(_ finishedAt: Date?) -> (watch: FinishWatch, didFinish: Bool) {
        let isNewer = finishedAt.map { finished in latest.map { finished > $0 } ?? true } ?? false
        let newest = [latest, finishedAt].compactMap { $0 }.max()
        return (FinishWatch(isPrimed: true, latest: newest), isPrimed && isNewer)
    }
}

/**
 * Состояние Claude для острова: сессия в фокусе (просит разрешения › работает › ждёт). Одна сессия давно ждёт ввода,
 * другая работает — кошечка работает.
 */
public func islandClaudeState(_ claude: ClaudeStatus?) -> SessionState? {
    claude?.activity.map { $0.focus?.state ?? $0.state }
}

/**
 * Самое срочное из того, что знает WorkStation. [isApprovalPending] — остров ждёт ответа на запрос разрешения: в это
 * время терминал молчит, и файлы сессии ещё говорят «работает».
 */
public func mascotMood(
    claude: ClaudeStatus?, status: AgentStatus, events: MascotEvents, now: TimeInterval, isApprovalPending: Bool = false
) -> MascotMood {
    let state = islandClaudeState(claude)
    var moods: [MascotMood] = [.idle]
    if state == .attention || isApprovalPending { moods.append(.attention) }
    if state == .working { moods.append(.working) }
    if let at = events.finishedAt, now - at < finishedDuration { moods.append(.finished) }
    if let at = events.newMailAt, now - at < newMailDuration { moods.append(.newMail) }
    if status.needsAttention { moods.append(.problem) }
    if let limit = claude?.fiveHourLimit, limit.usedPercent >= tiredLimitPercent { moods.append(.tired) }
    if let context = claude?.context, context.usedPercent >= tiredContextPercent { moods.append(.tired) }
    let top = moods.max() ?? .idle
    // Давно тихо — засыпает, даже уставшая или с проблемой входа: значок в строке меню о ней напомнит
    let canSleep = top == .idle || top == .tired || top == .problem
    guard canSleep, let last = events.lastActivityAt, now - last >= sleepAfter else { return top }
    return .sleeping
}
