import Foundation

/// A settings file as a settings screen: its values as labelled controls (switches, menus,
/// numbers, text) in sections, worked out from the file alone, for any game. Each setting
/// changes one `ConfigEntry` of the `ConfigDocument`, by its id.
public struct ConfigSetting: Identifiable, Equatable, Sendable {
    public enum Control: Equatable, Sendable {
        /// A switch; the words it writes, in the case the file uses ("true"/"false", "On"/"Off"...).
        case toggle(on: String, off: String)
        /// A menu of the values the file itself lists (an XML option's enum values).
        case choice([String])
        /// A whole number, stepped by 1.
        case integer
        /// A decimal number, stepped by its last digit and written with as many decimals.
        case decimal(places: Int)
        case text
    }

    /// The `ConfigEntry` id of the value.
    public let id: Int
    /// For people: "Shadow Quality" for `ShadowQuality`, an XML option's own name.
    public let label: String
    /// The name as the file has it, shown small under the label.
    public let key: String
    public let value: String
    public let control: Control
}

public struct ConfigFormSection: Identifiable, Equatable, Sendable {
    /// The section as the file has it ("" for values at the top).
    public let id: String
    public let title: String
    public var settings: [ConfigSetting]
}

public enum ConfigForm {
    /// The document's values as a settings screen, in the file's order.
    public static func sections(for document: ConfigDocument) -> [ConfigFormSection] {
        var order: [String] = []
        var bySection: [String: [ConfigSetting]] = [:]
        func add(_ section: String, _ setting: ConfigSetting) {
            if bySection[section] == nil { order.append(section) }
            bySection[section, default: []].append(setting)
        }

        // XML elements that name an option and hold its value (`<OPTION Name="DirectX 12"
        // Type="Bool" Value="false" />`) are one setting; their other attributes and the
        // elements listing an enum's values are not shown on their own.
        var hidden = Set<Int>()
        // by the id of the element's first attribute: the setting it is shown as, and where
        var collapsed: [Int: (section: String, setting: ConfigSetting)] = [:]
        if document.format == .xml {
            let byElement = Dictionary(grouping: document.entries.filter { if case .xmlAttribute = $0.style { return true }; return false },
                                       by: \.section)
            for entry in document.entries {
                guard case .xmlAttribute = entry.style, !hidden.contains(entry.id), let attributes = byElement[entry.section],
                      attributes.first?.id == entry.id,
                      let value = attributes.first(where: { valueKeys.contains($0.key.lowercased()) }) else { continue }
                // `<OPTION Name="Bloom" Value="true" />`, or an element holding just a value
                // (`<DISPLAYNAME Value="..." />`), named by the element
                let elementName = entry.section.split(separator: "/").last.map { String($0.split(separator: "[").first ?? $0) } ?? ""
                let named = attributes.first(where: { nameKeys.contains($0.key.lowercased()) })
                guard named != nil || attributes.count == 1 else { continue }
                let name = named?.value ?? elementName
                let label = named?.value ?? humanized(elementName)
                let type = attributes.first { $0.key.lowercased() == "type" }?.value.lowercased()
                let options = named == nil ? [] : enumOptions(below: entry.section, in: document.entries, hiding: &hidden)
                var control = control(for: value.value, key: name)
                if type == "bool" || type == "boolean", let toggle = toggle(for: value.value) { control = toggle }
                else if !options.isEmpty { control = .choice(options.contains(value.value) ? options : [value.value] + options) }
                else if type == "string" { control = .text }
                attributes.forEach { hidden.insert($0.id) }
                collapsed[entry.id] = (parent(of: entry.section),
                                       ConfigSetting(id: value.id, label: label, key: name, value: value.value, control: control))
            }
        }
        for entry in document.entries {
            if let (section, setting) = collapsed[entry.id] { add(section, setting); continue }
            guard !hidden.contains(entry.id) else { continue }
            add(entry.section, ConfigSetting(id: entry.id, label: label(for: entry.key, isBool: entry.kind == .bool),
                                             key: entry.key, value: entry.value, control: control(for: entry.value, key: entry.key)))
        }
        return order.map { ConfigFormSection(id: $0, title: title(for: $0), settings: bySection[$0] ?? []) }
    }

    static let nameKeys: Set<String> = ["name", "key", "id", "setting"]
    static let valueKeys: Set<String> = ["value", "val", "current", "currentvalue"]

