# 49 — Games' Documents kept in the prefix, and the Game Files tab

**Built 2026-12-05. App tests pass and the app builds; the tab, the editor and the copy sheet
have not been tried by hand in the app.** Pieces:

| Piece | Where |
|---|---|
| New prefixes keep Documents inside them | `PrefixService.keepingDocuments` (called from `createPrefix`) |
| Listing games' files, backups and writes, copying from the Mac's Documents | `finewine-app/Sources/FineWineCore/GameFiles.swift` |
| Reading settings files as values and changing them in place | `finewine-app/Sources/FineWineCore/ConfigFile.swift` |
| Game Files tab, copy sheet | `finewine-app/Sources/FineWine/GameFilesViews.swift` |
| Editor sheet | `finewine-app/Sources/FineWine/ConfigEditorSheet.swift` |
| Tests | `finewine-app/Tests/FineWineCoreTests/GameFilesTests.swift` |

## Where Documents lives

Wine links `drive_c/users/<user>/Documents` to the Mac's `~/Documents`, so games such as The
Division put `My Games/<Game>` among the user's own files, behind macOS privacy (see
[47](47-mac-folder-privacy.md)). The cleanest place for a prefix's own Documents is the one Wine
already uses: a real folder at `drive_c/users/<user>/Documents`. Wine only links a user folder
that does not exist, so it stays; it is part of the prefix, so snapshots, copies, moves and
deletion take it along with nothing extra to track; and the setting for it existed already
(`PrefixSettings.foldersKeptInPrefix`, the "Windows folders" card).

- **New prefixes** made in FineWine (also the Steam tool's) get `.documents` in
  `foldersKeptInPrefix`; after `wineboot --init` the link is replaced by an empty folder
  (`keepDesktopInPrefix`, then `applySettings`). A prefix made from a profile takes the
  profile's setting as it is. Imported bottles, copies and older prefixes are unchanged: a
  prefix stored without the key still reads as linked.
- **Downloads** stays linked to the Mac's: installers and launchers save there for the user.
- **Existing prefixes** opt in on the Game Files tab ("Keep Documents in This Prefix…", refused
  while the prefix runs) or with the toggle on the Configuration tab. Both only replace the
  link with an empty folder: the Mac's Documents is never touched. The tab then offers the copy
  sheet.

## Copying from the Mac's Documents

`DocumentsCopy.candidates` lists the Mac's Documents (folders in `My Games` one by one).
Folders whose names match the prefix's or its programs' (same letters, or a shared word of four
letters or more that is not a common one) come first and are ticked. `DocumentsCopy.copy`
copies the chosen ones into the prefix's Documents, merging into folders already there: a file
already in the prefix is kept and reported, links are copied as links, and nothing in the Mac's
Documents is moved or deleted. It refuses while the prefix's Documents is still a link.
Reading the Mac's Documents may make macOS ask for permission the first time; a refusal shows
the way to Files & Folders.

## Listing

`GameFiles.scan` walks one of Documents, Saved Games, AppData Roaming/Local/LocalLow without
following links (a Documents linked to the Mac's is not listed at all) and without Windows'
own folders in AppData (Microsoft, Temp, ...), stopping at 4000 files. Files are grouped by
`My Games/<Game>`, else by their first folder; settings files (by extension) first.

## Editing

- **Encodings.** `TextFileContents` keeps UTF-8 with or without BOM, UTF-16 LE/BE (with or
  without BOM; Unreal Engine writes UTF-16) and Windows-1252, and writes the file back the same
  way. Files with NULs or many control characters are not text (saved games); DEATH STRANDING
  2's `settings.ini` is such a binary file.
- **Values.** INI (`[Section]`, `name=value`), name=value/CFG (also `name value`, one quoted
  value unquoted), JSON (comments and trailing commas allowed; numbers and true/false checked)
  and XML (attributes, and the text of elements that hold only text; CDATA and mixed content
  left alone). Each value records its range in the text, and a change replaces only that range,
  so comments, order, spacing and line ends stay. A file without values in its format is shown
  as text; the format can be chosen by hand.
- **Text.** An `NSTextView` with smart quotes, dashes, replacements and spelling correction off.
- **Saving.** Every write backs the file up first into
  `<prefix>/.finewine-backups/<path in the prefix>/<UTC time>.<ext>` (outside the game's
  folder, where a game might read a `.bak`), keeping the last 10; Backups puts one back (the
  current version is backed up too). Saving while the prefix runs asks first (a game usually
  writes its settings again when it quits), and so does saving over a file that changed on disk
  since it was opened.

Checked with real files (read-only, 2026-12-05): every JSON and XML settings file in the
prefixes on this Mac except The Division's (88 JSON, 2 XML) parses and is written back
byte-for-byte unchanged, and stays readable with every value changed.

## Not tried by hand

The tab, the editor and the copy sheet in the running app (only built); the macOS prompt for
Documents when the copy sheet opens; a new prefix made in the app and started with a game; the
Division prefix itself (left alone: another session was debugging it). Text fields in the
values list follow the Mac's smart-quote setting (only the text editor turns it off).
