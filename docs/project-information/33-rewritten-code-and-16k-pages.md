# Code a program rewrites, and 16K pages

Status on 2026-11-23: **fixed in the emulator (FEX patches 0013 and 0014), tested for x64 and
32-bit programs.** Found through issue 128: the HoYo launcher crashed when a second game that was
already on the disk was located.

> [!NOTE]
> **Status (2026-12-10):** FEX 0013 and 0014 were carried over to FEX-2612 unchanged
> ([53-fex-2612-update.md](53-fex-2612-update.md)); `FEX_SMCGRANULE` still works.

## What was wrong

Some programs generate machine code while they run: a script engine, a regular-expression
compiler, a .NET or Java runtime. They write the code into memory that is both writable and
executable, run it, and later write other code to the same place. On an x86 processor that is
all there is to it. An emulator translates code once and keeps the translation, so it has to
find out when the code it translated has been replaced.

FEX finds out by taking the write permission off a page it has translated code from. The
program's next write to that page faults, FEX drops the page's translations, and makes the page
writable again.

FEX does this for one 4K page at a time, which is the page size Windows programs see. The Mac
can only change the permission of one of its own pages, and those are 16K: four 4K pages. Wine
gives such a host page every permission any of its four pages has. Two things followed:

- Taking the write permission off one 4K page did nothing while a neighbour in the same 16K
  page was writable. Inside a block of generated code the neighbours are always writable. The
  write went through without a fault and the old translation kept running.
- Making one 4K page writable again made all four writable, so the other three lost their trap
  while their translations were kept.

The result is a program that runs code it has since replaced. What happens next depends on the
two pieces of code; usually a crash a little later, in a place that has nothing to do with the
cause.

## How it showed up

