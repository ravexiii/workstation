import Foundation

// Наведение открывает остров не сразу: курсор, пролетевший к строке меню, его не дёргает
private let hoverOpenDelay: TimeInterval = 0.25
// Курсор соскользнул с края на миг — остров ещё открыт
private let leaveGrace: TimeInterval = 0.5
// Рядом с островом или пока он раскрыт — часто, чтобы наведение ощущалось сразу; иначе — только заметить курсор
private let activePollInterval: TimeInterval = 1.0 / 30
private let restingPollInterval: TimeInterval = 1.0 / 6
// Остров спрятан, потому что за Mac никого: хватит раз в секунду заметить, что человек вернулся
private let hiddenPollInterval: TimeInterval = 1

/** Что творится вокруг острова на этом шаге; [now] — монотонное время в секундах. */
public struct IslandInput: Equatable, Sendable {
    public let isEnabled: Bool
    /** За Mac давно никого: ни мыши, ни клавиатуры. */
    public let isUserAway: Bool
    public let isPointerInside: Bool
    public let now: TimeInterval
    /** Свежие оповещения от самого срочного — из freshIslandAlerts. */
    public let alerts: [IslandAlert]
    /** Claude ждёт ответа на запрос разрешения прямо в острове. */
    public let hasApproval: Bool
    /** У выреза свой остров у другой программы — из isNotchTakenByOtherApp. */
    public let isNotchTaken: Bool

    public init(
        isEnabled: Bool, isUserAway: Bool, isPointerInside: Bool, now: TimeInterval,
        alerts: [IslandAlert] = [], hasApproval: Bool = false, isNotchTaken: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.isUserAway = isUserAway
        self.isPointerInside = isPointerInside
        self.now = now
        self.alerts = alerts
        self.hasApproval = hasApproval
        self.isNotchTaken = isNotchTaken
    }
}

/**
 * Режим острова: выключен или никого нет — невидим; иначе тонкий у выреза; наведение (с задержкой) или щелчок
 * раскрывают его, а когда курсор ушёл — сворачивается. Оповещение раскрывает его само, но не перебивает открытую
 * сводку — и считается увиденным; закрытое щелчком не всплывает снова, пока оно свежее. Пока за Mac никого или
 * вырез занят чужим островом, остров спрятан и раскрывается только запросом разрешения.
 */
public struct IslandPresence: Equatable, Sendable {
    public let mode: IslandMode
    /** Оповещение на экране — только в режиме alert. */
    public let alert: IslandAlert?
    /** Закрытые щелчком и увиденные в сводке — пока они свежие; устаревшие забываются сами. */
    private let seen: Set<IslandAlert>
    private let hoverSince: TimeInterval?
    private let leftAt: TimeInterval?

    public static let hidden = IslandPresence(mode: .hidden, alert: nil, seen: [], hoverSince: nil, leftAt: nil)

    private init(mode: IslandMode, alert: IslandAlert?, seen: Set<IslandAlert>, hoverSince: TimeInterval?, leftAt: TimeInterval?) {
        self.mode = mode
        self.alert = alert
        self.seen = seen
        self.hoverSince = hoverSince
        self.leftAt = leftAt
    }

    public func next(_ input: IslandInput) -> IslandPresence {
        let fresh = Set(input.alerts)
        // Открытая сводка уже показывает то же самое — после неё оповещение не всплывает
        let seen = mode == .expanded ? fresh : self.seen.intersection(fresh)
        let state = IslandPresence(mode: mode, alert: nil, seen: seen, hoverSince: hoverSince, leftAt: leftAt)
        guard input.isEnabled else { return state.moving(to: .hidden) }
        // Запрос разрешения ждёт человека: поверх всего, даже открытой сводки, и когда за Mac никого
        if input.hasApproval { return state.moving(to: .approval) }
        let alert = input.alerts.first { !seen.contains($0) }
        // Вырез у чужого острова: и наведение, и сводка — его; наш только спрашивает разрешение и снова прячется
        guard !input.isUserAway && !input.isNotchTaken || alert?.kind == .permission else { return state.moving(to: .hidden) }
        if let alert, mode != .expanded {
            return IslandPresence(mode: .alert, alert: alert, seen: seen, hoverSince: nil, leftAt: nil)
        }
        return state.following(input)
    }

    /** Наведение и уход курсора, когда оповещений нет. */
    private func following(_ input: IslandInput) -> IslandPresence {
        switch mode {
        case .hidden:
            return moving(to: .compact)
        case .alert, .approval:
            // Оповещение кончилось или на запрос ответили: курсор на острове — пусть остаётся сводка
            return moving(to: input.isPointerInside ? .expanded : .compact)
        case .compact:
            guard input.isPointerInside else { return moving(to: .compact) }
            let since = hoverSince ?? input.now
            let isOpening = input.now - since >= hoverOpenDelay
            return isOpening ? moving(to: .expanded) : moving(to: .compact, hoverSince: since)
        case .expanded:
            guard !input.isPointerInside else { return moving(to: .expanded) }
            let left = leftAt ?? input.now
            return input.now - left >= leaveGrace ? moving(to: .compact) : moving(to: .expanded, leftAt: left)
        }
    }

    /** Щелчок по тонкому острову раскрывает его сразу. */
    public func expandedByClick() -> IslandPresence {
        mode == .compact ? moving(to: .expanded) : self
    }

    /** Щелчок по оповещению: остров сворачивается, и это оповещение больше не всплывёт. */
    public func dismissingAlert() -> IslandPresence {
        guard mode == .alert, let alert else { return self }
        return IslandPresence(mode: .compact, alert: nil, seen: seen.union([alert]), hoverSince: nil, leftAt: nil)
    }

    /** Экран заблокирован или уснул: остров прячется, но помнит, что вы уже закрыли. */
    public func hiding() -> IslandPresence {
        moving(to: .hidden)
    }

    private func moving(to mode: IslandMode, hoverSince: TimeInterval? = nil, leftAt: TimeInterval? = nil) -> IslandPresence {
        IslandPresence(mode: mode, alert: nil, seen: seen, hoverSince: hoverSince, leftAt: leftAt)
    }
}

/**
 * Как часто опрашивать курсор и считать кадры кошечки: часто — только когда курсор рядом или кошечка двигается
 * ([mascotFrameInterval]; nil — стоит); замершая кошечка вдали от курсора почти ничего не стоит.
 */
public func islandPollInterval(mode: IslandMode, isPointerNear: Bool, mascotFrameInterval: TimeInterval?) -> TimeInterval {
    guard mode != .hidden else { return hiddenPollInterval }
    let base = mode == .expanded || isPointerNear ? activePollInterval : restingPollInterval
    return min(base, mascotFrameInterval ?? base)
}
