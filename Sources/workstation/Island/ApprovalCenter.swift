import Foundation
import WorkStationKit

/** Запрос в очереди острова и когда хук перестанет ждать (тогда Claude Code или Codex спросит в терминале). */
struct PendingApproval: Equatable, Identifiable {
    let request: ApprovalRequest
    let deadline: Date

    var id: String { request.id }
}

/**
 * Запросы разрешений, которые ждут ответа в острове: принимает их от хуков через ApprovalServer и отправляет ответ
 * человека. Каждое решение — строкой в лог WorkStation: что, в каком проекте и как ответили, без самой команды.
 */
@MainActor
final class ApprovalCenter: ObservableObject {
    @Published private(set) var pending: [PendingApproval] = []
    private let socket: URL?
    private var server: ApprovalServer?

    /** [socket] nil — без сервера (демо): запросы только показываются. */
    init(socket: URL?) {
        self.socket = socket
    }

    var isRunning: Bool { server != nil }

    func start() {
        guard server == nil, let socket else { return }
        do {
            server = try ApprovalServer(socket: socket, onRequest: { [weak self] request in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.add(request) } }
            }, onGone: { [weak self] id in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.forget(id) } }
            })
        } catch {
            log("Остров: запросы разрешений недоступны — \(error.localizedDescription)")
        }
    }

    /** Выключили в настройках: висящие запросы уходят в терминал, хуки дальше спрашивают там сразу. */
    func stop() {
        pending.forEach { server?.reply($0.id, .terminal) }
        server?.stop()
        server = nil
        pending = []
    }

    func answer(_ id: String, _ decision: ApprovalDecision) {
        guard let item = pending.first(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        let what = [item.request.agentKind.displayName, item.request.summary ?? item.request.tool, item.request.project]
            .compactMap { $0 }.joined(separator: " · ")
        let text = decisionText(decision)
        // В журнал — только то, что дошло до агента: хук мог уже сдаться
        server?.reply(id, decision) { isDelivered in
            log(isDelivered ? "Остров: \(text) — \(what)" : "Остров: ответ не успел, вопрос уже в терминале — \(what)")
        }
    }

    /** Для демо и снимков: запрос без хука. */
    func show(_ request: ApprovalRequest) {
        add(request)
    }

    private func add(_ request: ApprovalRequest) {
        guard !pending.contains(where: { $0.id == request.id }) else { return }
        pending.append(PendingApproval(request: request, deadline: Date().addingTimeInterval(islandApprovalWait)))
    }

    /** Хук перестал ждать: Esc в Claude Code или Codex, таймаут — вопрос уже в терминале. */
    private func forget(_ id: String) {
        pending.removeAll { $0.id == id }
    }

    private func decisionText(_ decision: ApprovalDecision) -> String {
        switch decision {
        case .allow: return "разрешено"
        case .always: return "разрешено навсегда"
        case .deny: return "запрещено"
        case .terminal: return "отдано в терминал"
        }
    }
}
