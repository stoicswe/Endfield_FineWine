import Foundation

/// A text file as it was read: its text and how it was encoded, so that it is written back the
/// same way. Windows games write settings as UTF-8 (with or without a byte order mark), as
/// UTF-16 (Unreal Engine's and many Windows programs' INI files) or in the Windows code page.
public struct TextFileContents: Equatable, Sendable {
    public enum Encoding: String, Equatable, Sendable {
        case utf8, utf8BOM, utf16LE, utf16BE, windows1252
    }

    public var text: String
    public var encoding: Encoding

    public init(text: String, encoding: Encoding) {
        self.text = text
        self.encoding = encoding
    }

    /// The largest file opened as text.
    public static let sizeLimit = 8 << 20

    /// The text in `data`, or nil when it is not text (a saved game, an image, ...).
    public static func decode(_ data: Data) -> TextFileContents? {
        guard data.count <= sizeLimit else { return nil }
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8).map { .init(text: $0, encoding: .utf8BOM) }
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian).flatMap(textOnly).map { .init(text: $0, encoding: .utf16LE) }
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian).flatMap(textOnly).map { .init(text: $0, encoding: .utf16BE) }
        }
        if bytes.contains(0) {
            // UTF-16 without a byte order mark: mostly Latin text, so every other byte is zero.
            guard bytes.count % 2 == 0, bytes.count >= 2 else { return nil }
            let oddZeros = stride(from: 1, to: bytes.count, by: 2).filter { bytes[$0] == 0 }.count
            let evenZeros = stride(from: 0, to: bytes.count, by: 2).filter { bytes[$0] == 0 }.count
            if oddZeros * 10 >= bytes.count / 2 * 7, evenZeros == 0 {
                return String(data: data, encoding: .utf16LittleEndian).flatMap(textOnly).map { .init(text: $0, encoding: .utf16LE) }
            }
            return nil
        }
        if let text = String(data: data, encoding: .utf8) {
            return textOnly(text).map { .init(text: $0, encoding: .utf8) }
        }
        return String(data: data, encoding: .windowsCP1252).flatMap(textOnly).map { .init(text: $0, encoding: .windows1252) }
    }

    /// Text with control characters other than tabs and line ends in it is taken for binary.
    private static func textOnly(_ text: String) -> String? {
        var controls = 0, total = 0
        for scalar in text.unicodeScalars {
            total += 1
            if scalar.value < 0x20, scalar != "\t", scalar != "\n", scalar != "\r", scalar != "\u{0C}" { controls += 1 }
            if scalar.value == 0 { return nil }
        }
        return controls * 100 > max(total, 1) ? nil : text
    }

    /// The text encoded as it was read. Characters the Windows code page lacks make it UTF-8
    /// with a byte order mark, which Windows programs read as well.
    public func encoded() -> Data {
        switch encoding {
        case .utf8: return Data(text.utf8)
        case .utf8BOM: return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        case .utf16LE: return Data([0xFF, 0xFE]) + (text.data(using: .utf16LittleEndian) ?? Data())
        case .utf16BE: return Data([0xFE, 0xFF]) + (text.data(using: .utf16BigEndian) ?? Data())
        case .windows1252:
            return text.data(using: .windowsCP1252) ?? (Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8))
        }
    }
}

/// How a settings file is laid out, for editing it as names and values.
public enum ConfigFormat: String, CaseIterable, Sendable {
    /// `[Section]` headings and `name=value` lines (INI, CFG, Unreal Engine's settings).
    case ini
    /// `name=value` or `name value` lines without headings (CFG, CONF, properties).
    case keyValue
    case json
    case xml
    /// A Lua table: `{ name = value, ["name"] = value, }` (Snowdrop games such as The Division).
    case lua
    /// Only as text.
    case text

