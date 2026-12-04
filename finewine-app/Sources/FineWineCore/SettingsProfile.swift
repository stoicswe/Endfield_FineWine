import Foundation

/// A set of prefix settings the user saved under a name, to make new prefixes from or to switch
/// a prefix to. Nothing game-specific lives here: what a game needs is applied by itself
/// (`GameFixes`), whatever profile its prefix uses.
public struct SettingsProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var settings: PrefixSettings

    public init(id: String = UUID().uuidString, name: String, settings: PrefixSettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }

    /// Profiles written by older versions of FineWine had more fields (a summary, programs and
    /// launch arguments, installer hints); their name and settings are what is kept.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        settings = try c.decodeIfPresent(PrefixSettings.self, forKey: .settings) ?? PrefixSettings()
    }
}

/// The user's profiles: one JSON file each in the Profiles folder.
public struct ProfileStore {
    public let paths: FineWinePaths
    public init(paths: FineWinePaths) { self.paths = paths }

    private var folder: URL { paths.profiles }

    /// Every profile that reads, by name. A file that does not read is left alone.
    public func list() -> [SettingsProfile] {
        files().map(\.profile)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func profile(id: String?) -> SettingsProfile? {
        guard let id else { return nil }
        return files().first { $0.profile.id == id }?.profile
    }

    /// Stores a new profile, or replaces the one with the same id (in the file it was read from).
    @discardableResult
    public func save(_ profile: SettingsProfile) throws -> SettingsProfile {
        let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FineWineError(tr("profile.err_empty_name")) }
        guard !list().contains(where: { $0.id != profile.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw FineWineError(tr("profile.err_name_taken", name))
        }
        var profile = profile
        profile.name = name
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = files().first { $0.profile.id == profile.id }?.url
            ?? folder.appendingPathComponent("\(profile.id).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profile).write(to: url, options: .atomic)
        return profile
    }

    /// Removes the profile's file. Prefixes made from it keep their settings.
    public func delete(id: String) throws {
        for file in files() where file.profile.id == id {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    // MARK: Sharing

    /// The extension of a shared profile file.
    public static let fileExtension = "finewine"
    /// The uniform type of a shared profile file (declared in the app's Info.plist).
    public static let typeIdentifier = "io.github.stoicswe.finewine.profile"

    /// What a `.finewine` file holds: a marker, a format version, and the profile.
    struct SharedFile: Codable {
        static let kind = "finewine-profile"
        static let currentVersion = 1
        var kind: String
        var version: Int
        var profile: SettingsProfile
    }

    /// The `.finewine` file for a profile, to give to someone else.
    public static func exportData(_ profile: SettingsProfile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(SharedFile(kind: SharedFile.kind, version: SharedFile.currentVersion, profile: profile))
    }

    /// Writes the profile as a `.finewine` file at `url`.
    public func export(_ profile: SettingsProfile, to url: URL) throws {
        try Self.exportData(profile).write(to: url, options: .atomic)
    }

    /// Adds the profile in a `.finewine` file. It gets an id of its own, so importing the same
    /// file twice makes two profiles, and a name of its own if one is taken ("Name 2").
    @discardableResult
    public func importProfile(from url: URL) throws -> SettingsProfile {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw FineWineError(tr("profile.err_import_unreadable", url.lastPathComponent))
        }
        guard let file = try? JSONDecoder().decode(SharedFile.self, from: data), file.kind == SharedFile.kind else {
            throw FineWineError(tr("profile.err_import_not_profile", url.lastPathComponent))
        }
        guard file.version <= SharedFile.currentVersion else {
            throw FineWineError(tr("profile.err_import_newer", url.lastPathComponent))
        }
        var profile = file.profile
        profile.id = UUID().uuidString
        let base = profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? url.deletingPathExtension().lastPathComponent : profile.name
        profile.name = availableName(base)
        return try save(profile)
    }

    /// `name`, or "name 2", "name 3", … if a profile has it already.
    public func availableName(_ name: String) -> String {
        let taken = Set(list().map { $0.name.lowercased() })
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard taken.contains(name.lowercased()) else { return name }
        var number = 2
        while taken.contains("\(name) \(number)".lowercased()) { number += 1 }
        return "\(name) \(number)"
    }

    private func files() -> [(url: URL, profile: SettingsProfile)] {
        let urls = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return urls.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let profile = try? JSONDecoder().decode(SettingsProfile.self, from: data) else { return nil }
            return (url, profile)
        }
    }
}
