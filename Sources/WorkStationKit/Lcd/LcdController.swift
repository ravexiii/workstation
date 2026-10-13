import Foundation

private let writeTimeout: TimeInterval = 1
// IOUSBHost округляет таймаут до миллисекунд, а 0 мс у него значит «ждать вечно»
private let minReadTimeout: TimeInterval = 0.01
private let uploadChunkSize = 1024
// 128+ — временные слоты (/tmp в RAM дисплея)
private let temporaryAdIdOffset: UInt8 = 128
private let supportedProtocols = 2...4

/** Канал до дисплея: bulk OUT/IN управляющего интерфейса. Вызовы блокирующие. */
public protocol LcdTransport: AnyObject {
    var maxPacketSize: Int { get }
    func write(_ data: Data, timeout: TimeInterval) throws
    func read(maxLength: Int, timeout: TimeInterval) throws -> Data
    func close()
}

/** Ответ на GET_VERSION. Состав JSON зависит от прошивки — храним его как есть для лога. */
public struct LcdInfo: Equatable {
    public let `protocol`: Int
    public let rawJson: String
}

private struct VersionResponse: Decodable {
    let `protocol`: Int?
    let service: String?
    let version: String?
}

// Так управляющий интерфейс дисплея называет себя в GET_VERSION
private let lcdService = "ui"

public enum LcdError: LocalizedError, Equatable {
    case notFound
    case usb(String)
    case timeout(command: String)
    case commandFailed(command: String, result: UInt8, description: String)
    case unsupportedProtocol(Int)
    case emptyImage
    /** На USB с тем же VID/PID другое устройство: эта пара — общий ID V-USB, её носят и программаторы. */
    case foreignDevice

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return "LCD не найден на USB"
        case .usb(let message):
            return "Ошибка USB: \(message)"
        case .timeout(let command):
            return "LCD не ответил на \(command)"
        case .commandFailed(let command, let result, let description):
            return "LCD отклонил \(command): result=\(result)" + (description.isEmpty ? "" : ", \(description)")
        case .unsupportedProtocol(let version):
            // С V5 команды шифруются (ChaCha20-Poly1305 + msgpack) — здесь это не реализовано
            return "Протокол LCD v\(version) не поддерживается, нужен v\(supportedProtocols.lowerBound)–v\(supportedProtocols.upperBound)"
        case .emptyImage:
            return "Пустая картинка для LCD"
        case .foreignDevice:
            return "На USB не дисплей, а другое устройство с тем же USB-ID — не трогаю его"
        }
    }
}

/**
 * Управление дисплеем с прошивкой протокола V2–V4.
 * Первая команда всегда уходит кадром V2 — из ответа узнаём реальную версию протокола.
 */
public final class LcdController {
    public private(set) var protocolVersion = 2
    private let transport: LcdTransport
    private let nextCommandId: () -> UInt32

    public init(transport: LcdTransport, nextCommandId: @escaping () -> UInt32 = { UInt32.random(in: 1...UInt32(Int32.max)) }) {
        self.transport = transport
        self.nextCommandId = nextCommandId
    }

    @discardableResult
    public func handshake() throws -> LcdInfo {
        let response = try execute(.getVersion)
        let version = try? JSONDecoder().decode(VersionResponse.self, from: response)
        // Старые прошивки не сообщают protocol — тогда остаёмся на V2
        let reported = version?.protocol ?? protocolVersion
        guard supportedProtocols.contains(reported) else { throw LcdError.unsupportedProtocol(reported) }
        // До картинок убеждаемся, что это дисплей: новые прошивки называют service, старые — хотя бы version
        guard let version, version.service == lcdService || (version.service == nil && version.version != nil) else {
            throw LcdError.foreignDevice
        }
        protocolVersion = reported
        return LcdInfo(protocol: reported, rawJson: String(decoding: response, as: UTF8.self))
    }

    /** Без пингов дисплей через несколько секунд считает хост отключённым. */
    public func ping() throws {
        try execute(.getVersion)
    }

    public func showLogo() throws {
        try execute(.showLogo)
    }

    public func showError(title: String, text: String) throws {
        try execute(.showError(title: title, text: text))
    }

    /** Заливает PNG (до 600×1024) во временный слот: он в RAM, так что частая перезапись не изнашивает флеш. */
    public func uploadTemporaryAd(slot: UInt8, png: Data) throws {
        guard !png.isEmpty else { throw LcdError.emptyImage }
        try execute(.saveAdInit(temporary: true, size: png.count))
        var offset = png.startIndex
        while offset < png.endIndex {
            let end = min(offset + uploadChunkSize, png.endIndex)
            try execute(.saveAdUpload(Data(png[offset..<end])))
            offset = end
        }
        try execute(.saveTemporaryAd(slot: slot))
    }

    public func showTemporaryAd(slot: UInt8) throws {
        try execute(.showAd(id: temporaryAdIdOffset + slot))
    }

    @discardableResult
    func execute(_ command: LcdCommand) throws -> Data {
        let commandId = nextCommandId()
        let header = LcdFrame.header(
            protocolVersion: protocolVersion,
            payloadLength: command.payload.count,
            commandId: commandId,
            code: command.code
        )
        try transport.write(header, timeout: writeTimeout)
        if !command.payload.isEmpty { try transport.write(command.payload, timeout: writeTimeout) }

        var reader = LcdResponseReader(protocolVersion: protocolVersion, commandId: commandId)
        let deadline = Date().addingTimeInterval(command.readTimeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw LcdError.timeout(command: command.name) }
            let packet = try transport.read(maxLength: transport.maxPacketSize, timeout: max(remaining, minReadTimeout))
            guard let response = reader.consume(packet) else { continue }
            guard response.result == 0 else {
                throw LcdError.commandFailed(
                    command: command.name,
                    result: response.result,
                    description: String(decoding: response.payload, as: UTF8.self)
                )
            }
            return response.payload
        }
    }
}
