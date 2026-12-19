import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import FineWineCore

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

/// The app's state: the prefixes, runtimes and profiles on disk, what is running, and the
/// actions the views trigger. Wine work happens off the main thread; results come back here.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let service: PrefixService

    @Published var prefixes: [Prefix] = []
    /// Every drive FineWine keeps prefixes on, plugged in or not.
    @Published var drives: [PrefixDrive] = []
    /// The UUIDs of the drives among them that are plugged in now.
    @Published var connectedDrives: Set<String> = []
    @Published var runtimes: [WineRuntime] = []
    /// The "Add Programs from the VM" sheet, when it is open (a prefix on a runner).
    @Published var runnerProgramsRequest: RunnerProgramsRequest?
    /// The user's profiles: saved sets of settings (`SettingsProfile`).
    @Published var profiles: [SettingsProfile] = []
    @Published var selection: UUID? {
        didSet { if selection != oldValue { scheduleWineAhead(for: selection) } }
    }
    /// Prefixes in which FineWine started Wine ahead of time (`startWineAhead`), or started a
    /// program with Wine set to stay ready after it. While only Wine's own background processes
    /// are left in one of them, it is not counted as running. Forgotten once it has no processes.
    private var warmPrefixes: Set<UUID> = []
    /// Live process ids started from FineWine, per prefix.
    @Published var running: [UUID: Set<Int32>] = [:]
    /// The prefixes that have processes right now, however they were started: a launcher
    /// FineWine started ends once it has started the game, and programs are also started from
    /// their Mac apps or were running before FineWine was opened. Looked up every few seconds.
    @Published var alive: Set<UUID> = []
    /// MetalFX upscaling as it was switched from FineWine's menu while a prefix runs; a
    /// prefix that is not here goes by its settings. Forgotten when the prefix stops.
    @Published var liveUpscaling: [UUID: Bool] = [:]
    /// The space each prefix takes on its drive, in bytes, once it has been measured. Walking
    /// a prefix with a large game in it takes a few seconds, so it is done in the background,
    /// one prefix at a time, and again only after a while.
    @Published var prefixSizes: [UUID: Int64] = [:]
    private var sizesMeasuredAt: [UUID: Date] = [:]
    private var sizeMeasuringUnderWay = false
    private var aliveTimer: Timer?
    private var aliveLookupUnderWay = false
    /// What a prefix is busy with ("Setting up…"), shown in place of its controls.
    @Published var busy: [UUID: String] = [:]
    /// Copies under way (a move, snapshot or restore), by prefix, so they can be cancelled.
    @Published var copies: [UUID: CopyProgress] = [:]
    /// Every snapshot on this Mac and on the drives plugged in, newest first.
    @Published var snapshots: [PrefixSnapshot] = []
    @Published var alert: AppAlert?
    @Published var isCreatingPrefix = false
    /// The prefix being made for a file opened from Finder, shown while it is set up.
    @Published var settingUpPrefixName: String?
    /// A tab of the prefix view to switch to (`configuration`, …), consumed by that view.
    @Published var requestedSection: String?

    /// The user's tag definitions (app preferences) and the sidebar's group preferences.
    let tagStore = PrefixTagStore()
    let sidebarPreferences = SidebarPreferences()
    /// The tags, in order, as `tagStore` has them; refreshed after every change.
    @Published var tags: [PrefixTag] = PrefixTagStore().tags
    /// Asks the manager window for the tag manager (from menus that can't reach its state).
    @Published var showsTagManager = false
    /// The Profiles manager sheet (`ProfileManagerSheet`), from the sidebar or a Profile card.
    @Published var showsProfileManager = false

    /// What Discord was last told, for the settings to show.
    @Published var discordState: DiscordConnection.State = .idle
    /// Discord's detectable applications list, loaded from cache or Discord's API.
    @Published var discordApplications: [DiscordApplication] = []
    @Published var isLoadingDiscordApplications = false
    @Published var discordApplicationsError: String?
    /// The matched Discord application's name when automatic matching is active.
    @Published var activeDiscordApplicationName: String?
    private var discordCatalogLoadedFromCache = false
    private var discordCatalogFetchedAt: Date?
    private var discordCatalogTask: Task<Void, Never>?
    /// The program last started in each prefix, and when: what "is being played" there.
    private var playing: [UUID: (name: String, since: Date)] = [:]
    private var discordTimer: Timer?
    private lazy var discord = DiscordConnection { state in
        Task { @MainActor in AppModel.shared.discordState = state }
    }

    /// True once a file or link has been handed to FineWine to open. A first run that starts
    /// that way does not show the manager window.
    var wasAskedToOpenSomething = false

    /// Set by the menu bar label, which is the one view that always exists.
    var openMainWindow: () -> Void = {}

    init(service: PrefixService = PrefixService(paths: .standard()).withSystemShaderCaches()) {
        self.service = service
        try? service.paths.ensureDirectories()
        reload()
        watchDrives()
        // Shader preparation and the shared shader lists: does nothing while both are off.
        DispatchQueue.main.async { ShaderPreparationScheduler.shared.start() }
        // Running games follow the shader overlay choice while the app runs.
        ShaderOverlay.publish()
        // Folders macOS privacy refused a running program (runtime patch 0118).
        DispatchQueue.main.async { MacFolderPermissions.shared.start() }
        // Every prefix keeps its Documents inside it: older ones are moved over now.
        DispatchQueue.main.async { AppModel.shared.keepDocumentsInEveryPrefix() }
    }

    /// Moves every prefix still using the Mac's Documents onto a Documents of its own, with
    /// its games' folders copied from the Mac's (`PrefixService.keepDocumentsInPrefix`). A
    /// prefix with something running is left for its next start.
    func keepDocumentsInEveryPrefix() {
        let service = UncheckedBox(service)
        let waiting = prefixes.filter { GameFiles.documentsLinkedToMac(in: $0.directory) }
        guard !waiting.isEmpty else { return }
        Task.detached(priority: .utility) {
            var moved = false
            for prefix in waiting where service.value.keepDocumentsInPrefix(prefix) != nil { moved = true }
            if moved { await MainActor.run { AppModel.shared.reload() } }
        }
    }

    // MARK: Drives

    /// Reloads when drives are plugged in, ejected or renamed. A drive FineWine has used comes
    /// back with its prefixes ready to run, and says so.
    private func watchDrives() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            let root = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor in AppModel.shared.driveMounted(at: root) }
        }
        for name in [NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in AppModel.shared.reload() }
            }
        }
    }

    private func driveMounted(at root: URL?) {
        let before = Set(prefixes.map(\.id))
        reload()
        let arrived = prefixes.filter { !before.contains($0.id) }
        guard !arrived.isEmpty else { return }
        let drive = arrived.first.map { placeName($0.place) } ?? root?.lastPathComponent ?? ""
        let names = arrived.map(\.name).joined(separator: ", ")
        if let token = StatusSplash.shared.show(title: tr("drive.connected_title", drive), message: tr("drive.connected_msg", names)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { StatusSplash.shared.hide(token) }
        }
    }

    /// Show prefixes on drives that are not plugged in (greyed out, saying which drive to
    /// connect), or leave them out until the drive is back.
    static let showDisconnectedKey = "ShowPrefixesOnDisconnectedDrives"
    var showsDisconnectedPrefixes: Bool {
        get { UserDefaults.standard.object(forKey: Self.showDisconnectedKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.showDisconnectedKey)
        }
    }

    /// Leave the prefixes FineWine made for Steam games out of its lists. They are run from
    /// Steam, which is where a user looks for them; hidden, they still exist and still run.
    static let hideSteamPrefixesKey = "HideSteamPrefixes"
    var hidesSteamPrefixes: Bool {
        get { UserDefaults.standard.bool(forKey: Self.hideSteamPrefixesKey) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.hideSteamPrefixesKey)
            // a hidden prefix cannot stay the one that is shown
            if !listedPrefixes.contains(where: { $0.id == selection }) {
                selection = listedPrefixes.first?.id
            }
        }
    }

    /// The prefix the manager window shows: the selected one, as long as it is listed.
    var shownPrefix: Prefix? {
        listedPrefixes.first { $0.id == selection } ?? listedPrefixes.first
    }

    /// The prefixes the sidebar and the menu bar list.
    var listedPrefixes: [Prefix] {
        hidesSteamPrefixes ? prefixes.filter { !$0.isSteamPrefix } : prefixes
    }

    /// Prefixes on drives that are not plugged in, as FineWine last saw them.
    var disconnectedPrefixes: [(drive: PrefixDrive, prefix: KnownPrefix)] {
        drives.filter { !connectedDrives.contains($0.uuid) }
            .flatMap { drive in drive.prefixes.map { (drive, $0) } }
            .sorted { $0.prefix.name.localizedStandardCompare($1.prefix.name) == .orderedAscending }
    }

    /// "This Mac", or the drive's name.
    func placeName(_ place: PrefixPlace) -> String {
        switch place {
        case .thisMac: return tr("drive.this_mac")
        case .drive(let uuid): return drives.first { $0.uuid == uuid }?.name ?? tr("drive.unknown")
        case .customFolder(let url): return url.lastPathComponent
        }
    }

    func placeSymbol(_ place: PrefixPlace) -> String {
        if case .drive = place { return "externaldrive" }
        if case .customFolder = place { return "folder" }
        return "desktopcomputer"
    }

    /// Where new prefixes go, as the user set it (the default drive may be unplugged).
    var preferredPlace: PrefixPlace { service.prefixes.drives.preferredPlace }

    /// Drives a prefix could be put on now, each with the reason it can't, if it can't.
    func candidateVolumes() -> [(volume: VolumeInfo, problem: String?)] { service.prefixes.drives.candidateVolumes() }

    /// Gets a drive ready for prefixes (`FineWine/Prefixes` on it) and remembers it.
    func useDrive(_ volume: VolumeInfo) -> PrefixPlace? {
        do {
            let place = try service.prefixes.drives.use(volume)
            reload()
            return place
        } catch {
            show(error, title: tr("drive.err_title"))
            return nil
        }
    }

    func setDefaultPlace(_ place: PrefixPlace) {
        do { try service.prefixes.drives.setDefault(place) } catch { show(error, title: tr("drive.err_title")) }
        objectWillChange.send()
    }

    /// Forgets a drive. Its prefixes stay on it, and come back if it is plugged in again.
    func forgetDrive(_ uuid: String) {
        do { try service.prefixes.drives.forget(uuid) } catch { show(error, title: tr("drive.err_title")) }
        reload()
    }

    /// The Mac's current look: light or dark, and the accent colour.
    var currentAppearance: MacAppearance {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var accent = MacAppearance.standard
        // Resolve the dynamic accent colour under the app's own appearance.
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let rgb = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
                accent = MacAppearance(isDark: isDark,
                                       accentRed: Int((rgb.redComponent * 255).rounded()),
                                       accentGreen: Int((rgb.greenComponent * 255).rounded()),
                                       accentBlue: Int((rgb.blueComponent * 255).rounded()))
            }
        }
        accent.isDark = isDark
        // The sharpest attached display decides: a window dragged onto it should not look soft.
        accent.displayScale = Double(NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        return accent
    }

    // MARK: State

    func reload() {
        defer { watchRunningPrefixes(); measurePrefixSizes() }
        service.prefixes.refreshDrives()
        prefixes = service.prefixes.list()
        pruneDeletedTags()
        prefixFoldersSeen = prefixFoldersOnDisk()
        drives = service.prefixes.drives.drives
        connectedDrives = Set(drives.map(\.uuid).filter { service.prefixes.drives.mountedVolume($0) != nil })
        runtimes = service.runtimes.list()
        profiles = service.profiles.list()
        snapshots = service.prefixes.snapshots()
        if selection == nil || !listedPrefixes.contains(where: { $0.id == selection }) {
            selection = listedPrefixes.first?.id
        }
        repairShortcutIcons()
    }

    /// Shortcut apps made before 2026-11-17 have icons macOS draws as noise at small sizes
    /// (`ICNS.hasMisreadSlots`). Each is made again, once, with an icon it reads correctly.
    private func repairShortcutIcons() {
        for prefix in prefixes {
            for program in prefix.metadata.programs {
                guard let path = program.shortcutPath else { continue }
                let icon = URL(fileURLWithPath: path).appendingPathComponent("Contents/Resources/AppIcon.icns")
                guard ICNS.hasMisreadSlots(at: icon), let current = self.prefix(prefix.id) else { continue }
                createShortcut(for: program.id, in: current)
            }
        }
    }

    /// Usable runtimes, Wine ones first: a runner (a Seemless VM) is never what is picked by default.
    var usableRuntimes: [WineRuntime] {
        let usable = runtimes.filter(\.isUsable)
        return usable.filter { !$0.isRunner } + usable.filter(\.isRunner)
    }

    func prefix(_ id: UUID?) -> Prefix? { prefixes.first { $0.id == id } }
    /// The runtime the prefix starts with: its own, or the built-in one when its own is gone
    /// (an older built-in runtime after an update of the app), as `PrefixService` decides.
    func runtime(for prefix: Prefix) -> WineRuntime? { runtimes.runtime(forPrefixRuntimeID: prefix.metadata.runtimeID) }
    /// The profile the prefix was made from or last switched to, if it still exists.
    func profile(for prefix: Prefix) -> SettingsProfile? { profiles.first { $0.id == prefix.metadata.profileID } }
    /// The prefix's shader caches on disk, with their sizes (read off the main thread).
    func shaderCacheEntries(for prefix: Prefix) async -> [ShaderCaches.Entry] {
        let caches = service.shaderCaches
        return await Task.detached(priority: .utility) { caches.entries(for: prefix) }.value
    }

    /// Removes the prefix's shader caches; Metal's shared ones too when asked.
    func clearShaderCaches(for prefix: Prefix, includingShared: Bool) async {
        let caches = service.shaderCaches
        _ = await Task.detached(priority: .utility) { caches.clear(for: prefix, includingShared: includingShared) }.value
    }

    func isRunning(_ prefix: Prefix) -> Bool { !(running[prefix.id] ?? []).isEmpty || alive.contains(prefix.id) }

    /// Whether MetalFX upscaling is on in a prefix's running programs, as far as FineWine
    /// knows: what its menu last switched it to, else how the prefix starts programs. (A
    /// program's own View menu can switch it too; that is not followed here.)
    func isUpscalingOn(_ prefix: Prefix) -> Bool {
        liveUpscaling[prefix.id] ?? prefix.metadata.settings.upscalesAtStart
    }

    /// Switches MetalFX upscaling in everything the prefix is running, without restarting it.
    func toggleUpscaling(_ prefix: Prefix) {
        let on = !isUpscalingOn(prefix)
        liveUpscaling[prefix.id] = on
        let service = UncheckedBox(service)
        Task.detached(priority: .userInitiated) {
            LiveUpscaling.set(on, processIDs: service.value.findProcesses(prefix.directory))
        }
    }

    /// A prefix's size as text ("12.4 GB"), nil until it has been measured.
    func sizeText(for prefix: Prefix) -> String? {
        prefixSizes[prefix.id].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    /// Measures the prefixes that have not been measured in the last `maxAge` seconds (all of
    /// them with 0). Links are not followed: a prefix's z: drive points at the whole Mac.
    func measurePrefixSizes(maxAge: TimeInterval = 300) {
        guard !sizeMeasuringUnderWay else { return }
        let now = Date()
        let due = prefixes.filter { prefix in
            guard let last = sizesMeasuredAt[prefix.id] else { return true }
            return now.timeIntervalSince(last) >= maxAge
        }
        for id in prefixSizes.keys where !prefixes.contains(where: { $0.id == id }) {
            prefixSizes[id] = nil
            sizesMeasuredAt[id] = nil
        }
        guard !due.isEmpty else { return }
        sizeMeasuringUnderWay = true
        Task { @MainActor in
            for prefix in due {
                let folder = prefix.directory
                let bytes = await Task.detached(priority: .utility) { FolderCopy.measure(folder).allocated }.value
                // a prefix that was deleted or unplugged meanwhile measures as nothing
                if FileManager.default.fileExists(atPath: folder.path) { prefixSizes[prefix.id] = bytes }
                sizesMeasuredAt[prefix.id] = Date()
            }
            sizeMeasuringUnderWay = false
        }
    }

    /// Whether anything is running in any prefix, however it was started.
    var hasRunningPrograms: Bool { !alive.isEmpty || runningCount > 0 }

    /// Closes everything in every prefix, as quitting FineWine does, so that the app (and the
    /// Wine runtime inside it, which the programs run from) can be replaced by an update.
    /// Set when the updater quits the app to start the new version: nothing is asked then.
    var quittingForUpdate = false

    func closeEverythingForUpdate() async {
        let all = prefixes
        let service = UncheckedBox(service)
        await Task.detached(priority: .userInitiated) {
            let running = all.filter { !service.value.findProcesses($0.directory).isEmpty }
            if !running.isEmpty { service.value.closeEverything(in: running) }
        }.value
        running = [:]
        alive = []
    }

    /// Starts looking, every few seconds, for which prefixes have processes.
    func watchRunningPrefixes() {
        guard aliveTimer == nil else { return }
        let timer = Timer(timeInterval: 4, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.refreshAlive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        aliveTimer = timer
        refreshAlive()
    }

    /// What is in the prefixes folder: each prefix's description and when it was last written.
    /// A prefix can be made or changed by another FineWine process, which is what Steam runs
    /// to start a game (it makes the game's prefix and adds the game to it), and the list in
    /// this one would not know.
    private func prefixFoldersOnDisk() -> Set<String> {
        let fm = FileManager.default
        let root = service.paths.prefixes
        var out: Set<String> = []
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !name.hasPrefix(".") {
            let file = root.appendingPathComponent(name).appendingPathComponent("finewine.json")
            guard let written = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { continue }
            out.insert("\(name)|\(written.timeIntervalSince1970)")
        }
        return out
    }
    private var prefixFoldersSeen: Set<String> = []

    /// Reads the prefixes again if the folder is not what was last read.
    private func reloadIfPrefixesChangedOnDisk() {
        guard prefixFoldersOnDisk() != prefixFoldersSeen, busy.isEmpty, !isCreatingPrefix else { return }
        reload()
    }

    /// Looks once for which prefixes have processes. The looking runs `lsof` and `ps`, so it
    /// is done off the main thread, and never twice at the same time.
    func refreshAlive() {
        reloadIfPrefixesChangedOnDisk()
        guard !aliveLookupUnderWay else { return }
        aliveLookupUnderWay = true
        let all = prefixes
        let service = UncheckedBox(service)
        let warm = warmPrefixes
        Task { @MainActor in
            let switched = liveUpscaling
            let (found, idle) = await Task.detached(priority: .utility) { () -> (Set<UUID>, Set<UUID>) in
                var found: Set<UUID> = []
                var idle: Set<UUID> = []
                for prefix in all {
                    let pids = service.value.findProcesses(prefix.directory)
                    guard !pids.isEmpty else { idle.insert(prefix.id); continue }
                    // Wine started ahead of time, with no program in it: ready, not running
                    if warm.contains(prefix.id),
                       RunningPrograms.names(commands: service.value.commandsOfProcesses(pids),
                                             programs: prefix.metadata.programs).isEmpty { continue }
                    found.insert(prefix.id)
                    // programs started since the switch was thrown are told as well
                    if let on = switched[prefix.id] { LiveUpscaling.set(on, processIDs: pids) }
                }
                return (found, idle)
            }.value
            aliveLookupUnderWay = false
            warmPrefixes.subtract(idle)
            if found != alive { alive = found }
            for id in liveUpscaling.keys where !found.contains(id) { liveUpscaling[id] = nil }
        }
    }
    var runningCount: Int { running.values.reduce(0) { $0 + $1.count } }

    func replace(_ prefix: Prefix) {
        if let index = prefixes.firstIndex(where: { $0.id == prefix.id }) {
            prefixes[index] = prefix
        } else {
            reload()
        }
    }

    func show(_ error: Error, title: String) {
        alert = AppAlert(title: title, message: error.localizedDescription)
    }

    /// Runs blocking work off the main thread, with the prefix marked busy meanwhile.
    /// With `splash`, the status window says so too: for work the user is left waiting on.
    private func work<T: Sendable>(on prefixID: UUID?, _ status: String, failure: String, splash: Bool = false,
                                   _ body: @escaping @Sendable (PrefixService) throws -> T) async -> T? {
        if let prefixID {
            busy[prefixID] = status
            // a start of Wine ahead of time still waiting for its moment would come too late
            wineAheadTask?.cancel()
        }
        let token = splash ? StatusSplash.shared.show(title: prefix(prefixID)?.name ?? "FineWine", message: status) : nil
        defer {
            if let prefixID { busy[prefixID] = nil }
            StatusSplash.shared.hide(token)
        }
        let service = UncheckedBox(service)
        do {
            return try await Task.detached(priority: .userInitiated) { try body(service.value) }.value
        } catch {
            show(error, title: failure)
            return nil
        }
    }

    // MARK: Prefixes

    func createPrefix(name: String, runtime: WineRuntime, profile: SettingsProfile? = nil, place: PrefixPlace? = nil,
                      runnerTarget: String? = nil) async -> Bool {
        let place = place ?? service.prefixes.drives.defaultPlace
        isCreatingPrefix = true
        defer { isCreatingPrefix = false }
        let appearance = currentAppearance
        let token = StatusSplash.shared.show(title: tr("splash.setting_up", name), message: tr("splash.creating_prefix"))
        defer { StatusSplash.shared.hide(token) }
        let created = await work(on: nil, "", failure: tr("dialog.err_prefix_create")) {
            try $0.createPrefix(name: name, runtime: runtime, profile: profile, place: place, appearance: appearance,
                                runnerTarget: runnerTarget) { stage in
                Task { @MainActor in StatusSplash.shared.update(token, message: stage) }
            }
        }
        reload()
        if let created { selection = created.id }
        return created != nil
    }

    /// Stores new settings and writes them into the prefix's registry.
    /// `profileID` is the profile the prefix uses after this (`PrefixMetadata.profileID`).
    func apply(_ settings: PrefixSettings, runtimeID: String?, profileID: String?, to prefix: Prefix) async {
        // Wine started ahead of time has the old settings, and maybe the old runtime: it is
        // ended first (with the runtime it runs on), and started again with the new ones.
        // After FineWine was opened again it no longer knows which prefixes it warmed, so a
        // change of runtime ends idle Wine in any case.
        let runtimeChanges = runtimeID != prefix.metadata.runtimeID
        if warmPrefixes.contains(prefix.id) || runtimeChanges, (running[prefix.id] ?? []).isEmpty {
            let service = UncheckedBox(service)
            _ = await Task.detached(priority: .userInitiated) { service.value.endWineStartedAhead(in: prefix) }.value
            warmPrefixes.remove(prefix.id)
        }
        defer { if selection == prefix.id { scheduleWineAhead(for: prefix.id, after: 5) } }
        var updated = prefix
        updated.metadata.settings = settings
        updated.metadata.runtimeID = runtimeID
        updated.metadata.profileID = profileID
        do { try service.prefixes.save(updated) } catch { return show(error, title: tr("dialog.err_settings_save")) }
        replace(updated)
        let toApply = updated
        let appearance = currentAppearance
        if let applied = await work(on: prefix.id, tr("splash.applying_settings"), failure: tr("dialog.err_settings_apply"), splash: true, {
            try $0.applySettings(to: toApply, appearance: appearance)
        }) {
            replace(applied)
        }
    }

    func rename(_ prefix: Prefix, to name: String) {
        do { replace(try service.prefixes.rename(prefix, to: name)); reload() }
        catch { show(error, title: tr("dialog.err_prefix_rename")) }
    }

    func duplicate(_ prefix: Prefix) async {
        let name = prefix.name + " copy"
        if let copy = await work(on: prefix.id, tr("splash.duplicating"), failure: tr("dialog.err_prefix_duplicate"), splash: true, {
            try $0.duplicatePrefix(prefix, as: name)
        }) {
            warmPrefixes.remove(prefix.id)
            reload()
            selection = copy.id
        }
    }

    func delete(_ prefix: Prefix) async {
        warmPrefixes.remove(prefix.id)
        _ = await work(on: prefix.id, tr("splash.deleting"), failure: tr("dialog.err_prefix_delete")) {
            try $0.deletePrefix(prefix)
        }
        running[prefix.id] = nil
        alive.remove(prefix.id)
        refreshAlive()
        reload()
    }

    func stopAll(in prefix: Prefix) async {
        warmPrefixes.remove(prefix.id)
        _ = await work(on: prefix.id, tr("splash.stopping"), failure: tr("dialog.err_programs_stop")) {
            try $0.stopAll(in: prefix)
        }
        running[prefix.id] = nil
        alive.remove(prefix.id)
        refreshAlive()
    }

    /// Asks every program in the prefix to close, as shutting Windows down does.
    func shutDown(_ prefix: Prefix) async {
        warmPrefixes.remove(prefix.id)
        _ = await work(on: prefix.id, tr("splash.shutting_down"), failure: tr("dialog.err_prefix_shutdown")) {
            try $0.shutDown(prefix)
        }
        running[prefix.id] = nil
        alive.remove(prefix.id)
        refreshAlive()
    }

    /// Ends everything in the prefix at once, frozen programs included.
    func forceShutDown(_ prefix: Prefix) async {
        warmPrefixes.remove(prefix.id)
        _ = await work(on: prefix.id, tr("splash.forcing_shut_down"), failure: tr("dialog.err_prefix_force_shutdown")) {
            try $0.forceShutDown(prefix)
        }
        running[prefix.id] = nil
        alive.remove(prefix.id)
        refreshAlive()
    }

    // MARK: Logs

    /// Asks where to save, then gathers the prefix's logs into a zip file there (see
    /// `LogCollector`) and shows it in the Finder, ready to attach to a bug report.
    func collectLogs(for prefix: Prefix) async {
        let collector = LogCollector(paths: service.paths)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = collector.suggestedFileName(for: prefix)
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let done = await work(on: nil, tr("splash.collecting_logs"), failure: tr("dialog.err_collect_logs")) { service in
            try collector.collect(for: prefix, runtime: try? service.runtime(for: prefix), appVersion: version, into: target)
        }
        if done != nil { NSWorkspace.shared.activateFileViewerSelecting([target]) }
    }

    /// Whether a hang snapshot can be taken of the prefix now: something runs in it and its
    /// runtime has the tool. Nil when it can; otherwise why not, for the button's help.
    func hangSnapshotBlocker(for prefix: Prefix) -> String? {
        guard let runtime = runtime(for: prefix) else { return tr("config.hang_no_runtime") }
        guard runtime.hangSnapshotTool != nil else { return tr("config.hang_runtime_lacks", runtime.name) }
        guard isRunning(prefix) else { return tr("config.hang_not_running") }
        return nil
    }

    /// Takes a hang snapshot of the prefix's busiest program (`HangSnapshot`): where each of
    /// its threads is, for a program that froze. The files go to the prefix's log folder,
    /// where Collect Logs adds them, and are shown in the Finder.
    func captureHangSnapshot(for prefix: Prefix) async {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let files = await work(on: prefix.id, tr("splash.capturing_hang_snapshot"),
                               failure: tr("dialog.err_hang_snapshot"), splash: true) { service in
            try service.captureHangSnapshot(of: prefix, appVersion: version)
        }
        if let files, !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    // MARK: Discord

    private static let discordEnabledKey = "DiscordPresence"
    private static let discordApplicationKey = "DiscordApplicationID"
    private static let discordAutoApplicationKey = "DiscordAutoApplicationID"

    /// Whether the game being played is shown as the user's Discord activity. Off until the
    /// user turns it on: it tells other people what they are doing.
    var showsDiscordPresence: Bool {
        get { UserDefaults.standard.bool(forKey: Self.discordEnabledKey) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.discordEnabledKey)
            refreshDiscord()
        }
    }

    /// FineWine's own Discord application (its name and icon are what Discord shows).
    static let builtInDiscordApplicationID = "1572416361274015815"

    /// Whether FineWine automatically picks a game's Discord Application ID from Discord's
    /// detectable-applications catalog based on what is currently playing.
    var automaticDiscordApplicationID: Bool {
        get { UserDefaults.standard.bool(forKey: Self.discordAutoApplicationKey) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.discordAutoApplicationKey)
            if newValue { ensureDiscordApplicationsLoaded() }
            refreshDiscord()
        }
    }

    /// The id of the Discord application the activity is filed under: the user's own if they
    /// entered one in Settings, else FineWine's.
    var discordApplicationID: String {
        let custom = customDiscordApplicationID
        return custom.isEmpty ? Self.builtInDiscordApplicationID : custom
    }

    /// An application id the user entered instead of FineWine's; empty for FineWine's.
    var customDiscordApplicationID: String {
        get { UserDefaults.standard.string(forKey: Self.discordApplicationKey) ?? "" }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue.filter(\.isNumber), forKey: Self.discordApplicationKey)
            refreshDiscord()
        }
    }

    /// The catalog name for `customDiscordApplicationID`, if known.
    var selectedDiscordApplicationName: String? {
        DiscordApplicationCatalog.application(id: customDiscordApplicationID, in: discordApplications)?.name
    }

    /// Loads Discord's detectable applications from disk cache and refreshes from Discord when
    /// missing, stale, or explicitly requested.
    func ensureDiscordApplicationsLoaded(forceRefresh: Bool = false) {
        let cacheURL = service.paths.discordApplicationsCache
        if !discordCatalogLoadedFromCache {
            discordCatalogLoadedFromCache = true
            if let cached = DiscordApplicationCatalog.loadCache(from: cacheURL) {
                discordApplications = cached.applications
                discordCatalogFetchedAt = cached.fetchedAt
            }
        }
        let isStale = discordCatalogFetchedAt.map {
            Date().timeIntervalSince($0) > DiscordApplicationCatalog.cacheLifetime
        } ?? true
        guard forceRefresh || discordApplications.isEmpty || isStale else { return }
        guard discordCatalogTask == nil else { return }

        isLoadingDiscordApplications = true
        discordApplicationsError = nil
        discordCatalogTask = Task { @MainActor in
            defer {
                isLoadingDiscordApplications = false
                discordCatalogTask = nil
            }
            do {
                let apps = try await Task.detached(priority: .utility) {
                    let fetched = try await DiscordApplicationCatalog.fetch()
                    try? DiscordApplicationCatalog.saveCache(fetched, to: cacheURL)
                    return fetched
                }.value
                discordApplications = apps
                discordCatalogFetchedAt = Date()
                discordApplicationsError = nil
                if automaticDiscordApplicationID { refreshDiscord() }
            } catch {
                discordApplicationsError = error.localizedDescription
            }
        }
    }

    /// A program was started from FineWine: it is what is being played in its prefix until
    /// nothing runs there any more.
    private func notePlaying(_ program: Program, in prefix: Prefix) {
        playing[prefix.id] = (program.name, Date())
        refreshDiscord()
        guard discordTimer == nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.refreshDiscord() }
        }
        RunLoop.main.add(timer, forMode: .common)
        discordTimer = timer
    }

    /// Works out what is being played now and tells Discord, or clears the activity.
    func refreshDiscord() {
        guard showsDiscordPresence, !discordApplicationID.isEmpty, !playing.isEmpty else {
            discord.show(game: nil, since: nil, others: 0, applicationID: "")
            activeDiscordApplicationName = nil
            if playing.isEmpty { discordTimer?.invalidate(); discordTimer = nil }
            if !showsDiscordPresence || discordApplicationID.isEmpty { discordState = .idle }
            return
        }
        if automaticDiscordApplicationID { ensureDiscordApplicationsLoaded() }
        let sessions = playing
        let known = prefixes
        let service = UncheckedBox(service)
        let automatic = automaticDiscordApplicationID
        let fallbackID = discordApplicationID
        Task { @MainActor in
            // Which sessions still have something running, and what: a launcher may have
            // started the game and gone.
            let current = await Task.detached(priority: .utility) {
                () -> [(id: UUID, game: String, since: Date, executables: [String], steamAppID: String?)] in
                sessions.compactMap { id, session in
                    guard let prefix = known.first(where: { $0.id == id }) else { return nil }
                    let running = service.value.runningProgramNames(in: prefix)
                    let executables = service.value.runningExecutableNames(in: prefix)
                    // a program takes a while to appear after it is started
                    if running.isEmpty {
                        guard Date().timeIntervalSince(session.since) < 60 else { return nil }
                        let plannedExe = prefix.metadata.programs.first { $0.name == session.name }?.windowsPath
                        return (id, session.name, session.since, plannedExe.map { [$0] } ?? [], prefix.metadata.steamAppID)
                    }
                    guard let game = DiscordPresence.game(started: session.name, running: running,
                                                          listed: prefix.metadata.programs.map(\.name)) else { return nil }
                    return (id, game, session.since, executables, prefix.metadata.steamAppID)
                }
            }.value
            for id in sessions.keys where !current.contains(where: { $0.id == id }) {
                // only forget a session nobody restarted meanwhile
                if playing[id]?.since == sessions[id]?.since { playing[id] = nil }
            }
            guard let latest = current.max(by: { $0.since < $1.since }) else {
                discord.show(game: nil, since: nil, others: 0, applicationID: "")
                activeDiscordApplicationName = nil
                discordTimer?.invalidate(); discordTimer = nil
                return
            }
            let applicationID: String
            if automatic {
                let matched = DiscordApplicationCatalog.match(
                    in: discordApplications,
                    game: latest.game,
                    executableNames: latest.executables,
                    steamAppID: latest.steamAppID
                )
                applicationID = matched?.id ?? Self.builtInDiscordApplicationID
                activeDiscordApplicationName = matched?.name
            } else {
                applicationID = fallbackID
                activeDiscordApplicationName = customDiscordApplicationID.isEmpty
                    ? nil
                    : DiscordApplicationCatalog.application(id: customDiscordApplicationID, in: discordApplications)?.name
            }
            discord.show(game: latest.game, since: latest.since, others: current.count - 1, applicationID: applicationID)
        }
    }

    // MARK: Starting Wine ahead of time

    /// Whether Wine may be started ahead of time in a prefix (see `LaunchPlanner.startsWineAhead`).
    func allowsWineAhead(_ prefix: Prefix) -> Bool {
        guard let runtime = try? service.runtime(for: prefix) else { return false }
        return LaunchPlanner.startsWineAhead(in: prefix, runtime: runtime)
    }

    private var wineAheadTask: Task<Void, Never>?

    /// Starts Wine in the selected prefix once the selection has stayed on it for a moment, so
    /// that going through the list does not start it in every prefix on the way.
    func scheduleWineAhead(for prefixID: UUID?, after delay: TimeInterval = 1.5) {
        wineAheadTask?.cancel()
        guard let prefixID else { return }
        wineAheadTask = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, selection == prefixID, let prefix = prefix(prefixID),
                  allowsWineAhead(prefix), busy[prefixID] == nil, copies[prefixID] == nil,
                  // Wine keeps files in the prefix open, and a drive in use cannot be ejected:
                  // on a drive Wine stays ready only after a program the user started.
                  !isExternalVolume(url: prefix.directory),
                  (running[prefixID] ?? []).isEmpty, !alive.contains(prefixID),
                  FileManager.default.fileExists(atPath: prefix.directory.path) else { return }
            let service = UncheckedBox(service)
            let started = await Task.detached(priority: .utility) { service.value.startWineAhead(in: prefix) }.value
            if started { warmPrefixes.insert(prefixID) }
        }
    }

    /// Ends Wine in the prefixes it was started ahead of time in that run no program, as
    /// FineWine quits: it would otherwise stay up to two minutes after.
    func endWineStartedAhead(except kept: Set<UUID> = []) async {
        let warm = prefixes.filter { warmPrefixes.contains($0.id) && !kept.contains($0.id) }
        guard !warm.isEmpty else { return }
        let service = UncheckedBox(service)
        await Task.detached(priority: .userInitiated) {
            for prefix in warm { service.value.endWineStartedAhead(in: prefix) }
        }.value
        warmPrefixes.subtract(warm.map(\.id))
    }

    /// Ends Wine that runs no program in the given prefixes, whether FineWine started it ahead
    /// of time or not: for before a runtime is replaced or removed, which a server of the old
    /// files would outlive.
    func endIdleWine(in some: [Prefix]) async {
        guard !some.isEmpty else { return }
        let service = UncheckedBox(service)
        await Task.detached(priority: .userInitiated) {
            for prefix in some { service.value.endWineStartedAhead(in: prefix) }
        }.value
        warmPrefixes.subtract(some.map(\.id))
    }

    // MARK: Quitting

    /// Decides whether FineWine may quit. With nothing running it may. Otherwise the user is
    /// shown what is running and asked; on a yes every program is asked to close, and what has
    /// not closed after five seconds is ended. Returns false when the user said no.
    func confirmQuit() async -> Bool {
        let all = prefixes
        let service = UncheckedBox(service)
        let runningNow = await Task.detached(priority: .userInitiated) {
            all.compactMap { prefix -> (Prefix, [String])? in
                let names = service.value.runningProgramNames(in: prefix)
                return names.isEmpty ? nil : (prefix, names)
            }
        }.value
        await endWineStartedAhead(except: Set(runningNow.map(\.0.id)))
        guard !runningNow.isEmpty else { return true }

        let count = runningNow.reduce(0) { $0 + $1.1.count }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1 ? tr("dialog.quit_title_single")
                                       : tr("dialog.quit_title_multiple", count)
        let list = runningNow.map { prefix, names in
            names.count == 1 && names[0] == prefix.name ? "•  \(prefix.name)"
                                                        : "•  \(prefix.name): " + names.joined(separator: ", ")
        }.joined(separator: "\n")
        alert.informativeText = tr("dialog.quit_info", list)
        alert.addButton(withTitle: tr("dialog.close_and_quit"))
        alert.addButton(withTitle: tr("app.cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let token = StatusSplash.shared.show(title: tr("splash.quitting_title"),
                                             message: count == 1 ? tr("splash.closing_single") : tr("splash.closing_multiple", count))
        let toClose = runningNow.map(\.0)
        _ = await Task.detached(priority: .userInitiated) {
            service.value.closeEverything(in: toClose, grace: 5).map(\.id)
        }.value
        StatusSplash.shared.hide(token)
        running.removeAll()
        return true
    }

    func wineboot(_ action: WinebootAction, in prefix: Prefix, status: String) async {
        _ = await work(on: prefix.id, status, failure: tr("dialog.wine_problem"), splash: true) {
            try $0.runWineboot(action, in: prefix)
        }
    }

    // MARK: Steam

    /// Goes up when the Steam tool is installed or removed, so the settings read it again.
    @Published var steamRevision = 0
    @Published var steamBusy = false

    var steamClient: SteamClient { .standard() }
    var steamTool: SteamTool { SteamTool(client: steamClient) }
    var steamRuntime: WineRuntime? { service.steamRuntime() }

    /// Installs the tool in Steam's tools folder and gets Valve's client files ready, so the
    /// first game does not have to wait for them.
    func installSteamTool() {
        let tool = steamTool, client = steamClient, page = steamSettingsPage
        let valve = ValveClientFiles(directory: service.paths.valveClientFiles)
        let app = Bundle.main.bundleURL
        steamBusy = true
        Task {
            let failure: String? = await Task.detached(priority: .userInitiated) {
                do {
                    try tool.install(app: app)
                    // FineWine's settings on each game's Steam page, where NotProton can show them.
                    page.installIfSupported()
                    try valve.ensure(adoptingFrom: client.valveFileSources)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            steamBusy = false
            steamRevision += 1
            if let failure { alert = AppAlert(title: tr("steam.err_install_title"), message: failure) }
        }
    }

    func removeSteamTool() {
        do { try steamTool.remove() }
        catch { show(error, title: tr("steam.err_remove_title")) }
        // NotProton's page has no FineWine to set settings for any more.
        try? steamSettingsPage.remove()
        steamRevision += 1
    }

    /// Sets the Steam game to `tool` (nil: Steam's default) and starts it from Steam. Steam keeps
    /// the choice only if it is closed while the choice is written, so a running Steam is quit
    /// with its own Quit first; starting the game opens it again.
    func playInSteam(appID: String, tool: String?) {
        let choice = SteamToolChoice(client: steamClient)
        steamBusy = true
        Task {
            defer { steamBusy = false; steamRevision += 1 }
            if choice.tool(for: appID) != tool {
                for steam in NSRunningApplication.runningApplications(withBundleIdentifier: SteamToolChoice.steamBundleID) {
                    steam.terminate()
                }
                // Steam saves its settings while it quits, which takes a few seconds.
                for _ in 0..<60 where SteamToolChoice.steamIsRunning() { try? await Task.sleep(for: .seconds(1)) }
                do { try choice.set(tool, for: appID) }
                catch { show(error, title: tr("steam.choice_err_title")); return }
            }
            if let url = URL(string: "steam://run/\(appID)"), !NSWorkspace.shared.open(url) {
                alert = AppAlert(title: tr("steam.choice_err_title"), message: tr("steam.err_open_steam"))
            }
        }
    }

    /// FineWine's rows on NotProton's settings page in Steam.
    var steamSettingsPage: NotProtonSettingsPage { NotProtonSettingsPage(client: steamClient) }

    // MARK: Programs and shortcuts

    func addProgram(_ program: Program, to prefix: Prefix) {
        do { replace(try service.addProgram(program, to: prefix)) }
        catch { show(error, title: tr("dialog.err_prog_add")) }
    }

    func update(_ program: Program, in prefix: Prefix) {
        var updated = prefix
        guard let index = updated.metadata.programs.firstIndex(where: { $0.id == program.id }) else { return }
        updated.metadata.programs[index] = program
        do {
            try service.prefixes.save(updated)
            replace(updated)
            // Keep the shortcut's name in step with the program's.
            if program.shortcutPath != nil { createShortcut(for: program.id, in: updated) }
        } catch { show(error, title: tr("dialog.err_prog_save")); return }
        // GLDirect's files beside the program: placed when the choice was turned on, taken
        // away when it was turned off.
        do { try service.syncGLDirect(for: program.id, in: updated) }
        catch { show(error, title: tr("dialog.err_gldirect")) }
    }

    func removeProgram(_ program: Program, from prefix: Prefix) {
        do { replace(try service.removeProgram(id: program.id, from: prefix)) }
        catch { show(error, title: tr("dialog.err_prog_remove")) }
    }

    @discardableResult
    func findInstalledPrograms(in prefix: Prefix, quietly: Bool = false) -> Int {
        // A prefix on a runner lists the programs its VM has, which may start the VM: only
        // when asked, in its own sheet.
        if isOnRunner(prefix) {
            if !quietly { runnerProgramsRequest = RunnerProgramsRequest(id: prefix.id) }
            return 0
        }
        do {
            let result = try service.importDiscoveredPrograms(into: prefix)
            replace(result.prefix)
            if !quietly, result.added == 0 {
                alert = AppAlert(title: tr("dialog.no_new_programs_title"),
                                 message: tr("dialog.no_new_programs_msg"))
            }
            return result.added
        } catch {
            show(error, title: tr("dialog.err_prefix_search"))
            return 0
        }
    }

    /// Goes up whenever a shortcut app is made again, so views showing its icon read it again.
    @Published var iconRevision = 0

    func createShortcut(for programID: UUID, in prefix: Prefix) {
        do {
            let updated = try service.createShortcut(for: programID, in: prefix)
            replace(updated)
            // An ad-hoc signature keeps macOS from treating the generated app as damaged.
            iconRevision += 1
            if let path = updated.program(id: programID)?.shortcutPath {
                let sign = Process()
                sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                sign.arguments = ["--force", "--sign", "-", path]
                sign.standardOutput = FileHandle.nullDevice
                sign.standardError = FileHandle.nullDevice
                try? sign.run()
            }
        } catch { show(error, title: tr("dialog.err_shortcut_make")) }
    }

    func removeShortcut(for programID: UUID, in prefix: Prefix) {
        do { replace(try service.removeShortcut(for: programID, in: prefix)) }
        catch { show(error, title: tr("dialog.err_shortcut_remove")) }
    }

    // MARK: Launching

    private func track(_ pid: Int32, in prefixID: UUID) {
        running[prefixID, default: []].insert(pid)
    }

    private func exitHandler(prefixID: UUID, pidBox: PIDBox, then: (@MainActor @Sendable () -> Void)? = nil) -> @Sendable (Int32) -> Void {
        { _ in
            Task { @MainActor in
                if let pid = pidBox.pid { AppModel.shared.running[prefixID]?.remove(pid) }
                then?()
            }
        }
    }

    /// Looks for programs that have appeared in a prefix since it was last looked at, lists
    /// them, and gives each a Mac app: what a Windows installer does with shortcuts, done the
    /// Mac way. Run when an installer finishes, and when any program does, because launchers
    /// install games and make their shortcuts long after their own installer has gone.
    func adoptNewPrograms(in prefixID: UUID) {
        guard let current = prefix(prefixID) else { return }
        let before = Set(current.metadata.programs.map(\.id))
        findInstalledPrograms(in: current, quietly: true)
        let added = prefix(prefixID)?.metadata.programs.filter { !before.contains($0.id) } ?? []
        nameAfterInstalledPrograms(prefixID, added: added)
        for program in added {
            if let prefix = prefix(prefixID) { createShortcut(for: program.id, in: prefix) }
        }
    }

    /// The status window for something that is being started in a prefix. The token it
    /// returns ends it when the program ends before showing a window.
    private func startingStatus(_ name: String, icon: NSImage? = nil, in prefix: Prefix) -> UUID? {
        let updating = (try? service.runtime(for: prefix)).map {
            StartupStatus.prefixNeedsWineUpdate(prefix: prefix.directory, runtimeRoot: $0.root)
        } ?? false
        return StatusSplash.shared.showLaunch(title: tr("splash.starting_program", name), icon: icon, updatingPrefix: updating)
    }

    func launch(_ program: Program, in prefix: Prefix, memoryTrace: Bool = false) {
        // A program needs the Mac more than shader preparation does.
        ShaderPreparationScheduler.shared.stop()
        // A game of a prefix the Steam tool made is started by Steam, which hands it back to
        // FineWine with its bridge: started here directly, it has no Steam to talk to. Its
        // folders have Steam's permission, not FineWine's.
        if !memoryTrace, let url = service.steamLaunchURL(for: program, in: prefix) {
            if !NSWorkspace.shared.open(url) {
                show(FineWineError(tr("steam.err_open_steam")), title: tr("dialog.err_prog_start", program.name))
            }
            return
        }
        // The Mac folders the prefix links to: macOS asks FineWine, before the program starts.
        Task {
            // A prefix on an older FineWine runtime is offered the newest one first.
            let prefix = await offerRuntimeUpgrade(for: prefix)
            guard let ready = await MacFolderPermissions.shared.prepare(toStart: program.name, in: prefix),
                  let current = ready.program(id: program.id) else { return }
            start(current, in: ready, memoryTrace: memoryTrace)
        }
    }

    /// Asks, before a program starts, whether a prefix on an older FineWine runtime (one kept
    /// from an earlier FineWine, or one downloaded from an older release) should move to the
    /// runtime inside the app (`RuntimeUpgrade`). "Don't ask again" is kept for that prefix only
    /// (`PrefixMetadata.neverAskToUpgradeRuntime`). Not asked while the prefix runs programs:
    /// its runtime cannot change then. Returns the prefix as it is afterwards.
    func offerRuntimeUpgrade(for prefix: Prefix) async -> Prefix {
        guard (running[prefix.id] ?? []).isEmpty,
              let newer = RuntimeUpgrade.offer(for: prefix.metadata, among: runtimes),
              let current = runtime(for: prefix) else { return prefix }
        let alert = NSAlert()
        alert.messageText = tr("runtime_upgrade.title", prefix.name)
        alert.informativeText = tr("runtime_upgrade.message", current.name, newer.name)
        alert.addButton(withTitle: tr("runtime_upgrade.upgrade"))
        alert.addButton(withTitle: tr("runtime_upgrade.keep"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("runtime_upgrade.dont_ask")
        NSApp.activate()
        let upgrade = alert.runModal() == .alertFirstButtonReturn
        let neverAsk = alert.suppressionButton?.state == .on
        if upgrade {
            await apply(prefix.metadata.settings, runtimeID: newer.id, profileID: prefix.metadata.profileID, to: prefix)
        }
        if neverAsk { setAsksToUpgradeRuntime(false, for: self.prefix(prefix.id) ?? prefix) }
        return self.prefix(prefix.id) ?? prefix
    }

    /// Whether FineWine offers this prefix a newer runtime at a program's start.
    func setAsksToUpgradeRuntime(_ asks: Bool, for prefix: Prefix) {
        guard prefix.metadata.neverAskToUpgradeRuntime == asks else { return }
        var updated = prefix
        updated.metadata.neverAskToUpgradeRuntime = !asks
        do {
            try service.prefixes.save(updated)
            replace(updated)
        } catch { show(error, title: tr("dialog.err_settings_save")) }
    }

    private func start(_ program: Program, in prefix: Prefix, memoryTrace: Bool) {
        let box = PIDBox()
        let prefixID = prefix.id
        // The icon of the program's shortcut app, when it has one: that is the program's own.
        let icon = program.shortcutPath.flatMap { FileManager.default.fileExists(atPath: $0) ? NSWorkspace.shared.icon(forFile: $0) : nil }
        // On a runner the program's window is in the VM, not a Wine window: the runner's own
        // loading window (`runnerEvents`) is shown while the VM gets ready.
        let onRunner = isOnRunner(prefix)
        let status = onRunner ? nil : startingStatus(program.name, icon: icon, in: prefix)
        do {
            let pid = try service.launch(programID: program.id, in: prefix, memoryTrace: memoryTrace,
                                         runnerEvents: onRunner ? runnerEvents(starting: program.name) : nil, onExit: exitHandler(prefixID: prefix.id, pidBox: box) {
                StatusSplash.shared.hide(status)
                AppModel.shared.adoptNewPrograms(in: prefixID)
            })
            box.pid = pid
            track(pid, in: prefix.id)
            if allowsWineAhead(prefix) { warmPrefixes.insert(prefix.id) }
            notePlaying(program, in: prefix)
        } catch {
            StatusSplash.shared.hide(status)
            show(error, title: tr("dialog.err_prog_start", program.name))
        }
    }

    /// Opens a Wine tool. If the Mac's appearance has changed since the prefix was last styled
    /// (light to dark, or a new accent colour), the styling is brought up to date first so the
    /// tool opens matching the Mac.
    func open(_ tool: WineTool, in prefix: Prefix) async {
        var current = prefix
        let appearance = currentAppearance
        if service.needsAppearanceRefresh(prefix, current: appearance),
           prefix.metadata.settings == prefix.metadata.appliedSettings {
            let refreshed = await work(on: prefix.id, tr("splash.matching_appearance"),
                                       failure: tr("dialog.err_appearance_update"), splash: true) {
                try $0.applySettings(to: prefix, appearance: appearance)
            }
            if let refreshed { replace(refreshed); current = refreshed }
        }
        launch(tool, in: current)
    }

    func launch(_ tool: WineTool, in prefix: Prefix) {
        let box = PIDBox()
        let onRunner = isOnRunner(prefix)
        let status = onRunner ? nil : startingStatus(tool.displayName, in: prefix)
        do {
            let pid = try service.launch(tool: tool, in: prefix,
                                         runnerEvents: onRunner ? runnerEvents(starting: tool.displayName) : nil, onExit: exitHandler(prefixID: prefix.id, pidBox: box) {
                StatusSplash.shared.hide(status)
            })
            box.pid = pid
            track(pid, in: prefix.id)
        } catch {
            StatusSplash.shared.hide(status)
            show(error, title: tr("dialog.err_prog_start", tool.displayName))
        }
    }

    /// Runs an installer, then looks for the programs it added.
    func runInstaller(_ url: URL, in prefix: Prefix) {
        // A 32-bit installer made with NSIS is carried out by FineWine itself, as before. Any
        // other 32-bit program is run when the prefix's runtime can run 32-bit programs, and
        // explained when it cannot.
        // In a VM, Windows itself runs any installer.
        if isOnRunner(prefix) { return startInstaller(url, in: prefix) }
        if WindowsExecutable.is32BitProgram(url) {
            let runsIt = (try? service.runtime(for: prefix))?.runs32BitPrograms == true
            if !runsIt || NSISArchive.isNSISInstaller(url) { return install32Bit(url, in: prefix) }
        }
        startInstaller(url, in: prefix)
    }

    /// Starts the installer as a Windows program.
    private func startInstaller(_ url: URL, in prefix: Prefix) {
        let box = PIDBox()
        let prefixID = prefix.id
        let onRunner = isOnRunner(prefix)
        let status = onRunner ? nil : startingStatus(url.deletingPathExtension().lastPathComponent, in: prefix)
        do {
            let pid = try service.launch(executable: url, in: prefix,
                                         runnerEvents: onRunner ? runnerEvents(starting: url.lastPathComponent) : nil, onExit: exitHandler(prefixID: prefixID, pidBox: box) {
                StatusSplash.shared.hide(status)
                AppModel.shared.adoptNewPrograms(in: prefixID)
            })
            box.pid = pid
            track(pid, in: prefix.id)
        } catch {
            StatusSplash.shared.hide(status)
            show(error, title: tr("dialog.err_prog_start", url.lastPathComponent))
        }
    }

    /// Most installers are 32-bit, whatever they install. One made with NSIS is carried out by
    /// FineWine itself, from the script inside it; if that fails and the runtime runs 32-bit
    /// programs, the installer is started instead. With a runtime that cannot run 32-bit
    /// programs, any other installer is explained to the user.
    private func install32Bit(_ url: URL, in prefix: Prefix) {
        let name = url.deletingPathExtension().lastPathComponent
        guard NSISArchive.isNSISInstaller(url) else {
            alert = AppAlert(title: tr("dialog.32bit_title", url.lastPathComponent),
                             message: tr("dialog.32bit_msg"))
            openMainWindow()
            return
        }
        let prefixID = prefix.id
        Task { @MainActor in
            busy[prefixID] = tr("splash.installing")
            let token = StatusSplash.shared.show(title: tr("splash.installing_program", prefix.name),
                                                 message: tr("splash.reading_installer"))
            let service = UncheckedBox(service)
            let outcome: Result<(prefix: Prefix, report: NSISInstallReport), Error> = await Task.detached(priority: .userInitiated) {
                Result { try service.value.installNSIS(url, in: prefix) { stage in
                    Task { @MainActor in StatusSplash.shared.update(token, message: stage) }
                } }
            }.value
            busy[prefixID] = nil
            switch outcome {
            case .failure(let error):
                StatusSplash.shared.hide(token)
                // A runtime that runs 32-bit programs lets the installer do the work itself.
                if let current = self.prefix(prefixID),
                   (try? self.service.runtime(for: current))?.runs32BitPrograms == true {
                    startInstaller(url, in: current)
                    return
                }
                alert = AppAlert(title: tr("dialog.32bit_install_failed_title", name),
                                 message: tr("dialog.32bit_install_failed_msg", error.localizedDescription))
                openMainWindow()
            case .success(let result):
                let before = Set(prefix.metadata.programs.map(\.id))
                replace(result.prefix)
                let added = result.prefix.metadata.programs.filter { !before.contains($0.id) }
                nameAfterInstalledPrograms(prefixID, added: added)
                for program in added {
                    if let current = self.prefix(prefixID) { createShortcut(for: program.id, in: current) }
                }
                let installed = self.prefix(prefixID)?.name ?? prefix.name
                StatusSplash.shared.update(token, message: added.isEmpty
                    ? tr("splash.installed_no_programs")
                    : tr("splash.installed_success"))
                StatusSplash.shared.retitle(token, tr("splash.installed_title", installed))
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                StatusSplash.shared.hide(token)
                if added.isEmpty { show(prefixID: prefixID) }
            }
        }
    }

    /// Handles a `finewine://` link from a shortcut app.
    func handle(_ url: URL) {
        guard let link = LaunchURL(url: url) else { return }
        reload()
        switch link {
        case .launch(let prefixID, let programID):
            guard let prefix = prefix(prefixID), let program = prefix.program(id: programID) else {
                // A prefix on a drive that is unplugged: say which drive to connect.
                if let away = disconnectedPrefixes.first(where: { $0.prefix.id == prefixID }) {
                    alert = AppAlert(title: tr("drive.not_connected_title", away.drive.name),
                                     message: tr("drive.not_connected_msg", away.prefix.name, away.drive.name))
                    openMainWindow()
                    return
                }
                alert = AppAlert(title: tr("dialog.dead_shortcut_title"),
                                 message: tr("dialog.dead_shortcut_msg"))
                openMainWindow()
                return
            }
            launch(program, in: prefix)
            if alert != nil { openMainWindow() }
        case .show(let prefixID, let section):
            show(prefixID: prefixID, section: section)
        }
    }

    /// Brings the manager window forward on one prefix, optionally on a particular tab.
    func show(prefixID: UUID, section: String? = nil) {
        selection = prefixID
        // "" goes to the prefix without changing its section.
        requestedSection = section ?? ""
        openMainWindow()
    }

    // MARK: Runtimes

    func addRuntime(from folder: URL) {
        do {
            // A folder with a runtime.json is a packaged FineWine runtime and is copied in;
            // any other Wine folder is used where it is.
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(RuntimeStore.manifestName).path) {
                try service.runtimes.installManaged(from: folder)
            } else {
                try service.runtimes.addExternal(folder)
            }
            reload()
        } catch { show(error, title: tr("dialog.err_runtime_add")) }
    }

    func remove(_ runtime: WineRuntime) {
        // Wine that stays ready runs the runtime's files: it is ended first, where no program runs.
        let using = prefixes.filter { (try? service.runtime(for: $0))?.id == runtime.id }
        Task { @MainActor in
            await endIdleWine(in: using)
            removeNow(runtime)
        }
    }

    private func removeNow(_ runtime: WineRuntime) {
        do {
            switch runtime.kind {
            case .managed: try service.runtimes.removeManaged(id: runtime.id)
            case .external: try service.runtimes.removeExternal(runtime.folder)
            case .bundled: break   // part of the app; the list offers no way to remove it
            }
            reload()
        } catch { show(error, title: tr("dialog.err_runtime_remove")) }
    }

    func prefixesUsing(_ runtime: WineRuntime) -> [Prefix] {
        prefixes.filter { $0.metadata.runtimeID == runtime.id }
    }

    /// The name of the drive or disk where a file or folder is stored ("This Mac", or the drive's name).
    func volumeName(for url: URL) -> String {
        guard let volume = service.prefixes.drives.volumes.volume(containing: url) else {
            return tr("drive.this_mac")
        }
        return volume.isInternal ? tr("drive.this_mac") : volume.name
    }

    /// Whether a URL is located on an external drive.
    func isExternalVolume(url: URL) -> Bool {
        guard let volume = service.prefixes.drives.volumes.volume(containing: url) else { return false }
        return !volume.isInternal
    }

    /// Whether the status window is shown while prefixes are set up and programs start.
    var showsStatusWindow: Bool {
        get { StatusSplash.shared.isEnabled }
        set {
            objectWillChange.send()
            StatusSplash.shared.isEnabled = newValue
        }
    }

    // MARK: Opening files from Finder

    private static let openedFilePolicyKey = "OpenedFilePolicy"

    /// What happens to a file opened from outside any prefix: a prefix of its own, made without
    /// asking, or a question.
    var openedFilePolicy: OpenedFilePolicy {
        get { UserDefaults.standard.string(forKey: Self.openedFilePolicyKey).flatMap(OpenedFilePolicy.init) ?? .autoCreate }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.openedFilePolicyKey)
        }
    }

    /// Names of prefixes that are being made for opened files, so that two files opened at
    /// once don't get the same name.
    private var pendingPrefixNames: [String] = []
    /// Prefixes made for an opened file whose name was only guessed from the file's name. Once
    /// the installer has finished, such a prefix is named after what it installed.
    private var guessedPrefixNames: [UUID: String] = [:]

    /// Gives a prefix with a guessed name the name of what was installed into it, unless the
    /// user has renamed it meanwhile or nothing recognisable was installed.
    private func nameAfterInstalledPrograms(_ prefixID: UUID, added: [Program]) {
        guard let guessed = guessedPrefixNames.removeValue(forKey: prefixID),
              let prefix = prefix(prefixID), prefix.name == guessed,
              let found = InstallName.installedName(programs: added.map { ($0.name, $0.windowsPath) }) else { return }
        let name = InstallName.unique(found, among: prefixes.filter { $0.id != prefixID }.map(\.name))
        guard name != prefix.name, let renamed = try? service.prefixes.rename(prefix, to: name) else { return }
        replace(renamed)
    }

    /// Runs a Windows executable or installer opened from Finder: straight away when it lives
    /// in a prefix; otherwise in a new prefix named after it, or wherever the user says,
    /// depending on `openedFilePolicy`.
    func open(executable url: URL) {
        reload()
        switch WindowsExecutable.route(for: url, prefixes: prefixes) {
        case .unsupported:
            alert = AppAlert(title: tr("dialog.cant_open_title", url.lastPathComponent),
                             message: tr("dialog.cant_open_msg"))
            openMainWindow()
        case .run(let prefix):
            runInstaller(url, in: prefix)
            if alert != nil { openMainWindow() }
        case .needsPrefix, .choose:
            let hint = InstallName.prefixHint(for: url, existing: prefixes.map(\.name) + pendingPrefixNames)
            let name = hint.name
            if openedFilePolicy == .autoCreate {
                run(url, inNewPrefixNamed: name, renameAfterInstall: !hint.isFromInstaller)
            } else {
                switch Panels.choosePrefix(for: url, newPrefixName: name, from: prefixes, preselected: selection) {
                case .none: return
                case .new: run(url, inNewPrefixNamed: name, renameAfterInstall: !hint.isFromInstaller)
                case .existing(let prefix):
                    runInstaller(url, in: prefix)
                    if alert != nil { openMainWindow() }
                }
            }
        }
    }

    /// Makes a prefix for an opened file, with the first usable runtime (the built-in one when
    /// the app has it), and runs the file in it. No window is opened for this: the program's
    /// own window is what the user is waiting for. The menu bar panel, and the manager window
    /// if it happens to be open, say what is being set up; only a failure opens the manager.
    private func run(_ url: URL, inNewPrefixNamed name: String, renameAfterInstall: Bool) {
        guard let runtime = usableWineRuntimes.first else {
            alert = AppAlert(title: tr("dialog.no_runtime_title"),
                             message: tr("dialog.no_runtime_msg", url.lastPathComponent))
            openMainWindow()
            return
        }
        pendingPrefixNames.append(name)
        Task { @MainActor in
            settingUpPrefixName = name
            // What a game needs is applied by itself (GameFixes), from the programs the
            // installer leaves in the prefix: nothing depends on the installer's name.
            let created = await createPrefix(name: name, runtime: runtime)
            pendingPrefixNames.removeAll { $0 == name }
            settingUpPrefixName = pendingPrefixNames.first
            guard created, let prefix = prefixes.first(where: { $0.name == name }) else {
                openMainWindow()      // the reason is in an alert, which the manager window shows
                return
            }
            selection = prefix.id
            if renameAfterInstall { guessedPrefixNames[prefix.id] = name }
            runInstaller(url, in: prefix)
            if alert != nil { openMainWindow() }
        }
    }

    // MARK: File association

    private static let previousHandlersKey = "PreviousExecutableHandlers"

    private var executableTypes: [UTType] {
        WindowsExecutable.typeIdentifiers.compactMap { UTType($0) }
    }

    private func isFineWine(_ app: URL?) -> Bool {
        app?.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
    }

    /// Whether double-clicking a Windows executable opens FineWine.
    var opensWindowsExecutables: Bool {
        guard let exe = UTType(WindowsExecutable.exeTypeIdentifier) else { return false }
        return isFineWine(NSWorkspace.shared.urlForApplication(toOpen: exe))
    }

    /// The app that opens `.exe` files now, for showing in Settings.
    var currentExecutableHandlerName: String? {
        guard let exe = UTType(WindowsExecutable.exeTypeIdentifier),
              let app = NSWorkspace.shared.urlForApplication(toOpen: exe) else { return nil }
        return FileManager.default.displayName(atPath: app.path)
    }

    /// Makes FineWine the default app for Windows executables, or hands them back to the app
    /// that had them before. macOS has no way to leave a file type with no default, so when
    /// nothing had them before, turning this off can only explain how to pick another app.
    func setOpensWindowsExecutables(_ enabled: Bool) async {
        let defaults = UserDefaults.standard
        var previous = defaults.dictionary(forKey: Self.previousHandlersKey) as? [String: String] ?? [:]
        do {
            if enabled {
                for type in executableTypes {
                    let current = NSWorkspace.shared.urlForApplication(toOpen: type)
                    if let current, !isFineWine(current) { previous[type.identifier] = current.path }
                    try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
                }
                defaults.set(previous, forKey: Self.previousHandlersKey)
            } else {
                var unrestored = false
                for type in executableTypes where isFineWine(NSWorkspace.shared.urlForApplication(toOpen: type)) {
                    if let path = previous[type.identifier], FileManager.default.fileExists(atPath: path) {
                        try await NSWorkspace.shared.setDefaultApplication(at: URL(fileURLWithPath: path), toOpen: type)
                    } else {
                        unrestored = true
                    }
                }
                if unrestored {
                    alert = AppAlert(title: tr("dialog.choose_another_app_title"),
                                     message: tr("dialog.choose_another_app_msg"))
                }
            }
        } catch {
            show(error, title: tr("dialog.err_default_app"))
        }
        objectWillChange.send()
    }

    // MARK: Login item

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { show(error, title: tr("dialog.err_login_setting")) }
        objectWillChange.send()
    }
}

