# Steam bridge

The Steam bridge lets a Windows game that FineWine starts from the Mac Steam client use Steam: sign-in, ownership, achievements and the rest of the Steamworks API. It is built into FineWine's runtime by [`scripts/build-steam-bridge.sh`](../../scripts/build-steam-bridge.sh) and switched on only by FineWine's Steam tool.

## How it works

A game reaches Steam through `steam_api64.dll`, which loads Steam's client library for Windows,
`steamclient64.dll`, from the Steam folder in the prefix. On a Mac there is no Windows Steam
behind that library. These parts stand in for it:

| Part | What it does | Where it comes from |
|---|---|---|
| Loader change | When `steamclient64.dll` is loaded, its exports are pointed at `lsteamclient.dll` | [`patches/runtime/0042`](../../patches/runtime/0042-ntdll-point-steam-s-client-library-at-the-bridge-to-the-mac-s-steam.patch) |
| `lsteamclient` | Implements Steam's Windows interfaces on top of the Mac's own `steamclient.dylib`, which talks to the running Steam client. A Windows half (`lsteamclient.dll`) and a Mac half (`lsteamclient.so`) | Valve's, from Proton, with the files in [`lsteamclient/`](lsteamclient) over it |
| `steam.exe` | Starts the game: tells it where Steam's client library is (registry), then runs it | [`steam-helper/`](steam-helper), a port of Proton's helper |
| `overlay-shim.dylib` | Helps Steam's own overlay library, which the bridge loads into the game: starts its Metal hooks and keeps input from the game while the overlay is open | [`overlay-shim/`](overlay-shim), from NotProton |

Valve's own Windows client files (`steamclient64.dll`, `tier0_s64.dll`, `vstdlib_s64.dll`) are
needed in the prefix as well. They are Valve's, are not in this repository or in the runtime,
and are fetched from Valve on the user's Mac.

