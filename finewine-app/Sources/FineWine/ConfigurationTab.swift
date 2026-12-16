import SwiftUI
import AppKit
import FineWineCore

/// The groups of a prefix's settings, listed beside them as in the Mac's System Settings.
enum ConfigCategory: String, CaseIterable, Identifiable {
    case general, graphics, performance, appearance, folders, input, advanced, diagnostics
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("shell.config_general")
        case .graphics: return tr("config.graphics_card")
        case .performance: return tr("config.perf_card")
        case .appearance: return tr("config.appearance_card")
        case .folders: return tr("config.folders_card")
        case .input: return tr("shell.config_input")
        case .advanced: return tr("shell.config_advanced")
        case .diagnostics: return tr("detail.diagnostics")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .graphics: return "display"
        case .performance: return "speedometer"
        case .appearance: return "paintbrush.fill"
        case .folders: return "folder.fill"
        case .input: return "keyboard.fill"
        case .advanced: return "wrench.and.screwdriver.fill"
        case .diagnostics: return "stethoscope"
        }
    }

    /// The colour of its icon's tile.
    var color: Color {
        switch self {
        case .general: return .gray
        case .graphics: return .blue
        case .performance: return .orange
        case .appearance: return .purple
        case .folders: return .cyan
        case .input: return .green
        case .advanced: return .indigo
        case .diagnostics: return .red
        }
    }

    /// The strings of the settings in it, which the search looks through.
    private var keys: [String] {
        switch self {
        case .general: return ["app.default", "app.none", "config.build_number_detail", "config.build_number_label", "config.nonunicode_detail", "config.nonunicode_label", "config.runtime_label", "config.runtime_upgrade_ask_again", "config.runtime_upgrade_off_detail", "config.runtime_upgrade_off_label", "config.win_version_label", "config.windows_card", "profile.card", "profile.card_footnote", "profile.delete", "profile.detach", "profile.export", "profile.import", "profile.label", "profile.manage", "profile.no_profiles", "profile.none", "profile.rename", "profile.save_new", "profile.update"]
        case .graphics: return ["config.auto_dpi_desc_normal", "config.auto_dpi_desc_retina", "config.auto_dpi_title", "config.d3d12_label", "config.d3d9_label", "config.direct3d_label", "config.dlss_metalfx_dxmt_desc", "config.dlss_metalfx_general_desc", "config.dlss_metalfx_title", "config.fullscreen_detail", "config.fullscreen_label", "config.game_fixes_desc", "config.game_fixes_title", "config.game_mode_desc", "config.game_mode_title", "config.graphics_card", "config.height_label", "config.hide_wine_desc", "config.hide_wine_title", "config.hoyoverse_steam_desc", "config.hoyoverse_steam_title", "config.metal_hud_desc", "config.metal_hud_title", "config.metalfx_upscale_desc", "config.metalfx_upscale_title", "config.native_display_mode_desc", "config.native_display_mode_title", "config.pipeline_archive_desc", "config.pipeline_archive_title", "config.render_size_desc", "config.render_size_title", "config.report_nvidia_desc", "config.report_nvidia_title", "config.restore_gamma_desc", "config.restore_gamma_title", "config.retina_desc", "config.retina_title", "config.rounded_windows_desc", "config.rounded_windows_title", "config.screen_dpi_detail", "config.screen_dpi_label", "config.skip_unreal_setup_desc", "config.skip_unreal_setup_title", "config.star_rail_desc", "config.star_rail_title", "config.start_wine_ahead_desc", "config.start_wine_ahead_title", "config.trust_finewine_nvngx_desc", "config.trust_finewine_nvngx_title", "config.tune_compile_desc", "config.tune_compile_title", "config.virtual_desktop_desc", "config.virtual_desktop_title", "config.vulkan_driver_detail", "config.vulkan_driver_label", "config.width_label", "shadercache.card", "shadercache.clear", "shadercache.clear_all", "shadercache.clear_all_message", "shadercache.clear_all_title", "shadercache.footnote", "shadercache.none", "shadercache.running", "shadercache.shared_header", "shadercache.show", "shadercache.total"]
        case .performance: return ["config.audio_period_desc", "config.audio_period_title", "config.compact_records_desc", "config.compact_records_title", "config.fast_x87_desc", "config.fast_x87_title", "config.hide_hypervisor_desc", "config.hide_hypervisor_title", "config.perf_card", "config.sync_detail", "config.sync_label", "config.zero_pages_desc", "config.zero_pages_title"]
        case .appearance: return ["config.appearance_card", "config.appearance_footnote", "config.live_controls_desc", "config.live_controls_title", "config.mac_appearance_desc", "config.mac_appearance_title", "config.mac_file_dialogs_desc", "config.mac_file_dialogs_title", "config.mac_font_desc", "config.mac_font_title", "config.mac_icons_desc", "config.mac_icons_title", "config.mac_menu_bar_desc", "config.mac_menu_bar_title", "config.mac_menus_desc", "config.mac_menus_title", "config.mac_message_boxes_desc", "config.mac_message_boxes_title", "config.mac_pickers_desc", "config.mac_pickers_title", "config.mac_progress_desc", "config.mac_progress_title", "config.mac_shell_desc", "config.mac_shell_title", "config.native_troubleshooting_desc", "config.native_troubleshooting_title"]
        case .folders: return ["config.folder_keep_desc", "config.folder_keep_title", "config.folders_card", "config.folders_footnote"]
        case .input: return ["config.ds_bluetooth_desc", "config.ds_bluetooth_title", "config.ds_ds4_desc", "config.ds_ds4_title", "config.ds_edge_desc", "config.ds_edge_title", "config.ds_rumble_improved_desc", "config.ds_rumble_improved_title", "config.ds_trigger_l2_label", "config.ds_trigger_r2_label", "config.ds_trigger_replace_desc", "config.ds_trigger_replace_title", "config.ds_xinput_detail", "config.ds_xinput_label", "config.ds_xinput_pad_note", "config.dualsense_card", "config.dualsense_footnote", "config.keyboard_card", "config.left_opt_alt", "config.raw_mouse_desc", "config.raw_mouse_title", "config.right_opt_alt"]
        case .advanced: return ["config.add_override", "config.dll_overrides_card", "config.dll_overrides_footnote", "config.env_card", "config.env_footnote", "config.order_label", "config.redist_card", "config.redist_footnote", "config.remove_override"]
        case .diagnostics: return ["config.debug_card", "config.debug_footnote", "config.debug_logging_desc", "config.debug_logging_title", "config.hang_capture", "config.hang_card", "config.hang_desc", "config.hang_footnote", "config.hang_show", "config.streamline_log_desc", "config.streamline_log_title"]
        }
    }

    /// Whether the search text is in its title or in one of its settings' texts.
    func matches(_ search: String) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespaces)
        if needle.isEmpty || title.localizedCaseInsensitiveContains(needle) { return true }
        return keys.contains { tr($0).localizedCaseInsensitiveContains(needle) }
    }
}