    /// The format a file is most likely in, from its name and the start of its text.
    public static func guess(fileName: String, text: String) -> ConfigFormat {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let first = text.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.contains($0) }
        switch ext {
        case "json", "jsonc": return .json
        case "xml", "config", "xaml", "plist", "manifest": return .xml
        case "ini", "inf": return .ini
        case "lua": return .lua
        case "cfg", "conf", "properties", "prefs", "txt", "set", "settings", "opt", "":
            if first == "{", LuaParser.looksLikeLua(text) { return .lua }
            if first == "{" || first == "[" && !text.contains("=") { return .json }
            if first == "<" { return .xml }
            if text.range(of: #"(?m)^\s*\[[^\]\n]+\]\s*$"#, options: .regularExpression) != nil { return .ini }
            return .keyValue
        default:
            if first == "{" { return .json }
            if first == "<" { return .xml }
            return .text
        }
    }
}

/// One value in a settings file that can be changed.
public struct ConfigEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable { case text, number, bool, null }

    public let id: Int
    /// Where it is: an INI section, the JSON object or the XML element holding it ("" for the top).
    public let section: String
    /// Its name: an INI or JSON key, an XML attribute or element name.
    public let key: String
    /// The value as it reads (quotes and escapes removed).
    public let value: String
    public let kind: Kind
    /// What is replaced in the text when the value changes.
    let range: Range<String.Index>
    let style: Style

    enum Style: Equatable, Sendable {
        /// Written as given.
        case raw
        /// A JSON value: strings quoted and escaped, numbers and literals as they are.
        case json
        /// An XML attribute in these quotes.
        case xmlAttribute(Character)
        /// XML element text.
        case xmlText
    }
}

public struct ConfigEditError: LocalizedError, Equatable {
    public let key: String
    public let reason: String
    public var errorDescription: String? { tr("gamefiles.err_value", key, reason) }
}

/// A settings file read as names and values. Values are changed in place in the original text,
/// so that comments, order, spacing and line ends stay as the game wrote them.
public struct ConfigDocument: Sendable {
    public let format: ConfigFormat
    public let text: String
    public let entries: [ConfigEntry]

    /// The file's values, or nil when its text does not fit the format (or has none).
    public static func parse(_ text: String, format: ConfigFormat) -> ConfigDocument? {
        let entries: [ConfigEntry]?
        switch format {
        case .ini: entries = LineParser.parse(text, sections: true, spaceSeparated: false)
        case .keyValue: entries = LineParser.parse(text, sections: true, spaceSeparated: true)
        case .json: var scanner = JSONScanner(text); entries = scanner.parse()
        case .xml: var scanner = XMLScanner(text); entries = scanner.parse()
        case .lua: entries = LuaParser.parse(text)
        case .text: entries = nil
        }
        guard let entries, !entries.isEmpty else { return nil }
        return ConfigDocument(format: format, text: text, entries: entries)
    }

    /// The text with the values in `changes` (by entry id) put in. Throws for a value that does
    /// not fit its entry, such as a word for a JSON number.
    public func applying(_ changes: [Int: String]) throws -> String {
        var replacements: [(Range<String.Index>, String)] = []
        for entry in entries {
            guard let value = changes[entry.id], value != entry.value else { continue }
            replacements.append((entry.range, try Self.written(value, for: entry)))
        }
        var result = text
        for (range, value) in replacements.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(range, with: value)
        }
        return result
    }

    static func written(_ value: String, for entry: ConfigEntry) throws -> String {
        switch entry.style {
        case .raw:
            guard !value.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) else {
                throw ConfigEditError(key: entry.key, reason: tr("gamefiles.err_one_line"))
            }
            return value
        case .xmlAttribute(let quote):
            return XMLScanner.escape(value, quote: quote)
        case .xmlText:
            return XMLScanner.escape(value, quote: nil)
        case .json:
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            switch entry.kind {
            case .text: return JSONScanner.quote(value)
            case .number:
                guard trimmed.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil else {
                    throw ConfigEditError(key: entry.key, reason: tr("gamefiles.err_number"))
                }
                return trimmed
            case .bool:
                guard trimmed == "true" || trimmed == "false" else {
                    throw ConfigEditError(key: entry.key, reason: tr("gamefiles.err_bool"))
                }
                return trimmed
            case .null:
                // null may become any value: a literal or number as it is, anything else a string
                if ["null", "true", "false"].contains(trimmed)
                    || trimmed.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil {
                    return trimmed
                }
                return JSONScanner.quote(value)
            }
        }
    }
}

