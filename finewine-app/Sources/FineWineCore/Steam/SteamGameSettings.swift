import Foundation

// Settings of a game started from Steam that can be changed from Steam itself, for one launch:
// docs/project-information/39-steam-game-settings-exploration.md, options A and B.
//
// A value arrives as a `FINEWINE_*` variable, in either of the two forms Steam's per-game
// Launch Options allow for a compatibility tool:
//
//     env FINEWINE_HUD=1 FINEWINE_VULKAN=kosmickrisp %command%     (what NotProton's page writes)
//     %command% FINEWINE_HUD=1                                     (words after the program)
//
// It is applied on top of the prefix's stored settings for that launch only and never saved.
// Only settings read at each launch are here; those written into the prefix's registry stay in
// FineWine's own settings.
//
// With NotProton installed, FineWine can also put these settings on the game's Steam page
// (Properties > Compatibility, under NotProton's "Developer" heading) by writing one plugin file
// of its own into NotProton's plugin folder (`NotProtonSettingsPage`).

/// A choice whose label FineWine already shows in its own settings: the strings key of its
/// `displayName`.
protocol SteamSettingChoice: RawRepresentable, CaseIterable, Sendable where RawValue == String {
    var displayNameKey: String { get }
}
extension GraphicsBackend: SteamSettingChoice { var displayNameKey: String { "backend.\(rawValue)" } }
extension VulkanDriver: SteamSettingChoice { var displayNameKey: String { "vulkandriver.\(rawValue)" } }
extension Direct3D12Backend: SteamSettingChoice {
    var displayNameKey: String { self == .vkd3dProton ? "d3d12backend.vkd3d_proton" : "d3d12backend.\(rawValue)" }
}
extension SyncMode: SteamSettingChoice { var displayNameKey: String { "sync.\(rawValue)" } }
extension FullScreenMode: SteamSettingChoice { var displayNameKey: String { "fullscreen.\(rawValue)" } }

/// A text from FineWine's strings files, in the language given (a code such as "ja").
public struct SteamText: Sendable {
    public let key: String
    public let arguments: [String]
    /// Further sentences, by key, put after the first.
    public var followedBy: [String] = []
    init(_ key: String, _ arguments: String...) { self.key = key; self.arguments = arguments }
    /// Not from the strings files: the same in every language ("75%").
    init(literal: String) { key = ""; arguments = [literal] }

    /// Languages whose sentences follow one another without a space.
    static let unspacedLanguages = ["ja", "zh", "th"]

    public func callAsFunction(_ language: String) -> String {
        if key.isEmpty { return arguments.first ?? "" }
        let strings = LanguageManager.shared
        let sentences = [strings.tr(key, language: language, args: arguments)]
            + followedBy.map { strings.tr($0, language: language) }
        let unspaced = Self.unspacedLanguages.contains { language == $0 || language.hasPrefix($0 + "-") }
        return sentences.joined(separator: unspaced ? "" : " ")
    }
}

/// One setting that can be changed from Steam.
public struct SteamGameSetting: Sendable {
    public typealias Text = SteamText
    /// The variable's name, as typed in Steam's launch options.
    public let name: String
    /// The row's label and description, as FineWine's own settings word them.
    let label: Text
    let description: Text?
    /// The values offered, each with its label.
    let choices: [(value: String, label: Text)]
    /// Values also accepted when typed by hand, mapped to one of `choices`.
    let aliases: [String: String]
    /// Whether the setting must be the same for every process of the prefix (sync mode, the
    /// Vulkan driver): it is then only changed while nothing runs in the prefix.
    let wholePrefix: Bool
    /// Whether it gets a row on NotProton's page. NotProton's page holds 32 plugin rows in all,
    /// shared with the user's other plugins, so the rest is launch options only.
    let onSteamPage: Bool
    /// Changes the settings for one value from `choices`.
    let apply: @Sendable (inout PrefixSettings, String) -> Void
    /// Whether `settings` already have that value.
    let holds: @Sendable (PrefixSettings, String) -> Bool

    public var values: [String] { choices.map(\.value) }

    /// A value as given, made one of `choices`; nil for a value that is not offered.
    func normalized(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if choices.contains(where: { $0.value == value }) { return value }
        return aliases[value]
    }
}

public enum SteamGameSettings {
    /// What every name begins with.
    public static let namePrefix = "FINEWINE_"
    private static let graphicsVariable = "FINEWINE_GRAPHICS"

    static let onOff: [(value: String, label: SteamGameSetting.Text)] = [("1", SteamText("app.on")), ("0", SteamText("app.off"))]
    static let onOffAliases = ["on": "1", "true": "1", "yes": "1", "off": "0", "false": "0", "no": "0"]

