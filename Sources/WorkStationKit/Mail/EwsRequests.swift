import Foundation

// Exchange2010_SP2 понимает любой Exchange с 2010-го; начало текста письма (Preview) — только с Exchange2013
private let baseVersion = "Exchange2010_SP2"
private let previewVersion = "Exchange2013"
// Дольше 30 минут Exchange потоковое соединение не держит — потом программа подключается заново
private let streamingConnectionMinutes = 30

/** SOAP-запросы EWS. Значения от сервера (id писем и подписок) экранируются. */
enum EwsRequest {
    /**
     * Непрочитанные во «Входящих», кроме писем по правилам [excluding]: число и самое новое письмо. Тема — по началу,
     * отправитель — по имени в поле «От» (0x0042 — PidTagSentRepresentingName). Сервер считает сам и возвращает число
     * в TotalItemsInView — письма не скачиваются и не помечаются прочитанными.
     */
    static func inboxSummary(excluding rules: MailFilterRules) -> String {
        let unread = """
            <t:IsEqualTo>
              <t:FieldURI FieldURI="message:IsRead"/>
              <t:FieldURIOrConstant><t:Constant Value="false"/></t:FieldURIOrConstant>
            </t:IsEqualTo>
            """
        let subjects = rules.subjectPrefixes.map { prefix in
            """
            <t:Not>
              <t:Contains ContainmentMode="Prefixed" ContainmentComparison="IgnoreCase">
                <t:FieldURI FieldURI="item:Subject"/>
                <t:Constant Value="\(xmlEscaped(prefix))"/>
              </t:Contains>
            </t:Not>
            """
        }
        let senders = rules.senderNameContains.map { name in
            """
            <t:Not>
              <t:Contains ContainmentMode="Substring" ContainmentComparison="IgnoreCase">
                <t:ExtendedFieldURI PropertyTag="0x0042" PropertyType="String"/>
                <t:Constant Value="\(xmlEscaped(name))"/>
              </t:Contains>
            </t:Not>
            """
        }
        let conditions = [unread] + subjects + senders
        let restriction = conditions.count == 1 ? unread : "<t:And>\(conditions.joined())</t:And>"
        return envelope(version: baseVersion, body: """
            <m:FindItem Traversal="Shallow">
              <m:ItemShape>
                <t:BaseShape>IdOnly</t:BaseShape>
                <t:AdditionalProperties>
                  <t:FieldURI FieldURI="item:Subject"/>
                  <t:FieldURI FieldURI="item:DateTimeReceived"/>
                  <t:FieldURI FieldURI="message:From"/>
                </t:AdditionalProperties>
              </m:ItemShape>
              <m:IndexedPageItemView MaxEntriesReturned="1" Offset="0" BasePoint="Beginning"/>
              <m:Restriction>\(restriction)</m:Restriction>
              <m:SortOrder>
                <t:FieldOrder Order="Descending"><t:FieldURI FieldURI="item:DateTimeReceived"/></t:FieldOrder>
              </m:SortOrder>
              <m:ParentFolderIds>
                <t:DistinguishedFolderId Id="inbox"/>
              </m:ParentFolderIds>
            </m:FindItem>
            """)
    }

    /** Начало текста письма (до 255 символов). GetItem письмо прочитанным не помечает. */
    static func preview(itemId: String) -> String {
        envelope(version: previewVersion, body: """
            <m:GetItem>
              <m:ItemShape>
                <t:BaseShape>IdOnly</t:BaseShape>
                <t:AdditionalProperties><t:FieldURI FieldURI="item:Preview"/></t:AdditionalProperties>
              </m:ItemShape>
              <m:ItemIds><t:ItemId Id="\(xmlEscaped(itemId))"/></m:ItemIds>
            </m:GetItem>
            """)
    }

    /** Подписка на изменения во «Входящих»: новое письмо, прочитано, удалено, перемещено. */
    static let subscribe = envelope(version: baseVersion, body: """
        <m:Subscribe>
          <m:StreamingSubscriptionRequest>
            <t:FolderIds><t:DistinguishedFolderId Id="inbox"/></t:FolderIds>
            <t:EventTypes>
              <t:EventType>NewMailEvent</t:EventType>
              <t:EventType>CreatedEvent</t:EventType>
              <t:EventType>DeletedEvent</t:EventType>
              <t:EventType>ModifiedEvent</t:EventType>
              <t:EventType>MovedEvent</t:EventType>
              <t:EventType>CopiedEvent</t:EventType>
            </t:EventTypes>
          </m:StreamingSubscriptionRequest>
        </m:Subscribe>
        """)

    /** Одно долгое соединение, по которому сервер присылает события подписки. */
    static func streamingEvents(subscriptionId: String) -> String {
        envelope(version: baseVersion, body: """
            <m:GetStreamingEvents>
              <m:SubscriptionIds><t:SubscriptionId>\(xmlEscaped(subscriptionId))</t:SubscriptionId></m:SubscriptionIds>
              <m:ConnectionTimeout>\(streamingConnectionMinutes)</m:ConnectionTimeout>
            </m:GetStreamingEvents>
            """)
    }
}

private func envelope(version: String, body: String) -> String {
    """
    <?xml version="1.0" encoding="utf-8"?>
    <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
    xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
    xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
      <soap:Header>
        <t:RequestServerVersion Version="\(version)"/>
      </soap:Header>
      <soap:Body>
    \(body)
      </soap:Body>
    </soap:Envelope>
    """
}

private func xmlEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}