// MARK: - INI and name=value lines

enum LineParser {
    static func parse(_ text: String, sections: Bool, spaceSeparated: Bool) -> [ConfigEntry]? {
        var entries: [ConfigEntry] = []
        var section = ""
        let scalars = text.unicodeScalars
        var lineStart = scalars.startIndex
        while lineStart < scalars.endIndex {
            var lineEnd = lineStart
            while lineEnd < scalars.endIndex, scalars[lineEnd] != "\n" { lineEnd = scalars.index(after: lineEnd) }
            let next = lineEnd < scalars.endIndex ? scalars.index(after: lineEnd) : lineEnd
            // the line without its \r and the spaces around it
            var end = lineEnd
            while end > lineStart, isSpace(scalars[scalars.index(before: end)]) || scalars[scalars.index(before: end)] == "\r" {
                end = scalars.index(before: end)
            }
            var start = lineStart
            if start == text.startIndex, start < end, scalars[start] == "\u{FEFF}" { start = scalars.index(after: start) }
            while start < end, isSpace(scalars[start]) { start = scalars.index(after: start) }
            defer { lineStart = next }
            guard start < end else { continue }
            let line = String(scalars[start..<end])
            if line.hasPrefix(";") || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if sections, line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            // name=value; else (for CFG-like files) name value
            var separator = start
            while separator < end, scalars[separator] != "=" { separator = scalars.index(after: separator) }
            var keyEnd = separator
            if separator == end {
                guard spaceSeparated else { continue }
                separator = start
                while separator < end, !isSpace(scalars[separator]) { separator = scalars.index(after: separator) }
                guard separator < end else { continue }
                keyEnd = separator
            }
            while keyEnd > start, isSpace(scalars[scalars.index(before: keyEnd)]) { keyEnd = scalars.index(before: keyEnd) }
            guard keyEnd > start else { continue }
            var valueStart = scalars.index(after: separator)
            while valueStart < end, isSpace(scalars[valueStart]) { valueStart = scalars.index(after: valueStart) }
            var valueEnd = end
            // one quoted value: the quotes stay, what is inside them is the value
            if valueEnd > valueStart, scalars.distance(from: valueStart, to: valueEnd) >= 2,
               let quote = Optional(scalars[valueStart]), quote == "\"" || quote == "'",
               scalars[scalars.index(before: valueEnd)] == quote,
               !scalars[scalars.index(after: valueStart)..<scalars.index(before: valueEnd)].contains(quote) {
                valueStart = scalars.index(after: valueStart)
                valueEnd = scalars.index(before: valueEnd)
            }
            let value = String(scalars[valueStart..<valueEnd])
            entries.append(ConfigEntry(id: entries.count, section: section, key: String(scalars[start..<keyEnd]),
                                       value: value, kind: kind(of: value), range: valueStart..<valueEnd, style: .raw))
        }
        return entries
    }

