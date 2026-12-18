# 40 — Sidebar groups and tags

Tags for prefixes, and a manager-window sidebar grouped into Steam, Other and one group per
tag, each collapsible and hideable.

> [!NOTE]
> **Status (2026-12-10):** committed in `5166803` (2026-12-01). **Partly superseded by
> [doc 57](57-main-window-redesign.md) (2026-12-07):** the sidebar no longer draws groups as
> sections, rows no longer show tag badges, and the groups button became the **Filters** button
> (it keeps the same stored `SidebarHiddenGroups` choices). Tags, the tag manager, the storage
> described below and the `SidebarGroups` model are still in use; the collapsed-group state is
> still stored but nothing in the redesigned sidebar collapses groups. The description below is
> the 2026-11-30 design.

**Original status (2026-11-30): built in `finewine-app`, with unit tests (`PrefixTagsTests`,
`SidebarGroupsTests`). The sidebar was looked at in a debug build against a temporary
`FINEWINE_HOME` (grouping, badges, a collapsed group, hidden groups, the "all hidden" notice,
Arabic). Not yet tried by hand: clicking (collapse/expand, the groups menu, the Tags menus, the
tag manager sheet), keyboard moves, VoiceOver, and the packaged app.**

## What the user sees

- The manager window's sidebar has groups: **Steam**, **Other**, then one group per tag in tag
  order, then "On Drives Not Connected" (unchanged, not grouped).
- Steam and Other between them hold every listed prefix. A prefix is a Steam prefix when
  `metadata.steamAppID` is set and not empty (`Prefix.isSteamPrefix`, the same rule as
  `LaunchPlan`). A prefix with tags also shows in each tag's group, so it can be listed more
  than once; every copy of the row is the same and selects the same prefix.
- Every group can be collapsed (the native sidebar disclosure). Collapsed groups are
  remembered.
- The groups button at the bottom of the sidebar (`line.3.horizontal.decrease.circle`) shows
  or hides each group, shows all, expands or collapses all, and makes or manages tags. A group
  can't be hidden when it would leave no group with prefixes in it. Hidden groups are
  remembered. When every prefix is in hidden groups anyway, the sidebar says so and offers
  "Show All Groups".
- Built-in groups with no prefixes are not drawn. An empty tag group is drawn with a line
  saying how to add the tag.
- The Steam card's "Hide Steam prefixes" stays as it was: a filter for the sidebar and the
  menu bar. With it on, the Steam group is empty (not drawn) and its item in the groups menu
  is disabled. Hiding the Steam group only affects the sidebar.
- Tags are made, renamed, recoloured, reordered and deleted in the tag manager (a sheet: from
  the groups button, a group header's menu, or a prefix's Tags menu). Colours come from a fixed
  set of twelve named system colours. Names are 1-32 characters, unique ignoring case.
- A prefix's tags are set from its context menu (Tags ▸) and from the tag button in its
  header. They show as badges in the sidebar row (shortened to "+N" or colour dots when the
  column is narrow) and as pills in the header.
- Deleting a tag used by prefixes asks first, then takes it off them.

## Where things are stored

| What | Where |
|---|---|
| Tag definitions (id, name, colour; order = array order) | app preferences, `PrefixTags` (JSON data) |
| Ids of deleted tags (newest 500) | app preferences, `PrefixTagsDeleted` |
| Collapsed groups | app preferences, `SidebarCollapsedGroups` (`steam`, `other`, `tag:<UUID>`) |
| Hidden groups | app preferences, `SidebarHiddenGroups` (hidden is stored, so a new tag shows) |
| A prefix's tags | its `finewine.json`, `tagIDs` (array of tag ids) |

Because the ids are in `finewine.json`, a prefix keeps its tags when it is moved to or from a
drive, duplicated, snapshotted and restored as a new prefix. Restoring a snapshot over a
prefix keeps the prefix's current tags (like its name): tags organise prefixes, they are not
part of what a snapshot puts back.

Ids of tags this Mac doesn't know are kept in `finewine.json` but not shown: the prefix may be
on a drive that another Mac with other tags also uses.

## Deleting a tag

1. The definition goes, its id is added to `PrefixTagsDeleted`, and its group is taken out of
   the collapsed and hidden sets.
2. The id is taken off every prefix here (this Mac, drives plugged in, custom folders), except
   prefixes busy with a move, snapshot or settings change.
3. Prefixes that were not reachable then (drive unplugged) or were busy are cleaned the next
   time the prefix list is loaded (`AppModel.reload` → `PrefixStore.pruneDeletedTags`). Only
   ids this Mac deleted are removed.

## Compatibility

- A `finewine.json` without `tagIDs` loads with no tags. A damaged `tagIDs` value also gives no
  tags rather than hiding the prefix. The keys that were required before (`id`, `name`,
  `createdAt`, `settings`, `programs`) are still required.
- **An older FineWine ignores `tagIDs`, and if it saves that prefix (a settings change, a new
  program) the tags are dropped.** Nothing else is lost.

## Code

- `FineWineCore/Prefixes/PrefixTags.swift`: `TagColor`, `PrefixTag`, `PrefixTagStore`,
  `Prefix.isSteamPrefix`, and `PrefixStore.setTagIDs` / `removeTag` / `pruneDeletedTags`
  (each reads `finewine.json` again before writing, so a stale value can't save over newer
  settings).
- `FineWineCore/Prefixes/SidebarGroups.swift`: `SidebarGroupID`, `SidebarGrouping` (grouping, what is
  visible, which row to highlight, what can be hidden), `SidebarPreferences`.
- `FineWine/App/AppModel+Tags.swift`: the model side. Setting tags is refused while the prefix is
  busy.
- `FineWine/MainWindow/TagViews.swift`: the sidebar row and badge line, group header, groups menu, Tags
  menu items, tag manager.
- `FineWine/MainWindow/MainWindow.swift`: the sidebar. Its `List` selects `SidebarRowID` (group + prefix),
  not the prefix id, because a prefix can be in two rows; `model.selection` stays the prefix
  shown. When groups change, the highlight stays in the group the user was in if that group
  still has the prefix, else moves to the prefix's first visible group; collapsed groups are
  not opened.

## Known gaps

- Duplicating a Steam prefix gives two prefixes with the same Steam app id (existing
  behaviour); `steamPrefix(appID:)` then picks the first by name.
- The menu bar's prefix list stays flat.
- The section disclosure chevron appears at the trailing edge of a header on hover, next to
  the group's count; whether the two crowd each other was not checked by hand.
