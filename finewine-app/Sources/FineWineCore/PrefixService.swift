import Foundation

/// The operations the app performs on prefixes, combining the stores, the launch planner and a
/// process runner. Calls that run Wine block until it finishes, so the app makes them off the
/// main thread.
public struct PrefixService {
    /// How processes are listed and killed for `forceShutDown`. Replaced in tests.
    public var findProcesses: @Sendable (URL) -> [Int32] = { PrefixProcesses.systemPIDs(prefixDirectory: $0) }
    public var killProcess: @Sendable (Int32) -> Void = { _ = kill($0, SIGKILL) }
    /// How a helper started beside a game is ended once the game has: asked to end, not killed.
    public var endProcess: @Sendable (Int32) -> Void = { _ = kill($0, SIGTERM) }
    public var commandsOfProcesses: @Sendable ([Int32]) -> [String] = { RunningPrograms.systemCommands(of: $0) }
    /// `ps -o pid=,rss=` for these processes, and macOS's `sample` of one for some seconds into
    /// a file: what a hang snapshot uses (`captureHangSnapshot`). Replaced in tests.
    public var processSizes: @Sendable ([Int32]) -> String = { HangSnapshotSystem.processSizes($0) }
    public var sampleProcess: @Sendable (Int32, Int, URL) -> Void = { HangSnapshotSystem.sample($0, seconds: $1, into: $2) }

    /// The shader caches cleared when a prefix changes what draws Direct3D. Metal's and DXMT's
    /// are in macOS' cache folder, outside anything a prefix owns, so a service only touches
    /// them when it is told where that folder is: the app does (`withSystemShaderCaches()`).
    public var shaderCaches = ShaderCaches(systemCacheDirectory: nil)

    /// Downloads and caches Windows redistributable installers (`installRedistributable`). Replaced in tests.
    public var redistributableInstaller = RedistributableInstaller()

    /// The Mac's macOS (26 for macOS 26), for what a new prefix starts with
    /// (`newPrefixSettings`). Replaced in tests.
    public var macOSMajorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    /// The same service, clearing the caches in macOS' cache folder too.
    public func withSystemShaderCaches() -> PrefixService {
        var copy = self
        copy.shaderCaches = ShaderCaches()
        return copy
    }

    public let paths: FineWinePaths
    public let prefixes: PrefixStore
    public let runtimes: RuntimeStore
    public let profiles: ProfileStore
    public let shortcuts: ShortcutAppBuilder
    public let runner: ProcessRunning
    /// Keeps Wine from being started ahead of time in a prefix while its files are copied,
    /// moved or deleted. Shared by every copy of the service.
    let wineAheadGate = WineAheadGate()

    public init(paths: FineWinePaths, runner: ProcessRunning = SystemProcessRunner(), runtimes: RuntimeStore? = nil,
                volumes: VolumeProviding = SystemVolumes()) {
        self.paths = paths
        self.prefixes = PrefixStore(paths: paths, volumes: volumes)
        self.runtimes = runtimes ?? RuntimeStore(paths: paths)
        self.profiles = ProfileStore(paths: paths)
        self.shortcuts = ShortcutAppBuilder(directory: paths.shortcuts)
        self.runner = runner
    }

    // MARK: Planning

    public func runtime(for prefix: Prefix) throws -> WineRuntime {
        // A prefix with no runtime, or whose runtime is gone, uses the one built into the app.
        let chosen = prefix.metadata.runtimeID.flatMap { runtimes.runtime(id: $0) }
        guard let runtime = chosen ?? runtimes.bundled else {
            throw FineWineError(prefix.metadata.runtimeID == nil
                ? "“\(prefix.name)” has no runtime chosen. Pick one in its settings."
                : "The runtime “\(prefix.name)” uses is no longer installed. Pick another in its settings.")
        }
        let problems = runtime.problems()
        guard problems.isEmpty else {
            throw FineWineError(tr("error.runtime_cant_use", runtime.name, problems.joined(separator: " ")))
        }
        return runtime
    }

    public func planner(for prefix: Prefix) throws -> LaunchPlanner {
        LaunchPlanner(runtime: try runtime(for: prefix), prefix: prefix)
    }

    func runChecked(_ plan: LaunchPlan, what: String) throws {
        let result = try runner.run(plan)
        guard result.status == 0 else {
            let tail = result.output.split(separator: "\n").suffix(6).joined(separator: "\n")
            throw FineWineError(tr("error.step_failed", what, Int(result.status)) + (tail.isEmpty ? "" : "\n\(tail)"))
        }
    }

    // MARK: Prefix lifecycle

    /// Creates a prefix, has Wine set it up, and applies its settings. If Wine fails, the
    /// half-made prefix is removed so the name can be used again.
    public func createPrefix(name: String, runtime: WineRuntime, profile: SettingsProfile? = nil,
                             place: PrefixPlace = .thisMac,
                             appearance: MacAppearance? = nil,
                             progress: (@Sendable (String) -> Void)? = nil) throws -> Prefix {
        let problems = runtime.problems()
        guard problems.isEmpty else {
            throw FineWineError(tr("error.runtime_cant_use", runtime.name, problems.joined(separator: " ")))
        }
        var prefix = try prefixes.create(name: name, runtimeID: runtime.id, profile: profile, place: place)
        do {
            // Stored before Wine first runs, so that it sets the prefix up with the driver
            // the prefix will use. A profile's settings are taken as they are: it chose.
            let settings = profile != nil ? prefix.metadata.settings : Self.keepingDocuments(Self.newPrefixSettings(prefix.metadata.settings, runtime: runtime,
                                                  pinnedGame: GameFixes.moltenVKOnlyGame(in: prefix),
                                                  macOSMajorVersion: macOSMajorVersion))
            if settings != prefix.metadata.settings {
                prefix.metadata.settings = settings
                try prefixes.save(prefix)
            }
            progress?(tr("setup.creating_windows_env"))
            try runChecked(try planner(for: prefix).plan(for: .initialize), what: tr("error.step_setup_prefix"))
            keepDesktopInPrefix(prefix)
            progress?(tr("setup.applying_settings"))
            return try applySettings(to: prefix, appearance: appearance)
        } catch {
            try? prefixes.delete(prefix)
            throw error
        }
    }