    static func isSpace(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" }

    static func kind(of value: String) -> ConfigEntry.Kind {
        let lower = value.lowercased()
        if ["true", "false"].contains(lower) { return .bool }
        if Double(value) != nil { return .number }
        return .text
    }
}

// MARK: - Lua tables

/// `name = value,` lines of a Lua table, one value to a line; `name = {` opens a nested table
/// (a section), `}` closes it. Strings keep their quotes in the file, numbers and true/false
/// are written as they are.
enum LuaParser {
    static func looksLikeLua(_ text: String) -> Bool {
        text.range(of: #"(?m)^\s*(\["[^"\n]+"\]|[A-Za-z_][A-Za-z0-9_]*)\s*=[^=]"#, options: .regularExpression) != nil
    }

    static func parse(_ text: String) -> [ConfigEntry]? {
        var entries: [ConfigEntry] = []
        var stack: [String] = []
        var depth = 0
        let scalars = text.unicodeScalars
        var lineStart = scalars.startIndex
        while lineStart < scalars.endIndex {
            var lineEnd = lineStart
            while lineEnd < scalars.endIndex, scalars[lineEnd] != "\n" { lineEnd = scalars.index(after: lineEnd) }
            let next = lineEnd < scalars.endIndex ? scalars.index(after: lineEnd) : lineEnd
            defer { lineStart = next }
            var start = lineStart, end = lineEnd
            if start == text.startIndex, start < end, scalars[start] == "\u{FEFF}" { start = scalars.index(after: start) }
            while start < end, LineParser.isSpace(scalars[start]) { start = scalars.index(after: start) }
            while end > start, LineParser.isSpace(scalars[scalars.index(before: end)]) || scalars[scalars.index(before: end)] == "\r" {
                end = scalars.index(before: end)
            }
            guard start < end else { continue }
            let line = String(scalars[start..<end])
            if line.hasPrefix("--") { continue }
            if line == "{" { depth += 1; continue }
            if line.hasPrefix("}") {
                if depth > stack.count { depth -= 1 } else if !stack.isEmpty { stack.removeLast(); depth -= 1 }
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            var key = line[..<eq].trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("["), key.hasSuffix("]") {
                key = String(key.dropFirst().dropLast())
                if key.count >= 2, key.hasPrefix("\""), key.hasSuffix("\"") { key = String(key.dropFirst().dropLast()) }
            }
            guard !key.isEmpty else { continue }
            // the value, without a trailing comma (or semicolon) and a -- comment
            var valueStart = start
            while scalars[valueStart] != "=" { valueStart = scalars.index(after: valueStart) }
            valueStart = scalars.index(after: valueStart)
            while valueStart < end, LineParser.isSpace(scalars[valueStart]) { valueStart = scalars.index(after: valueStart) }
            // a -- comment outside quotes ends the value
            var valueEnd = valueStart
            var quote: Unicode.Scalar?
            while valueEnd < end {
                let c = scalars[valueEnd]
                if let q = quote { if c == q { quote = nil } }
                else if c == "\"" || c == "'" { quote = c }
                else if c == "-", scalars.index(after: valueEnd) < end, scalars[scalars.index(after: valueEnd)] == "-" { break }
                valueEnd = scalars.index(after: valueEnd)
            }
            while valueEnd > valueStart, LineParser.isSpace(scalars[scalars.index(before: valueEnd)]) { valueEnd = scalars.index(before: valueEnd) }
            if valueEnd > valueStart, [",", ";"].contains(scalars[scalars.index(before: valueEnd)]) { valueEnd = scalars.index(before: valueEnd) }
            while valueEnd > valueStart, LineParser.isSpace(scalars[scalars.index(before: valueEnd)]) { valueEnd = scalars.index(before: valueEnd) }
            let raw = String(scalars[valueStart..<valueEnd])
            if raw == "{" { stack.append(key); depth += 1; continue }
            if raw.hasPrefix("{") { continue } // a table on one line: not offered
            guard !raw.isEmpty else { continue }
            var range = valueStart..<valueEnd
            if raw.count >= 2, let q = raw.first, q == "\"" || q == "'", raw.last == q,
               !raw.dropFirst().dropLast().contains(q), !raw.contains("\\") {
                range = scalars.index(after: valueStart)..<scalars.index(before: valueEnd)
            } else if raw.first == "\"" || raw.first == "'" {
                continue
            }
            let value = String(scalars[range])
            entries.append(ConfigEntry(id: entries.count, section: stack.joined(separator: "."), key: key, value: value,
                                       kind: LineParser.kind(of: value), range: range, style: .raw))
        }
        return entries
    }
}

// MARK: - JSON

/// A lenient JSON reader (comments and trailing commas allowed) that keeps where each value is.
private struct JSONScanner {
    let text: String
    let scalars: String.UnicodeScalarView
    var i: String.Index
    var entries: [ConfigEntry] = []

    init(_ text: String) {
        self.text = text
        scalars = text.unicodeScalars
        i = scalars.startIndex
    }

    struct Failure: Error {}

    mutating func parse() -> [ConfigEntry]? {
        do {
            skipSpace()
            if i < scalars.endIndex, scalars[i] == "\u{FEFF}" { i = scalars.index(after: i); skipSpace() }
            try value(section: "", key: "")
            skipSpace()
            guard i == scalars.endIndex else { return nil }
            return entries
        } catch {
            return nil
        }
    }

    var current: Unicode.Scalar? { i < scalars.endIndex ? scalars[i] : nil }
    mutating func advance() { i = scalars.index(after: i) }

    mutating func skipSpace() {
        while let c = current {
            if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{FEFF}" { advance(); continue }
            if c == "/" {
                let n = scalars.index(after: i)
                guard n < scalars.endIndex else { return }
                if scalars[n] == "/" {
                    while let d = current, d != "\n" { _ = d; advance() }
                    continue
                }
                if scalars[n] == "*" {
                    advance(); advance()
                    while let d = current {
                        advance()
                        if d == "*", current == "/" { advance(); break }
                    }
                    continue
                }
            }
            return
        }
    }

    static func join(_ section: String, _ key: String) -> String {
        if section.isEmpty { return key }
        return key.hasPrefix("[") ? section + key : section + "." + key
    }

    mutating func value(section: String, key: String) throws {
        skipSpace()
        guard let c = current else { throw Failure() }
        let start = i
        switch c {
        case "{":
            advance()
            let here = Self.join(section, key)
            skipSpace()
            if current == "}" { advance(); return }
            while true {
                skipSpace()
                if current == "}" { advance(); return } // trailing comma
                guard current == "\"" else { throw Failure() }
                let name = try string()
                skipSpace()
                guard current == ":" else { throw Failure() }
                advance()
                try value(section: here, key: name)
                skipSpace()
                if current == "," { advance(); continue }
                if current == "}" { advance(); return }
                throw Failure()
            }
        case "[":
            advance()
            let here = Self.join(section, key)
            var index = 0
            skipSpace()
            if current == "]" { advance(); return }
            while true {
                skipSpace()
                if current == "]" { advance(); return }
                try value(section: here, key: "[\(index)]")
                index += 1
                skipSpace()
                if current == "," { advance(); continue }
                if current == "]" { advance(); return }
                throw Failure()
            }
        case "\"":
            let s = try string()
            add(section, key, s, .text, start..<i)
        default:
            while let d = current, !(d == "," || d == "}" || d == "]" || d == " " || d == "\t" || d == "\n" || d == "\r" || d == "/") {
                advance()
            }
            let literal = String(scalars[start..<i])
            switch literal {
            case "true", "false": add(section, key, literal, .bool, start..<i)
            case "null": add(section, key, literal, .null, start..<i)
            default:
                guard !literal.isEmpty, Double(literal) != nil else { throw Failure() }
                add(section, key, literal, .number, start..<i)
            }
        }
    }

    mutating func add(_ section: String, _ key: String, _ value: String, _ kind: ConfigEntry.Kind, _ range: Range<String.Index>) {
        // a value at the top, or in an array at the top, is named after its place
        entries.append(ConfigEntry(id: entries.count, section: section, key: key.isEmpty ? "(value)" : key,
                                   value: value, kind: kind, range: range, style: .json))
    }

    /// Reads a string at `i` (on its opening quote) and returns it without escapes.
    mutating func string() throws -> String {
        advance()
        var out = String.UnicodeScalarView()
        var pendingHigh: UInt32?
        while let c = current {
            advance()
            if c == "\"" { return String(out) }
            if c == "\\" {
                guard let e = current else { throw Failure() }
                advance()
                switch e {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "b": out.append("\u{08}")
                case "f": out.append("\u{0C}")
                case "u":
                    var hex = ""
                    for _ in 0..<4 {
                        guard let h = current else { throw Failure() }
                        hex.unicodeScalars.append(h)
                        advance()
                    }
                    guard let code = UInt32(hex, radix: 16) else { throw Failure() }
                    if (0xD800..<0xDC00).contains(code) { pendingHigh = code; continue }
                    if (0xDC00..<0xE000).contains(code), let high = pendingHigh {
                        pendingHigh = nil
                        if let s = Unicode.Scalar(0x10000 + ((high - 0xD800) << 10) + (code - 0xDC00)) { out.append(s) }
                        continue
                    }
                    if let s = Unicode.Scalar(code) { out.append(s) }
                default: out.append(e) // \" \\ \/
                }
                continue
            }
            out.append(c)
        }
        throw Failure()
    }

    static func quote(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) }
                else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }
}

// MARK: - XML

/// A small XML reader that keeps where each attribute value and each element's text is.
/// Elements whose only content is text can have it changed; mixed content and CDATA are left.
private struct XMLScanner {
    let text: String
    let scalars: String.UnicodeScalarView
    var i: String.Index
    var entries: [ConfigEntry] = []

