import XCTest
@testable import WorkStationKit

final class TextWrapTests: XCTestCase {

    // 1 UTF-16 единица = 1 единица ширины, как length в Kotlin-тесте
    private let measure: (String) -> CGFloat = { CGFloat($0.utf16.count) }

    func testReturnsSingleLineWhenTextFits() {
        XCTAssertEqual(wrapText("fix bug", maxWidth: 10, maxLines: 2, measure: measure), ["fix bug"])
    }

    func testWrapsOnWordBoundariesAndCollapsesWhitespace() {
        XCTAssertEqual(wrapText("add   lcd\nboard view", maxWidth: 10, maxLines: 3, measure: measure), ["add lcd", "board view"])
    }

    func testEllipsizesLastLineWhenTextExceedsMaxLines() {
        XCTAssertEqual(wrapText("one two three four five", maxWidth: 9, maxLines: 2, measure: measure), ["one two", "three…"])
    }

    func testTrimsLastLineSoThatEllipsisFits() {
        XCTAssertEqual(wrapText("abcdefgh ijklmnop qrst", maxWidth: 8, maxLines: 2, measure: measure), ["abcdefgh", "ijklmno…"])
    }

    func testSplitsWordLongerThanLineWidth() {
        XCTAssertEqual(wrapText("abcdefghij", maxWidth: 4, maxLines: 3, measure: measure), ["abcd", "efgh", "ij"])
    }

    func testDoesNotSplitSurrogatePairsInLongWords() {
        XCTAssertEqual(wrapText("😀😀", maxWidth: 3, maxLines: 3, measure: measure), ["😀", "😀"])
    }

    func testDoesNotSplitSurrogatePairsWhenEllipsizing() {
        XCTAssertEqual(wrapText("ab😀 cd", maxWidth: 4, maxLines: 1, measure: measure), ["ab…"])
    }

    func testKeepsGraphemeClusterWholeEvenWhenWiderThanLine() {
        let family = "👨‍👩‍👧"

        XCTAssertEqual(wrapText("a\(family)", maxWidth: 5, maxLines: 3, measure: measure), ["a", family])
    }

    func testReturnsEmptyListForBlankText() {
        XCTAssertEqual(wrapText("   ", maxWidth: 10, maxLines: 2, measure: measure), [])
    }
}
