import SwiftUI
import AppKit
import FineWineCore

/// One prefix: its name and tags (location, runtime, Steam, size, the user's tags) over the
/// section chosen in the toolbar (Programs, Configuration, Game Files, Details).
struct PrefixDetailView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    @Binding var section: PrefixSection
    /// The toolbar's search text: each section filters what it shows by it.
    let search: String

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch section {
                case .configuration:
                    // scrolls by itself: its Apply button floats over the settings
                    ConfigurationTab(prefix: prefix, search: search)
                case .files:
                    GameFilesTab(prefix: prefix, search: search)
                case .programs:
                    ScrollView {
                        ProgramsTab(prefix: prefix, search: search)
                            .padding(20)
                            .frame(maxWidth: .infinity)
                    }
                case .details:
                    DetailsTab(prefix: prefix, search: search)
                }
            }
            .disabled(model.busy[prefix.id] != nil)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(prefix.name).font(.title2.weight(.semibold)).lineLimit(1)
                PrefixTagLine(prefix: prefix, section: $section)
            }
            Spacer()
            if let status = model.busy[prefix.id] {
                if let copy = model.copies[prefix.id] {
                    ProgressView(value: copy.fraction).frame(width: 90)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(status).foregroundStyle(.secondary).monospacedDigit()
                if model.copies[prefix.id] != nil {
                    Button(l10n.tr("app.cancel")) { model.cancelCopy(prefix.id) }.fwButton()
                }
            } else if model.isRunning(prefix) {
                Menu {
                    Button(l10n.tr("menu.shut_down")) { Task { await model.shutDown(prefix) } }
                    Button(l10n.tr("menu.force_shut_down"), role: .destructive) { Task { await model.forceShutDown(prefix) } }
                } label: {
                    Label(l10n.tr("menu.shut_down"), systemImage: "power")
                } primaryAction: {
                    Task { await model.shutDown(prefix) }
                }
                .menuStyle(.button).buttonStyle(.glass)
                .fwButton()
                .fixedSize()
                .help(l10n.tr("detail.stop_prefix_help"))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }
}

/// A prefix's tags, in one row: where it is kept, its runtime, Steam, its profile, its size,
/// whether it runs, and the user's own tags. Location and runtime open a menu.
struct PrefixTagLine: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.openSettings) private var openSettings
    let prefix: Prefix
    @Binding var section: PrefixSection

    var body: some View {
        let busy = model.busy[prefix.id] != nil
        FlowLayout(spacing: 6) {
            Menu {
                Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([prefix.directory]) }
                Menu(l10n.tr("move.menu")) { MoveDestinations(prefix: prefix) }
                    .disabled(busy || model.isRunning(prefix))
                Button(l10n.tr("context.duplicate")) { Task { await model.duplicate(prefix) } }
                    .disabled(busy)
            } label: {
                Pill(text: model.placeName(prefix.place), symbol: model.placeSymbol(prefix.place))
            }
            .menuStyle(.button).buttonStyle(.glass)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(l10n.tr("shell.location_help", prefix.directory.path))

            Menu {
                Button(l10n.tr("shell.change_runtime")) { section = .configuration }
                Button(l10n.tr("shell.manage_runtimes")) { openSettings() }
            } label: {
                if let runtime = model.runtime(for: prefix) {
                    Pill(text: runtime.name, symbol: "cpu")
                } else {
                    Pill(text: l10n.tr("detail.no_runtime"), symbol: "exclamationmark.triangle", tint: .orange)
                }
            }
            .menuStyle(.button).buttonStyle(.glass)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            if prefix.isSteamPrefix, let appID = prefix.metadata.steamAppID {
                // made by the Steam tool for a game in the Steam library
                Pill(text: l10n.tr("steam.prefix_pill"), symbol: "gamecontroller.fill", tint: Look.accent)
                    .help(l10n.tr("steam.prefix_pill_help", appID))
            }
            if let profile = model.profile(for: prefix) {
                Pill(text: profile.settings == prefix.metadata.settings
                        ? profile.name : l10n.tr("profile.pill_changed", profile.name),
                     symbol: "square.stack.3d.up")
                    .help(l10n.tr("profile.pill_help"))
            }
            if let size = model.sizeText(for: prefix) {
                Pill(text: size, symbol: "internaldrive").help(l10n.tr("prefix.size_help"))
            }
            if model.isRunning(prefix) { Pill(text: l10n.tr("app.running"), symbol: "play.fill", tint: .green) }
            if prefix.metadata.settings != prefix.metadata.appliedSettings {
                Pill(text: l10n.tr("detail.settings_not_applied"), symbol: "clock.arrow.circlepath", tint: .orange)
            }
            ForEach(model.tags(for: prefix)) { TagPill(tag: $0) }
        }
    }
}

