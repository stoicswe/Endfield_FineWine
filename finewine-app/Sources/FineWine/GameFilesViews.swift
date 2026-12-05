import AppKit
import SwiftUI
import FineWineCore

/// The Game Files tab: what games keep in the prefix's user folders (Documents, Saved Games,
/// AppData), with a way to keep Documents inside the prefix, bring files over from the Mac's
/// Documents, show them in the Finder and edit settings files.
struct GameFilesTab: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    @State private var root: GameFileRoot = .documents
    @State private var groups: [GameFileGroup] = []
    @State private var loading = false
    @State private var linked = false
    @State private var search = ""
    @State private var expanded: Set<String> = []
    @State private var editing: GameFile?
    @State private var copying = false
    @State private var confirmingKeep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            documentsCard
            filesCard
        }
        .task(id: "\(root.rawValue)|\(prefix.metadata.appliedSettings?.foldersKeptInPrefix.map(\.rawValue) ?? [])") { await reload() }
        .sheet(item: $editing) { file in
            ConfigEditorSheet(prefix: prefix, file: file) { Task { await reload() } }
                .environmentObject(model)
        }
        .sheet(isPresented: $copying) {
            DocumentsCopySheet(prefix: prefix) { Task { await reload() } }
                .environmentObject(model)
        }
        .confirmationDialog(l10n.tr("gamefiles.keep_confirm_title"), isPresented: $confirmingKeep) {
            Button(l10n.tr("gamefiles.keep_action")) { keepDocuments() }
        } message: {
            Text(l10n.tr("gamefiles.keep_confirm_msg"))
        }
    }

    // MARK: Documents

    private var documentsCard: some View {
        Card(title: l10n.tr("gamefiles.documents_card"), symbol: linked ? "link" : "folder.fill.badge.person.crop",
             footnote: l10n.tr(linked ? "gamefiles.documents_linked_footnote" : "gamefiles.documents_kept_footnote")) {
            if linked {
                Text(l10n.tr("gamefiles.documents_linked"))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(l10n.tr("gamefiles.keep_button")) { confirmingKeep = true }
                        .fwProminentButton()
                        .disabled(model.isRunning(prefix))
                        .help(model.isRunning(prefix) ? l10n.tr("gamefiles.quit_first") : "")
                    Button(l10n.tr("gamefiles.show_mac_documents")) {
                        NSWorkspace.shared.open(ProtectedMacFolder.documents.macURL())
                    }
                    .fwButton()
                }
            } else {
                Text(l10n.tr("gamefiles.documents_kept"))
                    .fixedSize(horizontal: false, vertical: true)
                if let folder = GameFiles.folder(.documents, in: prefix.directory) {
                    Text(LanguageManager.bidiIsolated(folder.path))
                        .font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack {
                    Button(l10n.tr("app.show_in_finder")) { reveal(.documents) }.fwButton()
                    Button(l10n.tr("gamefiles.copy_button")) { copying = true }
                        .fwButton()
                        .help(l10n.tr("gamefiles.copy_help"))
                }
            }
        }
    }

    private func keepDocuments() {
        guard !model.isRunning(prefix) else { return }
        let updated = MacFolderPermissions.shared.keep(.documents, in: prefix)
        linked = GameFiles.documentsLinkedToMac(in: updated.directory)
        if !linked { copying = true }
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

    private var filesCard: some View {
        Card(title: l10n.tr("gamefiles.files_card"), symbol: "doc.on.doc", footnote: l10n.tr("gamefiles.files_footnote")) {
            HStack(spacing: 8) {
                Picker(l10n.tr("gamefiles.folder_label"), selection: $root) {
                    ForEach(GameFileRoot.allCases) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                TextField(l10n.tr("gamefiles.search"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                    .fwButton()
                    .help(l10n.tr("gamefiles.refresh"))
                Button(l10n.tr("app.show_in_finder")) { reveal(root) }
                    .fwButton()
                    .disabled(root == .documents && linked)
            }
            if root == .documents && linked {
                Text(l10n.tr("gamefiles.linked_not_listed"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if filtered.isEmpty && !loading {
                Text(l10n.tr(search.isEmpty ? "gamefiles.empty" : "gamefiles.no_match", root.displayName))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filtered) { group in
                    Divider()
                    groupView(group)
                }
            }
        }
    }

    private func groupView(_ group: GameFileGroup) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { expanded.contains(group.id) || !search.isEmpty || filtered.count == 1 },
            set: { if $0 { expanded.insert(group.id) } else { expanded.remove(group.id) } })) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.files) { file in fileRow(file) }
            }
            .padding(.leading, 4)
            .padding(.top, 4)
        } label: {
            HStack {
                Image(systemName: group.name.isEmpty ? "doc" : "folder").foregroundStyle(Look.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.name.isEmpty ? l10n.tr("gamefiles.loose_files", root.displayName) : group.name)
                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(l10n.tr("gamefiles.group_detail", group.files.count,
                                 ByteCountFormatter.string(fromByteCount: group.totalSize, countStyle: .file),
                                 group.lastModified?.formatted(date: .abbreviated, time: .shortened) ?? "—"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([group.folder]) }
                    .fwButton()
                    .controlSize(.small)
            }
        }
    }

    private func fileRow(_ file: GameFile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: file.isSettingsFile ? "slider.horizontal.3" : "doc")
                .foregroundStyle(file.isSettingsFile ? Look.accent : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) · \(file.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if file.isSettingsFile {
                Button(l10n.tr("app.edit")) { editing = file }
                    .fwButton()
                    .controlSize(.small)
            }
            Menu {
                if !file.isSettingsFile {
                    Button(l10n.tr("gamefiles.open_as_text")) { editing = file }
                }
                Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fwButton()
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func reveal(_ root: GameFileRoot) {
        guard let folder = GameFiles.folder(root, in: prefix.directory) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func reload() async {
        let directory = prefix.directory, root = root
        loading = true
        defer { loading = false }
        let (isLinked, found) = await Task.detached(priority: .userInitiated) { () -> (Bool, [GameFileGroup]) in
            let isLinked = GameFiles.documentsLinkedToMac(in: directory)
            if root == .documents && isLinked { return (true, []) }
            return (isLinked, GameFiles.scan(root, in: directory))
        }.value
        linked = isLinked
        groups = found
    }
}

// MARK: - Copying from the Mac's Documents

/// Picks what to copy from the Mac's Documents into the prefix's own, and copies it. Nothing
/// in the Mac's Documents is moved or deleted.
struct DocumentsCopySheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    let prefix: Prefix
    var done: () -> Void

    @State private var candidates: [DocumentsCopy.Candidate] = []
    @State private var chosen: Set<String> = []
    @State private var state: LoadState = .loading
    @State private var copying = false

    enum LoadState { case loading, ready, refused, missing }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.tr("gamefiles.copy_title", prefix.name)).font(.title2.weight(.semibold))
            Text(l10n.tr("gamefiles.copy_explain")).fixedSize(horizontal: false, vertical: true)
            Group {
                switch state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                case .refused:
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.tr("gamefiles.copy_refused")).fixedSize(horizontal: false, vertical: true)
                        Button(l10n.tr("macfolder.open_settings")) { MacFolderPermissions.openPrivacySettings() }.fwButton()
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                case .missing:
                    Text(l10n.tr("gamefiles.copy_nothing")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                case .ready:
                    List(candidates) { item in
                        Toggle(isOn: Binding(get: { chosen.contains(item.id) },
                                             set: { if $0 { chosen.insert(item.id) } else { chosen.remove(item.id) } })) {
                            HStack {
                                Image(systemName: item.isFolder ? "folder" : "doc").foregroundStyle(.secondary)
                                Text(item.relativePath).lineLimit(1).truncationMode(.middle)
                                if item.suggested { Pill(text: l10n.tr("gamefiles.suggested"), tint: Look.accent) }
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                    .frame(minHeight: 260)
                }
            }
            HStack {
                if copying { ProgressView().controlSize(.small) }
                Spacer()
                Button(l10n.tr("app.cancel")) { dismiss() }
                    .fwButton()
                    .keyboardShortcut(.cancelAction)
                Button(l10n.tr("gamefiles.copy_action", chosen.count)) { copy() }
                    .fwProminentButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty || copying || model.isRunning(prefix))
            }
        }
        .padding(22)
        .frame(width: 560)
        .background { Backdrop() }
        .task { await load() }
    }

    private func load() async {
        let names = [prefix.name] + prefix.metadata.programs.map(\.name)
            + prefix.metadata.programs.map { ($0.windowsPath.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent }
        let documents = ProtectedMacFolder.documents.macURL()
        // The first time, macOS asks whether FineWine may use Documents; this waits for it.
        let (access, found) = await Task.detached { () -> (MacFolderAccess.Access, [DocumentsCopy.Candidate]) in
            let access = MacFolderAccess.access(to: documents)
            guard access == .allowed else { return (access, []) }
            return (access, DocumentsCopy.candidates(in: documents, matching: names))
        }.value
        switch access {
        case .refused: state = .refused
        case .missing: state = .missing
        case .allowed:
            candidates = found
            chosen = Set(found.filter(\.suggested).map(\.id))
            state = found.isEmpty ? .missing : .ready
        }
    }

    private func copy() {
        guard let target = GameFiles.folder(.documents, in: prefix.directory) else { return }
        let paths = candidates.map(\.id).filter(chosen.contains)
        let source = ProtectedMacFolder.documents.macURL()
        copying = true
        model.busy[prefix.id] = l10n.tr("gamefiles.copying")
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<DocumentsCopy.Result, Error> in
                Result { try DocumentsCopy.copy(paths, from: source, into: target) }
            }.value
            model.busy[prefix.id] = nil
            copying = false
            switch outcome {
            case .success(let result):
                var message = l10n.tr("gamefiles.copied_msg", result.copied)
                if !result.skipped.isEmpty {
                    let shown = result.skipped.prefix(8).joined(separator: "\n")
                    message += "\n\n" + l10n.tr("gamefiles.skipped_msg", result.skipped.count) + "\n" + shown
                    if result.skipped.count > 8 { message += "\n…" }
                }
                model.alert = AppAlert(title: l10n.tr("gamefiles.copied_title"), message: message)
            case .failure(let error):
                model.show(error, title: l10n.tr("gamefiles.err_copy"))
            }
            done()
            dismiss()
        }
    }
}
