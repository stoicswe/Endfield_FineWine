# 61 — The Steam bridge's steam.exe and Microsoft's Visual C++ libraries (issue 167)

Games started from Steam through FineWine's tool crashed in the bridge's `steam.exe` once
Steam's install scripts had put Microsoft's Visual C++ 2015-2022 libraries in the prefix.

> [!NOTE]
> **Status (2026-12-19):** PR #173 fixed the Steam helper and nine Wine modules. The x64
> mixed-runtime probe passed in a fresh prefix on a copy of 3.5.1 with the nine rebuilt DLLs.
> This check did not start Steam or a game.

## What happened

The first launch worked. Every launch after Steam's `iscriptevaluator` had installed the
Visual C++ redistributable stopped in `steam.exe` with exit code 5: `page fault on execute access`
at `steam.exe`'s own image base, from a `memcpy` in `std::string::append`.

## Why

Three things together:

1. **A gap in clang's ARM64EC code generation.** `steam.exe` is built as ARM64EC so it runs as an
   x64 program. An ARM64EC call to an import goes through a thunk the linker makes; when the
   target is x64 code, that thunk passes the call on through an *exit thunk* that moves the
   arguments into x64 registers. clang (Homebrew 23.1.7) emits the exit thunk for functions the
   source calls by name, not for the ones the compiler calls on its own: `memcpy`, `memmove` and
   `memset` for copies, `_purecall` in vtables, `__CxxFrameHandler3` in unwind data. lld then fills
   in 0, the image base. Five lines show it: a call to `strlen` gets `#strlen$exit_thunk`, a
   `__builtin_memcpy` gets only a bare `#memcpy`. With `-fno-builtin` and a call by name, `memcpy`
   gets its exit thunk too.

   `steam.exe` takes these five from `vcruntime140` (its link names `libvcruntime140.a` before
   `libucrtbase.a`). Wine's built-in `vcruntime140` sends them on to its built-in `ucrtbase`,
   ARM64EC code, so the empty exit thunk was never used.

2. **The real redistributable now runs (doc 25, PR 165).** Until 3.5.0, runtime patch 0014 put a
   do-nothing program in place of the redistributable's 32-bit bootstrapper, so Microsoft's
   libraries never reached the prefix. With a runtime that runs 32-bit programs, FineWine now sets
   `FINEWINE_NO_REDIST_STANDIN=1` and the real one installs.

3. **Microsoft's copy is loaded first (same PR).** Without an override, Wine keeps its built-in
   `vcruntime140` even when system32 holds Microsoft's (the built-in has no prefer-native flag).
   FineWine's `WINEDLLOVERRIDES` entry `vcruntime140,…=n,b` reverses that for every process,
   `steam.exe` included. Microsoft's `memcpy` is x64 code (in the ARM64X copy the redistributable
   installs, its ARM64EC export lies in an x64 range), so the call took the empty exit thunk.

## What was considered

The rule is that Microsoft's libraries come first and Wine's are the fallback.

- **Leave the bridge's `steam.exe` out of the `n,b` entry.** Not done. `WINEDLLOVERRIDES` cannot name
  a process, and the game inherits `steam.exe`'s environment, so changing it for `steam.exe` changes
  it for the game. A per-program registry entry (`AppDefaults\steam.exe\DllOverrides`, the issue's
  workaround) does not help either: Wine reads the environment before `AppDefaults`
  (`get_load_order_value` in `dlls/ntdll/unix/loadorder.c`), so FineWine's entry wins over it. And
  it would only hide the gap that also bites other imports.
- **Link `libucrtbase.a` first.** The five would come from Wine's `ucrtbase`, which no installer
  replaces today, but the exit thunks would still be empty, and `ucrtbase` is not where Microsoft
  puts `__CxxFrameHandler3`.
- **Build those functions into `steam.exe`.** Possible for `memcpy` and its kin, not for
  `__CxxFrameHandler3`, which belongs with the rest of `vcruntime140`.
- **Give clang what it misses (done).** `steam-helper/ec_exit_thunks.c`, compiled with
  `-fno-builtin`, calls the five (and `DefWindowProcW`, whose address `steam.cpp` only takes) by
  name, so clang emits their exit thunks and lld puts them in every thunk for those imports. The
  function never runs; the link keeps it with `-include:finewine_ec_exit_thunks`. The build then
  refuses a `steam.exe` with any empty exit thunk (`null_exit_thunks`, which names each thunk by
  the import address table slot it loads). The real fix belongs in LLVM.

## Checked

- Shipped `steam.exe` (3.5.0, the same bytes as the issue): `null_exit_thunks` lists
  `vcruntime140.dll!__CxxFrameHandler3`, `_purecall`, `memcpy`, `memmove`, `memset` and
  `user32.dll!DefWindowProcW`. Rebuilt: none.
- Scratch prefix on `build/finewine-runtime-local`, with Microsoft's x64 `vcruntime140`,
  `vcruntime140_1`, `msvcp140*` and `concrt140` in system32 and FineWine's exact `n,b` entry:
  the shipped `steam.exe` faults at `steam.exe+0` and exits 5; the rebuilt one exits 0. Both
  exit 0 with Wine's built-ins.
- With only Microsoft's `vcruntime140` in system32, both stop instead in Wine's built-in
  `msvcp140.dll` at its image base: the same gap in Wine's own build (below).

## The same gap in Wine's own ARM64EC modules (runtime patch 0155)

