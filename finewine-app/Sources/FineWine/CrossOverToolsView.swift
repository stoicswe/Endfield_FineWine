import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FineWineCore

enum CrossOverTool: String {
    case bottleSettings, efmi, notProton, metalHUD

    var title: String { tr("crossover.tool.\(rawValue)") }
    var symbol: String {
        switch self {
        case .bottleSettings: return "slider.horizontal.3"
        case .efmi: return "puzzlepiece.extension"
        case .notProton: return "gamecontroller"
        case .metalHUD: return "speedometer"
        }
    }
}

/// Standalone CrossOver tooling windows. Their scope is made explicit in the copy: actions edit
/// only the selected live CrossOver bottle, never a FineWine-managed prefix.
struct CrossOverToolsView: View {
    let tool: CrossOverTool
    @ObservedObject private var l10n = LanguageManager.shared
    @State private var bottles: [CrossOverToolBottle] = []
    @State private var selectedBottle: CrossOverToolBottle?
    @State private var settings = CrossOverBottleSettings()
    @State private var efmiFolder: URL?
    @State private var patchedApp: URL?
    @State private var notice: String?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if tool == .metalHUD { ShaderOverlayCard() }
                    bottlePicker
                    switch tool {
                    case .bottleSettings: settingsContent
                    case .efmi: efmiContent
                    case .notProton: notProtonContent
                    case .metalHUD: hudContent
                    }
                    result
                }
                .padding(20)
            }
        }
        .frame(minWidth: 560, minHeight: 430)
        .onAppear(perform: refresh)
        .onChange(of: selectedBottle) { _, _ in loadBottleState() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tool.symbol)
                .font(.title2)
                .foregroundStyle(Look.accent)
                .frame(width: 44, height: 44)
                .fwGlass(tint: Look.wine.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title).font(.title2.weight(.semibold))
                Text(tool == .metalHUD
                     ? tr("crossover.hud_scope")
                     : tr("crossover.scope"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var bottlePicker: some View {
        Card(title: tr("crossover.bottle_card"), symbol: "shippingbox") {
            HStack {
                if bottles.isEmpty {
                    Text(tr("crossover.no_bottles")).foregroundStyle(.secondary)
                } else {
                    Picker(tr("crossover.bottle"), selection: $selectedBottle) {
                        ForEach(bottles) { bottle in
                            Text(bottle.name).tag(Optional(bottle))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
                Button(tr("crossover.choose"), action: chooseBottle).fwButton()
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .fwButton().help(tr("crossover.rescan"))
            }
        }
    }

    private var settingsContent: some View {
        Card(title: tr("crossover.graphics_card"), symbol: "display") {
            Picker(tr("crossover.backend"), selection: $settings.backend) {
                ForEach(CrossOverBackend.allCases) { backend in
                    Text(backend.title).tag(backend)
                }
            }
            Toggle(tr("crossover.msync"), isOn: $settings.msync)
            if let key = settings.backend.upscalerKey {
                Toggle(tr("crossover.upscaling", key == "D3DM_ENABLE_METALFX" ? "MetalFX" : tr("crossover.nv_extension")), isOn: $settings.upscaling)
            }
            Toggle(tr("crossover.enable_hud"), isOn: $settings.metalHUD)
            Picker(tr("crossover.fps_cap"), selection: Binding(get: { settings.fpsCap ?? "uncapped" }, set: { settings.fpsCap = $0 == "uncapped" ? nil : $0 })) {
                Text(tr("crossover.uncapped")).tag("uncapped")
                Text(tr("crossover.fps", 60)).tag("60")
                Text(tr("crossover.fps", 120)).tag("120")
            }
            Divider()
            HStack {
                Button(tr("crossover.apply"), action: saveSettings)
                    .fwProminentButton()
                    .disabled(selectedBottle == nil || working)
                Text(tr("crossover.backup_note"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var efmiContent: some View {
        Card(title: tr("crossover.efmi_card"), symbol: "puzzlepiece.extension",
             footnote: tr("crossover.efmi_footnote")) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("crossover.efmi_folder"))
                    Text(efmiFolder?.path ?? tr("crossover.not_found")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(tr("crossover.choose"), action: chooseEFMI).fwButton()
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("crossover.patched_app"))
                    Text(patchedApp?.path ?? tr("crossover.patched_app_hint")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(tr("crossover.choose"), action: choosePatchedApp).fwButton()
            }
            Divider()
            HStack {
                Button(efmiFolder.map(CrossOverTools.efmiApplied) == true ? tr("crossover.reapply_chain") : tr("crossover.apply_chain"), action: applyEFMI)
                    .fwProminentButton()
                    .disabled(selectedBottle == nil || efmiFolder == nil || patchedApp == nil || working)
                Button(tr("crossover.revert"), action: revertEFMI)
                    .fwButton()
                    .disabled(efmiFolder.map(CrossOverTools.efmiApplied) != true || working)
            }
        }
    }

    private var hudContent: some View {
        Card(title: tr("crossover.hud_card"), symbol: "speedometer",
             footnote: tr("crossover.hud_footnote")) {
            let enabled = settings.metalHUD
            HStack {
                Label(enabled ? tr("crossover.hud_enabled") : tr("crossover.hud_disabled"), systemImage: enabled ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(enabled ? .green : .secondary)
                Spacer()
                Button(enabled ? tr("crossover.disable_hud") : tr("crossover.enable_hud_button")) {
                    settings.metalHUD.toggle(); saveSettings()
                }
                .fwProminentButton()
                .disabled(selectedBottle == nil || working)
            }
            Picker(tr("crossover.fps_cap"), selection: Binding(get: { settings.fpsCap ?? "uncapped" }, set: { settings.fpsCap = $0 == "uncapped" ? nil : $0 })) {
                Text(tr("crossover.uncapped")).tag("uncapped")
                Text(tr("crossover.fps", 60)).tag("60")
                Text(tr("crossover.fps", 120)).tag("120")
            }
            Button(tr("crossover.save_fps_cap"), action: saveSettings).fwButton().disabled(selectedBottle == nil || working)
        }
    }

    private var notProtonContent: some View {
        Card(title: tr("crossover.notproton_card"), symbol: "steamlogo",
             footnote: tr("crossover.notproton_footnote")) {
            let status = CrossOverTools.notProtonStatus()
            LabeledContent(tr("crossover.steam"), value: status.steamInstalled ? tr("crossover.detected") : tr("crossover.not_installed"))
            LabeledContent(tr("crossover.notproton"), value: status.notProtonInstalled ? tr("crossover.detected") : tr("crossover.not_installed"))
            LabeledContent(tr("crossover.runner"), value: status.isRegistered ? tr("crossover.registered") : tr("crossover.not_registered"))
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("crossover.patched_app"))
                    Text(patchedApp?.path ?? tr("crossover.patched_app_register_hint")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(tr("crossover.choose"), action: choosePatchedApp).fwButton()
            }
            HStack {
                Button(status.isRegistered ? tr("crossover.update_registration") : tr("crossover.register"), action: registerNotProton)
                    .fwProminentButton()
                    .disabled(patchedApp == nil || !status.steamInstalled || working)
                if status.isRegistered {
                    Button(tr("crossover.unregister"), role: .destructive, action: unregisterNotProton).fwButton().disabled(working)
                }
            }
        }
    }

    @ViewBuilder private var result: some View {
        if working { HStack { ProgressView(); Text(tr("crossover.working")).foregroundStyle(.secondary) }.glassCard(padding: 12) }
        if let notice { Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(.green).glassCard(padding: 12) }
        if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).glassCard(padding: 12) }
    }

    private func refresh() {
        let found = CrossOverToolBottle.detected()
        bottles = found
        if selectedBottle == nil || !found.contains(selectedBottle!) {
            selectedBottle = found.first { $0.name.localizedCaseInsensitiveContains("endfield") } ?? found.first
        }
        loadBottleState()
    }

    private func loadBottleState() {
        notice = nil; error = nil
        guard let bottle = selectedBottle else { return }
        do {
            settings = try CrossOverBottleSettings.read(bottle.url)
            if tool == .efmi { efmiFolder = CrossOverTools.locateEFMI(in: bottle.url) }
        } catch { self.error = error.localizedDescription }
    }

    private func chooseBottle() {
        let panel = NSOpenPanel()
        panel.title = tr("crossover.choose_bottle_title")
        panel.message = tr("crossover.choose_bottle_msg")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let found = CrossOverToolBottle.fromSelection(url)
        guard !found.isEmpty else { error = tr("crossover.err_no_bottle", url.path); return }
        for bottle in found where !bottles.contains(bottle) { bottles.append(bottle) }
        bottles.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        selectedBottle = found.first
    }

    private func chooseEFMI() {
        let panel = NSOpenPanel()
        panel.title = tr("crossover.choose_efmi_title"); panel.message = tr("crossover.choose_efmi_msg")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent("d3dx.ini").path) else { error = tr("crossover.err_no_d3dx"); return }
            efmiFolder = url; error = nil
        }
    }

    private func choosePatchedApp() {
        let panel = NSOpenPanel()
        panel.title = tr("crossover.choose_app_title"); panel.message = tr("crossover.choose_app_msg")
        panel.allowedContentTypes = [.applicationBundle]; panel.canChooseFiles = false; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            guard CrossOverTools.patchedAppIsUsable(url) else { error = tr("crossover.err_no_runner"); return }
            patchedApp = url; error = nil
        }
    }

    private func saveSettings() {
        guard let bottle = selectedBottle else { return }
        do { try settings.write(to: bottle.url); notice = tr("crossover.saved", bottle.name); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func applyEFMI() {
        guard let bottle = selectedBottle, let importer = efmiFolder, let app = patchedApp else { return }
        do { try CrossOverTools.applyEFMI(bottle: bottle.url, importer: importer, patchedApp: app); notice = tr("crossover.efmi_applied"); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func revertEFMI() {
        guard let importer = efmiFolder else { return }
        do { try CrossOverTools.revertEFMI(importer: importer); notice = tr("crossover.efmi_removed"); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func registerNotProton() {
        guard let app = patchedApp else { return }
        working = true; error = nil; notice = nil
        Task.detached {
            do {
                try CrossOverTools.registerNotProton(patchedApp: app)
                await MainActor.run { working = false; notice = tr("crossover.registered_notice") }
            } catch { await MainActor.run { working = false; self.error = error.localizedDescription } }
        }
    }

    private func unregisterNotProton() {
        do { try CrossOverTools.unregisterNotProton(); notice = tr("crossover.unregistered_notice"); error = nil }
        catch { self.error = error.localizedDescription }
    }
}
