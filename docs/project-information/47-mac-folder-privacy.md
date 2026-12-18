# 47 — macOS privacy for the Mac folders games use

**Built 2026-12-04. App tests and a runtime check pass; the alerts, the macOS prompt and the
notification have not been tried by hand.**

> [!NOTE]
> **Status (2026-12-10):** committed in `f2cd055` (2026-12-04, PR #148). **Partly superseded by
> [doc 49](49-game-files.md) (2026-12-05):** every prefix now keeps Documents inside it, with no
> setting, so the "Keep Documents inside this prefix" choice in step 4 below is gone; the
> "Windows folders" card only offers Downloads. The Downloads link, the alerts and runtime 0118
> are unchanged. The `macfolder.*` texts are still English only (2026-12-10).

Pieces:

| Piece | Where |
|---|---|
| Reasons macOS shows in its prompt (Documents, Downloads, Desktop, removable and network volumes) | `finewine-app/scripts/build-app.sh` (Info.plist) |
| Which prefix folders link to protected Mac folders, access check, keep in prefix / link again, reading refusals | `finewine-app/Sources/FineWineCore/Prefixes/MacFolderAccess.swift` |
| Alerts before a start, notification after a refusal | `finewine-app/Sources/FineWine/Prefix/MacFolderPermissions.swift` |
| Per-prefix setting `foldersKeptInPrefix`, card "Windows folders" | `PrefixSettings.swift`, `ConfigurationTab.swift`, applied in `PrefixService` |
| Refusals reported by the runtime | `patches/runtime/0118-server-ntdll-tell-finewine-when-macos-privacy-refuses-a-folder.patch` |

## How macOS decides

Wine links a prefix's `Documents` and `Downloads` (FineWine keeps `Desktop` inside the prefix)
to the Mac's. macOS privacy (TCC) guards those folders, and the permission belongs to the app
that started Wine: FineWine for a game started from FineWine, Steam for a game Steam starts.

Without permission, measured on macOS 27.3 (2026-12-04): `stat` and creating new files and
folders work; opening an existing file and listing a folder fail with EPERM. A Windows program
sees "access denied" or "not found", so it writes its saves, settings or shader database and
never finds them again.

There is no public way to ask whether an app has the permission without asking the user, so
FineWine's check (`MacFolderAccess.access`, an `opendir`) is also what makes macOS show its prompt
the first time.

## What the user sees

1. **First start of a program from FineWine** in a prefix that links protected folders: one
   alert explains why games use them ("Continue", "Keep in Prefix", "Cancel"), then macOS asks
   with the Info.plist reason. Asked once per folder for the whole app.
2. **Every start while FineWine is refused:** an alert with "Open Privacy Settings" (Files &
   Folders), "Keep in Prefix" and "Start Anyway", with "Don't ask again for this prefix".
3. **A refusal while a game runs** (runtime 0118), also for games Steam starts: a notification
   naming the prefix and folder, with "Open Privacy Settings" and "Keep in Prefix". It says
   whether FineWine or another app (Steam) needs the permission, judged by whether FineWine
   started something in that prefix. Refusals on `/Volumes/...` get a drive notification; other
   paths are ignored.
4. **Settings > Windows folders:** "Keep Documents inside this prefix" and the same for
   Downloads. Keeping replaces the link with a folder (nothing in the Mac folder is touched);
   turning it off links it again only when the prefix's own folder is empty, otherwise Apply
   stops and names the folder.

Steam starts go through Steam's permission on purpose: that is how macOS attributes them, and
the user already sees Steam's own prompt for its other games.

## Findings that led here

DS2 has its log open in `~/Documents/DEATH STRANDING 2 - ON THE BEACH` when Steam starts it, so
its 0% shader bar is not a privacy refusal. That was first suspected because Claude's shell, which
macOS keeps out of Documents, could not see inside the folder.

## Not verified

- The alerts and the macOS prompt with the new reasons. Testing the prompt needs a fresh TCC
  answer: `tccutil reset SystemPolicyDocumentsFolder <FineWine's bundle id>`.
- The notification and its actions, with a game that is really refused.
- Other languages: the new texts are English only and fall back to English.
