import AppKit
import SwiftUI
import FineWineCore

/// A row of the Game Files list: a folder of files (one game's, usually) or a file in it.
struct GameFileNode: Identifiable, Hashable {
    let id: String
    let name: String
    let size: Int64
    let modified: Date?
    let url: URL
    let file: GameFile?
    var children: [GameFileNode]?
}

/// Game Files: what games keep in the prefix's user folders (Documents, Saved Games, AppData;
/// Documents is always the prefix's own) and settings files in their install folders, laid out
/// as in the Finder: the places on the left, their folders and files as a list on the right.
/// Settings files open in an editor.
struct GameFilesTab: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    /// The toolbar's search text: it narrows the files by name.
    var search: String = ""
    @State private var root: GameFileRoot = .documents
    @State private var groups: [GameFileGroup] = []
    @State private var loading = false
    @State private var linked = false
    @State private var selection: Set<String> = []
    @State private var editing: GameFile?

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { root }, set: { if let chosen = $0 { root = chosen } })) {
                Section(l10n.tr("shell.files_places")) {
                    ForEach(GameFileRoot.allCases) { place in
                        Label(place.displayName, systemImage: symbol(place)).tag(place)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: 200)
            Divider()
            VStack(spacing: 0) {
                contentHeader
                Divider()
                content
            }
        }
        .task(id: "\(root.rawValue)|\(prefix.metadata.appliedSettings?.foldersKeptInPrefix.map(\.rawValue) ?? [])") { await reload() }
        .onChange(of: root) { selection = [] }
        .sheet(item: $editing) { file in
            ConfigEditorSheet(prefix: prefix, file: file) { Task { await reload() } }
                .environmentObject(model)
        }
    }

    private func symbol(_ place: GameFileRoot) -> String {
        switch place {
        case .documents: return "doc.text"
        case .savedGames: return "gamecontroller"
        case .roaming, .local, .localLow: return "folder"
        case .gameFolder: return "shippingbox"
        }
    }

    // MARK: Files

    private var filtered: [GameFileGroup] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            if group.name.localizedCaseInsensitiveContains(needle) { return group }
            var group = group
            group.files = group.files.filter { $0.name.localizedCaseInsensitiveContains(needle) }
            return group.files.isEmpty ? nil : group
        }
    }

    /// The groups as folders with their files in them; files lying directly in the place are
    /// listed at the top level.
    private var nodes: [GameFileNode] {
        filtered.flatMap { group -> [GameFileNode] in
            let files = group.files.map { file in
                GameFileNode(id: file.id, name: file.name, size: file.size, modified: file.modified,
                             url: file.url, file: file, children: nil)
            }
            if group.name.isEmpty { return files }
            return [GameFileNode(id: group.id, name: group.name, size: group.totalSize, modified: group.lastModified,
                                 url: group.folder, file: nil, children: files)]
        }
    }

    private func node(_ id: String) -> GameFileNode? {
        nodes.flatMap { [$0] + ($0.children ?? []) }.first { $0.id == id }
    }

    private var contentHeader: some View {
        let count = filtered.reduce(0) { $0 + $1.files.count }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(root.displayName).font(.headline)
                Text(l10n.tr("shell.files_count", count)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if loading { ProgressView().controlSize(.small) }
            Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                .fwButton()
                .help(l10n.tr("gamefiles.refresh"))
                .accessibilityLabel(l10n.tr("gamefiles.refresh"))
            Button(l10n.tr("app.show_in_finder")) { reveal(root) }
                .fwButton()
                .disabled(root == .documents && linked)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        if root == .documents && linked {
            Text(l10n.tr("gamefiles.linked_not_listed"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if nodes.isEmpty && !loading {
            if search.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView {
                    Label(root.displayName, systemImage: symbol(root))
                } description: {
                    Text(l10n.tr("gamefiles.empty", root.displayName))
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NoSearchResults(search: search)
            }
        } else {
            Table(nodes, children: \.children, selection: $selection) {
                TableColumn(l10n.tr("shell.files_name")) { node in
                    HStack(spacing: 6) {
                        Image(systemName: node.file == nil ? "folder.fill"
                              : node.file!.isSettingsFile ? "slider.horizontal.3" : "doc")
                            .foregroundStyle(node.file == nil || node.file!.isSettingsFile ? Look.accent : .secondary)
                            .frame(width: 16)
                        Text(node.name).lineLimit(1).truncationMode(.middle)
                    }
                }
                TableColumn(l10n.tr("shell.files_size")) { node in
                    Text(ByteCountFormatter.string(fromByteCount: node.size, countStyle: .file))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .width(min: 60, ideal: 80, max: 110)
                TableColumn(l10n.tr("shell.files_modified")) { node in
                    Text(node.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        .foregroundStyle(.secondary)
                }
                .width(min: 110, ideal: 150, max: 200)
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, let node = node(id) {
                    if let file = node.file {
                        Button(file.isSettingsFile ? l10n.tr("app.edit") : l10n.tr("gamefiles.open_as_text")) { editing = file }
                    }
                    Button(l10n.tr("app.show_in_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting(ids.compactMap { self.node($0)?.url })
                    }
                }
            } primaryAction: { ids in
                // A double-click edits a settings file, and shows anything else in the Finder.
                guard let id = ids.first, let node = node(id) else { return }
                if let file = node.file, file.isSettingsFile { editing = file }
                else { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            }
        }
    }

    private func reveal(_ root: GameFileRoot) {
        if root == .gameFolder {
            let folders = GameFiles.installFolders(for: prefix)
            if !folders.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(folders) }
            return
        }
        guard let folder = GameFiles.folder(root, in: prefix.directory) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func reload() async {
        let directory = prefix.directory, root = root, prefix = prefix
        loading = true
        defer { loading = false }
        let (isLinked, found) = await Task.detached(priority: .userInitiated) { () -> (Bool, [GameFileGroup]) in
            let isLinked = GameFiles.documentsLinkedToMac(in: directory)
            if root == .documents && isLinked { return (true, []) }
            if root == .gameFolder { return (isLinked, GameFiles.scanInstallFolders(for: prefix)) }
            return (isLinked, GameFiles.scan(root, in: directory))
        }.value
        linked = isLinked
        groups = found
    }
}