    static func toggle(_ name: String, _ label: SteamGameSetting.Text, _ description: SteamGameSetting.Text?,
                       onPage: Bool = true, _ path: WritableKeyPath<PrefixSettings, Bool> & Sendable) -> SteamGameSetting {
        SteamGameSetting(name: name, label: label, description: description,
                         choices: onOff, aliases: onOffAliases, wholePrefix: false, onSteamPage: onPage,
                         apply: { $0[keyPath: path] = $1 == "1" },
                         holds: { $0[keyPath: path] == ($1 == "1") })
    }

    static func list<Value: SteamSettingChoice>(
        _ name: String, _ label: SteamGameSetting.Text, _ description: SteamGameSetting.Text?,
        wholePrefix: Bool = false, aliases: [String: String] = [:],
        _ path: WritableKeyPath<PrefixSettings, Value> & Sendable) -> SteamGameSetting {
        SteamGameSetting(name: name, label: label, description: description,
                         choices: Value.allCases.map { value in (value: value.rawValue, label: SteamText(value.displayNameKey)) },
                         aliases: aliases, wholePrefix: wholePrefix, onSteamPage: true,
                         apply: { settings, value in if let v = Value(rawValue: value) { settings[keyPath: path] = v } },
                         holds: { settings, value in settings[keyPath: path].rawValue == value })
    }

    /// A description with the note that the setting waits for the prefix to be idle.
    static func wholePrefixNote(_ key: String) -> SteamGameSetting.Text {
        var text = SteamText(key)
        text.followedBy = ["steamsettings.whole_prefix_note"]
        return text
    }

    private static var graphicsDescription: SteamText {
        var text = SteamText("backend.scope_note")
        // This page is shared by every prefix, not specific to one runtime.
        text.followedBy = ["steamsettings.graphics_runtime_note"]
        return text
    }

    /// The render sizes offered on Steam's page; any whole percentage in
    /// `PrefixSettings.renderScaleRange` is accepted when typed.
    static let renderScales = ["50", "67", "75", "85"]

    /// Every setting that can be changed from Steam, in the order NotProton's page shows them.
    public static let all: [SteamGameSetting] = [
        list(graphicsVariable, SteamText("config.graphics_card"), graphicsDescription, \.graphicsBackend),
        list("FINEWINE_VULKAN", SteamText("config.vulkan_driver_label"), wholePrefixNote("vulkandriver.kosmickrisp_desc"),
             wholePrefix: true, aliases: ["mvk": "moltenvk", "kk": "kosmickrisp"], \.vulkanDriver),
        list("FINEWINE_D3D12", SteamText("config.d3d12_label"), SteamText("config.vkd3d_proton_needs_kosmickrisp"),
             aliases: ["proton": "vkd3d-proton", "vkd3d_proton": "vkd3d-proton"], \.direct3D12Backend),
        list("FINEWINE_SYNC", SteamText("config.sync_label"), wholePrefixNote("config.sync_detail"), wholePrefix: true,
             aliases: ["1": "msync", "on": "msync", "0": "standard", "off": "standard"], \.syncMode),
        toggle("FINEWINE_HUD", SteamText("config.metal_hud_title"), SteamText("config.metal_hud_desc"), \.metalHUD),
        toggle("FINEWINE_METALFX", SteamText("config.metalfx_upscale_title"), SteamText("config.metalfx_upscale_desc"), \.metalFXUpscaling),
        SteamGameSetting(
            name: "FINEWINE_RENDER_SCALE", label: SteamText("config.render_size_title"), description: SteamText("config.render_size_desc"),
            choices: [("0", SteamText("app.off"))] + renderScales.map { scale in (value: scale, label: SteamText(literal: scale + "%")) },
            aliases: ["off": "0", "no": "0", "100": "0"], wholePrefix: false, onSteamPage: true,
            apply: { settings, value in
                guard let scale = Int(value), scale > 0 else { settings.renderSizeEnabled = false; return }
                // A render size is only used with automatic MetalFX upscaling off.
                settings.renderSizeEnabled = true
                settings.metalFXUpscaling = false
                settings.renderScale = scale
            },
            holds: { settings, value in
                guard let scale = Int(value), scale > 0 else { return settings.effectiveRenderScale == nil }
                return settings.effectiveRenderScale == scale
            }),
        toggle("FINEWINE_DLSS", SteamText("config.dlss_metalfx_title"), SteamText("config.dlss_metalfx_general_desc"), \.dlssThroughMetalFX),
        toggle("FINEWINE_NVIDIA", SteamText("config.report_nvidia_title"), SteamText("config.report_nvidia_desc", PrefixSettings.reportedGPUName),
               \.reportNvidiaGPU),
        list("FINEWINE_FULLSCREEN", SteamText("config.fullscreen_label"), nil, \.fullScreenMode),
        toggle("FINEWINE_GAME_MODE", SteamText("config.game_mode_title"), SteamText("config.game_mode_desc"), onPage: false, \.gameMode),
        toggle("FINEWINE_RAW_MOUSE", SteamText("config.raw_mouse_title"), SteamText("config.raw_mouse_desc"), onPage: false, \.rawMouse),
    ]

