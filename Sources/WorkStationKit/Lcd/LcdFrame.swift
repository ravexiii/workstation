import Foundation

/**
 * Кадр команды дисплея:
 * V2:  [0x04][длина данных LE32][код]
 * V3+: [0x05][длина данных LE32][id команды LE32][код]
 * Ответ устроен так же, только вместо кода — результат (0 = успех), а id повторяет id команды.
 */
enum LcdFrame {
    static let firstFramedProtocol = 3
    private static let legacyStart: UInt8 = 0x04
    private static let framedStart: UInt8 = 0x05

    static func headerLength(protocolVersion: Int) -> Int {
        protocolVersion >= firstFramedProtocol ? 10 : 6
    }

    static func headerStart(protocolVersion: Int) -> UInt8 {
        protocolVersion >= firstFramedProtocol ? framedStart : legacyStart
    }

    static func header(protocolVersion: Int, payloadLength: Int, commandId: UInt32, code: UInt8) -> Data {
        var header = Data([headerStart(protocolVersion: protocolVersion)])
        header.append(littleEndian: UInt32(payloadLength))
        if protocolVersion >= firstFramedProtocol { header.append(littleEndian: commandId) }
        header.append(code)
        return header
    }
}

struct LcdResponse: Equatable {
    let result: UInt8
    let payload: Data
}

/**
 * Собирает ответ из USB-пакетов. Мусор до заголовка пропускается, ответ с чужим id (V3+) —
 * это запоздавший ответ на прошлую команду, его отбрасываем и ждём свой.
 */
// Ответы дисплея — JSON версии и коды ошибок, сотни байт; длину пишет устройство, и верить ей без предела нельзя
private let maxResponsePayload = 64 * 1024

struct LcdResponseReader {
    private let protocolVersion: Int
    private let commandId: UInt32
    private let headerLength: Int
    private var buffer = Data()

    init(protocolVersion: Int, commandId: UInt32) {
        self.protocolVersion = protocolVersion
        self.commandId = commandId
        headerLength = LcdFrame.headerLength(protocolVersion: protocolVersion)
    }

    /** @return ответ, как только он пришёл целиком; nil — нужно читать дальше */
    mutating func consume(_ packet: Data) -> LcdResponse? {
        if buffer.isEmpty && packet.first != LcdFrame.headerStart(protocolVersion: protocolVersion) { return nil }
        buffer.append(packet)
        guard buffer.count >= headerLength else { return nil }

        let payloadLength = Int(buffer.littleEndianUInt32(at: 1))
        // Не ответ дисплея — ждать гигабайт не будем: дальше команда кончится таймаутом
        guard payloadLength <= maxResponsePayload else {
            buffer = Data()
            return nil
        }
        guard buffer.count >= headerLength + payloadLength else { return nil }

        if protocolVersion >= LcdFrame.firstFramedProtocol && buffer.littleEndianUInt32(at: 5) != commandId {
            buffer = Data()
            return nil
        }
        let start = buffer.startIndex
        return LcdResponse(
            result: buffer[start + headerLength - 1],
            payload: Data(buffer[(start + headerLength)..<(start + headerLength + payloadLength)])
        )
    }
}

extension Data {
    mutating func append(littleEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func littleEndianUInt32(at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { value, index in
            value | UInt32(self[startIndex + offset + index]) << (8 * UInt32(index))
        }
    }
}
