import SwiftUI
import AppKit
import FineWineCore

/// What the right side of the manager shows: every program (Home), or one prefix.
enum MainPage: Hashable {
    case home
    case prefix(UUID)
}

/// A prefix's sections: the second pill of the toolbar.
enum PrefixSection: String, CaseIterable, Identifiable {
    case programs, configuration, files, details
    var id: String { rawValue }

    /// The section's name in a `finewine://show` link.
    var linkName: String { rawValue }

    var title: String {
        switch self {
        case .programs: return tr("detail.tab_programs")
        case .configuration: return tr("detail.tab_config")
        case .files: return tr("detail.tab_files")
        case .details: return tr("detail.tab_details")
        }
    }

    var symbol: String {
        switch self {
        case .programs: return "square.grid.2x2"
        case .configuration: return "slider.horizontal.3"
        case .files: return "folder"
        case .details: return "info.circle"
        }
    }

    /// What the search field searches in this section.
    var searchPrompt: String {
        switch self {
        case .programs: return tr("shell.search_programs")
        case .configuration: return tr("shell.search_config")
        case .files: return tr("shell.search_files")
        case .details: return tr("shell.search_details")
        }
    }
}

/// The floating panels over the right side, opened from the toolbar's first pill.
enum ShellPanel: String, Identifiable {
    case tools, addNew
    var id: String { rawValue }
}

/// Narrows the prefixes in the sidebar, beside the groups (Steam, Other, tags) it shows.
/// Not kept across launches.
struct PrefixFilter: Equatable {
    var runtimeID: String?
    var placeName: String?
    var runningOnly = false
    var isActive: Bool { runtimeID != nil || placeName != nil || runningOnly }
}

