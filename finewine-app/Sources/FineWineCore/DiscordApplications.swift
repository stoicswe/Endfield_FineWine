import Foundation

/// A game or app known to Discord's Rich Presence catalog, fetched from Discord's public
/// detectable-applications list (`DiscordApplicationCatalog`).
public struct DiscordApplication: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var aliases: [String]
    /// Lowercased Windows executable file names (without folders) for matching a running game.
    public var executables: [String]
    /// Steam app ids linked to this Discord application, when Discord lists any.
    public var steamAppIDs: [String]

    public init(id: String, name: String, aliases: [String] = [], executables: [String] = [], steamAppIDs: [String] = []) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.executables = executables
        self.steamAppIDs = steamAppIDs
    }
}

/// Fetches, caches, searches, and matches Discord's detectable applications list so users can
/// pick a game's Application ID in Settings or let FineWine match the game currently playing.
public enum DiscordApplicationCatalog {
    public static let detectableURL = URL(string: "https://discord.com/api/v10/applications/detectable")!
    public static let cacheLifetime: TimeInterval = 7 * 24 * 60 * 60

    private struct RawApplication: Decodable {
        var id: String?
        var name: String?
        var aliases: [String]?
        var executables: [RawExecutable]?
        var third_party_skus: [RawSKU]?
    }

    private struct RawExecutable: Decodable {
        var name: String?
        var os: String?
        var is_launcher: Bool?
    }

    private struct RawSKU: Decodable {
        var distributor: String?
        var id: String?
    }

    private struct CacheEnvelope: Codable {
        var fetchedAt: Date
        var applications: [DiscordApplication]
    }

    /// Parses the JSON array returned by Discord's `/applications/detectable` endpoint into a
    /// compact, sorted list of `DiscordApplication` entries.
    public static func decodeDetectableJSON(_ data: Data) throws -> [DiscordApplication] {
        let raw = try JSONDecoder().decode([RawApplication].self, from: data)
        var seen = Set<String>()
        var result: [DiscordApplication] = []
        result.reserveCapacity(raw.count)

        for item in raw {
            guard let id = item.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                  let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  seen.insert(id).inserted else { continue }

            let aliases = (item.aliases ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var exeSet = Set<String>()
            var executables: [String] = []
            for exe in item.executables ?? [] {
                guard (exe.os ?? "").lowercased() == "win32", exe.is_launcher != true,
                      let rawName = exe.name, !rawName.isEmpty else { continue }
                let base = executableBasename(rawName)
                if !base.isEmpty, exeSet.insert(base).inserted {
                    executables.append(base)
                }
            }

            var skuSet = Set<String>()
            var steamAppIDs: [String] = []
            for sku in item.third_party_skus ?? [] {
                guard (sku.distributor ?? "").lowercased() == "steam",
                      let skuID = sku.id?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !skuID.isEmpty, skuSet.insert(skuID).inserted else { continue }
                steamAppIDs.append(skuID)
            }

            result.append(DiscordApplication(
                id: id,
                name: name,
                aliases: aliases,
                executables: executables,
                steamAppIDs: steamAppIDs
            ))
        }

        result.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return result
    }

    /// Downloads Discord's detectable applications list.
    public static func fetch(session: URLSession = .shared) async throws -> [DiscordApplication] {
        var request = URLRequest(url: detectableURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("FineWine", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw FineWineError("Discord returned HTTP \(http.statusCode).")
        }
        return try decodeDetectableJSON(data)
    }

    /// Reads the cached application list from disk, or returns nil if missing or unreadable.
    public static func loadCache(from url: URL) -> (fetchedAt: Date, applications: [DiscordApplication])? {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(CacheEnvelope.self, from: data) else { return nil }
        return (envelope.fetchedAt, envelope.applications)
    }

    /// Writes the application list to disk so future launches do not need to re-download it.
    public static func saveCache(_ applications: [DiscordApplication], fetchedAt: Date = Date(), to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(CacheEnvelope(fetchedAt: fetchedAt, applications: applications))
        try data.write(to: url, options: .atomic)
    }

    /// Searches `applications` by name, alias, or numeric id, ranking closer matches first.
    public static func search(_ applications: [DiscordApplication], query: String, limit: Int = 100) -> [DiscordApplication] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return Array(applications.prefix(limit)) }

        let foldedNeedle = folded(needle)
        var exact: [DiscordApplication] = []
        var prefix: [DiscordApplication] = []
        var contains: [DiscordApplication] = []

        for app in applications {
            if app.id == needle || (!foldedNeedle.isEmpty && (folded(app.name) == foldedNeedle || app.aliases.contains { folded($0) == foldedNeedle })) {
                exact.append(app)
            } else if app.name.localizedCaseInsensitiveHasPrefix(needle)
                        || app.aliases.contains(where: { $0.localizedCaseInsensitiveHasPrefix(needle) })
                        || app.id.hasPrefix(needle) {
                prefix.append(app)
            } else if app.name.localizedCaseInsensitiveContains(needle)
                        || app.aliases.contains(where: { $0.localizedCaseInsensitiveContains(needle) })
                        || app.id.contains(needle) {
                contains.append(app)
            }
        }

        return Array((exact + prefix + contains).prefix(limit))
    }

    /// Finds the best matching Discord application for a currently playing game, using its Steam
    /// app id, its display name/aliases, or its running Windows executable file names.
    public static func match(in applications: [DiscordApplication], game: String,
                             executableNames: [String] = [], steamAppID: String? = nil) -> DiscordApplication? {
        if let steamID = steamAppID?.trimmingCharacters(in: .whitespacesAndNewlines), !steamID.isEmpty,
           let bySteam = applications.first(where: { $0.steamAppIDs.contains(steamID) }) {
            return bySteam
        }

        let foldedGame = folded(game)
        if !foldedGame.isEmpty {
            if let byName = applications.first(where: { folded($0.name) == foldedGame }) {
                return byName
            }
            if let byAlias = applications.first(where: { $0.aliases.contains { folded($0) == foldedGame } }) {
                return byAlias
            }
        }

        let normalizedExes = executableNames
            .map(executableBasename)
            .filter { !$0.isEmpty && !genericExecutables.contains($0) }
        for exe in normalizedExes {
            if let byExe = applications.first(where: { $0.executables.contains(exe) }) {
                return byExe
            }
        }

        return nil
    }

    public static func application(id: String, in applications: [DiscordApplication]) -> DiscordApplication? {
        guard !id.isEmpty else { return nil }
        return applications.first { $0.id == id }
    }

    static func executableBasename(_ path: String) -> String {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        return (normalized.split(separator: "/").last.map(String.init) ?? normalized)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static let genericExecutables: Set<String> = [
        "game.exe", "launcher.exe", "client.exe", "start.exe", "main.exe", "app.exe", "play.exe", "bootstrap.exe"
    ]

    private static func folded(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

private extension String {
    func localizedCaseInsensitiveHasPrefix(_ prefix: String) -> Bool {
        guard let range = self.range(of: prefix, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) else {
            return false
        }
        return !range.isEmpty
    }
}
