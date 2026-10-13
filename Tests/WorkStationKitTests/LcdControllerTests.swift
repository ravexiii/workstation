import XCTest
@testable import WorkStationKit

final class LcdControllerTests: XCTestCase {
    private let lcd = FakeLcd(maxPacketSize: 8)
    private lazy var controller = LcdController(transport: lcd, nextCommandId: { 42 })

    func testHandshakeUsesLegacyFrameThenSwitchesToReportedProtocol() throws {
        let info = try controller.handshake()
        try controller.ping()

        XCTAssertEqual(info.protocol, 4)
        XCTAssertEqual(info.rawJson, lcd.versionJson)
        XCTAssertEqual(controller.protocolVersion, 4)
        XCTAssertEqual(lcd.headers.map { [UInt8]($0) }, [
            [0x04, 0, 0, 0, 0, 0xFF],
            [0x05, 0, 0, 0, 0, 42, 0, 0, 0, 0xFF],
        ])
    }

    func testHandshakeRejectsEncryptedProtocol() {
        lcd.versionJson = #"{"protocol":5}"#

        XCTAssertThrowsError(try controller.handshake()) { error in
            XCTAssertEqual(error as? LcdError, .unsupportedProtocol(5))
        }
        XCTAssertEqual(controller.protocolVersion, 2)
    }

    func testHandshakeStaysOnLegacyProtocolWhenFirmwareDoesNotReportIt() throws {
        lcd.versionJson = #"{"version":"0.0.1"}"#

        let info = try controller.handshake()
        try controller.ping()

        XCTAssertEqual(info.protocol, 2)
        XCTAssertEqual(lcd.headers.last?.first, 0x04)
    }

    func testHandshakeRejectsOtherDeviceWithSameUsbId() {
        for answer in [#"{"service":"usbasp","protocol":4}"#, #"{"protocol":4}"#, "hello"] {
            lcd.versionJson = answer

            XCTAssertThrowsError(try LcdController(transport: lcd, nextCommandId: { 42 }).handshake(), answer) { error in
                XCTAssertEqual(error as? LcdError, .foreignDevice)
            }
        }
        XCTAssertEqual(Set(lcd.headers.map { $0.last }), [LcdCommand.getVersion.code], "чужому устройству — только GET_VERSION")
    }

    func testNonZeroResultFailsCommand() throws {
        try controller.handshake()
        lcd.failingCode = 0x14

        XCTAssertThrowsError(try controller.showError(title: "a", text: "b")) { error in
            XCTAssertEqual(error as? LcdError, .commandFailed(command: "SHOW_ERROR", result: 1, description: ""))
        }
    }

    func testUploadsImageInKilobyteChunksAndSavesToSlot() throws {
        let png = Data((0..<2500).map { UInt8($0 % 251) })
        try controller.handshake()
        lcd.clearLog()

        try controller.uploadTemporaryAd(slot: 7, png: png)

        XCTAssertEqual(lcd.codes, [0x1C, 0x1D, 0x1D, 0x1D, 0x18])
        XCTAssertEqual(lcd.commands[0].payload, LcdCommand.saveAdInit(temporary: true, size: 2500).payload)
        XCTAssertEqual(lcd.commands[1...3].map(\.payload.count), [1024, 1024, 452])
        XCTAssertEqual(lcd.commands[1...3].reduce(Data()) { $0 + $1.payload }, png)
        XCTAssertEqual(lcd.commands[4].payload, Data([7]))
    }

    func testRejectsEmptyImage() {
        XCTAssertThrowsError(try controller.uploadTemporaryAd(slot: 7, png: Data())) { error in
            XCTAssertEqual(error as? LcdError, .emptyImage)
        }
        XCTAssertEqual(lcd.codes, [])
    }

    func testShowsTemporarySlotByOffsetId() throws {
        try controller.showTemporaryAd(slot: 7)

        XCTAssertEqual(lcd.commands, [FakeLcd.Command(code: 0x16, payload: Data([135]))])
    }
}

final class LcdSessionTests: XCTestCase {
    private let lcd = FakeLcd()
    private let store = LcdContentStore()
    private lazy var session = LcdSession(controller: LcdController(transport: lcd), store: store, ticksPerPage: 2)
    private let png = Data(repeating: 0xAB, count: 1500)

    func testPingsWhenThereIsNothingToShow() throws {
        try session.tick()

        XCTAssertEqual(lcd.codes, [0xFF])
    }

    func testUploadsPageOnceAndKeepsShowingItOverAdRotation() throws {
        store.update(.pages([png]))

        try session.tick()
        try session.tick()
        try session.tick()

        XCTAssertEqual(lcd.codes, [0x1C, 0x1D, 0x1D, 0x18, 0x16, 0x16, 0x16])
    }