    public static func setting(named name: String) -> SteamGameSetting? { all.first { $0.name == name } }

    /// Every strings key the rows on Steam's page use, for checking that each language has them.
    public static var stringKeys: Set<String> {
        var keys = Set<String>()
        func add(_ text: SteamText?) {
            guard let text, !text.key.isEmpty else { return }
            keys.insert(text.key)
            keys.formUnion(text.followedBy)
        }
        for setting in all where setting.onSteamPage {
            add(setting.label)
            add(setting.description)
            setting.choices.forEach { add($0.label) }
        }
        return keys
    }

    /// A whole percentage in the render size range is a render size even when not offered.
    static func normalized(_ setting: SteamGameSetting, _ raw: String) -> String? {
        if let value = setting.normalized(raw) { return value }
        if setting.name == "FINEWINE_RENDER_SCALE", let scale = Int(raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "%"))),
           PrefixSettings.renderScaleRange.contains(scale) { return String(scale) }
        return nil
    }

    /// The `FINEWINE_*` values Steam passed for this launch: every known name in the
    /// environment, and every `FINEWINE_NAME=value` word after the program. A word wins over the
    /// environment. Returns them with the program's arguments that are left; a `FINEWINE_*`
    /// word is never passed on to the game, even one with an unknown name.
    public static func collect(environment: [String: String], arguments: [String])
        -> (values: [(name: String, value: String)], arguments: [String]) {
        var values: [(name: String, value: String)] = []
        for setting in all { if let value = environment[setting.name] { values.append((setting.name, value)) } }
        var left: [String] = []
        for word in arguments {
            guard let assignment = assignment(word) else { left.append(word); continue }
            values.removeAll { $0.name == assignment.name }
            values.append(assignment)
        }
        return (values, left)
    }

    /// `FINEWINE_NAME=value` split in two, for a word of that form.
    static func assignment(_ word: String) -> (name: String, value: String)? {
        guard word.hasPrefix(namePrefix), let equals = word.firstIndex(of: "=") else { return nil }
        let name = String(word[..<equals])
        guard name.count > namePrefix.count,
              name.allSatisfy({ $0 == "_" || ($0.isASCII && ($0.isUppercase || $0.isNumber)) }) else { return nil }
        return (name, String(word[word.index(after: equals)...]))
    }

    /// The result of applying Steam's values to a prefix's settings.
    public struct Outcome: Equatable, Sendable {
        public var settings: PrefixSettings
        /// One line for each value: applied, already so, or why it was left out.
        public var log: [String]
    }

    /// Applies `values` to `settings`. `prefixIsBusy` says whether anything runs in the prefix
    /// now: a whole-prefix setting is then left as it is, since a program on another sync mode
    /// or Vulkan driver cannot join what is running. Graphics overrides need a backend offered
    /// by this prefix's runtime, not just a recognized value.
    public static func apply(_ values: [(name: String, value: String)], to settings: PrefixSettings,
                             runtime: WineRuntime, prefixIsBusy: Bool) -> Outcome {
        var out = settings
        var log: [String] = []
        for (name, raw) in values {
            guard let setting = setting(named: name) else {
                log.append("\(name)=\(raw): ignored, FineWine has no such Steam setting")
                continue
            }
            if raw.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if name == graphicsVariable, raw.trimmingCharacters(in: .whitespaces).lowercased() == "d3dmetal" {
                let kept = runtime.effectiveGraphicsBackend(for: out.graphicsBackend)
                log.append("\(name)=d3dmetal: ignored, D3DMetal is not a FineWine runtime backend; using \(kept.rawValue) for Direct3D 10/11")
                continue
            }
            guard let value = normalized(setting, raw) else {
                let offered = setting.values.joined(separator: ", ")
                log.append("\(name)=\(raw): ignored, not one of \(offered)")
                continue
            }
            if name == graphicsVariable, let backend = GraphicsBackend(rawValue: value), !runtime.offersGraphicsBackend(backend) {
                let kept = runtime.effectiveGraphicsBackend(for: out.graphicsBackend)
                log.append("\(name)=\(value): ignored, runtime \(runtime.name) does not provide it for Direct3D 10/11; using \(kept.rawValue)")
                continue
            }
            if setting.holds(out, value) {
                log.append("\(name)=\(value): the prefix has this already")
                continue
            }
            if setting.wholePrefix, prefixIsBusy {
                log.append("\(name)=\(value): ignored, something is still running in the prefix; quit it and start the game again")
                continue
            }
            setting.apply(&out, value)
            log.append("\(name)=\(value): applied for this launch")
        }
        return Outcome(settings: out, log: log)
    }
}

