import SwiftUI
import AppKit
import FineWineCore

// MARK: - Home

/// Home: every program in every listed prefix, as one grid of icons. A click plays a program;
/// its prefix is on its right-click menu and in its tooltip, not under its icon.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let search: String
    let openPrefix: (UUID) -> Void

    private struct Entry: Identifiable {
        let prefix: Prefix
        let program: Program
        var id: String { "\(prefix.id)|\(program.id)" }
    }

    /// Every program, in the order of their prefixes, narrowed by the search (a program's name,
    /// or its prefix's name).
    private var entries: [Entry] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        return model.listedPrefixes.flatMap { prefix in
            prefix.metadata.programs
                .filter { needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle)
                    || prefix.name.localizedCaseInsensitiveContains(needle) }
                .map { Entry(prefix: prefix, program: $0) }
        }
    }

    /// Installed Steam games with no listed FineWine prefix (so no program tile) yet, narrowed
    /// by the search. None until Steam is installed and some compatibility tool can be picked.
    private func steamGames(search: String) -> [SteamClient.InstalledGame] {
        _ = model.steamRevision
        let client = model.steamClient
        guard client.isInstalled, !client.compatibilityTools.isEmpty else { return [] }
        let listed = Set(model.listedPrefixes.compactMap(\.metadata.steamAppID))
        let needle = search.trimmingCharacters(in: .whitespaces)
        return client.installedGames().filter {
            !listed.contains($0.appID) && (needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle))
        }
    }

    var body: some View {
        let total = model.listedPrefixes.reduce(0) { $0 + $1.metadata.programs.count }
            + steamGames(search: "").count
        let entries = entries
        let steamGames = steamGames(search: search)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if total == 0 {
                    EmptyState(symbol: "square.grid.2x2", title: l10n.tr("shell.home_empty_title"),
                               message: l10n.tr("shell.home_empty_msg")) { EmptyView() }
                        .frame(minHeight: 300)
                } else if entries.isEmpty && steamGames.isEmpty {
                    NoSearchResults(search: search)
                } else {
                    LazyVGrid(columns: ProgramTile.columns, spacing: 22) {
                        ForEach(entries) { entry in
                            ProgramTile(prefix: entry.prefix, program: entry.program,
                                        openPrefix: { openPrefix(entry.prefix.id) })
                        }
                        ForEach(steamGames, id: \.appID) { SteamGameTile(game: $0) }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Spotlight panels

/// The floating panel the toolbar's Tools and Add New buttons open, centred over the right
/// side: a field that narrows the choices, and the choices as a grid. Escape, a click beside
/// it or a choice closes it.
struct SpotlightPanel: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let kind: ShellPanel
    /// The prefix shown on the right; nil on Home, where the panel offers a choice of prefix.
    let prefix: Prefix?
    let close: () -> Void
    let newPrefix: () -> Void
    let importBottle: () -> Void
    let openSettings: () -> Void
    @State private var query = ""
    @State private var chosenPrefixID: UUID?
    @State private var hovered: String?
    @FocusState private var fieldFocused: Bool

    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var detail: String?
        var enabled = true
        var destructive = false
        let action: () -> Void
    }

    struct ItemGroup: Identifiable {
        let id: String
        let title: String
        let items: [Item]
    }

    /// What the choices act on: the prefix shown, else the one chosen in the panel.
    private var target: Prefix? {
        prefix ?? model.listedPrefixes.first { $0.id == (chosenPrefixID ?? model.selection) } ?? model.listedPrefixes.first
    }

    private var groups: [ItemGroup] {
        let all = kind == .tools ? toolGroups : addGroups
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return all }
        return all.compactMap { group in
            let items = group.items.filter {
                $0.title.localizedCaseInsensitiveContains(needle) || ($0.detail?.localizedCaseInsensitiveContains(needle) ?? false)
            }
            return items.isEmpty ? nil : ItemGroup(id: group.id, title: group.title, items: items)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.14)
                .contentShape(.rect)
                .onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: kind == .tools ? "wrench.and.screwdriver" : "plus")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Look.accent)
                    TextField(kind == .tools ? l10n.tr("shell.tools_placeholder") : l10n.tr("shell.add_placeholder"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($fieldFocused)
                        .onSubmit { runFirst() }
                    if prefix == nil, !model.listedPrefixes.isEmpty {
                        Picker(l10n.tr("shell.panel_prefix"), selection: Binding(get: { target?.id }, set: { chosenPrefixID = $0 })) {
                            ForEach(model.listedPrefixes) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.menu)
                        .fixedSize()
                        .help(l10n.tr("shell.panel_prefix_help"))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if groups.isEmpty {
                            NoSearchResults(search: query)
                        }
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                                    ForEach(group.items) { tile($0) }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .frame(maxHeight: 440)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 620)
            .fwGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 14)
            .padding(24)
            // Escape closes the panel.
            .background {
                Button("", action: close).keyboardShortcut(.cancelAction).hidden()
            }
        }
        .onAppear { fieldFocused = true }
        .accessibilityAddTraits(.isModal)
    }

    private func tile(_ item: Item) -> some View {
        Button {
            close()
            item.action()
        } label: {
            VStack(spacing: 7) {
                Image(systemName: item.symbol)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(item.destructive ? Color.red : Look.accent)
                    .frame(width: 46, height: 46)
                    .fwGlass(tint: Look.wine.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(item.title)
                    .font(.caption.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .top)
            .padding(6)
            .background(hovered == item.id && item.enabled ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.45)
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .help(item.detail ?? item.title)
    }

    /// Return in the field: the first choice that can be made.
    private func runFirst() {
        guard let item = groups.flatMap(\.items).first(where: \.enabled) else { return }
        close()
        item.action()
    }

    // MARK: Tools

    private var toolGroups: [ItemGroup] {
        guard let p = target else { return [] }
        let idle = model.busy[p.id] == nil
        let logs = model.service.paths.logs.appendingPathComponent(p.directory.lastPathComponent)
        return [
            ItemGroup(id: "wine", title: l10n.tr("detail.tab_tools"), items: WineTool.allCases.map { tool in
                Item(id: "tool-\(tool.id)", title: tool.displayName, symbol: tool.symbol, detail: tool.summary, enabled: idle) {
                    Task { await model.open(tool, in: p) }
                }
            }),
            ItemGroup(id: "maintenance", title: l10n.tr("tools.maintenance_card"), items: [
                Item(id: "restart", title: l10n.tr("tools.restart_win_btn"), symbol: "arrow.clockwise",
                     detail: l10n.tr("tools.restart_win_detail"), enabled: idle) {
                    Task { await model.wineboot(.restart, in: p, status: l10n.tr("splash.restarting_windows")) }
                },
                Item(id: "update", title: l10n.tr("tools.update_prefix_btn"), symbol: "arrow.triangle.2.circlepath",
                     detail: l10n.tr("tools.update_prefix_detail"), enabled: idle) {
                    Task { await model.wineboot(.update, in: p, status: l10n.tr("splash.updating")) }
                },
                Item(id: "shutdown", title: l10n.tr("menu.shut_down"), symbol: "power",
                     detail: l10n.tr("tools.shut_down_detail"), enabled: idle) {
                    Task { await model.shutDown(p) }
                },
                Item(id: "force", title: l10n.tr("menu.force_shut_down"), symbol: "xmark.octagon",
                     detail: l10n.tr("tools.force_shut_down_detail"), enabled: idle, destructive: true) {
                    Task { await model.forceShutDown(p) }
                },
            ]),
            ItemGroup(id: "files", title: l10n.tr("tools.files_card"), items: [
                Item(id: "drivec", title: l10n.tr("tools.c_drive_label"), symbol: "internaldrive") {
                    NSWorkspace.shared.open(p.driveC)
                },
                Item(id: "logs", title: l10n.tr("tools.logs_label"), symbol: "doc.text", detail: l10n.tr("tools.logs_detail")) {
                    try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(logs)
                },
                Item(id: "collect", title: l10n.tr("tools.collect_logs_btn"), symbol: "archivebox",
                     detail: l10n.tr("tools.collect_logs_detail")) {
                    Task { await model.collectLogs(for: p) }
                },
            ]),
        ]
    }

    // MARK: Add New

    private var addGroups: [ItemGroup] {
        let p = target
        let idle = p.map { model.busy[$0.id] == nil } ?? false
        let stopped = p.map { !model.isRunning($0) } ?? false
        return [
            ItemGroup(id: "prefixes", title: l10n.tr("shell.prefixes_section"), items: [
                Item(id: "new-prefix", title: l10n.tr("shell.add_prefix"), symbol: "shippingbox",
                     enabled: !model.usableRuntimes.isEmpty, action: newPrefix),
                Item(id: "import", title: l10n.tr("bottle.import_btn"), symbol: "square.and.arrow.down",
                     enabled: !model.usableRuntimes.isEmpty, action: importBottle),
                Item(id: "duplicate", title: l10n.tr("context.duplicate"), symbol: "plus.square.on.square",
                     detail: l10n.tr("details.duplicate_detail"), enabled: idle) {
                    if let p { Task { await model.duplicate(p) } }
                },
                Item(id: "snapshot", title: l10n.tr("snapshot.take_now"), symbol: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                     enabled: idle && stopped) {
                    if let p { Task { await model.takeSnapshot(of: p) } }
                },
            ]),
            ItemGroup(id: "programs", title: l10n.tr("detail.tab_programs"), items: [
                Item(id: "installer", title: l10n.tr("detail.run_installer"), symbol: "arrow.down.circle", enabled: idle) {
                    guard let p, let url = Panels.chooseExecutable(message: l10n.tr("dialog.choose_executable", p.name)) else { return }
                    model.runInstaller(url, in: p)
                },
                Item(id: "program", title: l10n.tr("detail.add_program"), symbol: "plus.app", enabled: idle) {
                    guard let p, let url = Panels.chooseExecutable(in: p.driveC, message: l10n.tr("dialog.choose_program_in_prefix")) else { return }
                    let name = url.deletingPathExtension().lastPathComponent
                    model.addProgram(Program(name: name, windowsPath: WindowsPath.windowsPath(for: url, inPrefix: p.directory)), to: p)
                },
                Item(id: "find", title: l10n.tr("detail.find_installed"), symbol: "magnifyingglass",
                     detail: l10n.tr("detail.find_installed_help"), enabled: idle) {
                    if let p { model.findInstalledPrograms(in: p) }
                },
            ]),
            ItemGroup(id: "profiles", title: l10n.tr("shell.add_section_profiles"), items: [
                Item(id: "profile", title: l10n.tr("shell.add_profile"), symbol: "square.stack.3d.up", enabled: idle) {
                    if let p { model.saveProfile(p.metadata.settings, suggestedName: p.name, markingPrefix: p) }
                },
                Item(id: "profiles", title: l10n.tr("profile.manager_button"), symbol: "square.stack.3d.up.badge.automatic") {
                    model.showsProfileManager = true
                },
                Item(id: "tag", title: l10n.tr("shell.add_tag"), symbol: "tag") {
                    model.askForNewTag(assignTo: prefix)
                },
            ]),
            ItemGroup(id: "runtimes", title: l10n.tr("settings.runtimes_card"), items: [
                Item(id: "download-runtime", title: l10n.tr("shell.add_runtime_download"), symbol: "arrow.down.circle.dotted",
                     action: openSettings),
                Item(id: "runtime-folder", title: l10n.tr("main.add_runtime_btn"), symbol: "folder.badge.plus") {
                    if let folder = Panels.chooseFolder(message: l10n.tr("dialog.choose_runtime_folder")) { model.addRuntime(from: folder) }
                },
            ]),
        ]
    }
}