    /// What a new prefix starts with: on macOS 26+ with a runtime that has KosmicKrisp,
    /// KosmicKrisp and (when the runtime has it) vkd3d-proton, stored explicitly. Only for a
    /// prefix made here (`createPrefix`): imported bottles, copies and moved prefixes keep the
    /// values they have, and a prefix without the values (made before) reads as MoltenVK and
    /// Wine's vkd3d. A prefix with a game kept on MoltenVK (`pinnedGame`) and one whose settings
    /// already chose otherwise keep what they have.
    static func newPrefixSettings(_ settings: PrefixSettings, runtime: WineRuntime, pinnedGame: String?,
                                  macOSMajorVersion: Int) -> PrefixSettings {
        guard pinnedGame == nil,
              settings.vulkanDriver == .moltenvk, settings.direct3D12Backend == .vkd3d,
              runtime.offers(.kosmickrisp, macOSMajorVersion: macOSMajorVersion) else { return settings }
        var settings = settings
        settings.vulkanDriver = .kosmickrisp
        if runtime.offers(.vkd3dProton) { settings.direct3D12Backend = .vkd3dProton }
        return settings
    }

    /// Every prefix keeps its Windows Documents folder inside it (user decision 2026-12-05;
    /// `PrefixSettings.foldersKeptInPrefix` always holds `.documents`).
    static func keepingDocuments(_ settings: PrefixSettings) -> PrefixSettings {
        guard !settings.foldersKeptInPrefix.contains(.documents) else { return settings }
        var settings = settings
        settings.foldersKeptInPrefix.append(.documents)
        return settings
    }

    /// Moves a prefix whose Documents is still a link to the Mac's own (one made before every
    /// prefix kept its Documents) onto a folder of its own, and copies into it the folders of
    /// the Mac's Documents that look like this prefix's games' (`DocumentsCopy`: `My Games/<Game>`
    /// and others whose names match the prefix's or its programs'), so their settings and saved
    /// games come along. Copies only: nothing in the Mac's Documents is moved or deleted, and the
    /// Game Files tab can copy more later. Not done while anything runs in the prefix (a running
    /// game would lose its folder mid-way): the next start does it. Returns what was copied, or
    /// nil when nothing was moved.
    @discardableResult
    public func keepDocumentsInPrefix(_ prefix: Prefix,
                                      home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DocumentsCopy.Result? {
        let fm = FileManager.default
        guard MacFolderAccess.userFolders(.documents, in: prefix.directory)
                .contains(where: { (try? fm.destinationOfSymbolicLink(atPath: $0.path)) != nil }),
              findProcesses(prefix.directory).isEmpty else { return nil }
        let linkedToMac = GameFiles.documentsLinkedToMac(in: prefix.directory, home: home)
        guard MacFolderAccess.keepInPrefix(.documents, prefix: prefix.directory),
              let target = GameFiles.folder(.documents, in: prefix.directory) else { return nil }
        // A link somewhere else (not the Mac's Documents) is replaced too, with nothing to copy.
        guard linkedToMac else { return DocumentsCopy.Result() }
        let source = ProtectedMacFolder.documents.macURL(home: home)
        // The first time, macOS may ask whether FineWine may use Documents; a refusal leaves the
        // prefix with an empty Documents of its own.
        guard MacFolderAccess.access(to: source) == .allowed else { return DocumentsCopy.Result() }
        let paths = DocumentsCopy.candidates(in: source, matching: DocumentsCopy.names(for: prefix))
            .filter { $0.suggested && $0.isFolder }.map(\.relativePath)
        guard !paths.isEmpty else { return DocumentsCopy.Result() }
        return (try? DocumentsCopy.copy(paths, from: source, into: target)) ?? DocumentsCopy.Result()
    }

    /// A new profile with the prefix's settings, as they are stored (applied or not). The prefix
    /// is marked as using it.
    @discardableResult
    public func saveProfile(named name: String, from prefix: Prefix) throws -> (profile: SettingsProfile, prefix: Prefix) {
        let profile = try profiles.save(SettingsProfile(name: name, settings: prefix.metadata.settings))
        var updated = prefix
        updated.metadata.profileID = profile.id
        try prefixes.save(updated)
        return (profile, updated)
    }

    /// Writes the prefix's settings into its registry and records them as applied.
    /// `appearance` is the Mac's current look, used when the prefix has macOS styling on.
    @discardableResult
    public func applySettings(to prefix: Prefix, appearance: MacAppearance? = nil) throws -> Prefix {
        let problems = prefix.metadata.settings.validationProblems()
        guard problems.isEmpty else { throw FineWineError(problems.joined(separator: "\n")) }

        // Windows user folders: linked to the Mac's again (only when the prefix's own is empty,
        // else this stops with the reason), or kept inside the prefix.
        for folder in prefix.metadata.appliedSettings?.foldersKeptInPrefix ?? []
        where !prefix.metadata.settings.foldersKeptInPrefix.contains(folder) {
            try MacFolderAccess.linkToMac(folder, prefix: prefix.directory)
        }
        for folder in prefix.metadata.settings.foldersKeptInPrefix {
            if folder == .documents { keepDocumentsInPrefix(prefix) }
            else { MacFolderAccess.keepInPrefix(folder, prefix: prefix.directory) }
        }

        let edits = prefix.metadata.settings.registryEdits(replacing: prefix.metadata.appliedSettings,
                                                           appearance: appearance,
                                                           displayScale: appearance?.displayScale ?? 2)
        // A prefix's server and its programs must agree on how synchronisation is done: a
        // program started with MSync cannot join a server started without it, and fails to
        // start. Changing the mode therefore stops whatever is still running in the prefix.
        // The same goes for the Vulkan driver: what the prefix's background processes have
        // found out about the GPU with one driver does not fit a program on the other. The
        // driver is compared as it is used (VulkanChoice: the setting, the prefix's own
        // variable, the runtime's description and a game that stays on MoltenVK), not as it is
        // stored.
        let currentPlanner = try? planner(for: prefix)
        if let applied = prefix.metadata.appliedSettings, let currentPlanner,
           applied.syncMode != prefix.metadata.settings.syncMode
            || currentPlanner.vulkanChoice(for: applied).driver != currentPlanner.vulkanChoice().driver,
           let stop = try? currentPlanner.killPlan() {
            _ = try? runner.run(stop)
        }

        let file = prefix.directory.appendingPathComponent(".finewine-settings.reg")
        try RegistryFile.data(edits).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }
        try runChecked(try planner(for: prefix).plan(importingRegistryFile: file), what: tr("error.step_apply_settings"))

        // Direct3D drawn another way: the shaders compiled for the old way go, so that nothing
        // of it is left for the new one. They are built again as games run.
        if let currentPlanner,
           ShaderCaches.rendererChanged(from: prefix.metadata.appliedSettings, to: prefix.metadata.settings,
                                        planner: currentPlanner) {
            shaderCaches.clear(for: prefix)
        }

        var updated = prefix
        updated.metadata.appliedSettings = prefix.metadata.settings
        // Recorded whenever it was used: for the styling, or for the automatic DPI.
        if let appearance { updated.metadata.appliedAppearance = appearance }
        try prefixes.save(updated)
        return updated
    }

