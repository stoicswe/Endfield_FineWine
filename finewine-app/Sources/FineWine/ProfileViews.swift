import SwiftUI
import FineWineCore

/// Every profile in one place: what each one sets, which prefixes use it, and what can be done
/// with it (make a prefix from it, share it, rename, duplicate, delete), plus Import.
struct ProfileManagerSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    /// Called with a profile to make a new prefix from; the sheet closes first.
    var onNewPrefix: (SettingsProfile) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text(l10n.tr("profile.manager_title")).font(.title2.weight(.semibold))
            } icon: {
                Image(systemName: "square.stack.3d.up").foregroundStyle(Look.accent)
            }
            Text(l10n.tr("profile.card_footnote"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                if model.profiles.isEmpty {
                    Text(l10n.tr("profile.manager_empty"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(model.profiles.enumerated()), id: \.element.id) { index, profile in
                                if index > 0 { Divider() }
                                ProfileRow(profile: profile) {
                                    dismiss()
                                    onNewPrefix(profile)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 360)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()

            HStack {
                Button {
                    model.importProfiles()
                } label: {
                    Label(l10n.tr("profile.import"), systemImage: "square.and.arrow.down")
                }
                .fwButton()
                Spacer()
                Button(l10n.tr("tags.done")) { dismiss() }
                    .fwButton()
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background { Backdrop() }
        .onAppear { model.reloadProfiles() }
    }
}

/// One profile: its name, its main settings, the prefixes that use it, and its actions.
private struct ProfileRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    let profile: SettingsProfile
    let newPrefix: () -> Void
    @State private var expanded = false

    private var users: [Prefix] { model.prefixes.filter { $0.metadata.profileID == profile.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name).font(.headline)
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                    Text(usage).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: newPrefix) {
                    Label(l10n.tr("profile.new_prefix_from"), systemImage: "plus")
                }
                .fwButton()
                .disabled(model.usableRuntimes.isEmpty)
                .help(l10n.tr("profile.new_prefix_from_help", profile.name))
                Button {
                    model.exportProfile(profile)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .fwButton()
                .help(l10n.tr("profile.export_help", profile.name))
                Menu {
                    Button(l10n.tr("profile.rename_action")) { model.renameProfile(profile) }
                    Button(l10n.tr("profile.duplicate")) { model.duplicateProfile(profile) }
                    Divider()
                    Button(l10n.tr("profile.delete_action"), role: .destructive) { model.deleteProfile(profile) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(l10n.tr("profile.more_help"))
            }
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(details, id: \.0) { label, value in
                        HStack(alignment: .firstTextBaseline) {
                            Text(label).foregroundStyle(.secondary)
                            Spacer()
                            Text(value).multilineTextAlignment(.trailing)
                        }
                    }
                }
                .font(.callout)
                .padding(.top, 4)
            } label: {
                Text(l10n.tr("profile.show_settings")).font(.footnote)
            }
        }
        .padding(.vertical, 10)
    }

    /// "Windows 11 (26100) · DXMT · MoltenVK"
    private var summary: String {
        let s = profile.settings
        return [windows, s.graphicsBackend.displayName, s.vulkanDriver.displayName].joined(separator: " · ")
    }

    private var windows: String {
        let s = profile.settings
        return s.effectiveWindowsBuild.map { "\(s.windowsVersion.displayName) (\($0))" } ?? s.windowsVersion.displayName
    }

    private var usage: String {
        switch users.count {
        case 0: return l10n.tr("profile.used_by_none")
        case 1: return l10n.tr("profile.used_by_one", users[0].name)
        default: return l10n.tr("profile.used_by_many", users.count)
        }
    }

    private var details: [(String, String)] {
        let s = profile.settings
        let yes = l10n.tr("profile.on"), no = l10n.tr("profile.off")
        var rows: [(String, String)] = [
            (l10n.tr("config.win_version_label"), windows),
            (l10n.tr("config.direct3d_label"), s.graphicsBackend.displayName),
            (l10n.tr("config.d3d9_label"), s.direct3D9Backend.displayName),
            (l10n.tr("profile.detail_vulkan"), s.vulkanDriver.displayName),
            (l10n.tr("profile.detail_d3d12"), s.direct3D12Backend.displayName),
            (l10n.tr("profile.detail_hide_hypervisor"), s.hideHypervisor ? yes : no),
            (l10n.tr("profile.detail_game_fixes"), s.gameFixes ? yes : no),
            (l10n.tr("profile.detail_retina"), s.retinaMode ? yes : no),
            (l10n.tr("profile.detail_dlss"), s.dlssThroughMetalFX ? yes : no),
        ]
        if let desktop = s.virtualDesktop {
            rows.append((l10n.tr("profile.detail_desktop"), "\(desktop.width) × \(desktop.height)"))
        }
        if !s.dllOverrides.isEmpty {
            rows.append((l10n.tr("profile.detail_dll_overrides"),
                         s.dllOverrides.map { "\($0.name)=\($0.order.rawValue)" }.joined(separator: ", ")))
        }
        if !s.environment.isEmpty {
            rows.append((l10n.tr("profile.detail_environment"), s.environment.map(\.name).joined(separator: ", ")))
        }
        return rows
    }
}
