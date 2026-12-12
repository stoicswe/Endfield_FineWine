# FineWine documentation

Everything written about this repository, sorted by what you want to do. The [main README](../README.md) has the quick starts; the pages below have the details.

The repository holds two projects:

- **FineWine (standalone)** — a menu bar app with its own Wine runtime. Many games, macOS 26 or newer, no CrossOver or Rosetta 2.
- **FineWine Patcher** — patches a copy of CrossOver 26.3 so Arknights: Endfield and its ACE anti-cheat run. Endfield only, macOS 15 or newer.

## Contents

- [Using FineWine (standalone)](#using-finewine-standalone)
- [Using the patched CrossOver](#using-the-patched-crossover)
- [How it works](#how-it-works)
- [Building and contributing](#building-and-contributing)
- [Engineering write-ups](#engineering-write-ups)
- [Research](#research)

## Using FineWine (standalone)

| Page | What it covers |
|---|---|
| [finewine-app/README.md](../finewine-app/README.md) | The app: prefixes, settings, graphics backends, shortcuts, updates, building it, and the licences of everything inside it. |
| [finewine-runtime-format.md](finewine-runtime-format.md) | Describing another Wine build in `runtime.json` so FineWine can use it. |
| [runtime-extras/steam-bridge/README.md](../runtime-extras/steam-bridge/README.md) | The Steam bridge: how a Windows game started from the Mac Steam client gets sign-in, ownership, achievements and the rest of Steamworks. |

## Using the patched CrossOver

| Page | What it covers |
|---|---|
| [patcher-app/README.md](../patcher-app/README.md) | The FineWine Patcher app: what each menu does, how it patches, how to build it. |
| [installation.md](installation.md) | Requirements, building the patched Wine, deploying it into CrossOver (scripted and manual), the bottle, running the game, debug logging. |
| [graphics-performance.md](graphics-performance.md) | The DirectX 11 rule, choosing D3DMetal, DXMT or DXVK, and the optional GPTK4 upgrade. |
| [performance.md](performance.md) | FPS targets per chip, thermals, swap pressure and tuning. |
| [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md) | Measured behaviour on a 16 GB Mac and settings that play well. |
| [notproton.md](notproton.md) | Running Arknights: Endfield through Steam with NotProton. |
| [troubleshooting.md](troubleshooting.md) | Common failures and their fixes. |

## How it works

| Page | What it covers |
|---|---|
| [technical.md](technical.md) | The patched CrossOver in one page: the two Rosetta 2 fixes, the anti-cheat port, the module swap, the graphics paths, DLSS. |
| [project-information/13-working-solution.md](project-information/13-working-solution.md) | The full story of the fix that made Endfield run. |

## Building and contributing

| Page | What it covers |
|---|---|
| [CONTRIBUTING.md](../CONTRIBUTING.md) | How to contribute. |
| [scripts/README.md](../scripts/README.md) | Every build, deploy, bottle, launch and test script. |
| [patches/README.md](../patches/README.md) | Every patch, what it does and where it came from. |

## Engineering write-ups

[project-information/](project-information/README.md) holds the numbered engineering notes (00–57), in the order the work was done: the research phase, the Endfield fix for CrossOver, and then the FineWine runtime and app. Each starts with its status.

## Research

| Page | What it covers |
|---|---|
| [mod-injection/](mod-injection/README.md) | How XXMI / EFMI load mods, and what it takes to make them work under Wine on a Mac. |
| [research/Windows_ARM_Translations.md](research/Windows_ARM_Translations.md) | Research notes (2026-11) on what a better Windows-game compatibility layer for macOS would take, from running *Marathon* on Apple Silicon. |
