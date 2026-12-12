# 52 — Proton 11.0-3 and Valve's branches of 2026-12-07

The Steam bridge's lsteamclient moved to Valve's `experimental_11.0` (9b2d233c), runtime 0129
(Lucida Console), and what Valve pushed after doc 48.

> [!NOTE]
> **Status (2026-12-10):** committed in `c95ff15` (2026-12-07): `STEAM_BRIDGE_PROTON_COMMIT`
> 9b2d233c in `finewine-sources.lock`, runtime 0129 and `tests/runtime/lucida-console.c`. The
> runtime is now Wine 12.0-rc1 ([doc 54](54-wine-12-rebase.md)), so the "coming with Wine 12"
> items have arrived; runtime 0125 named below was dropped there because upstream has it.
> FEX is now FEX-2612 ([doc 53](53-fex-2612-update.md)). Still not tried with games or a
> signed-in Steam.

Original status on 2026-12-07: **built, installed into `build/finewine-runtime` and checked with small
test programs; not tried with games or with a signed-in Steam.** All uncommitted.

[48-proton-update-2026-12.md](48-proton-update-2026-12.md) already compared FineWine with the
`proton` script at proton-11.0-3 and with Valve's Wine up to `bleeding-edge` of 2026-12-03.
This update closes what was left: Valve's lsteamclient (the Steam bridge was still on a
September snapshot) and what Valve pushed after 2026-12-03. FEX (FEX-2610, its disk cache,
`BUILD_STEAM_SUPPORT`) is handled separately and not covered here.

| Source | Compared |
| --- | --- |
| ValveSoftware/Proton | tag `proton-11.0-3` (`e78e1232`, 2026-11-19), `proton_11.0` (same), `experimental_11.0` (`9b2d233c`, 2026-12-03), `bleeding-edge` (`0df6feea`, 2026-12-07) |
| ValveSoftware/wine | `proton_11.0` (`957ac7cf`, 2026-11-19), `experimental_11.0` (`9e1b158b`, 2026-12-02), `bleeding-edge` (`66fd96e3`, 2026-12-03; the 2026-12-07 Proton tags still point at it) |

Valve's Wine has not moved since page 48: every `experimental_11.0` commit since then is also on
`bleeding-edge` 66fd96e3, which page 48 read. The few that page 48 did not name are below.

## Taken over

| Change | From Valve | What it does here |
| --- | --- | --- |
| Steam bridge on Valve's lsteamclient of `experimental_11.0` | `STEAM_BRIDGE_PROTON_COMMIT` 164e0ccd (2026-09-11) → 9b2d233c (2026-12-03) | Brings in: get_unix_file_name no longer frees a random pointer when a path does not resolve (f46fd902, the one lsteamclient change in proton-11.0-3); `url_unescape` handles multibyte UTF-8 (b94341c4); `steamclient_dos_to_unix_path` resolves the real path (08217187); `ISteamApps::GetFileDetails` gets `\` inside the game folder (a0c7261f); ISteamMatchmaking request handles checked by a magic number (ca9e1047); Steam networking custom signaling: `CreateConnectionSignaling` callbacks, `ISteamNetworkingSignalingRecvContext`, `ReceivedP2PCustomSignal` on every interface version (25add1b6, 081f73d1, f275484e, 7bc2b6ff and fixups); one `SteamNetworkingIdentity` type for every SDK version (fbf99cb6, CW 28005) |
| runtime **0129** | Proton 138d30cc (CW 27025) | "Lucida Console" is a Mac monospaced font (Menlo, then Monaco, Andale Mono, Courier New) through `HKCU\Software\Wine\Fonts\Replacements`. Proton ships a generated font of that name; macOS has none, and without it Wine falls back to a proportional font (Arial), so text laid out in columns overlaps |

### How the bridge moved

FineWine's three override files (`steamclient_main.c`, `unixlib.cpp`,
`unix_steam_input_manual.cpp`, NotProton's Mac changes on top of Valve's files) were merged
three-way (`git merge-file`: ours, Valve 164e0ccd, Valve 9b2d233c) without conflicts. Valve's
get_unix_file_name fix lands in FineWine's `unixlib.cpp`, which replaces Valve's.

