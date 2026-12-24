import XCTest
@testable import WorkStationKit

final class EwsTests: XCTestCase {
    func testAllRequestsAreValidXml() {
        let requests = [
            EwsRequest.inboxSummary(excluding: .jiraNotifications),
            EwsRequest.preview(itemId: #"AA"<&>"#),
            EwsRequest.subscribe,
            EwsRequest.streamingEvents(subscriptionId: "sub-1"),
        ]

        for request in requests {
            XCTAssertNoThrow(try XMLDocument(data: Data(request.utf8)), request)
        }
    }

    func testAsksNewestUnreadMailFirst() {
        XCTAssertTrue(EwsRequest.inboxSummary(excluding: .jiraNotifications).contains(#"<t:FieldOrder Order="Descending"><t:FieldURI FieldURI="item:DateTimeReceived"/>"#))
        XCTAssertTrue(EwsRequest.inboxSummary(excluding: .jiraNotifications).contains(#"<t:FieldURI FieldURI="message:From"/>"#))
    }

    func testStreamKeepsConnectionForHalfAnHour() {
        let request = EwsRequest.streamingEvents(subscriptionId: "sub-1")

        XCTAssertTrue(request.contains("<t:SubscriptionId>sub-1</t:SubscriptionId>"))
        XCTAssertTrue(request.contains("<m:ConnectionTimeout>30</m:ConnectionTimeout>"))
    }

    func testSplitsStreamIntoEnvelopesWhateverChunksArrive() {
        let stream = streamingEnvelope(status: "OK") + streamingEnvelope(status: "OK", event: "NewMailEvent") + streamingEnvelope(status: "Closed")
        var splitter = EnvelopeSplitter()

        let envelopes = stream.compactMap { splitter.append($0) }.map(EwsResponse.init)

        XCTAssertEqual(envelopes.map(\.connectionStatus), ["OK", "OK", "Closed"])
        XCTAssertEqual(envelopes.map(\.eventCount), [0, 1, 0])
    }

    func testDoesNotCutAtOpeningEnvelopeTag() {
        var splitter = EnvelopeSplitter()

        let cuts = Data("<Envelope><Body/></Envelope>".utf8).compactMap { splitter.append($0) }

        XCTAssertEqual(cuts.count, 1)
    }

    func testOutlookItemIdSupportDependsOnServerNotRequestedEwsSchema() throws {
        for version in [14, 15] {
            let response = EwsResponse(Data("""
                <Envelope xmlns:t="t"><Header><t:ServerVersionInfo MajorVersion="\(version)" Version="Exchange2010_SP2"/></Header>
                <Body><t:Message><t:ItemId Id="AAMk+/="/><t:DateTimeReceived>2026-10-09T14:42:00Z</t:DateTimeReceived>
                </t:Message></Body></Envelope>
                """.utf8))
            let item = try XCTUnwrap(response.firstItem)
            XCTAssertEqual(item.id, "AAMk+/=")
            XCTAssertEqual(item.supportsOwaItemId, version == 15)
        }
    }

    func testReadsFractionalSecondsInDates() {
        let response = EwsResponse(Data("""
            <m:GetItemResponseMessage xmlns:m="m" xmlns:t="t" ResponseClass="Success"><t:Items><t:Message>
            <t:ItemId Id="A"/><t:DateTimeReceived>2026-10-09T14:42:00.500Z</t:DateTimeReceived></t:Message></t:Items>
            </m:GetItemResponseMessage>
            """.utf8))

        XCTAssertEqual(response.firstItem?.receivedAt, Date(timeIntervalSince1970: 1_791_556_920.5))
    }
}

final class EwsFilterRulesTests: XCTestCase {
    /** Запрос 1.6.1 с правилами Jira — счётчик после перехода на правила из профиля не должен измениться. */
    private let golden = #"<m:FindItem Traversal="Shallow"><m:ItemShape><t:BaseShape>IdOnly</t:BaseShape><t:AdditionalProperties><t:FieldURI FieldURI="item:Subject"/><t:FieldURI FieldURI="item:DateTimeReceived"/><t:FieldURI FieldURI="message:From"/></t:AdditionalProperties></m:ItemShape><m:IndexedPageItemView MaxEntriesReturned="1" Offset="0" BasePoint="Beginning"/><m:Restriction><t:And><t:IsEqualTo><t:FieldURI FieldURI="message:IsRead"/><t:FieldURIOrConstant><t:Constant Value="false"/></t:FieldURIOrConstant></t:IsEqualTo><t:Not><t:Contains ContainmentMode="Prefixed" ContainmentComparison="IgnoreCase"><t:FieldURI FieldURI="item:Subject"/><t:Constant Value="[JIRA]"/></t:Contains></t:Not><t:Not><t:Contains ContainmentMode="Substring" ContainmentComparison="IgnoreCase"><t:ExtendedFieldURI PropertyTag="0x0042" PropertyType="String"/><t:Constant Value="(Jira)"/></t:Contains></t:Not></t:And></m:Restriction><m:SortOrder><t:FieldOrder Order="Descending"><t:FieldURI FieldURI="item:DateTimeReceived"/></t:FieldOrder></m:SortOrder><m:ParentFolderIds><t:DistinguishedFolderId Id="inbox"/></m:ParentFolderIds></m:FindItem>"#

    func testJiraRulesBuildTheSameRequestAsBefore() {
        let request = EwsRequest.inboxSummary(excluding: .jiraNotifications)

        XCTAssertTrue(compact(request).contains(golden))
    }

    func testRulesAreEscapedAndOptional() throws {
        let rules = MailFilterRules(subjectPrefixes: [#"<a & "b">"#], senderNameContains: [])

        let request = EwsRequest.inboxSummary(excluding: rules)
        let unfiltered = EwsRequest.inboxSummary(excluding: MailFilterRules(subjectPrefixes: [], senderNameContains: []))

        XCTAssertTrue(request.contains(#"<t:Constant Value="&lt;a &amp; &quot;b&quot;&gt;"/>"#))
        XCTAssertNoThrow(try XMLDocument(data: Data(request.utf8)))
        XCTAssertFalse(unfiltered.contains("<t:And>"))
        XCTAssertNoThrow(try XMLDocument(data: Data(unfiltered.utf8)))
    }

    private func compact(_ xml: String) -> String {
        xml.replacingOccurrences(of: #">\s+<"#, with: "><", options: .regularExpression)
    }
}
