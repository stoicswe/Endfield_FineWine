import SwiftUI
import AppKit
import FineWineCore

/// Tags and the sidebar's groups: Steam and Other, one group per tag, which are collapsed and
/// which hidden. Tag definitions live in the app's preferences; a prefix stores the ids of its
/// tags in its own metadata, so they travel with it.
extension AppModel {
    // MARK: Groups

    /// Every group, built-in and tag, over the prefixes the sidebar lists.
    var sidebarGroups: [SidebarGroup] { SidebarGrouping.groups(prefixes: listedPrefixes, tags: tags) }

    /// The groups the sidebar draws.
    var visibleSidebarGroups: [SidebarGroup] { SidebarGrouping.visible(sidebarGroups, hidden: hiddenGroups) }

    var collapsedGroups: Set<SidebarGroupID> {
        get { sidebarPreferences.collapsed }
        set {
            objectWillChange.send()
            sidebarPreferences.collapsed = newValue
        }
    }

    var hiddenGroups: Set<SidebarGroupID> {
        get { sidebarPreferences.hidden }
        set {
            objectWillChange.send()
            sidebarPreferences.hidden = newValue
        }
    }

    func groupTitle(_ id: SidebarGroupID) -> String {
        switch id {
        case .steam: return tr("sidebar.group_steam")
        case .other: return tr("sidebar.group_other")
        case .tag(let tagID): return tags.first { $0.id == tagID }?.name ?? ""
        }
    }

    /// Whether the group can be hidden without leaving nothing to show.
    func canHideGroup(_ id: SidebarGroupID) -> Bool {
        SidebarGrouping.canHide(id, in: sidebarGroups, hidden: hiddenGroups)
    }

    func setGroup(_ id: SidebarGroupID, visible: Bool) {
        if visible {
            hiddenGroups.remove(id)
        } else if canHideGroup(id) {
            hiddenGroups.insert(id)
        }
    }

    func showAllGroups() { hiddenGroups = [] }
    func expandAllGroups() { collapsedGroups = [] }
    func collapseAllGroups() { collapsedGroups = Set(sidebarGroups.map(\.id)) }

    // MARK: Tag definitions

    func tags(for prefix: Prefix) -> [PrefixTag] { PrefixTagStore.resolve(prefix.metadata.tagIDs, in: tags) }

    /// How many prefixes here have the tag.
    func usage(of tagID: UUID) -> Int { prefixes.filter { $0.metadata.tagIDs.contains(tagID) }.count }

    func usageText(_ count: Int) -> String {
        count == 1 ? tr("tags.used_by_single") : tr("tags.used_by", count)
    }

    private func refreshTags() { tags = tagStore.tags }

    /// Makes a tag, and puts it on `prefix` when one is given. Nil (after saying why) when the
    /// name can't be used.
    @discardableResult
    func createTag(_ name: String, color: TagColor? = nil, assignTo prefix: Prefix? = nil) -> PrefixTag? {
        do {
            let tag = try tagStore.create(name: name, color: color ?? tagStore.nextColor())
            refreshTags()
            if let prefix {
                let current = self.prefix(prefix.id) ?? prefix
                setTags(current.metadata.tagIDs + [tag.id], for: current)
            }
            return tag
        } catch {
            show(error, title: tr("tags.new_title"))
            return nil
        }
    }

    /// Renames a tag. False (after saying why) when the name can't be used.
    @discardableResult
    func renameTag(_ id: UUID, to name: String) -> Bool {
        do {
            try tagStore.rename(id, to: name)
            refreshTags()
            return true
        } catch {
            show(error, title: tr("tags.rename"))
            return false
        }
    }

    func setTagColor(_ id: UUID, _ color: TagColor) {
        tagStore.setColor(id, color)
        refreshTags()
    }

    func moveTags(fromOffsets source: IndexSet, toOffset destination: Int) {
        tagStore.move(fromOffsets: source, toOffset: destination)
        refreshTags()
    }

    func moveTagUp(_ id: UUID) { tagStore.moveUp(id); refreshTags() }
    func moveTagDown(_ id: UUID) { tagStore.moveDown(id); refreshTags() }

    /// Asks for a name, then makes the tag (and puts it on `prefix` when one is given).
    func askForNewTag(assignTo prefix: Prefix? = nil) {
        guard let name = Panels.askForName(title: tr("tags.new_title"), current: "", action: tr("tags.add"),
                                           placeholder: tr("tags.new_placeholder")) else { return }
        createTag(name, assignTo: prefix)
    }

    /// Asks for a new name for the tag.
    func askToRenameTag(_ tag: PrefixTag) {
        guard let name = Panels.askForName(title: tr("tags.rename"), current: tag.name) else { return }
        renameTag(tag.id, to: name)
    }

    /// Deletes a tag, asking first when prefixes have it.
    func confirmAndDeleteTag(_ tag: PrefixTag) {
        let count = usage(of: tag.id)
        if count > 0 {
            let message = count == 1 ? tr("tags.delete_msg_single") : tr("tags.delete_msg", count)
            guard Panels.confirm(title: tr("tags.delete_title", tag.name), message: message,
                                 action: tr("tags.delete_action")) else { return }
        }
        deleteTag(tag.id)
    }

    /// Removes the definition and takes the tag off the prefixes listed here. Prefixes on
    /// drives that are not plugged in, and ones busy now, are cleaned by a later `reload`.
    /// Done on the main actor (a few small JSON rewrites) so it can't race `setTags`.
    func deleteTag(_ id: UUID) {
        tagStore.delete(id)
        refreshTags()
        objectWillChange.send()
        for prefix in service.prefixes.pruneDeletedTags([id], in: prefixes, except: Set(busy.keys)) {
            replace(prefix)
        }
    }

    /// Takes deleted tags off the prefixes just listed (they may be on a drive that was
    /// unplugged when the tag was deleted). Prefixes busy now are left for the next time.
    func pruneDeletedTags() {
        let deleted = tagStore.deletedIDs
        guard !deleted.isEmpty, prefixes.contains(where: { $0.metadata.tagIDs.contains(where: { deleted.contains($0) }) }) else { return }
        for prefix in service.prefixes.pruneDeletedTags(deleted, in: prefixes, except: Set(busy.keys)) {
            if let index = prefixes.firstIndex(where: { $0.id == prefix.id }) { prefixes[index] = prefix }
        }
    }

    // MARK: Tags on a prefix

    /// Sets the prefix's tags. Refused while the prefix is busy: a move, snapshot or settings
    /// change under way holds an older copy of the prefix that would be saved over this.
    func setTags(_ ids: [UUID], for prefix: Prefix) {
        guard busy[prefix.id] == nil else { return }
        do {
            replace(try service.prefixes.setTagIDs(ids, for: prefix))
        } catch {
            show(error, title: tr("tags.err_save", prefix.name))
        }
    }

    /// On when the prefix has the tag; switching it adds or removes that one tag and keeps the
    /// order of the others.
    func tagBinding(_ tagID: UUID, for prefixID: UUID) -> Binding<Bool> {
        Binding(get: { [weak self] in
            self?.prefix(prefixID)?.metadata.tagIDs.contains(tagID) ?? false
        }, set: { [weak self] on in
            guard let self, let prefix = self.prefix(prefixID) else { return }
            var ids = prefix.metadata.tagIDs.filter { $0 != tagID }
            if on { ids.append(tagID) }
            self.setTags(ids, for: prefix)
        })
    }
}