/// The prefix's settings, a category at a time with the categories listed beside them. Edits
/// go to a draft; Apply stores them and writes them to the registry.
struct ConfigurationTab: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    /// The toolbar's search text: it narrows the categories to those with a matching setting.
    let search: String
    @State private var category: ConfigCategory = .general
    @State private var draft: PrefixSettings
    @State private var runtimeID: String?
    /// The profile the prefix uses once applied (`PrefixMetadata.profileID`).
    @State private var profileID: String?
    @State private var desktopEnabled: Bool
    @State private var desktopWidth: Int
    @State private var desktopHeight: Int

    init(prefix: Prefix, search: String = "") {
        self.prefix = prefix
        self.search = search
        _draft = State(initialValue: prefix.metadata.settings)
        _runtimeID = State(initialValue: AppModel.shared.runtime(for: prefix)?.id ?? prefix.metadata.runtimeID)
        _profileID = State(initialValue: prefix.metadata.profileID)
        _desktopEnabled = State(initialValue: prefix.metadata.settings.virtualDesktop != nil)
        _desktopWidth = State(initialValue: prefix.metadata.settings.virtualDesktop?.width ?? 1920)
        _desktopHeight = State(initialValue: prefix.metadata.settings.virtualDesktop?.height ?? 1080)
    }

    /// The draft with the virtual desktop fields folded in.
    private var edited: PrefixSettings {
        var settings = draft
        settings.virtualDesktop = desktopEnabled ? VirtualDesktop(width: desktopWidth, height: desktopHeight) : nil
        return settings
    }

    private var hasChanges: Bool {
        edited != prefix.metadata.settings || runtimeID != startingRuntimeID
            || profileID != prefix.metadata.profileID
            || prefix.metadata.settings != prefix.metadata.appliedSettings
    }

    private var selectedRuntime: WineRuntime? { model.runtimes.first { $0.id == runtimeID } }

    /// The runtime the prefix starts with now: its own, or the built-in one when its own is gone.
    /// The picker starts there, and only choosing another one is a change to apply.
    private var startingRuntimeID: String? { model.runtime(for: prefix)?.id ?? prefix.metadata.runtimeID }

    /// Whether the chosen runtime is without a FineWine feature: its settings are greyed out,
    /// as nothing in that runtime would act on them.
    private func lacks(_ capability: RuntimeCapability) -> Bool {
        selectedRuntime.map { !$0.supports(capability) } ?? false
    }

    private var limitedRuntimeNote: String? {
        guard let runtime = selectedRuntime, runtime.capabilities.count < RuntimeCapability.allCases.count else { return nil }
        return l10n.tr("config.runtime_limited", runtime.name)
    }

    private var categories: [ConfigCategory] { ConfigCategory.allCases.filter { $0.matches(search) } }

    var body: some View {
        let problems = edited.validationProblems()
        let categories = categories
        HStack(spacing: 0) {
            List(selection: Binding(get: { category }, set: { if let chosen = $0 { category = chosen } })) {
                ForEach(categories) { item in
                    Label {
                        Text(item.title)
                    } icon: {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: 210)
            Divider()
            ScrollView {
                if categories.isEmpty {
                    NoSearchResults(search: search)
                } else {
                    settings(problems: problems)
                        .padding(20)
                        // room under the last setting for the floating buttons
                        .padding(.bottom, hasChanges ? 56 : 0)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        // The search moves to the first category with a match when the shown one has none.
        .onChange(of: search) {
            if !categories.contains(category), let first = categories.first { category = first }
        }
        // The bar at the top scrolls away with the settings, and a change made further down
        // was easy to leave unapplied (a switch turned on, never stored). While something is
        // unapplied the same two buttons stay in reach in the corner.
        .overlay(alignment: .bottomTrailing) {
            if hasChanges {
                HStack(spacing: 8) {
                    Button(l10n.tr("app.revert")) { revert() }
                        .fwButton()
                        .disabled(edited == prefix.metadata.settings && runtimeID == startingRuntimeID && profileID == prefix.metadata.profileID)
                    Button {
                        Task { await model.apply(edited, runtimeID: runtimeID, profileID: profileID, to: prefix) }
                    } label: {
                        Label(l10n.tr("app.apply"), systemImage: "checkmark")
                    }
                    .fwProminentButton()
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!problems.isEmpty)
                    .help(problems.first ?? l10n.tr("config.changes_pending"))
                }
                .controlSize(.large)
                .padding(8)
                .fwGlass(in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: hasChanges)
    }

    private func revert() {
        load(prefix.metadata.settings)
        runtimeID = startingRuntimeID
        profileID = prefix.metadata.profileID
    }

    /// Puts `settings` in the draft, the virtual desktop fields included.
    private func load(_ settings: PrefixSettings) {
        draft = settings
        desktopEnabled = settings.virtualDesktop != nil
        if let desktop = settings.virtualDesktop {
            desktopWidth = desktop.width
            desktopHeight = desktop.height
        }
    }

    /// Switches the draft to a profile's settings; Apply stores them, Revert goes back.
    private func use(_ profile: SettingsProfile) {
        load(profile.settings)
        profileID = profile.id
    }

    /// The profile the draft follows, and whether the draft still matches it.
    private var currentProfile: SettingsProfile? { model.profiles.first { $0.id == profileID } }

    private var profileCard: some View {
        Card(title: l10n.tr("profile.card"), symbol: "square.stack.3d.up",
             footnote: l10n.tr("profile.card_footnote")) {
            Row(label: l10n.tr("profile.label"), detail: profileDetail) {
                Menu {
                    if model.profiles.isEmpty {
                        Text(l10n.tr("profile.no_profiles"))
                    }
                    ForEach(model.profiles) { profile in
                        Button {
                            use(profile)
                        } label: {
                            if profile.id == profileID { Label(profile.name, systemImage: "checkmark") } else { Text(profile.name) }
                        }
                    }
                    Divider()
                    Button(l10n.tr("profile.save_new")) {
                        if let saved = model.saveProfile(edited, suggestedName: prefix.name) { profileID = saved.id }
                    }
                    .disabled(!edited.validationProblems().isEmpty)
                    if let current = currentProfile {
                        Button(l10n.tr("profile.update", current.name)) { model.updateProfile(current, with: edited) }
                            .disabled(current.settings == edited || !edited.validationProblems().isEmpty)
                        Button(l10n.tr("profile.detach", current.name)) { profileID = nil }
                    }
                    Divider()
                    Button(l10n.tr("profile.manage")) { model.showsProfileManager = true }
                    Button(l10n.tr("profile.import")) { model.importProfiles() }
                    if !model.profiles.isEmpty {
                        Menu(l10n.tr("profile.export")) {
                            ForEach(model.profiles) { profile in Button(profile.name) { model.exportProfile(profile) } }
                        }
                        Menu(l10n.tr("profile.rename")) {
                            ForEach(model.profiles) { profile in Button(profile.name) { model.renameProfile(profile) } }
                        }
                        Menu(l10n.tr("profile.delete")) {
                            ForEach(model.profiles) { profile in Button(profile.name) { model.deleteProfile(profile) } }
                        }
                    }
                } label: {
                    Text(currentProfile?.name ?? l10n.tr("profile.none"))
                }
                .fixedSize()
            }
        }
    }

    private var profileDetail: String {
        guard let current = currentProfile else { return l10n.tr("profile.none_in_prefix") }
        return current.settings == edited ? l10n.tr("profile.matches") : l10n.tr("profile.differs")
    }

    private func settings(problems: [String]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            applyBar(problems: problems)

            if category == .general {
            profileCard

            if let note = limitedRuntimeNote {
                Label(note, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(padding: 14)
            }

            Card(title: l10n.tr("config.windows_card"), symbol: "macwindow") {
                Row(label: l10n.tr("config.win_version_label")) {
                    Picker(l10n.tr("config.win_version_label"), selection: $draft.windowsVersion) {
                        ForEach(WindowsVersion.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider()
                Row(label: l10n.tr("config.build_number_label"), detail: l10n.tr("config.build_number_detail")) {
                    TextField(l10n.tr("app.default"), text: $draft.windowsBuild)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                }
                Divider()
                Row(label: l10n.tr("config.nonunicode_label"), detail: l10n.tr("config.nonunicode_detail")) {
                    Picker(l10n.tr("config.nonunicode_label"), selection: $draft.nonUnicodeLanguage) {
                        ForEach(NonUnicodeLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider()
                Row(label: l10n.tr("config.runtime_label")) {
                    Picker(l10n.tr("config.runtime_label"), selection: $runtimeID) {
                        if selectedRuntime == nil { Text(l10n.tr("app.none")).tag(String?.none) }
                        ForEach(model.runtimes) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden().fixedSize()
                }
                // "Don't ask again" at a program's start, undone here.
                if (model.prefix(prefix.id) ?? prefix).metadata.neverAskToUpgradeRuntime {
                    Row(label: l10n.tr("config.runtime_upgrade_off_label"), detail: l10n.tr("config.runtime_upgrade_off_detail")) {
                        Button(l10n.tr("config.runtime_upgrade_ask_again")) {
                            model.setAsksToUpgradeRuntime(true, for: model.prefix(prefix.id) ?? prefix)
                        }
                        .fwButton()
                    }
                }
            }
            }

            if category == .graphics {
            Card(title: l10n.tr("config.graphics_card"), symbol: "display", footnote: graphicsNote) {
                Row(label: l10n.tr("config.direct3d_label"), detail: GraphicsBackend.scopeNote) {
                    Picker(l10n.tr("config.direct3d_label"), selection: $draft.graphicsBackend) {
                        ForEach(GraphicsBackend.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider()
                Toggle(isOn: $draft.retinaMode) {
                    Text(l10n.tr("config.retina_title"))
                    Text(l10n.tr("config.retina_desc"))
                }
                Divider()
                Toggle(isOn: $draft.metalFXUpscaling) {
                    Text(l10n.tr("config.metalfx_upscale_title"))
                    Text(l10n.tr("config.metalfx_upscale_desc"))
                }
                .disabled(lacks(.upscaling))
                Divider()
                Toggle(isOn: $draft.renderSizeEnabled) {
                    Text(l10n.tr("config.render_size_title"))
                    Text(l10n.tr("config.render_size_desc"))
                }
                .disabled(draft.metalFXUpscaling || lacks(.upscaling))
                if !draft.metalFXUpscaling && draft.renderSizeEnabled {
                    HStack(spacing: 12) {
                        Slider(value: Binding(get: { Double(draft.renderScale) },
                                              set: { draft.renderScale = Int(($0 / 5).rounded()) * 5 }),
                               in: Double(PrefixSettings.renderScaleRange.lowerBound)...Double(PrefixSettings.renderScaleRange.upperBound),
                               step: 5)
                        Text(renderSizeLabel(draft.renderScale))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 190, alignment: .trailing)
                    }
                }
                Divider()
                Toggle(isOn: $draft.automaticDPI) {
                    Text(l10n.tr("config.auto_dpi_title"))
                    Text(draft.retinaMode
                         ? l10n.tr("config.auto_dpi_desc_retina", "\(draft.effectiveDPI(displayScale: model.currentAppearance.displayScale))")
                         : l10n.tr("config.auto_dpi_desc_normal"))
                }
                if !draft.automaticDPI {
                    Row(label: l10n.tr("config.screen_dpi_label"), detail: l10n.tr("config.screen_dpi_detail")) {
                        Stepper(value: $draft.dpi, in: 72...480, step: 12) {
                            Text("\(draft.dpi)").monospacedDigit()
                        }
                    }
                }
                Divider()
                Toggle(isOn: $desktopEnabled) {
                    Text(l10n.tr("config.virtual_desktop_title"))
                    Text(l10n.tr("config.virtual_desktop_desc"))
                }
                if desktopEnabled {
                    HStack {
                        TextField(l10n.tr("config.width_label"), value: $desktopWidth, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                        Text("×").foregroundStyle(.secondary)
                        TextField(l10n.tr("config.height_label"), value: $desktopHeight, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                    }
                }
                Divider()
                Toggle(isOn: $draft.dlssThroughMetalFX) {
                    Text(l10n.tr("config.dlss_metalfx_title"))
                    Text(draft.graphicsBackend == .dxmt
                         ? l10n.tr("config.dlss_metalfx_dxmt_desc")
                         : l10n.tr("config.dlss_metalfx_general_desc"))
                }
                .disabled(lacks(.dlss))
                Toggle(isOn: $draft.reportNvidiaGPU) {
                    Text(l10n.tr("config.report_nvidia_title"))
                    Text(l10n.tr("config.report_nvidia_desc", PrefixSettings.reportedGPUName))
                }
                .disabled(lacks(.gpuIdentity))
                Toggle(isOn: $draft.trustFineWineNVNGX) {
                    Text(l10n.tr("config.trust_finewine_nvngx_title"))
                    Text(l10n.tr("config.trust_finewine_nvngx_desc"))
                }
                .disabled(lacks(.dlss) || lacks(.trustFineWineNVNGX))
                Row(label: l10n.tr("config.d3d9_label"), detail: draft.direct3D9Backend.summary) {
                    Picker(l10n.tr("config.d3d9_label"), selection: $draft.direct3D9Backend) {
                        ForEach(Direct3D9Backend.allCases, id: \.self) { backend in
                            Text(backend.displayName).tag(backend)
                                .disabled(selectedRuntime.map { !$0.offers(backend) } ?? false)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                Row(label: l10n.tr("config.vulkan_driver_label"),
                    detail: l10n.tr("config.vulkan_driver_detail") + " " + draft.vulkanDriver.summary) {
                    Picker(l10n.tr("config.vulkan_driver_label"), selection: $draft.vulkanDriver) {
                        ForEach(VulkanDriver.allCases, id: \.self) { driver in
                            Text(driver.displayName).tag(driver)
                                .disabled(driver == .kosmickrisp && kosmicKrispProblem != nil)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                ForEach(vulkanDriverNotes, id: \.self) { settingNote($0) }
                Row(label: l10n.tr("config.d3d12_label"), detail: draft.direct3D12Backend.summary) {
                    Picker(l10n.tr("config.d3d12_label"), selection: $draft.direct3D12Backend) {
                        ForEach(Direct3D12Backend.allCases, id: \.self) { backend in
                            Text(backend.displayName).tag(backend)
                                .disabled(backend == .vkd3dProton && vkd3dProtonProblem != nil)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                if let problem = vkd3dProtonProblem { settingNote(problem) }
                Toggle(isOn: $draft.metalPipelineArchive) {
                    Text(l10n.tr("config.pipeline_archive_title"))
                    Text(l10n.tr("config.pipeline_archive_desc"))
                }
                Toggle(isOn: $draft.tuneShaderCompilation) {
                    Text(l10n.tr("config.tune_compile_title"))
                    Text(l10n.tr("config.tune_compile_desc", "\(HostMachine.performanceCores)"))
                }
                Toggle(isOn: $draft.skipUnrealShaderSetup) {
                    Text(l10n.tr("config.skip_unreal_setup_title"))
                    Text(l10n.tr("config.skip_unreal_setup_desc"))
                }
                Row(label: l10n.tr("config.fullscreen_label"), detail: l10n.tr("config.fullscreen_detail")) {
                    Picker(l10n.tr("config.fullscreen_label"), selection: $draft.fullScreenMode) {
                        ForEach(FullScreenMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                .disabled(lacks(.fullScreenModes))
                Toggle(isOn: $draft.nativeDisplayMode) {
                    Text(l10n.tr("config.native_display_mode_title"))
                    Text(l10n.tr("config.native_display_mode_desc"))
                }
                .disabled(lacks(.nativeDisplayMode))
                Toggle(isOn: $draft.roundedWindows) {
                    Text(l10n.tr("config.rounded_windows_title"))
                    Text(l10n.tr("config.rounded_windows_desc"))
                }
                .disabled(lacks(.roundedWindows))
                Toggle(isOn: $draft.restoreGamma) {
                    Text(l10n.tr("config.restore_gamma_title"))
                    Text(l10n.tr("config.restore_gamma_desc"))
                }
                .disabled(lacks(.restoreGamma))
                Toggle(isOn: $draft.gameMode) {
                    Text(l10n.tr("config.game_mode_title"))
                    Text(l10n.tr("config.game_mode_desc"))
                }
                .disabled(lacks(.gameMode))
                Toggle(isOn: $draft.startWineAhead) {
                    Text(l10n.tr("config.start_wine_ahead_title"))
                    Text(l10n.tr("config.start_wine_ahead_desc"))
                }
                Toggle(isOn: $draft.steamForHoYoverse) {
                    Text(l10n.tr("config.hoyoverse_steam_title"))
                    Text(l10n.tr("config.hoyoverse_steam_desc"))
                }
                .disabled(lacks(.steamStandIn))
                Toggle(isOn: $draft.starRailWorkarounds) {
                    Text(l10n.tr("config.star_rail_title"))
                    Text(l10n.tr("config.star_rail_desc"))
                }
                .disabled(lacks(.starRailWorkarounds))
                Toggle(isOn: $draft.gameFixes) {
                    Text(l10n.tr("config.game_fixes_title"))
                    Text(l10n.tr("config.game_fixes_desc"))
                }
                .disabled(lacks(.compatSwitches))
                Toggle(isOn: $draft.hideWineExports) {
                    Text(l10n.tr("config.hide_wine_title"))
                    Text(l10n.tr("config.hide_wine_desc"))
                }
                .disabled(lacks(.compatSwitches))
                Divider()
                Toggle(isOn: $draft.metalHUD) {
                    Text(l10n.tr("config.metal_hud_title"))
                    Text(l10n.tr("config.metal_hud_desc"))
                }
                .disabled(lacks(.metalHUD))
            }

            ShaderOverlayCard(showsScope: true)

            ShaderCacheCard(prefix: prefix)
            }

            if category == .performance {
            Card(title: l10n.tr("config.perf_card"), symbol: "speedometer", footnote: syncNote) {
                Row(label: l10n.tr("config.sync_label"), detail: l10n.tr("config.sync_detail")) {
                    Picker(l10n.tr("config.sync_label"), selection: $draft.syncMode) {
                        ForEach(SyncMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                .disabled(lacks(.msync))
                Divider()
                Toggle(isOn: $draft.hideHypervisor) {
                    Text(l10n.tr("config.hide_hypervisor_title"))
                    Text(l10n.tr("config.hide_hypervisor_desc"))
                }
                .disabled(lacks(.emulator))
                Divider()
                Toggle(isOn: $draft.zeroPages) {
                    Text(l10n.tr("config.zero_pages_title"))
                    Text(l10n.tr("config.zero_pages_desc"))
                }
                .disabled(lacks(.zeroPages))
                Divider()
                Toggle(isOn: $draft.compactBlockRecords) {
                    Text(l10n.tr("config.compact_records_title"))
                    Text(l10n.tr("config.compact_records_desc"))
                }
                .disabled(lacks(.emulator))
                Divider()
                Toggle(isOn: $draft.fastX87) {
                    Text(l10n.tr("config.fast_x87_title"))
                    Text(l10n.tr("config.fast_x87_desc"))
                }
                .disabled(lacks(.emulator))
                Divider()
                Toggle(isOn: $draft.matchAudioDevicePeriod) {
                    Text(l10n.tr("config.audio_period_title"))
                    Text(l10n.tr("config.audio_period_desc"))
                }
                .disabled(lacks(.audioDevicePeriod))
            }
            }

            if category == .appearance {
            Card(title: l10n.tr("config.appearance_card"), symbol: "paintbrush",
                 footnote: l10n.tr("config.appearance_footnote")) {
                Toggle(isOn: $draft.macStyleIcons) {
                    Text(l10n.tr("config.mac_icons_title"))
                    Text(l10n.tr("config.mac_icons_desc"))
                }
                .disabled(lacks(.macIcons))
                Divider()
                // Wine's own interface uses the Mac's components, always on by default (user
                // decision 2026-12-07). These switches are only for a program that misbehaves
                // with one of them, so they are tucked away.
                DisclosureGroup(l10n.tr("config.native_troubleshooting_title")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l10n.tr("config.native_troubleshooting_desc"))
                            .font(.callout).foregroundStyle(.secondary)
                        Toggle(isOn: $draft.macAppearance) {
                            Text(l10n.tr("config.mac_appearance_title"))
                            Text(l10n.tr("config.mac_appearance_desc"))
                        }
                        Toggle(isOn: $draft.macSystemFont) {
                            Text(l10n.tr("config.mac_font_title"))
                            Text(l10n.tr("config.mac_font_desc"))
                        }
                        .disabled(lacks(.macSystemFont))
                        Toggle(isOn: $draft.macFileDialogs) {
                            Text(l10n.tr("config.mac_file_dialogs_title"))
                            Text(l10n.tr("config.mac_file_dialogs_desc"))
                        }
                        .disabled(lacks(.macFileDialogs))
                        Toggle(isOn: $draft.macMessageBoxes) {
                            Text(l10n.tr("config.mac_message_boxes_title"))
                            Text(l10n.tr("config.mac_message_boxes_desc"))
                        }
                        .disabled(lacks(.macMessageBoxes))
                        Toggle(isOn: $draft.macProgressPanels) {
                            Text(l10n.tr("config.mac_progress_title"))
                            Text(l10n.tr("config.mac_progress_desc"))
                        }
                        .disabled(lacks(.macProgress))
                        Toggle(isOn: $draft.macMenus) {
                            Text(l10n.tr("config.mac_menus_title"))
                            Text(l10n.tr("config.mac_menus_desc"))
                        }
                        .disabled(lacks(.macMenus))
                        Toggle(isOn: $draft.macMenuBar) {
                            Text(l10n.tr("config.mac_menu_bar_title"))
                            Text(l10n.tr("config.mac_menu_bar_desc"))
                        }
                        .disabled(lacks(.macMenus) || !draft.macMenus)
                        Toggle(isOn: $draft.macColorFontPanels) {
                            Text(l10n.tr("config.mac_pickers_title"))
                            Text(l10n.tr("config.mac_pickers_desc"))
                        }
                        .disabled(lacks(.macPickers))
                        Toggle(isOn: $draft.macDockAndNotifications) {
                            Text(l10n.tr("config.mac_shell_title"))
                            Text(l10n.tr("config.mac_shell_desc"))
                        }
                        .disabled(lacks(.macShell))
                        Toggle(isOn: $draft.liveMacControls) {
                            Text(l10n.tr("config.live_controls_title"))
                            Text(l10n.tr("config.live_controls_desc"))
                        }
                        .disabled(lacks(.liveControls) || !draft.macAppearance)
                    }
                    .padding(.top, 6)
                }
            }
            }

            if category == .folders {
            Card(title: l10n.tr("config.folders_card"), symbol: "folder", footnote: l10n.tr("config.folders_footnote")) {
                // Documents is always kept inside the prefix (PrefixSettings.foldersKeptInPrefix).
                ForEach([ProtectedMacFolder.downloads]) { folder in
                    Toggle(isOn: Binding(
                        get: { draft.foldersKeptInPrefix.contains(folder) },
                        set: { keep in
                            draft.foldersKeptInPrefix.removeAll { $0 == folder }
                            if keep { draft.foldersKeptInPrefix.append(folder) }
                        })) {
                        Text(l10n.tr("config.folder_keep_title", folder.displayName))
                        Text(l10n.tr("config.folder_keep_desc", folder.displayName))
                    }
                }
            }
            }

            if category == .input {
            Card(title: l10n.tr("config.keyboard_card"), symbol: "keyboard") {
                Toggle(l10n.tr("config.left_opt_alt"), isOn: $draft.leftOptionIsAlt)
                Toggle(l10n.tr("config.right_opt_alt"), isOn: $draft.rightOptionIsAlt)
                Divider()
                Toggle(isOn: $draft.rawMouse) {
                    Text(l10n.tr("config.raw_mouse_title"))
                    Text(l10n.tr("config.raw_mouse_desc"))
                }
                .disabled(lacks(.rawMouse))
            }

            dualSenseCard
            }

            if category == .advanced {
            Card(title: l10n.tr("config.redist_card"), symbol: "shippingbox.and.arrow.backward",
                 footnote: l10n.tr("config.redist_footnote")) {
                let canRun32Bit = selectedRuntime?.runs32BitPrograms == true
                ForEach(RedistributablePackage.allCases) { package in
                    let installed = model.isRedistributableInstalled(package, in: prefix)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(package.displayName)
                            if installed {
                                Label(l10n.tr("config.redist_installed"), systemImage: "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.green)
                            }
                        }
                        Spacer()
                        Button(installed ? l10n.tr("config.redist_reinstall") : l10n.tr("config.redist_install")) {
                            model.installRedistributable(package, in: prefix)
                        }
                        .fwButton()
                        .controlSize(.small)
                        .disabled(!canRun32Bit || model.busy[prefix.id] != nil)
                    }
                    if package != RedistributablePackage.allCases.last { Divider() }
                }
                if selectedRuntime?.runs32BitPrograms != true {
                    Label(l10n.tr("config.redist_needs_32bit"), systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Card(title: l10n.tr("config.dll_overrides_card"), symbol: "puzzlepiece.extension",
                 footnote: l10n.tr("config.dll_overrides_footnote")) {
                ForEach($draft.dllOverrides) { $override in
                    HStack {
                        TextField("d3d11", text: $override.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                            .frame(width: 200)
                        Picker(l10n.tr("config.order_label"), selection: $override.order) {
                            ForEach(DLLLoadOrder.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .labelsHidden()
                        Button {
                            draft.dllOverrides.removeAll { $0.id == override.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help(l10n.tr("config.remove_override"))
                    }
                }
                Button {
                    draft.dllOverrides.append(DLLOverride(name: "", order: .nativeThenBuiltin))
                } label: {
                    Label(l10n.tr("config.add_override"), systemImage: "plus")
                }
                .fwButton().controlSize(.small)
            }

            Card(title: l10n.tr("config.env_card"), symbol: "terminal",
                 footnote: l10n.tr("config.env_footnote")) {
                EnvironmentEditor(variables: $draft.environment)
            }

            }

            if category == .diagnostics {
            HangSnapshotCard(prefix: prefix)

            Card(title: l10n.tr("config.debug_card"), symbol: "ladybug",
                 footnote: l10n.tr("config.debug_footnote")) {
                TextField("-all", text: $draft.debugChannels)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                Divider()
                Toggle(isOn: $draft.debugLogging) {
                    Text(l10n.tr("config.debug_logging_title"))
                    Text(l10n.tr("config.debug_logging_desc"))
                }
                Divider()
                Toggle(isOn: $draft.streamlineLog) {
                    Text(l10n.tr("config.streamline_log_title"))
                    Text(l10n.tr("config.streamline_log_desc", PrefixSettings.streamlineLogName))
                }
            }
            }
        }
        .onChange(of: prefix.metadata.settings) { _, new in
            // Applied elsewhere (or just now): take the stored settings as the new baseline.
            draft = new
            desktopEnabled = new.virtualDesktop != nil
        }
    }

    /// The DualSense settings (runtime patches 0084-0088), for the whole prefix.
    private var dualSenseCard: some View {
        Card(title: l10n.tr("config.dualsense_card"), symbol: "gamecontroller",
             footnote: l10n.tr("config.dualsense_footnote")) {
            Toggle(isOn: $draft.dualSenseBluetoothAsWired) {
                Text(l10n.tr("config.ds_bluetooth_title"))
                Text(l10n.tr("config.ds_bluetooth_desc"))
            }
            .disabled(lacks(.dualSense))
            Divider()
            Row(label: l10n.tr("config.ds_xinput_label"), detail: l10n.tr("config.ds_xinput_detail")) {
                Picker(l10n.tr("config.ds_xinput_label"), selection: $draft.dualSenseXInput) {
                    ForEach(DualSenseXInputMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                            .disabled(mode == .pad && draft.dualSenseAsDualShock4)
                    }
                }
                .labelsHidden().fixedSize()
            }
            .disabled(lacks(.dualSense))
            if draft.dualSenseXInput == .pad {
                Label(l10n.tr("config.ds_xinput_pad_note"), systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            triggerRow(label: l10n.tr("config.ds_trigger_r2_label"),
                       effect: $draft.dualSenseTriggerR2, strength: $draft.dualSenseTriggerR2Strength)
            Divider()
            triggerRow(label: l10n.tr("config.ds_trigger_l2_label"),
                       effect: $draft.dualSenseTriggerL2, strength: $draft.dualSenseTriggerL2Strength)
            Toggle(isOn: $draft.dualSenseTriggerReplace) {
                Text(l10n.tr("config.ds_trigger_replace_title"))
                Text(l10n.tr("config.ds_trigger_replace_desc"))
            }
            .disabled(lacks(.dualSense))
            Divider()
            Toggle(isOn: $draft.dualSenseEdgeAsDualSense) {
                Text(l10n.tr("config.ds_edge_title"))
                Text(l10n.tr("config.ds_edge_desc"))
            }
            .disabled(lacks(.dualSense) || draft.dualSenseAsDualShock4)
            Toggle(isOn: $draft.dualSenseAsDualShock4) {
                Text(l10n.tr("config.ds_ds4_title"))
                Text(l10n.tr("config.ds_ds4_desc"))
            }
            .disabled(lacks(.dualSense))
            .onChange(of: draft.dualSenseAsDualShock4) { _, on in
                // As a DualShock 4 the pad is not also an XInput controller.
                if on, draft.dualSenseXInput == .pad { draft.dualSenseXInput = .off }
            }
            Divider()
            Toggle(isOn: $draft.dualSenseImprovedRumble) {
                Text(l10n.tr("config.ds_rumble_improved_title"))
                Text(l10n.tr("config.ds_rumble_improved_desc"))
            }
            .disabled(lacks(.dualSense))
        }
    }

    /// The effect menu is as wide as its longest choice, so with the strength menu beside it
    /// there is no room left for the label: the two menus go on a line of their own under it.
    private func triggerRow(label: String, effect: Binding<DualSenseTriggerEffect>, strength: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                Text(l10n.tr("config.ds_trigger_detail"))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Picker(label, selection: effect) {
                    ForEach(DualSenseTriggerEffect.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().fixedSize()
                Picker(l10n.tr("config.ds_trigger_strength"), selection: strength) {
                    Text(l10n.tr("config.ds_trigger_strength_default")).tag(0)
                    ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
                }
                .fixedSize()
                .disabled(effect.wrappedValue == .off)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(lacks(.dualSense))
    }

    private var syncNote: String? {
        draft.syncMode == .msync
            ? l10n.tr("config.msync_note")
            : nil
    }

    /// A line under a setting that says why a choice is greyed out, or what it changes elsewhere.
    private func settingNote(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Why KosmicKrisp cannot be used with the chosen runtime on this Mac; nil when it can.
    /// The choice is greyed out then, and a prefix that has it chosen already uses MoltenVK.
    private var kosmicKrispProblem: String? {
        guard let runtime = selectedRuntime else { return nil }
        switch runtime.unavailability(of: .kosmickrisp) {
        case .macOSTooOld: return l10n.tr("config.kosmickrisp_needs_macos", "\(VulkanDriver.kosmicKrispMinimumMacOS)")
        case .runtimeLacksIt: return l10n.tr("config.kosmickrisp_runtime_lacks", runtime.name)
        case nil: return nil
        }
    }

    /// What to know about the Vulkan driver as it is chosen now: why KosmicKrisp is not on
    /// offer, why a prefix that chose it stays on MoltenVK, and what does not work with it yet.
    private var vulkanDriverNotes: [String] {
        if let problem = kosmicKrispProblem { return [problem] }
        guard draft.vulkanDriver == .kosmickrisp else { return [] }
        if let game = GameFixes.moltenVKOnlyGame(in: prefix) {
            return [l10n.tr("config.kosmickrisp_pinned_game", game)]
        }
        // DLSS works there when the runtime's KosmicKrisp carries out FineWine's MetalFX request.
        if selectedRuntime?.kosmicKrispTakesMetalFXRequests == true {
            return [l10n.tr("config.kosmickrisp_limits_with_dlss")]
        }
        return [l10n.tr("config.kosmickrisp_limits")]
    }

    /// Why vkd3d-proton cannot be used as things are chosen now; nil when it can. The choice is
    /// greyed out then, and a prefix that has it chosen already uses Wine's vkd3d.
    private var vkd3dProtonProblem: String? {
        guard let runtime = selectedRuntime else { return nil }
        if !runtime.offers(.vkd3dProton) { return l10n.tr("config.vkd3d_proton_runtime_lacks", runtime.name) }
        if draft.vulkanDriver != .kosmickrisp || kosmicKrispProblem != nil
            || GameFixes.moltenVKOnlyGame(in: prefix) != nil {
            return l10n.tr("config.vkd3d_proton_needs_kosmickrisp")
        }
        return nil
    }

    private var graphicsNote: String? {
        guard let runtime = selectedRuntime else { return nil }
        var notes: [String] = []
        if draft.graphicsBackend != .wined3d, runtime.graphicsSpec(for: draft.graphicsBackend) == nil {
            notes.append(l10n.tr("config.graphics_note", runtime.name, draft.graphicsBackend.rawValue.uppercased()))
        }
        // A Direct3D 9 choice kept from another runtime, which this one lacks.
        if !runtime.offers(draft.direct3D9Backend) {
            notes.append(l10n.tr("config.d3d9_note", runtime.name, draft.direct3D9Backend.displayName))
        }
        return notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    private func applyBar(problems: [String]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if !problems.isEmpty {
                    ForEach(problems, id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                } else if hasChanges {
                    Label(model.isRunning(prefix)
                          ? l10n.tr("config.changes_running")
                          : l10n.tr("config.changes_pending"),
                          systemImage: "pencil.circle")
                } else {
                    Label(l10n.tr("config.settings_applied"), systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            Spacer()
            Button(l10n.tr("app.revert")) { revert() }
            .fwButton()
            .disabled(edited == prefix.metadata.settings && runtimeID == startingRuntimeID && profileID == prefix.metadata.profileID)
            Button(l10n.tr("app.apply")) {
                Task { await model.apply(edited, runtimeID: runtimeID, profileID: profileID, to: prefix) }
            }
            .fwProminentButton()
            .disabled(!hasChanges || !problems.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14, tint: problems.isEmpty && hasChanges ? Look.wine : nil)
    }
}


/// "75% · about 2268 × 1473": the screen a program sees at a render size, on the main display.
@MainActor
private func renderSizeLabel(_ percent: Int) -> String {
    guard let screen = NSScreen.main else { return "\(percent)%" }
    let scale = screen.backingScaleFactor
    let width = Int((screen.frame.width * scale * Double(percent) / 100).rounded())
    let height = Int((screen.frame.height * scale * Double(percent) / 100).rounded())
    return LanguageManager.shared.tr("config.render_size_value", percent, width, height)
}


/// The compiled shaders kept for a prefix, with their sizes, and a way to remove them.
struct ShaderCacheCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    @State private var entries: [ShaderCaches.Entry]?
    @State private var busy = false
    @State private var confirmShared = false

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    private var own: [ShaderCaches.Entry] { (entries ?? []).filter { !$0.shared } }
    private var shared: [ShaderCaches.Entry] { (entries ?? []).filter(\.shared) }

    private func name(_ kind: ShaderCaches.Kind) -> String { l10n.tr("shadercache.kind.\(kind.rawValue)") }

    private func reload() async {
        entries = await model.shaderCacheEntries(for: prefix)
    }

    var body: some View {
        Card(title: l10n.tr("shadercache.card"), symbol: "cpu", footnote: l10n.tr("shadercache.footnote")) {
            if let entries {
                if entries.isEmpty {
                    Text(l10n.tr("shadercache.none")).foregroundStyle(.secondary)
                }
                ForEach(own) { row($0) }
                if !shared.isEmpty {
                    Divider()
                    Text(l10n.tr("shadercache.shared_header")).font(.footnote).foregroundStyle(.secondary)
                    ForEach(shared) { row($0) }
                }
                Divider()
                HStack {
                    Text(l10n.tr("shadercache.total", size(own.reduce(0) { $0 + $1.bytes })))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button(l10n.tr("shadercache.clear")) {
                        Task { busy = true; await model.clearShaderCaches(for: prefix, includingShared: false); await reload(); busy = false }
                    }
                    .fwButton().disabled(own.isEmpty || busy || model.isRunning(prefix))
                    Button(l10n.tr("shadercache.clear_all")) { confirmShared = true }
                        .fwButton().disabled(entries.isEmpty || busy || model.isRunning(prefix))
                }
                if model.isRunning(prefix) {
                    Label(l10n.tr("shadercache.running"), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: prefix.id) { await reload() }
        .confirmationDialog(l10n.tr("shadercache.clear_all_title"), isPresented: $confirmShared) {
            Button(l10n.tr("shadercache.clear_all"), role: .destructive) {
                Task { busy = true; await model.clearShaderCaches(for: prefix, includingShared: true); await reload(); busy = false }
            }
        } message: {
            Text(l10n.tr("shadercache.clear_all_message"))
        }
    }

    private func row(_ entry: ShaderCaches.Entry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name(entry.kind))
                Text(entry.url.lastPathComponent).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(size(entry.bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } label: { Image(systemName: "magnifyingglass") }
            .buttonStyle(.borderless)
            .help(l10n.tr("shadercache.show"))
        }
    }
}

/// Diagnostics: a hang snapshot of the prefix's frozen program (`HangSnapshot`). It acts at once
/// (nothing to apply): the button works while something runs in the prefix and its runtime has
/// the tool; its help says why when it does not.
struct HangSnapshotCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix

    var body: some View {
        let blocker = model.hangSnapshotBlocker(for: prefix)
        let busy = model.busy[prefix.id] != nil
        let folder = model.service.hangSnapshotFolder(for: prefix)
        Card(title: l10n.tr("config.hang_card"), symbol: "waveform.path.ecg",
             footnote: l10n.tr("config.hang_footnote")) {
            Text(l10n.tr("config.hang_desc"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    Task { await model.captureHangSnapshot(for: prefix) }
                } label: {
                    Label(l10n.tr("config.hang_capture"), systemImage: "camera.metering.matrix")
                }
                .fwProminentButton()
                .disabled(blocker != nil || busy)
                .help(blocker ?? l10n.tr("config.hang_desc"))
                Button(l10n.tr("config.hang_show")) { NSWorkspace.shared.open(folder) }
                    .fwButton()
                    .disabled(!FileManager.default.fileExists(atPath: folder.path))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            if let blocker {
                Label(blocker, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
