import AppKit
import Combine
import SwiftUI
import WorkStationKit

// Панель — islandPanelSize; всё прозрачное в ней пропускает щелчки
private let panelSize = NSSize(width: islandPanelSize.width, height: islandPanelSize.height)
// Курсор ближе этого к острову — опрос частый, чтобы наведение ощущалось сразу (сама частота — islandPollInterval)
private let nearZone: CGFloat = 120
// Ни мыши, ни клавиатуры столько времени — за Mac никого, остров прячется
private let awayAfter: TimeInterval = 3 * 60
private let growAnimation = Animation.spring(response: 0.45, dampingFraction: 0.72)
private let shrinkAnimation = Animation.timingCurve(0.45, 0, 0.2, 1, duration: 0.3)
private let reducedAnimation = Animation.easeInOut(duration: 0.2)
// Кошечка спускается за работой и забирается обратно не спеша — как кошка
private let moodAnimation = Animation.easeInOut(duration: 0.6)
// Не занят ли вырез чужим островом — список окон раз в пару секунд: дешевле, чем на каждом шаге опроса
private let notchCheckInterval: TimeInterval = 2

/** Почему остров на паузе: блокировка и сон экрана приходят отдельно и снимаются каждый своим событием. */
private enum PauseReason {
    case locked
    case asleep
}

/** Что делают щелчки по острову и строкам сводки. */
struct IslandActions {
    /** Щелчок по самому острову: тонкий — раскрыть, оповещение — выполнить и скрыть. */
    let tap: () -> Void
    let openClaude: () -> Void
    let preview: (IslandPreview?) -> Void
    let open: (IslandPreview) -> Void
    let openTask: (String) -> Void
    let openMessage: (MailMessageLink) -> Void
    /** Ответ на запрос разрешения. */
    let answer: (String, ApprovalDecision) -> Void
}

/**
 * Остров у выреза: держит панель на нужном экране, по курсору решает, тонкий остров или раскрытый, и переводит
 * то, что знает AppModel, в настроение маскота. Опрос курсора не требует разрешений «Универсального доступа».
 * Выключен в настройках или экран заблокирован — таймера нет совсем.
 */
@MainActor
final class IslandController {
    private let model: AppModel
    private let window: MainWindow?
    private let state: IslandState
    private let panel = IslandPanel(contentSize: panelSize)
    private let engine = MascotEngine()
    private let approvals: ApprovalCenter
    private var presence = IslandPresence.hidden
    private var events = MascotEvents.none
    private var finishWatch = FinishWatch.initial
    private var settings: IslandSettings
    private var screen: NSScreen?
    private var timer: Timer?
    private var pollInterval: TimeInterval = 0
    private var pauseReasons: Set<PauseReason> = []
    private var isNotchTaken = false
    private var notchCheckedAt = -TimeInterval.infinity
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    /** [approvalSocket] — сокет для хуков Claude Code; nil — без ответов на разрешения (демо). */
    init(model: AppModel, window: MainWindow?, approvalSocket: URL?) {
        self.model = model
        self.window = window
        approvals = ApprovalCenter(socket: approvalSocket)
        settings = model.islandSettings
        state = IslandState(geometry: IslandGeometry(screenWidth: 0, safeAreaTop: 0, auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, menuBarHeight: 0))
        let root = IslandView(state: state, model: model, actions: makeActions())
        panel.contentView = FirstClickHostingView(rootView: root)
        observeModel()
        observeSystem()
        relocate()
        applySettings(settings)
    }

    /** Что сейчас на экране — для лога демо. */
    var mode: IslandMode { state.mode }

    // MARK: - Настройки и экран

    private func applySettings(_ newSettings: IslandSettings) {
        let isDisplayChanged = newSettings.display != settings.display
        settings = newSettings
        if isDisplayChanged { relocate() }
        if settings.isEnabled && settings.answersPermissions { approvals.start() } else { approvals.stop() }
        guard settings.isEnabled, pauseReasons.isEmpty else {
            stopPolling()
            apply(presence.hiding())
            panel.orderOut(nil)
            return
        }
        panel.orderFrontRegardless()
        startPolling(interval: islandPollInterval(mode: state.mode, isPointerNear: true, mascotFrameInterval: nil))
        // Первый шаг — сразу: остров не должен ждать тика, чтобы появиться
        tick()
    }

