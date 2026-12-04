import Foundation

/// What a game is known to need to run, taken from Proton's own table of per-game settings
/// (the `proton` launch script) and expressed with the same switches, which the runtime reads
/// under Proton's names (runtime patch 0058). A game is recognised by its Steam app id.
///
/// Only what makes sense on a Mac is here. Proton's table also has entries for Linux's window
/// system, its synchronisation primitives, NVIDIA's libraries and its media converter.
public struct GameFixes: Equatable, Sendable {
    /// Environment variables for the game, by Proton's names.
    public var environment: [String: String] = [:]
    /// DLL load orders in `WINEDLLOVERRIDES` form.
    public var dllOverrides: [String: String] = [:]
    /// The game's programs whose start-up questions are answered for it: "Set Optimal
    /// Settings?" and "Run In Safe Mode?" get "No", which keeps the player's settings (see
    /// `runtime-extras/dialog-answerer`). The app starts the runtime's dialog answerer beside
    /// the game, watching these programs. Empty for games without such questions.
    public var startupDialogExecutables: [String] = []
    /// Unreal Engine console variables written into the game's own user settings before it
    /// starts (`UnrealEngineConfig`). Not from Proton's table: FineWine's own, for games that
    /// need a setting because something here is slower or different than on a Windows PC.
    public var unrealEngine: UnrealEngineSettings?

    public var isEmpty: Bool {
        environment.isEmpty && dllOverrides.isEmpty && startupDialogExecutables.isEmpty && unrealEngine == nil
    }

    /// The fixes for a Steam app id, or none.
    public static func fixes(forSteamAppID appID: String) -> GameFixes {
        var fixes = GameFixes()
        if heapDelayFree.contains(appID) { fixes.environment["WINE_HEAP_DELAY_FREE"] = "1" }
        if heapZeroMemory.contains(appID) { fixes.environment["WINE_HEAP_ZERO_MEMORY"] = "1" }
        if heapTopDown.contains(appID) { fixes.environment["WINE_HEAP_TOP_DOWN"] = "1" }
        if let limit = processorLimit[appID] { fixes.environment["WINE_CPU_TOPOLOGY"] = String(limit) }
        if noSHAInOpenSSL.contains(appID) { fixes.environment["OPENSSL_ia32cap"] = "~0x20000000" }
        if ignoreStartupShowWindow.contains(appID) { fixes.environment["WINE_IGNORE_STARTUP_SHOW_WINDOW"] = "1" }
        if let options = kosmicKrispOptionsByApp[appID] {
            for (name, value) in options { fixes.environment[name] = value }
        }
        if let overrides = dllOverridesByApp[appID] { fixes.dllOverrides = overrides }
        if let programs = startupDialogsByApp[appID] { fixes.startupDialogExecutables = programs }
        fixes.unrealEngine = unrealEngineByApp[appID]
        return fixes
    }

    /// Unreal Engine games that need a console variable set (FineWine's own entries).
    static let unrealEngineByApp: [String: UnrealEngineSettings] = [
        // METAL GEAR SOLID Δ: SNAKE EATER. Its start-up "Setup in progress" compiles about
        // 17,600 pipelines. Here each one takes seconds (D3D12 -> Vulkan -> Metal), and around
        // the 520th Unreal's pipeline cache evicts entries whose compile tasks are still queued:
        // the tasks then call through freed memory and the game stops with "Fatal error!"
        // (PipelineStateCache.cpp; seen 2026-12-01 on KosmicKrisp + vkd3d-proton). With
        // eviction off, setup and the game run.
        "2417610": UnrealEngineSettings(project: "MGSDelta", systemSettings: [("r.pso.evictiontime", "0")]),
    ]