/// The prefix manager: Home and the prefixes in the sidebar; every program, or the selected
/// prefix's programs, settings, game files and details beside it, under a floating toolbar.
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
    /// The row chosen in the sidebar (optional, as a List selection is).
    @State private var page: MainPage? = .home
    @State private var section: PrefixSection = .programs
    @State private var panel: ShellPanel?
    @State private var search = ""
    @State private var filter = PrefixFilter()
    /// The sidebar is always shown: the window has no way to collapse it.
    @State private var columns: NavigationSplitViewVisibility = .all
    /// "list" or "grid": how the sidebar lays out the prefixes.
    @AppStorage("FineWineSidebarLayout") private var sidebarLayout = "list"
    /// Raised by Edit → Find: the search field opens and takes the keyboard.
    @State private var findRequest = 0

    /// The prefix the right side shows, when a prefix (not Home) is chosen and still listed.
    private var shownPrefix: Prefix? {
        guard case .prefix(let id) = page else { return nil }
        return model.listedPrefixes.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .automatic) { layoutPicker }
                }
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
            .overlay {
                if let panel {
                    SpotlightPanel(kind: panel, prefix: shownPrefix, close: { self.panel = nil },
                                   newPrefix: { self.panel = nil; showingNewPrefix = true },
                                   importBottle: { self.panel = nil; showingBottleImport = true },
                                   openSettings: { self.panel = nil; openSettings() })
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(.snappy(duration: 0.2), value: panel)
            .toolbar { detailToolbar }
            // The window's name would sit between the toolbar's items.
            .toolbar(removing: .title)
            // The frosted window runs up through the title bar, behind the pills.
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .frame(minWidth: 900, minHeight: 580)
        // The menus act on this window: its prefix, sections, panels and sheets.
        .focusedSceneValue(\.shellActions, ShellActions(
            prefix: shownPrefix, section: section, isHome: shownPrefix == nil, layout: sidebarLayout,
            goHome: { page = .home },
            show: { wanted in section = wanted },
            openPanel: { kind in panel = kind },
            newPrefix: { panel = nil; showingNewPrefix = true },
            importBottle: { panel = nil; showingBottleImport = true },
            setLayout: { sidebarLayout = $0 },
            find: { findRequest += 1 }))
        .onChange(of: columns) { _, shown in if shown != .all { columns = .all } }
        .onChange(of: page) { _, newPage in
            search = ""
            panel = nil
            if case .prefix(let id) = newPage, model.selection != id { model.selection = id }
        }
        .onChange(of: section) { search = "" }
        // The menu bar, a link or a notification asked for a prefix (and maybe a section).
        // Another prefix chosen while one is shown (its context menu runs an installer in it).
        // Home stays Home: links and the menu bar go through `requestedSection`.
        .onChange(of: model.selection) { _, id in
            if let id, case .prefix = page, page != .prefix(id) { page = .prefix(id) }
        }
        .onChange(of: model.requestedSection) { takeRequestedSection() }
        .sheet(isPresented: $showingBottleImport) {
            ImportBottleSheet().environmentObject(model)
        }
        .sheet(isPresented: $showingNewPrefix, onDismiss: { newPrefixProfileID = "" }) {
            NewPrefixSheet(profileID: newPrefixProfileID).environmentObject(model)
        }
        .sheet(isPresented: $showingRegenerateRuntime) {
            RegenerateRuntimeSheet().environmentObject(model)
        }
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
        .sheet(item: $model.runnerProgramsRequest) { request in
            RunnerProgramsSheet(prefixID: request.id).environmentObject(model)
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
            takeRequestedSection()
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }

    /// Goes to the prefix and section a link or the menu bar asked for, once.
    private func takeRequestedSection() {
        guard let wanted = model.requestedSection else { return }
        model.requestedSection = nil
        if let id = model.selection { page = .prefix(id) }
        if wanted.isEmpty { return }
        if wanted == "tools" {
            panel = .tools
        } else if let match = PrefixSection.allCases.first(where: { $0.linkName == wanted }) {
            section = match
        }
    }

    private var searchPrompt: String {
        shownPrefix == nil ? l10n.tr("shell.search_home") : section.searchPrompt
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        // One item, so the order stays as drawn in the mockup: the Tools / Add New pill, the
        // round Tags button, then the sections' pill. Separate toolbar items were reordered and
        // merged by AppKit.
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    toolbarIcon(l10n.tr("shell.tools"), symbol: "wrench.and.screwdriver", active: panel == .tools) { toggle(.tools) }
                    toolbarIcon(l10n.tr("shell.add_new"), symbol: "plus", active: panel == .addNew) { toggle(.addNew) }
                }
                .padding(.horizontal, 4)
                .fwGlass(interactive: true, in: Capsule())
                Menu {
                    if let prefix = shownPrefix {
                        PrefixTagsMenuItems(prefix: prefix)
                    } else {
                        Button(l10n.tr("tags.new_title")) { model.askForNewTag() }
                        Button(l10n.tr("tags.manage")) { model.showsTagManager = true }
                    }
                } label: {
                    Image(systemName: "tag")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .fwGlass(interactive: true, in: Circle())
                .help(shownPrefix == nil ? l10n.tr("tags.manage") : l10n.tr("tags.edit_help"))
                .accessibilityLabel(l10n.tr("shell.tags"))
                .disabled(shownPrefix.map { model.busy[$0.id] != nil } ?? false)
                if shownPrefix != nil {
                    // The sections: one glass pill, the chosen one highlighted, as a segmented
                    // control (VoiceOver reads it as one, with the chosen section selected).
                    HStack(spacing: 2) {
                        ForEach(PrefixSection.allCases) { item in
                            Button { section = item } label: {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(section == item ? Look.accent : Color.primary)
                                    .frame(width: 40, height: 30)
                                    .background(section == item ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(item.title)
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(section == item ? .isSelected : [])
                        }
                    }
                    .padding(3)
                    .fwGlass(interactive: true, in: Capsule())
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(l10n.tr("shell.section"))
                }
            }
        }
        .sharedBackgroundVisibility(.hidden)
        // Keeps the search at the right edge (the window's title used to fill this gap).
        ToolbarSpacer(.flexible)
        ToolbarItem(placement: .primaryAction) {
            ExpandingSearchField(text: $search, prompt: searchPrompt, request: findRequest)
        }
    }

    private func toolbarIcon(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(active ? Look.accent : Color.primary)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func toggle(_ kind: ShellPanel) {
        panel = panel == kind ? nil : kind
    }

    // MARK: Sidebar

    private var layoutPicker: some View {
        Picker(l10n.tr("shell.layout"), selection: $sidebarLayout) {
            Label(l10n.tr("shell.layout_list"), systemImage: "list.bullet").labelStyle(.iconOnly).tag("list")
            Label(l10n.tr("shell.layout_grid"), systemImage: "square.grid.2x2").labelStyle(.iconOnly).tag("grid")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help(l10n.tr("shell.layout"))
    }

    /// The prefixes the sidebar lists: those in a shown group (Steam, Other, tags), narrowed
    /// by the filters.
    private var sidebarPrefixes: [Prefix] {
        let groups = SidebarGrouping.visible(model.sidebarGroups, hidden: model.hiddenGroups)
        let ids = Set(groups.flatMap { $0.prefixes.map(\.id) })
        return model.listedPrefixes.filter { prefix in
            ids.contains(prefix.id)
                && (filter.runtimeID == nil || model.runtime(for: prefix)?.id == filter.runtimeID)
                && (filter.placeName == nil || model.placeName(prefix.place) == filter.placeName)
                && (!filter.runningOnly || model.isRunning(prefix))
        }
    }

    private var sidebar: some View {
        let prefixes = sidebarPrefixes
        return Group {
            if sidebarLayout == "grid" {
                gridSidebar(prefixes)
            } else {
                listSidebar(prefixes)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                PrefixFiltersMenu(filter: $filter)
                Spacer()
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .fwButton()
                .help(l10n.tr("main.settings_tooltip"))
                .accessibilityLabel(l10n.tr("main.settings_tooltip"))
            }
            .padding(12)
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        // A prefix that is no longer listed (deleted, filtered out of the app) gives way to Home.
        .onChange(of: model.listedPrefixes.map(\.id)) { _, ids in
            if case .prefix(let id) = page, !ids.contains(id) { page = .home }
        }
    }

    private func listSidebar(_ prefixes: [Prefix]) -> some View {
        List(selection: $page) {
            Label(l10n.tr("shell.home"), systemImage: "house")
                .tag(MainPage.home)
            Section(l10n.tr("shell.prefixes_section")) {
                if prefixes.isEmpty && !model.listedPrefixes.isEmpty {
                    noMatchNotice.selectionDisabled()
                }
                ForEach(prefixes) { prefix in
                    PrefixSidebarRow(prefix: prefix)
                        .tag(MainPage.prefix(prefix.id))
                        .contextMenu { PrefixContextMenu(prefix: prefix) }
                }
            }
            disconnectedSection
        }
        .listStyle(.sidebar)
    }

    private func gridSidebar(_ prefixes: [Prefix]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Button { page = .home } label: {
                    Label(l10n.tr("shell.home"), systemImage: "house")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(page == .home ? Look.accent.opacity(0.22) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Text(l10n.tr("shell.prefixes_section"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                if prefixes.isEmpty && !model.listedPrefixes.isEmpty { noMatchNotice }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 12) {
                    ForEach(prefixes) { prefix in
                        PrefixGridTile(prefix: prefix, selected: page == .prefix(prefix.id))
                            .onTapGesture { page = .prefix(prefix.id) }
                            .contextMenu { PrefixContextMenu(prefix: prefix) }
                    }
                }
                if model.showsDisconnectedPrefixes, !model.disconnectedPrefixes.isEmpty {
                    Text(l10n.tr("drive.not_connected_section"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.top, 6)
                    ForEach(model.disconnectedPrefixes, id: \.prefix.id) { entry in
                        DisconnectedPrefixRow(drive: entry.drive, prefix: entry.prefix)
                            .padding(.horizontal, 4)
                    }
                }
            }
            .padding(10)
        }
    }

    /// Prefixes on drives that are unplugged, until the drive is back (or hidden).
    @ViewBuilder private var disconnectedSection: some View {
        if model.showsDisconnectedPrefixes, !model.disconnectedPrefixes.isEmpty {
            Section(l10n.tr("drive.not_connected_section")) {
                ForEach(model.disconnectedPrefixes, id: \.prefix.id) { entry in
                    // Not selectable: the prefix isn't here to show.
                    DisconnectedPrefixRow(drive: entry.drive, prefix: entry.prefix)
                        .selectionDisabled()
                }
            }
        }
    }

    private var noMatchNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(l10n.tr("shell.no_match_title"), systemImage: "line.3.horizontal.decrease.circle")
                .font(.callout.weight(.medium))
            Text(l10n.tr("shell.no_match_msg"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(l10n.tr("shell.filter_clear")) {
                filter = PrefixFilter()
                model.showAllGroups()
            }
            .fwButton()
            .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if model.usableRuntimes.isEmpty && model.prefixes.isEmpty {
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
        } else if model.prefixes.isEmpty {
            EmptyState(symbol: "shippingbox", title: l10n.tr("main.first_prefix_title"),
                       message: l10n.tr("main.first_prefix_desc")) {
                Button(l10n.tr("main.first_prefix_btn")) { showingNewPrefix = true }
                    .fwProminentButton()
                    .controlSize(.large)
                Button(l10n.tr("bottle.import_btn")) { showingBottleImport = true }
                    .fwButton()
            }
        } else if let prefix = shownPrefix {
            PrefixDetailView(prefix: prefix, section: $section, search: search).id(prefix.id)
        } else {
            HomeView(search: search) { page = .prefix($0) }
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
    /// For a runner runtime: the VM the new prefix's programs run in.
    @State private var runnerTarget: String?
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
                    if let runtime, runtime.isRunner {
                        Divider()
                        RunnerTargetPicker(runtime: runtime, selection: $runnerTarget)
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
                        if await model.createPrefix(name: name, runtime: runtime, profile: profile, place: place,
                                                    runnerTarget: runtime.isRunner ? runnerTarget : nil) { dismiss() }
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

/// The categories of FineWine's settings, listed beside them as in the Mac's System Settings.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, runtimes, updates, shaders, storage, steam, discord, support, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("shell.config_general")
        case .appearance: return tr("config.appearance_card")
        case .runtimes: return tr("settings.runtimes_card")
        case .updates: return tr("update.card")
        case .shaders: return tr("shaderprep.card")
        case .storage: return tr("settings.storage_category")
        case .steam: return tr("steam.card")
        case .discord: return tr("settings.discord_card")
        case .support: return tr("settings.support_card")
        case .about: return tr("about.category")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintpalette.fill"
        case .runtimes: return "cpu.fill"
        case .updates: return "arrow.triangle.2.circlepath"
        case .shaders: return "wand.and.stars"
        case .storage: return "externaldrive.fill"
        case .steam: return "gamecontroller.fill"
        case .discord: return "bubble.left.and.bubble.right.fill"
        case .support: return "heart.fill"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .purple
        case .runtimes: return .blue
        case .updates: return .green
        case .shaders: return .orange
        case .storage: return .gray
        case .steam: return .indigo
        case .discord: return .cyan
        case .support: return .pink
        case .about: return .gray
        }
    }

    /// The strings of the settings in it, which the search looks through.
    private var keys: [String] {
        switch self {
        case .general: return ["app.show_in_finder", "settings.currently_opens_with", "settings.general_card", "settings.language_card", "settings.language_label", "settings.login_item", "settings.open_with_finewine_desc", "settings.open_with_finewine_title", "settings.prefixes_logs_row", "settings.shortcuts_row", "settings.status_card", "settings.status_toggle_desc", "settings.status_toggle_title", "settings.when_opened_desc", "settings.when_opened_label", "settings.win_files_card", "settings.win_files_footnote"]
        case .appearance: return ["config.appearance_card", "settings.accent_color", "settings.appearance_footnote", "settings.icon_style", "settings.icon_style_color", "settings.icon_style_desc", "settings.icon_style_monochrome", "settings.appearance_preview"]
        case .runtimes: return ["dialog.choose_runtime_folder", "main.add_runtime_btn", "runtime_regen.action_btn", "settings.no_runtimes", "settings.runtimes_card", "settings.runtimes_footnote"]
        case .updates: return ["update.automatic_desc", "update.automatic_title", "update.card", "update.card_footnote", "update.channel_beta", "update.channel_detail", "update.channel_label", "update.channel_nightly", "update.channel_release", "update.check_now", "update.checking", "update.current_build", "update.downloading_title", "update.installing_title", "update.last_checked", "update.never_checked", "update.status_available", "update.view"]
        case .shaders: return ["shaderprep.card", "shaderprep.footnote", "shaderprep.icloud_desc", "shaderprep.icloud_title", "shaderprep.icloud_unavailable", "shaderprep.notify_import", "shaderprep.offer", "shaderprep.prepare_desc", "shaderprep.prepare_title"]
        case .storage: return ["app.show_in_finder", "drive.card", "drive.card_footnote", "drive.default_detail", "drive.default_label", "drive.forget", "drive.forget_help", "drive.free", "drive.name_not_connected", "drive.prefix_count", "drive.prefix_count_single", "drive.show_disconnected_desc", "drive.show_disconnected_title", "drive.status_connected", "drive.status_not_connected", "drive.this_mac", "snapshot.card", "snapshot.count", "snapshot.on_this_mac", "snapshot.orphans_title", "snapshot.settings_footnote"]
        case .steam: return ["app.remove", "shell.search", "shell.search_clear", "steam.card", "steam.footnote", "steam.hide_prefixes_desc", "steam.hide_prefixes_title", "steam.install", "steam.install_again", "steam.launch_options_problem", "steam.status_installed", "steam.status_no_bridge", "steam.status_no_enabler", "steam.status_no_steam", "steam.status_ready", "steam.tool_label", "steamsettings.launch_options_hint", "steamsettings.status_no_notproton", "steamsettings.status_off", "steamsettings.status_on", "steamsettings.status_too_old"]
        case .discord: return ["settings.discord_app_id", "settings.discord_app_id_placeholder", "settings.discord_auto_desc", "settings.discord_auto_title", "settings.discord_card", "settings.discord_choose_btn", "settings.discord_footnote", "settings.discord_toggle_desc", "settings.discord_toggle_title"]
        case .support: return ["menu.donate", "settings.donate_row_desc", "settings.donate_row_label", "settings.donate_tooltip", "settings.support_card", "settings.support_footnote"]
        case .about: return ["about.architecture", "about.built", "about.card_app", "about.card_licenses", "about.card_runtimes", "about.channel", "about.commit", "about.components", "about.copy_details", "about.graphics", "about.macos_minimum", "about.sdk", "about.version", "about.wine_version"]
        }
    }

    func matches(_ search: String) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespaces)
        if needle.isEmpty || title.localizedCaseInsensitiveContains(needle) { return true }
        return keys.contains { tr($0).localizedCaseInsensitiveContains(needle) }
    }
}

/// How the settings sidebars draw their category icons.
enum SettingsIconStyle: String, CaseIterable, Identifiable {
    /// A coloured tile per category, as System Settings draws them.
    case color
    /// Every tile Liquid Glass tinted with the accent colour.
    case monochrome

    static let defaultsKey = "FineWineSettingsIconStyle"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .color: return tr("settings.icon_style_color")
        case .monochrome: return tr("settings.icon_style_monochrome")
        }
    }
}

/// A category's icon in a rounded tile: a coloured one, or accent-tinted glass when icons are
/// set to Monochrome. Every glyph is fitted into the same box so the tiles read as one set,
/// whatever the symbol's own proportions.
struct SettingsIconTile: View {
    let symbol: String
    let color: Color
    @AppStorage(SettingsIconStyle.defaultsKey) private var style = SettingsIconStyle.color.rawValue
    @AppStorage(AccentPalette.defaultsKey) private var accentPalette = AccentPalette.wine.rawValue

    static let size: CGFloat = 22
    private static let glyph: CGFloat = 13
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 6, style: .continuous) }

    var body: some View {
        let glyph = Image(systemName: symbol)
            .resizable()
            .symbolRenderingMode(.monochrome)
            .fontWeight(.semibold)
            .scaledToFit()
            .frame(width: Self.glyph, height: Self.glyph)
            .frame(width: Self.size, height: Self.size)
        if SettingsIconStyle(rawValue: style) == .monochrome {
            let tint = AccentPalette(rawValue: accentPalette)?.primary ?? Look.wine
            glyph
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
                .glassEffect(.regular.tint(tint.opacity(0.75)), in: shape)
        } else {
            glyph
                .foregroundStyle(.white)
                .background(color.gradient, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

/// FineWine's own settings, a category at a time, with the categories listed beside them as in
/// the Mac's System Settings.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @AppStorage(AccentPalette.defaultsKey) private var accentPalette = AccentPalette.wine.rawValue
    @AppStorage(SettingsIconStyle.defaultsKey) private var iconStyle = SettingsIconStyle.color.rawValue
    @State private var showingRegenerateRuntime = false
    @State private var showingDiscordAppPicker = false
    @State private var category: SettingsCategory = .general
    @State private var search = ""

    private var categories: [SettingsCategory] { SettingsCategory.allCases.filter { $0.matches(search) } }

    private var discordStatus: String {
        if !model.showsDiscordPresence { return l10n.tr("settings.discord_status_off") }
        if !model.automaticDiscordApplicationID && model.discordApplicationID.isEmpty {
            return l10n.tr("settings.discord_status_needed")
        }
        switch model.discordState {
        case .idle:
            let base = l10n.tr("settings.discord_status_ready")
            if !model.automaticDiscordApplicationID, let selected = model.selectedDiscordApplicationName {
                return "\(selected) · \(base)"
            }
            return base
        case .noDiscord: return l10n.tr("settings.discord_status_not_running")
        case .refused: return l10n.tr("settings.discord_status_refused")
        case .showing(let game):
            if let matched = model.activeDiscordApplicationName {
                return l10n.tr("settings.discord_status_showing_as", game, matched)
            }
            return l10n.tr("settings.discord_status_showing", game)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(l10n.tr("shell.search"), text: $search).textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(l10n.tr("shell.search_clear"))
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                List(selection: Binding(get: { category }, set: { if let chosen = $0 { category = chosen } })) {
                    ForEach(categories) { item in
                        Label {
                            Text(item.title)
                        } icon: {
                            SettingsIconTile(symbol: item.symbol, color: item.color)
                        }
                        .tag(item)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .overlay {
                    if categories.isEmpty {
                        Text(l10n.tr("settings.no_match")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 220)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(category.title).font(.title2.weight(.semibold))
                    switch category {
                    case .general:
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
                    case .appearance:
                        Card(title: l10n.tr("config.appearance_card"), symbol: "paintpalette",
                             footnote: l10n.tr("settings.appearance_footnote")) {
                            Row(label: l10n.tr("settings.accent_color")) {
                                Picker(l10n.tr("settings.accent_color"), selection: $accentPalette) {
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
                            Row(label: l10n.tr("settings.icon_style"),
                                detail: l10n.tr("settings.icon_style_desc")) {
                                Picker(l10n.tr("settings.icon_style"), selection: $iconStyle) {
                                    ForEach(SettingsIconStyle.allCases) { Text($0.title).tag($0.rawValue) }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .fixedSize()
                            }
                            HStack(spacing: 8) {
                                Circle().fill(Look.wine).frame(width: 18, height: 18)
                                Text(l10n.tr("settings.appearance_preview"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(l10n.tr("settings.appearance_prominent_button")) { }
                                    .fwProminentButton()
                                    .controlSize(.small)
                            }
                        }
                    case .runtimes:
                        Card(title: l10n.tr("settings.runtimes_card"), symbol: "cpu",
                             footnote: l10n.tr("settings.runtimes_footnote")) {
                            if model.runtimes.isEmpty {
                                Text(l10n.tr("settings.no_runtimes")).foregroundStyle(.secondary)
                            }
                            ForEach(model.runtimes) { runtime in
                                RuntimeRow(runtime: runtime)
                                if runtime.id != model.runtimes.last?.id { Divider() }
                            }
                            Divider()
                            RuntimeDownloadsSection()
                            Divider()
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
                    case .updates:
                        UpdatesCard()
                    case .shaders:
                        ShaderPreparationCard()
                    case .storage:
                        DrivesCard()
                        SnapshotsSettingsCard()
                    case .steam:
                        SteamCard()
                    case .discord:
                        Card(title: l10n.tr("settings.discord_card"), symbol: "bubble.left.and.bubble.right",
                             footnote: l10n.tr("settings.discord_footnote")) {
                            Toggle(isOn: Binding(get: { model.showsDiscordPresence }, set: { model.showsDiscordPresence = $0 })) {
                                Text(l10n.tr("settings.discord_toggle_title"))
                                Text(l10n.tr("settings.discord_toggle_desc"))
                            }
                            Divider()
                            Toggle(isOn: Binding(get: { model.automaticDiscordApplicationID }, set: { model.automaticDiscordApplicationID = $0 })) {
                                Text(l10n.tr("settings.discord_auto_title"))
                                Text(l10n.tr("settings.discord_auto_desc"))
                            }
                            Divider()
                            Row(label: l10n.tr("settings.discord_app_id"), detail: discordStatus) {
                                if model.automaticDiscordApplicationID {
                                    Pill(text: l10n.tr("settings.discord_auto_badge"), symbol: "sparkles", tint: Look.accent)
                                } else {
                                    HStack(spacing: 8) {
                                        TextField(l10n.tr("settings.discord_app_id_placeholder"),
                                                  text: Binding(get: { model.customDiscordApplicationID },
                                                                set: { model.customDiscordApplicationID = $0 }))
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 180)
                                            .labelsHidden()
                                        Button(l10n.tr("settings.discord_choose_btn")) {
                                            showingDiscordAppPicker = true
                                        }
                                    }
                                }
                            }
                        }
                        .onAppear {
                            if !model.customDiscordApplicationID.isEmpty || model.automaticDiscordApplicationID {
                                model.ensureDiscordApplicationsLoaded()
                            }
                        }
                    case .support:
                        Card(title: l10n.tr("settings.support_card"), symbol: "heart",
                             footnote: l10n.tr("settings.support_footnote")) {
                            Row(label: l10n.tr("settings.donate_row_label"), detail: l10n.tr("settings.donate_row_desc")) {
                                Button(l10n.tr("menu.donate")) { NSWorkspace.shared.open(Links.wineDonate) }
                                    .fwProminentButton()
                                    .help(l10n.tr("settings.donate_tooltip"))
                            }
                        }
                    case .about:
                        AboutSettings()
                    }
                }
                .padding(20)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(category)
        }
        .frame(width: 820, height: 600)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onChange(of: search) {
            let shown = categories
            if !shown.contains(category), let first = shown.first { category = first }
        }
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
        .sheet(isPresented: $showingDiscordAppPicker) {
            DiscordApplicationPickerSheet().environmentObject(model)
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
                    if !runtime.manifest.wineVersion.isEmpty { Pill(text: l10n.tr("runtime.wine_version", runtime.manifest.wineVersion)) }
                    if runtime.kind == .external { Pill(text: l10n.tr("settings.external"), symbol: "folder") }
                    if runtime.kind == .bundled { Pill(text: l10n.tr("settings.builtin"), symbol: "shippingbox") }
                    if runtime.isRunner { Pill(text: l10n.tr("runner.pill"), symbol: "desktopcomputer.and.macbook") }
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
    static let wineDonate = WineProject.donationURL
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
        Button(l10n.tr("context.capture_hang_snapshot")) { Task { await model.captureHangSnapshot(for: prefix) } }
            .disabled(busy || model.hangSnapshotBlocker(for: prefix) != nil)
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
                HStack(spacing: 6) {
                    if model.steamBusy { ProgressView().controlSize(.small) }
                    if installed {
                        Button(l10n.tr("steam.install_again")) { model.installSteamTool() }.fwButton().disabled(model.steamBusy)
                        Button(l10n.tr("app.remove"), role: .destructive) { model.removeSteamTool() }.fwButton().disabled(model.steamBusy)
                    } else {
                        Button(l10n.tr("steam.install")) { model.installSteamTool() }.fwButton()
                            .disabled(model.steamBusy || !model.steamClient.isInstalled || model.steamRuntime == nil)
                    }
                }
            }
            Divider()
            Toggle(isOn: Binding(get: { model.hidesSteamPrefixes }, set: { model.hidesSteamPrefixes = $0 })) {
                Text(l10n.tr("steam.hide_prefixes_title"))
                Text(l10n.tr("steam.hide_prefixes_desc"))
            }
            // The games themselves are tiles on Home (SteamGameTile), with their tool in the
            // right-click menu.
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

/// The search button at the right of the toolbar. It opens into a field (also Edit → Find, ⌘F) that
/// searches what the right side shows, and closes again when emptied and left, or with Escape.
struct ExpandingSearchField: View {
    @ObservedObject private var l10n = LanguageManager.shared
    @Binding var text: String
    let prompt: String
    /// Raised by Edit → Find (⌘F): the field opens and takes the keyboard.
    let request: Int
    @State private var expanded = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if expanded || !text.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(prompt, text: $text)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onExitCommand { collapse() }
                        .onChange(of: focused) { _, isFocused in
                            if !isFocused && text.isEmpty { withAnimation(.snappy(duration: 0.2)) { expanded = false } }
                        }
                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.tr("shell.search_clear"))
                        .accessibilityLabel(l10n.tr("shell.search_clear"))
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: 240, height: 28)
                .onAppear { focused = true }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded = true }
                } label: {
                    Label(l10n.tr("shell.search"), systemImage: "magnifyingglass")
                }
                .help(prompt)
            }
        }
        .onChange(of: request) {
            withAnimation(.snappy(duration: 0.2)) { expanded = true }
            focused = true
        }
    }

    private func collapse() {
        text = ""
        focused = false
        withAnimation(.snappy(duration: 0.2)) { expanded = false }
    }
}

/// Searchable list of Discord's detectable applications so the user can pick a game's
/// Application ID without looking it up manually.
private struct DiscordApplicationPickerSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var matches: [DiscordApplication] {
        DiscordApplicationCatalog.search(model.discordApplications, query: query, limit: 150)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(l10n.tr("settings.discord_picker_title"))
                    .font(.headline)
                Spacer()
                if model.isLoadingDiscordApplications {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        model.ensureDiscordApplicationsLoaded(forceRefresh: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.tr("settings.discord_picker_refresh"))
                    .accessibilityLabel(l10n.tr("settings.discord_picker_refresh"))
                }
            }
            .padding()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(l10n.tr("settings.discord_picker_search"), text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n.tr("shell.search_clear"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal)
            .padding(.bottom, 10)

            Divider()

            Group {
                if model.isLoadingDiscordApplications && model.discordApplications.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(l10n.tr("settings.discord_picker_loading"))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = model.discordApplicationsError, model.discordApplications.isEmpty {
                    VStack(spacing: 10) {
                        Text(error)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        Button(l10n.tr("settings.discord_picker_retry")) {
                            model.ensureDiscordApplicationsLoaded(forceRefresh: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if matches.isEmpty {
                    Text(l10n.tr("settings.discord_picker_empty"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(matches) { app in
                        Button {
                            model.customDiscordApplicationID = app.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .foregroundStyle(.primary)
                                    Text(app.id)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if app.id == model.customDiscordApplicationID {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Look.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.inset)
                }
            }

            Divider()

            HStack {
                if !model.customDiscordApplicationID.isEmpty {
                    Button(l10n.tr("settings.discord_picker_use_builtin")) {
                        model.customDiscordApplicationID = ""
                        dismiss()
                    }
                }
                Spacer()
                Button(l10n.tr("app.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 460, height: 500)
        .onAppear { model.ensureDiscordApplicationsLoaded() }
    }
}