/// FineWine's rows on NotProton's settings page in Steam: a plugin file of FineWine's own in
/// NotProton's plugin folder, written with the Steam tool and removed with it. NotProton shows plugin rows for a tool that is not its own only
/// under its "Developer" heading, keeps rows whose ids start `NOTPROTON_ENV_` and saves a chosen
/// value as `env NAME=value %command%` in the game's launch options, which FineWine reads
/// (`SteamGameSettings.collect`). "Default" on the page leaves the prefix's own setting.
public struct NotProtonSettingsPage: Sendable {
    /// The first NotProton that saves a value as `env NAME=value`. Older ones wrote a bare
    /// `NAME=value`, which Steam cannot start ("OS Error 260").
    public static let minimumVersion = [1, 2, 9]
    public static let fileName = "50-finewine.conf"
    /// The first line, which marks the file as FineWine's.
    static let marker = "# Written by FineWine"

    /// NotProton's support folder.
    public let support: URL
    /// The language the rows are written in: Steam's own when FineWine has strings for it, else
    /// FineWine's (NotProton takes one label per row, so the file has one language).
    public let language: String

    public init(client: SteamClient, fallbackLanguage: String = LanguageManager.shared.currentLanguageCode) {
        support = client.applicationSupport.appendingPathComponent("notproton", isDirectory: true)
        language = client.textLanguage(fallback: fallbackLanguage)
    }

    public var file: URL { support.appendingPathComponent("plugins", isDirectory: true).appendingPathComponent(Self.fileName) }

    /// The installed NotProton's version, from the file its app writes.
    public var notProtonVersion: String? {
        (try? String(contentsOf: support.appendingPathComponent("dylib.version"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public enum State: Equatable, Sendable {
        case noNotProton
        case notProtonTooOld(String)
        case off
        case on
    }

    public var state: State {
        guard FileManager.default.fileExists(atPath: support.path), let version = notProtonVersion else { return .noNotProton }
        guard Self.isSupported(version) else { return .notProtonTooOld(version) }
        return isInstalled ? .on : .off
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func isSupported(_ version: String) -> Bool {
        let parts = version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for (index, minimum) in minimumVersion.enumerated() {
            let part = index < parts.count ? parts[index] : 0
            if part != minimum { return part > minimum }
        }
        return true
    }

    /// The plugin file, with every label and description from FineWine's strings files in
    /// `language`; a text that language lacks is in English.
    public static func contents(language: String, tool: String = SteamTool.name) -> String {
        var text = """
        \(marker), for its Steam tool "\(tool)", in language "\(language)". It is removed with
        # the tool, from FineWine's settings (Steam); do not edit it: FineWine writes it again. Each row sets one FineWine setting for this
        # game, on top of the game's prefix; "Default" keeps the prefix's own setting.

        """
        for setting in SteamGameSettings.all where setting.onSteamPage {
            let id = "NOTPROTON_ENV_" + setting.name
            text += "\n[\(id)]\n"
            text += "label       = \(oneLine(setting.label(language)))\n"
            if let description = setting.description { text += "description = \(oneLine(description(language)))\n" }
            text += "section     = dev\n"
            text += "tools       = \(tool)\n"
            text += "type        = choice\n"
            for choice in setting.choices {
                text += "choice      = \(choice.value) = \(oneLine(choice.label(language)))\n"
            }
        }
        return text
    }

    /// Plugin values are single lines; NotProton also caps a row at 4 KB.
    static func oneLine(_ text: String) -> String {
        String(text.replacingOccurrences(of: "\n", with: " ").prefix(600))
    }

    /// Writes the file (again).
    public func install() throws {
        switch state {
        case .on, .off: try write()
        case .noNotProton, .notProtonTooOld: throw FineWineError(tr("steamsettings.err_no_notproton"))
        }
    }

    private func write() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.contents(language: language).utf8).write(to: file, options: .atomic)
    }

    /// Writes the file when NotProton is one that suits it; does nothing otherwise. Part of
    /// installing FineWine's Steam tool.
    public func installIfSupported() {
        switch state {
        case .on, .off: try? write()
        case .noNotProton, .notProtonTooOld: break
        }
    }

    /// Removes the file, only when it is FineWine's.
    public func remove() throws {
        guard isInstalled else { return }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard text.hasPrefix(Self.marker) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// While the Steam tool is installed: writes the file when it is missing (a tool installed
    /// before this existed, or NotProton installed after it) or out of date (new rows, another
    /// language), and removes it when the NotProton now installed is one it does not suit.
    public func refresh() {
        switch state {
        case .on, .off:
            if (try? String(contentsOf: file, encoding: .utf8)) != Self.contents(language: language) { try? write() }
        case .notProtonTooOld:
            try? remove()
        case .noNotProton:
            break
        }
    }
}
