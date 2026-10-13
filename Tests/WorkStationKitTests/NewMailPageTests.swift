import XCTest
@testable import WorkStationKit

final class NewMailPageTests: XCTestCase {
    private let page = NewMailPage()
    private let receivedAt = Date(timeIntervalSince1970: 1_791_556_920)
    private let mail = NewMail(sender: "Иванов Пётр", subject: "Отчёт за квартал за неделю", receivedAt: Date(timeIntervalSince1970: 1_791_556_920),
                               preview: "Коллеги, добрый день! Во вложении отчёт по итогам недели, прошу посмотреть до пятницы.")

    func testRendersSameMailToSameImage() throws {
        let first = try page.render(mail, status: .unread(61), shownFor: 15, now: receivedAt)
        let second = try page.render(mail, status: .unread(61), shownFor: 15, now: receivedAt)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]), "PNG")
    }

    func testShowsWhatChanged() throws {
        let other = NewMail(sender: mail.sender, subject: "Другая тема", receivedAt: receivedAt, preview: mail.preview)

        XCTAssertNotEqual(
            try page.render(mail, status: .unread(61), shownFor: 15, now: receivedAt),
            try page.render(other, status: .unread(61), shownFor: 15, now: receivedAt)
        )
    }

    func testFitsHugeMailWithoutText() throws {
        let huge = NewMail(sender: String(repeating: "Очень длинное имя ", count: 20), subject: "", receivedAt: receivedAt,
                           preview: String(repeating: "слово ", count: 2000))

        XCTAssertNoThrow(try page.render(huge, status: nil, shownFor: 15, now: receivedAt.addingTimeInterval(3 * 86_400)))
    }
}
