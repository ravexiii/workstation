import Foundation

// Письмо старше этого — уже не новость, как и в сводке острова
private let freshMailWindow: TimeInterval = 30 * 60
// Задач в ленте — не больше: круг должен проходить за полминуты
private let maxTickerTasks = 5
private let tickerPeriod: TimeInterval = 6

/** Строка ленты в левом крыле тонкого острова: письмо или задача. */
public struct IslandTickerItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mail
        case task
    }

    public let kind: Kind
    /** Отправитель или ключ задачи. */
    public let title: String
    /** Тема письма или название задачи. */
    public let detail: String

    public init(kind: Kind, title: String, detail: String) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

/**
 * Что листает лента: свежее письмо, потом задачи из первой колонки доски — там то, что в работе (так их
 * сортирует BoardMapper), поэтому название колонки не нужно.
 */
public func islandTickerItems(board: TaskBoard?, newMail: NewMail?, now: Date) -> [IslandTickerItem] {
    let mail = newMail.flatMap { mail in
        now.timeIntervalSince(mail.receivedAt) < freshMailWindow
            ? IslandTickerItem(kind: .mail, title: mail.sender, detail: mail.subject)
            : nil
    }
    let tasks = (board?.columns.first?.tasks.prefix(maxTickerTasks) ?? []).map { task in
        IslandTickerItem(kind: .task, title: task.key, detail: task.summary)
    }
    return (mail.map { [$0] } ?? []) + tasks
}

/** Какая строка ленты сейчас: каждые шесть секунд — следующая, по кругу; [time] — любые часы в секундах. */
public func islandTickerIndex(count: Int, time: TimeInterval) -> Int {
    guard count > 0 else { return 0 }
    return Int(max(0, time) / tickerPeriod) % count
}

/** Как часто ленте нужен новый кадр. */
public let islandTickerInterval = tickerPeriod
