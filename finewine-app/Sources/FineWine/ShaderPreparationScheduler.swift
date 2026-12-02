import AppKit
import Foundation
import IOKit.ps
import Metal
import UserNotifications
import FineWineCore

/// Runs shader preparation and the shared shader lists for the app (see `ShaderPreparation`).
///
/// Preparing is careful with the Mac: it starts only when the Mac is on power, nobody has used
/// keyboard or mouse for `idleNeeded`, no program of any prefix runs, the Mac is not hot and Low
/// Power Mode is off; and it stops as soon as one of those is no longer so. It only builds what
/// is not already in Metal's cache on this Mac (the lists' "warm" record), so after a game has run
/// here there is nothing to do until macOS is updated, the caches are cleared or another Mac's
/// lists are taken in.
///
/// The shared lists: this Mac's finished lists go up when their game is not running; lists of
/// another Mac that this one does not have, made with the same driver build, are offered (a
/// notification, and in Settings) and only taken in when the user says so.
@MainActor
final class ShaderPreparationScheduler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = ShaderPreparationScheduler()

    /// What preparing is doing, for Settings.
    @Published private(set) var status = ""
    /// Lists another Mac shared, by prefix, waiting for the user.
    @Published private(set) var offers: [UUID: ShaderListSync.Offer] = [:]

    let idleNeeded: TimeInterval = 600
    private var timer: Timer?
    private var watch: Timer?
    private var job: Process?
    private var jobPrefix: UUID?
    private var turn = 0
    private static let offersShownKey = "ShaderListOffersShown"
    private static let category = "SHADER_LISTS"
    private static let importAction = "IMPORT"

    func start() {
        guard timer == nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let take = UNNotificationAction(identifier: Self.importAction, title: tr("shaderprep.notify_import"))
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [take], intentIdentifiers: [])])
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            Task { @MainActor in ShaderPreparationScheduler.shared.tick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.tick() }
    }

    // MARK: Conditions

    var onPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPMACPowerKey
    }

    var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    var anythingRuns: Bool {
        let model = AppModel.shared
        return model.runningCount > 0 || !model.alive.isEmpty || model.prefixes.contains { model.isRunning($0) }
    }

    var mayPrepare: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return ShaderPreparation.prepares && onPower && idleSeconds >= idleNeeded && !anythingRuns
            && (thermal == .nominal || thermal == .fair) && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    // MARK: Work

    private func store(for prefix: Prefix) -> ShaderRecipeStore {
        ShaderRecipeStore(root: ShaderPreparation.recipesDirectory(inPrefix: prefix.directory))
    }

    private lazy var stamp: String = {
        ShaderPreparation.stamp(osBuild: ShaderPreparation.osBuild, gpuName: MTLCreateSystemDefaultDevice()?.name ?? "?")
    }()

    func tick() {
        if ShaderPreparation.syncs { syncLists() }
        guard job == nil, mayPrepare else {
            if !ShaderPreparation.prepares { status = "" }
            return
        }
        // One prefix at a time, taking turns, and only one that has something cold.
        let prefixes = AppModel.shared.prefixes.filter { FileManager.default.fileExists(atPath: store(for: $0).root.path) }
        guard !prefixes.isEmpty else { return }
        for i in 0..<prefixes.count {
            let prefix = prefixes[(turn + i) % prefixes.count]
            let cold = store(for: prefix).coldRecipes(stamp: stamp)
            guard let setting = cold.first?.setting else { continue }
            turn = (turn + i + 1) % prefixes.count
            run(prefix: prefix, setting: setting, count: cold.filter { $0.setting == setting }.count)
            return
        }
        status = tr("shaderprep.status_ready")
    }

    private func run(prefix: Prefix, setting: ShaderRecipeStore.Setting, count: Int) {
        guard let exe = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = exe
        let threads = max(1, HostMachine.performanceCores / 2)
        process.arguments = ["--prepare-shaders", store(for: prefix).root.path, setting.cacheFolder, String(threads),
                             setting.resourceFolder ?? "-", setting.modulesPath ?? "-"]
        process.qualityOfService = .background
        let log = AppModel.shared.service.logFile(for: prefix, name: "shader preparation")
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) {
            process.standardOutput = handle
            process.standardError = handle
        }
        process.terminationHandler = { _ in
            Task { @MainActor in
                let s = ShaderPreparationScheduler.shared
                s.job = nil
                s.jobPrefix = nil
                s.watch?.invalidate()
                s.watch = nil
                s.status = tr("shaderprep.status_last", prefix.metadata.name, Date().formatted(date: .omitted, time: .shortened))
            }
        }
        do { try process.run() } catch { return }
        job = process
        jobPrefix = prefix.id
        status = tr("shaderprep.status_running", prefix.metadata.name, "\(count)")
        // Stops the moment the Mac is needed again.
        watch = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in
                let s = ShaderPreparationScheduler.shared
                guard let job = s.job, job.isRunning else { return }
                let thermal = ProcessInfo.processInfo.thermalState
                if !ShaderPreparation.prepares || !s.onPower || s.idleSeconds < 5 || s.anythingRuns
                    || thermal == .serious || thermal == .critical {
                    job.terminate()
                }
            }
        }
    }

    /// Stops a running preparation (a game is starting, or the setting went off).
    func stop() { job?.terminate() }

    // MARK: Shared lists

    private func driverBuild(for prefix: Prefix) -> String? {
        guard let runtime = AppModel.shared.runtimes.first(where: { $0.id == prefix.metadata.runtimeID }) ?? AppModel.shared.runtimes.first
        else { return nil }
        return ShaderPreparation.machOUUID(of: runtime.root.appendingPathComponent("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"))
    }

    private func syncLists() {
        guard let cloud = ShaderListSync.defaultCloudRoot() else { return }
        let sync = ShaderListSync(cloudRoot: cloud)
        let machine = ShaderPreparation.machineID
        var shown = UserDefaults.standard.dictionary(forKey: Self.offersShownKey) as? [String: String] ?? [:]
        for prefix in AppModel.shared.prefixes {
            let store = store(for: prefix)
            guard FileManager.default.fileExists(atPath: store.root.path) else { continue }
            let game = sync.gameFolder(for: prefix)
            // A list is still being written while its game runs.
            if !AppModel.shared.isRunning(prefix) { sync.upload(from: store, game: game, machine: machine) }
            guard let driver = driverBuild(for: prefix),
                  let offer = sync.offer(for: store, game: game, machine: machine, driver: driver) else {
                offers[prefix.id] = nil
                continue
            }
            offers[prefix.id] = offer
            let mark = "\(offer.newest)-\(offer.pipelines)"
            if shown[prefix.id.uuidString] != mark {
                shown[prefix.id.uuidString] = mark
                notify(offer, prefix: prefix)
            }
        }
        UserDefaults.standard.set(shown, forKey: Self.offersShownKey)
    }

    private func notify(_ offer: ShaderListSync.Offer, prefix: Prefix) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = tr("shaderprep.notify_title", prefix.metadata.name)
            content.body = tr("shaderprep.notify_body", offer.fromName, "\(offer.pipelines)")
            content.categoryIdentifier = Self.category
            content.userInfo = ["prefix": prefix.id.uuidString]
            center.add(UNNotificationRequest(identifier: "shader-lists-\(prefix.id.uuidString)", content: content, trigger: nil))
        }
    }

    /// Takes another Mac's lists into a prefix; preparing then builds them when the Mac is idle.
    func takeOffer(for prefixID: UUID) {
        guard let prefix = AppModel.shared.prefixes.first(where: { $0.id == prefixID }),
              let offer = offers[prefixID], let cloud = ShaderListSync.defaultCloudRoot() else { return }
        let sync = ShaderListSync(cloudRoot: cloud)
        let store = store(for: prefix)
        try? FileManager.default.createDirectory(at: store.listsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: store.libsDirectory, withIntermediateDirectories: true)
        let taken = sync.take(offer, into: store, game: sync.gameFolder(for: prefix))
        if taken == offer.files.count { offers[prefixID] = nil }
        status = tr("shaderprep.status_taken", "\(offer.pipelines)", prefix.metadata.name)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = (response.notification.request.content.userInfo["prefix"] as? String).flatMap(UUID.init)
        Task { @MainActor in
            if let id {
                if action == ShaderPreparationScheduler.importAction { ShaderPreparationScheduler.shared.takeOffer(for: id) }
                else { AppModel.shared.openMainWindow() }
            }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}
