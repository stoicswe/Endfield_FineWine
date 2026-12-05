import AppKit
import Foundation
import notify
import UserNotifications
import FineWineCore

/// macOS privacy for the Mac folders a prefix links its Windows folders to (`MacFolderAccess`).
///
/// - Before a program FineWine starts itself, the first time: one alert says why games use
///   these folders, then macOS asks (with the reasons in Info.plist). Asking from here, not
///   from inside a game, means the answer comes when the user can understand the question.
/// - Whenever FineWine has been refused a folder: an alert with the two ways out, opening
///   Files & Folders in System Settings or keeping that Windows folder inside the prefix, or
///   starting anyway (and, if ticked, not asking again for that prefix).
/// - Whenever the runtime reports a refusal (runtime patch 0118, also for games Steam starts):
///   a notification with the same two ways out.
@MainActor
final class MacFolderPermissions {
    static let shared = MacFolderPermissions()

    private static let explainedKey = "MacFoldersExplained"
    private static let ignoredKey = "MacFolderRefusalsIgnored"
    private static let category = "MAC_FOLDER_REFUSED"
    private static let openSettingsAction = "OPEN_PRIVACY_SETTINGS"
    private static let keepAction = "KEEP_IN_PREFIX"
    private var token: Int32 = NOTIFY_TOKEN_INVALID

    // MARK: Before a start

    /// Checks the folders a program in the prefix will see. Returns the prefix to start it in
    /// (changed when a folder is now kept inside it), or nil when the user cancelled.
    func prepare(toStart name: String, in prefix: Prefix) async -> Prefix? {
        var prefix = prefix
        let linked = MacFolderAccess.linkedFolders(in: prefix.directory)
        guard !linked.isEmpty else { return prefix }

        let defaults = UserDefaults.standard
        var explained = Set(defaults.stringArray(forKey: Self.explainedKey) ?? [])
        let unexplained = linked.filter { !explained.contains($0.rawValue) }
        if !unexplained.isEmpty {
            let alert = NSAlert()
            alert.messageText = tr("macfolder.explain_title", Self.list(unexplained))
            alert.informativeText = tr("macfolder.explain_body", name, Self.list(unexplained))
            alert.addButton(withTitle: tr("macfolder.continue"))
            alert.addButton(withTitle: tr("macfolder.keep_button"))
            alert.addButton(withTitle: tr("app.cancel"))
            NSApp.activate()
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn:
                for folder in unexplained { prefix = keep(folder, in: prefix) }
            default: return nil
            }
            explained.formUnion(unexplained.map(\.rawValue))
            defaults.set(Array(explained).sorted(), forKey: Self.explainedKey)
        }