In the HoYo launcher (issue 128): locating a first game worked, locating a second one closed
the launcher. The launcher passes the folder dialog a start folder once a game is linked, and
on that path it runs a regular expression. Qt compiles regular expressions to machine code
(PCRE2's compiler). The second expression's code was written where an earlier one's had been,
the earlier one's translation ran, came back with the stack pointer 0x110 bytes off, and
returned to address 0.

Nothing in the launcher's or FineWine's logs said so. The launcher writes no record of its own
for this crash, and the fault could not be delivered as a Windows exception (the stack was
already wrong), so the process just ended. It was found by running the same launcher version in
a scratch prefix, driving its page through Chromium's developer port (no mouse involved), and
reading the launcher's stack at the fault: the last return address was in PCRE2's function
that calls generated code.

The crash happened before any dialog was shown, with Wine's own folder dialog as well as with
the Mac's panels (page 32).

## What changed

**Traps cover whole host pages** (`patches/fex/0014`, `Source/Windows/Common/InvalidationTracker`).
The unit is 16K when Wine says the host is macOS, and 4K as before otherwise.

- A page is trapped together with the rest of its host page.
- A write fault drops the translations of the whole host page and gives all of its trapped
  pages their write permission back.
- When any memory becomes writable, the translations from the rest of the host pages it
  starts and ends in are dropped, because those pages can be written without a fault from then
  on.
- Writable code that shares a host page with ordinary writable data cannot be trapped at all:
  the data keeps the host page writable. FEX looks for this at the first and last host page
  of a writable code range (the host pages in between belong to the range alone) and, where it
  finds it, checks the code's bytes before each run instead. That is slower, and applies to
  at most 16K at each end of such a range.

**The check before each run works for x64 programs** (`patches/fex/0013`). FEX already had that
check (its `SMCChecks=full` setting, and one block of Mono's), but on the x64 build the handler
that drops a changed block was not marked as running inside the emulator. Wine then reported the
handler's own memory calls back to the emulator while it held a lock, the report asked for the
same lock, and the program hung the first time checked code changed. The 32-bit build was not
affected.

## Switches

- `FEX_SMCGRANULE=4096` puts the 4K unit back (the old behaviour), to rule this change in or out.
  Any power of two from 4096 to 65536 is accepted.
- `FEX_SMCCHECKS=full` checks every block before each run. Slow; for finding a fault only. It
  used to hang x64 programs and no longer does.

## Tests

`tests/runtime/code-rewrite-silent.c`, run by `scripts/test-finewine-runtime.sh` for x64, for
x64 with every block checked, and for 32-bit. Small functions are called, rewritten in place
with no call that would tell anyone, and called again:

| Case | What it covers |
|---|---|
| alone | One function on a page of a writable block, the launcher's case |
| neighbours | Functions on all pages of two host pages, each rewritten in turn |
| straddling | A function across a 4K and across a 16K boundary, half of it rewritten |
| next to data | Code on a page between pages of ordinary writable data (cannot be trapped) |
| data later | Neighbours read-only at first, made writable afterwards, and read-only again |
| with a thread | Another thread runs code on the next page while this one's is rewritten |

With `FEX_SMCGRANULE=4096` it fails ("3658 of 276443 calls ran old code"); without, it passes.

The launcher itself: with one game linked, "Find Games" for a second game crashed every time
before, and with the 4K unit put back; with the fix it opened the dialog every time, and a
second game was found and linked through a real panel. That was done with the global launcher
(HoYoPlay 1.19.0.382, the reporter's version) and stand-in game folders; the reporter used the
Chinese launcher with real games.

## What it costs

More translations are dropped per write (a 16K page's worth, not a 4K page's), so a program that
rewrites code often translates somewhat more. Nothing was measured as slower; the launcher's
browser engine, which generates code constantly, runs as before. No game was measured.

## Not covered

- Writable code next to writable data is checked before each run only at the edges of a code
  range, found when the code is translated. Memory that becomes writable later drops the
  neighbouring translations, so they are looked at again.
- Other things that rely on 4K permissions (guard pages, write watches) still get the host
  page's combined permission. That is Wine's behaviour and was not changed here.

Both FEX patches are local: FEX does not take AI-written code.

## Fourth bug of the class: 4 KB no-access pieces of a program's image (2026-12-16, runtime patch 0151)

**Symptom.** Silver Palace (Unreal Engine with ACE's protector) exited silently a few seconds after Play, with no window. The log ended with
`NoExec instruction in entry block: 20CCCCCCC` and then `Exception frame is not in stack limits`. It crashed the same way every time; FEX's `FEX_SMCCHECKS=full` made it hang, and `FEX_MULTIBLOCK=0` changed nothing. It worked under patcher 1.x, which ran x64 Wine under Rosetta (4 KB pages).

**Cause.** The protector rebuilds the game's image in memory it allocates at 0x140000000. It keeps each 4 KB piece `PAGE_NOACCESS` until first touched, then decrypts that piece in its exception handler. During C++ start-up (`_initterm`), a `switch` at `0x141821DC0` reads its jump table from `0x141822348`. That piece was still no-access, but it shares a 16 KB host page with two executable pieces, and Wine gives the host page the union of the four protections. So the read succeeded and returned the placeholder `0xCC` bytes. The game then jumped to `0x140000000 + 0xCCCCCCCC` on a stack the protector had switched, and the exception could not be dispatched. The ACE-CORE patches were not involved: no ACE driver runs in that prefix.

**Fix.** Runtime patch 0151, in `ntdll/unix`:
- `virtual.c` maps a host page with no access when it has both a committed no-access piece and an accessible piece, and lies in an image or in the view that holds the program's own image (`Peb->ImageBaseAddress`).
- In `signal_arm64.c`, the SIGSEGV handler works out the faulting load or store's real range (`memory_access_range`). It checks that every 4 KB piece it touches allows the access (`virtual_begin_locked_access`), opens the host page, performs the access with the existing `emulate_memory_access`, and locks the page again.
- An access it cannot perform (an LSE atomic, say) turns the locking off for the process and goes back to the union (`virtual_unlock_locked_pages`).
- `FINEWINE_PRECISE_PAGES=0` turns it off from the start. It is listed under Known Variables in the app.

**Scope.** Only host pages with such a mix are affected, and only inside images and the program's own image. Ordinary allocations (browser engines' guard regions next to busy data) are left alone. A program that never makes 4 KB pieces of its image no-access behaves exactly as before, so Endfield is unaffected unless its protector does the same, in which case it now gets Windows' behaviour.

**Test.** `tests/runtime/precise-pages.c`, in `test-finewine-runtime.sh` step 4c2, run for ARM64 and x64. Also checked by hand with the 32-bit build and with the switch off.

How it was found:
- A temporary register and stack dump in `call_seh_handlers` (ARM64EC) for exceptions that cannot be dispatched.
- A dump of the decrypted code at the return address and of the memory map around it, via `NtQueryVirtualMemory`.
- The game started directly (`SilverPalaceClient-Win64-Shipping.exe SilverPalace`, no launcher) reproduces the crash in seconds.

### After 0151: the freeze (fex patch 0018, runtime patch 0152)

With 0151 Silver Palace no longer crashed at start-up, but it froze a few seconds later: every
thread timed out in `RtlpWaitForCriticalSection` on a section inside `xtajit64.dll`, FEX's
`ThreadCreationMutex`. A diagnostic build that recorded the owner of that lock, and had a waiting
thread read the owner's saved system-call frame from its TEB (suspending it hangs, because FEX's
suspend needs the same lock), showed a lock-order inversion between two FEX locks:

- The game thread handling its own access violation decrypts a code page with `VirtualProtect`.
  FEX's after-notification (`NotifyMemoryProtect`) takes the thread creation lock, then wants the
  code invalidation lock exclusively (`InvalidateIntervalInternal`).
- Other threads were decoding guest code next to that page with the code invalidation lock held
  shared. FEX's executable ranges are only updated after a protection change, so the page was
  still listed as executable but was already no-access: the decoder faulted
  (`DecodeInstructionImpl`), and FEX's fault handler took the thread creation lock for every
  access violation.

fex 0018 reads guest code through `FEXReadGuestCode`. The fault handler moves a fault on that
routine's single load to a failure return before taking any lock, and the decoder treats the
bytes as not executable, which it already handles. The handler also takes the thread creation
lock only for faults on trapped (RWX) code. Runtime 0152 makes the ARM64EC memory wrappers copy
their arguments before notifying FEX. That alone did not cure the freeze, but it removes a fault
that could happen with the lock held.

Two things tried along the way did not help:
- taking FEX's lock only after the system call instead of across it;
- the theory that FEX's own ntdll calls reach the game's x64 hooks. They don't: FEX's `CheckCall`
  ignores hot-patches.

Diagnostic gotchas:
- `thread_local` in xtajit64.dll breaks the process (x18 is zeroed on macOS).
- kernel32 is not loaded when FEX first takes its lock; use ntdll calls only.
- Silver Palace's crash watchdog ends the game right after the first 60 s critical-section timeout.

After these fixes the game gets past the freeze and fails in D3D12: `CreatePlacedResource`
returns E_INVALIDARG for UAV buffers in default heaps created with `CREATE_NOT_ZEROED`
(vkd3d-proton on KosmicKrisp; the pinned vkd3d-proton is upstream master as of 2026-12-16).

That one is not a page-size bug in Wine but the same kind of assumption one layer down, fixed by
vkd3d-proton patch 0015. With `VKD3D_DEBUG=warn` every refused offset was 32K-aligned but not
64K-aligned ("Heap offset 0x48000 not a multiple of resource alignment 0x10000"). The heap's own GPU
address was also only 32K-aligned ("Requested alignment of 10000, but got GPU VA of ...3c8000").
UE5 places resources by aligning GPU addresses to 64K and subtracting the heap's address.
vkd3d-proton already pads and realigns heaps for drivers that don't give 64K-aligned buffer device
addresses, but only for Turnip. KosmicKrisp and MoltenVK hand out Metal buffer addresses, aligned
only to the host page, so 0015 treats them like Turnip.

The failure came and went: a run with an empty vkd3d pipeline cache reproduced it, and later runs
did not. To reproduce, move `vkd3d-proton.cache*` out of the game's Binaries/Win64 folder. With
0015 the same empty-cache run loads the first map without the error. The DWProton tree of
2026-12-14 has nothing for this: it pins the same vkd3d-proton commit and carries no patches for it.

### Entering the world: the fault named the wrong page (fex patch 0019)

With all of the above, Silver Palace reached its world-entry button and then froze for good: the
main thread at 100% of one core, and the debug log filling with millions of
`NoExec instruction in entry block: 144924FFE` / `Passing through exception`, with no protector
`VirtualProtect` in between.

The protector decrypts code a page at a time from its access violation handler, using the address
the violation names. The instruction at `0x144924FFE` begins two bytes before the page boundary,
in a page already decrypted, and runs into `0x144925000`, which was not. Windows names the first
byte it could not fetch (`0x144925000`). FEX named `0x144924FFE`, so the handler found its page
already decrypted, did nothing and resumed, and the same fault came back forever.

FEX's decoder reads a byte it cannot fetch as 0 and reports the instruction as partly decoded at
the first missing byte, using the instruction length. That length was only recorded when decoding
reached its end. When the made-up 0 made decoding stop early (a VEX prefix with no map, `0F 3A`
with no opcode), the length stayed 0. The instruction then counted as not executable at all and
the fault named its first byte. fex 0019 records the bytes read so far as the length in that case.
The 15-byte length limit is not a missing byte and keeps the old report.

**Test.** `tests/runtime/straddle-fault.c`, in `test-finewine-runtime.sh` next to `suspend-spin`.
It places five instructions across a page boundary at every split and makes the second page
no-access; its handler unlocks only the page it is told about. FEX without 0019 fails 6 of the 25
cases (vxorps VEX3 after 1-3 bytes, palignr after 3, pfmul after 2-3), all naming the
instruction's own page; with 0019 all 25 pass.
