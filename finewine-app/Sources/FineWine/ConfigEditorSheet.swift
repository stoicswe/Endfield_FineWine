import AppKit
import SwiftUI
import FineWineCore

/// Edits a game's settings file: as names and values where its format is known (INI, CFG,
/// JSON, XML, name=value), else as text. Values are changed in place, so the rest of the file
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
                    valuesList(document)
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

    // MARK: Values

    private struct SectionGroup: Identifiable {
        let id: String
        var entries: [ConfigEntry]
    }

    private func sections(_ document: ConfigDocument) -> [SectionGroup] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        var order: [String] = []
        var bySection: [String: [ConfigEntry]] = [:]
        for entry in document.entries {
            if !needle.isEmpty,
               !(entry.key.localizedCaseInsensitiveContains(needle) || entry.section.localizedCaseInsensitiveContains(needle)
                 || (changes[entry.id] ?? entry.value).localizedCaseInsensitiveContains(needle)) { continue }
            if bySection[entry.section] == nil { order.append(entry.section) }
            bySection[entry.section, default: []].append(entry)
        }
        return order.map { SectionGroup(id: $0, entries: bySection[$0] ?? []) }
    }

    private func valuesList(_ document: ConfigDocument) -> some View {
        List {
            ForEach(sections(document)) { section in
                Section(section.id.isEmpty ? l10n.tr("editor.top_level") : section.id) {
                    ForEach(section.entries) { entry in valueRow(entry) }
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func valueRow(_ entry: ConfigEntry) -> some View {
        let changed = changes[entry.id] != nil
        return HStack(spacing: 10) {
            Circle().fill(changed ? Look.accent : .clear).frame(width: 6, height: 6)
            Text(entry.key)
                .font(.body.monospaced())
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 260, alignment: .leading)
                .help(entry.section.isEmpty ? entry.key : "\(entry.section) › \(entry.key)")
            if entry.kind == .bool, ["true", "false"].contains((changes[entry.id] ?? entry.value).lowercased()) {
                Toggle(isOn: Binding(
                    get: { (changes[entry.id] ?? entry.value).lowercased() == "true" },
                    set: { on in
                        // keeps the case the file uses (True, TRUE, true)
                        let word = on ? "true" : "false"
                        let styled = entry.value.first?.isUppercase == true
                            ? (entry.value == entry.value.uppercased() ? word.uppercased() : word.capitalized) : word
                        set(entry, styled)
                    })) { EmptyView() }
                    .toggleStyle(.switch)
                    .labelsHidden()
                Spacer()
            } else {
                TextField(entry.key, text: Binding(get: { changes[entry.id] ?? entry.value }, set: { set(entry, $0) }))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .labelsHidden()
            }
            if changed {
                Button { changes[entry.id] = nil } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless)
                    .help(l10n.tr("editor.revert_value", entry.value))
            }
        }
    }

    private func set(_ entry: ConfigEntry, _ value: String) {
        problem = nil
        notice = nil
        changes[entry.id] = value == entry.value ? nil : value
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