    /// Whether the prefix's styling or automatic DPI was written for a different Mac appearance
    /// or display scale than the current one, and should be applied again.
    public func needsAppearanceRefresh(_ prefix: Prefix, current: MacAppearance) -> Bool {
        let settings = prefix.metadata.settings
        guard let applied = prefix.metadata.appliedAppearance else {
            return settings.macAppearance || (settings.automaticDPI && settings.retinaMode)
        }
        if settings.macAppearance {
            var a = applied, b = current
            a.displayScale = 1; b.displayScale = 1
            if a != b { return true }
        }
        // Moved to a display with a different scale: the automatic DPI is out of date.
        return settings.automaticDPI && settings.retinaMode && applied.displayScale != current.displayScale
    }

    /// Stops the prefix's processes, removes its shortcut apps, then deletes it.
    public func deletePrefix(_ prefix: Prefix) throws {
        wineAheadGate.hold(prefix.id)
        defer { wineAheadGate.release(prefix.id) }
        if let plan = try? planner(for: prefix).killPlan() { _ = try? runner.run(plan) }
        try shortcuts.removeAll(prefixID: prefix.id)
        // GLDirect's files beside programs outside the prefix folder would be left behind.
        GLDirect.removeAll(in: prefix, runtime: try? runtime(for: prefix))
        try prefixes.delete(prefix)
    }

    public func stopAll(in prefix: Prefix) throws {
        _ = try runner.run(try planner(for: prefix).killPlan())
    }

    /// Shuts the prefix down the way Windows shuts down: every program is asked to close
    /// (and may ask to save), then Wine's own processes end. Returns once that has been
    /// started; a program that does not answer is not waited for. See `forceShutDown`.
    public func shutDown(_ prefix: Prefix) throws {
        _ = try runner.start(try planner(for: prefix).plan(for: .shutdown),
                             logFile: logFile(for: prefix, name: "Shut down"), onExit: { _ in })
    }

    /// Ends everything in the prefix at once, without asking: Wine's server is told to end
    /// its processes, and whatever is still there afterwards, which is what a frozen program
    /// looks like, is killed directly. Unsaved work in those programs is lost.
    /// Returns how many processes had to be killed directly.
    @discardableResult
    public func forceShutDown(_ prefix: Prefix) throws -> Int {
        if let plan = try? planner(for: prefix).killPlan() { _ = try? runner.run(plan) }
        let left = findProcesses(prefix.directory)
        left.forEach(killProcess)
        return left.count
    }

    /// The programs running in the prefix right now, by name; empty when there are none
    /// (Wine's own background processes do not count).
    public func runningProgramNames(in prefix: Prefix) -> [String] {
        RunningPrograms.names(commands: commandsOfProcesses(findProcesses(prefix.directory)),
                              programs: prefix.metadata.programs)
    }

    /// Lowercased `.exe` file names of user programs running in the prefix right now.
    public func runningExecutableNames(in prefix: Prefix) -> [String] {
        RunningPrograms.executableNames(commands: commandsOfProcesses(findProcesses(prefix.directory)))
    }

