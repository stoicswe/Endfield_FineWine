# 58 — Hang snapshot: naming the code a frozen x64 program spins in

> **Status (2026-12-13).** Tool, build hook, capture script and runtime check written; checked
> against a test program (`tests/runtime/hang-target.c`), MSync on and off. Not yet run on the
> frozen Genshin Impact it was made for. Uncommitted.

## Why

A tester's Genshin Impact (CN, HoYoPlay, runtime `finewine-12.0-rc1-1` with patches to 0147) freezes for good
about a minute after entering the world, with the ABC input source as well as Pinyin. Their macOS
`sample` of the frozen game showed:

- the game's Windows main thread (created right after the Cocoa main thread) at 100%: all 2257
  samples in FEX's generated code, about 3% in the FEX dispatcher (`xtajit64.dll`), no system
  calls at all;
- every other thread waiting normally (condition variables, sleep loops, I/O completion ports),
  and the Wine server idle;
- the game's `output_log.txt` ending 04:59:16.8, about 2 s after Rewired's input maps load. The
  2026-12-08 report had the same timing.

So the main thread loops in the game's own x64 code. `sample` cannot say where: it sees host
ARM64 addresses in FEX's code cache, not x64 ones. (The tester's lead, `d3d12.dll` unloaded at
368058.6, came from Wine process `01d0`, the in-game browser's GPU process "CrGpuMain" probing
Direct3D 12 about 1:45 after the freeze. The game was Wine process `080c`.)

## The tool

`runtime-extras/hang-snapshot/hang-snapshot.c` builds into
`<runtime>/lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe`
(`scripts/build-hang-snapshot.sh`, run by `build-finewine-runtime.sh`). Run in the frozen
program's prefix, it:

1. picks the process (a pid, a file name, or `--busiest`: most threads, not one of Wine's own);
2. reads its modules (Toolhelp) and threads (with their names);
3. 20 times, 100 ms apart, stops each thread in turn (`SuspendThread` from a worker with a 3 s
   timeout), reads its x64 registers (`GetThreadContext`), the code around RIP and the top
   16 KB of its stack, and lets it go;
4. reports busy threads first, then threads it could not stop, then every thread's first sample,
   then the module list.

Under FEX, an x64 tool's `GetThreadContext` on another ARM64EC process's emulated thread gives
that thread's x64 registers (FEX 0004 lets loops be stopped).

**Busy or waiting.** Wine on macOS cannot report another process's per-thread processor time
(`get_thread_times` is Linux-only). A waiting thread is stopped inside a system call, in
`ntdll.dll` or `win32u.dll`, with the same registers every time. So a thread counts as busy when
it was stopped outside those, or its registers changed between samples. Its instruction pointer
alone does not tell: FEX stops a thread only at certain points of its generated code, so the test
loop was seen at the top of the loop 20 times out of 20.

**Stacks** are a scan: stack words that point into a module's executable pages, just after a call
instruction (`E8 rel32`, or `FF /2` with any ModRM form, with or without REX). It is not an unwind,
so an old return address can show up; the call check keeps most noise out. Addresses get
`module+offset`, plus the nearest export before them when it is close (labelled "nearest export
before it" when it is more than 0x200 bytes away).

For busy threads the report also gives every distinct stack with counts, one set of registers,
and 256 bytes of code around RIP in hex (`llvm-mc --disassemble --triple=x86_64` or
`llvm-objdump` can read it).

## Running it

`scripts/capture-hang.sh` (a tester can run it while the program is frozen):

- finds the FineWine prefix whose Wine server is running (the server folder is
  `/tmp/.wine-<uid>/server-<device>-<inode>` of the prefix), or uses `--prefix`;
- uses the runtime the running `wineserver` came from (its working directory is that server
  folder; a different Wine could not talk to it);
- sets `WINEMSYNC=1` when the prefix's `finewine.json` says `syncMode: msync` (a server setting);
- writes `~/Desktop/FineWine hang snapshot <date>.txt`.

A runtime without the tool can use a copy of `finewine-hang-snapshot.exe` placed beside the
script, or `HANG_SNAPSHOT_EXE=<path>`.

Caveat: the program's threads are each stopped for a moment, 20 times. Anti-cheat that watches
for that could react, but the program is already frozen when this is used.

## In the app

Prefix settings → **Diagnostics** (after Advanced) has a **Frozen Program** card with
**Take Hang Snapshot** and **Show Snapshots**. The Debugging card (Wine debug channels, Debug
logging, Streamline log) moved there from Advanced. The prefix's context menu and the detail
view's Diagnostics menu have **Take Hang Snapshot** too.

- The button works while something runs in the prefix and the prefix's runtime has the tool
  (`lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe`); otherwise it is
  disabled and a line under it says why.
- `PrefixService.captureHangSnapshot` (FineWineCore/HangSnapshot.swift) runs the tool with
  `--samples 20 --interval 100 --out <file> --busiest`, using the prefix's own environment (so
  MSync matches the running server) with `WINEDEBUG=-all`. It writes
  `Logs/<prefix>/Hang snapshots/<date> hang snapshot.txt`: a header (app version, prefix,
  runtime, sync and graphics settings) and then the tool's report.
- It then takes a 3-second macOS `sample` of the Mac process running the program the report
  names (from its `process:` line), or of the prefix's largest process when none matches:
  `<date> macOS sample.txt`. The Finder shows both files.
- Collect Logs adds the two newest snapshots under `hang-snapshots/`, keeping the start of each
  file (the busy threads come first).

Checked: the unit tests (HangSnapshotTests), and the service run against a live test prefix with
`hang-target.exe` spinning under MSync (report named `hang_spin`, sample of the target process).
The settings screen itself has not been looked at on screen yet.

## Check

`tests/runtime/hang-target.c` spins in `hang_spin` ← `hang_middle` ← `hang_outer` while three
threads wait. `test-finewine-runtime.sh` runs the snapshot on it and wants exactly one busy
thread with those three names. Passed on a copy of the installed runtime.

## What the Genshin snapshot should answer

Which module the main thread loops in (the game's code, an IL2CPP/Rewired routine, protection
code, or a Wine/ARM64EC DLL), and with the stacks, what called it. Then: what it waits for.
