import SwiftUI
import AppKit
import FineWineCore

/// The panel under the menu bar icon: every prefix with its programs one click away.
struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.openSettings) private var openSettings
    /// How tall the list of prefixes may get, as the user last set it.
    @AppStorage("MenuPanelListHeight") private var listLimit: Double = 520
    /// "grid" (every program's icon) or "list" (a card per prefix).
    @AppStorage("MenuPanelLayout") private var layout = "grid"
    @State private var dragOffset: Double = 0
    @State private var contentHeight: Double = 200
    /// Whether the grid has icons scrolled out of sight above or below: those edges fade out.
    @State private var fadesTop = false
    @State private var fadesBottom = false

    /// How far the grid fades into the panel at an edge with more icons beyond it.
    private static let fadeHeight: CGFloat = 28

    private static let heightRange: ClosedRange<Double> = 140...900

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            UpdateBanner()
            if let name = model.settingUpPrefixName {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(l10n.tr("menu.setting_up_prefix", name)).font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(padding: 12)
            }
            if model.listedPrefixes.isEmpty {
                Text(model.usableRuntimes.isEmpty
                     ? l10n.tr("menu.empty_no_runtimes")
                     : l10n.tr("menu.empty_has_runtimes"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(padding: 12)
            } else {
                // The list is as tall as its cards up to a height the user sets by dragging the
                // handle below it. (Left to itself a scroll view in this panel takes almost no
                // height at all, and the cards were cut off.)
                ScrollView {
                    FWGlassContainer(spacing: 10) {
                        VStack(spacing: 10) {
                            if layout == "grid" {
                                MenuProgramGrid()
                            } else {
                                ForEach(model.listedPrefixes) { prefix in
                                    MenuPrefixCard(prefix: prefix)
                                }
                            }
                            if layout != "grid", model.showsDisconnectedPrefixes, !model.disconnectedPrefixes.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(l10n.tr("drive.not_connected_section")).font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ForEach(model.disconnectedPrefixes, id: \.prefix.id) { entry in
                                        HStack(spacing: 8) {
                                            Image(systemName: "externaldrive.badge.xmark").foregroundStyle(.tertiary)
                                            Text(entry.prefix.name).lineLimit(1).foregroundStyle(.secondary)
                                            Spacer()
                                            Text(l10n.tr("drive.connect_to_use", entry.drive.name))
                                                .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                                        }
                                        .help(l10n.tr("drive.not_connected_msg", entry.prefix.name, entry.drive.name))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassCard(padding: 12)
                            }
                        }
                    }
                    .padding(1)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ListHeightKey.self, value: proxy.size.height)
                    })
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: [Bool].self) { geometry in
                    [geometry.contentOffset.y > 1,
                     geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1]
                } action: { _, edges in
                    withAnimation(.easeOut(duration: 0.2)) {
                        fadesTop = edges[0]
                        fadesBottom = edges[1]
                    }
                }
                // The grid sits straight on the panel: instead of a card around it, it fades out
                // at an edge where more icons are scrolled out of sight.
                .mask { layout == "grid" ? AnyView(edgeFade) : AnyView(Color.black) }
                .onPreferenceChange(ListHeightKey.self) { contentHeight = $0 }
                .frame(height: max(60, min(contentHeight, listLimit + dragOffset)))
                resizeHandle
            }
            footer
        }
        .padding(14)
        .frame(width: 380)
        // no background of its own: the menu bar panel's system material shows through
        .onAppear { model.reload() }
    }

    /// The grid's mask: opaque, with a fade at the top and bottom while icons are beyond them.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: fadesTop ? Self.fadeHeight : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fadesBottom ? Self.fadeHeight : 0)
        }
    }

    /// A bar to drag: down for a taller list, up for a shorter one. Only shown when there is
    /// more list than fits, or the list has been made shorter than it could be.
    @ViewBuilder private var resizeHandle: some View {
        if contentHeight > 120 {
            Capsule()
                .fill(.secondary.opacity(0.45))
                .frame(width: 44, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .gesture(DragGesture()
                    .onChanged { value in
                        dragOffset = min(Self.heightRange.upperBound, max(Self.heightRange.lowerBound, listLimit + value.translation.height)) - listLimit
                    }
                    .onEnded { _ in
                        listLimit += dragOffset
                        dragOffset = 0
                    })
                .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .help(l10n.tr("menu.resize_help"))
                .accessibilityLabel(l10n.tr("menu.list_height"))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wineglass.fill")
                .font(.title3)
                .foregroundStyle(Look.accent)
            Text("FineWine").font(.headline)
            Spacer()
            if model.runningCount > 0 {
                Pill(text: l10n.tr("app.running_count", model.runningCount), symbol: "play.fill", tint: .green)
            }
            if !model.listedPrefixes.isEmpty {
                Picker(l10n.tr("shell.layout"), selection: $layout) {
                    Label(l10n.tr("shell.layout_grid"), systemImage: "square.grid.2x2").labelStyle(.iconOnly).tag("grid")
                    Label(l10n.tr("shell.layout_list"), systemImage: "list.bullet").labelStyle(.iconOnly).tag("list")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help(l10n.tr("shell.layout"))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                model.openMainWindow()
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .fwProminentButton()
            .help(l10n.tr("menu.manage_prefixes"))
            .accessibilityLabel(l10n.tr("menu.manage_prefixes"))
            Spacer()
            Button {
                Self.askToOpenDonationPage()
            } label: {
                Image(systemName: "heart")
            }
            .fwButton()
            .help(l10n.tr("menu.support_wine_help"))
            .accessibilityLabel(l10n.tr("menu.support_wine"))
            Button {
                openSettings()
                NSApp.activate()
            } label: {
                Image(systemName: "gearshape")
            }
            .fwButton()
            .help(l10n.tr("menu.settings"))
            .accessibilityLabel(l10n.tr("menu.settings"))
            powerMenu
        }
    }

    /// The prefixes the power menu acts on: those with a program running, as the green dots
    /// show them, and not already busy with something else.
    private var poweredPrefixes: [Prefix] {
        model.prefixes.filter { model.isRunning($0) && model.busy[$0.id] == nil }
    }

    /// Shut Down, Force Shut Down and Restart for every prefix that has something running:
    /// the same actions each prefix's own menus have, applied to all of them at once.
    private var powerMenu: some View {
        let targets = poweredPrefixes
        return Menu {
            Button(l10n.tr("menu.shut_down")) {
                Task { for prefix in targets { await model.shutDown(prefix) } }
            }
            Button(l10n.tr("menu.force_shut_down"), role: .destructive) {
                Self.confirmForceShutDown(targets, model: model)
            }
            Divider()
            Button(l10n.tr("tools.restart_win_btn")) {
                Task {
                    for prefix in targets {
                        await model.wineboot(.restart, in: prefix, status: l10n.tr("splash.restarting_windows"))
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "power")
                Image(systemName: "chevron.down").imageScale(.small).font(.caption2.weight(.semibold))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fwButton()
        .fixedSize()
        .disabled(targets.isEmpty)
        .help(l10n.tr("menu.power_help"))
        .accessibilityLabel(l10n.tr("menu.power"))
    }

    /// Asks before ending everything in the given prefixes without asking their programs,
    /// naming the prefixes, then force shuts each one down.
    @MainActor private static func confirmForceShutDown(_ prefixes: [Prefix], model: AppModel) {
        guard !prefixes.isEmpty else { return }
        let names = prefixes.map { "•  " + LanguageManager.bidiIsolated($0.name) }.joined(separator: "\n")
        NSApp.activate()
        guard Panels.confirm(title: tr("menu.force_all_title"),
                             message: tr("menu.force_all_msg", names),
                             action: tr("menu.force_shut_down")) else { return }
        Task { for prefix in prefixes { await model.forceShutDown(prefix) } }
    }

    /// Says what Wine's donation page is and which address opens, then opens it in the default
    /// browser only if the user agrees.
    @MainActor private static func askToOpenDonationPage() {
        let url = WineProject.donationURL
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = tr("donate.title")
        alert.informativeText = tr("donate.msg", LanguageManager.bidiIsolated(url.absoluteString))
        alert.addButton(withTitle: tr("donate.open_btn"))
        alert.addButton(withTitle: tr("app.cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The panel's grid: every program in every listed prefix as its icon. A click plays it; a
/// right-click opens its prefix or the prefix's settings.
private struct MenuProgramGrid: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared

    var body: some View {
        let entries = model.listedPrefixes.flatMap { prefix in prefix.metadata.programs.map { (prefix, $0) } }
        if entries.isEmpty {
            Text(l10n.tr("shell.home_empty_msg"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(padding: 12)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], spacing: 12) {
                ForEach(entries, id: \.1.id) { prefix, program in
                    Button {
                        model.launch(program, in: prefix)
                    } label: {
                        VStack(spacing: 5) {
                            ProgramArtwork(prefix: prefix, program: program, size: 48)
                                .overlay(alignment: .topTrailing) {
                                    if model.isRunning(prefix) {
                                        Circle().fill(.green).frame(width: 8, height: 8).offset(x: 3, y: -3)
                                    }
                                }
                            Text(program.name)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy[prefix.id] != nil)
                    .help(l10n.tr("shell.play_in_help", program.name, prefix.name))
                    .contextMenu {
                        Button(l10n.tr("app.play")) { model.launch(program, in: prefix) }
                        Divider()
                        Button(l10n.tr("shell.open_prefix", prefix.name)) { model.show(prefixID: prefix.id) }
                        Button(l10n.tr("menu.configure_prefix")) { model.show(prefixID: prefix.id, section: "configuration") }
                        if model.isRunning(prefix) {
                            Divider()
                            Button(l10n.tr("menu.shut_down")) { Task { await model.shutDown(prefix) } }
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct MenuPrefixCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(prefix.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Label(model.placeName(prefix.place), systemImage: model.placeSymbol(prefix.place))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let status = model.busy[prefix.id] {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                } else if model.isRunning(prefix) {
                    Menu(l10n.tr("menu.shut_down")) {
                        Button(l10n.tr("menu.shut_down")) { Task { await model.shutDown(prefix) } }
                        Button(l10n.tr("menu.force_shut_down"), role: .destructive) { Task { await model.forceShutDown(prefix) } }
                    }
                    .menuStyle(.button)
                    .fwButton()
                    .controlSize(.small)
                    .fixedSize()
                    .help(l10n.tr("menu.shut_down_help"))
                }
                if model.busy[prefix.id] == nil, model.isRunning(prefix),
                   model.runtime(for: prefix)?.supports(.upscaling) ?? true {
                    // MetalFX upscaling, switched while the prefix runs
                    Button {
                        model.toggleUpscaling(prefix)
                    } label: {
                        Image(systemName: model.isUpscalingOn(prefix) ? "sparkles.rectangle.stack.fill" : "sparkles.rectangle.stack")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.isUpscalingOn(prefix) ? Color.accentColor : Color.secondary)
                    .help(model.isUpscalingOn(prefix) ? l10n.tr("menu.upscaling_on_help") : l10n.tr("menu.upscaling_off_help"))
                }
                Button {
                    model.show(prefixID: prefix.id, section: "configuration")
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(l10n.tr("menu.configure_prefix"))
            }
            if prefix.metadata.programs.isEmpty {
                Text(l10n.tr("menu.no_programs")).font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(prefix.metadata.programs) { program in
                    Button {
                        model.launch(program, in: prefix)
                    } label: {
                        HStack(spacing: 8) {
                            ProgramIcon(shortcutPath: program.shortcutPath, size: 22)
                            Text(program.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy[prefix.id] != nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 12)
    }
}

private struct ListHeightKey: PreferenceKey {
    static let defaultValue: Double = 0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = max(value, nextValue()) }
}


/// A line in the menu bar panel while an update is waiting to be installed.
private struct UpdateBanner: View {
    @ObservedObject private var updates = UpdateModel.shared
    @ObservedObject private var l10n = LanguageManager.shared

    var body: some View {
        if updates.phase == .available, let offer = updates.offer {
            Button {
                updates.openUpdateWindow()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Look.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n.tr("update.banner_title")).font(.callout.weight(.semibold))
                        Text(offer.release.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassCard(padding: 12)
        }
    }
}