/// Carries a value the compiler can't prove is safe to send across threads. `PrefixService` only
/// reads immutable configuration and talks to the file system, so sharing it is fine.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Lets an exit handler learn the pid of the process it belongs to, which is only known after
/// the handler has been handed over.
final class PIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int32?
    var pid: Int32? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

// MARK: - Profiles

extension AppModel {
    /// Saves `settings` as a new profile, asking for its name. With `prefix`, that prefix is
    /// marked as using it. Returns the profile, or nil when cancelled or it failed.
    @discardableResult
    func saveProfile(_ settings: PrefixSettings, suggestedName: String, markingPrefix prefix: Prefix? = nil) -> SettingsProfile? {
        guard let name = Panels.askForName(title: tr("profile.save_title"),
                                           current: service.profiles.availableName(suggestedName),
                                           action: tr("profile.save_action"),
                                           placeholder: tr("profile.name_placeholder"), allowUnchanged: true) else { return nil }
        do {
            let profile = try service.profiles.save(SettingsProfile(name: name, settings: settings))
            if let prefix {
                var updated = prefix
                updated.metadata.profileID = profile.id
                try service.prefixes.save(updated)
                replace(updated)
            }
            profiles = service.profiles.list()
            return profile
        } catch {
            show(error, title: tr("profile.err_save"))
            return nil
        }
    }

