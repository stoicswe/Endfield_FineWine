import Foundation

/// Paradox games (Cities: Skylines II and others with Paradox Launcher v2) start through
/// `Launcher\dowser.exe`, which installs the Paradox Launcher when needed and starts it. That
/// program is linked at 0x400000 with its relocations stripped, so it can only run below 4 GB,
/// which a macOS ARM64 process never has: Wine cannot create it and nothing appears. The runtime
/// ships a stand-in that does dowser's job (`runtime-extras/paradox-dowser`), and FineWine starts
/// that in its place, with the real dowser's path first so it knows the game's folder.
public enum ParadoxDowser {
    /// Where the stand-in is in a runtime. ARM64: it runs without the x64 emulator.
    public static let runtimePath = "lib/finewine/paradox-dowser/aarch64-windows/finewine-paradox-dowser.exe"

    /// What a launch with the stand-in notes in the game's log.
    public static let note = "FineWine: Paradox's dowser.exe cannot run on a Mac (it only loads below 4 GB); "
        + "FineWine's stand-in installs and starts the Paradox Launcher in its place"

    /// Whether the file is a Paradox dowser that cannot load here: named dowser.exe, with the
    /// launcher's settings beside it, and an executable that can only run below 4 GB. A dowser
    /// Paradox one day ships relocatable runs as it is.
    public static func needsStandIn(at url: URL) -> Bool {
        guard url.lastPathComponent.lowercased() == "dowser.exe",
              FileManager.default.fileExists(atPath: url.deletingLastPathComponent()
                  .appendingPathComponent("launcher-settings.json").path),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return onlyLoadsBelow4GB(data)
    }

    /// Whether a PE executable can only be loaded at a fixed address below 4 GB: its preferred
    /// base is there, and it has no relocations to move it (stripped, or an empty table).
    static func onlyLoadsBelow4GB(_ data: Data) -> Bool {
        func u16(_ o: Int) -> Int? {
            o >= 0 && o + 2 <= data.count ? Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8 : nil
        }
        func u32(_ o: Int) -> Int? {
            guard let lo = u16(o), let hi = u16(o + 2) else { return nil }
            return lo | hi << 16
        }
        guard u16(0) == 0x5A4D, let pe = u32(0x3C), u32(pe) == 0x4550,
              let characteristics = u16(pe + 22), let magic = u16(pe + 24) else { return false }
        let optional = pe + 24
        let base: UInt64
        let directories: Int
        switch magic {
        case 0x20B:  // PE32+
            guard let lo = u32(optional + 24), let hi = u32(optional + 28) else { return false }
            base = UInt64(lo) | UInt64(hi) << 32
            directories = optional + 112
        case 0x10B:  // PE32: 32-bit programs run in their own window above 4 GB
            return false
        default:
            return false
        }
        guard base < 0x1_0000_0000 else { return false }
        let stripped = characteristics & 0x0001 != 0
        let relocationSize = u32(directories + 5 * 8 + 4) ?? 0
        return stripped || relocationSize == 0
    }
}