    /// KosmicKrisp driver options (Mesa driconf names, read from the environment) for games
    /// that need one (FineWine's own entries). They only matter when the game runs on
    /// KosmicKrisp; MoltenVK ignores them.
    static let kosmicKrispOptionsByApp: [String: [String: String]] = [
        // DEATH STRANDING 2: ON THE BEACH (Decima). Its renderer requires the Direct3D 12
        // depth-bounds test and stops with "Error initializing rendering configuration, check
        // video card and drivers" without it. KosmicKrisp has the test only on Apple GPU family
        // 10, so on M1-M4 vkd3d-proton reports DepthBoundsTestSupported = 0. Faking it (the
        // test is then skipped, as KosmicKrisp already does for id Tech) lets the game start
        // (seen 2026-12-04 on an M3: title screen and loading).
        "3280350": ["kk_fake_depth_bounds": "true"],
    ]

    // Programs that read memory they have just freed.
    static let heapDelayFree: Set<String> = [
        "202990",   // Call of Duty: Black Ops II - Multiplayer
        "212910",   // Call of Duty: Black Ops II - Zombies
        "499100",   // Dark Parables: The Exiled Prince Collector's Edition
        "1404090",  // Trivia Tricks
        "2052410",  // WITCH ON THE HOLY NIGHT
        "789910",   // Planet of the Apes: Last Frontier
        "1183470",  // Imperiums: Greek Wars
        "876340",   // VR Slots 3D
    ]

    // Programs that read memory they never wrote.
    static let heapZeroMemory: Set<String> = [
        "21980",    // Call of Juarez: Bound in Blood
        "553850",   // Helldivers 2
        "2055290",  // Sonic Colors: Ultimate
    ]

    static let heapTopDown: Set<String> = [
        "71230",    // Crazy Taxi
        "3328910",  // MySims Kingdom
    ]

    /// The most processors the game copes with. Proton's entry for DIRT 5 ("performance cores
    /// only") is left out: the runtime limits the count and cannot choose which cores.
    static let processorLimit: [String: Int] = [
        "19900": 16,    // Far Cry 2
        "298110": 16,   // Far Cry 4
        "20920": 16,    // The Witcher 2: Assassins of Kings Enhanced Edition
        "35130": 16,    // Lara Croft and the Guardian of Light
        "55150": 16,    // Warhammer 40,000: Space Marine
        "204450": 16,   // Call of Juarez: Gunslinger
        "15620": 8,     // Warhammer 40,000: Dawn of War II
        "20570": 8,     // Warhammer 40,000: Dawn of War II - Chaos Rising
        "56400": 8,     // Warhammer 40,000: Dawn of War II - Retribution
        "618970": 4,    // Outcast - Second Contact
        "10150": 8,     // Prototype
        "2229830": 1,   // Command & Conquer and The Covert Operations
        "259170": 8,    // Alone in the Dark (2008)
        "11440": 4,     // DiRT
        "316260": 16,   // Disney Universe
        "286810": 30,   // Hard Truck Apocalypse: Rise of Clans / Ex Machina: Meridian 113
        "70000": 28,    // Dino D-Day
        "115320": 8,    // Prototype 2
        "65540": 16,    // Gothic 1 Classic
        "607890": 16,   // Sword Art Online: Hollow Realization Deluxe Edition
    ]

    /// Games whose first window must not take the show state their launcher started them with
    /// (runtime patch 0122; Proton's table, newer than Proton 11.0-2e).
    static let ignoreStartupShowWindow: Set<String> = [
        "1361210",  // Warhammer 40,000: Darktide
    ]

    // Games whose bundled OpenSSL crashes when it uses the processor's SHA instructions.
    static let noSHAInOpenSSL: Set<String> = [
        "661920", "558260", "386360", "487720", "879420", "649950", "1150080", "463150", "420290",
        "1092660", "1052070", "399810", "967390", "968870", "544920", "1055610", "682990", "551770",
        "392110", "447020", "834280", "890880", "433530", "521890", "783170", "1195460", "1029890",
        "535850", "711750", "882020", "824280", "775900", "415200", "748360", "1058450", "556180",
        "561600", "798290", "366870", "485030", "469610", "759740", "1342260", "425670", "1096570",
        "492230", "996580", "437630", "442780", "433100", "406970", "451520", "1237970", "1051200",
        "285190", "1133320", "522020",
    ]

