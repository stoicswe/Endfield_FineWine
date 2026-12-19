import XCTest
@testable import FineWineCore

/// How the sidebar groups prefixes: Steam and Other between them hold every prefix, and each
/// tag has a group of its own.
final class SidebarGroupsTests: XCTestCase {
    private func prefix(_ name: String, steam: String? = nil, tags: [UUID] = []) -> Prefix {
        var metadata = PrefixMetadata(name: name, tagIDs: tags)
        metadata.steamAppID = steam
        return Prefix(metadata: metadata, directory: URL(fileURLWithPath: "/tmp/\(name)"))
    }

    private func ids(_ group: SidebarGroup?) -> [String] { group?.prefixes.map(\.name) ?? [] }

    func testSteamAndOtherPartition() {
        let all = [prefix("A"), prefix("B", steam: ""), prefix("C", steam: "123")]
        let groups = SidebarGrouping.groups(prefixes: all, tags: [])
        XCTAssertEqual(groups.map(\.id), [.steam, .other])
        XCTAssertEqual(ids(groups[0]), ["C"])
        XCTAssertEqual(ids(groups[1]), ["A", "B"], "an empty app id counts as not Steam")
        XCTAssertFalse(all[1].isSteamPrefix)
        XCTAssertTrue(all[2].isSteamPrefix)
    }

    func testTaggedPrefixAppearsInTagGroupsToo() {
        let red = PrefixTag(name: "Red", color: .red), blue = PrefixTag(name: "Blue", color: .blue)
        let unknown = UUID()
        let all = [prefix("A", tags: [blue.id, red.id]), prefix("B", steam: "1", tags: [red.id, unknown]), prefix("C", tags: [unknown])]
        let groups = SidebarGrouping.groups(prefixes: all, tags: [blue, red])
        XCTAssertEqual(groups.map(\.id), [.steam, .other, .tag(blue.id), .tag(red.id)], "tags in tag order, no group for unknown ids")
        XCTAssertEqual(ids(groups[0]), ["B"])
        XCTAssertEqual(ids(groups[1]), ["A", "C"])
        XCTAssertEqual(ids(groups[2]), ["A"])
        XCTAssertEqual(ids(groups[3]), ["A", "B"], "input order kept")
        XCTAssertEqual(groups[3].tag, red)
        XCTAssertNil(groups[0].tag)
    }

    func testVisibleDropsHiddenAndEmptyBuiltIns() {
        let empty = PrefixTag(name: "Empty", color: .gray), used = PrefixTag(name: "Used", color: .mint)
        let all = SidebarGrouping.groups(prefixes: [prefix("A", tags: [used.id])], tags: [empty, used])
        XCTAssertEqual(SidebarGrouping.visible(all, hidden: []).map(\.id), [.other, .tag(empty.id), .tag(used.id)],
                       "no Steam prefixes: no Steam group; the empty tag group stays")
        XCTAssertEqual(SidebarGrouping.visible(all, hidden: [.other, .tag(empty.id)]).map(\.id), [.tag(used.id)])
    }

    func testRowForPrefixPrefersCurrentGroup() {
        let tag = PrefixTag(name: "Fav", color: .yellow)
        let tagged = prefix("A", steam: "1", tags: [tag.id])
        var groups = SidebarGrouping.visible(SidebarGrouping.groups(prefixes: [tagged], tags: [tag]), hidden: [])
        XCTAssertEqual(SidebarGrouping.row(for: tagged.id, in: groups, preferring: .tag(tag.id)),
                       SidebarRowID(group: .tag(tag.id), prefix: tagged.id))
        XCTAssertEqual(SidebarGrouping.row(for: tagged.id, in: groups, preferring: nil),
                       SidebarRowID(group: .steam, prefix: tagged.id), "first group otherwise")

        var untagged = tagged
        untagged.metadata.tagIDs = []
        groups = SidebarGrouping.visible(SidebarGrouping.groups(prefixes: [untagged], tags: [tag]), hidden: [])
        XCTAssertEqual(SidebarGrouping.row(for: tagged.id, in: groups, preferring: .tag(tag.id)),
                       SidebarRowID(group: .steam, prefix: tagged.id), "the tag was taken off: back to Steam")

        groups = SidebarGrouping.visible(SidebarGrouping.groups(prefixes: [tagged], tags: [tag]), hidden: [.steam, .tag(tag.id)])
        XCTAssertNil(SidebarGrouping.row(for: tagged.id, in: groups, preferring: .tag(tag.id)))
        XCTAssertNil(SidebarGrouping.row(for: UUID(), in: groups, preferring: nil))
    }

