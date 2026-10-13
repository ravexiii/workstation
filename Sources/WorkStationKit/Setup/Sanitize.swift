import Foundation

private let ellipsis = "…"

/**
 * Строка от сервера, устройства или из чужого файла — для лога, Терминала, окна и LCD. Без управляющих символов:
 * escape-последовательность в `workstation status` перекрасила бы Терминал или стёрла строки, а перевод строки
 * подделал бы запись в логе. Без символов смены направления: «…\u{202E}txt.exe» показывалось бы не тем, что есть.
 * Не длиннее [maxLength] символов.
 */
public func displaySafe(_ text: String, maxLength: Int = 500) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        if scalar == "\n" || scalar == "\r" || scalar == "\t" {
            scalars.append(" ")
        } else if scalar.properties.generalCategory != .control && !isDirectionControl(scalar) {
            scalars.append(scalar)
        }
    }
    let clean = String(scalars)
    return clean.count > maxLength ? String(clean.prefix(maxLength)) + ellipsis : clean
}

private func isDirectionControl(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return true
    default: return false
    }
}