    init(_ text: String) {
        self.text = text
        scalars = text.unicodeScalars
        i = scalars.startIndex
    }

    struct Failure: Error {}

    final class Element {
        let name: String
        let path: String
        var childCounts: [String: Int] = [:]
        var hasChildren = false
        var hasOther = false // CDATA or comments inside: its text is not offered
        let contentStart: String.Index
        init(name: String, path: String, contentStart: String.Index) {
            self.name = name
            self.path = path
            self.contentStart = contentStart
        }
    }

    var current: Unicode.Scalar? { i < scalars.endIndex ? scalars[i] : nil }
    mutating func advance() { i = scalars.index(after: i) }

    func starts(with s: String) -> Bool {
        var j = i
        for c in s.unicodeScalars {
            guard j < scalars.endIndex, scalars[j] == c else { return false }
            j = scalars.index(after: j)
        }
        return true
    }

    mutating func skip(past end: String) throws {
        while i < scalars.endIndex {
            if starts(with: end) {
                for _ in end.unicodeScalars { advance() }
                return
            }
            advance()
        }
        throw Failure()
    }

    mutating func parse() -> [ConfigEntry]? {
        var stack: [Element] = []
        var sawRoot = false
        do {
            while i < scalars.endIndex {
                guard current == "<" else { advance(); continue }
                if starts(with: "<!--") { stack.last?.hasOther = true; try skip(past: "-->"); continue }
                if starts(with: "<![CDATA[") { stack.last?.hasOther = true; try skip(past: "]]>"); continue }
                if starts(with: "<?") { try skip(past: "?>"); continue }
                if starts(with: "<!") {
                    var depth = 0
                    while let c = current {
                        advance()
                        if c == "[" { depth += 1 }
                        if c == "]" { depth -= 1 }
                        if c == ">", depth <= 0 { break }
                    }
                    continue
                }
                if starts(with: "</") {
                    advance(); advance()
                    let tagStart = scalars.index(i, offsetBy: -2)
                    let name = readName()
                    while let c = current, c != ">" { _ = c; advance() }
                    guard current == ">", let element = stack.popLast(), element.name == name else { throw Failure() }
                    advance()
                    if !element.hasChildren, !element.hasOther {
                        addText(of: element, from: element.contentStart, to: tagStart, parent: stack.last)
                    }
                    continue
                }
                // a start tag
                advance()
                let name = readName()
                guard !name.isEmpty else { throw Failure() }
                if stack.isEmpty {
                    guard !sawRoot else { throw Failure() }
                    sawRoot = true
                }
                let parent = stack.last
                parent?.hasChildren = true
                let count = (parent?.childCounts[name] ?? 0) + 1
                parent?.childCounts[name] = count
                let component = count > 1 ? "\(name)[\(count)]" : name
                let path = parent.map { $0.path + "/" + component } ?? component
                // attributes
                while true {
                    skipSpace()
                    guard let c = current else { throw Failure() }
                    if c == "/" {
                        advance()
                        guard current == ">" else { throw Failure() }
                        advance()
                        break
                    }
                    if c == ">" {
                        advance()
                        stack.append(Element(name: name, path: path, contentStart: i))
                        break
                    }
                    let attribute = readName()
                    guard !attribute.isEmpty else { throw Failure() }
                    skipSpace()
                    guard current == "=" else { throw Failure() }
                    advance()
                    skipSpace()
                    guard let quote = current, quote == "\"" || quote == "'" else { throw Failure() }
                    advance()
                    let valueStart = i
                    while let d = current, d != quote { _ = d; advance() }
                    guard current == quote else { throw Failure() }
                    let range = valueStart..<i
                    advance()
                    let value = Self.unescape(String(scalars[range]))
                    entries.append(ConfigEntry(id: entries.count, section: path, key: attribute, value: value,
                                               kind: LineParser.kind(of: value), range: range,
                                               style: .xmlAttribute(Character(quote))))
                }
            }
            guard stack.isEmpty, sawRoot else { return nil }
            return entries
        } catch {
            return nil
        }
    }