    func testPrefixesOnlyInHidden() {
        let tag = PrefixTag(name: "Fav", color: .red)
        let all = SidebarGrouping.groups(prefixes: [prefix("A", tags: [tag.id]), prefix("B"), prefix("S", steam: "9")], tags: [tag])
        XCTAssertEqual(SidebarGrouping.prefixesOnlyInHidden(all, hidden: []).map(\.name), [])
        XCTAssertEqual(SidebarGrouping.prefixesOnlyInHidden(all, hidden: [.other]).map(\.name), ["B"], "A is still in its tag group")
        XCTAssertEqual(SidebarGrouping.prefixesOnlyInHidden(all, hidden: [.other, .tag(tag.id), .steam]).map(\.name), ["S", "A", "B"])
    }

    func testCanHideKeepsAGroupWithPrefixes() {
        let tag = PrefixTag(name: "Empty", color: .red)
        let all = SidebarGrouping.groups(prefixes: [prefix("A"), prefix("S", steam: "1")], tags: [tag])
        XCTAssertTrue(SidebarGrouping.canHide(.other, in: all, hidden: []))
        XCTAssertFalse(SidebarGrouping.canHide(.steam, in: all, hidden: [.other]), "the last group with prefixes")
        XCTAssertTrue(SidebarGrouping.canHide(.tag(tag.id), in: all, hidden: [.other]), "an empty group can go")
        let none = SidebarGrouping.groups(prefixes: [], tags: [tag])
        XCTAssertTrue(SidebarGrouping.canHide(.tag(tag.id), in: none, hidden: []), "no prefixes: nothing to lose")
    }

    func testSidebarPreferencesRoundTrip() {
        let suite = "fw-sidebar-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        for group in [SidebarGroupID.steam, .other, .tag(id)] {
            XCTAssertEqual(SidebarGroupID(key: group.key), group)
        }
        XCTAssertEqual(SidebarGroupID.tag(id).key, "tag:" + id.uuidString)
        XCTAssertNil(SidebarGroupID(key: "tag:nope"))
        XCTAssertNil(SidebarGroupID(key: "Steam"))

        let prefs = SidebarPreferences(defaults: defaults)
        XCTAssertEqual(prefs.collapsed, [])
        XCTAssertEqual(prefs.hidden, [])
        prefs.collapsed = [.steam, .tag(id)]
        prefs.hidden = [.other]
        let again = SidebarPreferences(defaults: defaults)
        XCTAssertEqual(again.collapsed, [.steam, .tag(id)])
        XCTAssertEqual(again.hidden, [.other])
        defaults.set(["steam", "garbage", "tag:", "tag:\(id.uuidString)"], forKey: SidebarPreferences.hiddenKey)
        XCTAssertEqual(again.hidden, [.steam, .tag(id)], "unknown keys are ignored")
    }
}

extension SidebarGroupsTests {
    /// Every string the groups and tags use is translated in every language, with the
    /// same placeholders as English.
    func testGroupAndTagStringsInEveryLanguage() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FineWineCore/Resources").standardizedFileURL
        func table(_ code: String) throws -> [String: String] {
            let url = resources.appendingPathComponent("\(code).lproj/Localizable.strings")
            return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], code)
        }
        func placeholders(_ s: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: "%(lld|@|d)")
            return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) }
        }
        let english = try table("en").filter { ["sidebar.", "tags.", "tag_color."].contains(where: $0.key.hasPrefix) }
        XCTAssertGreaterThan(english.count, 50)
        for code in ["ar", "ja", "ko", "zh-Hans", "zh-Hant", "es"] {
            let other = try table(code)
            for (key, value) in english {
                let translated = try XCTUnwrap(other[key], "\(code) has no \(key)")
                XCTAssertEqual(placeholders(translated), placeholders(value), "\(code) \(key)")
            }
        }
        for color in TagColor.allCases { XCTAssertNotNil(english["tag_color.\(color.rawValue)"]) }
    }
}
