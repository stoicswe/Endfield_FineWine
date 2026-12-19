import SwiftUI
import AppKit
import FineWineCore

struct FineWineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @StateObject private var l10n = LanguageManager.shared
    @AppStorage(AccentPalette.defaultsKey) private var accentPalette = AccentPalette.wine.rawValue

    var body: some Scene {
        // FineWine lives in the menu bar; the window below is opened from it when needed.
        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(l10n)
                .environment(\.layoutDirection, l10n.layoutDirection)
                .environment(\.locale, Locale(identifier: l10n.activeLanguageCode))
                .tint(Look.accent)
        } label: {
            MenuBarLabel()
                .environmentObject(model)
                .environmentObject(l10n)
                .environment(\.layoutDirection, l10n.layoutDirection)
                .environment(\.locale, Locale(identifier: l10n.activeLanguageCode))
        }
        .menuBarExtraStyle(.window)

        Window("FineWine", id: "main") {
            MainWindow()
                .environmentObject(model)
                .environmentObject(l10n)
                .environment(\.layoutDirection, l10n.layoutDirection)
                .environment(\.locale, Locale(identifier: l10n.activeLanguageCode))
                .tint(Look.accent)
        }
        .defaultSize(width: 980, height: 680)
        .windowToolbarStyle(.unified)
        // SwiftUI shows a window scene whenever the app is handed a file or a link. Opening a
        // Windows program, or a shortcut app's finewine:// link, must not bring the manager up:
        // the delegate handles those, and the manager is opened only when there is a reason.
        .handlesExternalEvents(matching: [])
        // SwiftUI lists every Window scene in the Window menu; FineWine's own Window items
        // (Prefix Manager and the utility windows) stand in for those entries.
        .commandsRemoved()
        .commands {
            FineWineCommands()
        }

        // An update of FineWine itself: what is new, and the download and installation.
        Window(l10n.tr("update.window_title"), id: "update") {
            UpdateWindow()
                .environmentObject(model)
                .environmentObject(l10n)
                .environment(\.layoutDirection, l10n.layoutDirection)
                .environment(\.locale, Locale(identifier: l10n.activeLanguageCode))
                .tint(Look.accent)
        }
        .defaultSize(width: 640, height: 560)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Window(CrossOverTool.bottleSettings.title, id: "bottle-settings") {
            CrossOverToolsView(tool: .bottleSettings).tint(Look.accent)
        }
        .defaultSize(width: 640, height: 570)
        .windowResizability(.contentMinSize)
        // Not a window for opened files or links (see the manager window).
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Window(CrossOverTool.efmi.title, id: "efmi-tools") {
            CrossOverToolsView(tool: .efmi).tint(Look.accent)
        }
        .defaultSize(width: 640, height: 570)
        .windowResizability(.contentMinSize)
        // Not a window for opened files or links (see the manager window).
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Window(CrossOverTool.notProton.title, id: "notproton-tools") {
            CrossOverToolsView(tool: .notProton).tint(Look.accent)
        }
        .defaultSize(width: 640, height: 510)
        .windowResizability(.contentMinSize)
        // Not a window for opened files or links (see the manager window).
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Window(CrossOverTool.metalHUD.title, id: "metal-hud") {
            CrossOverToolsView(tool: .metalHUD).tint(Look.accent)
        }
        .defaultSize(width: 640, height: 460)
        .windowResizability(.contentMinSize)
        // Not a window for opened files or links (see the manager window).
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(l10n)
                .environment(\.layoutDirection, l10n.layoutDirection)
                .environment(\.locale, Locale(identifier: l10n.activeLanguageCode))
                .tint(Look.accent)
        }
    }
}

