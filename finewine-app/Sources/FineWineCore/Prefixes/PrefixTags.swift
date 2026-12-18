import Foundation

/// The colours a tag can have: a fixed set of named system colours, so tags read in light and
/// dark mode and VoiceOver can say the colour's name.
public enum TagColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, mint, teal, blue, indigo, purple, pink, brown, gray

    /// The colour's name in the app's language.
    public var localizedName: String { tr("tag_color.\(rawValue)") }
}

/// A tag the user made to group prefixes their own way. Its definition (name, colour, place in
/// the order) lives in the app's preferences; prefixes only store its id (`PrefixMetadata.tagIDs`).
public struct PrefixTag: Codable, Equatable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var color: TagColor

    public init(id: UUID = UUID(), name: String, color: TagColor) {
        self.id = id
        self.name = name
        self.color = color
    }

    private enum CodingKeys: String, CodingKey { case id, name, color }

    // A colour this version doesn't know becomes grey; an entry without an id or name fails
    // (and is dropped by `PrefixTagStore`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? nil
        color = raw.flatMap(TagColor.init(rawValue:)) ?? .gray
    }
}

/// The tag definitions in the app's preferences, in the order the user gave them.
public struct PrefixTagStore {
    public static let tagsKey = "PrefixTags"
    /// Ids of deleted tags, so prefixes on drives that were unplugged at the time can be
    /// cleaned when the drive comes back (`PrefixStore.pruneDeletedTags`).
    public static let deletedKey = "PrefixTagsDeleted"
    public static let maximumNameLength = 32
    static let maximumTombstones = 500

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every tag, in order. Damaged data gives none; a damaged entry is left out.
    public var tags: [PrefixTag] {
        guard let data = defaults.data(forKey: Self.tagsKey),
              let entries = try? JSONDecoder().decode([Lenient].self, from: data) else { return [] }
        var seen = Set<UUID>()
        return entries.compactMap(\.tag).filter { seen.insert($0.id).inserted }
    }

    private struct Lenient: Decodable {
        let tag: PrefixTag?
        init(from decoder: Decoder) throws { tag = try? PrefixTag(from: decoder) }
    }

    private func store(_ tags: [PrefixTag]) {
        if let data = try? JSONEncoder().encode(tags) { defaults.set(data, forKey: Self.tagsKey) }
    }

    public func tag(id: UUID) -> PrefixTag? { tags.first { $0.id == id } }

    /// The known tags among `ids`, in tag order. Ids of unknown tags are left out.
    public func resolve(_ ids: [UUID]) -> [PrefixTag] { Self.resolve(ids, in: tags) }

    public static func resolve(_ ids: [UUID], in tags: [PrefixTag]) -> [PrefixTag] {
        let wanted = Set(ids)
        return tags.filter { wanted.contains($0.id) }
    }

    /// The ids of deleted tags.
    public var deletedIDs: Set<UUID> {
        Set((defaults.stringArray(forKey: Self.deletedKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Checks a name: trimmed, not empty, not too long, and not the name of another tag
    /// (ignoring case).
    public func validatedName(_ raw: String, except id: UUID? = nil) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FineWineError(tr("tags.err_empty")) }
        guard name.count <= Self.maximumNameLength else { throw FineWineError(tr("tags.err_too_long")) }
        if tags.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw FineWineError(tr("tags.err_taken", name))
        }
        return name
    }

    @discardableResult
    public func create(name: String, color: TagColor) throws -> PrefixTag {
        let tag = PrefixTag(name: try validatedName(name), color: color)
        store(tags + [tag])
        return tag
    }

    public func rename(_ id: UUID, to name: String) throws {
        var all = tags
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].name = try validatedName(name, except: id)
        store(all)
    }

