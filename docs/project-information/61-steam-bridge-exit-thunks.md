# 61 — The Steam bridge's steam.exe and Microsoft's Visual C++ libraries (issue 167)

Games started from Steam through FineWine's tool crashed in the bridge's `steam.exe` once
Steam's install scripts had put Microsoft's Visual C++ 2015-2022 libraries in the prefix.

> [!NOTE]
> **Status (2026-12-19):** PR 173 supplies the missing exit thunks in `steam.exe`. Runtime
> patch 0156 does the same for four Wine DLLs, including `msvcp140.dll` when it loads Microsoft's
> `vcruntime140.dll`. On a live Steam retest, the launcher window appeared and the Steam API
> initialized. FineWine still loads Microsoft's libraries first. The test stopped before gameplay.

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
  refuses a `steam.exe` with any empty exit thunk. `scripts/lib/check-arm64ec-thunks.py` names each
  thunk by the import address table slot it loads. The compiler fix belongs in LLVM.

## Bridge checks before runtime patch 0156

- Shipped `steam.exe` (3.5.0, the same bytes as the issue): the checker lists
  `vcruntime140.dll!__CxxFrameHandler3`, `_purecall`, `memcpy`, `memmove`, `memset` and
  `user32.dll!DefWindowProcW`. Rebuilt: none.
- Scratch prefix on `build/finewine-runtime-local`, with Microsoft's x64 `vcruntime140`,
  `vcruntime140_1`, `msvcp140*` and `concrt140` in system32 and FineWine's exact `n,b` entry:
  the shipped `steam.exe` faults at `steam.exe+0` and exits 5; the rebuilt one exits 0. Both
  exit 0 with Wine's built-ins.
- With only Microsoft's `vcruntime140` in system32, both stop instead in Wine's built-in
  `msvcp140.dll` at its image base: the same gap in Wine's own build (below).

## Wine's ARM64EC modules (runtime patch 0156)

Wine's built-ins are compiled by the same clang. Before 0156 these four DLLs called
`vcruntime140` through empty exit thunks in their ARM64EC half:

| Module | Imports with an empty exit thunk |
|---|---|
| `icu.dll` | `memcpy`, `memset`, `memmove`, `__CxxFrameHandler3`, `_purecall` |
| `dmsynth.dll` | `memcpy`, `memset`, `memmove` |
| `msvcp140.dll` | `__C_specific_handler`, `memcpy`, `memmove`, `memset` |
| `vcruntime140_1.dll` | `__C_specific_handler`, `memmove` |

`n,b` applies to each DLL separately. A prefix can hold Microsoft's `vcruntime140` but still use
Wine's `msvcp140`, without any user override. Once the DLL has loaded, a fault in its initialization
is not a reason to retry the dependency with a different load order. `icu` and `dmsynth` can also
call Microsoft's `vcruntime140`, even with a complete redistributable installed.

Patch 0156 adds three objects to `winecrt0`. Each contains calls compiled with `-fno-builtin` and
is selected only for the ARM64EC links that need it. The linker must keep the `#__wine_ec_*`
definitions listed in the archive index, not the undecorated weak aliases. Keeping the objects
separate avoids pulling C++ handlers and extra memory functions into `vcruntime140_1`. None of
these functions runs. The 32-bit and plain ARM64 builds do not need exit thunks.

## Checks with patch 0156

- Before stripping, `scripts/build-finewine-runtime.sh` checks the four DLLs' `vcruntime140.dll`
  import thunks. `scripts/build-steam-bridge.sh` checks **all** imports in `steam.exe`. The four
  rebuilt DLLs passed with the same imported names as in runtime 3.5.1. This does not cover
  `lsteamclient.dll`'s separate `ucrtbase!memmove` thunk; `ucrtbase` stays Wine's here.
- In two copies of the same mixed prefix, the PR 173 `steam.exe` faulted at `msvcp140.dll+0`
  with the shipped Wine DLLs and ran `cmd.exe /d /c ver` with the rebuilt ones. Both loaded native
  `vcruntime140` and built-in `msvcp140`.
- App-level check with `--steam-run run` on separate copies of an existing mixed prefix: the
  installed 3.5.1 app exited 5 at `msvcp140.dll+0`. A local app with the rebuilt helper, `ntdll`
  and four DLLs started the bootstrapper and produced an on-screen launcher window with the
  prefix default (DXMT), explicit DXMT and DXVK. No manual DLL replacement in the prefix was
  needed. Window ownership and size were checked, not the contents or gameplay.
- In that offline check, `run` skipped Steam client initialization in the helper because
  `SteamGameId` was unset. With the Mac Steam client library deliberately unavailable,
  `waitforexitandrun` stopped at that step before starting the bootstrapper.
- Two live Steam launches used `waitforexitandrun` with the default backend (DXMT) and cloned
  prefixes. The local build included the PR 173 helper, `ntdll` with patch 0155 and the four
  DLLs rebuilt with 0156. Both runs loaded native `vcruntime140` and built-in `msvcp140` without
  the fault at `msvcp140.dll+0`.
  - **First run:** No launcher window or Steam API initialization was observed within 100 seconds.
    A macOS request for access to the Downloads folder was still pending when the test stopped.
    That may explain the delay, but the logs do not establish that the launcher was waiting on it.
  - **Retest:** macOS granted Downloads access 13.7 seconds after the launch request. At 21.5 seconds
    an on-screen launcher window was confirmed to belong to the test prefix. By 24.8 seconds the
    launcher had logged `Steam API initialized`. The window stayed on screen for 18 seconds
    before the test stopped the prefix without starting the game.
- To repeat the x64 string-copy test, set `FINEWINE_TEST_VCRUNTIME140` to a trusted local copy of
  Microsoft's x64 or x64-compatible ARM64X `vcruntime140.dll` when running
  `scripts/test-finewine-runtime.sh`, or run
  `bash tests/runtime/mixed-vcruntime.sh <runtime-dir> <path-to-vcruntime140.dll>`. Only the
  temporary test prefix forces this pair. Before the patch `LoadLibrary` failed with error 998;
  afterwards the probe verified both DLLs and printed `mixed-vcruntime: ok`. The probe also
  passed with the four rebuilt DLLs and the stock 3.5.1 `ntdll` (without patch 0155).
