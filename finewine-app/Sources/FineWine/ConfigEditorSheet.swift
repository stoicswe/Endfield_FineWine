import AppKit
import SwiftUI
import FineWineCore

/// Edits a game's settings file: as a native settings screen where its format is known (INI,
/// CFG, JSON, XML, Lua tables, name=value; `ConfigForm`), or raw, as the file's text. Values are changed in place, so the rest of the file
/// stays as the game wrote it. The file is backed up before every write
/// (`GameFileBackups`), and writing while the prefix runs needs a confirmation: a game that is
/// running usually writes its settings again when it quits.
struct ConfigEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    let prefix: Prefix
    let file: GameFile
    var saved: () -> Void

    enum Mode: Hashable { case values, text }

    @State private var contents: TextFileContents?
    @State private var notText = false
    @State private var loadedDate: Date?
    @State private var text = ""
    @State private var format: ConfigFormat = .text
    @State private var document: ConfigDocument?
    @State private var changes: [Int: String] = [:]
    @State private var mode: Mode = .values
    @State private var search = ""
    @State private var selectedSection: String?
    @State private var problem: String?
    @State private var notice: String?
    @State private var backups: [GameFileBackups.Backup] = []
    @State private var confirmingRunning = false
    @State private var confirmingChanged = false
    @State private var confirmingClose = false

    private var isDirty: Bool {
        guard let contents else { return false }
        return !changes.isEmpty || text != contents.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if notText {
                EmptyState(symbol: "doc.questionmark", title: l10n.tr("editor.not_text_title"),
                           message: l10n.tr("editor.not_text_msg")) {
                    Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }.fwButton()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if contents == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                toolbar
                if mode == .values, let document {
                    settingsForm(document)
                } else {
                    if mode == .values {
                        Text(l10n.tr("editor.no_values", formatName(format)))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    PlainTextEditor(text: $text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if let notice {
                Label(notice, systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            footer
        }
        .padding(20)
        .frame(minWidth: 760, idealWidth: 860, minHeight: 540, idealHeight: 680)
        .background { Backdrop() }
        .onAppear(perform: load)
        .confirmationDialog(l10n.tr("editor.running_title", prefix.name), isPresented: $confirmingRunning) {
            Button(l10n.tr("editor.save_anyway"), role: .destructive) { save(skipRunningCheck: true) }
        } message: {
            Text(l10n.tr("editor.running_msg"))
        }
        .confirmationDialog(l10n.tr("editor.changed_title"), isPresented: $confirmingChanged) {
            Button(l10n.tr("editor.overwrite"), role: .destructive) { save(skipRunningCheck: true, skipChangedCheck: true) }
            Button(l10n.tr("editor.reload")) { load() }
        } message: {
            Text(l10n.tr("editor.changed_msg"))
        }
        .confirmationDialog(l10n.tr("editor.discard_title"), isPresented: $confirmingClose) {
            Button(l10n.tr("editor.discard"), role: .destructive) { dismiss() }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text(LanguageManager.bidiIsolated(file.url.path))
                    .font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    .textSelection(.enabled)
            }
            Spacer()
            if model.isRunning(prefix) {
                Pill(text: l10n.tr("app.running"), symbol: "play.fill", tint: .orange)
                    .help(l10n.tr("editor.running_help"))
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker(l10n.tr("editor.view_label"), selection: Binding(get: { mode }, set: switchMode)) {
                Text(l10n.tr("editor.mode_values")).tag(Mode.values)
                Text(l10n.tr("editor.mode_text")).tag(Mode.text)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Picker(l10n.tr("editor.format_label"), selection: Binding(get: { format }, set: switchFormat)) {
                ForEach(ConfigFormat.allCases, id: \.self) { Text(formatName($0)).tag($0) }
            }
            .fixedSize()
            .help(l10n.tr("editor.format_help"))
            if mode == .values, document != nil {
                TextField(l10n.tr("gamefiles.search"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
            }
            Spacer()
            Text(encodingName).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            Menu {
                if backups.isEmpty {
                    Text(l10n.tr("editor.no_backups"))
                } else {
                    Section(l10n.tr("editor.restore_section")) {
                        ForEach(backups) { backup in
                            Button(backup.date.formatted(date: .abbreviated, time: .standard)) { restore(backup) }
                        }
                    }
                    Divider()
                    Button(l10n.tr("editor.show_backups")) {
                        if let first = backups.first { NSWorkspace.shared.activateFileViewerSelecting([first.url]) }
                    }
                }
            } label: {
                Label(l10n.tr("editor.backups"), systemImage: "clock.arrow.circlepath")
            }
            .fwButton()
            .fixedSize()
            .disabled(notText)
            Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                .fwButton()
            Spacer()
            if isDirty {
                Button(l10n.tr("app.revert")) { load() }.fwButton()
            }
            Button(l10n.tr("app.close")) {
                if isDirty { confirmingClose = true } else { dismiss() }
            }
            .fwButton()
            .keyboardShortcut(.cancelAction)
            Button(l10n.tr("app.save")) { save() }
                .fwProminentButton()
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!isDirty)
        }
    }

    // MARK: Settings

    /// The settings screen: the file's sections in a sidebar (when there are several) and their
    /// values as native controls in a grouped form, all worked out from the file (`ConfigForm`).
    private func settingsForm(_ document: ConfigDocument) -> some View {
        let all = ConfigForm.sections(for: document)
        let needle = search.trimmingCharacters(in: .whitespaces)
        let visible: [ConfigFormSection]
        if !needle.isEmpty {
            visible = all.compactMap { section in
                if sectionTitle(section).localizedCaseInsensitiveContains(needle) { return section }
                var section = section
                section.settings = section.settings.filter {
                    $0.label.localizedCaseInsensitiveContains(needle) || $0.key.localizedCaseInsensitiveContains(needle)
                        || (changes[$0.id] ?? $0.value).localizedCaseInsensitiveContains(needle)
                }
                return section.settings.isEmpty ? nil : section
            }
        } else if all.count > 1 {
            visible = all.filter { $0.id == (selectedSection ?? all.first?.id) }
        } else {
            visible = all
        }
        return HStack(spacing: 0) {
            if all.count > 1 {
                List(selection: Binding(get: { selectedSection ?? all.first?.id }, set: { selectedSection = $0 })) {
                    ForEach(all) { section in
                        HStack {
                            Label(sectionTitle(section), systemImage: symbol(for: section))
                            Spacer()
                            let edited = section.settings.filter { changes[$0.id] != nil }.count
                            if edited > 0 { Text("\(edited)").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(Optional(section.id))
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 220)
                .disabled(!needle.isEmpty)
                .opacity(needle.isEmpty ? 1 : 0.5)
                Divider()
            }
            if visible.isEmpty {
                Text(l10n.tr("gamefiles.no_match", file.url.lastPathComponent))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    ForEach(visible) { section in
                        Section(all.count > 1 && needle.isEmpty ? "" : sectionTitle(section)) {
                            ForEach(section.settings) { settingRow($0) }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
    }

    private func sectionTitle(_ section: ConfigFormSection) -> String {
        section.title.isEmpty ? l10n.tr("editor.top_level") : section.title
    }

    private func symbol(for section: ConfigFormSection) -> String {
        let name = (section.id + " " + section.title).lowercased()
        let symbols: [([String], String)] = [
            (["graphic", "video", "display", "render", "gfx", "screen", "resolution", "quality", "shadow"], "display"),
            (["audio", "sound", "volume", "music", "voice"], "speaker.wave.2"),
            (["input", "control", "key", "bind", "mouse", "gamepad", "controller"], "keyboard"),
            (["network", "online", "server", "net"], "network"),
            (["account", "user", "profile", "player"], "person.crop.circle"),
            (["language", "locale", "text", "subtitle"], "character.bubble"),
            (["game", "gameplay", "difficulty"], "gamecontroller"),
        ]
        return symbols.first { $0.0.contains(where: name.contains) }?.1 ?? "slider.horizontal.3"
    }

    @ViewBuilder
    private func settingRow(_ setting: ConfigSetting) -> some View {
        let current = changes[setting.id] ?? setting.value
        let text = Binding(get: { changes[setting.id] ?? setting.value }, set: { set(setting, $0) })
        switch setting.control {
        case .toggle(let on, let off):
            Toggle(isOn: Binding(get: { current.lowercased() == on.lowercased() }, set: { set(setting, $0 ? on : off) })) {
                rowLabel(setting)
            }
            .toggleStyle(.switch)
        case .choice(let options):
            Picker(selection: text) {
                ForEach(options.contains(current) ? options : options + [current], id: \.self) { Text($0).tag($0) }
            } label: {
                rowLabel(setting)
            }
            .pickerStyle(.menu)
        case .integer, .decimal:
            LabeledContent {
                HStack(spacing: 4) {
                    TextField(setting.label, text: text)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 110)
                    Stepper(setting.label,
                            onIncrement: { set(setting, ConfigForm.stepped(current, by: 1, control: setting.control)) },
                            onDecrement: { set(setting, ConfigForm.stepped(current, by: -1, control: setting.control)) })
                        .labelsHidden()
                }
            } label: {
                rowLabel(setting)
            }
        case .text:
            LabeledContent {
                TextField(setting.label, text: text)
                    .labelsHidden()
                    .frame(minWidth: 220)
            } label: {
                rowLabel(setting)
            }
        }
    }

    private func rowLabel(_ setting: ConfigSetting) -> some View {
        let changed = changes[setting.id] != nil
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(setting.label)
                if changed {
                    Button { changes[setting.id] = nil } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(Look.accent)
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.tr("editor.revert_value", setting.value))
                }
            }
            if setting.key != setting.label {
                Text(setting.key).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func set(_ setting: ConfigSetting, _ value: String) {
        problem = nil
        notice = nil
        changes[setting.id] = value == setting.value ? nil : value
    }

    // MARK: Modes and formats

    private func formatName(_ format: ConfigFormat) -> String { l10n.tr("editor.format_\(format.rawValue)") }

    private var encodingName: String {
        switch contents?.encoding {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 (BOM)"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .windows1252: return "Windows-1252"
        case nil: return ""
        }
    }

    /// Puts the changed values into the text. False (with the reason shown) when one does not fit.
    private func commitValues() -> Bool {
        guard let document, !changes.isEmpty else { return true }
        do {
            text = try document.applying(changes)
            changes = [:]
            self.document = ConfigDocument.parse(text, format: format)
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    private func switchMode(_ new: Mode) {
        guard new != mode else { return }
        problem = nil
        if new == .text {
            guard commitValues() else { return }
        } else {
            document = ConfigDocument.parse(text, format: format)
            if document == nil, format != .text { problem = l10n.tr("editor.no_values", formatName(format)) }
        }
        mode = new
    }

    private func switchFormat(_ new: ConfigFormat) {
        guard new != format, commitValues() else { return }
        format = new
        document = ConfigDocument.parse(text, format: new)
        problem = nil
    }

    // MARK: Loading and saving

    private func load() {
        problem = nil
        notice = nil
        changes = [:]
        backups = GameFileBackups.backups(of: file.url, prefix: prefix.directory)
        loadedDate = (try? file.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let data = try? Data(contentsOf: file.url), let decoded = TextFileContents.decode(data) else {
            notText = true
            return
        }
        notText = false
        contents = decoded
        text = decoded.text
        format = ConfigFormat.guess(fileName: file.url.lastPathComponent, text: decoded.text)
        document = ConfigDocument.parse(decoded.text, format: format)
        if document == nil { mode = .text }
    }

    private func save(skipRunningCheck: Bool = false, skipChangedCheck: Bool = false) {
        problem = nil
        guard var contents else { return }
        if mode == .values { guard commitValues() else { return } }
        if !skipRunningCheck, model.isRunning(prefix) {
            confirmingRunning = true
            return
        }
        let now = (try? file.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if !skipChangedCheck, let loadedDate, let now, now != loadedDate {
            confirmingChanged = true
            return
        }
        contents.text = text
        do {
            try GameFileBackups.write(contents.encoded(), to: file.url, prefix: prefix.directory)
            load()
            notice = l10n.tr("editor.saved")
            saved()
        } catch {
            problem = l10n.tr("editor.err_save", error.localizedDescription)
        }
    }

    private func restore(_ backup: GameFileBackups.Backup) {
        do {
            try GameFileBackups.restore(backup, to: file.url, prefix: prefix.directory)
            load()
            notice = l10n.tr("editor.restored", backup.date.formatted(date: .abbreviated, time: .standard))
            saved()
        } catch {
            problem = l10n.tr("editor.err_save", error.localizedDescription)
        }
    }
}

/// A plain-text editor for settings files: no smart quotes, dashes, replacements or spelling
/// corrections, which would change what the game reads.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.delegate = context.coordinator
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}