    /** Экран по настройке; подключили или сняли монитор, закрыли крышку — пересчитываем. */
    private func relocate(pointer: NSPoint = NSEvent.mouseLocation) {
        let screens = NSScreen.screens
        let candidates = screens.map { IslandScreenCandidate(hasNotch: $0.safeAreaInsets.top > 0, containsPointer: screenContains($0.frame, pointer)) }
        guard let index = islandScreenIndex(settings.display, screens: candidates) else { return }
        let target = screens[index]
        screen = target
        let frame = target.frame
        let geometry = IslandGeometry(
            screenWidth: frame.width,
            safeAreaTop: target.safeAreaInsets.top,
            auxiliaryLeftWidth: target.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: target.auxiliaryTopRightArea?.width,
            menuBarHeight: frame.maxY - target.visibleFrame.maxY
        )
        if geometry != state.geometry { state.geometry = geometry }
        // Другой экран — у его выреза свои соседи: проверить на следующем шаге, а не через пару секунд
        notchCheckedAt = -TimeInterval.infinity
        panel.setFrame(NSRect(x: frame.midX - panelSize.width / 2, y: frame.maxY - panelSize.height, width: panelSize.width, height: panelSize.height), display: true)
        updateMascotCenter()
    }

    private func updateMascotCenter() {
        guard let frame = screen?.frame else { return }
        state.mascotScreenCenter = state.layout.mascotScreenCenter(centerX: frame.midX, top: frame.maxY)
    }

    // MARK: - Опрос курсора

