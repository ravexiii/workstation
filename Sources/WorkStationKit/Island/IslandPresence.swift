import Foundation

// Наведение открывает остров не сразу: курсор, пролетевший к строке меню, его не дёргает
private let hoverOpenDelay: TimeInterval = 0.25
// Курсор соскользнул с края на миг — остров ещё открыт
private let leaveGrace: TimeInterval = 0.5
// Раскрытый остров — плавно; маскоту в тонком острове хватает 30 кадров; иначе — только заметить курсор и моргнуть
private let expandedPollInterval: TimeInterval = 1.0 / 60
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

    public init(isEnabled: Bool, isUserAway: Bool, isPointerInside: Bool, now: TimeInterval) {
        self.isEnabled = isEnabled
        self.isUserAway = isUserAway
        self.isPointerInside = isPointerInside
        self.now = now
    }
}

/**
 * Режим острова: выключен или никого нет — невидим; иначе тонкий у выреза; наведение (с задержкой) или щелчок
 * раскрывают его, а когда курсор ушёл — сворачивается.
 */
public struct IslandPresence: Equatable, Sendable {
    public let mode: IslandMode
    private let hoverSince: TimeInterval?
    private let leftAt: TimeInterval?

    public static let hidden = IslandPresence(mode: .hidden, hoverSince: nil, leftAt: nil)

    private init(mode: IslandMode, hoverSince: TimeInterval?, leftAt: TimeInterval?) {
        self.mode = mode
        self.hoverSince = hoverSince
        self.leftAt = leftAt
    }

    public func next(_ input: IslandInput) -> IslandPresence {
        guard input.isEnabled, !input.isUserAway else { return .hidden }
        switch mode {
        case .hidden:
            return IslandPresence(mode: .compact, hoverSince: nil, leftAt: nil)
        case .compact:
            guard input.isPointerInside else { return IslandPresence(mode: .compact, hoverSince: nil, leftAt: nil) }
            let since = hoverSince ?? input.now
            let isOpening = input.now - since >= hoverOpenDelay
            return IslandPresence(mode: isOpening ? .expanded : .compact, hoverSince: isOpening ? nil : since, leftAt: nil)
        case .expanded:
            guard !input.isPointerInside else { return IslandPresence(mode: .expanded, hoverSince: nil, leftAt: nil) }
            let left = leftAt ?? input.now
            let isFolding = input.now - left >= leaveGrace
            return IslandPresence(mode: isFolding ? .compact : .expanded, hoverSince: nil, leftAt: isFolding ? nil : left)
        }
    }

    /** Щелчок по тонкому острову раскрывает его сразу. */
    public func expandedByClick() -> IslandPresence {
        mode == .compact ? IslandPresence(mode: .expanded, hoverSince: nil, leftAt: nil) : self
    }
}

/**
 * Как часто опрашивать курсор и считать кадры маскота: часто — только когда что-то происходит рядом или маскот
 * двигается; замерший маскот вдали от курсора почти ничего не стоит.
 */
public func islandPollInterval(mode: IslandMode, isPointerNear: Bool, isMascotMoving: Bool) -> TimeInterval {
    switch mode {
    case .hidden: return hiddenPollInterval
    case .expanded: return expandedPollInterval
    case .compact: return isPointerNear || isMascotMoving ? activePollInterval : restingPollInterval
    }
}
