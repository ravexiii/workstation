import Foundation

private let defaultReadTimeout: TimeInterval = 2
// Сохранение картинки дисплей подтверждает дольше остальных команд
private let saveAdReadTimeout: TimeInterval = 15
private let maxStringBytes = 255

/** Бинарные команды протокола дисплея V2–V4. */
struct LcdCommand: Equatable {
    let name: String
    let code: UInt8
    let payload: Data
    var readTimeout: TimeInterval = defaultReadTimeout

    /** Ответ — JSON с версией прошивки и протокола; заодно служит пингом. */
    static let getVersion = LcdCommand(name: "GET_VERSION", code: 0xFF, payload: Data())

    /** Штатная заставка дисплея (логотип из прошивки). */
    static let showLogo = LcdCommand(name: "SHOW_LOGO", code: 0x10, payload: Data())

    static func showError(title: String, text: String) -> LcdCommand {
        LcdCommand(name: "SHOW_ERROR", code: 0x14, payload: lengthPrefixed(title) + lengthPrefixed(text))
    }

    static func saveAdInit(temporary: Bool, size: Int) -> LcdCommand {
        var payload = Data([temporary ? 0 : 1])
        payload.append(littleEndian: UInt32(size))
        return LcdCommand(name: "SAVE_AD_INIT", code: 0x1C, payload: payload)
    }

    static func saveAdUpload(_ chunk: Data) -> LcdCommand {
        LcdCommand(name: "SAVE_AD_UPLOAD", code: 0x1D, payload: chunk)
    }

    static func saveTemporaryAd(slot: UInt8) -> LcdCommand {
        LcdCommand(name: "SAVE_TEMPORARY_AD", code: 0x18, payload: Data([slot]), readTimeout: saveAdReadTimeout)
    }

    static func showAd(id: UInt8) -> LcdCommand {
        LcdCommand(name: "SHOW_AD", code: 0x16, payload: Data([id]))
    }
}

/** Строка в формате протокола: байт длины + UTF-8, не длиннее 255 байт. */
private func lengthPrefixed(_ string: String) -> Data {
    var bytes = Data()
    // Обрезаем по границе символа, чтобы не оставить на экране половину кириллической буквы
    for scalar in string.unicodeScalars {
        let encoded = Data(String(scalar).utf8)
        if bytes.count + encoded.count > maxStringBytes { break }
        bytes.append(encoded)
    }
    return Data([UInt8(bytes.count)]) + bytes
}