    /// Reads the profiles again (files may have been added to the Profiles folder by hand).
    func reloadProfiles() {
        profiles = service.profiles.list()
    }

    /// A copy of the profile under a new name ("Name copy", or with a number if that is taken).
    func duplicateProfile(_ profile: SettingsProfile) {
        let name = service.profiles.availableName(tr("profile.copy_name", profile.name))
        do { try service.profiles.save(SettingsProfile(name: name, settings: profile.settings)) }
        catch { show(error, title: tr("profile.err_save")) }
        profiles = service.profiles.list()
    }

    /// Replaces the profile's settings with `settings`.
    func updateProfile(_ profile: SettingsProfile, with settings: PrefixSettings) {
        var changed = profile
        changed.settings = settings
        do { try service.profiles.save(changed) } catch { show(error, title: tr("profile.err_save")) }
        profiles = service.profiles.list()
    }

    func renameProfile(_ profile: SettingsProfile) {
        guard let name = Panels.askForName(title: tr("profile.rename_title", profile.name), current: profile.name) else { return }
        var changed = profile
        changed.name = name
        do { try service.profiles.save(changed) } catch { show(error, title: tr("profile.err_save")) }
        profiles = service.profiles.list()
    }

    /// Deletes the profile after asking. Prefixes that use it keep their settings.
    func deleteProfile(_ profile: SettingsProfile) {
        guard Panels.confirm(title: tr("profile.delete_title", profile.name), message: tr("profile.delete_msg"),
                             action: tr("app.delete")) else { return }
        do { try service.profiles.delete(id: profile.id) } catch { show(error, title: tr("profile.err_delete")) }
        profiles = service.profiles.list()
    }