`serialized005.patch` (FineWine's ISteamNetworkingSocketsSerialized005) named
`SteamNetworkingIdentity_144`, which Valve's fbf99cb6 folded into `SteamNetworkingIdentity`;
the patch now uses the new name (the ARM64 PE build stopped on it). `window32.patch` applies
unchanged. New digest in `finewine-sources.lock`; `scripts/build-steam-bridge.sh all` builds
and installs all of it, the 32-bit half included.

Checked: `lsteamclient.dll` loads (Mac half with it) and exports `CreateInterface` in ARM64,
x64 and 32-bit programs (a throwaway test program, `LoadLibrary` by full path). **Not checked:**
sign-in, achievements and P2P networking with the real Steam client, which needs a game started
from Steam.

## Already in FineWine, or coming with Wine 12

| Valve change | Where |
| --- | --- |
| Blue Effect VR `OPENSSL_ia32cap`, Darktide `WINE_IGNORE_STARTUP_SHOW_WINDOW`, Sword Art Online HR DE processor limit | GameFixes since page 48 |
| Wine Mono 11.3.0 | `WINE_MONO_VERSION` is already 11.3.0 |
| crypt32 `CERT_CHAIN_ENGINE_CONFIG` without `dwExclusiveFlags` (47a2d4c2, 23bae506, 10bf07a3, f4e07455, 9e1b158b) | Wine 11.21 has it |
| win32u 8-bit DIB palette (e7268db8) | runtime 0125 |
| mfreadwrite draining with transforms (e505183c, 3ec4f4c5, 7d3945b9, 2f5a7df8, 69d8632a; CW 27079) | Upstream cherry-picks, not in 11.21 but all in Wine 12.0-rc1 (checked line by line), so they arrive with the Wine 12 rebase. Not made into a 0129+ patch, which would then conflict |

## Left out, with reasons

| Valve change | Why not |
| --- | --- |
| nomfdxgiman list: Age of Empires DE removed (Proton d410eb4d) | FineWine has no `WINE_DO_NOT_CREATE_DXGI_DEVICE_MANAGER` and no nomfdxgiman list, so there is nothing to remove |
| WOW64 for Dating 4 Girls (125f58f1), Hero Plus (b59f7b9c) | FineWine always runs 32-bit programs through WoW64 |
| wine.inf: Arial for Verdana, replacing Times New Roman (6fcf56e3, c062c5f2; CW 22875, 28110) | macOS ships Verdana (`/System/Library/Fonts/Supplemental`); Proton substitutes only because its Linux runtime has none |
| Microsoft YaHei Bold from Source Han Sans Bold, Source Han Sans 2.005 (73f39a2a, 5a0a5ca4; Souper Game, Steam id 3181790, CW 27226) | The game needs a `msyhbd.ttf` file in `C:\Windows\Fonts`. FineWine maps CJK names to the Mac's fonts (patch 0029) and ships no font files; shipping generated Source Han fonts is a separate decision (size, licence notice). Bold of "Microsoft YaHei" by name already draws through the replacement |
| ntdll: cached module exception directory table (e302dec5, 7def94f7; CW 28112, 24258) | Builds on Proton's own `.mrdata` exception directory table (for Test Drive Unlimited Solar Crown), which Wine 11.21 does not have. Look again after the Wine 12 rebase if a game is slow in exception unwinding |
| ws2_32/ntdll ECN and UDP_SEND_MSG_SIZE series (reverted and re-applied 2026-12-01) | Upstream Wine work re-ordered by Valve's rebase; arrives with Wine 12 where upstream has it |
| Service-account reverts, `default_pfx: Filter service account registry files` (aa73e611) | Reverts of work page 48 already left out |
| OPWR disablement list (fc489316), Xalia, piper, dxvk-nvapi, nvapi off without the NVIDIA driver (f022ccaa, f413b3fa), `nvngx_update.exe` copy, igdext casing, PROTON_SPOOF_STEAMINPUT_VIDPID entries, Steam runtime/SDK, wineopenxr, vrclient D3D12 overlay | Linux, Wayland, NVIDIA/Intel driver, Steam Input or VR specifics |
| Limit address space for Ragnarok: The New World (8d281544), WINE_HIDE_AMD_CPU for Crysis (44b4a414) | As on page 48: FineWine's x64 address layout under FEX differs, and FEX already reports an Intel CPU |
| Copy some appcache data instead of a symbolic link (f9686e54) | Proton's own Steam folder layout in the prefix; FineWine's Steam tool sets up its folder differently |
| Proton's `fex_application_profiles` (The Witcher 3 `setup*`: `X87ReducedPrecision=0`) and FEX's `share/fex-emu` AppConfig (dd4cb804) | Proton writes these into FEX's app config files. FineWine's FEX is built for Windows (ARM64EC/WoW64) and does not read Proton's config file; FEX's own AppConfig set holds `client.json` and `steamwebhelper.json`, for the Linux Steam client. If Witcher 3's installer shows wrong numbers, the same setting can go into FineWine's FEX config for that program |

## Checks

- `tests/runtime/lucida-console.c` (new, in `scripts/test-finewine-runtime.sh` after the CJK
  checks): with the replacement the font is fixed-pitch and ten `i` are as wide as ten `W`
  (ARM64 and x64); with the registry value deleted it is Arial and fails.
- `tests/runtime/cjk.c` still passes in a fresh prefix with the new `wine.inf`.
- Bridge: built for ARM64/x64/32-bit, loads in each (above).
- Installed by hand: `loader/wine.inf` → `build/finewine-runtime/share/wine/wine.inf` (the only
  difference from the installed one is 0129's lines); prefixes get it with `wineboot -u`.

## Notes for the next update

- Bridge overrides: merge them three-way against Valve's tree as here; if Valve renames a type
  again, `serialized005.patch` is the file that breaks (it copies Valve's generated style).
- zsh treats `$VAR:l…` as a modifier: write `"${COMMIT}:lsteamclient/…"` in `git show` paths.
