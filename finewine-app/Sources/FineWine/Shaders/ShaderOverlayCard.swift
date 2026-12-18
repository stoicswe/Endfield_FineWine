import SwiftUI
import FineWineCore

/// FineWine's own overlay while a game compiles shaders: on or off and how much it says.
/// One app-wide choice, shown in the Metal HUD window and in every prefix's Graphics settings;
/// both read the same defaults key, so a change in one shows in the other. Running games follow
/// a change at once (ShaderOverlay.publish).
struct ShaderOverlayCard: View {
    @ObservedObject private var l10n = LanguageManager.shared
    /// The stored choice (ShaderOverlay.detail), watched so every copy of the card stays current.
    @AppStorage(ShaderOverlay.defaultsKey) private var stored = ShaderOverlayDetail.compact.rawValue
    /// Adds a line saying the choice is the same for every prefix (the prefix settings copy).
    var showsScope = false

    private var detail: ShaderOverlayDetail { ShaderOverlayDetail(rawValue: stored) ?? .compact }

    var body: some View {
        Card(title: l10n.tr("shaderoverlay.card"), symbol: "cpu",
             footnote: l10n.tr("shaderoverlay.footnote") + (showsScope ? " " + l10n.tr("shaderoverlay.scope") : "")) {
            Toggle(l10n.tr("shaderoverlay.show"), isOn: Binding(
                get: { detail != .off },
                set: { set($0 ? ShaderOverlay.lastShown : .off) }))
            Picker(l10n.tr("shaderoverlay.detail"), selection: Binding(
                get: { detail == .off ? .compact : detail },
                set: { set($0) })) {
                Text(l10n.tr("shaderoverlay.compact")).tag(ShaderOverlayDetail.compact)
                Text(l10n.tr("shaderoverlay.detailed")).tag(ShaderOverlayDetail.detailed)
            }
            .pickerStyle(.segmented)
            .disabled(detail == .off)
        }
    }

    private func set(_ detail: ShaderOverlayDetail) {
        ShaderOverlay.detail = detail   // also remembers the last shown level
        stored = detail.rawValue
        ShaderOverlay.publish()
    }
}