    // Games that bring their own copy of a system library and need it used first.
    static let dllOverridesByApp: [String: [String: String]] = [
        "500810": ["ddraw": "n,b"],     // Arcanum
        "4249100": ["ddraw": "n,b"],    // Resident Evil (1996)
        "4249110": ["ddraw": "n,b"],    // Resident Evil 2 (1998)
        "4249130": ["ddraw": "n,b"],    // Dino Crisis
        "4249150": ["ddraw": "n,b"],    // Breath of Fire IV
        "3780660": ["dinput": "n,b"],
        "2471120": ["winmm": "n,b"],
        "1928420": ["gameinput": "d"],
    ]

    /// Games that stay on MoltenVK whatever Vulkan driver their prefix asks for, by the file
    /// name of the game's program (lower case) with the name to show. Arknights: Endfield is
    /// tested and tuned on MoltenVK, and stays there by the user's decision (2026-11-29).
    /// Unlike the fixes above this is not from Proton's table and does not go by Steam app id:
    /// the game is not started through Steam.
    static let moltenVKOnlyExecutables: [String: String] = [
        "endfield.exe": "Arknights: Endfield",
    ]

    /// The name of the game `windowsPath` is the program of, if it is one that stays on MoltenVK.
    public static func moltenVKOnlyGame(forWindowsPath windowsPath: String) -> String? {
        moltenVKOnlyExecutables[WindowsPath.lastComponent(windowsPath).lowercased()]
    }

    /// The game that keeps a whole prefix on MoltenVK: one of its programs. The driver is the
    /// same for every program of a prefix, so it is the prefix that is kept there, not one
    /// program. A prefix made for the game's installer has no entry for the game until it is
    /// installed, so until then its programs (the installer, the launcher) use the prefix's
    /// setting.
    public static func moltenVKOnlyGame(in prefix: Prefix) -> String? {
        for program in prefix.metadata.programs {
            if let game = moltenVKOnlyGame(forWindowsPath: program.windowsPath) { return game }
        }
        return nil
    }

    /// Arguments a game's program needs on the command line, by the program's file name (lower
    /// case). They are added when FineWine starts the program and the prefix has Game fixes on;
    /// the program's own arguments come after them, and one it has already is not added again.
    /// A launcher that starts the game itself does not get them.
    static let launchArgumentsByExecutable: [String: [String]] = [
        // Arknights: Endfield (Unity) starts with Vulkan unless told otherwise, and draws its
        // interface wrongly through MoltenVK; with Direct3D 11 it runs on DXMT.
        "endfield.exe": ["-force-d3d11"],
    ]

    /// The arguments FineWine adds for the program at `windowsPath`, if it is one that needs some.
    public static func launchArguments(forWindowsPath windowsPath: String) -> [String] {
        launchArgumentsByExecutable[WindowsPath.lastComponent(windowsPath).lowercased()] ?? []
    }