    /// Closes everything in the given prefixes: every program is asked to close, as a Windows
    /// shut down asks; whatever is still there once `grace` seconds have passed is ended
    /// without asking. Returns the prefixes that had to be forced.
    @discardableResult
    public func closeEverything(in prefixes: [Prefix], grace: TimeInterval = 5,
                                pause: @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> [Prefix] {
        for prefix in prefixes { try? shutDown(prefix) }
        var waited: TimeInterval = 0
        let step: TimeInterval = 0.25
        var left = prefixes
        while true {
            left = left.filter { !findProcesses($0.directory).isEmpty }
            if left.isEmpty || waited >= grace { break }
            pause(step)
            waited += step
        }
        for prefix in left { _ = try? forceShutDown(prefix) }
        return left
    }

    // MARK: Installers FineWine carries out itself

    /// Installs from an NSIS installer by carrying out its script, in place of running the
    /// installer, which is a 32-bit program (see `NSISScript`). The programs it finds are
    /// added to the prefix. Returns the prefix as it is afterwards, and what was done.
    public func installNSIS(_ installer: URL, in prefix: Prefix,
                            progress: (@Sendable (String) -> Void)? = nil) throws -> (prefix: Prefix, report: NSISInstallReport) {
        let users = prefix.driveC.appendingPathComponent("users")
        let user = ((try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? [])
            .filter { $0.lowercased() != "public" && !$0.hasPrefix(".") }.sorted().first ?? NSUserName()
        progress?(tr("nsis.reading"))
        let archive = try NSISArchive(url: installer) { fraction in
            progress?(tr("nsis.unpacking", Int(fraction * 100)))
        }
        let script = try NSISScript(archive: archive, driveC: prefix.driveC, userName: user, installer: installer,
                                    productName: InstallName.prefixName(for: installer, existing: []))
        let report = try script.install { file in progress?(tr("nsis.installing_file", file)) }

        if !report.registryFile.isEmpty {
            progress?(tr("nsis.writing_registry"))
            let file = prefix.driveC.appendingPathComponent("users/\(user)/Temp/finewine-install.reg")
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // regedit reads UTF-16 with a byte-order mark
            var data = Data([0xFF, 0xFE])
            data.append(report.registryFile.data(using: .utf16LittleEndian) ?? Data())
            if (try? data.write(to: file)) != nil, let plan = try? planner(for: prefix).plan(importingRegistryFile: file) {
                _ = try? runner.run(plan)
            }
            try? FileManager.default.removeItem(at: file)
        }

        var updated = prefix
        for found in report.programs {
            let stem = String((found.windowsPath.split(separator: "\\").last ?? "Program").dropLast(4))
            let name = found.name ?? (report.programs.count == 1 ? prefix.name : stem)
            let folder = found.windowsPath.split(separator: "\\").dropLast().joined(separator: "\\")
            updated = try addProgram(Program(name: name, windowsPath: found.windowsPath,
                                             arguments: found.arguments.isEmpty ? [] : found.arguments.split(separator: " ").map(String.init),
                                             workingDirectory: folder), to: updated)
        }
        return (updated, report)
    }

    /// Downloads (if needed) and installs a Microsoft runtime redistributable into `prefix`,
    /// bypassing runtime patch 0014's do-nothing stand-in so the real installer runs and
    /// registers the runtime in the prefix.
    public func installRedistributable(_ package: RedistributablePackage, in prefix: Prefix,
                                       localInstaller: URL? = nil,
                                       progress: (@Sendable (String) -> Void)? = nil) throws -> Prefix {
        let runtime = try self.runtime(for: prefix)
        let needs32Bit = localInstaller.map { WindowsExecutable.is32BitProgram($0) } ?? true
        if needs32Bit && !runtime.runs32BitPrograms {
            throw FineWineError(tr("error.redist_needs_32bit", package.displayName, runtime.name))
        }

        keepDesktopInPrefix(prefix)
        let installerURL: URL
        if let localInstaller {
            guard RedistributableInstaller.isValidExecutable(localInstaller) else {
                throw FineWineError(tr("error.redist_invalid_file", localInstaller.lastPathComponent))
            }
            installerURL = localInstaller
        } else {
            progress?(tr("splash.redist_downloading", package.shortName))
            let cacheDir = paths.root.appendingPathComponent("Redistributables", isDirectory: true)
            installerURL = try redistributableInstaller.ensureDownloaded(package, cacheDirectory: cacheDir)
        }

        progress?(tr("splash.redist_installing", package.shortName))
        let planner = try self.planner(for: prefix)
        refreshEmulator(in: prefix, from: planner.runtime)
        let args = isRedistributableInstalled(package, in: prefix) ? package.repairArguments : package.silentArguments
        let plan = try planner.plan(
            forExecutableAt: installerURL,
            arguments: args,
            extraEnvironment: [RedistributableInstaller.noStandInVariable: "1"]
        )
        let result = try runner.run(plan)
        guard RedistributablePackage.acceptableExitCodes.contains(result.status) else {
            let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                throw FineWineError(tr("error.redist_failed_code", package.displayName, result.status))
            }
            throw FineWineError(tr("error.redist_failed_detail", package.displayName, result.status, detail))
        }

        // Restore Wine's ARM64EC built-in copies for core VC++ DLLs while keeping Microsoft's
        // vcruntime140_1.dll on disk and overridden to native,builtin for UE5 version checks.
        restoreBuiltinRedistDLLs(in: prefix, from: runtime, for: package)

        var updated = prefix
        let merged = RedistributableInstaller.mergedDLLOverrides(updated.metadata.settings.dllOverrides, for: package)
        if merged != updated.metadata.settings.dllOverrides {
            updated.metadata.settings.dllOverrides = merged
            updated = try applySettings(to: updated)
        }
        return updated
    }

    private func restoreBuiltinRedistDLLs(in prefix: Prefix, from runtime: WineRuntime, for package: RedistributablePackage) {
        let fm = FileManager.default
        let runtimeDLLs = runtime.root.appendingPathComponent("lib/wine/aarch64-windows", isDirectory: true)
        let system32 = prefix.directory.appendingPathComponent("drive_c/windows/system32", isDirectory: true)
        guard fm.fileExists(atPath: runtimeDLLs.path), fm.fileExists(atPath: system32.path) else { return }
        for name in package.builtinRetainedDLLNames {
            let fileName = "\(name).dll"
            let source = runtimeDLLs.appendingPathComponent(fileName)
            let target = system32.appendingPathComponent(fileName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let staging = target.appendingPathExtension("new")
            try? fm.removeItem(at: staging)
            guard (try? fm.copyItem(at: source, to: staging)) != nil else { continue }
            if fm.fileExists(atPath: target.path) {
                _ = try? fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try? fm.moveItem(at: staging, to: target)
            }
        }
    }

    /// True when `package` is recorded as installed in `prefix`'s Windows registry.
    public func isRedistributableInstalled(_ package: RedistributablePackage, in prefix: Prefix) -> Bool {
        RedistributableInstaller.isInstalled(package, in: prefix)
    }

    // MARK: Programs

    /// Adds a program to the prefix's list; one with the same executable is updated instead.
    @discardableResult
    public func addProgram(_ program: Program, to prefix: Prefix) throws -> Prefix {
        var updated = prefix
        if let index = updated.metadata.programs.firstIndex(where: {
            $0.windowsPath.caseInsensitiveCompare(program.windowsPath) == .orderedSame
        }) {
            var merged = program
            merged.id = updated.metadata.programs[index].id
            merged.shortcutPath = updated.metadata.programs[index].shortcutPath
            updated.metadata.programs[index] = merged
        } else {
            updated.metadata.programs.append(program)
        }
        try prefixes.save(updated)
        return updated
    }

    /// Adds every program the installers' shortcuts point at and that isn't listed yet.
    /// Returns the updated prefix and how many programs were new.
    public func importDiscoveredPrograms(into prefix: Prefix) throws -> (prefix: Prefix, added: Int) {
        // A prefix from before FineWine kept the desktop inside it has its shortcuts on the Mac desktop.
        keepDesktopInPrefix(prefix)
        var updated = prefix
        var added = 0
        // The same executable with other arguments is another program (a launcher, and the
        // launcher opened on one game).
        func key(_ path: String, _ arguments: [String]) -> String { ([path.lowercased()] + arguments).joined(separator: "\u{0}") }
        var known = Set(prefix.metadata.programs.map { key($0.windowsPath, $0.arguments) })
        for found in ProgramScanner.scan(prefix: prefix.directory) {
            let arguments = ProgramScanner.splitArguments(found.arguments)
            guard known.insert(key(found.windowsPath, arguments)).inserted else { continue }
            updated.metadata.programs.append(Program(
                name: found.name, windowsPath: found.windowsPath,
                arguments: arguments,
                workingDirectory: found.workingDirectory,
                iconPath: found.iconPath.isEmpty ? nil : found.iconPath))
            added += 1
        }
        if added > 0 { try prefixes.save(updated) }
        return (updated, added)
    }

    @discardableResult
    public func removeProgram(id: UUID, from prefix: Prefix) throws -> Prefix {
        try shortcuts.remove(programID: id)
        GLDirect.removeAll(for: id, in: prefix, runtime: try? runtime(for: prefix))
        var updated = prefix
        updated.metadata.programs.removeAll { $0.id == id }
        try prefixes.save(updated)
        return updated
    }

    /// Brings GLDirect's files beside a program in line with its choice, after the program was
    /// edited: placed when it was turned on, removed when it was turned off. Throws when a
    /// foreign `opengl32.dll` is in the way.
    @discardableResult
    public func syncGLDirect(for programID: UUID, in prefix: Prefix) throws -> GLDirect.Outcome {
        guard let program = prefix.program(id: programID) else { return GLDirect.Outcome() }
        return try GLDirect.sync(program, in: prefix, runtime: try? runtime(for: prefix))
    }

    // MARK: Shortcuts

    /// A program's icon as `.icns` data: the one chosen for it or named by the installer's
    /// shortcut (`iconPath`), else the executable's own; `nil` when neither has one. Drawn as
    /// a Mac app icon when the prefix's programs are, so the shortcut and the program it
    /// starts look alike in the Dock.
    public static func iconData(for program: Program, in prefix: Prefix) -> Data? {
        let macStyle = prefix.metadata.settings.macStyleIcons
        return program.iconPath.flatMap { WindowsPath.macURL(for: $0, inPrefix: prefix.directory) }
            .flatMap { ICNS.data(fromIconFile: $0, macStyle: macStyle) }
            ?? WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory)
            .flatMap { ICNS.data(fromExecutable: $0, macStyle: macStyle) }
    }

    /// Makes the program's shortcut app, with the executable's own icon when it has one.
    @discardableResult
    public func createShortcut(for programID: UUID, in prefix: Prefix) throws -> Prefix {
        guard let index = prefix.metadata.programs.firstIndex(where: { $0.id == programID }) else {
            throw FineWineError(tr("error.program_gone", prefix.name))
        }
        let program = prefix.metadata.programs[index]
        let icon = Self.iconData(for: program, in: prefix)
        let url = try shortcuts.build(for: program, in: prefix, icon: icon)
        var updated = prefix
        updated.metadata.programs[index].shortcutPath = url.path
        try prefixes.save(updated)
        return updated
    }

    @discardableResult
    public func removeShortcut(for programID: UUID, in prefix: Prefix) throws -> Prefix {
        try shortcuts.remove(programID: programID)
        var updated = prefix
        if let index = updated.metadata.programs.firstIndex(where: { $0.id == programID }) {
            updated.metadata.programs[index].shortcutPath = nil
            try prefixes.save(updated)
        }
        return updated
    }

    // MARK: Launching

    /// A log file for one launch: `Logs/<prefix folder>/<timestamp> <name>.log`.
    public func logFile(for prefix: Prefix, name: String, date: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let safe = ShortcutAppBuilder.sanitizedName(name)
        return paths.logs.appendingPathComponent(prefix.directory.lastPathComponent, isDirectory: true)
            .appendingPathComponent("\(formatter.string(from: date)) \(safe).log")
    }

    /// Where the memory logs of a launch go: a folder named after its log file,
    /// `<timestamp> <name> memory`.
    public func memoryTraceFolder(forLog log: URL) -> URL {
        log.deletingLastPathComponent()
            .appendingPathComponent(log.deletingPathExtension().lastPathComponent + " memory", isDirectory: true)
    }

    /// Where the layers' own logs of a launch go when the prefix has Debug logging on: a folder
    /// named after its log file, `<timestamp> <name> debug`.
    public func debugLogFolder(forLog log: URL) -> URL {
        log.deletingLastPathComponent()
            .appendingPathComponent(log.deletingPathExtension().lastPathComponent + " debug", isDirectory: true)
    }

    /// The launch's Debug logging folder when the prefix has Debug logging on, nil otherwise.
    /// It is only named here; `makeDebugLogFolder` makes it right before the start, so a start
    /// that fails while it is planned leaves no folder behind.
    func plannedDebugLogFolder(forLog log: URL, in prefix: Prefix) -> URL? {
        prefix.metadata.settings.debugLogging ? debugLogFolder(forLog: log) : nil
    }

    /// How many launches' Debug logging folders a prefix keeps; older ones are removed when a
    /// new one is made, so a box left on does not fill the disk.
    static let debugLogFoldersKept = 10

    /// Makes the launch's Debug logging folder with its folder for KosmicKrisp's failed shaders,
    /// and removes the prefix's oldest ones beyond `debugLogFoldersKept`.
    static func makeDebugLogFolder(_ folder: URL?) {
        guard let folder else { return }
        let shaders = folder.appendingPathComponent(LaunchPlanner.kosmicKrispFailedShaderFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: shaders, withIntermediateDirectories: true)
        let parent = folder.deletingLastPathComponent()
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [])
            .filter { $0.hasSuffix(" debug") && LogCollector.stamp(inName: $0) != nil }
            .sorted(by: >)   // the names start with the time, so this is newest first
        for name in names.dropFirst(debugLogFoldersKept) where name != folder.lastPathComponent {
            try? FileManager.default.removeItem(at: parent.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// The line a launch log with Debug logging ends with when its program has exited. The time
    /// it was written (the file's modification date) tells the log collector when the session
    /// ended, also for a game that stopped writing long before.
    static let debugLoggingExitLine = "FineWine: the program exited with status"

    /// What runs when a launch with Debug logging ends: the exit line in its log, and its
    /// folder removed again when nothing was written into it (a tool that loaded no graphics
    /// layer). Then `onExit`. Without a folder, `onExit` as it is.
    static func debugLoggingOnExit(log: URL, folder: URL?,
                                   _ onExit: @escaping @Sendable (Int32) -> Void) -> @Sendable (Int32) -> Void {
        guard let folder else { return onExit }
        return { status in
            if let handle = try? FileHandle(forWritingTo: log) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data("\n\(debugLoggingExitLine) \(status)\n".utf8))
                try? handle.close()
            }
            removeIfEmpty(folder)
            onExit(status)
        }
    }

    /// Removes a launch's Debug logging folder when it holds no file at all.
    static func removeIfEmpty(_ folder: URL) {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for case let url as URL in walker
        where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Starts a launch with its Debug logging folder (made first, removed again when the start
    /// fails) and the exit line.
    func start(_ plan: LaunchPlan, log: URL, debugFolder: URL?,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> Int32 {
        Self.makeDebugLogFolder(debugFolder)
        do {
            return try runner.start(plan, logFile: log, onExit: Self.debugLoggingOnExit(log: log, folder: debugFolder, onExit))
        } catch {
            if let debugFolder { Self.removeIfEmpty(debugFolder) }
            throw error
        }
    }

    /// The launch log's line that says where the layers' logs are.
    static func debugLoggingNote(folder: URL) -> String {
        "FineWine: debug logging is on; layer logs: \(folder.path)"
    }

    /// Puts the runtime's stand-in for Steam where Steam is in a prefix, unless that very file
    /// is there already. A real Steam installed in the prefix is left alone and used instead.
    func installSteamStandIn(from runtime: WineRuntime, in prefix: Prefix) throws {
        guard let source = runtime.steamStandIn,
              let target = WindowsPath.macURL(for: SteamStandIn.windowsPath, inPrefix: prefix.directory) else { return }
        let fm = FileManager.default
        let folder = target.deletingLastPathComponent()
        if fm.fileExists(atPath: target.path) {
            if fm.contentsEqual(atPath: source.path, andPath: target.path) { return }
            // Only a stand-in from another runtime version is replaced; it is alone in its folder.
            let others = (try? fm.contentsOfDirectory(atPath: folder.path))?.filter { $0 != target.lastPathComponent } ?? []
            guard others.isEmpty else { return }
            try fm.removeItem(at: target)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: target)
    }

    /// Starts a program and returns its pid.
    @discardableResult
    ///
    /// With `memoryTrace`, the launch also gets a folder beside its log file
    /// (`memoryTraceFolder`) that the runtime fills with memory logs.
    public func launch(programID: UUID, in prefix: Prefix, memoryTrace: Bool = false,
                       onExit: @escaping @Sendable (Int32) -> Void = { _ in }) throws -> Int32 {
        guard let program = prefix.program(id: programID) else {
            throw FineWineError(tr("error.program_gone", prefix.name))
        }
        guard let exe = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory),
              FileManager.default.fileExists(atPath: exe.path) else {
            throw FineWineError(tr("error.program_missing", program.windowsPath, prefix.name))
        }
        let log = logFile(for: prefix, name: program.name)
        var planner = try planner(for: prefix)
        let debugFolder = plannedDebugLogFolder(forLog: log, in: prefix)
        planner.debugLogFolder = debugFolder
        // The folder the runtime writes its "this program rendered" marker into.
        try? FileManager.default.createDirectory(at: planner.gameMarker(for: program).deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        keepDesktopInPrefix(prefix)
        refreshEmulator(in: prefix, from: planner.runtime)
        if planner.steamAppID(for: program) != nil { try installSteamStandIn(from: planner.runtime, in: prefix) }
        var traceFolder: URL?
        if memoryTrace {
            let folder = memoryTraceFolder(forLog: log)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            traceFolder = folder
        }
        // GLDirect's two files beside the program while its choice is on, gone when it is off.
        // A foreign opengl32.dll there stops the start before anything runs.
        let glDirect = try GLDirect.sync(program, in: prefix, runtime: planner.runtime)
        if planner.usesGLDirect(program) { GLDirect.prepareCache(inPrefix: prefix.directory, runtime: planner.runtime) }
        storeProgramIcon(for: program, planner: planner, in: prefix)
        var plan = try planner.plan(for: program, memoryTraceFolder: traceFolder)
        plan.notes = glDirect.notes + plan.notes + applyUnrealEngineSettings(for: program, planner: planner, in: prefix)
        if let debugFolder { plan.notes.append(Self.debugLoggingNote(folder: debugFolder)) }
        prepareToStart(plan, planner: planner, in: prefix)
        if planner.startsWineAhead {
            if planner.sharesWarmServer(plan) {
                // Wine stays ready after the program, for the next start (a game that starts
                // itself again, or a launcher's game). Changes nothing when a server runs already.
                if let warm = try? planner.warmServerPlan() { _ = try? runner.run(warm) }
            } else {
                // The program has MSync variables of its own, and could not join the server
                // started ahead of time: that is ended first, and the program starts its own,
                // which ends a few seconds after it as before.
                endWineStartedAhead(in: prefix)
            }
        }
        let pid = try start(plan, log: log, debugFolder: debugFolder, onExit: onExit)
        startDialogAnswerer(for: program, planner: planner, in: prefix)
        return pid
    }

    /// The dialog answerer started beside a game: its pid, and whether it has ended already
    /// (after which the pid may belong to another process).
    struct DialogAnswererRun {
        let pid: Int32
        let exited: LockedBox<Bool>
    }

    /// Starts the dialog answerer beside a game whose start-up questions it answers; nil for
    /// other programs. It ends by itself after the game.
    @discardableResult
    func startDialogAnswerer(for program: Program, planner: LaunchPlanner, in prefix: Prefix) -> DialogAnswererRun? {
        guard let plan = try? planner.dialogAnswererPlan(for: program) else { return nil }
        prepareToStart(plan, planner: planner, in: prefix)
        let exited = LockedBox(false)
        guard let pid = try? runner.start(plan, logFile: logFile(for: prefix, name: program.name + " (start-up questions)"),
                                          onExit: { _ in exited.set(true) }) else { return nil }
        return DialogAnswererRun(pid: pid, exited: exited)
    }

    /// Ends the dialog answerer, unless it has ended by itself already.
    func endDialogAnswerer(_ answerer: DialogAnswererRun?) {
        guard let answerer, !answerer.exited.get() else { return }
        endProcess(answerer.pid)
    }

    // MARK: Starting Wine ahead of time

    /// Starts Wine in the prefix so that the next program starts sooner: the server, set to
    /// stay `LaunchPlanner.warmSeconds` after the last program, and Wine's own background
    /// processes. Only when the prefix allows it, nothing runs in it yet, and its files are not
    /// being copied, moved or deleted (`WineAheadGate`). Returns once Wine is up, and whether it
    /// was started.
    @discardableResult
    public func startWineAhead(in prefix: Prefix) -> Bool {
        wineAheadGate.whileNotHeld(prefix.id) {
            guard let planner = try? planner(for: prefix), planner.startsWineAhead,
                  FileManager.default.fileExists(atPath: prefix.directory.path),
                  findProcesses(prefix.directory).isEmpty,
                  let warm = try? planner.warmServerPlan(), let result = try? runner.run(warm), result.status == 0,
                  let boot = try? planner.warmUpPlan() else { return false }
            _ = try? runner.run(boot)
            return true
        } ?? false
    }

    /// Keeps Wine from being started ahead of time in the prefix while `body` works on its files.
    func withWineHeld<T>(_ prefix: Prefix, _ body: () throws -> T) rethrows -> T {
        wineAheadGate.hold(prefix.id)
        defer { wineAheadGate.release(prefix.id) }
        return try body()
    }

    /// Copies a prefix. Wine keeps the registry in memory and writes it out from time to time,
    /// so Wine that runs no program (started ahead of time, or lingering) is ended first: the
    /// copy then has the registry as it is now. Programs that are open are left alone.
    public func duplicatePrefix(_ prefix: Prefix, as name: String) throws -> Prefix {
        try withWineHeld(prefix) {
            endWineStartedAhead(in: prefix)
            return try prefixes.duplicate(prefix, as: name)
        }
    }

    /// Ends Wine in a prefix that was started ahead of time, when no program runs in it. For
    /// before its runtime or settings change: Wine's background processes keep the settings
    /// they started with, and a server of another runtime cannot serve the new one's programs.
    /// Returns whether it was ended (or nothing was running).
    @discardableResult
    public func endWineStartedAhead(in prefix: Prefix) -> Bool {
        guard !findProcesses(prefix.directory).isEmpty else { return true }
        guard runningProgramNames(in: prefix).isEmpty else { return false }
        if let plan = try? planner(for: prefix).killPlan() { _ = try? runner.run(plan) }
        return true
    }

    /// What must be in place before Wine starts a program with `plan`: vkd3d-proton's cache
    /// folder in the prefix, when the plan's environment names it (vkd3d-proton does not make
    /// it, and keeps no cache without it). Every start of a program in the prefix goes through
    /// here: programs, Steam's starts, files run from the Mac, Wine's tools.
    /// Writes the icon FineWine shows for the program (`iconData`) where the runtime finds it
    /// (`LaunchPlanner.programIconFile`), so the bundle the program is started from has it before
    /// the program starts: Game Mode's notice then shows the game's icon (runtime patch 0147).
    /// Written only when it changed; removed when the program has no icon any more.
    func storeProgramIcon(for program: Program, planner: LaunchPlanner, in prefix: Prefix) {
        let file = planner.programIconFile(for: program)
        let fm = FileManager.default
        guard let data = Self.iconData(for: program, in: prefix) else {
            if fm.fileExists(atPath: file.path) { try? fm.removeItem(at: file) }
            return
        }
        if (try? Data(contentsOf: file)) == data { return }
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    func prepareToStart(_ plan: LaunchPlan, planner: LaunchPlanner, in prefix: Prefix) {
        if planner.usesVkd3dProtonCache(plan) { ShaderCaches.prepareVkd3dProtonDirectory(inPrefix: prefix.directory) }
    }

    /// Writes what FineWine sets for an Unreal Engine game into its Engine.ini before it
    /// starts (`LaunchPlanner.unrealEngineEdits`): the game's own fix and the prefix's shader
    /// settings, and takes out what FineWine set for a setting that is now off. Returns lines
    /// for the game's log.
    func applyUnrealEngineSettings(for program: Program, planner: LaunchPlanner, in prefix: Prefix) -> [String] {
        guard let edits = planner.unrealEngineEdits(for: program) else { return [] }
        UnrealEngineConfig.edit(project: edits.project, inPrefix: prefix.directory,
                                set: edits.set, removeIfFineWines: edits.remove)
        guard !edits.set.isEmpty else { return [] }
        let list = edits.set.map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
        return ["FineWine: Unreal Engine game \(edits.project): \(list) in its Engine.ini"]
    }

    @discardableResult
    public func launch(tool: WineTool, in prefix: Prefix,
                       onExit: @escaping @Sendable (Int32) -> Void = { _ in }) throws -> Int32 {
        let log = logFile(for: prefix, name: tool.rawValue)
        var planner = try planner(for: prefix)
        let debugFolder = plannedDebugLogFolder(forLog: log, in: prefix)
        planner.debugLogFolder = debugFolder
        var plan = try planner.plan(for: tool)
        if let debugFolder { plan.notes.append(Self.debugLoggingNote(folder: debugFolder)) }
        prepareToStart(plan, planner: planner, in: prefix)
        return try start(plan, log: log, debugFolder: debugFolder, onExit: onExit)
    }

    /// Runs an installer or any other executable from the Mac filesystem in the prefix.
    @discardableResult
    public func launch(executable: URL, in prefix: Prefix, arguments: [String] = [],
                       onExit: @escaping @Sendable (Int32) -> Void = { _ in }) throws -> Int32 {
        keepDesktopInPrefix(prefix)
        let log = logFile(for: prefix, name: executable.lastPathComponent)
        var planner = try planner(for: prefix)
        let debugFolder = plannedDebugLogFolder(forLog: log, in: prefix)
        planner.debugLogFolder = debugFolder
        refreshEmulator(in: prefix, from: planner.runtime)
        var plan = try planner.plan(forExecutableAt: executable, arguments: arguments)
        if let debugFolder { plan.notes.append(Self.debugLoggingNote(folder: debugFolder)) }
        prepareToStart(plan, planner: planner, in: prefix)
        return try start(plan, log: log, debugFolder: debugFolder, onExit: onExit)
    }

    // MARK: The x64 emulator

    /// A prefix keeps its own copy of the x64 emulator (FEX, `xtajit64.dll`) in its system
    /// folder, made when the prefix was set up, and Wine loads that copy. It is not a Wine
    /// library, so updating the prefix does not replace it: a prefix would go on running the
    /// emulator of the runtime it was created with. This brings it up to date.
    @discardableResult
    public func refreshEmulator(in prefix: Prefix, from runtime: WineRuntime) -> Bool {
        let fm = FileManager.default
        let system32 = prefix.directory.appendingPathComponent("drive_c/windows/system32")
        var changed = false
        // xtajit64.dll runs x64 programs, xtajit.dll 32-bit ones. The second is also put into
        // a prefix made before the runtime had it, once Wine has given the prefix its 32-bit
        // system folder (which it does by itself when the runtime changes).
        for (name, addIfMissing) in [("xtajit64.dll", false), ("xtajit.dll", true)] {
            let source = runtime.root.appendingPathComponent("lib/wine/aarch64-windows/\(name)")
            let target = system32.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path), fm.fileExists(atPath: system32.path) else { continue }
            let present = fm.fileExists(atPath: target.path)
            guard present ? !fm.contentsEqual(atPath: source.path, andPath: target.path) : addIfMissing else { continue }
            let staging = target.appendingPathExtension("new")
            try? fm.removeItem(at: staging)
            guard (try? fm.copyItem(at: source, to: staging)) != nil else { continue }
            if present {
                if (try? fm.replaceItemAt(target, withItemAt: staging)) != nil { changed = true }
            } else if (try? fm.moveItem(at: staging, to: target)) != nil {
                changed = true
            }
        }
        return changed
    }

    // MARK: The Windows desktop

    /// Wine makes the Windows desktop folder a link to the Mac's Desktop, so an installer's
    /// "desktop shortcut" lands on the Mac desktop as a `.lnk` file nothing can open. FineWine
    /// gives the prefix a desktop folder of its own instead: shortcuts stay inside the prefix,
    /// where they are found and turned into programs (and shortcut apps).
    ///
    /// For a prefix made before this, shortcuts already on the Mac desktop that point at
    /// programs in this prefix are moved into it. Returns how many were moved.
    @discardableResult
    public func keepDesktopInPrefix(_ prefix: Prefix) -> Int {
        let fm = FileManager.default
        let usersFolder = prefix.directory.appendingPathComponent("drive_c/users")
        var moved = 0
        for user in (try? fm.contentsOfDirectory(at: usersFolder, includingPropertiesForKeys: nil)) ?? [] {
            let desktop = user.appendingPathComponent("Desktop")
            guard let linked = try? fm.destinationOfSymbolicLink(atPath: desktop.path) else { continue }
            let macDesktop = URL(fileURLWithPath: linked, relativeTo: user)
            guard (try? fm.removeItem(at: desktop)) != nil,
                  (try? fm.createDirectory(at: desktop, withIntermediateDirectories: false)) != nil else { continue }
            // Only shortcuts lying directly on the Mac desktop, and only ones whose program is
            // in this prefix: nothing else there is FineWine's to touch.
            for file in (try? fm.contentsOfDirectory(at: macDesktop, includingPropertiesForKeys: nil)) ?? []
            where file.pathExtension.lowercased() == "lnk" {
                guard let data = try? Data(contentsOf: file), let link = ShellLink(data: data),
                      let target = WindowsPath.macURL(for: link.target, inPrefix: prefix.directory),
                      fm.fileExists(atPath: target.path),
                      target.resolvingSymlinksInPath().path.hasPrefix(prefix.directory.resolvingSymlinksInPath().path + "/") else { continue }
                if (try? fm.moveItem(at: file, to: desktop.appendingPathComponent(file.lastPathComponent))) != nil { moved += 1 }
            }
        }
        // The other user folders the prefix keeps inside it (see `PrefixSettings.foldersKeptInPrefix`);
        // Documents, always kept, with what the Mac's Documents has for the prefix's games.
        for folder in prefix.metadata.settings.foldersKeptInPrefix {
            if folder == .documents { keepDocumentsInPrefix(prefix) }
            else { MacFolderAccess.keepInPrefix(folder, prefix: prefix.directory) }
        }
        return moved
    }

    public func runWineboot(_ action: WinebootAction, in prefix: Prefix) throws {
        try runChecked(try planner(for: prefix).plan(for: action), what: "wineboot \(action.rawValue)")
    }
}