/// Commands for macOS menu bar (Language switching).
/// What the manager window offers the menu bar: the prefix it shows and its actions. Nil while
/// the manager is not the focused window, which greys the menu items out.
struct ShellActions {
    var prefix: Prefix?
    var section: PrefixSection
    var isHome: Bool
    var layout: String
    let goHome: () -> Void
    let show: (PrefixSection) -> Void
    let openPanel: (ShellPanel) -> Void
    let newPrefix: () -> Void
    let importBottle: () -> Void
    let setLayout: (String) -> Void
    let find: () -> Void
}

extension FocusedValues {
    @Entry var shellActions: ShellActions?
}

/// FineWine's menus, arranged as Mac apps arrange theirs: making things in File, Find in Edit,
/// sections and layout in View, the shown prefix's actions in Prefix, the utility windows in
/// Window, and Help. Check for Updates sits under About; Settings and Quit are the system's.
struct FineWineCommands: Commands {
    @ObservedObject private var l10n = LanguageManager.shared
    @ObservedObject private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.shellActions) private var shell

    /// The prefix shown in the manager, as the model has it now.
    private var prefix: Prefix? { shell?.prefix.flatMap { model.prefix($0.id) } }
    private var idle: Bool { prefix.map { model.busy[$0.id] == nil } ?? false }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(l10n.tr("update.check_menu")) {
                Task { await UpdateModel.shared.check(manual: true) }
            }
        }

        // File
        CommandGroup(replacing: .newItem) {
            Button(l10n.tr("shell.add_prefix") + "…") { shell?.newPrefix() }
                .keyboardShortcut("n")
                .disabled(shell == nil || model.usableRuntimes.isEmpty)
            Button(l10n.tr("menu_bar.add_new")) { shell?.openPanel(.addNew) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(shell == nil)
            Divider()
            Button(l10n.tr("context.run_installer")) {
                guard let prefix, let url = Panels.chooseExecutable(message: l10n.tr("dialog.choose_executable", prefix.name)) else { return }
                model.runInstaller(url, in: prefix)
            }
            .keyboardShortcut("o")
            .disabled(!idle)
            Button(l10n.tr("bottle.import_btn")) { shell?.importBottle() }
                .disabled(shell == nil || model.usableRuntimes.isEmpty)
        }

        // Edit: Find searches the window (the text-editing submenus are of no use in this app,
        // and their own ⌘F would shadow this one).
        CommandGroup(replacing: .textEditing) {
            Button(l10n.tr("menu_bar.find")) { shell?.find() }
                .keyboardShortcut("f")
                .disabled(shell == nil)
        }

        // View: the sidebar cannot be hidden, so its item is replaced by the window's pages.
        CommandGroup(replacing: .sidebar) {
            Button(l10n.tr("shell.home")) { shell?.goHome() }
                .keyboardShortcut("0")
                .disabled(shell == nil)
            ForEach(Array(PrefixSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { shell?.show(section) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(shell?.prefix == nil)
            }
            Divider()
            Picker(l10n.tr("shell.layout"), selection: Binding(get: { shell?.layout ?? "list" }, set: { shell?.setLayout($0) })) {
                Text(l10n.tr("menu_bar.as_list")).tag("list")
                Text(l10n.tr("menu_bar.as_grid")).tag("grid")
            }
            .pickerStyle(.inline)
            .disabled(shell == nil)
            Divider()
        }

        // Prefix: what is done to the prefix shown, as its right-click menu offers it.
        CommandMenu(l10n.tr("menu_bar.prefix")) {
            Button(l10n.tr("detail.add_program")) {
                guard let prefix, let url = Panels.chooseExecutable(in: prefix.driveC, message: l10n.tr("dialog.choose_program_in_prefix")) else { return }
                model.addProgram(Program(name: url.deletingPathExtension().lastPathComponent,
                                         windowsPath: WindowsPath.windowsPath(for: url, inPrefix: prefix.directory)), to: prefix)
            }
            .disabled(!idle)
            Button(l10n.tr("context.find_programs")) { if let prefix { model.findInstalledPrograms(in: prefix) } }
                .disabled(!idle)
            Divider()
            Button(l10n.tr("menu_bar.tools_panel")) { shell?.openPanel(.tools) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(prefix == nil)
            Menu(l10n.tr("context.wine_tools")) {
                ForEach(WineTool.allCases) { tool in
                    Button(tool.displayName) { if let prefix { Task { await model.open(tool, in: prefix) } } }
                }
            }
            .disabled(!idle)
            Divider()
            Button(l10n.tr("tools.restart_win_btn")) {
                if let prefix { Task { await model.wineboot(.restart, in: prefix, status: l10n.tr("splash.restarting_windows")) } }
            }
            .disabled(!idle)
            Button(l10n.tr("tools.update_prefix_btn")) {
                if let prefix { Task { await model.wineboot(.update, in: prefix, status: l10n.tr("splash.updating")) } }
            }
            .disabled(!idle)
            Button(l10n.tr("context.shut_down")) { if let prefix { Task { await model.shutDown(prefix) } } }
                .disabled(!idle || !(prefix.map(model.isRunning) ?? false))
            Button(l10n.tr("context.force_shut_down")) { if let prefix { Task { await model.forceShutDown(prefix) } } }
                .keyboardShortcut(.escape, modifiers: [.command, .option, .shift])
                .disabled(!idle)
            Divider()
            Button(l10n.tr("context.rename")) {
                if let prefix, let name = Panels.askForName(title: l10n.tr("dialog.rename_title", prefix.name), current: prefix.name) {
                    model.rename(prefix, to: name)
                }
            }
            .disabled(!idle)
            Button(l10n.tr("context.duplicate")) { if let prefix { Task { await model.duplicate(prefix) } } }
                .keyboardShortcut("d")
                .disabled(!idle)
            // Menu-bar commands get no environment objects, and MoveDestinations reads the
            // model from the environment: without this the Prefix menu traps when it is built.
            Menu(l10n.tr("move.menu")) { if let prefix { MoveDestinations(prefix: prefix).environmentObject(model) } }
                .disabled(!idle || (prefix.map(model.isRunning) ?? true))
            Button(l10n.tr("snapshot.take_now")) { if let prefix { Task { await model.takeSnapshot(of: prefix) } } }
                .disabled(!idle || (prefix.map(model.isRunning) ?? true))
            Button(l10n.tr("profile.save_from_prefix")) {
                if let prefix { model.saveProfile(prefix.metadata.settings, suggestedName: prefix.name, markingPrefix: prefix) }
            }
            .disabled(!idle)
            Divider()
            Button(l10n.tr("app.show_in_finder")) { if let prefix { NSWorkspace.shared.activateFileViewerSelecting([prefix.directory]) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(prefix == nil)
            Button(l10n.tr("context.show_drive_c")) { if let prefix { NSWorkspace.shared.open(prefix.driveC) } }
                .disabled(prefix == nil)
            Button(l10n.tr("context.show_logs")) {
                guard let prefix else { return }
                let logs = model.service.logFile(for: prefix, name: "x").deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                NSWorkspace.shared.open(logs)
            }
            .disabled(prefix == nil)
            Button(l10n.tr("context.collect_logs")) { if let prefix { Task { await model.collectLogs(for: prefix) } } }
                .disabled(prefix == nil)
            Divider()
            Button(l10n.tr("context.delete")) {
                guard let prefix, Panels.confirm(title: l10n.tr("context.delete_confirm_title", prefix.name),
                                                 message: l10n.tr("context.delete_confirm_msg"),
                                                 action: l10n.tr("context.delete_action")) else { return }
                Task { await model.delete(prefix) }
            }
            .disabled(!idle)
        }

        // Window: FineWine's utility windows, above the list of open windows.
        CommandGroup(before: .windowList) {
            Button(l10n.tr("menu_bar.prefix_manager")) { model.openMainWindow() }
                .keyboardShortcut("0", modifiers: [.command, .shift])
            Divider()
            Button(CrossOverTool.bottleSettings.title) { openWindow(id: "bottle-settings"); NSApp.activate() }
            Button(CrossOverTool.efmi.title) { openWindow(id: "efmi-tools"); NSApp.activate() }
            Button(CrossOverTool.notProton.title) { openWindow(id: "notproton-tools"); NSApp.activate() }
            Button(CrossOverTool.metalHUD.title) { openWindow(id: "metal-hud"); NSApp.activate() }
            Divider()
        }

        // Help: FineWine has no help book, so the empty Help item is replaced.
        CommandGroup(replacing: .help) {
            Button(l10n.tr("menu.donate")) { NSWorkspace.shared.open(Links.wineDonate) }
        }
    }
}

/// The menu bar icon. It is the one view that exists for the app's whole life, so it also gives
/// the model a way to open the main window.
struct MenuBarLabel: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        icon
            .accessibilityLabel("FineWine")
            .onAppear {
                model.openMainWindow = {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                UpdateModel.shared.openUpdateWindow = {
                    openWindow(id: "update")
                    NSApp.activate()
                }
                UpdateModel.shared.start()
                // First run: nothing to launch yet, so start in the manager. Not when FineWine was
                // started to open a file, though: that file is about to get a prefix by itself,
                // and the manager would only be in the way. The check waits a moment because the
                // file arrives just after launch.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if model.prefixes.isEmpty, !model.wasAskedToOpenSomething { model.openMainWindow() }
                }
            }
    }
}

extension MenuBarLabel {
    /// The wine glass from the app's resources, drawn as a template so the menu bar colours it
    /// for light, dark and tinted bars. Falls back to a system symbol when the app is run
    /// outside its bundle (`swift run`).
    static let glass: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg"),
              let image = NSImage(contentsOf: url), image.size.height > 0 else { return nil }
        let height: CGFloat = 18
        image.size = NSSize(width: (image.size.width / image.size.height * height).rounded(), height: height)
        image.isTemplate = true
        return image
    }()

    @ViewBuilder var icon: some View {
        if let glass = Self.glass {
            Image(nsImage: glass)
        } else {
            Image(systemName: "wineglass")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Started by opening a file or a finewine:// link, as opposed to being started itself.
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenDocuments) || event.eventID == AEEventID(kAEGetURL) {
            MainActor.assumeIsolated { AppModel.shared.wasAskedToOpenSomething = true }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { AppModel.shared.wasAskedToOpenSomething = true }
        Task { @MainActor in
            for url in urls {
                // Files come from Finder ("Open With", or a double-click once FineWine is the
                // default app for them); finewine:// links come from shortcut apps.
                // A .finewine file is a shared profile: it is added to the profiles.
                if url.isFileURL, url.pathExtension.lowercased() == ProfileStore.fileExtension {
                    AppModel.shared.importProfile(from: url)
                } else if url.isFileURL { AppModel.shared.open(executable: url) } else { AppModel.shared.handle(url) }
            }
        }
    }

    // Quitting, however it was asked for (the power button, Command-Q, logging out): if
    // programs are running the user is asked first, and they are closed before FineWine goes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The updater has asked already and closed the programs.
        if MainActor.assumeIsolated({ AppModel.shared.quittingForUpdate }) { return .terminateNow }
        Task { @MainActor in
            let quit = await AppModel.shared.confirmQuit()
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    // Closing the manager window leaves FineWine running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Opening FineWine again (Finder, Launchpad, Spotlight) while it runs shows the manager.
    // Without this nothing visible happens, and on a Mac with a notch the menu bar item can be
    // hidden behind it, so the app looks like it does not open. `hasVisibleWindows` is not used:
    // the menu bar item counts as a visible window, so it is true even with the manager closed.
    // Opening the manager when it is already open only brings it to the front.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        MainActor.assumeIsolated { AppModel.shared.openMainWindow() }
        return true
    }
}
