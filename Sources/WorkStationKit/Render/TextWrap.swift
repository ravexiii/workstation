import CoreGraphics

private let ellipsis = "…"
// На странице LCD текст — несколько строк; длиннее строки (тема письма, описание задачи от сервера) дальше не смотрим,
// иначе раскладка слова на тысячи символов мерила бы каждый его префикс
private let maxWrappedCharacters = 2000

/**
 * Переносит текст по словам в строки шириной не больше [maxWidth].
 * Слишком длинные слова режутся по символам, а последняя строка при переполнении заканчивается многоточием.
 * Режем по Character (графемам), поэтому emoji и составные символы не разрываются.
 * [measure] вынесен параметром, чтобы логику можно было проверить без CoreText.
 */
func wrapText(_ text: String, maxWidth: CGFloat, maxLines: Int, measure: (String) -> CGFloat) -> [String] {
    precondition(maxLines > 0, "maxLines must be positive")

    var lines: [String] = []
    var line = ""

    // Слово режется, только когда до него дошла очередь: строки кончились — дальше не меряем
    for word in text.prefix(maxWrappedCharacters).split(whereSeparator: \.isWhitespace) {
        for token in splitToFit(String(word), maxWidth: maxWidth, measure: measure) {
            let candidate = line.isEmpty ? token : "\(line) \(token)"
            if line.isEmpty || measure(candidate) <= maxWidth {
                line = candidate
                continue
            }
            lines.append(line)
            if lines.count == maxLines { return ellipsizeLast(lines, maxWidth: maxWidth, measure: measure) }
            line = token
        }
    }
    if !line.isEmpty { lines.append(line) }
    return lines
}

private func splitToFit(_ word: String, maxWidth: CGFloat, measure: (String) -> CGFloat) -> [String] {
    if measure(word) <= maxWidth { return [word] }

    var chunks: [String] = []
    var chunk = ""
    for character in word {
        let candidate = chunk + String(character)
        if !chunk.isEmpty && measure(candidate) > maxWidth {
            chunks.append(chunk)
            chunk = String(character)
        } else {
            chunk = candidate
        }
    }
    if !chunk.isEmpty { chunks.append(chunk) }
    return chunks
}

private func ellipsizeLast(_ lines: [String], maxWidth: CGFloat, measure: (String) -> CGFloat) -> [String] {
    var last = lines[lines.count - 1]
    while !last.isEmpty && measure(last + ellipsis) > maxWidth { last.removeLast() }
    while last.last?.isWhitespace == true { last.removeLast() }
    return lines.dropLast() + [last + ellipsis]
}
