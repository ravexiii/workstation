import AppKit
import WorkStationKit

/** Что остров показывает сейчас — общее для IslandController и видов острова. */
@MainActor
final class IslandState: ObservableObject {
    @Published var geometry: IslandGeometry
    @Published var mode = IslandMode.hidden
    @Published var preview: IslandPreview?
    /** Оповещение, раскрывшее остров; есть только в режиме alert. */
    @Published var alert: IslandAlert?
    /** Claude занят — правое ушко шире: что он делает, таймер, лимиты. */
    @Published var isEarLive = false
    /** Ширина ленты слева от выреза под её самую длинную строку; 0 — листать нечего. */
    @Published var tickerWidth: CGFloat = 0
    /** Запрос разрешения на карточке — первый в очереди — и сколько ещё ждут. */
    @Published var approval: PendingApproval?
    @Published var queuedApprovals = 0
    @Published var mood = MascotMood.idle
    /** Когда началось нынешнее настроение — от этого считаются прыжки и подскоки. */
    @Published var moodStartedAt: TimeInterval = 0
    /** Кадры маскота — отдельно: на каждый кадр перерисовывается только он, а не весь остров. */
    let mascot = MascotModel()
    /** Середина маскота на экране — от неё он смотрит на курсор. Меняется вместе с режимом и экраном. */
    var mascotScreenCenter = CGPoint.zero
    /** «Уменьшение движения» в Универсальном доступе: маскот не прыгает. */
    var isReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init(geometry: IslandGeometry) {
        self.geometry = geometry
    }

    var layout: IslandLayout {
        layout(mood: mood)
    }

    /** Каким станет остров с таким настроением кошечки: за работой она висит под лентой и крупнее, иначе сидит внутри. */
    func layout(mood: MascotMood) -> IslandLayout {
        IslandLayout(
            geometry: geometry, mode: mode, isEarLive: isEarLive,
            approvalLines: approval.map { approvalCardLines($0.request) } ?? 1,
            mood: mood, tickerWidth: tickerWidth, showsPreview: preview != nil
        )
    }
}

/** Монотонное время для острова: не прыгает, если часы Mac перевели. */
func islandClock() -> TimeInterval {
    ProcessInfo.processInfo.systemUptime
}