    private func startPolling(interval: TimeInterval) {
        guard pauseReasons.isEmpty, settings.isEnabled else { return }
        guard timer == nil || interval != pollInterval else { return }
        timer?.invalidate()
        pollInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Таймер на главном цикле — уже на главном потоке
            MainActor.assumeIsolated { self?.tick() }
        }
        // Небольшой допуск: macOS будит процесс реже, объединяя наши пробуждения с чужими
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        // Запросы разрешений могут вызвать шаг через главную очередь даже при остановленном таймере.
        guard settings.isEnabled, pauseReasons.isEmpty else { return }
        let pointer = NSEvent.mouseLocation
        if settings.display == .pointer, presence.mode != .expanded, !(screen.map { screenContains($0.frame, pointer) } ?? false) {
            relocate(pointer: pointer)
        }
        guard let frame = screen?.frame else { return }
        let now = islandClock()
        updateNotchNeighbors(now: now)
        let hover = state.layout.hoverFrame(centerX: frame.midX, top: frame.maxY)
        apply(presence.next(IslandInput(
            isEnabled: settings.isEnabled,
            isUserAway: secondsSinceLastInput() > awayAfter,
            isPointerInside: hover.contains(pointer),
            now: now,
            alerts: freshIslandAlerts(events: events, kinds: settings.alerts, now: now),
            hasApproval: state.approval != nil,
            isNotchTaken: settings.yieldsNotch && isNotchTaken
        )))
        updateMood(now: now)
        updateEar()
        updateTicker()
        let mascotFrameInterval = stepMascot(now: now, pointer: pointer)
        let active = state.layout.hoverFrame(centerX: frame.midX, top: frame.maxY)
        let isOverIsland = state.mode != .hidden && active.contains(pointer)
        if panel.ignoresMouseEvents == isOverIsland { panel.ignoresMouseEvents = !isOverIsland }
        let isNear = active.insetBy(dx: -nearZone, dy: -nearZone).contains(pointer)
        startPolling(interval: islandPollInterval(mode: state.mode, isPointerNear: isNear, mascotFrameInterval: mascotFrameInterval))
    }

    /** Новый кадр кошечки — если он изменился. @return через сколько нужен следующий; nil — замерла */
    private func stepMascot(now: TimeInterval, pointer: CGPoint) -> TimeInterval? {
        guard state.mode != .hidden else { return nil }
        let (frame, frameInterval) = engine.step(MascotInput(
            now: now,
            pointer: pointer,
            mascotCenter: state.mascotScreenCenter,
            mood: state.mood,
            moodStartedAt: state.moodStartedAt,
            isReduceMotion: state.isReduceMotion
        ))
        state.mascot.show(frame)
        return frameInterval
    }

    private func apply(_ next: IslandPresence) {
        let previous = presence
        presence = next
        guard next.mode != previous.mode || next.alert != previous.alert else { return }
        let isGrowing = rank(next.mode) >= rank(previous.mode)
        let animation = state.isReduceMotion ? reducedAnimation : (isGrowing ? growAnimation : shrinkAnimation)
        withAnimation(animation) {
            if next.mode != .expanded, state.preview != nil { state.preview = nil }
            state.mode = next.mode
            state.alert = next.alert
        }
        // Чужой остров на том же уровне окон мог оказаться поверх — запрос разрешения должен быть виден
        if settings.yieldsNotch && isNotchTaken, next.mode == .alert || next.mode == .approval { panel.orderFrontRegardless() }
        updateMascotCenter()
    }

    /**
     * Чужой остров у выреза (NotchNook, Boring Notch…) — уступаем ему место: см. IslandInput.isNotchTaken. Список окон
     * с их рамками и владельцами macOS отдаёт без разрешения «Запись экрана».
     */
    private func updateNotchNeighbors(now: TimeInterval) {
        guard now - notchCheckedAt >= notchCheckInterval, let screen, let primary = NSScreen.screens.first else { return }
        notchCheckedAt = now
        let notch = IslandLayout(geometry: state.geometry, mode: .hidden).frame(centerX: screen.frame.midX, top: screen.frame.maxY)
        // Из AppKit (y вверх от низа главного экрана) в CG (y вниз от его верха)
        let notchInWindowList = CGRect(x: notch.minX, y: primary.frame.maxY - notch.maxY, width: notch.width, height: notch.height)
        let isTaken = isNotchTakenByOtherApp(
            windows: onScreenWindows(), notch: notchInWindowList, screenWidth: screen.frame.width, ownPID: getpid()
        )
        guard isTaken != isNotchTaken else { return }
        isNotchTaken = isTaken
        model.show(isNotchTaken: isTaken)
    }

    private func onScreenWindows() -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) })
            else { return nil }
            return ScreenWindow(
                ownerPID: pid, ownerName: info[kCGWindowOwnerName as String] as? String ?? "", layer: layer, bounds: bounds,
                alpha: info[kCGWindowAlpha as String] as? Double ?? 1
            )
        }
    }

    private func rank(_ mode: IslandMode) -> Int {
        switch mode {
        case .hidden: return 0
        case .compact: return 1
        case .alert: return 2
        case .expanded: return 3
        case .approval: return 4
        }
    }

    private func updateMood(now: TimeInterval) {
        let mood = mascotMood(claude: model.claude, status: model.status, events: events, now: now, isApprovalPending: state.approval != nil)
        guard mood != state.mood else { return }
        // Взялась за работу — спустилась и крупнее, задремала — подвинулась под «z»: остров и кошечка меняются плавно
        if state.layout(mood: mood) != state.layout {
            withAnimation(state.isReduceMotion ? reducedAnimation : moodAnimation) { state.mood = mood }
            updateMascotCenter()
        } else {
            state.mood = mood
        }
        state.moodStartedAt = now
    }

    /** Ушко шире, пока Claude занят; меняется плавно, как и сам остров. */
    private func updateEar() {
        let isLive = isIslandEarLive(model.claude?.activity?.focus, now: Date())
        guard isLive != state.isEarLive else { return }
        withAnimation(state.isReduceMotion ? reducedAnimation : growAnimation) { state.isEarLive = isLive }
    }

    /** Лента появляется, когда есть задачи или свежее письмо, шириной по самой длинной строке, и уходит, когда листать нечего. */
    private func updateTicker() {
        let items = islandTickerItems(board: model.taskBoard, newMail: model.lastNewMail, now: Date())
        let width = islandTickerContentWidth(items, isSingleLine: !state.geometry.hasNotch)
        guard abs(width - state.tickerWidth) >= 1 else { return }
        withAnimation(state.isReduceMotion ? reducedAnimation : moodAnimation) { state.tickerWidth = width }
        updateMascotCenter()
    }

    private func secondsSinceLastInput() -> TimeInterval {
        // kCGAnyInputEventType: мышь, клавиатура, трекпад — без разрешений
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    // MARK: - Подписки

    private func observeModel() {
        model.$claude
            .sink { [weak self] status in
                guard let self else { return }
                let (watch, didFinish) = finishWatch.observing(status?.activity?.lastFinishedAt)
                finishWatch = watch
                events = events.noting(claudeState: islandClaudeState(status), didFinish: didFinish, now: islandClock())
            }
            .store(in: &subscriptions)
        model.$lastNewMail
            .dropFirst()
            .compactMap { $0 }
            .sink { [weak self] _ in
                guard let self else { return }
                events = events.notingNewMail(now: islandClock())
            }
            .store(in: &subscriptions)
        approvals.$pending
            .sink { [weak self] pending in
                guard let self else { return }
                state.approval = pending.first
                state.queuedApprovals = max(0, pending.count - 1)
                // Карточка — сразу, не дожидаясь опроса: он бывает раз в секунду
                DispatchQueue.main.async { MainActor.assumeIsolated { self.tick() } }
            }
            .store(in: &subscriptions)
        model.$islandSettings
            .removeDuplicates()
            .sink { [weak self] newSettings in
                guard let self, newSettings != settings else { return }
                applySettings(newSettings)
            }
            .store(in: &subscriptions)
    }

    /** Экран уснул или заблокирован — ни таймера, ни острова; проснулся — всё обратно. */
    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.pause(.asleep) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.resume(.asleep) }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.pause(.locked) }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.resume(.locked) }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.relocate() }
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) {
            $0.state.isReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping (IslandController) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    private func pause(_ reason: PauseReason) {
        pauseReasons.insert(reason)
        stopPolling()
        panel.orderOut(nil)
        apply(presence.hiding())
        // Таймер стоит — некому вернуть щелчки окнам под островом, поэтому сразу
        panel.ignoresMouseEvents = true
    }

    /** Снова за работу, когда сняты все причины паузы: проснулся, но ещё заблокирован — ждём разблокировки. */
    private func resume(_ reason: PauseReason) {
        guard pauseReasons.remove(reason) != nil, pauseReasons.isEmpty, settings.isEnabled else { return }
        relocate()
        panel.orderFrontRegardless()
        startPolling(interval: islandPollInterval(mode: state.mode, isPointerNear: true, mascotFrameInterval: nil))
        tick()
    }

    // MARK: - Действия

    private func makeActions() -> IslandActions {
        IslandActions(
            tap: { [weak self] in self?.handleTap() },
            openClaude: { [weak self] in self?.openWindow(at: .claude) },
            preview: { [weak self] in self?.showPreview($0) },
            open: { [weak self] in self?.openDestination($0) },
            openTask: { [weak self] key in
                guard let self, presence.mode == .expanded, state.preview == .board else { return }
                model.openTask(key)
            },
            openMessage: { [weak self] link in
                guard let self, presence.mode == .expanded, state.preview == .mail else { return }
                model.openMessage(link)
            },
            answer: { [weak self] id, decision in self?.approvals.answer(id, decision) }
        )
    }

    private func showPreview(_ destination: IslandPreview?) {
        if presence.alert?.kind == .newMail, destination == .mail {
            apply(presence.dismissingAlert().expandedByClick())
        }
        guard presence.mode == .expanded else { return }
        withAnimation(state.isReduceMotion ? reducedAnimation : growAnimation) {
            state.preview = destination
        }
        updateMascotCenter()
    }

    private func openDestination(_ destination: IslandPreview) {
        // Если во время удержания появился запрос разрешения, прежняя строка уже не активна.
        if presence.alert?.kind == .newMail, destination == .mail {
            apply(presence.dismissingAlert())
        } else {
            guard presence.mode == .expanded, state.preview == nil || state.preview == destination else { return }
            if state.preview != nil { showPreview(nil) }
        }
        switch destination {
        case .mail:
            if model.isMailConnected { model.openMailInBrowser() } else { openWindow(at: .mail) }
        case .board:
            if model.isBoardConfigured { model.openBoardInBrowser() } else { openWindow(at: .settings) }
        }
    }

    private func handleTap() {
        switch presence.mode {
        case .compact:
            apply(presence.expandedByClick())
        case .alert:
            apply(presence.dismissingAlert())
        case .hidden, .expanded, .approval:
            // Карточку запроса закрывают только её кнопки — не промах мимо них
            break
        }
    }

    #if DEBUG
    /** Демо: запрос разрешения без хука — кнопки только закрывают карточку. */
    func showDemoApproval(_ request: ApprovalRequest) {
        approvals.show(request)
    }
    #endif

    private func openWindow(at section: AppSection) {
        model.section = section
        window?.show()
    }
}
