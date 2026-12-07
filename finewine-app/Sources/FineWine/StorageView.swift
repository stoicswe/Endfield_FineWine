import SwiftUI
import AppKit
import Charts
import FineWineCore

/// Details → Storage: where a prefix's space goes, largest first, as a ring with its parts
/// listed beside it. A folder opens to its own parts; the path at the top goes back.
struct PrefixStorageView: View {
    @ObservedObject private var l10n = LanguageManager.shared
    let prefix: Prefix
    /// The folders opened, from the prefix down; empty for the prefix as a whole.
    @State private var path: [StorageEntry] = []
    /// Reports measured so far, by folder, so going back is instant.
    @State private var reports: [String: StorageReport] = [:]
    @State private var loading = false
    @State private var angle: Double?
    @State private var hovered: String?
    @State private var freeBytes: Int64?

    private var key: String { path.last?.id ?? "overview" }
    private var report: StorageReport? { reports[key] }

    /// The ring's parts: the seven largest, then the rest as one.
    struct Slice: Identifiable {
        let id: String
        let name: String
        let bytes: Int64
        let color: Color
        let entry: StorageEntry?
    }

    private static var colors: [Color] { [Look.wine, .blue, .orange, .green, .purple, .teal, .pink] }

    private func slices(_ report: StorageReport) -> [Slice] {
        let parts = report.entries.filter { $0.bytes > 0 }
        var result = parts.prefix(7).enumerated().map { index, entry in
            Slice(id: entry.id, name: name(entry), bytes: entry.bytes, color: Self.colors[index], entry: entry)
        }
        let rest = parts.dropFirst(7)
        if !rest.isEmpty {
            result.append(Slice(id: "other", name: l10n.tr("storage.other", rest.count),
                                bytes: rest.reduce(0) { $0 + $1.bytes }, color: .gray, entry: nil))
        }
        return result
    }

    private func name(_ entry: StorageEntry) -> String {
        entry.kind == .prefixData ? l10n.tr("storage.prefix_data") : entry.name
    }