// MARK: - Programs

/// The prefix's programs as a grid of icons: a click plays one, a right-click offers the rest.
private struct ProgramsTab: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    let search: String

    private var shown: [Program] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return prefix.metadata.programs }
        return prefix.metadata.programs.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        if prefix.metadata.programs.isEmpty {
            EmptyState(symbol: "macwindow.badge.plus", title: l10n.tr("detail.no_programs_title"),
                       message: l10n.tr("detail.no_programs_desc")) {
                Button {
                    if let url = Panels.chooseExecutable(message: l10n.tr("dialog.choose_executable", prefix.name)) {
                        model.runInstaller(url, in: prefix)
                    }
                } label: {
                    Label(l10n.tr("detail.run_installer"), systemImage: "arrow.down.circle")
                }
                .fwProminentButton()
                .controlSize(.large)
                Button {
                    model.findInstalledPrograms(in: prefix)
                } label: {
                    Label(l10n.tr("detail.find_installed"), systemImage: "magnifyingglass")
                }
                .fwButton()
                .help(l10n.tr("detail.find_installed_help"))
            }
            .frame(minHeight: 320)
        } else if shown.isEmpty {
            NoSearchResults(search: search)
        } else {
            LazyVGrid(columns: ProgramTile.columns, spacing: 22) {
                ForEach(shown) { program in
                    ProgramTile(prefix: prefix, program: program)
                }
            }
        }
    }
}

/// Said when the search finds nothing.
struct NoSearchResults: View {
    @ObservedObject private var l10n = LanguageManager.shared
    let search: String

    var body: some View {
        ContentUnavailableView.search(text: search)
            .frame(maxWidth: .infinity, minHeight: 240)
    }
}

/// A program as an icon with its name under it. A click plays it; a right-click offers editing,
/// its shortcut app, diagnostics and removing it.
struct ProgramTile: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    let program: Program
    /// Set on Home: the right-click menu then also opens the program's prefix, and the tooltip
    /// names it.
    var openPrefix: (() -> Void)?
    @State private var editing = false
    @State private var confirmingRemoval = false
    @State private var hovering = false

    static let columns = [GridItem(.adaptive(minimum: 116, maximum: 150), spacing: 16)]

    private var hasShortcut: Bool {
        program.shortcutPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
    }

    var body: some View {
        Button {
            model.launch(program, in: prefix)
        } label: {
            VStack(spacing: 6) {
                ProgramArtwork(prefix: prefix, program: program, size: 64)
                    .overlay(alignment: .bottomTrailing) {
                        if hovering {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 22))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Look.wine)
                                .shadow(radius: 3)
                                .offset(x: 6, y: 6)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(program.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.vertical, 10).padding(.horizontal, 6)
            .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.snappy(duration: 0.15)) { hovering = inside } }
        .help(openPrefix == nil ? l10n.tr("shell.play_help", program.name)
              : l10n.tr("shell.play_in_help", program.name, prefix.name))
        .disabled(model.busy[prefix.id] != nil)
        .contextMenu { menu }
        .sheet(isPresented: $editing) {
            ProgramEditor(prefix: model.prefix(prefix.id) ?? prefix, program: program).environmentObject(model)
        }
        .confirmationDialog(l10n.tr("detail.remove_program_title", program.name), isPresented: $confirmingRemoval) {
            Button(l10n.tr("app.remove"), role: .destructive) { model.removeProgram(program, from: prefix) }
        } message: {
            Text(l10n.tr("detail.remove_program_msg"))
        }
    }

    @ViewBuilder private var menu: some View {
        Button(l10n.tr("app.play")) { model.launch(program, in: prefix) }
        if let openPrefix {
            Button(l10n.tr("shell.open_prefix", prefix.name), action: openPrefix)
        }
        Divider()
        Button(l10n.tr("shell.edit_program")) { editing = true }
        if hasShortcut {
            Button(l10n.tr("detail.show_shortcut")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: program.shortcutPath!)])
            }
            Button(l10n.tr("detail.remove_shortcut")) { model.removeShortcut(for: program.id, in: prefix) }
        } else {
            Button(l10n.tr("detail.make_shortcut")) { model.createShortcut(for: program.id, in: prefix) }
        }
        Button(l10n.tr("shell.show_exe")) {
            if let url = WindowsPath.macURL(for: program.windowsPath, inPrefix: prefix.directory) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        Menu(l10n.tr("detail.diagnostics")) {
            Button(l10n.tr("detail.play_memory_log")) { model.launch(program, in: prefix, memoryTrace: true) }
            Button(l10n.tr("context.show_logs")) {
                let logs = model.service.paths.logs.appendingPathComponent(prefix.directory.lastPathComponent)
                try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                NSWorkspace.shared.open(logs)
            }
            Button(l10n.tr("context.collect_logs")) { Task { await model.collectLogs(for: prefix) } }
            Button(l10n.tr("context.capture_hang_snapshot")) { Task { await model.captureHangSnapshot(for: prefix) } }
                .disabled(model.hangSnapshotBlocker(for: prefix) != nil)
        }
        Divider()
        Button(l10n.tr("detail.remove_from_finewine"), role: .destructive) { confirmingRemoval = true }
    }
}

