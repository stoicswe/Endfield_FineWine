import SwiftUI
import AppKit
import FineWineCore

/// The prefix manager: prefixes in the sidebar, the selected one's programs and settings beside it.
struct MainWindow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.openSettings) private var openSettings
    @State private var showingNewPrefix = false
    @State private var showingBottleImport = false
    @State private var showingRegenerateRuntime = false
    /// The profile the New Prefix sheet starts with ("" for FineWine's defaults).
    @State private var newPrefixProfileID = ""
    /// Set by the Profiles manager: the New Prefix sheet opens with it once the manager is closed.
    @State private var pendingNewPrefixProfileID: String?

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            ZStack {
                Backdrop()
                detail
            }
            // A prefix being made for a file opened from Finder: it takes a few seconds before
            // the program appears, and without this nothing would say why.
            .overlay(alignment: .bottom) {
                if let name = model.settingUpPrefixName {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(l10n.tr("menu.setting_up_prefix", name))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .fwGlass(in: Capsule())
                    .padding(.bottom, 18)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .sheet(isPresented: $showingBottleImport) {
            ImportBottleSheet().environmentObject(model)
        }
        .sheet(isPresented: $showingNewPrefix, onDismiss: { newPrefixProfileID = "" }) {
            NewPrefixSheet(profileID: newPrefixProfileID).environmentObject(model)
        }
        .sheet(isPresented: $showingRegenerateRuntime) {
            RegenerateRuntimeSheet().environmentObject(model)
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text(l10n.tr("app.ok"))))
        }
        // While the manager is open FineWine behaves like a regular app (Dock icon, ⌘-Tab);
        // with it closed it goes back to being only a menu bar item.
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            model.reload()
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }

    /// The highlighted row. A prefix can be in more than one group, so rows are told apart by
    /// group as well; `model.selection` stays the prefix that is shown.
    @State private var rowSelection: SidebarRowID?

    private var sidebar: some View {
        let all = model.sidebarGroups
        let visibleGroups = SidebarGrouping.visible(all, hidden: model.hiddenGroups)
        let onlyHidden = SidebarGrouping.prefixesOnlyInHidden(all, hidden: model.hiddenGroups)
        return List(selection: $rowSelection) {
            // Every prefix is in groups that are hidden: say so, rather than an empty list.
            if !visibleGroups.contains(where: { !$0.prefixes.isEmpty }), !onlyHidden.isEmpty {
                allHiddenNotice(count: onlyHidden.count)
                    .selectionDisabled()
            }
            ForEach(visibleGroups) { group in
                Section(isExpanded: expandedBinding(group.id)) {
                    if group.prefixes.isEmpty {
                        // tag groups only: built-in groups without prefixes are not drawn
                        Text(l10n.tr("sidebar.tag_group_empty"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .selectionDisabled()
                    }
                    ForEach(group.prefixes) { prefix in
                        PrefixSidebarRow(prefix: prefix, group: group.id)
                            .tag(SidebarRowID(group: group.id, prefix: prefix.id))
                            .contextMenu { PrefixContextMenu(prefix: prefix) }
                    }
                } header: {
                    SidebarGroupHeader(group: group)
                }
            }
            // Prefixes on drives that are unplugged, until the drive is back (or hidden).
            if model.showsDisconnectedPrefixes, !model.disconnectedPrefixes.isEmpty {
                Section(l10n.tr("drive.not_connected_section")) {
                    ForEach(model.disconnectedPrefixes, id: \.prefix.id) { entry in
                        // Not selectable: the prefix isn't here to show. Its id is a UUID like a
                        // real prefix's, so without this a click selected a prefix that isn't
                        // loaded and emptied the window.
                        DisconnectedPrefixRow(drive: entry.drive, prefix: entry.prefix)
                            .selectionDisabled()
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // A click on a row shows its prefix. A row going away (regrouping) leaves the prefix shown.
        .onChange(of: rowSelection) { _, row in
            if let row, row.prefix != model.selection { model.selection = row.prefix }
        }
        .onChange(of: model.selection) { syncRowSelection(visibleGroups) }
        .onChange(of: visibleGroups) { _, groups in syncRowSelection(groups) }
        .onAppear { syncRowSelection(visibleGroups) }
        .sheet(isPresented: $model.showsTagManager) {
            TagManagerSheet().environmentObject(model)
        }
        .sheet(isPresented: $model.showsProfileManager, onDismiss: {
            // One sheet at a time: the New Prefix sheet follows the manager.
            if let id = pendingNewPrefixProfileID {
                pendingNewPrefixProfileID = nil
                newPrefixProfileID = id
                showingNewPrefix = true
            }
        }) {
            ProfileManagerSheet { profile in pendingNewPrefixProfileID = profile.id }
                .environmentObject(model)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    showingNewPrefix = true
                } label: {
                    // the whole name where the sidebar is wide enough, else the plus alone
                    ViewThatFits(in: .horizontal) {
                        Label(l10n.tr("main.new_prefix"), systemImage: "plus").lineLimit(1).fixedSize()
                        Image(systemName: "plus")
                    }
                }
                .fwButton()
                .help(l10n.tr("main.new_prefix"))
                Button {
                    showingBottleImport = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .fwButton()
                .help(l10n.tr("bottle.import_btn"))
                .disabled(model.usableRuntimes.isEmpty)
                Button {
                    model.showsProfileManager = true
                } label: {
                    Image(systemName: "square.stack.3d.up")
                }
                .fwButton()
                .help(l10n.tr("profile.manager_button"))
                .accessibilityLabel(l10n.tr("profile.manager_button"))
                SidebarGroupsMenu()
                Spacer()
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .fwButton()
                .help(l10n.tr("main.settings_tooltip"))
            }
            .padding(12)
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
    }

    /// Open unless the user collapsed it; remembered across launches.
    private func expandedBinding(_ id: SidebarGroupID) -> Binding<Bool> {
        Binding(get: { !model.collapsedGroups.contains(id) }, set: { expanded in
            if expanded { model.collapsedGroups.remove(id) } else { model.collapsedGroups.insert(id) }
        })
    }

    /// Keeps the highlighted row on the prefix that is shown: in the group the user was in
    /// while that group still has it, else its first visible group. A prefix only in hidden
    /// groups (or no longer listed) gives way to the first prefix shown. Collapsed groups are
    /// left collapsed.
    private func syncRowSelection(_ groups: [SidebarGroup]) {
        guard let selected = model.selection else { rowSelection = nil; return }
        if let row = rowSelection, row.prefix == selected,
           groups.contains(where: { $0.id == row.group && $0.prefixes.contains { $0.id == selected } }) { return }
        if let row = SidebarGrouping.row(for: selected, in: groups, preferring: rowSelection?.group) {
            rowSelection = row
        } else if let first = groups.first(where: { !$0.prefixes.isEmpty })?.prefixes.first {
            // the change of selection calls this again, which highlights its row
            model.selection = first.id
        } else {
            rowSelection = nil
        }
    }

    private func allHiddenNotice(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(l10n.tr("sidebar.all_hidden_title"), systemImage: "eye.slash")
                .font(.callout.weight(.medium))
            Text(count == 1 ? l10n.tr("sidebar.all_hidden_msg_single") : l10n.tr("sidebar.all_hidden_msg", count))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(l10n.tr("sidebar.show_all")) { model.showAllGroups() }
                .fwButton()
                .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var detail: some View {
        if let prefix = model.shownPrefix {
            PrefixDetailView(prefix: prefix).id(prefix.id)
        } else if model.usableRuntimes.isEmpty {
            EmptyState(symbol: "wineglass", title: l10n.tr("main.add_runtime_title"),
                       message: l10n.tr("main.add_runtime_desc")) {
                Button(l10n.tr("runtime_regen.action_btn")) {
                    showingRegenerateRuntime = true
                }
                .fwProminentButton()
                .controlSize(.large)
                Button(l10n.tr("main.add_runtime_btn")) {
                    if let folder = Panels.chooseFolder(message: l10n.tr("dialog.choose_runtime_folder")) { model.addRuntime(from: folder) }
                }
                .fwButton()
            }
        } else {
            EmptyState(symbol: "shippingbox", title: l10n.tr("main.first_prefix_title"),
                       message: l10n.tr("main.first_prefix_desc")) {
                Button(l10n.tr("main.first_prefix_btn")) { showingNewPrefix = true }
                    .fwProminentButton()
                    .controlSize(.large)
                Button(l10n.tr("bottle.import_btn")) { showingBottleImport = true }
                    .fwButton()
            }
        }
    }
}

/// Asks for a name, a profile and where to keep the prefix, then creates it.
struct NewPrefixSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var runtimeID: String?
    /// The profile chosen ("" for FineWine's defaults).
    @State private var profileID: String

    init(profileID: String = "") {
        _profileID = State(initialValue: profileID)
    }
    /// The drive chosen: "" for this Mac, else a volume UUID.
    @State private var driveChoice = ""
    @State private var customFolderURL: URL? = nil
    @State private var volumes: [(volume: VolumeInfo, problem: String?)] = []

    private var profile: SettingsProfile? { model.profiles.first { $0.id == profileID } }
    private var usableVolumes: [VolumeInfo] { volumes.filter { $0.problem == nil }.map(\.volume) }

    private func freeSpace(_ bytes: Int64?) -> String {
        bytes.map { l10n.tr("drive.free", ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)) } ?? ""
    }

    private var driveDetail: String {
        if driveChoice == "__custom__" {
            guard let url = customFolderURL else { return l10n.tr("drive.custom_folder_detail") }
            let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity
            let space = freeSpace(free.map(Int64.init))
            return [l10n.tr("drive.in_folder", url.lastPathComponent), space].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if driveChoice.isEmpty { return l10n.tr("drive.this_mac_detail") }
        guard let volume = usableVolumes.first(where: { $0.uuid == driveChoice }) else { return "" }
        return [l10n.tr("drive.folder_on_drive", volume.name), freeSpace(volume.availableBytes)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var runtime: WineRuntime? { model.usableRuntimes.first { $0.id == runtimeID } ?? model.usableRuntimes.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.tr("sheet.new_prefix_title")).font(.title2.weight(.semibold))

            Card(title: l10n.tr("sheet.name_title"), symbol: "textformat") {
                TextField(l10n.tr("sheet.name_placeholder"), text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            Card(title: l10n.tr("sheet.setup_title"), symbol: "slider.horizontal.3") {
                Row(label: l10n.tr("profile.label"),
                    detail: profile == nil ? l10n.tr("profile.none_detail") : l10n.tr("profile.chosen_detail")) {
                    Picker(l10n.tr("profile.label"), selection: $profileID) {
                        Text(l10n.tr("profile.none")).tag("")
                        if !model.profiles.isEmpty { Divider() }
                        ForEach(model.profiles) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                Row(label: l10n.tr("drive.label"), detail: driveDetail) {
                    Picker(l10n.tr("drive.label"), selection: $driveChoice) {
                        Label(l10n.tr("drive.this_mac"), systemImage: "desktopcomputer").tag("")
                        ForEach(usableVolumes, id: \.root) { volume in
                            Label(volume.name, systemImage: "externaldrive").tag(volume.uuid ?? "")
                        }
                        Divider()
                        Label(customFolderURL != nil ? customFolderURL!.lastPathComponent : l10n.tr("drive.custom_folder"),
                              systemImage: "folder").tag("__custom__")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: driveChoice) { _, newChoice in
                        if newChoice == "__custom__" && customFolderURL == nil {
                            if let folder = Panels.chooseFolder(message: l10n.tr("dialog.choose_prefix_folder")) {
                                customFolderURL = folder
                            } else {
                                driveChoice = ""
                            }
                        }
                    }
                }
                if driveChoice == "__custom__" {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(customFolderURL?.path ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(l10n.tr("app.change")) {
                            if let folder = Panels.chooseFolder(message: l10n.tr("dialog.choose_prefix_folder")) {
                                customFolderURL = folder
                            }
                        }
                        .fwButton()
                        .controlSize(.small)
                    }
                }
                ForEach(volumes.filter { $0.problem != nil }, id: \.volume.root) { entry in
                    Label(entry.problem ?? "", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                if model.usableRuntimes.isEmpty {
                    Label(l10n.tr("sheet.no_runtime_warning"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else {
                    Row(label: l10n.tr("sheet.runtime_label")) {
                        Picker(l10n.tr("sheet.runtime_label"), selection: Binding(get: { runtime?.id }, set: { runtimeID = $0 })) {
                            ForEach(model.usableRuntimes) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }

            HStack {
                if model.isCreatingPrefix {
                    ProgressView().controlSize(.small)
                    Text(l10n.tr("sheet.setting_up_windows")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(l10n.tr("app.cancel")) { dismiss() }
                    .fwButton()
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isCreatingPrefix)
                Button(l10n.tr("app.create")) {
                    guard let runtime else { return }
                    var place = PrefixPlace.thisMac
                    if driveChoice == "__custom__" {
                        guard let folder = customFolderURL else { return }
                        place = .customFolder(folder)
                    } else if !driveChoice.isEmpty {
                        // Makes FineWine/Prefixes on the drive and remembers the drive.
                        guard let volume = usableVolumes.first(where: { $0.uuid == driveChoice }),
                              let chosen = model.useDrive(volume) else { return }
                        place = chosen
                    }
                    Task {
                        if await model.createPrefix(name: name, runtime: runtime, profile: profile, place: place) { dismiss() }
                    }
                }
                .fwProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || runtime == nil || model.isCreatingPrefix || (driveChoice == "__custom__" && customFolderURL == nil))
            }
        }
        .padding(22)
        .frame(width: 480)
        .background { Backdrop() }
        .interactiveDismissDisabled(model.isCreatingPrefix)
        .onAppear {
            volumes = model.candidateVolumes()
            // The default drive, if it is plugged in; this Mac otherwise.
            if case .drive(let uuid) = model.preferredPlace, usableVolumes.contains(where: { $0.uuid == uuid }) {
                driveChoice = uuid
            }
        }
    }
}

/// App-wide settings: the Wine runtimes and whether FineWine starts at login.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @AppStorage(AccentPalette.defaultsKey) private var accentPalette = AccentPalette.wine.rawValue
    @State private var showingRegenerateRuntime = false

    private var discordStatus: String {
        if !model.showsDiscordPresence { return l10n.tr("settings.discord_status_off") }
        if model.discordApplicationID.isEmpty { return l10n.tr("settings.discord_status_needed") }
        switch model.discordState {
        case .idle: return l10n.tr("settings.discord_status_ready")
        case .noDiscord: return l10n.tr("settings.discord_status_not_running")
        case .refused: return l10n.tr("settings.discord_status_refused")
        case .showing(let game): return l10n.tr("settings.discord_status_showing", game)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: l10n.tr("settings.language_card"), symbol: "globe") {
                    Row(label: l10n.tr("settings.language_label")) {
                        Picker(l10n.tr("settings.language_label"), selection: $l10n.selectedLanguage) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                }

                Card(title: "Appearance", symbol: "paintpalette",
                     footnote: "Changes FineWine's background glow, glass tint and prominent buttons. It does not change your macOS accent colour.") {
                    Row(label: "Accent color") {
                        Picker("Accent color", selection: $accentPalette) {
                            ForEach(AccentPalette.allCases) { palette in
                                Label {
                                    Text(palette.name)
                                } icon: {
                                    Circle().fill(palette.swatch).frame(width: 12, height: 12)
                                }
                                .tag(palette.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    HStack(spacing: 8) {
                        Circle().fill(Look.wine).frame(width: 18, height: 18)
                        Text("Preview")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Prominent button") { }
                            .fwProminentButton()
                            .controlSize(.small)
                    }
                }

                Card(title: l10n.tr("settings.runtimes_card"), symbol: "cpu",
                     footnote: l10n.tr("settings.runtimes_footnote")) {
                    if model.runtimes.isEmpty {
                        Text(l10n.tr("settings.no_runtimes")).foregroundStyle(.secondary)
                    }
                    ForEach(model.runtimes) { runtime in
                        RuntimeRow(runtime: runtime)
                        if runtime.id != model.runtimes.last?.id { Divider() }
                    }
                    HStack(spacing: 8) {
                        Button(l10n.tr("runtime_regen.action_btn")) {
                            showingRegenerateRuntime = true
                        }
                        .fwButton()
                        Button(l10n.tr("main.add_runtime_btn")) {
                            if let folder = Panels.chooseFolder(message: l10n.tr("dialog.choose_runtime_folder")) { model.addRuntime(from: folder) }
                        }
                        .fwButton()
                    }
                }

                UpdatesCard()
                ShaderPreparationCard()
                DrivesCard()
                SnapshotsSettingsCard()

                SteamCard()

                Card(title: l10n.tr("settings.discord_card"), symbol: "bubble.left.and.bubble.right",
                     footnote: l10n.tr("settings.discord_footnote")) {
                    Toggle(isOn: Binding(get: { model.showsDiscordPresence }, set: { model.showsDiscordPresence = $0 })) {
                        Text(l10n.tr("settings.discord_toggle_title"))
                        Text(l10n.tr("settings.discord_toggle_desc"))
                    }
                    Divider()
                    Row(label: l10n.tr("settings.discord_app_id"), detail: discordStatus) {
                        TextField(l10n.tr("settings.discord_app_id_placeholder"),
                                  text: Binding(get: { model.customDiscordApplicationID },
                                                set: { model.customDiscordApplicationID = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .labelsHidden()
                    }
                }

                Card(title: l10n.tr("settings.support_card"), symbol: "heart",
                     footnote: l10n.tr("settings.support_footnote")) {
                    Row(label: l10n.tr("settings.donate_row_label"), detail: l10n.tr("settings.donate_row_desc")) {
                        Button(l10n.tr("menu.donate")) { NSWorkspace.shared.open(Links.wineDonate) }
                            .fwProminentButton()
                            .help(l10n.tr("settings.donate_tooltip"))
                    }
                }

                Card(title: l10n.tr("settings.status_card"), symbol: "hourglass") {
                    Toggle(isOn: Binding(get: { model.showsStatusWindow }, set: { model.showsStatusWindow = $0 })) {
                        Text(l10n.tr("settings.status_toggle_title"))
                        Text(l10n.tr("settings.status_toggle_desc"))
                    }
                }

                Card(title: l10n.tr("settings.win_files_card"), symbol: "doc.badge.gearshape",
                     footnote: l10n.tr("settings.win_files_footnote")) {
                    Row(label: l10n.tr("settings.when_opened_label"), detail: l10n.tr("settings.when_opened_desc")) {
                        Picker(l10n.tr("settings.when_opened_label"), selection: Binding(get: { model.openedFilePolicy },
                                                                             set: { model.openedFilePolicy = $0 })) {
                            ForEach(OpenedFilePolicy.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    Divider()
                    Toggle(isOn: Binding(get: { model.opensWindowsExecutables },
                                         set: { enabled in Task { await model.setOpensWindowsExecutables(enabled) } })) {
                        Text(l10n.tr("settings.open_with_finewine_title"))
                        Text(l10n.tr("settings.open_with_finewine_desc"))
                    }
                    if !model.opensWindowsExecutables, let handler = model.currentExecutableHandlerName {
                        Text(l10n.tr("settings.currently_opens_with", handler)).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Card(title: l10n.tr("settings.general_card"), symbol: "gearshape") {
                    Toggle(l10n.tr("settings.login_item"), isOn: Binding(get: { model.launchesAtLogin },
                                                                   set: { model.setLaunchesAtLogin($0) }))
                    Divider()
                    Row(label: l10n.tr("settings.shortcuts_row"), detail: model.service.paths.shortcuts.path) {
                        Button(l10n.tr("app.show_in_finder")) { reveal(model.service.paths.shortcuts) }.fwButton()
                    }
                    Row(label: l10n.tr("settings.prefixes_logs_row"), detail: model.service.paths.root.path) {
                        Button(l10n.tr("app.show_in_finder")) { reveal(model.service.paths.root) }.fwButton()
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 560, height: 560)
        .background { Backdrop() }
        .onAppear { model.reload() }
        // Views read the palette as plain values, so they are told when another is chosen.
        .onChange(of: accentPalette) { _, _ in model.objectWillChange.send() }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text(l10n.tr("app.ok"))))
        }
        .sheet(isPresented: $showingRegenerateRuntime) {
            RegenerateRuntimeSheet().environmentObject(model)
        }
    }

    private func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

private struct RuntimeRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let runtime: WineRuntime
    @State private var confirmingRemoval = false
    @State private var showingMoveSheet = false
    @State private var showingRegenSheet = false

    var body: some View {
        let problems = runtime.problems()
        let users = model.prefixesUsing(runtime)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(runtime.name).fontWeight(.medium)
                    if !runtime.manifest.wineVersion.isEmpty { Pill(text: "Wine \(runtime.manifest.wineVersion)") }
                    if runtime.kind == .external { Pill(text: l10n.tr("settings.external"), symbol: "folder") }
                    if runtime.kind == .bundled { Pill(text: l10n.tr("settings.builtin"), symbol: "shippingbox") }
                    Pill(text: model.volumeName(for: runtime.root),
                         symbol: model.isExternalVolume(url: runtime.root) ? "externaldrive" : "desktopcomputer")
                }
                Text(runtime.root.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                ForEach(problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if runtime.kind != .bundled {
                Button(l10n.tr("runtime_move.button")) { showingMoveSheet = true }
                    .fwButton()
                    .controlSize(.small)
                Button(l10n.tr("runtime_regen.row_button")) { showingRegenSheet = true }
                    .fwButton()
                    .controlSize(.small)
                Button(l10n.tr("app.remove")) { confirmingRemoval = true }
                    .fwButton()
                    .controlSize(.small)
            }
        }
        .sheet(isPresented: $showingMoveSheet) {
            MoveRuntimeSheet(runtime: runtime).environmentObject(model)
        }
        .sheet(isPresented: $showingRegenSheet) {
            RegenerateRuntimeSheet(initialPlace: runtime.kind == .managed ? .thisMac : (model.service.prefixes.drives.volumes.volume(containing: runtime.root)?.uuid.map { RuntimePlace.drive($0) } ?? .customFolder(runtime.root))).environmentObject(model)
        }
        .confirmationDialog(l10n.tr("settings.remove_runtime_confirm_title", runtime.name), isPresented: $confirmingRemoval) {
            Button(l10n.tr("app.remove"), role: .destructive) { model.remove(runtime) }
        } message: {
            Text(removalMessage(users: users))
        }
    }

    private func removalMessage(users: [Prefix]) -> String {
        let effect = runtime.kind == .managed
            ? l10n.tr("settings.remove_managed_msg")
            : l10n.tr("settings.remove_external_msg")
        guard !users.isEmpty else { return effect }
        let names = users.map(\.name).joined(separator: ", ")
        return effect + l10n.tr("settings.remove_users_prefix", names)
    }
}

enum Links {
    /// Where the Wine project takes donations.
    static let wineDonate = URL(string: "https://www.winehq.org/donate")!
}

/// What a right-click on a prefix in the sidebar offers: the things done to a prefix as a
/// whole, without first selecting it and finding the right tab.
struct PrefixContextMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        let busy = model.busy[prefix.id] != nil
        Button(l10n.tr("context.run_installer")) {
            if let url = Panels.chooseExecutable(message: l10n.tr("dialog.choose_executable", prefix.name)) {
                model.selection = prefix.id
                model.runInstaller(url, in: prefix)
            }
        }
        .disabled(busy)
        Button(l10n.tr("context.find_programs")) {
            model.selection = prefix.id
            model.findInstalledPrograms(in: prefix)
        }
        .disabled(busy)
        Divider()
        Button(l10n.tr("context.configure")) { model.show(prefixID: prefix.id, section: "configuration") }
        Button(l10n.tr("profile.save_from_prefix")) {
            model.saveProfile(prefix.metadata.settings, suggestedName: prefix.name, markingPrefix: prefix)
        }
        .disabled(busy)
        Menu(l10n.tr("tags.menu")) { PrefixTagsMenuItems(prefix: prefix) }
            .disabled(busy)
        Menu(l10n.tr("context.wine_tools")) {
            ForEach(WineTool.allCases) { tool in
                Button(tool.displayName) { Task { await model.open(tool, in: prefix) } }
            }
        }
        .disabled(busy)
        Divider()
        Button(l10n.tr("context.show_drive_c")) { NSWorkspace.shared.open(prefix.driveC) }
        Button(l10n.tr("context.show_logs")) {
            let logs = model.service.logFile(for: prefix, name: "x").deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            NSWorkspace.shared.open(logs)
        }
        Button(l10n.tr("context.collect_logs")) { Task { await model.collectLogs(for: prefix) } }
        Divider()
        Button(l10n.tr("context.shut_down")) { Task { await model.shutDown(prefix) } }.disabled(busy || !model.isRunning(prefix))
        Button(l10n.tr("context.force_shut_down")) { Task { await model.forceShutDown(prefix) } }.disabled(busy)
        Divider()
        Button(l10n.tr("context.rename")) {
            if let name = Panels.askForName(title: l10n.tr("dialog.rename_title", prefix.name), current: prefix.name) { model.rename(prefix, to: name) }
        }
        .disabled(busy)
        Button(l10n.tr("context.duplicate")) { Task { await model.duplicate(prefix) } }.disabled(busy)
        Menu(l10n.tr("move.menu")) { MoveDestinations(prefix: prefix) }
            .disabled(busy || model.isRunning(prefix))
        Button(l10n.tr("snapshot.take_now")) { Task { await model.takeSnapshot(of: prefix) } }
            .disabled(busy || model.isRunning(prefix))
        Button(l10n.tr("context.delete"), role: .destructive) {
            if Panels.confirm(title: l10n.tr("context.delete_confirm_title", prefix.name),
                              message: l10n.tr("context.delete_confirm_msg"),
                              action: l10n.tr("context.delete_action")) {
                Task { await model.delete(prefix) }
            }
        }
        .disabled(busy)
    }
}

/// A prefix on a drive that is not plugged in: greyed out, saying which drive to connect.
struct DisconnectedPrefixRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let drive: PrefixDrive
    let prefix: KnownPrefix

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "shippingbox").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(prefix.name).lineLimit(1).foregroundStyle(.secondary)
                Label(l10n.tr("drive.connect_to_use", drive.name), systemImage: "externaldrive.badge.xmark")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .help(l10n.tr("drive.not_connected_msg", prefix.name, drive.name))
        .contextMenu {
            Button(l10n.tr("drive.hide_disconnected")) { model.showsDisconnectedPrefixes = false }
            Button(l10n.tr("drive.forget_action", drive.name)) { model.forgetDrive(drive.uuid) }
        }
    }
}

/// Settings: the drives prefixes are kept on, which one new prefixes go to, and whether
/// prefixes on unplugged drives are listed.
struct DrivesCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @State private var volumes: [(volume: VolumeInfo, problem: String?)] = []

    /// "" for this Mac, else a volume UUID.
    private var defaultChoice: Binding<String> {
        Binding(get: {
            if case .drive(let uuid) = model.preferredPlace { return uuid }
            return ""
        }, set: { uuid in
            if uuid.isEmpty { model.setDefaultPlace(.thisMac); return }
            if model.drives.contains(where: { $0.uuid == uuid }) { model.setDefaultPlace(.drive(uuid)); return }
            // A drive not used yet: get it ready, then make it the default.
            if let volume = volumes.first(where: { $0.volume.uuid == uuid })?.volume, let place = model.useDrive(volume) {
                model.setDefaultPlace(place)
            }
        })
    }

    /// Plugged-in drives that could hold prefixes but haven't yet.
    private var newVolumes: [VolumeInfo] {
        volumes.filter { $0.problem == nil && !model.drives.map(\.uuid).contains($0.volume.uuid ?? "") }.map(\.volume)
    }

    var body: some View {
        Card(title: l10n.tr("drive.card"), symbol: "externaldrive", footnote: l10n.tr("drive.card_footnote")) {
            Row(label: l10n.tr("drive.default_label"), detail: l10n.tr("drive.default_detail")) {
                Picker(l10n.tr("drive.default_label"), selection: defaultChoice) {
                    Label(l10n.tr("drive.this_mac"), systemImage: "desktopcomputer").tag("")
                    ForEach(model.drives) { drive in
                        Label(model.connectedDrives.contains(drive.uuid) ? drive.name : l10n.tr("drive.name_not_connected", drive.name),
                              systemImage: "externaldrive").tag(drive.uuid)
                    }
                    ForEach(newVolumes, id: \.root) { volume in
                        Label(volume.name, systemImage: "externaldrive").tag(volume.uuid ?? "")
                    }
                }
                .labelsHidden().fixedSize()
            }
            Divider()
            Toggle(isOn: Binding(get: { model.showsDisconnectedPrefixes }, set: { model.showsDisconnectedPrefixes = $0 })) {
                Text(l10n.tr("drive.show_disconnected_title"))
                Text(l10n.tr("drive.show_disconnected_desc"))
            }
            ForEach(model.drives) { drive in
                Divider()
                driveRow(drive)
            }
        }
        .onAppear { volumes = model.candidateVolumes() }
        .onChange(of: model.connectedDrives) { volumes = model.candidateVolumes() }
    }

    private func driveRow(_ drive: PrefixDrive) -> some View {
        let connected = model.connectedDrives.contains(drive.uuid)
        let volume = volumes.first { $0.volume.uuid == drive.uuid }?.volume
        let count = model.prefixes.filter { $0.place == .drive(drive.uuid) }.count
        let prefixes = connected ? count : drive.prefixes.count
        var status = connected ? l10n.tr("drive.status_connected") : l10n.tr("drive.status_not_connected")
        if let bytes = volume?.availableBytes {
            status += " · " + l10n.tr("drive.free", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        }
        status += " · " + (prefixes == 1 ? l10n.tr("drive.prefix_count_single") : l10n.tr("drive.prefix_count", prefixes))
        return Row(label: drive.name, detail: status) {
            HStack(spacing: 6) {
                if connected, let volume {
                    Button(l10n.tr("app.show_in_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([PrefixDriveStore.prefixesFolder(on: volume)])
                    }
                    .fwButton()
                }
                Button(l10n.tr("drive.forget")) { model.forgetDrive(drive.uuid) }
                    .fwButton()
                    .help(l10n.tr("drive.forget_help", drive.name))
            }
        }
    }
}


/// FineWine's settings on a game's Steam page (NotProton's Compatibility page), and the same
/// settings as launch options.
struct SteamSettingsPageRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared

    var body: some View {
        let _ = model.steamRevision
        let page = model.steamSettingsPage
        let state = page.state
        VStack(alignment: .leading, spacing: 6) {
            switch state {
            case .on:
                Text(l10n.tr("steamsettings.status_on")).font(.callout)
            case .off:
                // The tool was installed before this existed, or the file was removed.
                Text(l10n.tr("steamsettings.status_off")).font(.callout).foregroundStyle(.secondary)
            case .noNotProton:
                Text(l10n.tr("steamsettings.status_no_notproton")).font(.callout).foregroundStyle(.secondary)
            case .notProtonTooOld(let version):
                Text(l10n.tr("steamsettings.status_too_old", version)).font(.callout).foregroundStyle(.secondary)
            }
            Text(l10n.tr("steamsettings.launch_options_hint",
                         SteamGameSettings.all.map(\.name).joined(separator: ", ")))
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Written with the tool; brought up to date (or written, for a tool installed before
        // this existed) whenever the card is shown.
        .onAppear {
            let before = page.state
            page.refresh()
            if page.state != before { model.steamRevision += 1 }
        }
    }
}

/// Steam: FineWine as a compatibility tool in the Mac Steam client.
struct SteamCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared

    private var status: String {
        _ = model.steamRevision
        let client = model.steamClient
        if !client.isInstalled { return l10n.tr("steam.status_no_steam") }
        if model.steamRuntime == nil { return l10n.tr("steam.status_no_bridge") }
        let enablers = client.steamPlayEnablers
        if enablers.isEmpty { return l10n.tr("steam.status_no_enabler") }
        if model.steamTool.isInstalled { return l10n.tr("steam.status_installed", enablers.joined(separator: ", ")) }
        return l10n.tr("steam.status_ready", enablers.joined(separator: ", "))
    }

    var body: some View {
        let installed = model.steamTool.isInstalled
        Card(title: l10n.tr("steam.card"), symbol: "gamecontroller", footnote: l10n.tr("steam.footnote")) {
            Row(label: l10n.tr("steam.tool_label"), detail: status) {
                if model.steamBusy { ProgressView().controlSize(.small) }
                if installed {
                    Button(l10n.tr("steam.install_again")) { model.installSteamTool() }.fwButton().disabled(model.steamBusy)
                    Button(l10n.tr("app.remove"), role: .destructive) { model.removeSteamTool() }.fwButton().disabled(model.steamBusy)
                } else {
                    Button(l10n.tr("steam.install")) { model.installSteamTool() }.fwButton()
                        .disabled(model.steamBusy || !model.steamClient.isInstalled || model.steamRuntime == nil)
                }
            }
            Divider()
            Toggle(isOn: Binding(get: { model.hidesSteamPrefixes }, set: { model.hidesSteamPrefixes = $0 })) {
                Text(l10n.tr("steam.hide_prefixes_title"))
                Text(l10n.tr("steam.hide_prefixes_desc"))
            }
            if installed {
                Divider()
                SteamSettingsPageRow()
            }
            // Games set to FineWine that Steam cannot start because of their launch options.
            let problems = installed ? model.steamClient.launchOptionProblems(forTool: SteamTool.name) : []
            if !problems.isEmpty {
                Label {
                    Text(l10n.tr("steam.launch_options_problem", problems.map(\.name).joined(separator: ", ")))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .padding(.top, 4)
            }
        }
    }
}
