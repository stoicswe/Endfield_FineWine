# 60 — Settings › About: build details, runtimes and licences

> **Status (2026-12-17).** Built and unit-tested (15 tests in `AboutAndLicensesTests`); the
> app bundle builds with the licences inside. The page has not been looked at on screen yet.
> Uncommitted.

## What the page shows

A new **About** category, last in Settings. At the top is a header picture
(`AboutHeaderArtwork` in `AboutSettings.swift`): a spot for a piece of artwork that comes later.
For now it shows the app icon, which is the dark-appearance `AppIcon.icns` that `build-app.sh` makes from
`Resources/FW_Icon`. To swap in the artwork, put `finewine-app/Resources/AboutArtwork.png` (or
`.heic`/`.jpg`) in place. `build-app.sh` copies it into the app, and the page shows it instead,
fitted to the page width at up to 220 pt tall. Nothing else needs to change. Below the picture are three cards:

1. **This FineWine build** — version (and `CFBundleVersion` when it differs), channel, commit
   (with a link to it on GitHub), build date, the macOS version it runs on, the SDK it was built
   with, the architecture(s), the bundle id, and **Copy Build Details**, which puts all of that
   plus each runtime's id, build date, source and components on the clipboard for a bug report.
   Version, channel, commit and date come from Info.plist (`BuildIdentity`, written by
   `build-app.sh`). The minimum macOS comes from `LSMinimumSystemVersion`; the SDK and
   architectures come from the executable's own Mach-O header (`LC_BUILD_VERSION`, which
   `scripts/lib/stamp-sdk-version.sh` sets to the real SDK), read by `MachOBuildInfo`.
2. **Runtimes** — every runtime the app knows (built in, installed, external), each a
   disclosure group (the built-in one open): id, kind (Wine runtime or runner), runtime
   version, Wine version, architecture, build date, `source` (commit and patch set), the
   description format when the file names one, the graphics backends, and the components with
   their versions and commits. **Show Licence Files** opens the runtime's
   `share/finewine/licenses` (the deps libraries' licences and SOURCES.txt) when it has one.
3. **Licences** — FineWine's own licence and every upstream project's, grouped (FineWine; Wine
   and its libraries; x64 emulation and the compiler; graphics; media and system libraries;
   Steam bridge; Rust crates in mtld3d, closed at first), with a search field. Each row shows
   the licence (SPDX where there is one), version and commit; **View** opens a sheet with the
   text (a segmented control when a project has several files), the project page and the exact
   place the text was taken from.

Native components only: `LabeledContent`, `DisclosureGroup`, `Link`, a sheet, the app's existing
`Card`/`Pill`. Strings are in all six languages (`about.*`).

## Where the licences come from

`scripts/collect-licenses.py` builds the list from the real sources and writes
`finewine-app/Sources/FineWineCore/Licenses/` (`licenses.json` + `texts/`, one copy of each
distinct text, about 1 MB). `build-app.sh` copies the folder into
`FineWine.app/Contents/Resources/Licenses`, so the page works offline; tests and `swift run`
read the source tree's copy (`Package.swift` excludes the folder from the target's resources).

For each project, the text is taken, in order of preference, from:

1. a local source tree at the pinned commit (`git show <commit>:<path>`): Wine
   (`build/finewine-runtime-src`), FEX and its submodules, vkd3d-proton and its submodules;