    /// Call of Duty games up to WWII ask in Windows message boxes, before they read their
    /// settings, whether to set "optimal" settings (their hardware check finds Wine's graphics
    /// adapter new) and, after a start that did not end normally, whether to run in safe mode.
    /// Either "Yes" replaces the player's video settings. The games and their programs are the
    /// ones Siliconium answers these questions for (kit/tools/steam-games.sh, dialog-guard.c).
    /// Not here: Black Ops 4 and the games after it are not on Steam or will not run (page 36).
    static let startupDialogsByApp: [String: [String]] = [
        "2620": ["CoDSP.exe", "CoDMP.exe"],                 // Call of Duty
        "2640": ["CoDUOSP.exe", "CoDUOMP.exe"],             // Call of Duty: United Offensive
        "2630": ["CoD2SP_s.exe", "CoD2MP_s.exe"],           // Call of Duty 2
        "7940": ["iw3sp.exe", "iw3mp.exe"],                 // Call of Duty 4: Modern Warfare
        "10090": ["CoDWaW.exe", "CoDWaWmp.exe"],            // Call of Duty: World at War
        "10180": ["iw4sp.exe"],                             // Modern Warfare 2 (2009)
        "10190": ["iw4mp.exe"],                             // Modern Warfare 2 (2009) - Multiplayer
        "42680": ["iw5sp.exe"],                             // Modern Warfare 3
        "42690": ["iw5mp.exe"],                             // Modern Warfare 3 - Multiplayer
        "42700": ["BlackOps.exe"],                          // Black Ops
        "42710": ["BlackOpsMP.exe"],                        // Black Ops - Multiplayer
        "202970": ["t6sp.exe"],                             // Black Ops II
        "202990": ["t6mp.exe"],                             // Black Ops II - Multiplayer
        "212910": ["t6zm.exe"],                             // Black Ops II - Zombies
        "209160": ["iw6sp64_ship.exe"],                     // Ghosts
        "209170": ["iw6mp64_ship.exe"],                     // Ghosts - Multiplayer
        "209650": ["s1_sp64_ship.exe"],                     // Advanced Warfare
        "209660": ["s1_mp64_ship.exe"],                     // Advanced Warfare - Multiplayer
        "311210": ["BlackOps3.exe"],                        // Black Ops III
        "292730": ["iw7_ship.exe"],                         // Infinite Warfare
        "476600": ["s2_sp64_ship.exe"],                     // WWII
        "476620": ["s2_mp64_ship.exe"],                     // WWII - Multiplayer
    ]
}

/// Finds the Steam app id of a game that was not started by Steam: from a `steam_appid.txt`
/// beside the program or up to two folders above it, or from the Steam library the game is
/// installed in (`steamapps/appmanifest_<id>.acf` naming the game's folder).
public enum SteamAppIDFinder {
    public static func appID(forProgramAt url: URL, fileManager: FileManager = .default) -> String? {
        var folder = url.deletingLastPathComponent()
        var folders: [URL] = []
        for _ in 0..<3 {
            folders.append(folder)
            let parent = folder.deletingLastPathComponent()
            if parent.path == folder.path { break }
            folder = parent
        }
        for candidate in folders {
            if let text = try? String(contentsOf: candidate.appendingPathComponent("steam_appid.txt"), encoding: .utf8),
               let id = digits(text) { return id }
        }
        // <library>/steamapps/common/<game folder>/...
        let parts = url.standardizedFileURL.pathComponents
        guard let common = parts.lastIndex(where: { $0.lowercased() == "common" }), common >= 1,
              parts[common - 1].lowercased() == "steamapps", common + 1 < parts.count else { return nil }
        let gameFolder = parts[common + 1]
        let steamapps = URL(fileURLWithPath: NSString.path(withComponents: Array(parts[..<common])), isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(atPath: steamapps.path) else { return nil }
        for entry in entries where entry.hasPrefix("appmanifest_") && entry.hasSuffix(".acf") {
            guard let text = try? String(contentsOf: steamapps.appendingPathComponent(entry), encoding: .utf8),
                  installDir(inManifest: text)?.caseInsensitiveCompare(gameFolder) == .orderedSame else { continue }
            return digits(String(entry.dropFirst("appmanifest_".count).dropLast(".acf".count)))
        }
        return nil
    }

    static func digits(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 12 && trimmed.allSatisfy(\.isNumber) ? trimmed : nil
    }

    /// The value of `"installdir"` in an app manifest.
    static func installDir(inManifest text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\"", omittingEmptySubsequences: false)
            // <tabs>"installdir"<tabs>"<value>"
            if fields.count >= 5, fields[1].lowercased() == "installdir" { return String(fields[3]) }
        }
        return nil
    }
}
