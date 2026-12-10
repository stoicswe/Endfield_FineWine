# 56 — FineWine runtimes on the releases page, kept across updates, and offered to prefixes

> [!NOTE]
> **Status (2026-12-10):** the app side, `support.yml`, the build-finewine-full.yml inputs and
> the release.yml runtime asset are on `main`, committed in `0385646` ("redesign", 2026-12-07)
> together with [doc 57](57-main-window-redesign.md); `958b15f` (2026-12-08) later fixed the
> build job. In the redesigned Settings window the list is under the **Wine Runtimes** category.
> The repo does not show whether a release.yml run with the runtime asset has finished, and the
> by-eye checks below are still open.

**Built, uncommitted on `feature/upgrades-12.26` (2026-12-07); `support.yml` also committed and
pushed on `support/3.3.x` (59c20b1). Test results: see the end.** The runtime inside
FineWine.app is also published on its own. The app lists those runtimes and installs them, keeps
the runtime of the app it replaces on an update, and asks before a program starts whether a
prefix on an older runtime should move to the newest one.

## Publishing

| Branch | Workflow | What is published |
|---|---|---|
| `release/<x.y.z>` | release.yml | as before (FineWine.app zip, patcher, modules, SHA256SUMS.txt), plus `<runtime id>.tar.xz`: the runtime inside the app, on its own |
| `support/<line>` | support.yml (new) | the runtime alone: a release `support_<line>_<yyyymmdd>.<run>` with `<runtime id>.tar.xz` and SHA256SUMS.txt, never marked latest |

- build-finewine-full.yml has three new inputs:
  - `target`: `all`, or `runtime` for the runtime and its archive without the app.
  - `runtime_archive`: also makes the runtime's archive and uploads it as the
    `finewine-runtime` artifact.
  - `runtime_version`: the runtime's version, part of its id.
- The archive is `scripts/build-finewine-runtime.sh archive`'s, unchanged: one folder, `<id>`,
  inside. The release job checks it against its `.sha256`. With the app, the workflow checks
  that the app's runtime has the same id.
- **Ids are unique per release now.** `RUNTIME_VERSION` used to be 1 on every build, so two
  releases on the same Wine shared `finewine-<wine>-1`. CI sets it to the release version
  (`finewine-12.0-rc1-3.4.0`) or to `support-<line>-<date>.<run>`. A `RUNTIME_VERSION` other than
  1 is also in the name ("FineWine 12.0-rc1 (3.4.0)"). runtime.json gets `built` (UTC), which
  the app compares. Local builds keep `…-1`.
- Support releases have no app zip, so the update check passes over them. Not being latest
  keeps GitHub's "latest" on the newest full release.
- A support branch runs the workflow it carries. `support/3.3.x` got `support.yml`, the
  build-finewine-full.yml inputs and the runtime naming in its own commit. The release.yml
  change (runtime beside the app) is on this branch only. `support/1.x` is a patcher branch
  with no FineWine runtime, and is untouched.
- The release notes' "What's inside" table names the runtime archive
  (`NOTES_RUNTIME_ARCHIVE`).

## In the app

- **Settings → Wine Runtimes** has a list, "Runtimes on FineWine's releases page"
  (`RuntimeDownloadsSection`, `RuntimeCatalog`). It is read from GitHub's releases API (100 per
  page) the first time Settings is shown, and again with Refresh.
  - Every non-draft release asset named `finewine-*.tar.xz` is listed, newest release first.
    A runtime on two releases is listed once.
  - A support build has a "Support build" pill; the app's own runtime has "Built-in".
  - Download: a progress bar with Cancel, then the checksum from SHA256SUMS.txt, then the
    unpack. The archive is unpacked with `/usr/bin/tar` (bsdtar refuses absolute paths and
    `..`) into `Runtimes/.downloading-<uuid>`. The folder must be the runtime the name
    promised and must be usable; then it is renamed to `Runtimes/<id>`. An installed runtime
    shows "Installed".
  - A downloaded runtime is a managed runtime like any other: it can be chosen for a prefix,
    moved or removed.
- **Updates keep the old runtime.** Before the updater replaces the app, it calls
  `RuntimeStore.keepBuiltInRuntime(ofReplacedApp:newApp:)`.
  - When the new app brings a runtime with another id, the old app's runtime is copied into
    `Runtimes/<old id>`. `copyItem` clones on APFS and keeps the files' dates.
  - If that fails, the update stops before anything was replaced
    (`update.err_runtime_keep`).
  - The new app's runtime is the built-in one, listed first, and new prefixes get it.
  - Prefixes that name the old id find it again instead of falling back to the built-in one.
- **The question at a program's start** (`AppModel.offerRuntimeUpgrade`, `RuntimeUpgrade.offer`).
  - It is asked when the prefix's runtime is a FineWine runtime older than the built-in one,
    and the prefix runs nothing yet.
  - It is an NSAlert: "Use the Newest" / "Keep the Current One", with the suppression check
    box "Don't ask again for this prefix".
  - "Older" compares `built`, or else the date of the runtime's runtime.json (runtimes from
    before `built`).
  - A prefix whose runtime is gone already runs on the built-in one, and is not asked. Nor is
    one on another Wine, or on a runtime newer than the app's.
  - "Use the Newest" goes through `apply(…runtimeID:)` like the Configuration picker: it ends
    idle Wine, saves, writes the settings, and Wine updates the prefix on the start.
  - "Don't ask again" sets `PrefixMetadata.neverAskToUpgradeRuntime` for that prefix only.
    Configuration then shows "Newer runtimes: Not offered when a program starts" with
    **Ask Again**.
- Not asked: programs started by the Mac Steam client through the Steam tool. The question is
  on FineWine's own start path (Play, the menu bar, shortcut apps).
- Strings in all six languages.

## Tests

`RuntimeReleasesTests` (7):

- which assets count, their order, and one listing per runtime;
- safe names only;
- a real `.tar.xz` made like the build script's is installed. A wrong checksum is refused, as
  is an archive whose folder is another runtime, and nothing is left behind;
- an update keeps the replaced runtime, once, and only when the id changes;
- the question's cases: older, don't ask again, already current, newer, other Wine, gone, no
  built-in runtime, and undated;
- the flag survives a round trip and is off in older files;
- `built` is read, and a damaged one is ignored.

The workflows pass actionlint.

## Not verified

- The workflows have not finished a run. The `support/3.3.x` push started support.yml
  (run 47899772543); release.yml's runtime asset waits for the next `release/*` branch.
- By eye: the Settings list, a real download from GitHub, an in-app update keeping the runtime,
  and the alert at a program's start.
