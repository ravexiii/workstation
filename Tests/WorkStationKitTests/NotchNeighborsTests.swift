import CoreGraphics
import XCTest
@testable import WorkStationKit

final class NotchNeighborsTests: XCTestCase {
    // MacBook Pro 16": вырез 185 × 38 посередине экрана 1728 pt; координаты CG — от левого верхнего угла, y вниз
    private let notch = CGRect(x: 771.5, y: 0, width: 185, height: 38)
    private let screenWidth: CGFloat = 1728
    private let ownPID: Int32 = 100
    private let menuBarLayer = 24
    private let statusItemLayer = 25

    func testAnotherNotchAppOverTheNotchTakesIt() {
        // Так держат окно NotchNook, Boring Notch и похожие: с запасом под раскрытие, выше строки меню
        let overlay = window(pid: 200, layer: menuBarLayer + 3, CGRect(x: 564, y: 0, width: 600, height: 250))

        XCTAssertTrue(isNotchTakenByOtherApp(windows: [overlay], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testOverlayExactlyTheSizeOfTheNotchTakesIt() {
        let pill = window(pid: 200, layer: menuBarLayer + 1, notch)

        XCTAssertTrue(isNotchTakenByOtherApp(windows: [pill], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testOwnIslandDoesNotCount() {
        let island = window(pid: ownPID, layer: menuBarLayer + 3, CGRect(x: 544, y: 0, width: 640, height: 360))

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [island], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testMenuBarAcrossTheWholeScreenDoesNotCount() {
        let menuBar = window(pid: 50, name: "Window Server", layer: menuBarLayer, CGRect(x: 0, y: 0, width: 1728, height: 38))
        // Тонировка строки меню у Bartender и похожих — тоже во всю ширину
        let tint = window(pid: 300, layer: menuBarLayer + 1, CGRect(x: 0, y: 0, width: 1728, height: 38))

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [menuBar, tint], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testStatusItemHiddenBehindTheNotchDoesNotCount() {
        // Значков в строке меню много — лишние macOS прячет за вырезом, но их окна остаются там
        let icon = window(pid: 400, layer: statusItemLayer, CGRect(x: 850, y: 0, width: 30, height: 38))

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [icon], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testOrdinaryWindowsAndMenusBelowTheBarDoNotCount() {
        let browser = window(pid: 500, layer: 0, CGRect(x: 0, y: 38, width: 1728, height: 1079))
        // Меню значка начинается ровно под строкой меню — вырез оно не задевает
        let menu = window(pid: 600, layer: 101, CGRect(x: 800, y: 38, width: 240, height: 300))

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [browser, menu], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testInvisibleHelperWindowDoesNotCount() {
        // Прозрачное служебное окно поверх всего — у оконных менеджеров и утилит такие бывают
        let helper = window(pid: 800, layer: menuBarLayer + 3, CGRect(x: 564, y: 0, width: 600, height: 250), alpha: 0)

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [helper], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    func testWindowAwayFromTheNotchDoesNotCount() {
        let corner = window(pid: 700, layer: menuBarLayer + 3, CGRect(x: 1400, y: 0, width: 300, height: 200))

        XCTAssertFalse(isNotchTakenByOtherApp(windows: [corner], notch: notch, screenWidth: screenWidth, ownPID: ownPID))
    }

    private func window(pid: Int32, name: String = "Notch App", layer: Int, _ bounds: CGRect, alpha: Double = 1) -> ScreenWindow {
        ScreenWindow(ownerPID: pid, ownerName: name, layer: layer, bounds: bounds, alpha: alpha)
    }
}
