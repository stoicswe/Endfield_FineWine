import SwiftUI
import FineWineCore

/// The app-wide switches for shader preparation and the shared shader lists (Settings).
struct ShaderPreparationCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared
    @ObservedObject private var scheduler = ShaderPreparationScheduler.shared
    @AppStorage(ShaderPreparation.prepareKey) private var prepares = false
    @AppStorage(ShaderPreparation.iCloudKey) private var syncs = false

    private var iCloudAvailable: Bool { ShaderListSync.defaultCloudRoot() != nil }

    var body: some View {
        Card(title: l10n.tr("shaderprep.card"), symbol: "wand.and.stars", footnote: l10n.tr("shaderprep.footnote")) {
            Toggle(isOn: $prepares) {
                Text(l10n.tr("shaderprep.prepare_title"))
                Text(l10n.tr("shaderprep.prepare_desc"))
            }
            .onChange(of: prepares) { _, on in if !on { scheduler.stop() } }
            Divider()
            Toggle(isOn: $syncs) {
                Text(l10n.tr("shaderprep.icloud_title"))
                Text(iCloudAvailable ? l10n.tr("shaderprep.icloud_desc") : l10n.tr("shaderprep.icloud_unavailable"))
            }
            .disabled(!iCloudAvailable && !syncs)
            if !scheduler.status.isEmpty {
                Label(scheduler.status, systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(model.prefixes.filter { scheduler.offers[$0.id] != nil }) { prefix in
                if let offer = scheduler.offers[prefix.id] {
                    HStack {
                        Text(l10n.tr("shaderprep.offer", prefix.metadata.name, offer.fromName, "\(offer.pipelines)"))
                            .font(.callout)
                        Spacer()
                        Button(l10n.tr("shaderprep.notify_import")) { scheduler.takeOffer(for: prefix.id) }
                            .fwButton().controlSize(.small)
                    }
                }
            }
        }
    }
}