    /// Writes the profile to a `.finewine` file the user picks, to share it.
    func exportProfile(_ profile: SettingsProfile) {
        guard let url = Panels.saveProfileFile(suggestedName: profile.name) else { return }
        do { try service.profiles.export(profile, to: url) } catch { show(error, title: tr("profile.err_export")) }
    }

    /// Asks for `.finewine` files and adds their profiles.
    func importProfiles() {
        for url in Panels.chooseProfileFiles() { importProfile(from: url) }
    }

    /// Adds the profile in a `.finewine` file (from the import panel, or opened from Finder).
    func importProfile(from url: URL) {
        do {
            let profile = try service.profiles.importProfile(from: url)
            profiles = service.profiles.list()
            alert = AppAlert(title: tr("profile.imported_title"), message: tr("profile.imported", profile.name))
            openMainWindow()
        } catch {
            show(error, title: tr("profile.err_import"))
        }
    }
}

enum Panels {
    /// Asks for a name in a small dialog. Nil when cancelled or left empty.
    /// `allowUnchanged` accepts the suggested name as it is (for a new thing, not a rename).
    @MainActor static func askForName(title: String, current: String, action: String? = nil, placeholder: String? = nil,
                                      allowUnchanged: Bool = false) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: current)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: action ?? tr("app.rename"))
        alert.addButton(withTitle: tr("app.cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || (name == current && !allowUnchanged) ? nil : name
    }

    /// Asks before something that cannot be undone.
    @MainActor static func confirm(title: String, message: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: tr("app.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks for an installer or other Windows executable.
    @MainActor static func chooseExecutable(in directory: URL? = nil, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.allowedContentTypes = ["exe", "msi", "bat"].compactMap { .init(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        panel.directoryURL = directory
        return panel.runModal() == .OK ? panel.url : nil
    }

    enum PrefixChoice {
        case new
        case existing(Prefix)
    }

    /// Asks where a file opened from Finder should run: in a new prefix with the given name
    /// (the first choice, and the one selected), or in one that exists. Returns `nil` on Cancel.
    @MainActor static func choosePrefix(for file: URL, newPrefixName: String, from prefixes: [Prefix],
                                        preselected: UUID?) -> PrefixChoice? {
        let alert = NSAlert()
        alert.messageText = tr("dialog.run_with_finewine_title", file.lastPathComponent)
        alert.informativeText = tr("dialog.run_with_finewine_msg")
        alert.addButton(withTitle: tr("dialog.run_btn"))
        alert.addButton(withTitle: tr("app.cancel"))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26), pullsDown: false)
        // Items are added one by one: addItems(withTitles:) drops titles that repeat.
        popup.menu?.addItem(NSMenuItem(title: tr("dialog.new_prefix_popup", newPrefixName), action: nil, keyEquivalent: ""))
        if !prefixes.isEmpty { popup.menu?.addItem(.separator()) }
        for prefix in prefixes {
            let item = NSMenuItem(title: prefix.name, action: nil, keyEquivalent: "")
            item.representedObject = prefix.id
            popup.menu?.addItem(item)
        }
        popup.selectItem(at: 0)
        alert.accessoryView = popup
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard let id = popup.selectedItem?.representedObject as? UUID,
              let prefix = prefixes.first(where: { $0.id == id }) else { return .new }
        return .existing(prefix)
    }

    /// Asks for a file to take a program's icon from: a picture, or a Windows program,
    /// library or `.ico` with an icon in it.
    @MainActor static func chooseIcon(in directory: URL? = nil, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.allowedContentTypes = [.image, .icns, .ico] + ["exe", "dll"].compactMap { .init(filenameExtension: $0) }
        panel.canChooseDirectories = false
        panel.directoryURL = directory
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Asks where to write a shared profile.
    @MainActor static func saveProfileFile(suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.message = tr("profile.export_message")
        panel.nameFieldStringValue = suggestedName + "." + ProfileStore.fileExtension
        panel.allowedContentTypes = [UTType(exportedAs: ProfileStore.typeIdentifier, conformingTo: .json)]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Asks for shared profiles to add.
    @MainActor static func chooseProfileFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.message = tr("profile.import_message")
        panel.allowedContentTypes = [UTType(exportedAs: ProfileStore.typeIdentifier, conformingTo: .json)]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor static func chooseFolder(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
