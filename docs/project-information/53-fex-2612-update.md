# 53 — FEX moved to FEX-2612

**Built and installed in `build/finewine-runtime` 2026-12-07; runtime tests pass (see Tests). Untried with games.**

> [!NOTE]
> **Status (2026-12-10):** committed in `c95ff15` (2026-12-07): `FEX_COMMIT` 76adaa0f, patches
> 0003/0011 reworked and 0017 new, the `ctr_el0` check in `scripts/build-fex.sh`. Later the same
> day `97d7e1b` moved llvm-mingw from `20260908` to `20261202` (`MINGW_VERSION`), so the
> "Toolchain" row below is out of date. The runtime these tests ran on was Wine 11.21; it is now
> Wine 12.0-rc1 ([doc 54](54-wine-12-rebase.md)). Still untried with games; the FEX disk cache
> stays off.

Contents: [What came in with FEX-2612](#what-came-in-with-fex-2612) · [The patches](#the-patches) ·
[How existing prefixes get it](#how-existing-prefixes-get-it) ·
[Proton 11.0-3's FEX changes: not taken](#proton-110-3s-fex-changes-not-taken-decision-2026-12-07) ·
[Tests](#tests)

FineWine's x64 and 32-bit emulator, FEX (`xtajit64.dll` / `xtajit.dll` in the runtime), moved
from `ea43314f` (FEX-2611 + 47 commits, 2026-11-13) to the release **FEX-2612**
(`76adaa0f69d5534cd4d6978983d3a165ae39242c`, 2026-12-04), the newest release tag on
github.com/FEX-Emu/FEX. Proton 11.0-3 ships FEX-2610, so FineWine is two releases ahead of it.

| Piece | Where |
|---|---|
| Pin | `finewine-sources.lock`: `FEX_COMMIT` (comment names the tag) |
| Patches | `patches/fex/0001`–`0017` (0003 and 0011 reworked, 0017 new) |
| Build | `scripts/build-fex.sh` (unchanged options; new `CTR_EL0` check; atomic install) |
| Toolchain | llvm-mingw `20260908` at the time (unchanged; FEX-2612 builds with it, so DXMT is not affected). Now `20261202` (`97d7e1b`) |

## What came in with FEX-2612

107 commits. Those that matter for FineWine:

- **AVX and AVX2 for 32-bit programs** (WOW64: Enable AVX support; context save/restore of the
  upper halves through `CONTEXT_EX`/`XSTATE`). 32-bit games now see AVX/AVX2 in CPUID, as x64
  programs already did.
- **Fault-free synchronous exceptions in WOW64** (int3, ud2, privileged instructions and the
  like reach the program without a host fault), as ARM64EC already had.
- `int 0x81` (QueryPerformanceCounter on recent Windows) also for 32-bit programs.
- **CPUID hypervisor leaves now carry the host's ARM ID registers** (see 0017 below).
- WOW64/ARM64EC no longer track reserve-only allocations for code changes.
- AVX-IFMA, AVX-VNNI-INT8/16, SHA1 peepholes, SHUFPS as PSHUFD, Oryon RDSEED fallback.
- Disk cache format bumped; a Steam build mode with per-game AppConfig (see below).
- Submodules are unchanged; CMake skips its own `-march`/`-mcpu` when one is already in the
  flags (FineWine passes `TUNE_CPU=none TUNE_ARCH=armv8.5-a`, so nothing changes).

## The patches

None of FineWine's 16K-page and macOS fixes was made unnecessary: upstream did not touch the
files of 0002, 0004–0010 or 0014 at all, and the changes near 0001, 0013 and 0016 do not cover
the same cases. All are kept.

| Patch | State |
|---|---|
| 0001 TEB from thread-specific data | applies; no new `x18` use upstream (the build's x18 count is unchanged: 2 / 3) |
| 0002 call-ret guard in whole host pages | applies unchanged |
| 0003 host CPU name | **reworked**: upstream split `FetchHostFeatures` (feature registers now come from `FetchCPUFeatures()`); the `ProcessorNameString` read moved after the key is opened there |
| 0004 suspend doorbell on conditional backward jumps | applies unchanged |
| 0005–0010 piecewise commit, compact block records, switches | apply unchanged |
| 0011 32-bit window above 4 GB | **reworked** (see below) |
| 0012, 0013, 0014 (FEX_SMCGRANULE), 0015 (CPU count +1), 0016 | apply (with line offsets only) |
| **0017** CTR_EL0 from the registry | **new** (see below) |

### 0011: two changes for 32-bit programs

1. Upstream rewrote the WOW64 syscall bridge to keep return address, stack pointer and result as
   32-bit values. The patch now keeps upstream's 32-bit types and only makes the reads of the
   guest's stack go through the window (`GuestPtr`); the comparisons with the bridge
   instructions already cut the address to 32 bits, which is the guest address in the window.
2. **Gathers.** The emulated (non-SVE) gather, `Emulate128BitGather`, which serves AVX2's
   `VPGATHER*`/`VGATHER*` on Apple CPUs, loaded from the guest address as it was. No 32-bit
   program could reach it before (WOW64 had no AVX); with FEX-2612 a 32-bit game using AVX2
   gathers would read below 4 GB, where macOS maps nothing, and crash. Each element's address
   is now moved into the window like every other guest memory access.

The new WOW64 synchronous-exception path was checked as well: it only reports guest addresses
(`Eip`, fault addresses formed from guest registers), so it needs nothing from 0011.

### 0017: CTR_EL0

FEX-2612's "CPUID: Expose ARM identification registers" makes both Windows front ends call
`GetCPUIDFeatureRegisters()` at process start, which reads `CTR_EL0` with `mrs`. Linux and
Windows allow that from programs; **macOS does not**. With FEX-2612 as released, every x64 and
32-bit program ended at once with `EXCEPTION_ILLEGAL_INSTRUCTION` in `xtajit64.dll`
(`mrs x8, ctr_el0`, bytes `28 00 3b d5`), before printing anything. FEX read `CTR_EL0` from Wine's
processor key ("CP 5801") before this release; 0017 has the registry-backed reader record that
value and `GetCPUIDFeatureRegisters()` use it; in the Windows build the `mrs` is not compiled
at all.

`build-fex.sh build` now counts `mrs …, ctr_el0` in both DLLs and fails above 1 (the one left is
in Linux-only code the Windows front ends never run, and was there before), so a new read of it
is caught at build time rather than when the first game starts. Other ID registers
(`ID_AA64*`, `MIDR_EL1`) are read with `mrs` only in that same Linux-only code; their count is
the same as in the old build.

## How existing prefixes get it

A prefix keeps its own copy of the emulator in `drive_c/windows/system32`. FineWine's app
replaces it before every start when it differs from the runtime's
(`PrefixService.refreshEmulator`, `xtajit64.dll` and `xtajit.dll`), so no step is needed after
the runtime is updated. A prefix used without the app (plain `wine`) keeps the old copy.

## Proton 11.0-3's FEX changes: not taken (decision 2026-12-07)

Proton 11.0-3 builds FEX with `-DBUILD_STEAM_SUPPORT=True` and sets `FEX_DISKCACHE=1` for every
game on ARM64 Linux. FineWine takes neither, for now.

**`BUILD_STEAM_SUPPORT`.** It changes where FEX looks for its data, config and cache: under
`STEAM_COMPAT_DATA_PATH`/`STEAM_COMPAT_SHADER_PATH` when they are set, and per-game AppConfig
files in the Steam depot (`share/fex-emu/AppConfig`). Those are Linux paths, read by the Linux
FEX that Proton runs; FineWine's FEX is only the Windows-side DLLs, which would get Unix paths in
Windows `getenv()` where Steam Play sets them and have no depot folder to read. FEX-2612's one
AppConfig (Assassin's Creed, 15100: `X87ReducedPrecision=0`) only matters when a prefix has
FineWine's fast-x87 setting on (FEX's default is already off), and would belong in GameFixes.

**`FEX_DISKCACHE` (FEX's disk code cache).** What it does: compiled blocks of guest code are
written to `%LOCALAPPDATA%\fex-emu\DiskCache\<bucket>\` (inside the prefix) and loaded instead of
compiling again on the next start, keyed by a format version, a hash of host features and the
FEX options marked as affecting code generation. It would help loading times and the first
minutes of stutter in a game that runs mostly x64 code. Why it is not on by default:

1. **The key does not know FineWine's own code generation switches.** `FEX_NOLOOPSUSPENDCHECK`
   (0010) changes generated code (the suspend check of 0004) but is an environment variable, not
   a FEX option, so it is not part of the cache key: code compiled with it set would be reused
   with it unset, and the Genshin suspend hang of 0004 would come back without any switch on.
   `FEX_EAGERCOMMIT` and `FEX_SMCGRANULE` would need the same look.
2. **No FineWine build in the key.** The cache's format version is upstream's. When FineWine
   changes one of its JIT patches (0001, 0004, 0011, …) without upstream bumping the format, a
   prefix keeps running code generated by the old patch. This needs a FineWine salt (for
   example a hash of `patches/fex`) added to the bucket hash.
3. **Relocations not audited for FineWine's patches.** A cached block is moved to a new address
   and patched through recorded relocations. FineWine's JIT patches were written for code that
   lives in one process; whether any of them puts an absolute host address into a block without
   a relocation has not been checked.
4. **No file mapping.** The cache maps its files through FEX's Unix library, which FineWine does
   not build (it uses Linux calls); without it every cached block is read with a file read.
   It works, but the gain is smaller than on Proton.
5. **Untested** on macOS, with 16K pages and with FineWine's piecewise commit.

What turning it on would take: points 1–3 (a FineWine salt and the switches in the key, an audit
of relocations in the JIT patches), then trying it with a few x64 games for load time and
correctness. Until then it stays off; a user can still set `FEX_DISKCACHE=1` for a prefix by
hand, knowing the above.

## Tests

All 2026-12-07, on the shared `build/finewine-runtime` (Wine 11.21 build of 2026-12-04).

- **The FEX part of `scripts/test-finewine-runtime.sh`** (setup, then everything from "x64
  programs, translated by FEX" to the end of that block: x64 hello and stress, decommit zeroing,
  300 threads, suspend of a spinning thread, memory scan, threads entering new code, short
  threads, code rewriting with usual and compact records, silent rewrites in x64 and 32-bit,
  x86 features, hypervisor bit, debug registers, x87, commit faults, memory log, 32-bit setup
  programs, and the Proton/media/Steam checks that run x64 and 32-bit programs): **47 pass, 2
  fail**. The two failures, "join deadlock" (runtime 0126) and "builtin import search" (runtime
  0127), fail the same way for native ARM64 programs, which do not run through FEX: that runtime's
  `ntdll.dll` was built before those two Wine patches, so they are not FEX's. The GPU parts of
  the script were not run (no FEX change touches them, and other sessions were using the GPU).
- **AVX2 gathers** (a scratch test, `_mm256_i32gather_epi32`, masked and 64-bit-element forms):
  with the old FEX a 32-bit program saw no AVX; with FEX-2612 + patches it sees AVX/AVX2 and the
  gathers return the right data, in x64 and 32-bit. A build without the 0011 gather change was not
  run, so the crash it prevents is reasoned from the code, not observed.
- **Before 0017**, the same hello program and every x64 check printed nothing
  (illegal instruction at start, `WINEDEBUG=+seh`); the runtime's FEX was put back to the old
  build within minutes while 0017 was written.
- The previous DLLs are kept in `build/fex-previous-ea43314/` for going back by hand.

Not checked: games; the Steam stand-in and Steam Play paths beyond the scripted check; the full
script's GPU sections with the new FEX.