Wine's built-ins are compiled by the same clang. Of the 3,809 empty exit thunks in the runtime's
`aarch64-windows` modules, almost all are imports from modules that are always Wine's own
(`ucrtbase`, `kernelbase`, `ntdll`, …): ARM64EC code, harmless. These were not; they called a C
runtime Microsoft may provide:

| Module | Imports with an empty exit thunk |
|---|---|
| `icu.dll` | `vcruntime140`: `memcpy`, `memset`, `memmove`, `__CxxFrameHandler3`, `_purecall` |
| `dmsynth.dll` | `vcruntime140`: `memcpy`, `memset`, `memmove` |
| `msvcp140.dll` | `vcruntime140`: `__C_specific_handler`, `memcpy`, `memmove`, `memset` |
| `vcruntime140_1.dll` | `vcruntime140`: `__C_specific_handler`, `memmove` |
| `msvcp100`, `msvcp110`, `msvcp120` | their `msvcr`: `__C_specific_handler`, `memcpy`, `memmove`, `memset` |
| `msvcp80`, `msvcp90` | their `msvcr`: `memcpy`, `memmove`, `memset` |

`icu` and `dmsynth` are never Microsoft's: an x64 program that loaded either one in a prefix
holding Microsoft's `vcruntime140` would have jumped to its image base. `msvcp140` and
`vcruntime140_1` met Microsoft's `vcruntime140` when the set was mixed (the redistributable
installs all of them, so `n,b` loads Microsoft's), for example when a user sets one of them to
built-in. The older `msvcp`s are the same with the older redistributables' `msvcr`s. 32-bit and
ARM64 programs are not affected (no exit thunks there).

Empty thunks for functions the source only takes the address of (`d3d12` → `dxgi!CreateDXGIFactory2`,
`DefWindowProcW`, the `d3dx11_42` and `riched32` forwards) are harmless: a call through a pointer
checks its target at the call site, with the caller's own exit thunk, and never goes through the
import thunk.

**The fix** is the bridge's, inside Wine: `include/wine/exit_thunks.h` holds a function, compiled
only for ARM64EC, that calls `memcpy`, `memmove` and `memset` by name (and `__C_specific_handler`
with `WINE_EXIT_THUNKS_SEH`, `__CxxFrameHandler3` and `_purecall` with `WINE_EXIT_THUNKS_CXX`). It
is marked `no_builtin`, so the calls stay calls and clang emits their exit thunks, and a
`#pragma comment(linker, "/include:__wine_exit_thunks")` keeps it in the link. Each of the nine
modules gets an `exit_thunks.c` that includes it (`dlls/msvcp90/exit_thunks.c` serves the whole
`msvcp` family through `PARENTSRC`, with SEH from `_MSVCP_VER` 100). Of the three memory functions,
`vcruntime140_1` imports only `memmove`. It defines `WINE_EXIT_THUNKS_MEMMOVE_ONLY` to avoid
adding `memcpy` and `memset` to its import table. It still needs `__C_specific_handler`.

**The check:** `scripts/lib/check-exit-thunks.py` lists a module's empty exit thunks, naming each by
the import address table slot it loads (thunks after the first in a run have no symbol of their
own). `build-steam-bridge.sh` refuses a `steam.exe` with any. `build-finewine-runtime.sh` refuses
a runtime where a module calls a Visual C++ runtime (`vcruntime140*`, `msvcp140*`, `concrt140`,
`vccorlib140`, `vcomp140`, `msvcp`/`msvcr` 80-120) through one; it reads only the modules that
import from those, about 25 s. The checker skips import archives in the runtime directory, but
reports unreadable images and failed LLVM commands on stderr and exits 2. Run
`python3 -I tests/test-arm64ec-thunks.py` to exercise both build modes without LLVM.

**Checked:**

- Compared the imports of the nine rebuilt DLLs with 3.5.1 using `llvm-readobj --coff-imports`.
  The original PR #173 build added `vcruntime140!memcpy` and `vcruntime140!memset` to
  `vcruntime140_1`; with the memory calls limited to `memmove` there, all nine import lists match.
- To repeat the x64 string-copy check, run
  `bash tests/runtime/mixed-vcruntime.sh <runtime-dir> <path-to-vcruntime140.dll>` with a trusted
  local Microsoft x64 or x64-compatible ARM64X DLL. Only the temporary prefix forces native
  `vcruntime140` and built-in `msvcp140`. The probe verified the loaded pair and printed
  `mixed-vcruntime: ok` both before and after narrowing the imports.

- The nine rebuilt modules have no empty exit thunk left at all. The check lists the 32 in the
  current local runtime and none in the copy with the rebuilt modules.
- Scratch prefix with only Microsoft's x64 `vcruntime140` in system32 and FineWine's `n,b` entry:
  on the local runtime both `steam.exe`s stop in Wine's `msvcp140` at its image base; with the
  rebuilt modules the old `steam.exe` stops at its own image base and the rebuilt one exits 0.
  With Wine's own libraries only, the rebuilt one exits 0 too.
- `scripts/test-finewine-runtime.sh` on that copy ran until it was stopped at 10 minutes: every
  check that ran passed except "what vkd3d-proton on KosmicKrisp offers" (`resource binding tier
  not said`), a Direct3D 12 capability report none of these modules is in. Not checked whether it
  fails on the unpatched runtime too.

The bridge's `lsteamclient.dll` has one empty exit thunk, to `ucrtbase!memmove`, which stays
Wine's. The real fix belongs in LLVM: exit thunks for the calls it makes on its own.
