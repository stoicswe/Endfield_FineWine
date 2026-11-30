import Foundation

/// A group in the manager window's sidebar: the built-in Steam and Other groups, which
/// between them hold every prefix, and one group per tag.
public enum SidebarGroupID: Hashable, Sendable, Codable {
    case steam, other, tag(UUID)

    /// How the group is written in the preferences: "steam", "other" or "tag:<UUID>".
    public var key: String {
        switch self {
        case .steam: return "steam"
        case .other: return "other"
        case .tag(let id): return "tag:" + id.uuidString
        }
    }

    public init?(key: String) {
        switch key {
        case "steam": self = .steam
        case "other": self = .other
        default:
            guard key.hasPrefix("tag:"), let id = UUID(uuidString: String(key.dropFirst(4))) else { return nil }
            self = .tag(id)
        }
    }

    public var isBuiltIn: Bool {
        if case .tag = self { return false }
        return true
    }
}

public struct SidebarGroup: Identifiable, Equatable, Sendable {
    public var id: SidebarGroupID
    /// The tag of a tag group; nil for the built-in groups.
    public var tag: PrefixTag?
    /// In the order given (the store sorts by name).
    public var prefixes: [Prefix]

    public init(id: SidebarGroupID, tag: PrefixTag? = nil, prefixes: [Prefix]) {
        self.id = id
        self.tag = tag
        self.prefixes = prefixes
    }
}

/// A row of the sidebar. A prefix can be in more than one group, so a row is the pair.
public struct SidebarRowID: Hashable, Sendable {
    public var group: SidebarGroupID
    public var prefix: UUID

    public init(group: SidebarGroupID, prefix: UUID) {
        self.group = group
        self.prefix = prefix
    }
}

public enum SidebarGrouping {
    /// All groups in display order: Steam, Other, then each tag in tag order. A prefix is in
    /// Steam or Other, and also in the group of each of its tags that is known.
    public static func groups(prefixes: [Prefix], tags: [PrefixTag]) -> [SidebarGroup] {
        var out = [
            SidebarGroup(id: .steam, prefixes: prefixes.filter(\.isSteamPrefix)),
            SidebarGroup(id: .other, prefixes: prefixes.filter { !$0.isSteamPrefix }),
        ]
        for tag in tags {
            out.append(SidebarGroup(id: .tag(tag.id), tag: tag,
                                    prefixes: prefixes.filter { $0.metadata.tagIDs.contains(tag.id) }))
        }
        return out
    }

    /// What the sidebar draws: hidden groups left out, and built-in groups with no prefixes.
    /// Tag groups stay when empty (they show a line saying so).
    public static func visible(_ all: [SidebarGroup], hidden: Set<SidebarGroupID>) -> [SidebarGroup] {
        all.filter { !hidden.contains($0.id) && !($0.id.isBuiltIn && $0.prefixes.isEmpty) }
    }

    /// The row to highlight for a prefix: in the preferred group while that group holds it,
    /// else in the first visible group that does, else nil (it is only in hidden groups).
    public static func row(for prefix: UUID, in visible: [SidebarGroup], preferring: SidebarGroupID?) -> SidebarRowID? {
        if let preferring, let group = visible.first(where: { $0.id == preferring }),
           group.prefixes.contains(where: { $0.id == prefix }) {
            return SidebarRowID(group: preferring, prefix: prefix)
        }
        guard let group = visible.first(where: { $0.prefixes.contains { $0.id == prefix } }) else { return nil }
        return SidebarRowID(group: group.id, prefix: prefix)
    }

    /// Prefixes that are in no visible group, for the sidebar to say where they went.
    public static func prefixesOnlyInHidden(_ all: [SidebarGroup], hidden: Set<SidebarGroupID>) -> [Prefix] {
        let shown = Set(visible(all, hidden: hidden).flatMap { $0.prefixes.map(\.id) })
        var seen = Set<UUID>()
        return all.flatMap(\.prefixes).filter { !shown.contains($0.id) && seen.insert($0.id).inserted }
    }

    /// Whether hiding the group still leaves a group with prefixes in it to show. With no
    /// prefixes anywhere there is nothing to lose, so any group can be hidden.
    public static func canHide(_ id: SidebarGroupID, in all: [SidebarGroup], hidden: Set<SidebarGroupID>) -> Bool {
        guard all.contains(where: { !$0.prefixes.isEmpty }) else { return true }
        return visible(all, hidden: hidden.union([id])).contains { !$0.prefixes.isEmpty }
    }
}

/// Which sidebar groups are collapsed and which are hidden, in the app's preferences. Hidden
/// groups are stored (not visible ones), so a new tag's group shows by default.
public struct SidebarPreferences {
    public static let collapsedKey = "SidebarCollapsedGroups"
    public static let hiddenKey = "SidebarHiddenGroups"

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var collapsed: Set<SidebarGroupID> {
        get { read(Self.collapsedKey) }
        nonmutating set { write(newValue, Self.collapsedKey) }
    }

    public var hidden: Set<SidebarGroupID> {
        get { read(Self.hiddenKey) }
        nonmutating set { write(newValue, Self.hiddenKey) }
    }

    /// Takes a group out of both sets (its tag was deleted).
    public func forget(_ id: SidebarGroupID) {
        collapsed.remove(id)
        hidden.remove(id)
    }

    private func read(_ key: String) -> Set<SidebarGroupID> {
        Set((defaults.stringArray(forKey: key) ?? []).compactMap(SidebarGroupID.init(key:)))
    }

    private func write(_ ids: Set<SidebarGroupID>, _ key: String) {
        defaults.set(ids.map(\.key).sorted(), forKey: key)
    }
}