    func testReuploadsOnlyChangedPage() throws {
        store.update(.pages([png]))
        try session.tick()
        lcd.clearLog()

        store.update(.pages([png]))
        try session.tick()
        store.update(.pages([Data(repeating: 0xCD, count: 10)]))
        try session.tick()

        XCTAssertEqual(lcd.codes, [0x16, 0x1C, 0x1D, 0x18, 0x16])
    }

    func testReuploadsPageAfterInterruptedUpload() throws {
        store.update(.pages([png]))
        lcd.failingCode = 0x18
        XCTAssertThrowsError(try session.tick())
        lcd.failingCode = nil
        lcd.clearLog()

        try session.tick()

        XCTAssertEqual(lcd.codes, [0x1C, 0x1D, 0x1D, 0x18, 0x16])
    }

    func testFlipsPagesEachInItsOwnSlotUploadingOnlyOnce() throws {
        store.update(.pages([Data([1]), Data([2])]))

        for _ in 0..<6 { try session.tick() }

        XCTAssertEqual(payloads(of: 0x16), [135, 135, 136, 136, 135, 135])
        XCTAssertEqual(payloads(of: 0x18), [7, 8])
    }

    func testShowsOnlyPagesThatHaveSlots() throws {
        store.update(.pages((0..<maxLcdPages + 2).map { Data([UInt8($0)]) }))

        for _ in 0..<(maxLcdPages + 1) * 2 { try session.tick() }

        let shownSlots = Set(payloads(of: 0x16))
        XCTAssertEqual(shownSlots, Set((0..<maxLcdPages).map { 135 + UInt8($0) }))
    }

    func testShowsErrorScreen() throws {
        store.update(.error(title: "Jira", text: "Нет связи"))

        try session.tick()

        XCTAssertEqual(lcd.commands, [FakeLcd.Command(code: 0x14, payload: LcdCommand.showError(title: "Jira", text: "Нет связи").payload)])
    }

    func testHiddenBoardKeepsLogoOnScreenAndComesBackWithoutReupload() throws {
        store.update(.pages([png]))
        try session.tick()
        lcd.clearLog()

        store.isHidden = true
        try session.tick()
        try session.tick()
        store.isHidden = false
        try session.tick()

        XCTAssertEqual(lcd.codes, [0x10, 0x10, 0x16])
    }

    func testShowsOverlayInLastSlotThenReturnsToBoard() throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = LcdSession(controller: LcdController(transport: lcd), store: store, ticksPerPage: 2, now: { now })
        store.update(.pages([png]))
        store.showOverlay(Data([9]), until: now.addingTimeInterval(15))

        try session.tick()
        now += 15
        try session.tick()

        XCTAssertEqual(payloads(of: 0x18), [UInt8(7 + maxLcdPages - 1), 7])
        XCTAssertEqual(payloads(of: 0x16), [UInt8(135 + maxLcdPages - 1), 135])
    }

    func testHiddenBoardHidesOverlayToo() throws {
        store.showOverlay(Data([9]), until: Date().addingTimeInterval(60))
        store.isHidden = true

        try session.tick()

        XCTAssertEqual(lcd.codes, [0x10])
    }

    func testStoreReportsWhetherBoardIsShown() {
        XCTAssertFalse(store.hasBoard)
        store.update(.error(title: "Jira", text: "Нет связи"))
        XCTAssertFalse(store.hasBoard)
        store.update(.pages([png]))
        XCTAssertTrue(store.hasBoard)
    }

    private func payloads(of code: UInt8) -> [UInt8] {
        lcd.commands.filter { $0.code == code }.flatMap(\.payload)
    }
}

final class LcdDisplayLoopTests: XCTestCase {

    func testClosesTransportWhenHandshakeFails() {
        let lcd = FakeLcd()
        lcd.versionJson = #"{"protocol":5}"#
        var messages: [String] = []
        let loop = LcdDisplayLoop(store: LcdContentStore(), openTransport: { lcd }, log: { messages.append($0) })

        XCTAssertThrowsError(try loop.runSession())

        XCTAssertTrue(lcd.isClosed)
        XCTAssertEqual(messages, [])
    }

    func testStoreTellsWhetherLcdIsConnected() {
        let store = LcdContentStore()
        XCTAssertEqual(store.connection, .searching)

        store.connection = .connected
        XCTAssertEqual(store.connection, .connected)
        store.connection = .failed("LCD не найден на USB")
        XCTAssertEqual(store.connection, .failed("LCD не найден на USB"))
    }
}
