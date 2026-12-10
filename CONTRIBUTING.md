# Contributing

Thank you for considering a contribution. This page explains how the repository is put together, how to build and test a change, what a good commit or patch looks like, and how releases are cut.

## Table of contents

- [1. How can I contribute?](#1-how-can-i-contribute)
- [2. How the repository works](#2-how-the-repository-works)
  - [2.1 Building and testing](#21-building-and-testing)
  - [2.2 Pinned sources](#22-pinned-sources)
- [3. Guidelines](#3-guidelines)
  - [3.1 Git commit messages](#31-git-commit-messages)
  - [3.2 Coding style guide](#32-coding-style-guide)
  - [3.3 Patches](#33-patches)
- [4. Code review process](#4-code-review-process)
- [5. Community and communication](#5-community-and-communication)
- [6. Releasing](#6-releasing)
  - [6.1 Nightlies, betas and support builds](#61-nightlies-betas-and-support-builds)
  - [6.2 Discord announcements (optional)](#62-discord-announcements-optional)
  - [6.3 Bluesky announcements (optional)](#63-bluesky-announcements-optional)

## 1. How can I contribute?

1. **Find or open an issue.** Look through the [issues](https://github.com/stoicswe/Endfield_FineWine/issues), or open one with the bug report or feature request form, explaining the fix or feature.
2. **Fork the repository** with the Fork button at the top right of the GitHub page.
3. **Clone your fork** to your Mac.
4. **Set up your environment.** You need an Apple Silicon Mac, Xcode and Homebrew. Each build script installs or names the Homebrew tools it needs (`deps` steps); see [scripts/README.md](scripts/README.md).
5. **Create a branch** before making changes:

   ```bash
   # For bugs:
   git checkout -b bug/your-new-branch-name

   # For features:
   git checkout -b feature/your-new-branch-name
   ```

6. **Make your changes.**
7. **Build and test** what you changed (see [2.1](#21-building-and-testing)).
8. **Commit** with a descriptive message (see [3.1](#31-git-commit-messages)).
9. **Push** your branch:

   ```bash
   git push origin your-new-branch-name
   ```

10. **Open a pull request** from your branch on GitHub ("Compare & pull request"), fill in the details and submit.

## 2. How the repository works

| Folder | What it is |
|---|---|
| `finewine-app/` | **FineWine**, the standalone menu bar app (Swift, SwiftPM; macOS 26 or later). See [finewine-app/README.md](finewine-app/README.md). |
| `patcher-app/` | **FineWine Patcher**, which patches a copy of CrossOver for Arknights: Endfield (Swift, SwiftPM; macOS 15 or later). See [patcher-app/README.md](patcher-app/README.md). |
| `scripts/` | Bash build, install, test and diagnostic scripts. See [scripts/README.md](scripts/README.md). |
| `patches/` | Patch series, one folder per project: `x64` and `ARM` (the patcher's Wine), `runtime` (FineWine's Wine), `fex`, `dxmt`, `dxvk`, `moltenvk`, `kosmickrisp`, `vkd3d-proton`, `mtld3d`, `gldirect`. See [patches/README.md](patches/README.md). |
| `runtime-extras/` | Small programs and sources the runtime carries beside Wine (Steam bridge and stand-in, presence and notification helpers, dialog answerer, Paradox dowser stand-in). |
| `tests/` | Test programs for the runtime (`tests/runtime`) and MoltenVK (`tests/moltenvk`). |
| `finewine-sources.lock` | The exact commit or checksum of every source the FineWine build downloads. |
| `docs/` | User documentation, and the project's research and design notes in `docs/project-information/`. |
| `.github/workflows/` | CI: pull-request builds, nightlies, betas, releases and support builds. |

### 2.1 Building and testing

| To change | Build with | Test with |
|---|---|---|
| FineWine.app (Swift) | `finewine-app/scripts/build-app.sh`, or `scripts/build-finewine.sh app` | `swift test` in `finewine-app/` |
| FineWine Patcher.app (Swift) | `scripts/build-local.sh` | `swift test` in `patcher-app/` |
| FineWine's runtime (Wine, FEX, DXMT, MoltenVK, KosmicKrisp, vkd3d-proton, …) | `scripts/build-finewine.sh runtime`, or the single component's `scripts/build-*.sh` | `scripts/test-finewine-runtime.sh`; `scripts/test-moltenvk-raytracing.sh` for MoltenVK |
| The patcher's Wine modules and MoltenVK | `scripts/build-local.sh [x64\|arm]` | Play the game through the patched CrossOver |
| Everything | `scripts/build-all.sh` (patcher) and `scripts/build-finewine.sh` (FineWine) | All of the above |

A runtime built from scratch takes well over an hour. Pull requests run `build.yml` (patcher Wine modules and a Swift type-check of the patcher, when `patches/`, `scripts/`, `patcher-app/` or workflows change) and `build-finewine.yml` (FineWine.app with its unit tests, when `finewine-app/` changes).

### 2.2 Pinned sources

Every source the FineWine build downloads is named in [`finewine-sources.lock`](finewine-sources.lock) by an exact commit, and every prebuilt download by its checksum. The build scripts read it through `scripts/lib/sources-lock.sh` and stop when what they fetched does not match.

To move something to a newer version:

1. Change its line in `finewine-sources.lock`.
2. Build, and fix or rebase the patches that no longer apply.
3. Run `scripts/test-finewine-runtime.sh`.
4. Commit the lock change together with the patches it needed.

For a one-off build of something else, set the variable in the environment (for example `WINE_TAG=… WINE_COMMIT=…`) or set `FINEWINE_UNLOCKED=1`, which turns the checks into warnings. The patcher's builds do not use the lock file.

## 3. Guidelines

### 3.1 Git commit messages

There is no fixed commit message format. Make the message say what the commit is for, so someone reading the history later can tell why the change was made.

### 3.2 Coding style guide

Follow the style of the code around your change:

- **Swift** (both apps): match the existing files in `finewine-app/Sources` and `patcher-app/Sources`. Keep logic that can be tested in `FineWineCore` and add unit tests under `finewine-app/Tests`.
- **Shell** (`scripts/`): Bash, usually with `set -euo pipefail`. Start each script with a comment block saying what it does, its usage and steps, and the environment variables it reads; that block is what `scripts/README.md` summarises, so update the README when you add or change a script.
- **Patches against other projects** (Wine, FEX, DXMT, Mesa, …): use that project's own coding style, so a patch reads like the code it changes.

### 3.3 Patches

- Patches live in `patches/<project>/` and are applied in file name order. Name a new one with the next free number and a short description, for example `patches/runtime/0147-winemac-what-it-changes.patch`.
- Start each patch with a plain-language description: what was wrong, how it was found or measured, what the change does, any switch that turns it off, and how it was tested (often a program in `tests/runtime/` wired into `scripts/test-finewine-runtime.sh`).
- Describe new runtime patches in [patches/README.md](patches/README.md), and larger investigations in a numbered note in [docs/project-information/](docs/project-information/README.md).

## 4. Code review process

All submissions, including those by project maintainers, are reviewed through GitHub pull requests. If your pull request is urgent, say so in its description.

## 5. Community and communication

Follow and join discussions in the repository's [GitHub Issues](https://github.com/stoicswe/Endfield_FineWine/issues).

## 6. Releasing

Full releases are cut from a `release/<version>` branch. Pushing to one (for example `release/1.0.1`) runs [`.github/workflows/release.yml`](.github/workflows/release.yml), which builds the complete artifact set and publishes a GitHub Release:

| Field | Value |
|---|---|
| **Tag** | `<version>`, bare (for example `1.0.1`, no `v` prefix). |
| **Title** | `Endfield FineWine <version>` |
| **Assets** | `FineWine-<version>-<commit>.zip` (FineWine.app with its runtime inside, built from source by [`build-finewine-full.yml`](.github/workflows/build-finewine-full.yml), which takes hours), `FineWine.Patcher.app.zip`, `endfield-wine-modules.tar.gz` (Wine + MoltenVK, for `scripts/apply-modules.sh`), `<runtime id>.tar.xz` (the FineWine runtime on its own, which the app lists under Settings → Wine Runtimes) and `SHA256SUMS.txt`. |
| **Notes** | A human-readable summary of the commits since the previous release, generated through OpenRouter (`OPENROUTER_API_KEY` secret; model from `.git-wiki-builder.yml`, the same backend as the wiki), with the raw commit list as a collapsible fallback. If the model is unavailable it falls back to the commit list, so a flaky model never blocks a release. |

The apps' `CFBundleShortVersionString` is set from the release version, so they report the version they were released as. A release is not published without FineWine.app: if that build fails, nothing is published. The wiki is regenerated after each full release ([`update-wiki.yml`](.github/workflows/update-wiki.yml)).

To cut a release:

```bash
git checkout main && git pull
git checkout -b release/1.0.1
git push origin release/1.0.1      # triggers the release workflow
```

Then watch the run under **Actions → release**; the published release appears at `https://github.com/stoicswe/Endfield_FineWine/releases/tag/1.0.1`.

> [!IMPORTANT]
> Releases are immutable once published: their assets cannot change. Re-pushing a `release/<version>` branch whose release is already published fails before building, so release a new version instead.

Notes:

- The version must be `x.y.z`. The previous release is found from the numeric git tags, so always tag releases as bare versions (`1.0.1`, not `v1.0.1`).
- To publish an explicit version without a branch, use **Actions → release → Run workflow** with the `version` input.

### 6.1 Nightlies, betas and support builds

| Kind | Trigger | Tag and title | Notes |
|---|---|---|---|
| **Nightly** ([`nightly.yml`](.github/workflows/nightly.yml)) | Schedule on `main`, or run by hand | Pre-release tagged `nightly_<CrossOver version>.<UTC date>_<commit>` | Builds the patcher and FineWine.app only when files they are built from have changed since the newest nightly that carries them (and since the newest full release). Days without changes produce no build. Each snapshot keeps its own assets. |
| **Beta** ([`beta.yml`](.github/workflows/beta.yml)) | Push to a `beta/<anything>` branch, or **Actions → beta → Run workflow** on one | Pre-release titled `Endfield FW <YYYYMMDD> Beta <number>`, tagged `beta_<YYYYMMDD>.<number>` | Built like a nightly, plus FineWine.app with its runtime inside. The number counts betas across all beta branches and carries on from the highest one; a commit that already has a beta is not built again. Betas never count as a nightly's baseline, are never the latest release, and are not announced. |
| **Support** ([`support.yml`](.github/workflows/support.yml)) | Push to a `support/<line>` branch (for example `support/3.3.x`) | Release tagged `support_<line>_<yyyymmdd>.<run>`, titled `FineWine runtime (support/<line>, …)` | The FineWine runtime alone (`<runtime id>.tar.xz` and `SHA256SUMS.txt`), no app or patcher. Never marked latest; the app lists it under Settings → Wine Runtimes. No release notes, announcements or wiki. |

[`build-finewine-full.yml`](.github/workflows/build-finewine-full.yml) can also be run by hand to build FineWine.app with its runtime without publishing anything.

### 6.2 Discord announcements (optional)

A newly created full release can be announced in Discord, pinging a role. The job is skipped when neither transport below is configured, so this stays opt-in.

- **Discord app (preferred):** create an application in the [Developer Portal](https://discord.com/developers/applications), add a bot, and invite it to your server with **View Channel**, **Send Messages**, **Embed Links**, and **Mention @everyone, @here, and All Roles**. Then set:
  - `DISCORD_BOT_TOKEN`: repository secret (Bot tab → Reset Token).
  - `DISCORD_CHANNEL_ID`: repository variable (right-click the channel with Developer Mode on → Copy Channel ID).

  If the channel is an Announcement channel, the message is also crossposted to every channel following it.
- **Webhook (simpler):** set the `DISCORD_WEBHOOK_URL` secret (channel settings → Integrations → Webhooks). Webhooks cannot crosspost announcement channels, and can only ping a role that has "Allow anyone to @mention this role" enabled.
- **Ping target:** set `DISCORD_RELEASE_ROLE_ID` (repository variable) to the role's ID. With the bot transport, its Mention Everyone permission lets it ping non-mentionable roles. Only that role is mentionable in the message; `@everyone` and `@here` are always suppressed.

The announcement reuses the generated summary from the release body.

### 6.3 Bluesky announcements (optional)

New full releases and new nightly snapshots are posted as a **Bluesky thread** when the bot is configured. The first post always uses this template:

```text
Type: Release            # or Nightly
Version: 1.2.6
Build time: 1h 12m 4s    # workflow start -> publish (docs/wiki are separate workflows)

Download: https://github.com/stoicswe/Endfield_FineWine/releases/tag/1.2.6
```

The replies carry the generated release description (full releases) or the commit list (nightlies), split into posts of at most 300 characters.

Add these under **Settings → Secrets and variables → Actions**:

| Name | Kind | Value |
|---|---|---|
| `BLUESKY_HANDLE` | Repository variable | The bot's handle, for example `endfield-finewine.bsky.social`. |
| `BLUESKY_APP_PASSWORD` | Repository secret | An *app password* from the account's Settings → App Passwords (never the account password). |
| `BLUESKY_PDS` | Repository variable, optional | PDS base URL. Defaults to `https://bsky.social`; only needed for a custom or self-hosted PDS. |
| `BLUESKY_MAX_POSTS` | Repository variable, optional | Maximum thread length including the first post (default `20`). Longer descriptions are cut off with a warning in the log. |

The step is skipped when the handle or app password is missing, and only newly created releases and nightlies post. Posting is best-effort: a Bluesky failure warns in the run log and does not fail the release.
