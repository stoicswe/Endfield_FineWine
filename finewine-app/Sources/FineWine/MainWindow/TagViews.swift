import SwiftUI
import AppKit
import FineWineCore

// The sidebar's prefixes (list rows and grid tiles), its Filters menu (Steam, Other and one
// group per tag, runtime, location, running), the Tags menu of a prefix, and the tag manager.

// MARK: - Sidebar row

/// A prefix in the sidebar's list: its name, how many programs it has and the space it takes,
/// and whether it is running. Its tags, location and runtime are shown beside its programs.
struct PrefixSidebarRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .foregroundStyle(Look.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(prefix.name).lineLimit(1)
                Text(PrefixSidebarRow.subtitle(prefix, model: model))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            PrefixRunState(prefix: prefix)
        }
    }

    /// "3 programs · 12.4 GB".
    @MainActor static func subtitle(_ prefix: Prefix, model: AppModel) -> String {
        let count = prefix.metadata.programs.count
        let programs = count == 1 ? tr("main.program_count_single") : tr("main.program_count_multiple", count)
        return [programs, model.sizeText(for: prefix)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A spinner while FineWine works on the prefix, a green dot while it runs, else nothing.
struct PrefixRunState: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        if model.busy[prefix.id] != nil {
            ProgressView().controlSize(.small)
        } else if model.isRunning(prefix) {
            Circle().fill(.green).frame(width: 8, height: 8)
                .accessibilityLabel(l10n.tr("app.running"))
                .help(l10n.tr("app.running"))
        }
    }
}

