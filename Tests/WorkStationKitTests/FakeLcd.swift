import Foundation
@testable import WorkStationKit

/**
 * Дисплей в памяти: разбирает кадры команд и сразу кладёт ответ в очередь чтения.
 * Отвечает тем же форматом кадра, которым пришла команда — как настоящая прошивка на первом GET_VERSION.
 */
final class FakeLcd: LcdTransport {
    struct Command: Equatable {
        let code: UInt8
        let payload: Data
    }

    let maxPacketSize: Int
    // Так отвечает реальный дисплей (прошивка 0.0.29)
    var versionJson = #"{"service":"ui","model":"v1","protocol":4,"version":"0.0.29","bt":false}"#
    var failingCode: UInt8?
    private(set) var commands: [Command] = []
    private(set) var headers: [Data] = []
    private(set) var isClosed = false
    private var pendingHeader: Data?
    private var packets: [Data] = []

    init(maxPacketSize: Int = 512) {
        self.maxPacketSize = maxPacketSize
    }

    var codes: [UInt8] { commands.map(\.code) }

    func clearLog() {
        commands = []
        headers = []
    }

    func write(_ data: Data, timeout: TimeInterval) throws {
        if let header = pendingHeader {
            pendingHeader = nil
            receive(header: header, payload: data)
        } else if data.littleEndianUInt32(at: 1) == 0 {
            receive(header: data, payload: Data())
        } else {
            pendingHeader = data
        }
    }

    func read(maxLength: Int, timeout: TimeInterval) throws -> Data {
        guard !packets.isEmpty else { throw LcdError.usb("fake: нет данных") }
        return packets.removeFirst()
    }

    func close() {
        isClosed = true
    }

    private func receive(header: Data, payload: Data) {
        let isFramed = header.first == 0x05
        let protocolVersion = isFramed ? LcdFrame.firstFramedProtocol : 2
        let code = header[header.endIndex - 1]
        headers.append(header)
        commands.append(Command(code: code, payload: payload))

        let result: UInt8 = code == failingCode ? 1 : 0
        let responsePayload = code == LcdCommand.getVersion.code && result == 0 ? Data(versionJson.utf8) : Data()
        let commandId = isFramed ? header.littleEndianUInt32(at: 5) : 0
        var frame = response(protocolVersion: protocolVersion, commandId: commandId, result: result, payload: responsePayload)
        while !frame.isEmpty {
            packets.append(Data(frame.prefix(maxPacketSize)))
            frame = Data(frame.dropFirst(maxPacketSize))
        }
    }
}