    /// The values listed by the elements below an option (`<ENUM EnumValue="High" />`).
    static func enumOptions(below path: String, in entries: [ConfigEntry], hiding hidden: inout Set<Int>) -> [String] {
        var options: [String] = []
        var seen = Set<String>()
        for entry in entries where entry.section.hasPrefix(path + "/") {
            hidden.insert(entry.id)
            guard case .xmlAttribute = entry.style, !seen.contains(entry.section),
                  ["enumvalue", "value", "name", "option"].contains(entry.key.lowercased()) else { continue }
            seen.insert(entry.section)
            options.append(entry.value)
        }
        return options
    }

    static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// The control a value gets from how it reads.
    static func control(for value: String, key: String) -> ConfigSetting.Control {
        if let toggle = toggle(for: value) { return toggle }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed == value, !trimmed.isEmpty else { return .text }
        if trimmed.range(of: #"^[-+]?[0-9]+$"#, options: .regularExpression) != nil, trimmed.count < 16 { return .integer }
        if trimmed.range(of: #"^[-+]?[0-9]*\.([0-9]+)$"#, options: .regularExpression) != nil, let dot = trimmed.firstIndex(of: ".") {
            return .decimal(places: trimmed.distance(from: dot, to: trimmed.endIndex) - 1)
        }
        return .text
    }

    /// A switch for true/false, yes/no and on/off, writing the case the file uses.
    static func toggle(for value: String) -> ConfigSetting.Control? {
        let pairs = [("true", "false"), ("yes", "no"), ("on", "off"), ("enabled", "disabled")]
        guard let pair = pairs.first(where: { $0.0 == value.lowercased() || $0.1 == value.lowercased() }) else { return nil }
        func styled(_ word: String) -> String {
            if value == value.uppercased() { return word.uppercased() }
            if value.first?.isUppercase == true { return word.capitalized }
            return word
        }
        return .toggle(on: styled(pair.0), off: styled(pair.1))
    }

    /// "Shadow Quality" for `ShadowQuality`, `shadow_quality`, `r.ShadowQuality`, `bShadows` (a
    /// switch's Unreal prefix dropped).
    public static func label(for key: String, isBool: Bool = false) -> String {
        var name = key
        if let dot = name.lastIndex(of: "."), name.index(after: dot) < name.endIndex { name = String(name[name.index(after: dot)...]) }
        if isBool, name.count > 2, name.first == "b", name.dropFirst().first?.isUppercase == true,
           name.dropFirst(2).first?.isLowercase == true {
            name = String(name.dropFirst())
        }
        return humanized(name)
    }

    /// A section's title: its last part, readable ("Game User Settings" for
    /// `/Script/Engine.GameUserSettings`, "Graphics" for `settings.graphics`).
    static func title(for section: String) -> String {
        guard !section.isEmpty else { return "" }
        var last = section.split(whereSeparator: { $0 == "/" || $0 == "." }).last.map(String.init) ?? section
        if let bracket = last.firstIndex(of: "["), last.hasSuffix("]") {
            last = String(last[..<bracket]) + " " + last[last.index(after: bracket)..<last.index(before: last.endIndex)]
        }
        return humanized(last)
    }

    static func humanized(_ name: String) -> String {
        var words: [String] = []
        var word = ""
        let chars = Array(name)
        for (i, c) in chars.enumerated() {
            if c == "_" || c == "-" || c == " " || c == "." || c == "/" {
                if !word.isEmpty { words.append(word); word = "" }
                continue
            }
            if !word.isEmpty, c.isUppercase {
                let previous = chars[i - 1]
                let nextIsLower = i + 1 < chars.count && chars[i + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                    words.append(word); word = ""
                }
            }
            word.append(c)
        }
        if !word.isEmpty { words.append(word) }
        guard !words.isEmpty else { return name }
        return words.map { w in
            // short ALL-CAPS words are acronyms (SSAO, FOV, HDR); longer ones are shouted names
            if w == w.uppercased(), w.contains(where: \.isLetter) { return w.count <= 4 ? w : w.capitalized }
            return w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }

    /// The next value for a number's stepper, written like the old one.
    public static func stepped(_ value: String, by direction: Int, control: ConfigSetting.Control) -> String {
        switch control {
        case .integer:
            guard let number = Int(value.trimmingCharacters(in: .whitespaces)) else { return value }
            return String(number + direction)
        case .decimal(let places):
            guard let number = Double(value.trimmingCharacters(in: .whitespaces)) else { return value }
            let step = pow(10, -Double(places))
            return String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), number + Double(direction) * step)
        default:
            return value
        }
    }
}