/// A prefix in the sidebar's grid: a rounded glass window into the prefix showing small icons
/// of the programs in it (up to four), with its name and details under it.
struct PrefixGridTile: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    let selected: Bool

    private static let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        let programs = Array(prefix.metadata.programs.prefix(4))
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if programs.isEmpty {
                        Image(systemName: "shippingbox")
                            .font(.system(size: 26, weight: .regular))
                            .foregroundStyle(Look.accent.opacity(0.7))
                    } else if programs.count == 1 {
                        ProgramArtwork(prefix: prefix, program: programs[0], size: 46)
                    } else {
                        LazyVGrid(columns: [GridItem(.fixed(32), spacing: 8), GridItem(.fixed(32), spacing: 8)], spacing: 8) {
                            ForEach(programs) { ProgramArtwork(prefix: prefix, program: $0, size: 32) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                PrefixRunState(prefix: prefix).padding(8)
            }
            .aspectRatio(1, contentMode: .fit)
            .fwGlass(tint: Look.wine.opacity(selected ? 0.28 : 0.10), interactive: true, in: Self.shape)
            .overlay {
                Self.shape.strokeBorder(selected ? Look.accent : .clear, lineWidth: 2)
            }
            Text(prefix.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(PrefixSidebarRow.subtitle(prefix, model: model))
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(4)
        .contentShape(.rect)
        .help(prefix.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(prefix.name), \(PrefixSidebarRow.subtitle(prefix, model: model))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The Steam pill and the prefix's tags on one line, shortened to fit the sidebar: all of
/// them, else the first two or one and "+N", else colour dots and "+N". Drawn only when there
/// is something to show, so rows without badges keep their height.
struct PrefixBadgeLine: View {
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    let tags: [PrefixTag]

    var body: some View {
        if prefix.isSteamPrefix || !tags.isEmpty {
            // The Steam pill is read as itself, not as one of the tags.
            let spoken = (prefix.isSteamPrefix ? [l10n.tr("steam.prefix_pill")] : [])
                + (tags.isEmpty ? [] : [l10n.tr("tags.a11y_list", tags.map(\.name).joined(separator: ", "))])
            ViewThatFits(in: .horizontal) {
                line(showing: tags.count, dots: false)
                if tags.count > 2 { line(showing: 2, dots: false) }
                if tags.count > 1 { line(showing: 1, dots: false) }
                if !tags.isEmpty { line(showing: min(tags.count, 5), dots: true) }
            }
            .help(tags.isEmpty ? "" : l10n.tr("tags.help_list", tags.map(\.name).joined(separator: ", ")))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken.joined(separator: ", "))
        }
    }

    private func line(showing count: Int, dots: Bool) -> some View {
        HStack(spacing: 4) {
            if prefix.isSteamPrefix { steamPill }
            if dots {
                HStack(spacing: 3) {
                    ForEach(tags.prefix(count)) { TagDot(color: $0.color, size: 7) }
                }
            } else {
                ForEach(tags.prefix(count)) { TagBadge(tag: $0) }
            }
            if tags.count > count { more(tags.count - count) }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var steamPill: some View {
        // made by the Steam tool for a game in the Steam library
        Text(l10n.tr("steam.prefix_pill"))
            .font(.caption2.weight(.medium))
            .foregroundStyle(Look.accent)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Look.accent.opacity(0.15), in: Capsule())
            .help(l10n.tr("steam.prefix_pill_help", prefix.metadata.steamAppID ?? ""))
    }

    private func more(_ count: Int) -> some View {
        Text(l10n.tr("tags.more", count))
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }
}

// MARK: - Group header and menus

/// A group's title in the sidebar, with its colour dot (tag groups) and how many prefixes it has.
struct SidebarGroupHeader: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let group: SidebarGroup

    var body: some View {
        let title = model.groupTitle(group.id)
        HStack(spacing: 6) {
            if let tag = group.tag { TagDot(color: tag.color) }
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            Text("\(group.prefixes.count)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(l10n.tr("sidebar.group_a11y", title, group.prefixes.count))
        .contextMenu {
            Button(l10n.tr("sidebar.hide_group")) { model.setGroup(group.id, visible: false) }
                .disabled(!model.canHideGroup(group.id))
            if let tag = group.tag {
                Divider()
                Button(l10n.tr("tags.rename")) { model.askToRenameTag(tag) }
                Menu(l10n.tr("tags.color")) { TagColorChoices(tag: tag) }
                Button(l10n.tr("tags.delete"), role: .destructive) { model.confirmAndDeleteTag(tag) }
            }
            Divider()
            Button(l10n.tr("tags.manage")) { model.showsTagManager = true }
        }
    }
}

/// One item per colour, the tag's own ticked.
struct TagColorChoices: View {
    @EnvironmentObject private var model: AppModel
    let tag: PrefixTag

    var body: some View {
        ForEach(TagColor.allCases, id: \.self) { color in
            Toggle(isOn: Binding(get: { tag.color == color }, set: { if $0 { model.setTagColor(tag.id, color) } })) {
                Label { Text(color.localizedName) } icon: { color.menuDot }
            }
        }
    }
}

/// The Filters button at the bottom of the sidebar: which groups show (Steam, Other, each
/// tag), and narrowing by runtime, by where prefixes are kept and to those running.
struct PrefixFiltersMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Binding var filter: PrefixFilter

    private var isActive: Bool { filter.isActive || !model.hiddenGroups.isEmpty }

    /// Where the listed prefixes are kept, each place once.
    private var places: [String] {
        var seen = Set<String>()
        return model.listedPrefixes.map { model.placeName($0.place) }.filter { seen.insert($0).inserted }
    }

    var body: some View {
        Menu {
            Section(l10n.tr("sidebar.show_groups")) {
                toggle(.steam, title: l10n.tr("sidebar.group_steam"))
                    .disabled(model.hidesSteamPrefixes || !canSwitch(.steam))
                toggle(.other, title: l10n.tr("sidebar.group_other"))
                    .disabled(!canSwitch(.other))
                ForEach(model.tags) { tag in
                    Toggle(isOn: visibility(.tag(tag.id))) {
                        Label { Text(tag.name) } icon: { tag.color.menuDot }
                    }
                    .disabled(!canSwitch(.tag(tag.id)))
                }
            }
            Divider()
            Picker(l10n.tr("shell.filter_runtime"), selection: $filter.runtimeID) {
                Text(l10n.tr("shell.filter_any")).tag(String?.none)
                Divider()
                ForEach(model.runtimes) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker(l10n.tr("shell.filter_location"), selection: $filter.placeName) {
                Text(l10n.tr("shell.filter_any")).tag(String?.none)
                Divider()
                ForEach(places, id: \.self) { Text($0).tag(Optional($0)) }
            }
            Toggle(l10n.tr("shell.filter_running"), isOn: $filter.runningOnly)
            Divider()
            Button(l10n.tr("shell.filter_clear")) {
                filter = PrefixFilter()
                model.showAllGroups()
            }
            .disabled(!isActive)
            Divider()
            Button(l10n.tr("tags.new_and_assign")) { model.askForNewTag() }
            Button(l10n.tr("tags.manage")) { model.showsTagManager = true }
        } label: {
            Image(systemName: isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .menuIndicator(.hidden)
        .fwButton()
        .fixedSize()
        .help(l10n.tr("shell.filters"))
        .accessibilityLabel(l10n.tr("shell.filters"))
    }

    private func toggle(_ id: SidebarGroupID, title: String) -> some View {
        Toggle(title, isOn: visibility(id))
    }

    private func visibility(_ id: SidebarGroupID) -> Binding<Bool> {
        Binding(get: { !model.hiddenGroups.contains(id) }, set: { model.setGroup(id, visible: $0) })
    }

    /// A hidden group can always be shown; a shown one only hidden while another keeps prefixes in view.
    private func canSwitch(_ id: SidebarGroupID) -> Bool {
        model.hiddenGroups.contains(id) || model.canHideGroup(id)
    }
}

/// A prefix's Tags menu (its context menu and the Edit Tags button): a tick per tag, then
/// making a new one and the tag manager.
struct PrefixTagsMenuItems: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        ForEach(model.tags) { tag in
            Toggle(isOn: model.tagBinding(tag.id, for: prefix.id)) {
                Label { Text(tag.name) } icon: { tag.color.menuDot }
            }
        }
        if !model.tags.isEmpty { Divider() }
        Button(l10n.tr("tags.new_and_assign")) { model.askForNewTag(assignTo: prefix) }
        Button(l10n.tr("tags.manage")) { model.showsTagManager = true }
    }
}

// MARK: - Tag manager

/// Makes, renames, recolours, reorders and deletes tags.
struct TagManagerSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newColor: TagColor?
    @FocusState private var focus: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text(l10n.tr("tags.manager_title")).font(.title2.weight(.semibold))
            } icon: {
                Image(systemName: "tag").foregroundStyle(Look.accent)
            }

            VStack(alignment: .leading, spacing: 10) {
                if model.tags.isEmpty {
                    Text(l10n.tr("tags.none_yet"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    List {
                        ForEach(model.tags) { tag in
                            TagEditorRow(tag: tag, focus: $focus)
                        }
                        .onMove { model.moveTags(fromOffsets: $0, toOffset: $1) }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .frame(height: min(CGFloat(model.tags.count) * 34 + 8, 280))
                }
                Divider()
                addRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()

            HStack {
                Spacer()
                Button(l10n.tr("tags.done")) { commitFocused(); dismiss() }
                    .fwButton()
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background { Backdrop() }
        // ⌥⌘↑ / ⌥⌘↓ move the tag whose name is being edited.
        .background {
            Group {
                Button("") { if let focus { model.moveTagUp(focus) } }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("") { if let focus { model.moveTagDown(focus) } }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text(l10n.tr("app.ok"))))
        }
    }

    private var addRow: some View {
        let color = newColor ?? model.tagStore.nextColor()
        return HStack(spacing: 8) {
            Menu {
                ForEach(TagColor.allCases, id: \.self) { choice in
                    Button { newColor = choice } label: {
                        Label { Text(choice.localizedName) } icon: { choice.menuDot }
                    }
                }
            } label: {
                color.menuDot(size: 12)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(l10n.tr("tags.color"))
            .accessibilityValue(color.localizedName)
            TextField(l10n.tr("tags.new_placeholder"), text: $newName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            Button(l10n.tr("tags.add"), action: add)
                .fwButton()
                .keyboardShortcut(newName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : .defaultAction)
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if model.createTag(newName, color: newColor ?? model.tagStore.nextColor()) != nil {
            newName = ""
            newColor = nil
        }
    }

    /// The name being typed is kept when the sheet closes.
    private func commitFocused() { focus = nil }
}

/// One tag in the manager: colour, name (edited in place), how many prefixes have it, delete.
private struct TagEditorRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let tag: PrefixTag
    var focus: FocusState<UUID?>.Binding
    @State private var name = ""

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                TagColorChoices(tag: tag)
            } label: {
                tag.color.menuDot(size: 12)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(l10n.tr("tags.color"))
            .accessibilityValue(tag.color.localizedName)
            TextField(l10n.tr("tags.new_placeholder"), text: $name)
                .textFieldStyle(.plain)
                .focused(focus, equals: tag.id)
                .onSubmit(commit)
            Spacer(minLength: 6)
            Text(model.usageText(model.usage(of: tag.id)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            Button { model.confirmAndDeleteTag(tag) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(l10n.tr("tags.delete"))
                .accessibilityLabel(l10n.tr("tags.delete"))
        }
        .padding(.vertical, 2)
        .onAppear { name = tag.name }
        .onChange(of: tag.name) { _, new in name = new }
        // committed when the field loses focus as well as on Return
        .onChange(of: focus.wrappedValue) { old, new in
            if old == tag.id, new != tag.id { commit() }
        }
        .accessibilityAction(named: l10n.tr("tags.move_up")) { model.moveTagUp(tag.id) }
        .accessibilityAction(named: l10n.tr("tags.move_down")) { model.moveTagDown(tag.id) }
        .contextMenu {
            Button(l10n.tr("tags.move_up")) { model.moveTagUp(tag.id) }
                .disabled(model.tags.first?.id == tag.id)
            Button(l10n.tr("tags.move_down")) { model.moveTagDown(tag.id) }
                .disabled(model.tags.last?.id == tag.id)
            Divider()
            Button(l10n.tr("tags.delete"), role: .destructive) { model.confirmAndDeleteTag(tag) }
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != tag.name else { name = tag.name; return }
        if !model.renameTag(tag.id, to: trimmed) { name = tag.name }
    }
}
