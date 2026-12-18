import Foundation

/// The licences of FineWine and of every upstream project in the app and its runtime, as
/// `scripts/collect-licenses.py` gathered them from finewine-sources.lock (docs/project-information/
/// 60-about-and-licences.md). The texts ship with the app in Contents/Resources/Licenses, so
/// Settings > About shows them offline.
public struct LicenseCatalog: Decodable, Equatable, Sendable {
    /// The newest `format` of licenses.json this app reads.
    public static let currentFormat = 1
    /// The name of the folder in the app's resources, and of the list in it.
    public static let folderName = "Licenses"
    public static let listName = "licenses.json"

    public var format: Int
    /// The SHA-256 of the finewine-sources.lock the list was made from.
    public var lockSHA256: String?
    /// The FineWine commit the list was made at.
    public var finewineCommit: String?
    public var projects: [LicenseProject]

    /// The folder `texts` paths are relative to; not part of the list itself.
    public var folder: URL?

    private enum CodingKeys: String, CodingKey { case format, lockSHA256, finewineCommit, projects }

    public init(format: Int = currentFormat, lockSHA256: String? = nil, finewineCommit: String? = nil,
                projects: [LicenseProject], folder: URL? = nil) {
        self.format = format
        self.lockSHA256 = lockSHA256
        self.finewineCommit = finewineCommit
        self.projects = projects
        self.folder = folder
    }

    public enum LoadError: Error, Equatable {
        case missing
        case newerFormat(Int)
    }

    /// The list in `folder` (a Licenses folder as collect-licenses.py writes it).
    public static func load(from folder: URL) throws -> LicenseCatalog {
        let url = folder.appendingPathComponent(listName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw LoadError.missing }
        var catalog = try JSONDecoder().decode(LicenseCatalog.self, from: Data(contentsOf: url))
        guard catalog.format <= currentFormat else { throw LoadError.newerFormat(catalog.format) }
        catalog.folder = folder
        return catalog
    }

    /// Where the app's licences are: Contents/Resources/Licenses in FineWine.app (build-app.sh
    /// copies them there), else the source tree's, for `swift run` and the tests.
    public static func defaultFolder(bundle: Bundle = .main) -> URL? {
        var candidates: [URL] = []
        if let resources = bundle.resourceURL { candidates.append(resources.appendingPathComponent(folderName, isDirectory: true)) }
        candidates.append(sourceFolder)
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(listName).path) }
    }

    /// Sources/FineWineCore/Licenses, beside this file's folder (Updates).
    public static var sourceFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// The text of one of a project's files, when it is there.
    public func text(of file: LicenseFile) -> String? {
        guard let folder, RuntimeManifest.isInsidePath(file.path) else { return nil }
        let url = folder.appendingPathComponent(file.path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// The projects of each group, in `LicenseGroup` order, FineWine first; the projects in a
    /// group keep the list's order, which puts each project before what it carries.
    public func grouped(matching search: String = "") -> [(group: LicenseGroup, projects: [LicenseProject])] {
        let shown = projects.filter { $0.matches(search) }
        return LicenseGroup.allCases.compactMap { group in
            let members = shown.filter { $0.licenseGroup == group }
            return members.isEmpty ? nil : (group, members)
        }
    }

    /// Projects listed without any licence file (each has a note saying why).
    public var projectsWithoutText: [LicenseProject] { projects.filter { $0.files.isEmpty } }
}

/// What a project is in FineWine, which the About page groups by.
public enum LicenseGroup: String, CaseIterable, Sendable {
    case app, wine, emulation, graphics, media, steam, crates, other

    public var titleKey: String { "about.group_\(rawValue)" }
}

public struct LicenseProject: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    /// SPDX expression where there is one, else a short name ("Steamworks SDK licence").
    public var license: String
    public var version: String?
    public var commit: String?
    public var homepage: String?
    /// Why a text is missing, or where the project's text comes from when that is unusual.
    public var note: String?
    public var files: [LicenseFile]

    public init(id: String, name: String, group: String, license: String, version: String? = nil,
                commit: String? = nil, homepage: String? = nil, note: String? = nil, files: [LicenseFile] = []) {
        self.id = id
        self.name = name
        self.group = group
        self.license = license
        self.version = version
        self.commit = commit
        self.homepage = homepage
        self.note = note
        self.files = files
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? LicenseGroup.other.rawValue
        license = try c.decodeIfPresent(String.self, forKey: .license) ?? ""
        version = try c.decodeIfPresent(String.self, forKey: .version)
        commit = try c.decodeIfPresent(String.self, forKey: .commit)
        homepage = try c.decodeIfPresent(String.self, forKey: .homepage)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        files = try c.decodeIfPresent([LicenseFile].self, forKey: .files) ?? []
    }

    private enum CodingKeys: String, CodingKey { case id, name, group, license, version, commit, homepage, note, files }

    public var licenseGroup: LicenseGroup { LicenseGroup(rawValue: group) ?? .other }

    public var homepageURL: URL? {
        guard let homepage, let url = URL(string: homepage), ["https", "http"].contains(url.scheme ?? "") else { return nil }
        return url
    }

    /// "v1.4.2 · db660224", the version and the start of the commit, whichever are known.
    public var versionSummary: String {
        var parts: [String] = []
        if let version, !version.isEmpty { parts.append(version) }
        if let commit, !commit.isEmpty { parts.append(String(commit.prefix(8))) }
        return parts.joined(separator: " · ")
    }

    public func matches(_ search: String) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        return [name, license, version ?? "", commit ?? ""].contains { $0.localizedCaseInsensitiveContains(needle) }
    }
}

public struct LicenseFile: Decodable, Equatable, Sendable {
    /// The file's name upstream ("COPYING.LIB").
    public var title: String
    /// Where the text is, relative to the Licenses folder.
    public var path: String
    /// Where it was taken from: a URL naming the commit, or a path in FineWine's sources.
    public var origin: String

    public init(title: String, path: String, origin: String) {
        self.title = title
        self.path = path
        self.origin = origin
    }

    /// `origin` when it is a web address.
    public var originURL: URL? {
        var first = origin.split(separator: " ").first.map(String.init) ?? origin
        if first.hasSuffix(":") { first.removeLast() }
        guard let url = URL(string: first), url.scheme == "https" else { return nil }
        return url
    }
}
