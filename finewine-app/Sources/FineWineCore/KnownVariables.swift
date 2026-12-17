import Foundation

/// A variable the runtime reads that no setting in the Configuration tab covers, listed in the
/// Advanced section's environment editor so it can be picked with what it does instead of typed
/// from memory. Only switches checked against the runtime's sources belong here; a variable a
/// setting already writes is left out, since the setting would be the place to change it.
public struct KnownVariable: Identifiable, Equatable, Sendable {
    public enum Group: String, CaseIterable, Sendable {
        case emulator, compatibility, display, input, other

        /// Localisation key of the group's title.
        public var titleKey: String { "env_known.group.\(rawValue)" }
    }

    public var name: String
    /// The value that turns the switch away from its default.
    public var value: String
    public var group: Group

    public var id: String { name }
    /// Localisation key of the one-sentence description.
    public var descriptionKey: String { "env_known.\(name)" }

    public init(_ name: String, _ value: String, _ group: Group) {
        self.name = name
        self.value = value
        self.group = group
    }

    public static let all: [KnownVariable] = [
        // The x64 emulator (FEX).
        KnownVariable("FEX_SMCGRANULE", "4096", .emulator),
        KnownVariable("FINEWINE_EAGER_CODE_MAP", "1", .emulator),
        KnownVariable("FINEWINE_PRECISE_PAGES", "0", .emulator),
        // Proton's switches and FineWine's own, for programs that misbehave.
        KnownVariable("WINE_CPU_TOPOLOGY", "8", .compatibility),
        KnownVariable("WINE_RAM_REPORTING_BIAS", "4096", .compatibility),
        KnownVariable("WINE_HEAP_DELAY_FREE", "1", .compatibility),
        KnownVariable("WINE_HEAP_ZERO_MEMORY", "1", .compatibility),
        KnownVariable("WINE_HEAP_TOP_DOWN", "1", .compatibility),
        KnownVariable("WINE_DISABLE_SFN", "1", .compatibility),
        KnownVariable("FINEWINE_NO_REDIST_STANDIN", "0", .compatibility),
        KnownVariable("FINEWINE_CHROMIUM_FLAGS", "none", .compatibility),
        KnownVariable("FINEWINE_BREAK_JOIN_DEADLOCK", "0", .compatibility),
        KnownVariable("FINEWINE_DUALSTACK_IPV4_OPTIONS", "0", .compatibility),
        // Windows, displays and activation.
        KnownVariable("WINE_IGNORE_STARTUP_SHOW_WINDOW", "1", .display),
        KnownVariable("FINEWINE_EMULATE_MODES", "0", .display),
        KnownVariable("FINEWINE_KEEP_CAMERA_ROWS", "1", .display),
        KnownVariable("FINEWINE_DISPLAY_RESYNC", "always", .display),
        KnownVariable("FINEWINE_ACTIVATION_FIXES", "0", .display),
        KnownVariable("FINEWINE_FORCE_ACTIVATION", "0", .display),
        // Keyboard and menus.
        KnownVariable("FINEWINE_COMMAND_SHORTCUTS", "0", .input),
        KnownVariable("FINEWINE_GAME_INPUT_SOURCE", "0", .input),
        KnownVariable("FINEWINE_MAC_DROPDOWNS", "0", .input),
        // Sound and the rest.
        KnownVariable("FINEWINE_AUDIO_FOLLOW_OUTPUT", "0", .other),
        KnownVariable("FINEWINE_GAME_PRESENCE", "0", .other),
        KnownVariable("MESA_SHADER_CACHE_MAX_SIZE", "16G", .other),
    ]

    public static func named(_ name: String) -> KnownVariable? {
        let upper = name.uppercased()
        return all.first { $0.name == upper }
    }
}
