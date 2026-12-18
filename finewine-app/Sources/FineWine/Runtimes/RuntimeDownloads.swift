import SwiftUI
import AppKit
import FineWineCore

/// The FineWine runtimes on the project's releases page, under Settings → Wine Runtimes: a
/// runtime of an older release (or of a support branch) can be downloaded and then chosen for
/// a prefix like any other. Nothing is read from GitHub until Settings is opened.
@MainActor
final class RuntimeDownloadsModel: ObservableObject {
    static let shared = RuntimeDownloadsModel()

    enum State: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var available: [RuntimeDownload] = []
    /// Downloads in progress: runtime id → fraction done (0…1, or -1 while unpacking).
    @Published private(set) var progress: [String: Double] = [:]

    private var tasks: [String: UpdateDownload] = [:]

    func loadOnce() {
        if state == .idle { Task { await load() } }
    }

    func load() async {
        guard state != .loading else { return }
        state = .loading
        do {
            available = try await RuntimeCatalog.fetch()
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func isInstalled(_ download: RuntimeDownload) -> Bool {
        AppModel.shared.runtimes.contains { $0.id == download.id }
    }

    func cancel(_ download: RuntimeDownload) {
        tasks[download.id]?.cancel()
    }

    func install(_ download: RuntimeDownload) async {
        guard progress[download.id] == nil else { return }
        progress[download.id] = 0
        defer { progress[download.id] = nil; tasks[download.id] = nil }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FineWine/Runtimes", isDirectory: true)
        let archive = caches.appendingPathComponent(download.asset.name)
        let id = download.id
        let task = UpdateDownload(destination: archive, expectedSize: download.asset.size) { received, expected in
            Task { @MainActor in
                guard RuntimeDownloadsModel.shared.progress[id] != nil, expected > 0 else { return }
                RuntimeDownloadsModel.shared.progress[id] = min(1, Double(received) / Double(expected))
            }
        }
        tasks[id] = task
        do {
            _ = try await task.run(download.asset.downloadURL)
            progress[id] = -1
            var checksum: String?
            if let sums = download.checksums {
                checksum = UpdateChecker.checksum(for: download.asset.name, inSums: try await UpdateChecker.fetchText(sums.downloadURL))
            }
            let store = AppModel.shared.service.runtimes
            let expected = checksum
            _ = try await Task.detached(priority: .userInitiated) {
                defer { try? FileManager.default.removeItem(at: archive) }
                return try RuntimeCatalog.install(archive: archive, id: id, expectedSHA256: expected, into: store)
            }.value
            AppModel.shared.reload()
        } catch {
            try? FileManager.default.removeItem(at: archive)
            if (error as? URLError)?.code == .cancelled { return }
            AppModel.shared.show(error, title: tr("runtime_dl.err_install", download.id))
        }
    }
}

/// The part of the Wine Runtimes card that lists the runtimes on the releases page.
struct RuntimeDownloadsSection: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var downloads = RuntimeDownloadsModel.shared
    @ObservedObject private var l10n = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n.tr("runtime_dl.title")).font(.subheadline).fontWeight(.medium)
                Spacer()
                if downloads.state == .loading {
                    ProgressView().controlSize(.small)
                } else {
                    Button(l10n.tr("runtime_dl.refresh")) { Task { await downloads.load() } }
                        .fwButton()
                        .controlSize(.small)
                }
            }
            switch downloads.state {
            case .failed(let message):
                Label(l10n.tr("runtime_dl.err_list", message), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            case .loaded where downloads.available.isEmpty:
                Text(l10n.tr("runtime_dl.none")).font(.caption).foregroundStyle(.secondary)
            default:
                EmptyView()
            }
            ForEach(downloads.available) { item in
                row(item)
            }
        }
        .onAppear { downloads.loadOnce() }
    }

    @ViewBuilder private func row(_ item: RuntimeDownload) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.release.name).fontWeight(.medium)
                    if item.isSupportBuild { Pill(text: l10n.tr("runtime_dl.support"), symbol: "lifepreserver") }
                    if model.runtimes.first(where: { $0.kind == .bundled })?.id == item.id {
                        Pill(text: l10n.tr("settings.builtin"), symbol: "shippingbox")
                    }
                }
                Text(caption(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let fraction = downloads.progress[item.id] {
                if fraction < 0 {
                    ProgressView().controlSize(.small)
                    Text(l10n.tr("runtime_dl.installing")).font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView(value: fraction).frame(width: 90)
                    Button(l10n.tr("app.cancel")) { downloads.cancel(item) }
                        .fwButton()
                        .controlSize(.small)
                }
            } else if downloads.isInstalled(item) {
                Pill(text: l10n.tr("runtime_dl.installed"), symbol: "checkmark")
            } else {
                Button(l10n.tr("runtime_dl.download")) { Task { await downloads.install(item) } }
                    .fwButton()
                    .controlSize(.small)
            }
        }
    }

    private func caption(_ item: RuntimeDownload) -> String {
        let size = ByteCountFormatter.string(fromByteCount: item.asset.size, countStyle: .file)
        var parts = [item.id, size]
        if let date = item.release.publishedAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }
}