2. the licence folder `build-finewine-deps.sh` writes (`build/finewine-deps/share/licenses`, or a
   packaged runtime's `share/finewine/licenses`, which is the same): GLib, GStreamer and its
   plugins, GnuTLS, GMP, FreeType (all from CrossOver's source archive), Nettle, SDL2, FFmpeg,
   the Xiph libraries, PCRE2, gvdb, libffi, proxy-libintl. The script checks that SOURCES.txt
   names the lock's versions;
3. this repository: `LICENSE` (FineWine, GPL-3.0-or-later) and the notices in `runtime-extras`
   (GLDirect, the dialog answerer, lsteamclient, the steam.exe helper);
4. the upstream file at the pinned commit over HTTPS (GitHub raw, gitlab.winehq.org,
   gitlab.freedesktop.org), and each Rust crate's archive from static.crates.io, checked against
   the checksum mtld3d's `unix/Cargo.lock` pins. Downloads are cached in `build/license-cache`;
   `--offline` uses only the cache.

Submodule commits come from the pinned superproject (FEX `External/`, DXMT's NVAPI,
vkd3d-proton's nested ones) and MoltenVK's `ExternalRevisions` files; their repositories from
each `.gitmodules`. Every file in `licenses.json` records its origin (a URL or path naming the
commit), and the list records the SHA-256 of the `finewine-sources.lock` it was made from.

Today: 148 projects, 119 texts. Listed **without** a licence file of their own, each with a note:

- SQLite in Wine's `libs/sqlite3` (public domain; the notice is at the top of `sqlite3.c`);
- 16 Rust crates that ship no licence file in their crate archive (block2, dispatch2, the objc2
  family, defmt-parser, r-efi, snmalloc-sys); the note gives the licence their `Cargo.toml`
  declares.

Other things worth knowing:

- Berkeley SoftFloat 3e in FEX has no licence file; its BSD-3-Clause notice is shown from the top
  of one of its sources.
- GLDirect's upstream repository has no licence file; the text is FineWine's notice in
  `runtime-extras/gldirect/LICENSE.txt`, which carries GLDirect's, Mesa 6.0's and Siliconium's
  MIT notices.
- DXVK is built from CrossOver's source archive; when that archive is not in `build/`, the text
  is upstream DXVK's at tag v1.10.3 (the same version), and the entry says so.
- Wine Mono's text is `COPYING` at the tag of the release archive the runtime unpacks.
- The app has no Swift package dependencies (`Package.swift` has none), so none are listed.
- Build-only tools (Homebrew LLVM, SPIRV-LLVM-Translator, osslsigncode, Mesa's Python packages)
  are not shipped and not listed.

**When `finewine-sources.lock` changes, run `scripts/collect-licenses.py` again.**
`testShippedListIsMadeFromTheCurrentLockFile` fails until then, and
`testShippedListNamesEveryPinnedSourceThatShips` checks that every shipped pin has an entry.
`--check` exits 1 when the folder is out of date (usable in CI).

## Runtime components

`runtime.json` had no versions of its parts. `scripts/lib/runtime-components.sh <runtime>` now
writes a `components` object (documented in `docs/finewine-runtime-format.md`) from
`finewine-sources.lock`, listing only what is actually in the runtime (FEX only when
`xtajit64.dll` is there, KosmicKrisp only with its driver, and so on). MoltenVK gets the lock's
version only when the runtime's dylib is this repository's build (compared with
`build/moltenvk-out-finewine` by content or LC_UUID); otherwise it says "not this repository's
build". `build-finewine-runtime.sh` runs it at the end of `package` and again in `archive`,
after the add-ons are in. The field is optional and not read for anything else, so older
runtimes and other formats are unaffected; the About page shows "None recorded" for them.

The versions are what the lock pinned when the runtime was packaged. The build scripts stop when
what they fetched differs from the lock, so they match unless a build was made with
`FINEWINE_UNLOCKED=1` or with add-on builds left over from an older lock.

## Files

| File | What |
|---|---|
| `scripts/collect-licenses.py` | Gathers the licence texts and writes the list. |
| `scripts/lib/runtime-components.sh` | Writes `components` into a runtime's runtime.json. |
| `scripts/build-finewine-runtime.sh` | Calls it in `package` and `archive`. |
| `finewine-app/scripts/build-app.sh` | Copies `Licenses` into the app. |
| `finewine-app/Package.swift` | Excludes `Licenses` from SwiftPM resources. |
| `FineWineCore/Updates/LicenseCatalog.swift` | The list: loading, groups, search, texts. |
| `FineWineCore/Updates/AboutInfo.swift` | `AppBuildDetails`, `MachOBuildInfo`, `RuntimeBuildInfo`. |
| `FineWine/Settings/AboutSettings.swift` | The three cards and the licence sheet. |
| `FineWine/MainWindow/MainWindow.swift` | The `about` settings category. |
| `Tests/FineWineCoreTests/AboutAndLicensesTests.swift` | 15 tests. |

## Not done / unverified

- The page has not been looked at on screen (Accessibility/Screen Recording were not granted to
  the session). The app bundle builds, and the licences are inside it.
- The `kind` shown for a runner needs the format 3 work (`kind: "runner"`), which is in another
  branch; the page reads the field straight from runtime.json, so it shows once that lands.
- The release CI does not run `collect-licenses.py --check` yet.
