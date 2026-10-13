import XCTest
@testable import WorkStationKit

final class LcdFrameTests: XCTestCase {

    func testLegacyHeaderHasNoCommandId() {
        let header = LcdFrame.header(protocolVersion: 2, payloadLength: 5, commandId: 0xAABB_CCDD, code: 0x14)

        XCTAssertEqual([UInt8](header), [0x04, 5, 0, 0, 0, 0x14])
    }

    func testFramedHeaderCarriesCommandIdLittleEndian() {
        let header = LcdFrame.header(protocolVersion: 4, payloadLength: 0x0102, commandId: 0xAABB_CCDD, code: 0x14)

        XCTAssertEqual([UInt8](header), [0x05, 0x02, 0x01, 0, 0, 0xDD, 0xCC, 0xBB, 0xAA, 0x14])
    }

    func testAssemblesResponseSplitAcrossPackets() {
        var reader = LcdResponseReader(protocolVersion: 4, commandId: 7)
        let frame = response(protocolVersion: 4, commandId: 7, result: 0, payload: Data("hello".utf8))

        XCTAssertNil(reader.consume(frame.prefix(4)))
        XCTAssertNil(reader.consume(frame.dropFirst(4).prefix(8)))
        XCTAssertEqual(reader.consume(frame.dropFirst(12)), LcdResponse(result: 0, payload: Data("hello".utf8)))
    }

    func testIgnoresResponseClaimingHugePayload() {
        var reader = LcdResponseReader(protocolVersion: 2, commandId: 0)
        var header = Data([0x04])
        header.append(littleEndian: UInt32.max)
        header.append(0)

        XCTAssertNil(reader.consume(header))
        XCTAssertEqual(reader.consume(response(protocolVersion: 2, commandId: 0, result: 0, payload: Data("ok".utf8))),
                       LcdResponse(result: 0, payload: Data("ok".utf8)))
    }

    func testSkipsJunkPacketsBeforeHeader() {
        var reader = LcdResponseReader(protocolVersion: 2, commandId: 0)

        XCTAssertNil(reader.consume(Data([0x00, 0x13])))
        XCTAssertEqual(reader.consume(response(protocolVersion: 2, commandId: 0, result: 3)), LcdResponse(result: 3, payload: Data()))
    }

    func testDropsLateResponseToPreviousCommand() {
        var reader = LcdResponseReader(protocolVersion: 3, commandId: 7)

        XCTAssertNil(reader.consume(response(protocolVersion: 3, commandId: 6, result: 0)))
        XCTAssertEqual(reader.consume(response(protocolVersion: 3, commandId: 7, result: 0)), LcdResponse(result: 0, payload: Data()))
    }

    func testShowErrorEncodesLengthPrefixedUtf8() {
        let payload = LcdCommand.showError(title: "Jira", text: "Ошибка").payload

        XCTAssertEqual(payload, Data([4]) + Data("Jira".utf8) + Data([12]) + Data("Ошибка".utf8))
    }

    func testShowErrorTruncatesTo255BytesOnCharacterBoundary() {
        let payload = LcdCommand.showError(title: "", text: String(repeating: "я", count: 200)).payload

        // 127 двухбайтовых букв = 254 байта: 128-я уже не влезает целиком
        XCTAssertEqual(payload[1], 254)
        XCTAssertEqual(String(data: payload.dropFirst(2), encoding: .utf8), String(repeating: "я", count: 127))
    }

    func testSaveAdInitMarksTemporaryUploadAndSize() {
        XCTAssertEqual([UInt8](LcdCommand.saveAdInit(temporary: true, size: 70_000).payload), [0, 0x70, 0x11, 0x01, 0x00])
        XCTAssertEqual(LcdCommand.saveAdInit(temporary: false, size: 1).payload.first, 1)
    }

    func testSavingAdWaitsLongerForConfirmation() {
        XCTAssertGreaterThan(LcdCommand.saveTemporaryAd(slot: 7).readTimeout, LcdCommand.getVersion.readTimeout)
    }
}

/** Ответ дисплея в формате, который ждёт LcdResponseReader. */
func response(protocolVersion: Int, commandId: UInt32, result: UInt8, payload: Data = Data()) -> Data {
    LcdFrame.header(protocolVersion: protocolVersion, payloadLength: payload.count, commandId: commandId, code: result) + payload
}