FineWine does not patch the Steam client. Steam only offers compatibility tools on a Mac when
[NotProton](https://github.com/NotProtonNot/NotProton) or
[Bridgeplay](https://github.com/raymondchins/Bridgeplay) has switched that on; FineWine's tool
sits beside theirs.

## What is in this folder

| Folder | Contents |
|---|---|
| `lsteamclient/` | Files laid over Valve's `lsteamclient` tree, which is downloaded at the commit [`finewine-sources.lock`](../../finewine-sources.lock) names (`STEAM_BRIDGE_PROTON_COMMIT`) and checked against a digest. See below. |
| `steam-helper/` | The sources of `steam.exe`, with JsonCpp. |
| `overlay-shim/` | The overlay helper, one Objective-C file. |

`lsteamclient/` holds:

- `steamclient_main.c`, `unixlib.cpp` and `unix_steam_input_manual.cpp`, which replace Valve's files of the same name: NotProton's Mac changes on top of Valve's code, merged forward when the lock moves to a newer Valve commit ([doc 52](../../docs/project-information/52-proton-11.0-3-update.md)).
- `serialized005.patch` and `steamworks_sdk_165x/isteamnetworkingsocketsserialized.h`, FineWine's `ISteamNetworkingSocketsSerialized005`.
- `window32.patch`, FineWine's own: for 32-bit games, the Mac half's one 32-bit pointer type adds the base of the game's memory window (Wine runtime patch 0043). The 32-bit Windows half is installed as `lib/steam-bridge/wine/i386-windows/lsteamclient.dll`, with a link to the Mac half in `aarch64-unix` beside it, where Wine looks for it.

The NotProton parts were taken from NotProton at commit `42c1a9174d2a742cfdfe7808d76d133417d441dc`, where they are the macOS ports of Valve's code. `overlay-shim/` is unchanged from there, and so is `steam-helper/` apart from `ec_exit_thunks.c`, FineWine's, which gives `steam.exe` the ARM64EC exit thunks clang leaves out ([doc 61](../../docs/project-information/61-steam-bridge-exit-thunks.md)).

## Building

```bash
./scripts/build-steam-bridge.sh          # all: fetch, place, build, install
./scripts/build-steam-bridge.sh <step>   # fetch | place | build | install
```

It needs the runtime's Wine tree (`scripts/build-finewine-runtime.sh` up to `build`, and `package` for the install step); `build-finewine-runtime.sh` runs it for you unless `STEAM_BRIDGE=0`. It builds:

- `lsteamclient.dll` for ARM64 and x64 programs, and for 32-bit programs when Wine has a 32-bit side;
- `lsteamclient.so` for the Mac side;
- `steam.exe` as an x64 program (it loads Steam's x64 library itself);
- the overlay helper;

and installs them into `build/finewine-runtime/lib/steam-bridge`.

## The bridge across a VM (`lib/steam-bridge/vm`)

For a game whose prefix runs on a runner (a Seemless VM), FineWine's Steam tool shows the game's
Mac folder to Windows with the runner's `play` and starts it through a guest helper, while a Mac
proxy answers its Steam calls over a runner channel (`SteamPlay+Runner.swift`, Seemless
`docs/spikes/finewine-runner.md` §2A.9 and §2A.11). It needs these files in the runtime's
`lib/steam-bridge/vm`:

- `fwsteam-proxy`, `ntdll.so`: the Mac proxy, built with Valve's lsteamclient;
- `fwsteam-send`: sends a folder over a channel;
- `fwsteam.exe`: the guest helper (x86-64; with no arguments it installs itself in
  `C:\FineWine\steam` and receives the rest over the `files` channel);
- `guest/steamclient64.dll`: the guest's stand-in for Steam's client library;
- `NOTICE`, `LICENSE.steamworks`, `LICENSE.wine-lgpl`.

**The sources and the build script for these were lost (2026-12) before they were committed.**
Only the built files of 2026-12-15 survive. Nothing here builds them: keep them in
`build/finewine-runtime/lib/steam-bridge/vm` (a fresh `build-finewine-runtime.sh` run does not put
them back; copy them in again from a saved copy). The guest and the proxy must come from the same
build. Rebuilding them from source is a separate piece of work.

## Limits

- 32-bit games: FineWine's Steam settings describe the tool as for 64-bit games. A 32-bit `lsteamclient.dll` is built and loads in a 32-bit program, but has not been tried with a real game started from Steam ([doc 52](../../docs/project-information/52-proton-11.0-3-update.md)).
- The Steam overlay is untested with this runtime. The helper for it is built and passed to the game, as NotProton does for CrossOver's ARM64 Wine.
- Valve Anti-Cheat does not work through this bridge, as on Proton.

## Licences

Most of these parts are **not** under this repository's GPL-3.0-or-later:

| Part | Licence |
|---|---|
| `lsteamclient/` and Valve's tree it is laid over | Steamworks SDK licence: [`lsteamclient/LICENSE`](lsteamclient/LICENSE) |
| `steam-helper/steam.cpp`, `posix_compat.h`, `dlfcn.h`, `Makefile.in` | BSD 3-Clause, Valve Corporation: [`steam-helper/LICENSE`](steam-helper/LICENSE) |
| `steam-helper/jsoncpp.cpp`, `steam-helper/json/` | JsonCpp: public domain or MIT, as their headers say |
| `overlay-shim/` | GPL-3.0, from NotProton (the same licence as this repository) |

`steam.exe` is compiled against Steamworks SDK headers (Steamworks SDK licence), OpenVR
headers (BSD 3-Clause) and Wine headers (LGPL-2.1-or-later). The built files carry both licence
texts beside them in the runtime (`lib/steam-bridge/LICENSE.*`).

## Credits

- **[Valve](https://github.com/ValveSoftware/Proton)** — `lsteamclient` and the Steam helper,
  from Proton.
- **[NotProton](https://github.com/NotProtonNot/NotProton)** by NotProtonNot and its
  contributors — the macOS ports used here, and the work of enabling Steam Play in the Mac
  client that this depends on.
- **[Bridgeplay](https://github.com/raymondchins/Bridgeplay)** by Raymond Chin — the fork that
  showed the same bridge on Wine builds other than CrossOver's.
