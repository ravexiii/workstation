import Foundation

/** Письмо для превью в острове и всплывашки на LCD. */
public struct NewMail: Equatable, Sendable {
    public let sender: String
    public let subject: String
    public let receivedAt: Date
    /** Начало текста; nil — получить не удалось или письмо без текста. */
    public let preview: String?
    public let link: MailMessageLink?

    public init(sender: String, subject: String, receivedAt: Date, preview: String?, link: MailMessageLink? = nil) {
        self.sender = sender
        self.subject = subject
        self.receivedAt = receivedAt
        self.preview = preview
        self.link = link
    }
}

/** Всё, что MailMonitor нужно от почты, — отдельно, чтобы проверить его без сети. */
protocol MailService: Sendable {
    func inboxSummary(_ settings: MailSettings, password: String, excluding rules: MailFilterRules) async throws -> InboxSummary
    func preview(itemId: String, _ settings: MailSettings, password: String) async throws -> String?
    func subscribe(_ settings: MailSettings, password: String) async throws -> String
    /** Держит поток событий «Входящих», пока сервер его не закроет; [onChange] — на каждую пачку событий. */
    func streamChanges(
        subscriptionId: String,
        _ settings: MailSettings,
        password: String,
        onChange: @escaping @Sendable () async -> Void
    ) async throws
}

struct EwsMailService: MailService {
    let session: URLSession

    func inboxSummary(_ settings: MailSettings, password: String, excluding rules: MailFilterRules) async throws -> InboxSummary {
        try await client(settings, password).inboxSummary(excluding: rules)
    }

    func preview(itemId: String, _ settings: MailSettings, password: String) async throws -> String? {
        try await client(settings, password).preview(itemId: itemId)
    }

    func subscribe(_ settings: MailSettings, password: String) async throws -> String {
        try await client(settings, password).subscribe()
    }

    func streamChanges(
        subscriptionId: String,
        _ settings: MailSettings,
        password: String,
        onChange: @escaping @Sendable () async -> Void
    ) async throws {
        try await client(settings, password).streamChanges(subscriptionId: subscriptionId, onChange: onChange)
    }

    private func client(_ settings: MailSettings, _ password: String) -> MailClient {
        MailClient(settings: settings, password: password, session: session)
    }
}

extension MailError {
    /** Отказ или неподтверждённый вход: такое повторять с тем же паролем нельзя. */
    var isLoginFailure: Bool {
        switch self {
        case .loginRejected, .loginUnconfirmed: return true
        default: return false
        }
    }
}