/// A program's icon: its shortcut app's, else the one in its executable (looked up once, in
/// the background), else a placeholder.
struct ProgramArtwork: View {
    let prefix: Prefix
    let program: Program
    var size: CGFloat = 64
    // Read so the icon is looked up again when a shortcut app is made again.
    @ObservedObject private var model = AppModel.shared
    @State private var image: NSImage?

    @MainActor private static let cache = NSCache<NSString, NSImage>()

    private var key: String { "\(prefix.id)|\(program.windowsPath)|\(program.iconPath ?? "")" }

    var body: some View {
        Group {
            if let path = program.shortcutPath, FileManager.default.fileExists(atPath: path) {
                ProgramIcon(shortcutPath: path, size: size)
            } else if let image {
                Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
            } else {
                ProgramIcon(shortcutPath: nil, size: size)
            }
        }
        .task(id: key) {
            if let cached = Self.cache.object(forKey: key as NSString) { image = cached; return }
            let program = program, prefix = prefix
            let data = await Task.detached(priority: .utility) { PrefixService.iconData(for: program, in: prefix) }.value
            if let data, let loaded = NSImage(data: data) {
                Self.cache.setObject(loaded, forKey: key as NSString)
                image = loaded
            }
        }
    }
}

private struct ProgramEditor: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    let prefix: Prefix
    @State var program: Program
    @State private var arguments: String
    @State private var icon: NSImage?
    /// Whether "OpenGL through Direct3D 9" is offered for the executable, worked out from it.
    @State private var glDirectOffer: GLDirect.Offer?
    private let original: Program

    init(prefix: Prefix, program: Program) {
        self.prefix = prefix
        original = program
        _program = State(initialValue: program)
        _arguments = State(initialValue: program.arguments.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " "))
    }

    /// Finder's panel, opened where the executable is now. The field stays editable for a
    /// path that cannot be picked.
    private func chooseExecutable() {
        let start = WindowsPath.folderToBrowse(from: program.windowsPath, inPrefix: prefix.directory)
        guard let url = Panels.chooseExecutable(in: start, message: l10n.tr("dialog.choose_program_in_prefix")) else { return }
        program.windowsPath = WindowsPath.windowsPath(for: url, inPrefix: prefix.directory)
    }

    /// The program as it will be saved. A new executable brings its own icon: the icon file
    /// the old one had is let go, unless another was chosen in this sheet.
    private var edited: Program {
        var result = program
        if result.windowsPath != original.windowsPath, result.iconPath == original.iconPath { result.iconPath = nil }
        return result
    }

    /// Finder's panel for an icon file, opened at the current icon file, else at the executable.
    private func chooseIcon() {
        let start = WindowsPath.folderToBrowse(from: edited.iconPath ?? program.windowsPath, inPrefix: prefix.directory)
        guard let url = Panels.chooseIcon(in: start, message: l10n.tr("editor.choose_icon_msg")) else { return }
        guard ICNS.data(fromIconFile: url) != nil else {
            model.alert = AppAlert(title: l10n.tr("editor.no_icon_title"), message: l10n.tr("editor.no_icon_msg", url.lastPathComponent))
            return
        }
        program.iconPath = WindowsPath.windowsPath(for: url, inPrefix: prefix.directory)
    }

    private var iconRow: some View {
        HStack {
            Text(l10n.tr("editor.icon_label")).frame(width: 90, alignment: .leading)
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "macwindow").font(.system(size: 20, weight: .medium)).foregroundStyle(Look.accent)
                }
            }
            .frame(width: 40, height: 40)
            Text(edited.iconPath.map(WindowsPath.lastComponent) ?? l10n.tr("editor.icon_own"))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            if edited.iconPath != nil {
                Button(l10n.tr("editor.icon_reset")) { program.iconPath = nil }.fwButton()
            }
            Button(l10n.tr("editor.choose_executable")) { chooseIcon() }.fwButton()
        }
        .task(id: [edited.iconPath ?? "", edited.windowsPath]) {
            let program = edited, prefix = prefix
            let data = await Task.detached(priority: .userInitiated) { PrefixService.iconData(for: program, in: prefix) }.value
            icon = data.flatMap(NSImage.init(data:))
        }
    }

    /// "OpenGL through Direct3D 9 (GLDirect)", for a 32-bit program with a runtime that has
    /// it; shown as well while it is on and no longer offered, so that it can be turned off.
    @ViewBuilder private var glDirectCard: some View {
        let offer = glDirectOffer ?? .runtimeLacksIt
        if offer.isOffered || program.openGLThroughDirect3D9 {
            Card(title: l10n.tr("editor.graphics_card"), symbol: "display") {
                Toggle(isOn: $program.openGLThroughDirect3D9) {
                    Text(l10n.tr("editor.gldirect_title"))
                    Text(l10n.tr("editor.gldirect_desc"))
                }
                .disabled(!offer.isOffered && !program.openGLThroughDirect3D9)
                switch offer {
                case .mayLoadOpenGL:
                    Label(l10n.tr("editor.gldirect_dynamic_note"), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                case .runtimeLacksIt, .not32Bit:
                    Label(l10n.tr("editor.gldirect_unavailable"), systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                case .importsOpenGL:
                    EmptyView()
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l10n.tr("editor.title")).font(.title2.weight(.semibold))
            Card(title: l10n.tr("editor.program_card"), symbol: "macwindow") {
                LabeledField(l10n.tr("editor.name_label"), text: $program.name)
                HStack {
                    LabeledField(l10n.tr("editor.executable_label"), text: $program.windowsPath)
                    Button(l10n.tr("editor.choose_executable")) { chooseExecutable() }.fwButton()
                }
                iconRow
                LabeledField(l10n.tr("editor.args_label"), text: $arguments, prompt: l10n.tr("editor.args_prompt"))
                LabeledField(l10n.tr("editor.start_in_label"), text: $program.workingDirectory, prompt: l10n.tr("editor.start_in_prompt"))
            }
            glDirectCard
            Card(title: l10n.tr("editor.environment_card"), symbol: "terminal",
                 footnote: l10n.tr("editor.environment_footnote")) {
                EnvironmentEditor(variables: $program.environment, refusesPrefixOnly: true)
            }
            HStack {
                Spacer()
                Button(l10n.tr("app.cancel")) { dismiss() }.fwButton().keyboardShortcut(.cancelAction)
                Button(l10n.tr("app.save")) {
                    var program = edited
                    program.arguments = ProgramScanner.splitArguments(arguments)
                    program.name = program.name.trimmingCharacters(in: .whitespaces)
                    model.update(program, in: prefix)
                    dismiss()
                }
                .fwProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(program.name.trimmingCharacters(in: .whitespaces).isEmpty || program.windowsPath.isEmpty
                          || !EnvironmentVariable.perProgramProblems(program.environment).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 540)
        .background { Backdrop() }
        .task(id: program.windowsPath) {
            let windowsPath = program.windowsPath, prefix = prefix
            let runtime = try? model.service.runtime(for: prefix)
            glDirectOffer = await Task.detached(priority: .userInitiated) {
                GLDirect.offer(forExecutableAt: WindowsPath.macURL(for: windowsPath, inPrefix: prefix.directory), runtime: runtime)
            }.value
        }
    }
}

struct LabeledField: View {
    let label: String
    @Binding var text: String
    var prompt: String = ""

    init(_ label: String, text: Binding<String>, prompt: String = "") {
        self.label = label
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        HStack {
            Text(label).frame(width: 90, alignment: .leading)
            TextField(prompt, text: $text).textFieldStyle(.roundedBorder)
        }
    }
}

/// Edits a list of name/value pairs.
struct EnvironmentEditor: View {
    @ObservedObject private var l10n = LanguageManager.shared
    @Binding var variables: [EnvironmentVariable]
    /// For one program's variables: names that are only set for the whole prefix
    /// (`EnvironmentVariable.isPrefixOnly`) are refused, with the reason under the list.
    var refusesPrefixOnly = false

    private func isRefused(_ name: String) -> Bool {
        !name.isEmpty && (!EnvironmentVariable.isValidName(name) || (refusesPrefixOnly && EnvironmentVariable.isPrefixOnly(name)))
    }

    /// The runtime's switches no setting covers, by group; one already in the list is left out.
    private var knownVariablesMenu: some View {
        let present = Set(variables.map { $0.name.uppercased() })
        return Menu {
            ForEach(KnownVariable.Group.allCases, id: \.self) { group in
                let entries = KnownVariable.all.filter {
                    $0.group == group && !present.contains($0.name)
                        && !(refusesPrefixOnly && EnvironmentVariable.isPrefixOnly($0.name))
                }
                if !entries.isEmpty {
                    Section(l10n.tr(group.titleKey)) {
                        ForEach(entries) { known in
                            Button {
                                variables.append(EnvironmentVariable(name: known.name, value: known.value))
                            } label: {
                                Text("\(known.name)=\(known.value)")
                                Text(l10n.tr(known.descriptionKey))
                            }
                        }
                    }
                }
            }
        } label: {
            Label(l10n.tr("editor.known_variables"), systemImage: "list.bullet.rectangle")
        }
        .menuStyle(.button).buttonStyle(.glass)
        .fixedSize()
        .controlSize(.small)
        .help(l10n.tr("editor.known_variables_help"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($variables) { $variable in
                HStack {
                    TextField(l10n.tr("config.env_name_placeholder"), text: $variable.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(width: 190)
                        .foregroundStyle(isRefused(variable.name) ? Color.red : Color.primary)
                    Text("=").foregroundStyle(.secondary)
                    TextField(l10n.tr("config.env_value_placeholder"), text: $variable.value)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                    Button {
                        variables.removeAll { $0.id == variable.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(l10n.tr("editor.remove_variable"))
                }
                if let known = KnownVariable.named(variable.name) {
                    Text(l10n.tr(known.descriptionKey))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4)
                }
            }
            if refusesPrefixOnly {
                ForEach(EnvironmentVariable.perProgramProblems(variables), id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button {
                    variables.append(EnvironmentVariable(name: "", value: ""))
                } label: {
                    Label(l10n.tr("editor.add_variable"), systemImage: "plus")
                }
                .fwButton()
                .controlSize(.small)
                knownVariablesMenu
            }
        }
    }
}

// MARK: - Details

/// The groups of a prefix's details, listed beside them as in the Mac's System Settings.
enum DetailsCategory: String, CaseIterable, Identifiable {
    case general, storage, windows, snapshots
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("shell.config_general")
        case .storage: return tr("storage.title")
        case .windows: return tr("details.reports_card")
        case .snapshots: return tr("snapshot.card")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "info.circle.fill"
        case .storage: return "internaldrive.fill"
        case .windows: return "macwindow"
        case .snapshots: return "clock.arrow.trianglehead.counterclockwise.rotate.90"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .storage: return .blue
        case .windows: return .indigo
        case .snapshots: return .orange
        }
    }
}

/// Details: the prefix's name, where it is kept, duplicating and deleting it (General), where
/// its space goes (Storage), what Windows reports in it, and its snapshots, a category at a time.
private struct DetailsTab: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    let search: String
    @State private var name: String
    @State private var confirmingDelete = false
    @State private var snapshot = PrefixRegistrySnapshot()
    @State private var category: DetailsCategory = .general

    init(prefix: Prefix, search: String) {
        self.prefix = prefix
        self.search = search
        _name = State(initialValue: prefix.name)
    }

    /// The texts each category is found by.
    private func texts(_ category: DetailsCategory) -> [String] {
        switch category {
        case .general:
            return [l10n.tr("details.name_card"), prefix.name, l10n.tr("details.about_card"), l10n.tr("details.created"),
                    l10n.tr("drive.stored_on_label"), l10n.tr("details.location"), prefix.directory.path,
                    model.placeName(prefix.place), l10n.tr("move.menu"), l10n.tr("details.duplicate_delete_card"),
                    l10n.tr("details.duplicate_label"), l10n.tr("details.delete_label")]
        case .storage:
            return [l10n.tr("storage.title"), l10n.tr("storage.total"), l10n.tr("storage.largest_files"),
                    l10n.tr("storage.free"), l10n.tr("storage.contents"), l10n.tr("shell.files_size")]
        case .windows:
            return [l10n.tr("details.reports_card"), l10n.tr("details.win_version"), l10n.tr("details.build"), l10n.tr("details.dpi"),
                    l10n.tr("details.retina_mode"), l10n.tr("details.virtual_desktop"), l10n.tr("details.dll_overrides")]
        case .snapshots:
            return [l10n.tr("snapshot.card"), l10n.tr("snapshot.take_now")]
        }
    }

    private var categories: [DetailsCategory] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return DetailsCategory.allCases }
        return DetailsCategory.allCases.filter { c in
            c.title.localizedCaseInsensitiveContains(needle) || texts(c).contains { $0.localizedCaseInsensitiveContains(needle) }
        }
    }

    var body: some View {
        let categories = categories
        HStack(spacing: 0) {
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
            .frame(width: 210)
            Divider()
            ScrollView {
                Group {
                    if categories.isEmpty {
                        NoSearchResults(search: search)
                    } else {
                        content
                    }
                }
                .padding(20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: search) {
            if !categories.contains(category), let first = categories.first { category = first }
        }
        .onAppear { snapshot = PrefixRegistrySnapshot.read(prefix: prefix.directory) }
        .onChange(of: prefix.metadata.appliedSettings) { snapshot = PrefixRegistrySnapshot.read(prefix: prefix.directory) }
        .confirmationDialog(l10n.tr("details.delete_confirm_title", prefix.name), isPresented: $confirmingDelete) {
            Button(l10n.tr("context.delete_action"), role: .destructive) { Task { await model.delete(prefix) } }
        } message: {
            Text(l10n.tr("details.delete_confirm_msg"))
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(category.title).font(.title2.weight(.semibold))
            switch category {
            case .general: general
            case .storage: PrefixStorageView(prefix: prefix)
            case .windows: reports
            case .snapshots: SnapshotsCard(prefix: prefix)
            }
        }
    }

    @ViewBuilder private var general: some View {
        Card(title: l10n.tr("details.name_card"), symbol: "textformat") {
            HStack {
                TextField(l10n.tr("details.name_card"), text: $name).textFieldStyle(.roundedBorder)
                Button(l10n.tr("app.rename")) { model.rename(prefix, to: name) }
                    .fwButton()
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == prefix.name)
            }
        }
        Card(title: l10n.tr("details.about_card"), symbol: "info.circle") {
            info(l10n.tr("details.created"), prefix.metadata.createdAt.formatted(date: .abbreviated, time: .shortened))
            info(l10n.tr("drive.stored_on_label"), model.placeName(prefix.place))
            info(l10n.tr("details.location"), prefix.directory.path)
            HStack {
                Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([prefix.directory]) }
                    .fwButton()
                MoveMenu(prefix: prefix)
            }
        }
        Card(title: l10n.tr("details.duplicate_delete_card"), symbol: "square.on.square") {
            Row(label: l10n.tr("details.duplicate_label"), detail: l10n.tr("details.duplicate_detail")) {
                Button(l10n.tr("app.duplicate")) { Task { await model.duplicate(prefix) } }.fwButton()
            }
            Divider()
            Row(label: l10n.tr("details.delete_label"), detail: l10n.tr("details.delete_detail")) {
                Button(l10n.tr("app.delete"), role: .destructive) { confirmingDelete = true }.fwButton()
            }
        }
    }

    private var reports: some View {
        Card(title: l10n.tr("details.reports_card"), symbol: "doc.text.magnifyingglass",
             footnote: l10n.tr("details.reports_footnote")) {
            info(l10n.tr("details.win_version"), snapshot.windowsVersion.flatMap { WindowsVersion(rawValue: $0)?.displayName } ?? snapshot.windowsVersion ?? l10n.tr("details.wine_default"))
            info(l10n.tr("details.build"), snapshot.windowsBuild ?? "—")
            info(l10n.tr("details.dpi"), snapshot.dpi.map(String.init) ?? "—")
            info(l10n.tr("details.retina_mode"), snapshot.retinaMode.map { $0 ? l10n.tr("app.on") : l10n.tr("app.off") } ?? "—")
            info(l10n.tr("details.virtual_desktop"), snapshot.virtualDesktop ?? l10n.tr("app.off"))
            info(l10n.tr("details.dll_overrides"), snapshot.dllOverrides.isEmpty ? l10n.tr("app.none")
                 : snapshot.dllOverrides.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value.isEmpty ? l10n.tr("details.disabled") : $0.value)" }.joined(separator: "\n"))
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }
}