        var ignored = Set(defaults.stringArray(forKey: Self.ignoredKey) ?? [])
        for folder in MacFolderAccess.linkedFolders(in: prefix.directory) {
            let url = folder.macURL()
            // The first time, macOS shows its prompt now and this waits for the answer.
            let access = await Task.detached { MacFolderAccess.access(to: url) }.value
            guard access == .refused, !ignored.contains("\(prefix.id.uuidString):\(folder.rawValue)") else { continue }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = tr("macfolder.refused_title", folder.displayName)
            alert.informativeText = tr("macfolder.refused_body", name, folder.displayName)
            alert.addButton(withTitle: tr("macfolder.open_settings"))
            alert.addButton(withTitle: tr("macfolder.keep_button"))
            alert.addButton(withTitle: tr("macfolder.start_anyway"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = tr("macfolder.dont_ask_prefix")
            NSApp.activate()
            let answer = alert.runModal()
            if alert.suppressionButton?.state == .on {
                ignored.insert("\(prefix.id.uuidString):\(folder.rawValue)")
                defaults.set(Array(ignored).sorted(), forKey: Self.ignoredKey)
            }
            switch answer {
            case .alertFirstButtonReturn:
                Self.openPrivacySettings()
                return nil
            case .alertSecondButtonReturn:
                prefix = keep(folder, in: prefix)
            default: break
            }
        }
        return prefix
    }

    /// Keeps a Windows folder inside the prefix, now and from then on, and saves that.
    @discardableResult
    func keep(_ folder: ProtectedMacFolder, in prefix: Prefix) -> Prefix {
        var updated = prefix
        if !updated.metadata.settings.foldersKeptInPrefix.contains(folder) {
            updated.metadata.settings.foldersKeptInPrefix.append(folder)
        }
        // Done straight away, so it counts as applied: no Apply button for it.
        if var applied = updated.metadata.appliedSettings, !applied.foldersKeptInPrefix.contains(folder) {
            applied.foldersKeptInPrefix.append(folder)
            updated.metadata.appliedSettings = applied
        }
        MacFolderAccess.keepInPrefix(folder, prefix: prefix.directory)
        do {
            try AppModel.shared.service.prefixes.save(updated)
            AppModel.shared.replace(updated)
        } catch {
            AppModel.shared.show(error, title: tr("macfolder.err_keep", folder.displayName))
        }
        return updated
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(MacFolderAccess.privacySettingsURL)
    }

    private static func list(_ folders: [ProtectedMacFolder]) -> String {
        ListFormatter.localizedString(byJoining: folders.map(\.displayName))
    }

    // MARK: Refusals the runtime reports

    /// Listens for runtime patch 0118's notification, and picks up what was reported while the
    /// app was not running.
    func start() {
        let keep = UNNotificationAction(identifier: Self.keepAction, title: tr("macfolder.keep_button"))
        let open = UNNotificationAction(identifier: Self.openSettingsAction, title: tr("macfolder.open_settings"), options: [.foreground])
        AppNotifications.shared.register(UNNotificationCategory(identifier: Self.category, actions: [open, keep], intentIdentifiers: [])) { response in
            MacFolderPermissions.shared.answer(response)
        }
        if token == NOTIFY_TOKEN_INVALID {
            notify_register_dispatch(MacFolderAccess.refusedNotification, &token, DispatchQueue.main) { _ in
                MainActor.assumeIsolated { MacFolderPermissions.shared.collectRefusals() }
            }
        }
        collectRefusals()
    }

    func collectRefusals() {
        for prefix in AppModel.shared.prefixes {
            let refusals = MacFolderAccess.takeRefusals(in: prefix.directory)
            var folders: [ProtectedMacFolder] = []
            for folder in refusals.compactMap(\.folder) where !folders.contains(folder) { folders.append(folder) }
            let drives = refusals.filter { $0.folder == nil && $0.path.hasPrefix("/Volumes/") }
            guard !folders.isEmpty || !drives.isEmpty else { continue }
            notify(prefix: prefix, folders: folders, drive: drives.first?.path)
        }
    }

    private func notify(prefix: Prefix, folders: [ProtectedMacFolder], drive: String?) {
        // FineWine asks for the folder for what it starts itself; a game started by Steam (or
        // by anything else) has that app's permission.
        let startedHere = !(AppModel.shared.running[prefix.id] ?? []).isEmpty
        let content = UNMutableNotificationContent()
        if folders.isEmpty, let drive {
            content.title = tr("macfolder.notify_drive_title", prefix.name)
            content.body = tr(startedHere ? "macfolder.notify_drive_body_here" : "macfolder.notify_drive_body_other",
                              (drive as NSString).pathComponents.dropFirst(2).first ?? drive)
        } else {
            content.title = tr("macfolder.notify_title", prefix.name, Self.list(folders))
            content.body = tr(startedHere ? "macfolder.notify_body_here" : "macfolder.notify_body_other", Self.list(folders))
            content.userInfo = ["prefix": prefix.id.uuidString, "folders": folders.map(\.rawValue)]
        }
        content.categoryIdentifier = Self.category
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(identifier: "mac-folder-\(prefix.id.uuidString)", content: content, trigger: nil))
        }
    }

    private func answer(_ response: UNNotificationResponse) {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case Self.openSettingsAction:
            Self.openPrivacySettings()
        case Self.keepAction:
            guard let id = (info["prefix"] as? String).flatMap(UUID.init),
                  var prefix = AppModel.shared.prefixes.first(where: { $0.id == id }) else { return }
            for folder in ((info["folders"] as? [String]) ?? []).compactMap(ProtectedMacFolder.init(rawValue:)) {
                prefix = keep(folder, in: prefix)
            }
        default:
            if let id = (info["prefix"] as? String).flatMap(UUID.init) { AppModel.shared.show(prefixID: id) }
            else { AppModel.shared.openMainWindow() }
        }
    }
}
