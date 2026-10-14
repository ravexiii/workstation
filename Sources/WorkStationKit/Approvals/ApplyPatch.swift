import Foundation

/** Так Codex зовёт правку файлов: во входе — command с патчем целиком. */
let applyPatchTool = "apply_patch"

private let beginMarker = "*** Begin Patch"
private let endMarker = "*** End Patch"
private let endOfFileMarker = "*** End of File"
private let addPrefix = "*** Add File: "
private let deletePrefix = "*** Delete File: "
private let updatePrefix = "*** Update File: "
private let movePrefix = "*** Move to: "

/** Строка патча, какой её видит человек на карточке. */
private enum PatchLine {
    case added(String)
    case removed(String)
    case context(String)
    case header(String)
    case addFile(String)
    case deleteFile(String)
    case updateFile(String)
    case moveTo(String)
    /** Служебная строка без действия: конец патча, «конец файла», пустые строки после конца. */
    case marker
    /** Такую строку Codex не примет — или поймёт не так, как её можно показать. */
    case unknown(String)
}

/** Где мы в патче: от этого зависит, как Codex прочтёт строку. */
private enum PatchMode {
    case started
    case addFile
    case deleteFile
    case updateFile
    case ended
}

/**
 * Строки патча так, как их читает парсер Codex (codex-rs/apply-patch, streaming_parser.rs): заголовки файлов
 * вне правки ищутся в строке без пробелов по краям — « *** Delete File: x» после добавленного файла тоже удаление;
 * внутри правки — без пробелов справа, а строка с пробелом в начале — контекст. Иначе карточка показала бы одно,
 * а Codex сделал бы другое. nil — не патч.
 */
private func patchLines(_ patch: String) -> [PatchLine]? {
    // Как str::lines в Rust: делит по \n и убирает \r в конце строки
    let lines = patch.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        .map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    guard lines.first.map(trimmed) == beginMarker, lines.count > 1, lines.last.map(trimmed) == endMarker else { return nil }
    var mode = PatchMode.started
    return lines.dropFirst().map { line in
        let (parsed, next) = parse(line, mode: mode)
        mode = next
        return parsed
    }
}

private func parse(_ line: String, mode: PatchMode) -> (PatchLine, PatchMode) {
    switch mode {
    case .started, .addFile, .deleteFile:
        if let header = fileHeader(trimmed(line)) { return header }
        if mode == .addFile, let rest = line.dropping(prefix: "+") { return (.added(rest), mode) }
        return (.unknown(line), mode)
    case .updateFile:
        return parseUpdate(line)
    case .ended:
        return (trimmed(line).isEmpty ? .marker : .unknown(line), mode)
    }
}

private func parseUpdate(_ line: String) -> (PatchLine, PatchMode) {
    let updateLine = trimmedEnd(line)
    if let header = fileHeader(updateLine) { return header }
    let parsed: PatchLine
    if let path = updateLine.dropping(prefix: movePrefix) {
        parsed = .moveTo(path)
    } else if updateLine == "@@" || updateLine.hasPrefix("@@ ") {
        parsed = .header(updateLine)
    } else if updateLine == endOfFileMarker {
        parsed = .marker
    } else if line.isEmpty {
        parsed = .context("")
    } else if let rest = line.dropping(prefix: " ") {
        parsed = .context(rest)
    } else if let rest = line.dropping(prefix: "+") {
        parsed = .added(rest)
    } else if let rest = line.dropping(prefix: "-") {
        parsed = .removed(rest)
    } else {
        parsed = .unknown(line)
    }
    return (parsed, .updateFile)
}

/** Начало файла или конец патча; путь — остаток строки, как у Codex. */
private func fileHeader(_ text: String) -> (PatchLine, PatchMode)? {
    if text == endMarker { return (.marker, .ended) }
    if let path = text.dropping(prefix: addPrefix) { return (.addFile(path), .addFile) }
    if let path = text.dropping(prefix: deletePrefix) { return (.deleteFile(path), .deleteFile) }
    if let path = text.dropping(prefix: updatePrefix) { return (.updateFile(path), .updateFile) }
    return nil
}

private func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func trimmedEnd(_ text: String) -> String {
    String(text.reversed().drop { $0.isWhitespace }.reversed())
}

/** Все файлы, которые трогает патч, включая новые имена при переносе; не патч — пусто. */
func applyPatchPaths(_ patch: String) -> [String] {
    (patchLines(patch) ?? []).compactMap { line in
        switch line {
        case .addFile(let path), .deleteFile(let path), .updateFile(let path), .moveTo(let path): return path
        default: return nil
        }
    }
}

/**
 * Патч для карточки: файл (путь от корня проекта) и под ним строки «− / +», как у правок Claude Code.
 * isWhole = false — не патч или в нём строки, которые Codex не примет или прочтёт иначе: тогда показан текст,
 * но разрешить нельзя.
 */
func applyPatchDetail(_ patch: String, shownPath: (String) -> String) -> (text: String, isWhole: Bool) {
    guard let lines = patchLines(patch) else { return (patch, false) }
    var isWhole = true
    let shown = lines.compactMap { line -> String? in
        switch line {
        case .marker: return nil
        case .addFile(let path): return "\(shownPath(path)) (новый файл)"
        case .deleteFile(let path): return "\(shownPath(path)) (удалить файл)"
        case .updateFile(let path): return shownPath(path)
        case .moveTo(let path): return "→ \(shownPath(path))"
        case .header(let text): return text
        case .added(let text): return "+ \(text)"
        case .removed(let text): return "− \(text)"
        case .context(let text): return "  \(text)"
        case .unknown(let text):
            isWhole = false
            return text
        }
    }
    return (shown.joined(separator: "\n"), isWhole)
}

/** «+12 −3» по строкам патча; не патч — nil. */
func applyPatchChangeSize(_ patch: String) -> String? {
    guard let lines = patchLines(patch) else { return nil }
    let added = lines.filter { if case .added = $0 { return true } else { return false } }.count
    let removed = lines.filter { if case .removed = $0 { return true } else { return false } }.count
    return "+\(added) −\(removed)"
}

extension String {
    /** Остаток после [prefix]; nil — строка начинается не с него. */
    func dropping(prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
