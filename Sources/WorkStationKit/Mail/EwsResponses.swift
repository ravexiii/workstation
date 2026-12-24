import Foundation

private let eventElements: Set<String> = [
    "NewMailEvent", "CreatedEvent", "DeletedEvent", "ModifiedEvent", "MovedEvent", "CopiedEvent",
]
// Подписка истекла или сервер её забыл (перезапуск) — нужна новая, а не повтор той же
private let expiredSubscriptionCodes: Set<String> = [
    "ErrorSubscriptionNotFound", "ErrorInvalidSubscription", "ErrorExpiredSubscription",
]
private let closingEnvelopeTag = Data("Envelope>".utf8)
private let maxClosingTagLength = 32

/** Письмо во «Входящих» — столько, сколько нужно для всплывашки. */
struct InboxItem: Equatable, Sendable {
    let id: String
    let sender: String
    let subject: String
    let receivedAt: Date
    // До Exchange 2013 у OWA другой идентификатор, обычный ItemId не откроет письмо.
    var supportsOwaItemId = true
}

/** Непрочитанные без Jira: сколько их и какое самое новое. */
struct InboxSummary: Equatable, Sendable {
    let unreadCount: Int
    let newest: InboxItem?
}

/**
 * Любой ответ EWS: FindItem, GetItem, Subscribe или конверт из потока GetStreamingEvents. Разбирается только
 * то, что нужно программе, без полного SOAP. Имена элементов без префиксов: у Exchange разных версий они разные.
 */
final class EwsResponse: NSObject, XMLParserDelegate {
    private(set) var responseClass: String?
    private(set) var responseCode: String?
    private(set) var totalItemsInView: Int?
    private(set) var subscriptionId: String?
    private(set) var connectionStatus: String?
    private(set) var preview: String?
    private(set) var eventCount = 0
    private var messageText: String?
    private var faultString: String?
    private var itemId: String?
    private var serverMajorVersion: Int?
    private var subject: String?
    private var sender: String?
    private var receivedAt: String?
    private var isInFrom = false
    private var text = ""

    init(_ data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        parser.parse()
    }

    /** Ответила ли вообще почта, а не прокси или страница входа. */
    var isEws: Bool { responseClass != nil || faultString != nil }

    var error: MailError? {
        if let faultString { return .server(displaySafe(faultString)) }
        guard responseClass == "Error" else { return nil }
        if let responseCode, expiredSubscriptionCodes.contains(responseCode) { return .subscriptionExpired }
        return .server(displaySafe(messageText ?? responseCode ?? "без описания"))
    }

    /** Первое письмо ответа; без темы или отправителя — с пустой строкой, без даты — не письмо. */
    var firstItem: InboxItem? {
        guard let itemId, let receivedAt = receivedAt.flatMap(parseEwsDate) else { return nil }
        return InboxItem(id: itemId, sender: sender ?? "", subject: subject ?? "", receivedAt: receivedAt,
                         supportsOwaItemId: serverMajorVersion.map { $0 >= 15 } ?? true)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if elementName.hasSuffix("ResponseMessage") { responseClass = attributes["ResponseClass"] }
        if eventElements.contains(elementName) { eventCount += 1 }
        switch elementName {
        case "ServerVersionInfo": serverMajorVersion = attributes["MajorVersion"].flatMap { Int($0) }
        case "RootFolder": totalItemsInView = attributes["TotalItemsInView"].flatMap { Int($0) }
        case "ItemId" where itemId == nil: itemId = attributes["Id"]
        case "From": isInFrom = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "ResponseCode": responseCode = value
        case "MessageText": messageText = value
        case "faultstring": faultString = value
        case "SubscriptionId" where subscriptionId == nil: subscriptionId = value
        case "ConnectionStatus": connectionStatus = value
        case "Preview" where preview == nil: preview = value
        case "Subject" where subject == nil: subject = value
        case "DateTimeReceived" where receivedAt == nil: receivedAt = value
        case "Name" where isInFrom && sender == nil: sender = value
        case "From": isInFrom = false
        default: break
        }
        text = ""
    }
}

/** 2026-10-09T14:42:00Z, иногда с долями секунды. */
private func parseEwsDate(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text)
}

/**
 * Поток GetStreamingEvents — SOAP-конверты подряд без разделителей: режем по закрывающему тегу Envelope
 * (с любым префиксом — s:, soap: или без него).
 */
struct EnvelopeSplitter {
    private var buffer = Data()

    /** Сколько накоплено без конца конверта. */
    var bufferedBytes: Int { buffer.count }

    /** @return конверт целиком, если этим байтом он закончился */
    mutating func append(_ byte: UInt8) -> Data? {
        buffer.append(byte)
        guard byte == UInt8(ascii: ">"), buffer.count > closingEnvelopeTag.count, buffer.suffix(closingEnvelopeTag.count) == closingEnvelopeTag,
              isClosingTag() else { return nil }
        // XMLParser не примет перевод строки перед <?xml — он остаётся от предыдущего конверта
        let envelope = Data(buffer.drop { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
        buffer = Data()
        return envelope
    }

    /** </s:Envelope>, а не <Envelope> или текст, оканчивающийся на «Envelope>». */
    private func isClosingTag() -> Bool {
        let tagEnd = buffer.endIndex - closingEnvelopeTag.count
        let searchStart = max(buffer.startIndex, tagEnd - maxClosingTagLength)
        guard let open = buffer[searchStart..<tagEnd].lastIndex(of: UInt8(ascii: "<")) else { return false }
        let prefix = buffer[(open + 1)..<tagEnd]
        guard prefix.first == UInt8(ascii: "/") else { return false }
        return prefix.dropFirst().allSatisfy { $0 == UInt8(ascii: ":") || ($0 >= 0x30 && $0 <= 0x7A) }
    }
}
