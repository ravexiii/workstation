import Foundation
import WorkStationKit

private let logTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    return formatter
}()

// Ошибка с текстом от сервера бывает длинной, но запись лога — одна строка
private let maxLogMessageLength = 2000

/**
 * Строка лога со временем — её видно в ~/Library/Logs/WorkStation.log. В сообщения попадает текст серверов и LCD,
 * поэтому без управляющих символов: одна запись — одна строка, и `status` не выведет в Терминал escape-коды.
 */
@Sendable func log(_ message: String) {
    print("\(logTimeFormatter.string(from: Date())) \(displaySafe(message, maxLength: maxLogMessageLength))")
}

/** Строка из терминала; nil — ввод закончился (Ctrl+D или stdin не терминал). */
func ask(_ prompt: String) -> String? {
    print(prompt, terminator: "")
    return readLine()?.trimmingCharacters(in: .whitespacesAndNewlines)
}
