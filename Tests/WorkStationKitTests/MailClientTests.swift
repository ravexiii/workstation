import XCTest
@testable import WorkStationKit

final class MailClientTests: XCTestCase {
    private let client = MailClient(
        settings: MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "CORP\\me"),
        password: "pa:ss",
        session: .stubbed()
    )

    override func tearDown() {
        StubUrlProtocol.handler = nil
        super.tearDown()
    }

    func testAsksEwsForUnreadInboxCountWithoutJira() async throws {
        var captured: URLRequest?
        StubUrlProtocol.handler = { request in
            captured = request
            return (200, findItemResponse(total: 7))
        }

        let count = try await client.unreadCount(excluding: .jiraNotifications)

        XCTAssertEqual(count, 7)
        XCTAssertEqual(captured?.url?.absoluteString, "https://mail.example/EWS/Exchange.asmx")
        XCTAssertEqual(captured?.httpMethod, "POST")
        XCTAssertNil(captured?.value(forHTTPHeaderField: "Authorization"), "пароль уходит, только когда сервер его попросит")
        let body = String(decoding: try XCTUnwrap(requestBody(captured)), as: UTF8.self)
        XCTAssertTrue(body.contains(#"<t:DistinguishedFolderId Id="inbox"/>"#))
        XCTAssertTrue(body.contains(#"<t:FieldURI FieldURI="message:IsRead"/>"#))
        XCTAssertTrue(body.contains(#"<t:Constant Value="[JIRA]"/>"#))
        XCTAssertTrue(body.contains(#"<t:Constant Value="(Jira)"/>"#))
        XCTAssertNoThrow(try XMLDocument(data: Data(body.utf8)), "запрос — валидный XML")
    }

    func testReadsNewestUnreadMail() async throws {
        StubUrlProtocol.handler = { _ in (200, findItemResponse(total: 3, newest: (subject: "Отчёт за квартал", sender: "Иванов Пётр"))) }

        let summary = try await client.inboxSummary(excluding: .jiraNotifications)

        XCTAssertEqual(summary, InboxSummary(unreadCount: 3, newest: InboxItem(
            id: "AAMk", sender: "Иванов Пётр", subject: "Отчёт за квартал", receivedAt: Date(timeIntervalSince1970: 1_791_556_920)
        )))
    }

    func testReadsMailTextWithoutMarkingItRead() async throws {
        var captured: URLRequest?
        StubUrlProtocol.handler = { request in
            captured = request
            return (200, ewsResponse("GetItem", item: "<t:Preview>Коллеги, добрый день!</t:Preview>"))
        }

        let preview = try await client.preview(itemId: "AAMk+/=")

        XCTAssertEqual(preview, "Коллеги, добрый день!")
        let body = String(decoding: try XCTUnwrap(requestBody(captured)), as: UTF8.self)
        XCTAssertTrue(body.contains(#"<t:ItemId Id="AAMk+/="/>"#))
        XCTAssertTrue(body.contains(#"Version="Exchange2013""#))
        XCTAssertFalse(body.contains("IsRead"), "GetItem письмо не трогает")
    }

    func testSubscribesToInbox() async throws {
        StubUrlProtocol.handler = { _ in (200, ewsResponse("Subscribe", item: "<m:SubscriptionId>sub-1</m:SubscriptionId>")) }

        let id = try await client.subscribe()

        XCTAssertEqual(id, "sub-1")
    }

    func testStreamsChangesUntilServerClosesConnection() async throws {
        StubUrlProtocol.handler = { _ in
            (200, streamingEnvelope(status: "OK") + streamingEnvelope(status: "OK", event: "ModifiedEvent") + streamingEnvelope(status: "Closed"))
        }
        let changes = CallCounter()

        try await client.streamChanges(subscriptionId: "sub-1") { changes.increment() }

        XCTAssertEqual(changes.value, 1)
    }

    func testClosedEnvelopeCancelsUnfinishedHttpStream() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenStream.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = MailClient(settings: MailSettings(serverUrl: URL(string: "https://mail.example/")!, login: "me"),
                                password: "test", session: session)
        try await client.streamChanges(subscriptionId: "sub-1") {}
        try await waitUntil { await session.allTasks.isEmpty }
    }

    // Exchange закрыл подписку, но транспорт ещё не закончил HTTP-ответ.
    private final class OpenStream: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: streamingEnvelope(status: "Closed"))
        }
        override func stopLoading() {}
    }

    func testReportsExpiredSubscriptionInStream() async {
        StubUrlProtocol.handler = { _ in (200, ewsResponse("GetStreamingEvents", responseClass: "Error", item: "<m:ResponseCode>ErrorSubscriptionNotFound</m:ResponseCode>")) }

        do {
            try await client.streamChanges(subscriptionId: "sub-1") {}
            XCTFail("подписка должна была кончиться")
        } catch {
            XCTAssertEqual(error as? MailError, .subscriptionExpired)
        }
    }

    func testUnauthorizedWithoutSentPasswordIsNotRejection() async {
        StubUrlProtocol.handler = { _ in (401, Data()) }

        await assertThrows(.windowsLoginUnavailable)
    }

    func testUnauthorizedAfterSentPasswordIsRejection() {
        let unauthorized = Result<(Data, URLResponse), URLError>.success((Data(), httpResponse(401)))

        XCTAssertThrowsError(try MailClient.checkedResponse(from: unauthorized, passwordSent: true, passwordRejected: false)) {
            XCTAssertEqual($0 as? MailError, .loginRejected)
        }
    }

    func testCancelledAuthenticationIsRejectionToo() async {
        StubUrlProtocol.handler = { _ in throw URLError(.userCancelledAuthentication) }

        await assertThrows(.loginRejected)
    }

    func testReportsEwsErrorText() async {
        StubUrlProtocol.handler = { _ in (200, errorResponse("The property can not be used with this type of restriction.")) }

        await assertThrows(.server("The property can not be used with this type of restriction."))
    }

    func testReportsSoapFaultText() async {
        StubUrlProtocol.handler = { _ in
            (500, Data("""
                <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault>
                <faultcode>a:ErrorSchemaValidation</faultcode><faultstring xml:lang="en-US">The request failed schema validation.</faultstring>
                </s:Fault></s:Body></s:Envelope>
                """.utf8))
        }

        await assertThrows(.server("The request failed schema validation."))
    }

    func testMapsProxyPageToUnexpectedResponse() async {
        StubUrlProtocol.handler = { _ in (200, Data("<html>proxy login</html>".utf8)) }

        await assertThrows(.unexpectedResponse)
    }

    func testMapsForbiddenToHttpError() async {
        StubUrlProtocol.handler = { _ in (403, Data()) }

        await assertThrows(.http(403))
    }

    func testAnyFailureAfterPasswordWasSentIsUnconfirmedLogin() {
        let reset = Result<(Data, URLResponse), URLError>.failure(URLError(.networkConnectionLost))
        let forbidden = Result<(Data, URLResponse), URLError>.success((Data(), httpResponse(403)))

        for outcome in [reset, forbidden] {
            XCTAssertThrowsError(try MailClient.checkedResponse(from: outcome, passwordSent: true, passwordRejected: false)) {
                guard case MailError.loginUnconfirmed = $0 else { return XCTFail("\($0)") }
            }
        }
    }

    func testEwsAnswerAfterPasswordMeansLoginPassed() throws {
        let count = Result<(Data, URLResponse), URLError>.success((findItemResponse(total: 4), httpResponse(200)))
        let soapError = Result<(Data, URLResponse), URLError>.success((errorResponse("Mailbox busy"), httpResponse(200)))

        XCTAssertEqual(try MailClient.checkedResponse(from: count, passwordSent: true, passwordRejected: false).totalItemsInView, 4)
        XCTAssertThrowsError(try MailClient.checkedResponse(from: soapError, passwordSent: true, passwordRejected: false)) {
            XCTAssertEqual($0 as? MailError, .server("Mailbox busy"))
        }
    }

    func testCancelledRequestIsNotUnconfirmedLogin() {
        let cancelled = Result<(Data, URLResponse), URLError>.failure(URLError(.cancelled))

        XCTAssertThrowsError(try MailClient.checkedResponse(from: cancelled, passwordSent: true, passwordRejected: false)) {
            guard case MailError.network = $0 else { return XCTFail("\($0)") }
        }
    }

    func testGivesUpOnStreamThatIsNotEws() async {
        StubUrlProtocol.handler = { _ in (200, Data(repeating: UInt8(ascii: "x"), count: 2 * 1024 * 1024)) }

        do {
            try await client.streamChanges(subscriptionId: "sub-1") {}
            XCTFail("поток без конвертов должен был кончиться ошибкой")
        } catch {
            XCTAssertEqual(error as? MailError, .unexpectedResponse)
        }
    }

    func testServerAskingForPasswordAgainIsRejection() {
        let cancelled = Result<(Data, URLResponse), URLError>.failure(URLError(.cancelled))

        XCTAssertThrowsError(try MailClient.checkedResponse(from: cancelled, passwordSent: true, passwordRejected: true)) {
            XCTAssertEqual($0 as? MailError, .loginRejected)
        }
    }

    private func httpResponse(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://mail.example/EWS/Exchange.asmx")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private func assertThrows(_ expected: MailError, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await client.unreadCount(excluding: .jiraNotifications)
            XCTFail("unreadCount должен был упасть", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? MailError, expected, file: file, line: line)
        }
    }
}

/** Тело запроса: URLProtocol получает его потоком, а не в httpBody. */
private func requestBody(_ request: URLRequest?) -> Data? {
    if let body = request?.httpBody { return body }
    guard let stream = request?.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        guard count > 0 else { break }
        data.append(buffer, count: count)
    }
    return data
}

/** Ответ FindItem, как у Exchange 2016: TotalItemsInView — все подходящие письма, Items — только первая страница. */
func findItemResponse(total: Int, newest: (subject: String, sender: String)? = nil) -> Data {
    guard let newest else { return findItemResponse(total: total) }
    return Data("""
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
        <m:FindItemResponse xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages" xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
        <m:ResponseMessages><m:FindItemResponseMessage ResponseClass="Success"><m:ResponseCode>NoError</m:ResponseCode>
        <m:RootFolder TotalItemsInView="\(total)" IncludesLastItemInRange="false"><t:Items><t:Message>
        <t:ItemId Id="AAMk" ChangeKey="CQAA"/><t:Subject>\(newest.subject)</t:Subject>
        <t:DateTimeReceived>2026-10-09T14:42:00Z</t:DateTimeReceived>
        <t:From><t:Mailbox><t:Name>\(newest.sender)</t:Name><t:EmailAddress>ivanov@example.com</t:EmailAddress></t:Mailbox></t:From>
        </t:Message></t:Items></m:RootFolder></m:FindItemResponseMessage></m:ResponseMessages></m:FindItemResponse>
        </s:Body></s:Envelope>
        """.utf8)
}

/** Ответ EWS с одним сообщением [kind]ResponseMessage. */
private func ewsResponse(_ kind: String, responseClass: String = "Success", item: String) -> Data {
    Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
        <m:\(kind)Response xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages" xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
        <m:ResponseMessages><m:\(kind)ResponseMessage ResponseClass="\(responseClass)">\(item)</m:\(kind)ResponseMessage></m:ResponseMessages>
        </m:\(kind)Response></s:Body></s:Envelope>
        """.utf8)
}

/** Конверт из потока GetStreamingEvents: «жив», событие или закрытие соединения. */
func streamingEnvelope(status: String, event: String? = nil) -> Data {
    let notification = event.map {
        "<m:Notifications><m:Notification><t:SubscriptionId>sub-1</t:SubscriptionId><t:\($0)><t:TimeStamp>2026-10-09T14:42:00Z</t:TimeStamp></t:\($0)></m:Notification></m:Notifications>"
    } ?? ""
    return ewsResponse("GetStreamingEvents", item: "<m:ResponseCode>NoError</m:ResponseCode><m:ConnectionStatus>\(status)</m:ConnectionStatus>\(notification)") + Data("\r\n".utf8)
}

func findItemResponse(total: Int) -> Data {
    Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Header><h:ServerVersionInfo MajorVersion="15" MinorVersion="1" xmlns:h="http://schemas.microsoft.com/exchange/services/2006/types"/></s:Header>
          <s:Body>
            <m:FindItemResponse xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages" xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types">
              <m:ResponseMessages>
                <m:FindItemResponseMessage ResponseClass="Success">
                  <m:ResponseCode>NoError</m:ResponseCode>
                  <m:RootFolder IndexedPagingOffset="1" TotalItemsInView="\(total)" IncludesLastItemInRange="false">
                    <t:Items><t:Message><t:ItemId Id="AAMk" ChangeKey="CQAA"/></t:Message></t:Items>
                  </m:RootFolder>
                </m:FindItemResponseMessage>
              </m:ResponseMessages>
            </m:FindItemResponse>
          </s:Body>
        </s:Envelope>
        """.utf8)
}

private func errorResponse(_ message: String) -> Data {
    Data("""
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
        <m:FindItemResponse xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages"><m:ResponseMessages>
        <m:FindItemResponseMessage ResponseClass="Error"><m:MessageText>\(message)</m:MessageText>
        <m:ResponseCode>ErrorUnsupportedPathForQuery</m:ResponseCode></m:FindItemResponseMessage>
        </m:ResponseMessages></m:FindItemResponse></s:Body></s:Envelope>
        """.utf8)
}