    public func setColor(_ id: UUID, _ color: TagColor) {
        var all = tags
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].color = color
        store(all)
    }

    /// Reorders as `Array.move(fromOffsets:toOffset:)` does (what a list's `onMove` gives).
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var all = tags
        let moving = source.filter { all.indices.contains($0) }.map { all[$0] }
        guard !moving.isEmpty else { return }
        let before = source.filter { $0 < destination }.count
        for index in source.sorted(by: >) where all.indices.contains(index) { all.remove(at: index) }
        let target = min(max(destination - before, 0), all.count)
        all.insert(contentsOf: moving, at: target)
        store(all)
    }

    public func moveUp(_ id: UUID) {
        var all = tags
        guard let index = all.firstIndex(where: { $0.id == id }), index > 0 else { return }
        all.swapAt(index, index - 1)
        store(all)
    }

    public func moveDown(_ id: UUID) {
        var all = tags
        guard let index = all.firstIndex(where: { $0.id == id }), index < all.count - 1 else { return }
        all.swapAt(index, index + 1)
        store(all)
    }

    /// Removes the definition, remembers the id so prefixes elsewhere can be cleaned later,
    /// and forgets the tag's group in the sidebar preferences. Taking the id out of the
    /// prefixes here is `PrefixStore.removeTag`.
    public func delete(_ id: UUID) {
        store(tags.filter { $0.id != id })
        var deleted = (defaults.stringArray(forKey: Self.deletedKey) ?? []).filter { $0 != id.uuidString }
        deleted.append(id.uuidString)
        if deleted.count > Self.maximumTombstones { deleted.removeFirst(deleted.count - Self.maximumTombstones) }
        defaults.set(deleted, forKey: Self.deletedKey)
        SidebarPreferences(defaults: defaults).forget(.tag(id))
    }

    /// The first colour no tag uses yet, in palette order (the palette starts over when all are used).
    public func nextColor() -> TagColor {
        let used = Set(tags.map(\.color))
        return TagColor.allCases.first { !used.contains($0) } ?? TagColor.allCases[tags.count % TagColor.allCases.count]
    }
}

// MARK: Tags on prefixes

public extension Prefix {
    /// Made by the Steam tool for a game in the Steam library. An empty app id counts as not
    /// Steam, as `LaunchPlan` treats it.
    var isSteamPrefix: Bool { !(metadata.steamAppID ?? "").isEmpty }
}

extension Array where Element == UUID {
    /// The ids without repeats, first one kept.
    func withoutRepeats() -> [UUID] {
        var seen = Set<UUID>()
        return filter { seen.insert($0).inserted }
    }
}

public extension PrefixStore {
    /// Sets the prefix's tags. The metadata is read again from its folder first, so a stale
    /// `prefix` value never writes over newer settings.
    func setTagIDs(_ ids: [UUID], for prefix: Prefix) throws -> Prefix {
        var current = load(directory: prefix.directory) ?? prefix
        current.place = prefix.place
        current.metadata.tagIDs = ids.withoutRepeats()
        try save(current)
        return current
    }

    /// Takes a deleted tag off every prefix here (this Mac, the drives plugged in and the
    /// custom folders). Returns the prefixes changed; one that can't be saved is skipped.
    @discardableResult
    func removeTag(_ id: UUID, except skipped: Set<UUID> = []) -> [Prefix] {
        removeTags([id], from: list(), except: skipped)
    }

    /// Takes the deleted tags (`PrefixTagStore.deletedIDs`) off the prefixes given, or all of
    /// them here. Ids this Mac never deleted are kept: they may be another Mac's tags.
    @discardableResult
    func pruneDeletedTags(_ deleted: Set<UUID>, in prefixes: [Prefix]? = nil, except skipped: Set<UUID> = []) -> [Prefix] {
        guard !deleted.isEmpty else { return [] }
        return removeTags(deleted, from: prefixes ?? list(), except: skipped)
    }

    private func removeTags(_ ids: Set<UUID>, from prefixes: [Prefix], except skipped: Set<UUID>) -> [Prefix] {
        prefixes.compactMap { prefix in
            guard !skipped.contains(prefix.id), prefix.metadata.tagIDs.contains(where: { ids.contains($0) }) else { return nil }
            var current = load(directory: prefix.directory) ?? prefix
            current.place = prefix.place
            guard current.metadata.tagIDs.contains(where: { ids.contains($0) }) else { return current }
            current.metadata.tagIDs.removeAll(where: { ids.contains($0) })
            do { try save(current) } catch { return nil }
            return current
        }
    }
}
