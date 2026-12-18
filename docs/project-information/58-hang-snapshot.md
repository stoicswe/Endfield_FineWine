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
   timeout), reads its x64 registers (`GetThreadContext`), the code around RIP, 64 bytes at every
   register that points to memory and the top 16 KB of its stack, and lets it go;
4. reports busy threads first (with every sample), then the whole code of the functions they
   were in, then threads waiting with a timeout, threads it could not stop, every thread's first
   sample, and the module list.

Under FEX, an x64 tool's `GetThreadContext` on another ARM64EC process's emulated thread gives
that thread's x64 registers (FEX 0004 lets loops be stopped).

**Busy or waiting.** Wine on macOS cannot report another process's per-thread processor time
(`get_thread_times` is Linux-only). A waiting thread is stopped inside a system call, in
`ntdll.dll` or `win32u.dll`. So a thread counts as busy when it was stopped outside those at least
once. A thread always in system call code whose registers changed is a wait with a timeout that
comes round again (a sleep loop): version 1 counted those as busy, which filled the first Genshin
report with 20 waiting threads; version 2 lists them in a short section of their own. Its instruction pointer
alone does not tell: FEX stops a thread only at certain points of its generated code, so the test
loop was seen at the top of the loop 20 times out of 20.

**Stacks** are a scan: stack words that point into a module's executable pages, just after a call
instruction (`E8 rel32`, or `FF /2` with any ModRM form, with or without REX). It is not an unwind,
so an old return address can show up; the call check keeps most noise out. Addresses get
`module+offset`, plus the nearest export before them when it is close (labelled "nearest export
before it" when it is more than 0x200 bytes away).

For busy threads the report also gives every distinct stack with counts and 256 bytes of code
around RIP, then **each sample** (version 2): the registers, 512 bytes of stack from rsp (a loop's
local variables live there) and 64 bytes at each register that points to memory, all read while
the thread was stopped. A sample identical to the one before is one line. Comparing samples shows
which values a loop changes (a counter, an index, a list's size) and which it never does (the
value its exit waits for).

**Whole functions** (version 2). For every place a busy thread was stopped, and the two nearest
return addresses of each stack, the report writes out the whole function's code, up to 32 KB each
and 24 functions. Bounds come from the module's unwind table (`.pdata`, read from the running
process; a function in several pieces is followed to its first piece). A leaf function (no calls,
no stack of its own) has no unwind entry, so it is taken as the gap between the entries before
and after it (at most 4 KB, which can include padding or another leaf); without an unwind table,
2 KB either side. The hex is in rows of 32 bytes labelled `module+offset`.

**Version 3** (2026-12-17), after the version 2 Genshin snapshot showed a fixed-timestep loop
(`while (acc >= GetStep()) { acc -= GetStep(); Simulate(GetStep()); }`) whose accumulator never
shrinks, i.e. a step of 0, without showing why:

- Each sample also has **MXCSR** in words (rounding, flush-to-zero, denormals-are-zero, masks,
  flags) and **xmm0-15** as hex and as four floats (all-zero registers on one line). They come
  from the same `GetThreadContext` (`CONTEXT_FULL` includes the float state).
- 1024 bytes of stack and 256 bytes at each pointing register (an object's fields past 0x40);
  stack and memory that are the same as in an earlier sample say "the same … as in sample N".
- **What the functions call**: the `call rel32` targets of every function written out, in the same
  module, when an unwind entry starts exactly there (not a chained piece) or, with no entry, the
  target follows padding/`ret` or is 16-byte aligned (a byte scan also finds E8 inside other
  instructions; this keeps those out). Callees of at most 0x300 bytes get their own callees too
  (a getter's value often comes from its call). Up to 4 KB each, 256 functions in all; the header
  says "called by …".
- **Data the code refers to**, under each function: rip-relative operands found by a byte scan —
  qword loads and `call/jmp [rip]` (value, and 128 bytes where a data pointer leads), `lea`
  addresses, float/double constants (`movss`/`addss`/…/`ucomiss`, f2 forms), 16-byte vectors,
  dword loads and `cmp dword/byte [rip]` flags. The target must be inside a module. Values are
  read when the report is written.
- Requests: `--code SPEC` writes out the function at SPEC (and its callees); `--mem SPEC[:LEN]`
  reads LEN bytes (default 64, max 4096) at SPEC right after each sample, shown as hex and floats.
  SPEC is `module+0xOFF`, `module!export` or `0xADDRESS`, then `,OFF` steps that each read the
  pointer so far and add OFF (`Game.exe+0x5410850,0xb8,0x10:32`). `capture-hang.sh` passes both on.
- Collect Logs now keeps up to 32 MB per file (`LogCollector.maximumFileSize`, was 2 MB), so a
  large report is not cut.

To disassemble a function: put its hex into `.byte` lines of an assembler file, assemble it with
`x86_64-w64-mingw32-clang -c`, and run `llvm-objdump -d --adjust-vma=<offset>` on the object
(`build/llvm-mingw/bin`).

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
- `PrefixService.captureHangSnapshot` (FineWineCore/Logging/HangSnapshot.swift) runs the tool with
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
threads wait; the loop counts in a structure (marker "HANGSTAT") it reaches through a pointer.
`test-finewine-runtime.sh` runs the snapshot on it and wants exactly one busy thread with those
three names, ten samples, the marker in a register's memory, `hang_spin` written out as a leaf
and `hang_middle` from the unwind table. Version 2 passed on the build runtime; the counter could
be seen going up from sample to sample. A snapshot of `explorer.exe` (native ARM64, all threads
waiting) listed no busy threads.

Version 3: the target's loop also takes a float step from the leaf `hang_step` (returns 0) and
keeps 1234.5 in a callee-saved SSE register across that call; `hang_report` sits on a branch the
loop never takes. The check also wants an `mxcsr` line, an xmm line with `floats 1234.5`,
`hang_report` written out as "called by … (hang_spin+0x0)", and `--mem
'hang-target.exe!hang_state_ptr,0:32'` showing the structure (`0.5 0 1234.5` as floats). Passed
three times against the installed 3.5.0 runtime with the new tool in a scratch prefix;
`capture-hang.sh --mem` passes the option on.

How version 3 reaches users: `build-finewine-runtime.sh package` builds the tool into every
runtime (`scripts/build-hang-snapshot.sh`), the app bundles that runtime, and the release workflow
builds the runtime fresh each run (no cached runtime), so the next release's runtime and app's
**Take Hang Snapshot** button produce version 3 reports with no options (callees and data are
automatic); Collect Logs picks them up as before. The runtime's `source` stamp now says
`+changes` for uncommitted edits under `runtime-extras/` too. Checked 2026-12-17: built into
`build/finewine-runtime-local`, `capture-hang.sh` used that runtime's own copy on the spinning
target (report "FineWine hang snapshot 3", xmm lines, `hang_report` as a callee). Until a release
has it, testers can use `build/hang-snapshot-tester/FineWine-hang-snapshot.zip` (tool, script,
README with the command).

## What the Genshin snapshot should answer

Which module the main thread loops in (the game's code, an IL2CPP/Rewired routine, protection
code, or a Wine/ARM64EC DLL), and with the stacks, what called it. Then: what it waits for.