    /// What a top-level folder of drive_c usually holds.
    private func hint(_ entry: StorageEntry) -> String? {
        guard path.isEmpty else { return nil }
        if entry.kind == .prefixData { return l10n.tr("storage.hint_prefix_data") }
        switch entry.name.lowercased() {
        case "program files", "program files (x86)": return l10n.tr("storage.hint_program_files")
        case "users": return l10n.tr("storage.hint_users")
        case "windows": return l10n.tr("storage.hint_windows")
        case "programdata": return l10n.tr("storage.hint_programdata")
        default: return nil
        }
    }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func percent(_ bytes: Int64, of total: Int64) -> String {
        guard total > 0 else { return "0%" }
        return (Double(bytes) / Double(total)).formatted(.percent.precision(.fractionLength(bytes * 1000 < total ? 1 : 0)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            breadcrumb
            if let report {
                ringCard(report)
                metrics(report)
                contentsCard(report)
                if !report.largestFiles.isEmpty { largestCard(report) }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(l10n.tr("storage.measuring")).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
                .glassCard()
            }
        }
        .task(id: key) { await load() }
        .onAppear {
            freeBytes = (try? prefix.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        }
    }

    // MARK: Parts

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            crumb(prefix.name, symbol: "shippingbox", current: path.isEmpty) { path = [] }
            ForEach(Array(path.enumerated()), id: \.element.id) { index, entry in
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                crumb(name(entry), symbol: "folder", current: index == path.count - 1) { path = Array(path.prefix(index + 1)) }
            }
            Spacer()
            if loading, report != nil { ProgressView().controlSize(.small) }
            Button {
                reports[key] = nil
                Task { await load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .fwButton()
            .controlSize(.small)
            .help(l10n.tr("storage.measure_again"))
            .accessibilityLabel(l10n.tr("storage.measure_again"))
            .disabled(loading)
        }
    }

    private func crumb(_ title: String, symbol: String, current: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(current ? .semibold : .regular))
                .foregroundStyle(current ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .disabled(current)
    }

    private func ringCard(_ report: StorageReport) -> some View {
        let slices = slices(report)
        let selected = selectedSlice(slices) ?? slices.first { $0.id == hovered }
        return HStack(alignment: .center, spacing: 28) {
            ZStack {
                Chart(slices) { slice in
                    SectorMark(angle: .value(l10n.tr("shell.files_size"), Double(slice.bytes)),
                               innerRadius: .ratio(0.64), angularInset: 1.5)
                        .cornerRadius(4)
                        .foregroundStyle(slice.color.gradient)
                        .opacity(selected == nil || selected?.id == slice.id ? 1 : 0.35)
                }
                .chartAngleSelection(value: $angle)
                .chartLegend(.hidden)
                VStack(spacing: 2) {
                    Text(Self.size(selected?.bytes ?? report.total))
                        .font(.title2.weight(.bold)).monospacedDigit()
                    Text(selected.map { $0.name } ?? l10n.tr("storage.total"))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.center)
                        .frame(maxWidth: 110)
                    if let selected {
                        Text(percent(selected.bytes, of: report.total)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(width: 220, height: 220)
            .animation(.snappy(duration: 0.2), value: selected?.id)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(slices) { slice in
                    HStack(spacing: 8) {
                        Circle().fill(slice.color).frame(width: 10, height: 10)
                        Text(slice.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Self.size(slice.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        Text(percent(slice.bytes, of: report.total))
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .font(.callout)
                    .padding(.vertical, 2)
                    .contentShape(.rect)
                    .onHover { hovered = $0 ? slice.id : (hovered == slice.id ? nil : hovered) }
                    .onTapGesture { if let entry = slice.entry, entry.kind != .file { open(entry) } }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .glassCard(padding: 20)
    }

    /// The slice under the pointer in the ring.
    private func selectedSlice(_ slices: [Slice]) -> Slice? {
        guard let angle else { return nil }
        var running = 0.0
        for slice in slices {
            running += Double(slice.bytes)
            if angle <= running { return slice }
        }
        return nil
    }

    private func metrics(_ report: StorageReport) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
            metric(l10n.tr("storage.total"), Self.size(report.total), symbol: "internaldrive")
            metric(l10n.tr("storage.files"), report.files.formatted(), symbol: "doc.on.doc")
            metric(l10n.tr("storage.folders"), report.folders.formatted(), symbol: "folder")
            if let largest = report.largestFiles.first {
                metric(l10n.tr("storage.largest_file"), Self.size(largest.bytes), symbol: "doc.zipper", detail: largest.name)
            }
            if let freeBytes {
                metric(l10n.tr("storage.free"), Self.size(freeBytes), symbol: "externaldrive.badge.checkmark")
            }
        }
    }

    private func metric(_ title: String, _ value: String, symbol: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 12)
    }

    private func contentsCard(_ report: StorageReport) -> some View {
        let largest = report.entries.first?.bytes ?? 1
        return Card(title: l10n.tr("storage.contents"), symbol: "list.bullet.indent") {
            if report.entries.isEmpty {
                Text(l10n.tr("storage.empty")).foregroundStyle(.secondary)
            }
            ForEach(report.entries) { entry in
                Button {
                    if entry.kind != .file { open(entry) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: entry.kind == .file ? "doc" : entry.kind == .prefixData ? "gearshape.2" : "folder.fill")
                            .foregroundStyle(entry.kind == .file ? Color.secondary : Look.accent)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(name(entry)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text(Self.size(entry.bytes)).monospacedDigit().foregroundStyle(.secondary)
                                Text(percent(entry.bytes, of: report.total))
                                    .monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .trailing)
                            }
                            GeometryReader { geo in
                                Capsule().fill(.quaternary)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Look.accent.gradient)
                                            .frame(width: max(3, geo.size.width * Double(entry.bytes) / Double(max(largest, 1))))
                                    }
                            }
                            .frame(height: 5)
                            if entry.kind != .file {
                                Text([hint(entry), l10n.tr("storage.counts", entry.files.formatted(), entry.folders.formatted())]
                                        .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(entry.kind == .file ? .clear : .secondary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if entry.kind != .file {
                        Button(l10n.tr("storage.open_folder")) { open(entry) }
                    }
                    Button(l10n.tr("app.show_in_finder")) { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                }
                if entry.id != report.entries.last?.id { Divider() }
            }
        }
    }

    private func largestCard(_ report: StorageReport) -> some View {
        Card(title: l10n.tr("storage.largest_files"), symbol: "doc.zipper") {
            ForEach(report.largestFiles) { file in
                HStack(spacing: 10) {
                    Image(systemName: "doc").foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Text(relativePath(file.url.deletingLastPathComponent()))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    Spacer(minLength: 8)
                    Text(Self.size(file.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(l10n.tr("app.show_in_finder"))
                    .accessibilityLabel(l10n.tr("app.show_in_finder"))
                }
            }
        }
    }

    private func relativePath(_ url: URL) -> String {
        let root = prefix.directory.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        return full.hasPrefix(root) ? String(full.dropFirst(root.count + 1)) : full
    }

    // MARK: Measuring

    private func open(_ entry: StorageEntry) {
        guard entry.kind == .folder else {
            if entry.kind == .prefixData { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
            return
        }
        angle = nil
        hovered = nil
        path.append(entry)
    }

    private func load() async {
        let key = key
        guard reports[key] == nil else { return }
        let folder = path.last?.url, prefixURL = prefix.directory
        let flag = CancelFlag()
        loading = true
        defer { loading = false }
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { () -> StorageReport in
                if let folder { return PrefixStorage.breakdown(of: folder, isCancelled: { flag.isSet }) }
                return PrefixStorage.overview(of: prefixURL, isCancelled: { flag.isSet })
            }.value
        } onCancel: {
            flag.set()
        }
        if !Task.isCancelled { reports[key] = result }
    }
}

/// Tells a background measurement to stop when the view no longer wants it.
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
