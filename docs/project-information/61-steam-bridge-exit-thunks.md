# 61 — The Steam bridge's steam.exe and Microsoft's Visual C++ libraries (issue 167)

Games started from Steam through FineWine's tool crashed in the bridge's `steam.exe` once
Steam's install scripts had put Microsoft's Visual C++ 2015-2022 libraries in the prefix.

> [!NOTE]
> **Status (2026-12-18):** fixed in the bridge's build (`steam-helper/ec_exit_thunks.c`, a check in
> `scripts/build-steam-bridge.sh`), uncommitted. `steam.exe` was rebuilt in the local build tree and
> tried in a scratch prefix holding Microsoft's x64 libraries; not yet in a runtime release and not
> tried through Steam. The same compiler gap in Wine's own `icu.dll` and `dmsynth.dll` is open (see
> the end).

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

## Open: the same gap in Wine's own ARM64EC modules

Wine's built-ins are compiled by the same clang. These call `vcruntime140` through empty exit
thunks in their ARM64EC half:

| Module | Imports with an empty exit thunk |
|---|---|
| `icu.dll` | `memcpy`, `memset`, `memmove`, `__CxxFrameHandler3`, `_purecall` |
| `dmsynth.dll` | `memcpy`, `memset`, `memmove` |
| `msvcp140.dll` | `__C_specific_handler`, `memcpy`, `memmove`, `memset` |
| `vcruntime140_1.dll` | `__C_specific_handler`, `memmove` |

`msvcp140` and `vcruntime140_1` only meet Microsoft's `vcruntime140` when the set is mixed (the
redistributable installs all of them, so `n,b` loads Microsoft's), for example when a user sets one
of them to built-in. `icu` and `dmsynth` are never Microsoft's: an x64 program that loads either
one in a prefix holding Microsoft's `vcruntime140` would jump to its image base. 32-bit and
ARM64 programs are not affected (no exit thunks there). The fix is the same idea in Wine's build,
which needs a runtime patch and rebuild. The bridge's `lsteamclient.dll` has one empty exit thunk,
to `ucrtbase!memmove`, which stays Wine's.
