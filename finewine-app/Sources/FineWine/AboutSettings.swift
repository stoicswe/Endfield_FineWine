import AppKit
import FineWineCore
import SwiftUI

/// Settings > About: this FineWine build, the runtimes it knows of, and the licences of FineWine
/// and of every upstream project in it (docs/project-information/60-about-and-licences.md).
struct AboutSettings: View {
    var body: some View {
        AboutHeaderArtwork()
        AboutBuildCard()
        AboutRuntimesCard()
        AboutLicensesCard()
    }
}

/// A label and a value that can be selected and copied, in the Mac's own form layout.
private struct InfoLine: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        LabeledContent(label) {
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Header artwork

/// The picture at the top of the About page. A piece of artwork will go here later; until then
/// it is the app icon (the dark appearance build-app.sh makes AppIcon.icns from). To swap in the
/// artwork, put an image named `artworkResourceName` (e.g. AboutArtwork.png) in
/// Contents/Resources (build-app.sh) or change `image` below: nothing else refers to it.
struct AboutHeaderArtwork: View {
    /// The bundle resource that replaces the icon once it exists.
    static let artworkResourceName = "AboutArtwork"

    private var artwork: NSImage? {
        Bundle.main.image(forResource: Self.artworkResourceName)
    }

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 128, height: 128)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
        .accessibilityLabel("FineWine")
    }
}

// MARK: - This build

private struct AboutBuildCard: View {
    @ObservedObject private var l10n = LanguageManager.shared
    private let details = AppBuildDetails.of()

