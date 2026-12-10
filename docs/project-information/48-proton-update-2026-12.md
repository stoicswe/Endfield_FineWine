# 48 — Proton's fixes, brought up to December 2026

A comparison of Valve's Proton/Wine branches (to 2026-12-03) against FineWine's first Proton
port, and the fixes taken over: runtime 0119-0125 and three GameFixes entries.

> [!NOTE]
> **Status (2026-12-10):** committed in `f2cd055` (2026-12-04, PR #148). Runtime **0125 was
> dropped** in the Wine 12.0-rc1 rebase because upstream has it (80bac988,
> [doc 54](54-wine-12-rebase.md)); 0119-0124 and the three GameFixes entries are in the tree.
> Still not tried with the games. "FineWine's Wine 11.21" below means the runtime of the time;
> the runtime is now Wine 12.0-rc1.

Original status on 2026-12-04: **built and checked with the runtime's own tests; not tried with the
games.** Runtime patches 0119 to 0125 and three GameFixes entries, all uncommitted.

Contents: [DEATH STRANDING 2](#death-stranding-2) · [Taken over](#taken-over) ·
[Checks](#checks) · [Already in FineWine's Wine 11.21](#already-in-finewines-wine-1121) ·
[Left out, with reasons](#left-out-with-reasons) · [Notes for the next update](#notes-for-the-next-update)

Update 2026-12-07: the Steam bridge's lsteamclient and Valve's changes after 2026-12-03 are
in [52-proton-11.0-3-update.md](52-proton-11.0-3-update.md).

The first port ([34-proton-features.md](34-proton-features.md), runtime 0058/0059) was taken
from DWProton 11.0-16 (its Wine tree is a snapshot of 2026-10-31, Valve's `proton_11.0` with
DWProton's additions) and from Valve's `proton` script at tag proton-11.0-2e. This update
compares against what Valve has published since:

| Source | Compared |
| --- | --- |
| ValveSoftware/wine | `proton_11.0` (2026-11-19), `experimental_11.0` (2026-11-25), `bleeding-edge` (2026-12-03), plus one commit on `experimental_10.0` |
| ValveSoftware/Proton | `proton` script, proton-11.0-2e → proton-11.0-3 and `bleeding-edge` |

How: every commit on `experimental_11.0` and `bleeding-edge` whose subject is not on
`proton_11.0` (471), filtered for hacks and game fixes and read; the same for the newer
`proton_11.0` commits; every Steam id that appears in a single-game check in the bleeding-edge
tree compared with the DWProton tree; for each candidate, a script checked how many of its added
lines FineWine's Wine 11.21 tree already has. Most of Valve's newer non-hack commits are
upstream Wine work that 11.21 already contains.

## DEATH STRANDING 2

Valve's fix (ValveSoftware/wine 1729f00e, CW bug 28612) makes
`INetworkListManager::GetConnectivity` sleep a millisecond per call for Steam id 3280350. The
game asks for it in a tight loop, and answered at once that loop takes the cores its worker
threads need (ValveSoftware/Proton#9593), which slows the first start's shader screen.

Found while comparing: the commit is only on Valve's `experimental_10.0` branch. `proton_11.0`,
`experimental_11.0` and `bleeding-edge` do not have it (checked 2026-12-04), so Proton 11 users
do not get it either. FineWine has it as runtime **0119**. It checks SteamGameId, and
SteamAppId when that is unset.

Steam on the Mac does not always set SteamGameId (Proton's own script says the same), so
FineWine's Steam start now sets SteamGameId and SteamAppId to the app id when Steam left them
out (`SteamPlay.swift`, `steamLaunchPlan`). That also helps the other single-game cases (0059,
0121).

Measured (`tests/runtime/connectivity-throttle.c`, 200 calls): 0 ms without the id; 262 ms
ARM64, 926 ms x64 with it. Sleep(1) costs about 4.6 ms per call for x64 code under FEX, more
than on Linux; still a throttle, not a stall. Whether it shortens DS2's 0% shader screen here is
**untested**: the main cost seen on 2026-12-04 was Metal library creation in KosmicKrisp
(see the DS2 notes), which this does not touch.

## Taken over

| Patch / entry | From Valve | What it does on the Mac |
| --- | --- | --- |
| runtime 0119 | 1729f00e, CW 28612 | DS2 GetConnectivity throttle (above) |
| runtime 0120 | kernelbase `hack_append_command_line` (whole table as of bleeding-edge; new: 7cc96673 CW 27281, 7384aee3 CW 27656) | Switches for named Chromium programs: `msedgewebview2.exe --no-sandbox` on ARM64 (x64 WebView2 under FEX too), `--disable_direct_composition=1` for NW.js games (8Bit Fiesta and others), SwiftShader/ANGLE choices for some CEF launchers. Proton's Paradox Launcher entry left out: FineWine's 0105 gives it switches checked with the 2026.15 launcher. FineWine's own Chromium switches (0015/0105) come later on the command line, so they keep precedence where both apply |
| runtime 0121 | b109a685, 60875765 (CW 22581), e8ca5806 (CW 27953) | H.264 decoder: no Direct3D 11 output for 2009100, 2555360, 4115450 (Phantom Blade Zero); no low-latency mode for 2009100, 2555360, 1630110 |
| runtime 0122 | 6fda07c3, CW 27969 | `WINE_IGNORE_STARTUP_SHOW_WINDOW=1` ignores the show state a program was started with |
| runtime 0123 | 0be231de, CW 28091 | The root of the volume holding STEAM_COMPAT_INSTALL_PATH is not reported as a mount point (Z:\ for a library on the Mac's disk, the drive's root for an external one) |
| runtime 0124 | 724ff1b6, 75f1c050, 546bca0a, 66fd96e3, tests 95bfa8a8 (CW 28119) | Spatial audio objects: SetEndOfStream and IsActive work, inactive objects are not mixed and GetBuffer refuses them |
| runtime 0125 | e7268db8 (upstream 80bac988, Wine bug 60531) | 8-bit bitmaps from an 8-bit display DC get the default palette instead of drawing black |
| GameFixes 1361210 | proton script | Warhammer 40,000: Darktide gets WINE_IGNORE_STARTUP_SHOW_WINDOW=1 |
| GameFixes 607890 | proton script | Sword Art Online: Hollow Realization DE limited to 16 processors |
| GameFixes 522020 | proton script | Blue Effect VR: OpenSSL without SHA instructions |

## Checks

All in `scripts/test-finewine-runtime.sh` except 0124, run by hand on 2026-12-04 against
`build/finewine-runtime`:

- `connectivity-throttle.c`: with/without SteamGameId=3280350 (and with SteamAppId alone).
- `command-line-additions.c`: a copy of the test as `8Bit Fiesta Steam\nw.exe` sees the switch,
  started with and without an application name; a plain `nw.exe` does not (ARM64, x64).
- `h264-game-cases.c`: MF_SA_D3D11_AWARE is 1 without the id and 0 with 4115450.
- `startup-show-window.c`: a child started with SW_SHOWMINNOACTIVE is minimised without the
  switch and not with it (ARM64, x64).
- `library-root.c`: Z:\ is a reparse point without STEAM_COMPAT_INSTALL_PATH and not with `/`.
- 0124: Wine's own `dlls/mmdevapi/tests/spatialaudio.c`, built standalone with llvm-mingw
  (this runtime build has tests turned off): 482 tests, 0 failures, 2 todo.
- 0125: built only; checking it needs the display switched to 8 bits per pixel.
- App: `SteamPlayTests` (SteamGameId set when Steam left it out), `GameFixesTests`.

## Already in FineWine's Wine 11.21

Valve's newer xinput rescan fix and slot-index fix (575131f3, b75aefe0; they replace the Far
Cry 4 / Witcher 3 hacks Valve dropped, which FineWine's 0059 still has; they are harmless next
to it), message merging with MOUSEEVENTF_MOVE_NOCOALESCE, NUMA functions, rsaenh HMAC, crypt32,
winhttp, d3dx10 sprites, wined3d vertex blending, ntoskrnl stubs, quartz full-screen emulation,
dinput and the winmm joystick fixes, SIO_UDP_NETRESET, PW_RENDERFULLCONTENT.

## Left out, with reasons

| Valve change | Why not |
| --- | --- |
| WINE_HIDE_AMD_CPU (a0520ef8) and its table entries (Crysis, Crysis Warhead) | Works through x86 CPUID faulting on Linux hosts. Under FineWine x64 code runs in FEX, which already reports "GenuineIntel" (FEX built without CPUID_AMD) |
| ARM64 FLOATING_POINT_LOW/HIGH context flags (21681d54), RtlCopyContext (6b1236ac), i386 XState CPU area (ec96686f), ARM64EC x86 features (f48de3c1) | Upstream cherry-picks. FineWine always has both the i386 and ARM64EC sides, reports no XState on the ARM host, and no program known here uses the split FP flags; FineWine's context code is heavily patched (0094), so these wait for the next Wine |
| kernelbase time-zone cache for a year (c5b7f3fb) | Upstream performance work, one hunk conflicts; comes with the next Wine |
| ole32 RevokeDragDrop from the wrong thread (706fdc9c) | Proton's base for that function differs from 11.21's (11.21 also releases the drop target there); unknown game; not safe to merge blind |
| MicrosoftEdgeUpdate reported as LocalSystem (c85e4fa5, reapplied 1153f76d) | Not new (April 2026, in DWProton already), conflicts with FineWine's ntdll loader; WebView2 installs have not been seen failing here |
| winedmo parse_stream_names loop guard (b733a53d) | The function is Proton's own; upstream winedmo has no such loop |
| winegstreamer alignment gate (5b557605), Terminator padding (a8d3bb68), HLS bitrate (1f22529a) | Limit code that exists only in Proton's winegstreamer |
| 64-bit thread stacks higher up (afecae01) | Valve marks it "to be reconsidered"; FineWine's x64 address layout under FEX differs |
| Ligo OpenGL compatibility profile (5fabeca5) | On macOS a compatibility context is OpenGL 2.1; forcing it would lower, not raise, what the game gets. Valve marks it "to be dropped" |
| DARK SOULS II undecorated-window exception (687ebdcd) | Exception to Proton's undecorated-window hack, which FineWine does not have |
| atiadlxx for Far Cry 5 (64e56dcb) | Part of Proton's AMD ADL table; there is no AMD GPU on these Macs |
| d3d12 fence timelines in win32u (2d5041dc) | Large D3DKMT shared-fence work for Linux driver interop; vkd3d-proton on KosmicKrisp does not use it |
| gameinput hacks (6261bdc9, 4d82a684), winebus Steam Input device (0d032440), PROTON_SPOOF_STEAMINPUT_VIDPID | Steam Input's virtual controllers; not part of the Mac Steam bridge |
| HACK/INTEL igd10iumd64/DriverStore, `nvngx_update.exe` copy, nvapi changes | Intel/NVIDIA Linux driver specifics |
| fsync/futex, nice_limit, winex11/Wayland, evdev, steamuser name, EAC native syscalls, service-account LogonUserW (reverted by Valve) | Linux-only, anti-cheat (cannot run on macOS) or withdrawn |
| proton script: noopwr, noxalia, nohardwarescheduling, gamedrive, PROTON_USE_WOW64, CPU affinity → WINE_CPU_TOPOLOGY on aarch64, FEX_DISKCACHE, PROTON_LIMIT_ADDRESS_SPACE ids | Wayland/X11/Linux options, or FineWine is always WoW64; macOS has no CPU affinity; FEX's disk cache is FineWine's own setting to decide (not tried) |

## Notes for the next update

- Valve's Wine is easiest compared with a treeless clone (`git clone --filter=blob:none`) for
  history plus a `--depth 1` checkout of `bleeding-edge` for grepping; `git log -S` on the
  treeless clone downloads every blob and takes many minutes.
- 0059's Far Cry 4 / Witcher 3 xinput hacks can go once someone checks a controller with those
  games; Valve replaced them with the general fix 11.21 has.