    mutating func addText(of element: Element, from start: String.Index, to end: String.Index, parent: Element?) {
        var s = start, e = end
        while s < e, Self.isSpace(scalars[s]) { s = scalars.index(after: s) }
        while e > s, Self.isSpace(scalars[scalars.index(before: e)]) { e = scalars.index(before: e) }
        let value = Self.unescape(String(scalars[s..<e]))
        let section = parent?.path ?? ""
        let key = element.path.split(separator: "/").last.map(String.init) ?? element.name
        entries.append(ConfigEntry(id: entries.count, section: section, key: key, value: value,
                                   kind: LineParser.kind(of: value), range: s..<e, style: .xmlText))
    }

    static func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" }

    mutating func skipSpace() { while let c = current, Self.isSpace(c) { advance() } }

    mutating func readName() -> String {
        let start = i
        while let c = current, !(Self.isSpace(c) || c == "=" || c == ">" || c == "/" || c == "<" || c == "\"" || c == "'") {
            advance()
        }
        return String(scalars[start..<i])
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            guard let semi = rest[amp...].firstIndex(of: ";"), rest.distance(from: amp, to: semi) <= 10 else {
                out += rest[amp...]
                return out
            }
            let name = String(rest[rest.index(after: amp)..<semi])
            switch name {
            case "lt": out += "<"
            case "gt": out += ">"
            case "amp": out += "&"
            case "quot": out += "\""
            case "apos": out += "'"
            default:
                if name.hasPrefix("#x") || name.hasPrefix("#X"), let code = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(code) {
                    out.unicodeScalars.append(u)
                } else if name.hasPrefix("#"), let code = UInt32(name.dropFirst()), let u = Unicode.Scalar(code) {
                    out.unicodeScalars.append(u)
                } else {
                    out += rest[amp...semi]
                }
            }
            rest = rest[rest.index(after: semi)...]
        }
        return out + rest
    }

    static func escape(_ s: String, quote: Character?) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where quote == "\"": out += "&quot;"
            case "'" where quote == "'": out += "&apos;"
            default: out.append(c)
            }
        }
        return out
    }
}