    var body: some View {
        Card(title: l10n.tr("about.card_app"), symbol: "info.circle") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("FineWine").font(.title3.weight(.semibold))
                    Text(details.identity.summary).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button(l10n.tr("about.copy_details")) { copyDetails() }.fwButton()
            }
            Divider()
            InfoLine(label: l10n.tr("about.version"), value: versionText)
            InfoLine(label: l10n.tr("about.channel"), value: channelName)
            LabeledContent(l10n.tr("about.commit")) {
                if details.identity.commit.isEmpty {
                    Text(l10n.tr("about.not_recorded")).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        Text(String(details.identity.commit.prefix(12))).font(.callout.monospaced()).textSelection(.enabled)
                        if let url = commitURL {
                            Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                                .help(l10n.tr("about.view_commit"))
                                .accessibilityLabel(l10n.tr("about.view_commit"))
                        }
                    }
                }
            }
            InfoLine(label: l10n.tr("about.built"), value: builtText)
            InfoLine(label: l10n.tr("about.macos_minimum"),
                     value: details.minimumSystem.map { l10n.tr("about.macos_or_later", $0) } ?? l10n.tr("about.not_recorded"))
            InfoLine(label: l10n.tr("about.sdk"),
                     value: details.sdk.map { l10n.tr("about.macos_sdk", $0) } ?? l10n.tr("about.not_recorded"))
            InfoLine(label: l10n.tr("about.architecture"), value: architectureText)
            if let bundleID = details.bundleIdentifier {
                InfoLine(label: l10n.tr("about.bundle_id"), value: bundleID, monospaced: true)
            }
        }
    }

    private var versionText: String {
        let version = details.identity.version
        return details.bundleVersion.isEmpty || details.bundleVersion == version ? version : "\(version) (\(details.bundleVersion))"
    }

    private var channelName: String {
        if let channel = UpdateChannel(rawValue: details.identity.channel) {
            return l10n.tr("update.channel_\(channel.rawValue)")
        }
        return details.identity.channel == "dev" ? l10n.tr("about.channel_dev") : details.identity.channel
    }

    private var builtText: String {
        guard details.identity.builtAt != .distantPast else { return l10n.tr("about.not_recorded") }
        return details.identity.builtAt.formatted(date: .long, time: .shortened)
    }

    private var architectureText: String {
        let all = details.architectures.isEmpty ? [details.runningArchitecture] : details.architectures
        return all.joined(separator: ", ")
    }

    private var commitURL: URL? {
        let commit = details.identity.commit
        guard commit.count >= 7, commit.allSatisfy(\.isHexDigit) else { return nil }
        return URL(string: "https://github.com/\(UpdateChecker.repository)/commit/\(commit)")
    }

    /// The build in plain text, for a bug report.
    private func copyDetails() {
        var lines = ["FineWine \(versionText)",
                     "\(l10n.tr("about.channel", language: "en")): \(details.identity.channel)",
                     "\(l10n.tr("about.commit", language: "en")): \(details.identity.commit.isEmpty ? "-" : details.identity.commit)",
                     "\(l10n.tr("about.built", language: "en")): \(details.identity.builtAt == .distantPast ? "-" : ISO8601DateFormatter().string(from: details.identity.builtAt))",
                     "macOS minimum: \(details.minimumSystem ?? "-"), SDK: \(details.sdk ?? "-")",
                     "\(l10n.tr("about.architecture", language: "en")): \(architectureText)",
                     "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        for runtime in AppModel.shared.runtimes {
            let info = RuntimeBuildInfo.of(runtime)
            var line = "Runtime \(info.id) (\(info.name)), Wine \(info.wineVersion)"
            if let built = info.builtText { line += ", built \(built)" }
            if let source = info.source { line += ", \(source)" }
            lines.append(line)
            if !info.components.isEmpty {
                lines.append("  " + info.components.map { "\($0.name) \($0.summary)" }.joined(separator: "; "))
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

// MARK: - Runtimes

private struct AboutRuntimesCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var l10n = LanguageManager.shared

    var body: some View {
        Card(title: l10n.tr("about.card_runtimes"), symbol: "cpu", footnote: l10n.tr("about.runtimes_footnote")) {
            if model.runtimes.isEmpty {
                Text(l10n.tr("settings.no_runtimes")).foregroundStyle(.secondary)
            }
            ForEach(model.runtimes) { runtime in
                AboutRuntimeRow(runtime: runtime, expandedAtFirst: runtime.kind == .bundled)
                if runtime.id != model.runtimes.last?.id { Divider() }
            }
        }
    }
}

private struct AboutRuntimeRow: View {
    @ObservedObject private var l10n = LanguageManager.shared
    let runtime: WineRuntime
    @State private var expanded: Bool

    init(runtime: WineRuntime, expandedAtFirst: Bool) {
        self.runtime = runtime
        _expanded = State(initialValue: expandedAtFirst)
    }

    var body: some View {
        let info = RuntimeBuildInfo.of(runtime)
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                InfoLine(label: l10n.tr("about.runtime_id"), value: info.id, monospaced: true)
                InfoLine(label: l10n.tr("about.runtime_kind"), value: kindText(info))
                if !info.version.isEmpty { InfoLine(label: l10n.tr("about.runtime_version"), value: info.version) }
                if !info.wineVersion.isEmpty { InfoLine(label: l10n.tr("about.wine_version"), value: info.wineVersion) }
                InfoLine(label: l10n.tr("about.architecture"), value: info.architecture)
                InfoLine(label: l10n.tr("about.built"),
                         value: info.built?.formatted(date: .long, time: .shortened) ?? info.builtText ?? l10n.tr("about.not_recorded"))
                InfoLine(label: l10n.tr("about.runtime_source"), value: info.source ?? l10n.tr("about.not_recorded"))
                if let format = info.formatVersion {
                    InfoLine(label: l10n.tr("about.runtime_format"), value: String(format))
                }
                LabeledContent(l10n.tr("about.graphics")) {
                    if info.graphics.isEmpty {
                        Text(l10n.tr("about.none_recorded")).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(info.graphics) { item in
                                Text(graphicsLine(item)).font(.callout).textSelection(.enabled)
                            }
                        }
                    }
                }
                LabeledContent(l10n.tr("about.components")) {
                    if info.components.isEmpty {
                        Text(l10n.tr("about.none_recorded")).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(info.components) { component in
                                Text(component.summary.isEmpty ? component.name : "\(component.name)  \(component.summary)")
                                    .font(.callout)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                if let folder = RuntimeBuildInfo.licenseFolder(in: runtime) {
                    HStack {
                        Spacer()
                        Button(l10n.tr("about.show_runtime_licenses")) { NSWorkspace.shared.open(folder) }
                            .fwButton()
                            .controlSize(.small)
                    }
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Text(info.name).fontWeight(.medium)
                Pill(text: kindText(info), symbol: info.kind == .runner ? "play.rectangle" : "wineglass")
                Pill(text: placeText, symbol: placeSymbol)
            }
        }
    }

    private func kindText(_ info: RuntimeBuildInfo) -> String {
        switch info.kind {
        case .wine: return l10n.tr("about.kind_wine")
        case .runner: return l10n.tr("about.kind_runner")
        case .unknown: return l10n.tr("about.kind_unknown", info.kindText ?? "?")
        }
    }

    private func graphicsLine(_ item: RuntimeBuildInfo.Graphics) -> String {
        guard let component = item.component else { return item.id }
        return component.summary.isEmpty ? "\(item.id) (\(component.name))" : "\(item.id) (\(component.name) \(component.summary))"
    }

    private var placeText: String {
        switch runtime.kind {
        case .bundled: return l10n.tr("settings.builtin")
        case .managed: return l10n.tr("about.installed")
        case .external: return l10n.tr("settings.external")
        }
    }

    private var placeSymbol: String {
        switch runtime.kind {
        case .bundled: return "shippingbox"
        case .managed: return "internaldrive"
        case .external: return "folder"
        }
    }
}

// MARK: - Licences

private struct AboutLicensesCard: View {
    @ObservedObject private var l10n = LanguageManager.shared
    @State private var catalog: LicenseCatalog?
    @State private var loadFailed = false
    @State private var search = ""
    @State private var shown: LicenseProject?
    @State private var expandedGroups: Set<LicenseGroup> = Set(LicenseGroup.allCases).subtracting([.crates])

    var body: some View {
        Card(title: l10n.tr("about.card_licenses"), symbol: "doc.text", footnote: footnote) {
            if let catalog {
                TextField(l10n.tr("about.licenses_search"), text: $search)
                    .textFieldStyle(.roundedBorder)
                let groups = catalog.grouped(matching: search)
                if groups.isEmpty {
                    Text(l10n.tr("settings.no_match")).foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.group) { entry in
                    DisclosureGroup(isExpanded: groupBinding(entry.group)) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(entry.projects) { project in
                                LicenseProjectRow(project: project) { shown = project }
                                if project.id != entry.projects.last?.id { Divider().padding(.vertical, 4) }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        HStack {
                            Text(l10n.tr(entry.group.titleKey)).fontWeight(.medium)
                            Text("\(entry.projects.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            } else if loadFailed {
                Label(l10n.tr("about.licenses_unavailable"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task { load() }
        .onChange(of: search) { _, value in
            // Everything that matches is shown, the crates included.
            if !value.isEmpty { expandedGroups = Set(LicenseGroup.allCases) }
        }
        .sheet(item: $shown) { project in
            if let catalog { LicenseTextSheet(catalog: catalog, project: project) }
        }
    }

    private var footnote: String? {
        guard let catalog else { return nil }
        var text = l10n.tr("about.licenses_footnote", String((catalog.lockSHA256 ?? "?").prefix(12)))
        let missing = catalog.projectsWithoutText.count
        if missing > 0 { text += " " + l10n.tr("about.licenses_missing", missing) }
        return text
    }

    private func groupBinding(_ group: LicenseGroup) -> Binding<Bool> {
        Binding(get: { expandedGroups.contains(group) },
                set: { if $0 { expandedGroups.insert(group) } else { expandedGroups.remove(group) } })
    }

    private func load() {
        guard catalog == nil else { return }
        if let folder = LicenseCatalog.defaultFolder(), let loaded = try? LicenseCatalog.load(from: folder) {
            catalog = loaded
        } else {
            loadFailed = true
        }
    }
}

private struct LicenseProjectRow: View {
    @ObservedObject private var l10n = LanguageManager.shared
    let project: LicenseProject
    let open: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                HStack(spacing: 6) {
                    Text(project.license)
                    if !project.versionSummary.isEmpty {
                        Text("·")
                        Text(project.versionSummary).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                if project.files.isEmpty, let note = project.note {
                    Label(note, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button(l10n.tr("about.view_license"), action: open)
                .fwButton()
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

/// One project's licence texts, with where each was taken from.
private struct LicenseTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var l10n = LanguageManager.shared
    let catalog: LicenseCatalog
    let project: LicenseProject
    @State private var fileIndex = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.title2.weight(.semibold))
                HStack(spacing: 6) {
                    Pill(text: project.license, symbol: "doc.text")
                    if !project.versionSummary.isEmpty { Pill(text: project.versionSummary) }
                }
                if let url = project.homepageURL {
                    Link(l10n.tr("about.homepage"), destination: url).font(.callout)
                }
                if let note = project.note {
                    Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if project.files.isEmpty {
                Spacer()
            } else {
                if project.files.count > 1 {
                    Picker(l10n.tr("about.license_file"), selection: $fileIndex) {
                        ForEach(project.files.indices, id: \.self) { index in
                            Text(project.files[index].title).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                let file = project.files[min(fileIndex, project.files.count - 1)]
                HStack(spacing: 4) {
                    Text(l10n.tr("about.origin")).foregroundStyle(.secondary)
                    if let url = file.originURL {
                        Link(file.origin, destination: url).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(file.origin).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                }
                .font(.caption)
                ScrollView {
                    Text(catalog.text(of: file) ?? l10n.tr("about.text_missing"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .id(fileIndex)
            }
            HStack {
                Spacer()
                Button(l10n.tr("app.done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
    }
}
