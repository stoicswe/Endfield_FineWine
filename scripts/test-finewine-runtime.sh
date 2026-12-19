#!/usr/bin/env bash
# test-finewine-runtime.sh — smoke-test a FineWine runtime built by build-finewine-runtime.sh.
#
# Checks, in a throwaway prefix, that the runtime:
#   1. creates a prefix (wineboot)
#   2. runs a Windows console program and returns its output
#   3. lets a program generate code and run it (tests/runtime/jit.c)
#   4. runs x64 programs through FEX (tests/runtime/x64-hello.c, x64-stress.c), if FEX is installed
#   4a. creates 300 x64 threads that stay alive, quickly (tests/runtime/threads.c)
#   4b. suspends an x64 thread spinning in a tight loop and reads its registers
#      (tests/runtime/suspend-spin.c), and the hang snapshot names where a spinning program is
#      (tests/runtime/hang-target.c, runtime-extras/hang-snapshot)
#   4c. writes a memory log when asked: large allocations with their caller, and totals
#      (tests/runtime/memtrace.c)
#   4c2. enforces 4K no-access pages of a program's image inside 16K host pages
#      (tests/runtime/precise-pages.c)
#   4d. never runs x86 code in its old form after a program rewrote it without notice
#      (tests/runtime/code-rewrite-silent.c)
#   4e. with FINEWINE_TEST_VCRUNTIME140=/path/to/vcruntime140.dll, loads Wine's msvcp140 with
#      Microsoft's local x64 vcruntime140 in a separate prefix (tests/runtime/mixed-vcruntime.sh)
#   5. creates a Vulkan device and renders with Direct3D 12, both through MoltenVK, from ARM64 and
#      x64, with and without DXMT selected (tests/runtime/vulkan-device.c, d3d12-clear.c)
#   5a. builds acceleration structures (in command buffers and on the host), compacts, serializes
#      and reads them back, and traces rays with Vulkan ray queries, from ARM64 and x64
#      (tests/moltenvk/raytracing.c); then runs a ray tracing pipeline (tests/moltenvk/rtpipeline.c),
#      if the runtime's MoltenVK has ray tracing
#   5c. runs DLSS super resolution and frame generation for Direct3D 12 and Vulkan programs as
#      MetalFX (tests/runtime/dlss-d3d12.c, tests/moltenvk/metalfx.c), and checks which GPU ids
#      each layer reports with and without the prefix asking for an NVIDIA GPU
#   5d. checks the pieces of macOS Game Mode: the game loader, and that rendering programs are
#      recognised (whether macOS turns Game Mode on needs a full-screen game, and is not checked)
#   5b. renders with Direct3D 11 through DXMT, from ARM64 and from x64 (tests/runtime/d3d11-clear.c),
#      if DXMT is installed
#   6. repairs TEB accesses made through x18 (tests/runtime/arm64-x18.c)
#      and lets a fault on a thread Wine did not create crash the process instead of hanging it
#      (tests/runtime/native-thread-fault.c)
#   6a. draws Chinese, Japanese and Korean text, and uses each language's code page when asked
#      (tests/runtime/cjk.c); "Lucida Console" is a fixed-pitch Mac font (lucida-console.c)
#   6b. gives the Dock a program's largest icon, drawn as a Mac app icon (tests/runtime/app-icon.c)
#   6c. with FINEWINE_TEST_ACTIVATE=1 (it switches apps three times): switching to a program does
#      not make Wine read the displays again when they have not changed (tests/runtime/idle-window.c)
#   6d. with KosmicKrisp in the runtime and on macOS 26 or later: a Vulkan device and a window
#      through KosmicKrisp, the fall back to MoltenVK, Direct3D 12 through Wine's vkd3d on it, and,
#      with vkd3d-proton in the runtime, what that offers, renders and presents on KosmicKrisp, and
#      whether its minimum and maximum filtering samplers reduce and ExecuteIndirect changes state
#      per command; with a KosmicKrisp that takes FineWine's MetalFX request, the window's MetalFX
#      upscale and DLSS for Vulkan, Wine's vkd3d and vkd3d-proton, and Streamline's DLSS checks
#      with and without the prefix trusting FineWine's nvngx.dll, and swap chains, OpenGL contexts and
#      windows made and destroyed over and over (tests/runtime/vulkan-layered-api.c, d3d12-caps.c,
#      d3d12-dxil-draw.c, d3d12-minmax.c, d3d12-execute-indirect.c, streamline-gates.c,
#      swapchain-churn.c and the tests of 5)
#   6e. shows an overlay while shaders compile: the counter's protocol; what MoltenVK and
#      KosmicKrisp count (tests/moltenvk/shader-activity.c); the overlay over ARM64, x64 and 32-bit
#      windows with injected compiles, its macOS 15 material, none for a console program, on screen
#      over a window partly past the screen's edge
#      (tests/runtime/shader-overlay.c, shader-overlay-driver.m, shader-activity-protocol.c); and with
#      real compiles through DXMT, MoltenVK and KosmicKrisp (tests/runtime/shader-overlay-compile.c)
#   6f. answers message boxes through Mac alerts and draws controls with AppKit, classic and themed
#      (tests/runtime/mac-look.c)
#   6g. answers pop-up menus through Mac menus and keeps menu bars out of windows
#      (tests/runtime/native-menus.c)
#   6h. shows taskbar progress on the Dock icon (and, with FINEWINE_TEST_NOTIFICATIONS=1, a balloon
#      as a notification), and answers task dialogs, SHMessageBoxCheck, message boxes with Help and
#      the colour and font dialogs through the Mac's alerts and panels (tests/runtime/mac-shell.c,
#      mac-dialogs.c)
#   6i. with FINEWINE_LIVE_CONTROLS=1, shows push buttons, check boxes, radio buttons and progress
#      bars as live AppKit controls, and only then (tests/runtime/mac-look.c)
#   7. boots a second prefix with MSync on
# Wine writes .update-timestamp as soon as a prefix is set up; the registry files only appear
# when its server exits, so they are not a usable marker. Some checks show a small window for a few
# seconds (it never takes the focus); no dialogs are shown. Exit status is 0 only if every check passes.
#
# Usage:  scripts/test-finewine-runtime.sh [runtime folder]   (default: build/finewine-runtime)
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
RT="${1:-$REPO/build/finewine-runtime}"
# A full path: the folders put on WINEDLLPATH below are named from it, and Wine does not find
# libraries through a path that starts at the current folder.
[ -d "$RT" ] && RT="$(cd "$RT" && pwd)"
SRC="$REPO/build/finewine-runtime-src"
OBJ="$REPO/build/finewine-runtime-build"
WORK="$(mktemp -d)"
trap 'for p in "$WORK"/pfx*; do [ -d "$p" ] && WINEPREFIX="$p" "$RT/bin/wineserver" -k 2>/dev/null; done; rm -rf "$WORK"' EXIT
BREW="$(command -v brew || echo /opt/homebrew/bin/brew)"
export PATH="$("$BREW" --prefix llvm)/bin:$("$BREW" --prefix lld)/bin:$PATH"
# No crash dialog, no menu entries, no Mono or Gecko download prompts, no debug output.
export WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;winemenubuilder.exe=d;mscoree=d;mshtml=d"
# DXVK writes a cache per program where it is told to, or into the folder it was started in.
export DXVK_STATE_CACHE_PATH="$WORK"
failed=0
pass(){ printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail(){ printf '  \033[31m✗\033[0m %s\n' "$*"; failed=1; }

[ -x "$RT/bin/wine" ] || { echo "no runtime at $RT (run scripts/build-finewine-runtime.sh all)"; exit 2; }
echo "runtime: $RT ($("$RT/bin/wine" --version))"

# Test the ARM64EC exception search from the patched source, not by overflowing
# a live Wine thread's stack. The fixture also bounds a broken search (0155).
if python3 -I "$REPO/tests/test-arm64ec-unwind.py" "$SRC"; then
  pass "ARM64EC exception search stops on a stalled leaf and allows real returns (source test)"
else
  fail "ARM64EC exception search (requires the patched Wine tree in $SRC)"
fi

# Exercise the exit thunk checker without a local LLVM installation or a native DLL.
if python3 -I "$REPO/tests/test-arm64ec-thunks.py" >"$WORK/thunks.log" 2>&1; then
  pass "ARM64EC exit thunk checker detects missing thunks and unreadable input"
else
  fail "ARM64EC exit thunk checker"; tail -n 20 "$WORK/thunks.log"
fi

export WINEPREFIX="$WORK/pfx1"
if "$RT/bin/wine" wineboot --init </dev/null >"$WORK/boot.log" 2>&1 && [ -f "$WINEPREFIX/.update-timestamp" ]; then
  pass "creates a prefix"
else fail "wineboot failed (see below)"; tail -n 5 "$WORK/boot.log"; fi

out="$("$RT/bin/wine" cmd /c echo finewine-ok </dev/null 2>/dev/null)"
case "$out" in *finewine-ok*) pass "runs a Windows console program" ;; *) fail "cmd /c echo printed: $out" ;; esac

# Runtime patch 0118: a refusal by macOS (EPERM, as from privacy for Documents) is written to
# <prefix>/.finewine-privacy-refused for FineWine. A file marked unchangeable refuses being
# opened for writing with the same EPERM, on any Mac.
mkdir -p "$WORK/refused" && : > "$WORK/refused/locked.txt" && chflags uchg "$WORK/refused/locked.txt"
rm -f "$WINEPREFIX/.finewine-privacy-refused"
"$RT/bin/wine" cmd /c "echo x>Z:$(printf '%s' "$WORK/refused/locked.txt" | tr '/' '\\')" </dev/null >/dev/null 2>&1
"$RT/bin/wineserver" -w 2>/dev/null
chflags nouchg "$WORK/refused/locked.txt"
if grep -q '/refused/locked.txt$' "$WINEPREFIX/.finewine-privacy-refused" 2>/dev/null; then
  pass "a file macOS refuses is reported to FineWine"
else
  fail "no report of the refused file in .finewine-privacy-refused"
fi
rm -f "$WINEPREFIX/.finewine-privacy-refused"

if [ -d "$SRC/include" ] && "$RT/bin/winegcc" -b aarch64-windows -I"$SRC/include" -I"$SRC/include/msvcrt" \
     -I"$OBJ/include" -L"$RT/lib/wine/aarch64-windows" -mconsole -o "$WORK/jit.exe" "$REPO/tests/runtime/jit.c" \
     >"$WORK/jit-build.log" 2>&1; then
  out="$("$RT/bin/wine" "$WORK/jit.exe" </dev/null 2>/dev/null)"
  case "$out" in *"jit: ok"*) pass "generated code runs (written then executable, writable and executable, rewritten in place)" ;;
    *) fail "generated code did not run:"; echo "$out" | tail -n 4 ;; esac
else
  fail "could not build tests/runtime/jit.c (needs the Wine source and build trees in build/)"; tail -n 3 "$WORK/jit-build.log"
fi
if [ -d "$SRC/include" ] && "$RT/bin/winegcc" -b aarch64-windows -I"$SRC/include" -I"$SRC/include/msvcrt" \
     -I"$OBJ/include" -L"$RT/lib/wine/aarch64-windows" -mconsole -o "$WORK/x18.exe" "$REPO/tests/runtime/arm64-x18.c" \
     >"$WORK/x18-build.log" 2>&1; then
  out="$("$RT/bin/wine" "$WORK/x18.exe" </dev/null 2>/dev/null | tr -d '\r')"
  case "$out" in *"arm64-x18: ok"*) pass "ARM64 code that uses x18 for the TEB is repaired" ;;
    *) fail "x18 repair:"; echo "$out" | grep -v ': ok$' | tail -n 5 ;; esac
else
  fail "could not build tests/runtime/arm64-x18.c"; tail -n 3 "$WORK/x18-build.log"
fi

# A fault on a thread Wine did not create (the Cocoa main thread; the threads macOS starts for
# GCD, Metal and Core Audio) crashes the process with a crash report instead of leaving it
# spinning at full CPU (runtime patch 0101). A library put into a console program writes to
# address 16 after 3 s on a thread of its own, then on the main thread. No GPU work.
if /usr/bin/clang -O1 -dynamiclib -o "$WORK/native-thread-fault.dylib" "$REPO/tests/runtime/native-thread-fault.c" \
     >"$WORK/ntf-build.log" 2>&1; then
  bad=""
  for on in thread main; do
    # DYLD_INSERT_LIBRARIES is set inside perl: macOS drops DYLD_ variables on the way into the
    # system's perl. 139: ended by SIGSEGV; 142: still running at the time limit.
    NATIVEFAULT="ping" NATIVEFAULT_ON="$on" perl -e '$ENV{DYLD_INSERT_LIBRARIES}=shift; alarm 20; exec @ARGV' \
      "$WORK/native-thread-fault.dylib" "$RT/bin/wine" ping -n 30 127.0.0.1 </dev/null >"$WORK/ntf-$on.log" 2>&1
    st=$?
    pkill -9 -f "ping -n 30 127.0.0.1" 2>/dev/null
    if [ "$st" != 139 ]; then bad="$bad $on(exit status $st)"
    elif ! grep -aq 'not a Windows thread' "$WORK/ntf-$on.log"; then bad="$bad $on(crashed before Wine's handler saw it)"; fi
  done
  if [ -z "$bad" ]; then pass "a fault on a thread Wine did not create crashes the process, not hangs it (native thread, main thread)"
  else fail "a fault on a thread Wine did not create:$bad"; fi
else
  fail "could not build tests/runtime/native-thread-fault.c"; tail -n 3 "$WORK/ntf-build.log"
fi

# Run this opt-in check even if the other x64 tests would be skipped.
if [ -n "${FINEWINE_TEST_VCRUNTIME140:-}" ]; then
  if bash "$REPO/tests/runtime/mixed-vcruntime.sh" "$RT" "$FINEWINE_TEST_VCRUNTIME140"; then
    pass "x64: Wine's msvcp140 loads and copies a string with native vcruntime140"
  else
    fail "x64: builtin msvcp140 with native vcruntime140"
  fi
else
  echo "  - mixed VC++ check skipped: set FINEWINE_TEST_VCRUNTIME140 to Microsoft's local x64 vcruntime140.dll"
fi

# x64 programs, translated by FEX. Needs FEX in the runtime (scripts/build-fex.sh) and the
# llvm-mingw compiler it downloads, to build the two x64 test programs.
MINGW="$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang"
if [ ! -f "$RT/lib/wine/aarch64-windows/xtajit64.dll.winestub" ]; then
  echo "  - x64 checks skipped: FEX is not installed in this runtime (scripts/build-fex.sh all)"
elif [ ! -x "$MINGW" ]; then
  echo "  - x64 checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  if "$MINGW" -O1 -o "$WORK/x64-hello.exe" "$REPO/tests/runtime/x64-hello.c" >"$WORK/x64-build.log" 2>&1 \
     && "$MINGW" -O1 -o "$WORK/x64-stress.exe" "$REPO/tests/runtime/x64-stress.c" >>"$WORK/x64-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/x64-hello.exe" </dev/null 2>/dev/null)"
    case "$out" in *"hello from x64: sum=500500"*) pass "runs an x64 program through FEX" ;;
      *) fail "x64 hello printed: $out" ;; esac
    out="$("$RT/bin/wine" "$WORK/x64-stress.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"x64-stress: ok"*) pass "x64 under FEX: threads, floating point, exceptions, generated code, timers, files, shared data page" ;;
      *) fail "x64 stress test:"; echo "$out" | grep -v ': ok$' | tail -n 6 ;; esac
  else
    fail "could not build the x64 test programs"; tail -n 3 "$WORK/x64-build.log"
  fi
  # GNU ld lays out MinGW's CRT and .refptr tables differently from llvm-mingw's lld.
  if command -v x86_64-w64-mingw32-gcc >/dev/null; then
    if x86_64-w64-mingw32-gcc -O1 -s -Wl,--image-base,0x600000,--disable-dynamicbase,--disable-reloc-section \
        -o "$WORK/fixed-x64.exe" "$REPO/tests/runtime/fixed-x64.c" >"$WORK/fixed-x64-build.log" 2>&1; then
      if out=$("$RT/bin/wine" "$WORK/fixed-x64.exe" </dev/null 2>"$WORK/fixed-x64.log") && [[ "$out" == *"fixed-x64: ok"* ]]; then
        pass "fixed low x64 MinGW image: TLS, constructors, ordinary data and destructors"
      else
        fail "fixed low x64 image: $out"; tail -n 3 "$WORK/fixed-x64.log"
      fi
    else
      fail "could not build tests/runtime/fixed-x64.c"; tail -n 3 "$WORK/fixed-x64-build.log"
    fi
  else
    echo "  - fixed low x64 image skipped: no x86_64-w64-mingw32-gcc"
  fi
  # Memory handed back and taken again reads as zeroes, 4K page by 4K page, though the Mac's
  # pages are 16K. Chromium's JavaScript engine crashes without it.
  MINGWA="$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang"
  if "$MINGW" -O1 -o "$WORK/decommit-x64.exe" "$REPO/tests/runtime/decommit.c" >"$WORK/decommit-build.log" 2>&1 \
     && "$MINGWA" -O1 -o "$WORK/decommit-arm64.exe" "$REPO/tests/runtime/decommit.c" >>"$WORK/decommit-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/decommit-arm64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/decommit-x64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "decommit: ok|decommit: ok") pass "decommitted memory reads as zeroes when committed again, down to single 4K pages: ARM64 and x64" ;;
      *) fail "decommitted memory kept its contents (ARM64: '$one', x64: '$two')" ;; esac
  else
    fail "could not build tests/runtime/decommit.c"; tail -n 3 "$WORK/decommit-build.log"
  fi
  if "$MINGW" -O1 -o "$WORK/precise-pages-x64.exe" "$REPO/tests/runtime/precise-pages.c" >"$WORK/precise-pages-build.log" 2>&1 \
     && "$MINGWA" -O1 -o "$WORK/precise-pages-arm64.exe" "$REPO/tests/runtime/precise-pages.c" >>"$WORK/precise-pages-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/precise-pages-arm64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/precise-pages-x64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "precise-pages: ok|precise-pages: ok") pass "a 4K no-access page of a program's image faults inside a 16K host page; its neighbours keep working: ARM64 and x64" ;;
      *) fail "4K no-access pages of an image are not enforced (ARM64: '$one', x64: '$two')" ;; esac
  else
    fail "could not build tests/runtime/precise-pages.c"; tail -n 3 "$WORK/precise-pages-build.log"
  fi
  # Each x64 thread gets an emulator stack above 4 GB, past macOS's own mappings. Finding room
  # for it stepped over those 64K at a time: 300 threads took 420 seconds, with all other memory
  # calls of the program waiting (a game's loading screen). Now well under a second.
  if "$MINGW" -O1 -o "$WORK/threads.exe" "$REPO/tests/runtime/threads.c" >"$WORK/threads-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/threads.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "threads: ok "*) pass "x64: 300 threads alive at once start quickly (${out#threads: ok } ms)" ;;
      *) fail "creating many x64 threads is slow or fails: $out" ;; esac
  else
    fail "could not build tests/runtime/threads.c"; tail -n 3 "$WORK/threads-build.log"
  fi
  # A garbage collector suspends every thread and reads its registers. FEX looked for a suspend
  # request only at block starts and unconditional jumps back, so a thread spinning in a loop that
  # ends in a conditional jump could never be suspended and the collector waited forever
  # (Genshin Impact on its warning screen). patches/fex/0004.
  if "$MINGW" -O1 -o "$WORK/suspend-spin.exe" "$REPO/tests/runtime/suspend-spin.c" >"$WORK/suspend-spin-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/suspend-spin.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "suspend-spin: ok "*) pass "x64: a thread spinning in a tight loop can be suspended and its registers read" ;;
      *) fail "suspending a spinning x64 thread hangs or fails: $out" ;; esac
  else
    fail "could not build tests/runtime/suspend-spin.c"; tail -n 3 "$WORK/suspend-spin-build.log"
  fi
  # An instruction that begins in executable memory and runs into a page that is not must name
  # that page in its access violation, as Windows does: protectors decrypt the page it names.
  # FEX named the instruction's start when the decode stopped early, and Silver Palace faulted on
  # one instruction forever entering its world. patches/fex/0019.
  if "$MINGW" -O1 -o "$WORK/straddle-fault.exe" "$REPO/tests/runtime/straddle-fault.c" >"$WORK/straddle-fault-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/straddle-fault.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "straddle-fault: ok "*) pass "x64: an instruction running into a no-access page names that page" ;;
      *) fail "an x64 instruction across a page boundary names the wrong address: $out" ;; esac
  else
    fail "could not build tests/runtime/straddle-fault.c"; tail -n 3 "$WORK/straddle-fault-build.log"
  fi
  # The hang snapshot (runtime-extras/hang-snapshot, scripts/capture-hang.sh) names the code a
  # frozen x64 program is spinning in, which macOS's sample cannot. Its target spins in
  # hang_spin, called by hang_middle and hang_outer, while three threads wait: the snapshot must
  # put the main thread, and only it, among the busy threads, with those three names; show each
  # sample with the memory a register points to (the target's "HANGSTAT" structure); and write
  # out the loop's whole code: hang_step is a leaf (no unwind entry), hang_middle is in the table.
  # Version 3: each sample's SSE registers (the loop keeps 1234.5 in one across a call), the
  # functions the loop calls even when no sample lands in them (hang_report, on a branch never
  # taken), and memory asked for with --mem through an exported pointer.
  SNAPSHOT="$RT/lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe"
  if [ ! -f "$SNAPSHOT" ]; then
    echo "  - hang snapshot check skipped: not in this runtime (scripts/build-hang-snapshot.sh)"
  elif "$MINGW" -O1 -o "$WORK/hang-target.exe" "$REPO/tests/runtime/hang-target.c" >"$WORK/hang-target-build.log" 2>&1; then
    ( "$RT/bin/wine" "$WORK/hang-target.exe" </dev/null >"$WORK/hang-target.out" 2>/dev/null & )
    for _ in $(seq 1 100); do grep -q spinning "$WORK/hang-target.out" 2>/dev/null && break; sleep 0.2; done
    "$RT/bin/wine" "$SNAPSHOT" --samples 10 --interval 50 --mem 'hang-target.exe!hang_state_ptr,0:32' hang-target.exe </dev/null 2>/dev/null | tr -d '\r' >"$WORK/hang-snapshot.txt"
    "$RT/bin/wine" taskkill /f /im hang-target.exe >/dev/null 2>&1
    busy="$(sed -n '/^==== threads that look busy/,/^==== threads that could not/p' "$WORK/hang-snapshot.txt")"
    nbusy="$(printf '%s\n' "$busy" | grep -c '^-- thread ' || true)"
    if [ "$nbusy" = 1 ] && printf '%s\n' "$busy" | grep -q 'RIP  hang-target.exe+0x[0-9a-f]* (hang_spin+' \
       && printf '%s\n' "$busy" | grep -q 'ret hang-target.exe+0x[0-9a-f]* (hang_middle+' \
       && printf '%s\n' "$busy" | grep -q 'ret hang-target.exe+0x[0-9a-f]* (hang_outer+' \
       && printf '%s\n' "$busy" | grep -q '^   sample 10  RIP hang-target.exe' \
       && printf '%s\n' "$busy" | grep -q '48414e4753544154' \
       && printf '%s\n' "$busy" | grep -q '^     mxcsr [0-9a-f]\{8\} (round ' \
       && printf '%s\n' "$busy" | grep -q '^     xmm[0-9]* .* floats 1234.5 ' \
       && grep -q '^-- hang-target.exe+0x[0-9a-f]* (hang_report+0x0), .*called by hang-target.exe+0x[0-9a-f]* (hang_spin+0x0)' "$WORK/hang-snapshot.txt" \
       && sed -n '/^==== memory asked for/,/^==== threads waiting/p' "$WORK/hang-snapshot.txt" | grep -q '^      +010 as floats: 0.5 0 1234.5' \
       && grep -q '^-- hang-target.exe+0x[0-9a-f]*,.* bytes (no unwind entry (a leaf function)' "$WORK/hang-snapshot.txt" \
       && grep -q '^-- hang-target.exe+0x[0-9a-f]* (hang_middle+0x0), 0x[0-9a-f]* bytes (from the unwind table)' "$WORK/hang-snapshot.txt"; then
      pass "hang snapshot: names the x64 loop a frozen program spins in (hang_spin <- hang_middle <- hang_outer), leaves waiting threads out, and writes out each sample's memory and SSE registers, the loop's whole function, what it calls, and memory asked for with --mem"
    else
      fail "hang snapshot did not find the spinning thread ($nbusy busy threads):"; head -n 30 "$WORK/hang-snapshot.txt"
    fi
  else
    fail "could not build tests/runtime/hang-target.c"; tail -n 3 "$WORK/hang-target-build.log"
  fi
  # A program that reads through its own memory (anti-cheat does) must not turn FEX's lookup
  # tables (272 MB a thread) or Wine's ARM64EC code map (4 GB) into real memory; Arknights:
  # Endfield reached 40 GB. Both are now committed as they are used. patches/fex/0005, runtime 0035.
  if "$MINGW" -O1 -o "$WORK/scan-memory.exe" "$REPO/tests/runtime/scan-memory.c" >"$WORK/scan-memory-build.log" 2>&1; then
    mkdir -p "$WORK/scan-memory"
    out="$(FINEWINE_MEMORY_TRACE="$WORK/scan-memory" "$RT/bin/wine" "$WORK/scan-memory.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    mb="$(cat "$WORK/scan-memory"/scan-memory-*.log 2>/dev/null | sed -n 's/.*totals footprint=\([0-9]*\).*/\1/p' | tail -n 1)"
    case "$out" in "scan-memory: ok "*)
      if [ -n "$mb" ] && [ "$mb" -lt 1000 ]; then pass "x64: reading through all committed memory with 16 threads alive costs ${mb} MB"
      else fail "x64: reading through all committed memory grew the program to ${mb:-?} MB"; fi ;;
      *) fail "the memory scan test failed: $out" ;; esac
  else
    fail "could not build tests/runtime/scan-memory.c"; tail -n 3 "$WORK/scan-memory-build.log"
  fi
  # Wine's ARM64EC code map is committed a page at a time as it is read (runtime patch 0035).
  # Threads that read the same new page at once must all get through: the first version failed
  # every thread but the first with an access violation.
  if "$MINGW" -O1 -o "$WORK/code-map-race.exe" "$REPO/tests/runtime/code-map-race.c" >"$WORK/code-map-race-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/code-map-race.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "code-map-race: ok "*) pass "x64: 16 threads jumping into new code at the same moment all run it" ;;
      *) fail "threads entering new code together crash or hang: $out" ;; esac
  else
    fail "could not build tests/runtime/code-map-race.c"; tail -n 3 "$WORK/code-map-race-build.log"
  fi
  # Threads starting while others exit: an exiting thread freed its lookup tables before taking
  # them off FEX's list of ranges to commit on a fault, and could take a new thread's tables off
  # it instead; that thread then hung in exception handling. patches/fex/0009. The program is
  # given 60 seconds (it needs about one).
  if "$MINGW" -O1 -o "$WORK/thread-churn.exe" "$REPO/tests/runtime/thread-churn.c" >"$WORK/thread-churn-build.log" 2>&1; then
    ( "$RT/bin/wine" "$WORK/thread-churn.exe" </dev/null >"$WORK/thread-churn.out" 2>/dev/null ) & churn=$!
    n=0; while kill -0 "$churn" 2>/dev/null && [ "$n" -lt 120 ]; do sleep 0.5; n=$((n+1)); done
    if kill -0 "$churn" 2>/dev/null; then
      pkill -f "$WORK/thread-churn.exe" 2>/dev/null; wait "$churn" 2>/dev/null
      fail "x64: threads starting while others exit hang"
    else
      out="$(tr -d '\r' <"$WORK/thread-churn.out" | tail -n 1)"
      case "$out" in "thread-churn: ok "*) pass "x64: ${out#thread-churn: ok } short threads start while others exit" ;;
        *) fail "short x64 threads: $out" ;; esac
    fi
  else
    fail "could not build tests/runtime/thread-churn.c"; tail -n 3 "$WORK/thread-churn-build.log"
  fi
  # Code that is rewritten, protected and rewritten, or freed and replaced must never run in its
  # old form on any thread, with FEX's usual record of cached blocks and with the compact one
  # (FEX_COMPACTBLOCKRECORDS=1, patches/fex/0008).
  if "$MINGW" -O1 -o "$WORK/code-rewrite.exe" "$REPO/tests/runtime/code-rewrite.c" >"$WORK/code-rewrite-build.log" 2>&1; then
    out="$(FEX_COMPACTBLOCKRECORDS=0 "$RT/bin/wine" "$WORK/code-rewrite.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    out2="$(FEX_COMPACTBLOCKRECORDS=1 "$RT/bin/wine" "$WORK/code-rewrite.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out|$out2" in "code-rewrite: ok "*"|code-rewrite: ok "*) pass "x64: rewritten and replaced code never runs in its old form on 8 threads (usual and compact block records)" ;;
      *) fail "x64 code rewriting: usual records: $out; compact records: $out2" ;; esac
  else
    fail "could not build tests/runtime/code-rewrite.c"; tail -n 3 "$WORK/code-rewrite-build.log"
  fi
  # Code rewritten without a word to anyone, as a regular-expression or script compiler does,
  # must not run in its old form either: the emulator has to notice the write. It traps writes
  # a host page (16K) at a time (patches/fex/0014), and checks code it cannot trap before each
  # run (0013). x64 and, where the toolchain has it, 32-bit; also with every block checked.
  MINGW32_CRS="$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang"
  if "$MINGW" -O1 -o "$WORK/code-rewrite-silent.exe" "$REPO/tests/runtime/code-rewrite-silent.c" >"$WORK/code-rewrite-silent-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/code-rewrite-silent.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    out2="$(FEX_SMCCHECKS=full "$RT/bin/wine" "$WORK/code-rewrite-silent.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    out3="code-rewrite-silent: ok (no 32-bit)"
    if [ -x "$MINGW32_CRS" ] && [ -f "$RT/lib/wine/aarch64-windows/xtajit.dll" ] \
       && "$MINGW32_CRS" -O1 -o "$WORK/code-rewrite-silent-32.exe" "$REPO/tests/runtime/code-rewrite-silent.c" >>"$WORK/code-rewrite-silent-build.log" 2>&1; then
      out3="$("$RT/bin/wine" "$WORK/code-rewrite-silent-32.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    fi
    case "$out|$out2|$out3" in "code-rewrite-silent: ok "*"|code-rewrite-silent: ok "*"|code-rewrite-silent: ok "*)
        pass "x64 and 32-bit: code rewritten in place without notice never runs in its old form (trapped by host page, checked where it cannot be trapped)" ;;
      *) fail "silent code rewriting: x64: '$out'; x64 with every block checked: '$out2'; 32-bit: '$out3'" ;; esac
  else
    fail "could not build tests/runtime/code-rewrite-silent.c"; tail -n 3 "$WORK/code-rewrite-silent-build.log"
  fi
  # Honkai: Star Rail's two start-up workarounds (runtime patch 0057): the first connection is
  # refused and the first signature-catalogue lookup succeeds, for StarRail.exe or when asked
  # for by FINEWINE_STARRAIL_WORKAROUNDS=1, and not otherwise.
  if "$MINGW" -O1 -o "$WORK/starrail-start.exe" "$REPO/tests/runtime/starrail-start.c" -lws2_32 -lwintrust >"$WORK/starrail-build.log" 2>&1 \
     && cp "$WORK/starrail-start.exe" "$WORK/StarRail.exe"; then
    a="$(FINEWINE_STARRAIL_WORKAROUNDS=1 "$RT/bin/wine" "$WORK/starrail-start.exe" on </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    b="$("$RT/bin/wine" "$WORK/starrail-start.exe" off </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    c="$("$RT/bin/wine" "$WORK/StarRail.exe" on </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    d="$(FINEWINE_STARRAIL_WORKAROUNDS=0 "$RT/bin/wine" "$WORK/StarRail.exe" off </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$a|$b|$c|$d" in "starrail-start: on ok|starrail-start: off ok|starrail-start: on ok|starrail-start: off ok")
        pass "Star Rail start-up workarounds: on for StarRail.exe and when asked for, off for other programs and when switched off" ;;
      *) fail "Star Rail start-up workarounds: asked for: '$a'; another program: '$b'; StarRail.exe: '$c'; switched off: '$d'" ;; esac
  else
    fail "could not build tests/runtime/starrail-start.c"; tail -n 3 "$WORK/starrail-build.log"
  fi
  # Proton's compatibility switches (runtime patch 0058): each changes what a program sees
  # when it is set and nothing when it is not, for ARM64, x64 and 32-bit programs. The x64 and
  # 32-bit runs also check that the emulator reports the processors Wine does (FEX patch 0015).
  MINGW32_CS="$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang"
  MINGWA_CS="$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang"
  if "$MINGW" -O1 -o "$WORK/compat-x64.exe" "$REPO/tests/runtime/compat-switches.c" -lws2_32 >"$WORK/compat-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -o "$WORK/compat-arm64.exe" "$REPO/tests/runtime/compat-switches.c" -lws2_32 >>"$WORK/compat-build.log" 2>&1; then
    [ -x "$MINGW32_CS" ] && "$MINGW32_CS" -O1 -o "$WORK/compat-x86.exe" "$REPO/tests/runtime/compat-switches.c" -lws2_32 >>"$WORK/compat-build.log" 2>&1
    host_cpus="$(sysctl -n hw.ncpu)"
    bad=""
    for arch in arm64 x64 x86; do
      [ -f "$WORK/compat-$arch.exe" ] || continue
      top=1; [ "$arch" = x86 ] && top=-1
      off="$("$RT/bin/wine" "$WORK/compat-$arch.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      on="$(WINE_HEAP_ZERO_MEMORY=1 WINE_HEAP_DELAY_FREE=1 WINE_HEAP_TOP_DOWN=1 FINEWINE_HIDE_WINE_EXPORTS=1 WINE_CPU_TOPOLOGY=2 \
            WINE_RAM_REPORTING_BIAS=1024 WINE_DISABLE_SFN=1 WINE_BLOCK_HOSTS='example.invalid;finewine-blocked.test' \
            "$RT/bin/wine" "$WORK/compat-$arch.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      ram_off="$(printf '%s' "$off" | sed -n 's/.* ram=\([0-9]*\) .*/\1/p')"
      ram_on="$(printf '%s' "$on" | sed -n 's/.* ram=\([0-9]*\) .*/\1/p')"
      case "$off" in "compat: zero=0 delay=0 topdown="*" hidden=0 cpus=$host_cpus ram="*" sfn=1 blocked=0") ;; *) bad="$bad $arch without: '$off';" ;; esac
      case "$on" in "compat: zero=1 delay=1 topdown=$top hidden=1 cpus=2 ram="*" sfn=0 blocked=1") ;; *) bad="$bad $arch with: '$on';" ;; esac
      [ -n "$ram_off" ] && [ -n "$ram_on" ] && [ "$((ram_off - ram_on))" = 1024 ] || bad="$bad $arch memory: $ram_off then $ram_on;"
    done
    if [ -z "$bad" ]; then pass "Proton's compatibility switches change what ARM64, x64 and 32-bit programs see, and nothing when unset; the processor count is the Mac's"
    else fail "compatibility switches:$bad"; fi
  else
    fail "could not build tests/runtime/compat-switches.c"; tail -n 3 "$WORK/compat-build.log"
  fi
  # The single-game cases from Proton's Wine (runtime patch 0059) apply to their game and to
  # nothing else: one of them, GDI+'s measure of a lone line break, with its Steam id and without.
  if "$MINGW" -O1 -o "$WORK/game-cases.exe" "$REPO/tests/runtime/game-cases.c" -lgdiplus -lgdi32 >"$WORK/game-cases-build.log" 2>&1; then
    with_id="$(SteamGameId=882710 "$RT/bin/wine" "$WORK/game-cases.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    without="$("$RT/bin/wine" "$WORK/game-cases.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    w1="$(printf '%s' "$with_id" | sed -n 's/^game-cases: width=\([0-9]*\)$/\1/p')"
    w0="$(printf '%s' "$without" | sed -n 's/^game-cases: width=\([0-9]*\)$/\1/p')"
    if [ -n "$w1" ] && [ -n "$w0" ] && [ "$w1" -gt "$w0" ]; then
      pass "a single-game case from Proton's Wine applies with the game's Steam id and not without (a line break is $w1 wide, not $w0)"
    else fail "single-game cases: with the id '$with_id', without '$without'"; fi
  else
    fail "could not build tests/runtime/game-cases.c"; tail -n 3 "$WORK/game-cases-build.log"
  fi
  # Proton's DEATH STRANDING 2 throttle (runtime patch 0119): INetworkListManager::GetConnectivity
  # sleeps a millisecond per call with the game's Steam id, and answers at once without it.
  if "$MINGW" -O1 -o "$WORK/connectivity-throttle.exe" "$REPO/tests/runtime/connectivity-throttle.c" -lole32 -luuid >"$WORK/connectivity-build.log" 2>&1; then
    with_id="$(SteamGameId=3280350 "$RT/bin/wine" "$WORK/connectivity-throttle.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    without="$("$RT/bin/wine" "$WORK/connectivity-throttle.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    m1="$(printf '%s' "$with_id" | sed -n 's/^connectivity: calls=200 ms=\([0-9]*\) hr=0 .*/\1/p')"
    m0="$(printf '%s' "$without" | sed -n 's/^connectivity: calls=200 ms=\([0-9]*\) hr=0 .*/\1/p')"
    if [ -n "$m1" ] && [ -n "$m0" ] && [ "$m1" -ge 200 ] && [ "$m0" -lt 100 ]; then
      pass "GetConnectivity is throttled for DEATH STRANDING 2 only (200 calls: $m1 ms with its Steam id, $m0 ms without)"
    else fail "DEATH STRANDING 2 throttle: with the id '$with_id', without '$without'"; fi
  else
    fail "could not build tests/runtime/connectivity-throttle.c"; tail -n 3 "$WORK/connectivity-build.log"
  fi
  # Proton's command-line switches for named Chromium programs (runtime patch 0120): a copy of the
  # test as "8Bit Fiesta Steam\nw.exe" gets --disable_direct_composition=1 on both CreateProcess
  # paths, a plain nw.exe does not.
  if "$MINGW" -O1 -municode -o "$WORK/cmdline-additions-x64.exe" "$REPO/tests/runtime/command-line-additions.c" >"$WORK/cmdline-additions-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -municode -o "$WORK/cmdline-additions-arm64.exe" "$REPO/tests/runtime/command-line-additions.c" >>"$WORK/cmdline-additions-build.log" 2>&1; then
    bad=""
    for arch in arm64 x64; do
      got="$("$RT/bin/wine" "$WORK/cmdline-additions-$arch.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      [ "$got" = "cmdline-additions: named=1 cmdline=1 other=0" ] || bad="$bad $arch: '$got';"
    done
    if [ -z "$bad" ]; then pass "Proton's command-line switches reach a named program on both CreateProcess paths and no other (ARM64, x64)"
    else fail "command-line additions:$bad"; fi
  else
    fail "could not build tests/runtime/command-line-additions.c"; tail -n 3 "$WORK/cmdline-additions-build.log"
  fi
  # Proton's H.264 decoder cases (runtime patch 0121): Phantom Blade Zero's id turns off the
  # decoder's Direct3D 11 output, nothing else does.
  if "$MINGW" -O1 -o "$WORK/h264-game-cases.exe" "$REPO/tests/runtime/h264-game-cases.c" -lole32 -lmfplat -lmfuuid >"$WORK/h264-cases-build.log" 2>&1; then
    with_id="$(SteamGameId=4115450 "$RT/bin/wine" "$WORK/h264-game-cases.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    without="$("$RT/bin/wine" "$WORK/h264-game-cases.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    if [ "$with_id" = "h264-cases: d3d11aware=0" ] && [ "$without" = "h264-cases: d3d11aware=1" ]; then
      pass "the H.264 decoder offers Direct3D 11 output except to Phantom Blade Zero (Proton's case)"
    else fail "H.264 decoder cases: with the id '$with_id', without '$without'"; fi
  else
    fail "could not build tests/runtime/h264-game-cases.c"; tail -n 3 "$WORK/h264-cases-build.log"
  fi
  # Proton's WINE_IGNORE_STARTUP_SHOW_WINDOW (runtime patch 0122): a program started minimised
  # stays minimised without it and is not with it.
  if "$MINGW" -O1 -municode -o "$WORK/startup-show-x64.exe" "$REPO/tests/runtime/startup-show-window.c" >"$WORK/startup-show-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -municode -o "$WORK/startup-show-arm64.exe" "$REPO/tests/runtime/startup-show-window.c" >>"$WORK/startup-show-build.log" 2>&1; then
    bad=""
    for arch in arm64 x64; do
      off="$("$RT/bin/wine" "$WORK/startup-show-$arch.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      on="$(WINE_IGNORE_STARTUP_SHOW_WINDOW=1 "$RT/bin/wine" "$WORK/startup-show-$arch.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      [ "$off" = "startup-show: iconic=1" ] && [ "$on" = "startup-show: iconic=0" ] || bad="$bad $arch: '$off' then '$on';"
    done
    if [ -z "$bad" ]; then pass "WINE_IGNORE_STARTUP_SHOW_WINDOW ignores the start-up show state, and only when set (ARM64, x64)"
    else fail "WINE_IGNORE_STARTUP_SHOW_WINDOW:$bad"; fi
  else
    fail "could not build tests/runtime/startup-show-window.c"; tail -n 3 "$WORK/startup-show-build.log"
  fi
  # Proton's Steam-library root case (runtime patch 0123): Z:\ is a mount point, except when the
  # Steam game is installed on that volume.
  if "$MINGW" -O1 -o "$WORK/library-root.exe" "$REPO/tests/runtime/library-root.c" >"$WORK/library-root-build.log" 2>&1; then
    off="$("$RT/bin/wine" "$WORK/library-root.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    on="$(STEAM_COMPAT_INSTALL_PATH=/ "$RT/bin/wine" "$WORK/library-root.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    if [ "$off" = "library-root: reparse=1" ] && [ "$on" = "library-root: reparse=0" ]; then
      pass "the root of a Steam game's volume is not reported as a mount point; other volume roots are"
    else fail "Steam library root: without '$off', with '$on'"; fi
  else
    fail "could not build tests/runtime/library-root.c"; tail -n 3 "$WORK/library-root-build.log"
  fi
  # A thread that waits for a critical section whose owner joins it ends (runtime patch 0126,
  # The Division's quit hang); a waiter whose owner waits for another thread is left alone.
  if "$MINGW" -O1 -o "$WORK/join-deadlock-x64.exe" "$REPO/tests/runtime/join-deadlock.c" >"$WORK/join-deadlock-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -o "$WORK/join-deadlock-arm64.exe" "$REPO/tests/runtime/join-deadlock.c" >>"$WORK/join-deadlock-build.log" 2>&1; then
    bad=""
    for arch in x64 arm64; do
      join="$("$RT/bin/wine" "$WORK/join-deadlock-$arch.exe" join </dev/null 2>/dev/null | tr -d '\r' | grep '^join-deadlock:' | tail -n 1)"
      other="$("$RT/bin/wine" "$WORK/join-deadlock-$arch.exe" other </dev/null 2>/dev/null | tr -d '\r' | grep '^join-deadlock:' | tail -n 1)"
      [ "$join" = "join-deadlock: ended=1 code=0" ] && [ "$other" = "join-deadlock: other got=1 code=7" ] \
        || bad="$bad $arch: '$join', '$other';"
    done
    if [ -z "$bad" ]; then pass "a thread joined by the owner of the lock it waits for ends; other lock waiters do not (x64, ARM64)"
    else fail "join deadlock:$bad"; fi
  else
    fail "could not build tests/runtime/join-deadlock.c"; tail -n 3 "$WORK/join-deadlock-build.log"
  fi
  # A builtin DLL loaded from a program's folder with a search limited to that folder finds its
  # own imports in system32 (runtime patch 0127: The Division's d3dcompiler_47 needs wined3d,
  # without which it turns Direct3D 12 off).
  if "$MINGW" -O1 -o "$WORK/builtin-import-search-x64.exe" "$REPO/tests/runtime/builtin-import-search.c" >"$WORK/builtin-import-search-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -o "$WORK/builtin-import-search-arm64.exe" "$REPO/tests/runtime/builtin-import-search.c" >>"$WORK/builtin-import-search-build.log" 2>&1; then
    bad=""
    for arch in x64 arm64; do
      rm -rf "$WORK/builtin-import-search-$arch"
      out="$("$RT/bin/wine" "$WORK/builtin-import-search-$arch.exe" "Z:$WORK/builtin-import-search-$arch" </dev/null 2>/dev/null | tr -d '\r' | grep '^builtin-import-search:' | tail -n 1)"
      [ "$out" = "builtin-import-search: loaded=1 compile=1" ] || bad="$bad $arch: '$out';"
    done
    if [ -z "$bad" ]; then pass "a builtin loaded from a program's folder finds its imports in system32 (x64, ARM64)"
    else fail "builtin import search:$bad"; fi
  else
    fail "could not build tests/runtime/builtin-import-search.c"; tail -n 3 "$WORK/builtin-import-search-build.log"
  fi
  # Media playback (runtime patch 0060): Media Foundation's source reader decodes AAC audio, and
  # H.264 video when a clip can be made, through the runtime's GStreamer and macOS's own decoders,
  # for ARM64 and x64 programs. The sound is made with macOS's say and afconvert; the clip
  # needs ffmpeg (Homebrew's) to be made, and is skipped without it.
  if [ -f "$RT/lib/wine/aarch64-unix/winegstreamer.so" ] \
     && "$MINGW" -O1 -municode -o "$WORK/media-x64.exe" "$REPO/tests/runtime/media.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >"$WORK/media-build.log" 2>&1 \
     && "$MINGWA_CS" -O1 -municode -o "$WORK/media-arm64.exe" "$REPO/tests/runtime/media.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >>"$WORK/media-build.log" 2>&1; then
    say -o "$WORK/voice.aiff" "FineWine media test" >/dev/null 2>&1 && afconvert -f m4af -d aac "$WORK/voice.aiff" "$WORK/voice.m4a" >/dev/null 2>&1 || true
    clip=""
    if command -v ffmpeg >/dev/null 2>&1 && [ -f "$WORK/voice.m4a" ] \
       && ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=30 -i "$WORK/voice.m4a" -t 2 -c:v h264_videotoolbox -b:v 400k \
            -pix_fmt yuv420p -c:a copy -shortest "$WORK/clip.mp4" >/dev/null 2>&1; then clip="$WORK/clip.mp4"; fi
    bad=""
    for arch in arm64 x64; do
      if [ -f "$WORK/voice.m4a" ]; then
        out="$("$RT/bin/wine" "$WORK/media-$arch.exe" "Z:$WORK/voice.m4a" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
        case "$out" in "media: audio=0 "*|"media: FAILED"*|"") bad="$bad $arch sound: '$out';" ;; "media: audio="*) ;; *) bad="$bad $arch sound: '$out';" ;; esac
      else bad="$bad no sound file could be made;"; fi
      if [ -n "$clip" ]; then
        out="$("$RT/bin/wine" "$WORK/media-$arch.exe" "Z:$clip" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
        case "$out" in "media: audio=0 "*) bad="$bad $arch clip: '$out';" ;; "media: audio="*" video=320x240 115200") ;; *) bad="$bad $arch clip: '$out';" ;; esac
      fi
    done
    what="AAC sound"; [ -n "$clip" ] && what="AAC sound and H.264 video"
    if [ -z "$bad" ]; then pass "media playback: $what decoded through Media Foundation, ARM64 and x64"
    else fail "media playback:$bad"; fi
    # The media source's video samples carry 2D buffers, as on Windows (runtime patch 0067;
    # Metal Gear Solid: Peace Walker crashed asking for one).
    if [ -n "$clip" ] \
       && "$MINGW" -O1 -municode -o "$WORK/media2d-x64.exe" "$REPO/tests/runtime/media-2d-buffer.c" -lmfplat -lmfuuid -lole32 >"$WORK/media2d-build.log" 2>&1 \
       && "$MINGWA_CS" -O1 -municode -o "$WORK/media2d-arm64.exe" "$REPO/tests/runtime/media-2d-buffer.c" -lmfplat -lmfuuid -lole32 >>"$WORK/media2d-build.log" 2>&1; then
      bad=""
      for arch in arm64 x64; do
        for fmt in nv12 i420; do
          out="$("$RT/bin/wine" "$WORK/media2d-$arch.exe" "Z:$clip" $fmt </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
          case "$out" in "media-2d-buffer: ok $fmt 320x240 "*) ;; *) bad="$bad $arch $fmt: '$out';" ;; esac
        done
      done
      if [ -z "$bad" ]; then pass "media source video samples carry 2D buffers (NV12 and I420), ARM64 and x64"
      else fail "media source 2D buffers:$bad"; fi
    elif [ -n "$clip" ]; then
      fail "could not build tests/runtime/media-2d-buffer.c"; tail -n 3 "$WORK/media2d-build.log"
    fi
    # Windows Media and WebM (FFmpeg through GStreamer's libav plugin, ASF through asfdemux):
    # WMV2 video with WMA2 sound in an ASF file and VP9 video with Opus sound in a WebM file, read
    # through Media Foundation's source reader; the WMV also through Windows Media's synchronous
    # reader (IWMSyncReader, older games' cutscenes), and its compressed samples through the WMV
    # and WMA decoder DMOs (a game's own DirectShow graph, as in Nioh), for ARM64 and x64 programs.
    # The clips are made with ffmpeg (Homebrew's), and the check is skipped without it. Each run
    # has a time limit: a stalled pipeline would otherwise wait in ReadSample for ever.
    if [ -f "$RT/lib/gstreamer-1.0/libgstlibav.dylib" ] && command -v ffmpeg >/dev/null 2>&1 \
       && "$MINGW" -O1 -municode -o "$WORK/media-wm-x64.exe" "$REPO/tests/runtime/media-wm.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >"$WORK/media-wm-build.log" 2>&1 \
       && "$MINGWA_CS" -O1 -municode -o "$WORK/media-wm-arm64.exe" "$REPO/tests/runtime/media-wm.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >>"$WORK/media-wm-build.log" 2>&1; then
      ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=30 -f lavfi -i sine=frequency=440:sample_rate=44100 -t 2 \
          -pix_fmt yuv420p -c:v wmv2 -b:v 400k -c:a wmav2 -b:a 96k -ac 2 "$WORK/clip.wmv" >/dev/null 2>&1 || true
      ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=30 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 2 \
          -pix_fmt yuv420p -c:v libvpx-vp9 -b:v 400k -deadline realtime -cpu-used 8 -c:a libopus -b:a 96k "$WORK/clip.webm" >/dev/null 2>&1 || true
      # perl's alarm stands in for `timeout`, which macOS does not have.
      wm(){ perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$WORK/media-wm-$1.exe" "$2" "Z:$3" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
            pkill -f "media-wm-$1.exe" 2>/dev/null || true; }
      bad=""
      for arch in arm64 x64; do
        for clip in "$WORK/clip.wmv" "$WORK/clip.webm"; do
          [ -f "$clip" ] || { bad="$bad no ${clip##*.} clip could be made;"; continue; }
          out="$(wm "$arch" mf "$clip")"
          case "$out" in "media-wm: mf audio=0 "*) bad="$bad $arch ${clip##*.}: '$out';" ;; "media-wm: mf audio="*" video=320x240 115200") ;; *) bad="$bad $arch ${clip##*.}: '$out';" ;; esac
        done
        if [ -f "$WORK/clip.wmv" ]; then
          out="$(wm "$arch" wmsync "$WORK/clip.wmv")"
          case "$out" in "media-wm: wmsync audio=0 "*|*" 0") bad="$bad $arch wmsync: '$out';" ;; "media-wm: wmsync audio="*" video=320x240 "*) ;; *) bad="$bad $arch wmsync: '$out';" ;; esac
          out="$(wm "$arch" dmo "$WORK/clip.wmv")"
          case "$out" in "media-wm: dmo audio=0 "*) bad="$bad $arch dmo: '$out';" ;; "media-wm: dmo audio="*" video=320x240 115200") ;; *) bad="$bad $arch dmo: '$out';" ;; esac
        fi
      done
      if [ -z "$bad" ]; then pass "media playback: WMV2/WMA2 (ASF) and VP9/Opus (WebM) decoded through Media Foundation, the WMV through IWMSyncReader and through the WMV and WMA decoder DMOs, ARM64 and x64"
      else fail "Windows Media and WebM playback:$bad"; fi
      # VP9 declarations (runtime patch 0083): a VP9 decoder MFT found by MFTEnumEx, the .webm and
      # .mkv byte stream handler keys and video/webm in MFGetSupportedMimeTypes, raw VP9 and VP8
      # frames (IVF) through the decoder, ARM64 and x64. Opening the .webm by its path is also
      # checked, but that worked before 0083 (the resolver falls back to the GStreamer handler).
      # 32-bit programs must find no VP9 decoder: there wg_transform decoders give no frames yet.
      if "$MINGW" -O1 -municode -o "$WORK/media-vp9-x64.exe" "$REPO/tests/runtime/media-vp9.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 -ladvapi32 >"$WORK/media-vp9-build.log" 2>&1 \
         && "$MINGWA_CS" -O1 -municode -o "$WORK/media-vp9-arm64.exe" "$REPO/tests/runtime/media-vp9.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 -ladvapi32 >>"$WORK/media-vp9-build.log" 2>&1; then
        [ -x "$MINGW32_CS" ] && "$MINGW32_CS" -O1 -municode -o "$WORK/media-vp9-x86.exe" "$REPO/tests/runtime/media-vp9.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 -ladvapi32 >>"$WORK/media-vp9-build.log" 2>&1
        [ -f "$WORK/clip.webm" ] && ffmpeg -loglevel error -y -i "$WORK/clip.webm" -c:v copy -an -f ivf "$WORK/clip.ivf" >/dev/null 2>&1 || true
        ffmpeg -loglevel error -y -f lavfi -i testsrc=size=320x240:rate=30 -t 2 -c:v libvpx -b:v 300k -f ivf "$WORK/clip-vp8.ivf" >/dev/null 2>&1 || true
        bad=""
        [ -f "$WORK/clip.webm" ] && [ -f "$WORK/clip.ivf" ] && [ -f "$WORK/clip-vp8.ivf" ] || bad=" no webm/ivf clip could be made (libvpx or libopus missing in ffmpeg?);"
        if [ -z "$bad" ]; then
          for arch in arm64 x64; do
            out="$(perl -e 'alarm 120; exec @ARGV' "$RT/bin/wine" "$WORK/media-vp9-$arch.exe" "Z:$WORK/clip.webm" "Z:$WORK/clip.ivf" "Z:$WORK/clip-vp8.ivf" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
            pkill -f "media-vp9-$arch.exe" 2>/dev/null || true
            case "$out" in "media-vp9: ok mft=MSVPx webm=I420 frame=320x240 "*" vp8=320x240 "*) ;; *) bad="$bad $arch: '$out';" ;; esac
          done
          if [ -f "$WORK/media-vp9-x86.exe" ]; then
            out="$(perl -e 'alarm 120; exec @ARGV' "$RT/bin/wine" "$WORK/media-vp9-x86.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
            pkill -f "media-vp9-x86.exe" 2>/dev/null || true
            case "$out" in "media-vp9: FAILED MFTEnumEx found no VP90 decoder"*) ;; *) bad="$bad x86 (should find no decoder): '$out';" ;; esac
          fi
        fi
        if [ -z "$bad" ]; then pass "VP9: Media Foundation lists a VP9 decoder (CLSID_MSVPxDecoder) and .webm/.mkv handlers, and VP9 and VP8 frames decode through it, ARM64 and x64; 32-bit programs find none"
        else fail "VP9 decoder and .webm handler:$bad"; fi
      else
        fail "could not build tests/runtime/media-vp9.c"; tail -n 3 "$WORK/media-vp9-build.log"
      fi
    elif [ ! -f "$RT/lib/gstreamer-1.0/libgstlibav.dylib" ]; then
      printf '  - %s\n' "Windows Media and WebM playback: this runtime has no FFmpeg (GStreamer's libav plugin), not checked"
    elif ! command -v ffmpeg >/dev/null 2>&1; then
      printf '  - %s\n' "Windows Media and WebM playback: no ffmpeg to make the clips with, not checked"
    else
      fail "could not build tests/runtime/media-wm.c"; tail -n 3 "$WORK/media-wm-build.log"
    fi
    # Ogg (GStreamer's oggdemux, vorbisdec and theoradec, on libogg, libvorbis and libtheora): a
    # .ogg with Vorbis sound and a .ogv with Theora video and Vorbis sound, read through Media
    # Foundation's source reader for ARM64 and x64 programs. Homebrew's ffmpeg has no Theora
    # encoder (no libtheora, no libvorbis), so tests/runtime/make-ogg.c makes both files on the
    # Mac with the GStreamer of build/finewine-deps, whose vorbis and theora plugins carry the
    # encoders; the check is skipped without that folder. Its GStreamer registry is a file of
    # its own in $WORK, so the user's is not touched.
    # The deps folder is looked for where build-finewine-deps.sh puts it, BUILD_DIR included.
    # media-wm.c is built again under other names so the pkill patterns stay apart from the
    # Windows Media block's.
    OGG_DEPS="${BUILD_DIR:-$REPO/build}/finewine-deps"
    if [ -f "$RT/lib/gstreamer-1.0/libgstogg.dylib" ] && [ -f "$RT/lib/gstreamer-1.0/libgstvorbis.dylib" ] \
       && [ -f "$RT/lib/gstreamer-1.0/libgsttheora.dylib" ]; then
      if [ -f "$OGG_DEPS/lib/gstreamer-1.0/libgsttheora.dylib" ] && command -v pkg-config >/dev/null 2>&1 \
         && /usr/bin/clang -O1 -o "$WORK/make-ogg" "$REPO/tests/runtime/make-ogg.c" \
              $(PKG_CONFIG_LIBDIR="$OGG_DEPS/lib/pkgconfig" PKG_CONFIG_PATH= pkg-config --cflags --libs gstreamer-1.0 gstreamer-app-1.0) \
              -Wl,-rpath,"$OGG_DEPS/lib" >"$WORK/make-ogg-build.log" 2>&1 \
         && "$MINGW" -O1 -municode -o "$WORK/media-ogg-x64.exe" "$REPO/tests/runtime/media-wm.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >>"$WORK/make-ogg-build.log" 2>&1 \
         && "$MINGWA_CS" -O1 -municode -o "$WORK/media-ogg-arm64.exe" "$REPO/tests/runtime/media-wm.c" -lmfplat -lmfreadwrite -lmfuuid -lole32 >>"$WORK/make-ogg-build.log" 2>&1; then
        bad=""
        if ! GST_REGISTRY_1_0="$WORK/make-ogg-registry.bin" GST_PLUGIN_SYSTEM_PATH_1_0="$OGG_DEPS/lib/gstreamer-1.0" GST_PLUGIN_PATH_1_0= \
               perl -e 'alarm 120; exec @ARGV' "$WORK/make-ogg" "$WORK/clip.ogg" "$WORK/clip.ogv" 2>/dev/null | grep -q '^make-ogg: ok'; then
          bad=" make-ogg could not make the files;"
        else
          # perl's alarm stands in for `timeout`, which macOS does not have.
          og(){ perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$WORK/media-ogg-$1.exe" mf "Z:$2" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
                pkill -f "media-ogg-$1.exe" 2>/dev/null || true; }
          for arch in arm64 x64; do
            out="$(og "$arch" "$WORK/clip.ogg")"
            case "$out" in "media-wm: mf audio=0 "*) bad="$bad $arch ogg: '$out';" ;; "media-wm: mf audio="*" video=0x0 0") ;; *) bad="$bad $arch ogg: '$out';" ;; esac
            out="$(og "$arch" "$WORK/clip.ogv")"
            case "$out" in "media-wm: mf audio=0 "*) bad="$bad $arch ogv: '$out';" ;; "media-wm: mf audio="*" video=320x240 115200") ;; *) bad="$bad $arch ogv: '$out';" ;; esac
          done
        fi
        if [ -z "$bad" ]; then pass "media playback: Vorbis (.ogg) and Theora with Vorbis (.ogv) decoded through Media Foundation, ARM64 and x64"
        else fail "Ogg playback:$bad"; fi
      elif [ ! -f "$OGG_DEPS/lib/gstreamer-1.0/libgsttheora.dylib" ]; then
        printf '  - %s\n' "Ogg playback: no finewine-deps with Theora in ${BUILD_DIR:-build} to make the files with, not checked"
      elif ! command -v pkg-config >/dev/null 2>&1; then
        printf '  - %s\n' "Ogg playback: no pkg-config to build tests/runtime/make-ogg.c with, not checked"
      else
        fail "could not build tests/runtime/make-ogg.c or media-wm.c"; tail -n 3 "$WORK/make-ogg-build.log"
      fi
    else
      printf '  - %s\n' "Ogg playback: this runtime has no Ogg, Vorbis or Theora plugins, not checked"
    fi
  elif [ ! -f "$RT/lib/wine/aarch64-unix/winegstreamer.so" ]; then
    printf '  - %s\n' "media playback: this runtime has no GStreamer, not checked"
  else
    fail "could not build tests/runtime/media.c"; tail -n 3 "$WORK/media-build.log"
  fi
  # Keys with a Chinese input method selected (runtime patch 0061): an input-method keyboard
  # layout must not turn a game's keys into VK_PROCESSKEY unless the input method takes them.
  # Run without a display driver in a prefix of its own, so the Mac's input sources are never
  # touched: with the Chinese layout every key must arrive as it is, with and without
  # TranslateMessage, with the input method closed and with the window detached from it.
  if "$MINGW" -O1 -o "$WORK/ime-keys.exe" "$REPO/tests/runtime/ime-keys.c" -limm32 >"$WORK/ime-keys-build.log" 2>&1; then
    ( export WINEPREFIX="$WORK/ime-prefix"
      "$RT/bin/wine" wineboot -i </dev/null >/dev/null 2>&1
      "$RT/bin/wine" reg add 'HKCU\Software\Wine\Drivers' /v Graphics /d null /f </dev/null >/dev/null 2>&1
      "$RT/bin/wineserver" -w
      for mode in plain notranslate closed detached; do
        "$RT/bin/wine" "$WORK/ime-keys.exe" 00000804 "$mode" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
      done
      "$RT/bin/wineserver" -k ) > "$WORK/ime-keys.txt" 2>&1
    bad="$(grep -v 'got: D57 \(C77 \)\{0,1\}U57 D41 \(C61 \)\{0,1\}U41  first-keydown=57$' "$WORK/ime-keys.txt" || true)"
    if [ "$(grep -c 'first-keydown=57' "$WORK/ime-keys.txt")" = 4 ] && [ -z "$bad" ]; then
      pass "with a Chinese input-method layout, keys reach a program as they are unless the input method takes them"
    else fail "keys with a Chinese input-method layout:"; cat "$WORK/ime-keys.txt" | head -n 4; fi
  else
    fail "could not build tests/runtime/ime-keys.c"; tail -n 3 "$WORK/ime-keys-build.log"
  fi
  # Ending a kill-on-close job in which a process holds the only handle to an ended process
  # further down the job's list (runtime patch 0141): wineserver used to read freed memory and
  # stop on an assertion, ending every program in the prefix (a force-quit game started by the
  # HoYoverse launcher). In a prefix of its own, with freed memory scribbled so the old bug
  # always shows; built for ARM64 so it does not need FEX.
  if "${MINGW%x86_64-w64-mingw32-clang}aarch64-w64-mingw32-clang" -O1 -municode -o "$WORK/job-terminate.exe" \
       "$REPO/tests/runtime/job-terminate.c" >"$WORK/job-terminate-build.log" 2>&1; then
    ( export WINEPREFIX="$WORK/job-prefix" MallocScribble=1
      "$RT/bin/wine" wineboot -i </dev/null >/dev/null 2>&1
      "$RT/bin/wine" reg add 'HKCU\Software\Wine\Drivers' /v Graphics /d null /f </dev/null >/dev/null 2>&1
      "$RT/bin/wineserver" -w
      "$RT/bin/wine" "$WORK/job-terminate.exe" </dev/null 2>&1 | tr -d '\r' | grep -a 'job-terminate\|Assertion'
      "$RT/bin/wineserver" -k ) > "$WORK/job-terminate.txt" 2>&1
    if grep -q '^job-terminate: ok$' "$WORK/job-terminate.txt" && ! grep -q 'Assertion' "$WORK/job-terminate.txt"; then
      pass "ending a job keeps wineserver running when its processes hold the last handles to each other"
    else fail "ending a job:"; head -n 4 "$WORK/job-terminate.txt"; fi
  else
    fail "could not build tests/runtime/job-terminate.c"; tail -n 3 "$WORK/job-terminate-build.log"
  fi
  # Concurrent FlushProcessWriteBuffers, an OVERLAPPED whose status crosses 16 bytes, and a
  # timer set as far ahead as it goes (runtime patch 0062), as x64 and 32-bit programs.
  if "$MINGW" -O1 -o "$WORK/flush-buffers-x64.exe" "$REPO/tests/runtime/flush-buffers.c" >"$WORK/flush-buffers-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/flush-buffers-x86.exe" "$REPO/tests/runtime/flush-buffers.c" >>"$WORK/flush-buffers-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/flush-buffers-x64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/flush-buffers-x86.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "flush-buffers: ok"*"|flush-buffers: ok"*) pass "concurrent FlushProcessWriteBuffers, an OVERLAPPED across 16 bytes and far timers: x64 and 32-bit" ;;
      *) fail "flush-buffers (x64: '$one', 32-bit: '$two')" ;; esac
  else
    fail "could not build tests/runtime/flush-buffers.c"; tail -n 3 "$WORK/flush-buffers-build.log"
  fi
  # The x86 features FEX offers (runtime patch 0092: the CPU's ARM features from macOS): SSE4.2,
  # POPCNT, AES and PCLMULQDQ are reported and give the known answers, x64 and 32-bit.
  if "$MINGW" -O1 -o "$WORK/x86-features-x64.exe" "$REPO/tests/runtime/x86-features.c" >"$WORK/x86-features-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/x86-features-x86.exe" "$REPO/tests/runtime/x86-features.c" >>"$WORK/x86-features-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/x86-features-x64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/x86-features-x86.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "x86-features: ok"*"|x86-features: ok"*) pass "x86 programs see SSE4.2, POPCNT, AES and PCLMULQDQ, and they compute correctly: x64 and 32-bit" ;;
      *) fail "x86 features (x64: '$one', 32-bit: '$two')" ;; esac
  else
    fail "could not build tests/runtime/x86-features.c"; tail -n 3 "$WORK/x86-features-build.log"
  fi
  # The prefix setting "Hide the hypervisor flag" (FEX_HIDEHYPERVISORBIT=1) hides the bit and
  # the hypervisor leaves from 0x40000000 (FEX patch 0016); without it both name FEX.
  if "$MINGW" -O1 -o "$WORK/cpu-identity-x64.exe" "$REPO/tests/runtime/cpu-identity.c" >"$WORK/cpu-identity-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/cpu-identity-x86.exe" "$REPO/tests/runtime/cpu-identity.c" >>"$WORK/cpu-identity-build.log" 2>&1; then
    got=""
    for exe in cpu-identity-x64 cpu-identity-x86; do
      got="$got $(FEX_HIDEHYPERVISORBIT=1 "$RT/bin/wine" "$WORK/$exe.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 | sed 's/^cpu-identity: //')"
      got="$got/$(FEX_HIDEHYPERVISORBIT=0 "$RT/bin/wine" "$WORK/$exe.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 | sed 's/^cpu-identity: //')"
    done
    if [ "$got" = " hidden/shown FEXIFEXIEMU hidden/shown FEXIFEXIEMU" ]; then pass "\"Hide the hypervisor flag\" hides the bit and the hypervisor leaves; without it both name FEX: x64 and 32-bit"
    else fail "hypervisor identity (hidden/shown, x64 then 32-bit):$got"; fi
  else
    fail "could not build tests/runtime/cpu-identity.c"; tail -n 3 "$WORK/cpu-identity-build.log"
  fi
  # x64 debug registers are kept per thread and read back as on Windows (runtime patch 0094):
  # copy protection writes them and checks.
  if "$MINGW" -O1 -o "$WORK/debug-registers.exe" "$REPO/tests/runtime/debug-registers.c" >"$WORK/debug-registers-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/debug-registers.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"debug-registers: ok"*) pass "x64 debug registers are kept per thread and read back, in exception contexts too" ;;
      *) fail "debug registers: $(printf '%s' "$out" | tail -n 3 | tr '\n' ' ')" ;; esac
  else
    fail "could not build tests/runtime/debug-registers.c"; tail -n 3 "$WORK/debug-registers-build.log"
  fi
  # The prefix setting "Faster x87 maths" (FEX_X87REDUCEDPRECISION=1): x87 arithmetic is done
  # with 80 bits without it and with 64 with it, for x64 and 32-bit programs.
  if "$MINGW" -O1 -o "$WORK/x87p-x64.exe" "$REPO/tests/runtime/x87-precision.c" >"$WORK/x87p-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/x87p-x86.exe" "$REPO/tests/runtime/x87-precision.c" >>"$WORK/x87p-build.log" 2>&1; then
    got=""
    for exe in x87p-x64 x87p-x86; do
      got="$got $("$RT/bin/wine" "$WORK/$exe.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 | sed 's/^x87-precision: //')"
      got="$got/$(FEX_X87REDUCEDPRECISION=1 "$RT/bin/wine" "$WORK/$exe.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 | sed 's/^x87-precision: //')"
    done
    if [ "$got" = " 80/64 80/64" ]; then pass "x87 arithmetic has 80 bits, and 64 with \"Faster x87 maths\": x64 and 32-bit"
    else fail "x87 precision (plain/reduced, x64 then 32-bit):$got"; fi
  else
    fail "could not build tests/runtime/x87-precision.c"; tail -n 3 "$WORK/x87p-build.log"
  fi
  # IPv4 options on a dual-stack IPv6 socket (runtime patch 0063), and the switch that turns that off.
  if "$MINGW" -O1 -o "$WORK/dualstack-sockopt.exe" "$REPO/tests/runtime/dualstack-sockopt.c" -lws2_32 >"$WORK/dualstack-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/dualstack-sockopt.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$(FINEWINE_DUALSTACK_IPV4_OPTIONS=0 "$RT/bin/wine" "$WORK/dualstack-sockopt.exe" off </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "dualstack-sockopt: ok|dualstack-sockopt: ok (switched off)") pass "IP_TTL, IP_DONTFRAGMENT, IP_MULTICAST_TTL/LOOP on a dual-stack IPv6 socket (and the switch)" ;;
      *) fail "dual-stack IPv4 options (on: '$one', off: '$two')" ;; esac
  else
    fail "could not build tests/runtime/dualstack-sockopt.c"; tail -n 3 "$WORK/dualstack-build.log"
  fi
  # CredEnumerateW finds a credential only the prefix's registry has (runtime patch 0064).
  if "$MINGW" -O1 -o "$WORK/cred-enumerate.exe" "$REPO/tests/runtime/cred-enumerate.c" -ladvapi32 >"$WORK/cred-enumerate-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/cred-enumerate.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "cred-enumerate: ok "*) pass "CredEnumerateW finds a registry credential the Mac's keychain does not match (Xbox sign-in)" ;;
      *) fail "CredEnumerateW: '$out'" ;; esac
  else
    fail "could not build tests/runtime/cred-enumerate.c"; tail -n 3 "$WORK/cred-enumerate-build.log"
  fi
  # Functions games and launchers ask for (runtime patch 0065), x64 and 32-bit.
  if "$MINGW" -O1 -o "$WORK/missing-functions.exe" "$REPO/tests/runtime/missing-functions.c" -lcfgmgr32 >"$WORK/missing-functions-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/missing-functions32.exe" "$REPO/tests/runtime/missing-functions.c" -lcfgmgr32 >>"$WORK/missing-functions-build.log" 2>&1; then
    a="$("$RT/bin/wine" "$WORK/missing-functions.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    b="$("$RT/bin/wine" "$WORK/missing-functions32.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$a|$b" in "missing-functions: ok "*"|missing-functions: ok "*) pass "SetThreadIdealProcessorEx, FindPackagesByPackageFamily, GetPointerDevice and CM_DRP_ENUMERATOR_NAME answer as on Windows" ;;
      *) fail "missing functions: x64: '$a'; 32-bit: '$b'" ;; esac
  else
    fail "could not build tests/runtime/missing-functions.c"; tail -n 3 "$WORK/missing-functions-build.log"
  fi
  # IDWriteFontSet::GetMatchingFonts by family (runtime patch 0066): GPUI programs (Zed, the
  # Swofty launcher) found none of their fonts and never opened a window.
  if "$MINGW" -O1 -o "$WORK/dwrite-matching.exe" "$REPO/tests/runtime/dwrite-matching.c" -ldwrite >"$WORK/dwrite-matching-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/dwrite-matching.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"dwrite-matching: ok"*) pass "DirectWrite finds a font set's fonts by family, weight, stretch and style" ;;
      *) fail "dwrite font set matching:"; echo "$out" | tail -n 5 ;; esac
  else
    fail "could not build tests/runtime/dwrite-matching.c"; tail -n 3 "$WORK/dwrite-matching-build.log"
  fi
  # XInputSetState without a controller (runtime patch 0069: rumble is sent from a thread of its own).
  if "$MINGW" -O1 -o "$WORK/xinput-rumble.exe" "$REPO/tests/runtime/xinput-rumble.c" >"$WORK/xinput-rumble-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/xinput-rumble.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"xinput-rumble: ok"*) pass "XInputSetState return codes and rumble thread start-up (no controller needed)" ;;
      *) fail "xinput-rumble printed: $out" ;; esac
  else
    fail "could not build tests/runtime/xinput-rumble.c"; tail -n 3 "$WORK/xinput-rumble-build.log"
  fi
  # A playback stream's period and buffer cover the device's own buffer, also at another rate
  # (runtime patch 0072). Only silence is played.
  if "$MINGW" -O1 -o "$WORK/audio-period.exe" "$REPO/tests/runtime/audio-period.c" -lole32 >"$WORK/audio-period-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/audio-period.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in
      "audio-period: no output device") printf '  - %s\n' "audio period not checked: this Mac has no output device" ;;
      "audio-period: ok rate "*) pass "a playback stream's period and buffer cover the device's buffer ($out)" ;;
      *) fail "audio-period: $out" ;;
    esac
  else
    fail "could not build tests/runtime/audio-period.c"; tail -n 3 "$WORK/audio-period-build.log"
  fi
  # A GPU's 32-bit memory size is MemorySize = min(qwMemorySize, 4 GB - 1), never 0 (runtime
  # patch 0073), and image conversions to 64bppRGBA (0074).
  if "$MINGW" -O1 -o "$WORK/gpu-memory-size.exe" "$REPO/tests/runtime/gpu-memory-size.c" -ladvapi32 -luser32 >"$WORK/gpu-mem-build.log" 2>&1 \
     && "$MINGW" -O1 -o "$WORK/wic-64bpp.exe" "$REPO/tests/runtime/wic-64bpp.c" -lole32 -lwindowscodecs -luuid >>"$WORK/gpu-mem-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/gpu-memory-size.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/wic-64bpp.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one" in "gpu-memory-size: ok"*) pass "a GPU's 32-bit memory size in the registry is its size cut to 32 bits" ;; *) fail "gpu-memory-size: '$one'" ;; esac
    case "$two" in "wic-64bpp: ok"*) pass "image conversions to 64bppRGBA (32bppBGRA, 16bppGray, the support check)" ;; *) fail "wic-64bpp: '$two'" ;; esac
  else
    fail "could not build tests/runtime/gpu-memory-size.c or wic-64bpp.c"; tail -n 3 "$WORK/gpu-mem-build.log"
  fi
  # InternetGetConnectedState answers from a kept result, not a full adapter scan per call (runtime patch 0075).
  if "$MINGW" -O1 -o "$WORK/netstate.exe" "$REPO/tests/runtime/netstate.c" >"$WORK/netstate-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/netstate.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in
      "netstate: ok slow "*) fail "InternetGetConnectedState answer not kept: '$out'" ;;
      "netstate: ok "*) pass "InternetGetConnectedState answers quickly and the same each time, also after a refresh and an unload ($out)" ;;
      *) fail "InternetGetConnectedState: '$out'" ;; esac
  else
    fail "could not build tests/runtime/netstate.c"; tail -n 3 "$WORK/netstate-build.log"
  fi
  # Audio outputs listed through SetupAPI, and XAudio2 opening the one asked for (runtime patches
  # 0078 to 0080). Plays nothing.
  if "$MINGW" -O1 -o "$WORK/audio-endpoints.exe" "$REPO/tests/runtime/audio-endpoints.c" -lole32 -lsetupapi >"$WORK/audio-endpoints-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/audio-endpoints.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in
      "audio-endpoints: no output device") printf '  - %s\n' "audio endpoints not checked: this Mac has no output device" ;;
      "audio-endpoints: ok "*", 0 with a driver container"*) pass "audio outputs are listed through SetupAPI and XAudio2 opens the one named ($out)"; printf '  - %s\n' "USB audio container (patch 0080) not checked: no USB audio device plugged in" ;;
      "audio-endpoints: ok "*) pass "audio outputs are listed through SetupAPI and XAudio2 opens the one named ($out)" ;;
      *) fail "audio-endpoints: $out" ;;
    esac
  else
    fail "could not build tests/runtime/audio-endpoints.c"; tail -n 3 "$WORK/audio-endpoints-build.log"
  fi
  # The emulator commits its own memory in the fault handler, also while translated code runs.
  # Registers, vector registers, flags, the x87 stack and MXCSR must come back unchanged from
  # such a fault: 192 threads each call 2048 fresh functions with all of them loaded.
  if "$MINGW" -O1 -o "$WORK/reg-fault.exe" "$REPO/tests/runtime/reg-fault.c" >"$WORK/reg-fault-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/reg-fault.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "reg-fault: ok "*) pass "x64: registers, flags and float state survive the emulator's commit faults" ;;
      *) fail "x64 state across commit faults: $out" ;; esac
  else
    fail "could not build tests/runtime/reg-fault.c"; tail -n 3 "$WORK/reg-fault-build.log"
  fi
  # FINEWINE_MEMORY_TRACE=<folder> makes each program log its large memory operations, with the
  # modules that asked for them, and totals with its footprint every five seconds (patch 0034).
  if "$MINGW" -O1 -o "$WORK/memtrace.exe" "$REPO/tests/runtime/memtrace.c" >"$WORK/memtrace-build.log" 2>&1; then
    mkdir -p "$WORK/memtrace"
    out="$(FINEWINE_MEMORY_TRACE="$WORK/memtrace" "$RT/bin/wine" "$WORK/memtrace.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    mlog="$(ls "$WORK/memtrace"/memtrace-*.log 2>/dev/null | head -n 1)"
    missing=""
    for want in 'reserve+commit .*size=32.00 .*callers: .*memtrace.exe' 'reset .*size=32.00' 'decommit .*size=32.00' \
                'release .*size=32.00' 'map .*size=16.00' 'unmap .*size=16.00' 'totals footprint=[1-9].* decommit-kept=[0-9]'; do
      [ -n "$mlog" ] && [ "$(grep -c -e "$want" "$mlog")" -ge 1 ] || missing="$missing [$want]"
    done
    quiet="$("$RT/bin/wine" "$WORK/memtrace.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    if [ "$out" = "memtrace: ok" ] && [ "$quiet" = "memtrace: ok" ] && [ -z "$missing" ]; then
      pass "memory log: large allocations with their caller, resets, decommits, mappings and totals with the footprint"
    else fail "memory log is missing lines:$missing (program said '$out')"; fi
  else
    fail "could not build tests/runtime/memtrace.c"; tail -n 3 "$WORK/memtrace-build.log"
  fi
  # An installer that starts the 32-bit setup program of a runtime Wine has built in must see
  # it succeed without it running (a stand-in runs). Any other 32-bit program runs when the
  # runtime has a 32-bit side, and otherwise must fail to start and say so.
  MINGW32="$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang"
  if [ -x "$MINGW32" ] && mkdir -p "$WORK/redist" \
     && "$MINGW32" -O1 -o "$WORK/redist/vc_redist.x64.exe" "$REPO/tests/runtime/x64-hello.c" >"$WORK/redist-build.log" 2>&1 \
     && cp "$WORK/redist/vc_redist.x64.exe" "$WORK/redist/other32.exe" \
     && "$MINGW" -O1 -municode -o "$WORK/redist/start.exe" "$REPO/tests/runtime/start-and-wait.c" >>"$WORK/redist-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/redist/start.exe" vc_redist.x64.exe </dev/null 2>/dev/null | tr -d '\r')"
    two="$("$RT/bin/wine" "$WORK/redist/start.exe" other32.exe </dev/null 2>/dev/null | tr -d '\r')"
    if [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ]; then other="hello from x64"; said="run"; else other="could not start"; said="fail to start"; fi
    case "$one|$two" in "started, exit code 0|$other"*) pass "32-bit setup programs of built-in runtimes are reported as installed; other 32-bit programs $said" ;;
      *) fail "32-bit stand-in: runtime setup gave '$one', another 32-bit program gave '$two'" ;; esac
  else
    echo "  - 32-bit stand-in check skipped: could not build its test programs"
  fi
  # The loopback socket pair libcurl makes before every name lookup: a connected socket must
  # know its own port. Without it a Unity game cannot reach any server.
  if "$MINGW" -O1 -o "$WORK/socketpair-x64.exe" "$REPO/tests/runtime/socketpair.c" -lws2_32 >"$WORK/socketpair-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang" -O1 -o "$WORK/socketpair-arm64.exe" "$REPO/tests/runtime/socketpair.c" -lws2_32 >>"$WORK/socketpair-build.log" 2>&1; then
    one="$("$RT/bin/wine" "$WORK/socketpair-arm64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/socketpair-x64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "socketpair: ok|socketpair: ok") pass "a connected local socket pair checks out the way libcurl checks it (real ports on both ends): ARM64 and x64" ;;
      *) fail "local socket pair (ARM64: '$one', x64: '$two')" ;; esac
  else
    fail "could not build tests/runtime/socketpair.c"; tail -n 3 "$WORK/socketpair-build.log"
  fi
  # Chromium's switches go to a process that has Chromium in it, and to nothing else: a
  # launcher's folder also holds programs such as 7z.exe, which fail on switches they do not know.
  if mkdir -p "$WORK/cef" && : >"$WORK/cef/libcef.dll" && : >"$WORK/cef/chrome_100_percent.pak" \
     && "$MINGW" -O1 -o "$WORK/cef/vc_redist.x64.exe" "$REPO/tests/runtime/cmdline.c" >"$WORK/cef-build.log" 2>&1 \
     && "$MINGW" -O1 -municode -o "$WORK/cef/start.exe" "$REPO/tests/runtime/start-and-wait.c" >>"$WORK/cef-build.log" 2>&1; then
    "$RT/bin/wine" "$WORK/cef/start.exe" vc_redist.x64.exe </dev/null >/dev/null 2>&1 || true
    got="$(cat "$WORK/cef/cmdline.txt" 2>/dev/null || true)"
    case "$got" in *"--disable-gpu"*|*"--in-process-gpu"*|"") fail "a plain program in a Chromium folder was started with: ${got:-nothing (it did not run)}" ;;
      *"/install /quiet /norestart"*) pass "a program that only shares a folder with Chromium keeps the command line it was given" ;;
      *) fail "unexpected command line: $got" ;; esac
  else
    fail "could not build tests/runtime/cmdline.c"; tail -n 3 "$WORK/cef-build.log"
  fi
  # The stand-in for the Steam client: a program started through it finds Steam "running".
  STEAM="$RT/share/finewine/steam/steam.exe"
  if [ ! -f "$STEAM" ]; then
    echo "  - Steam stand-in check skipped: not in this runtime (scripts/lib/build-steam-helper.sh)"
  elif "$MINGW" -O1 -o "$WORK/steam-probe.exe" "$REPO/tests/runtime/steam-probe.c" >"$WORK/steam-build.log" 2>&1; then
    mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/Steam"
    cp "$STEAM" "$WINEPREFIX/drive_c/Program Files (x86)/Steam/steam.exe"
    # In the background with a time limit: the stand-in stays until every program has gone.
    ( SteamGameId=zenlesszonezero SteamAppId=zenlesszonezero "$RT/bin/wine" 'C:\Program Files (x86)\Steam\steam.exe' \
        "$WORK/steam-probe.exe" "$WORK/steam-probe.txt" </dev/null >/dev/null 2>&1 ) &
    spid=$!; n=0
    while kill -0 "$spid" 2>/dev/null && [ "$n" -lt 60 ]; do sleep 1; n=$((n+1)); done
    if kill -0 "$spid" 2>/dev/null; then kill "$spid" 2>/dev/null; stayed=" (the stand-in did not exit by itself)"; else stayed=""; fi
    out="$(tr -d '\r' <"$WORK/steam-probe.txt" 2>/dev/null || true)"
    case "$out$stayed" in *"steam-probe: ok") pass "Steam stand-in: a program started through it finds Steam's variables, objects, window, registry and library list, and has its start acknowledged" ;;
      *) fail "Steam stand-in$stayed:"; echo "$out" | grep -v ': ok$' | tail -n 6 ;; esac
  else
    fail "could not build tests/runtime/steam-probe.c"; tail -n 3 "$WORK/steam-build.log"
  fi
fi
# The dialog answerer (runtime-extras/dialog-answerer): Call of Duty's start-up questions are
# answered in an x64 program, and other message boxes are left alone. Four small boxes appear briefly.
ANSWERER="$RT/lib/finewine/dialog-answerer/aarch64-windows/finewine-dialog-answerer.exe"
if [ ! -f "$ANSWERER" ]; then
  echo "  - dialog answerer check skipped: not in this runtime (scripts/build-dialog-answerer.sh)"
elif "$MINGW" -O1 -o "$WORK/dialog-answerer-test.exe" "$REPO/tests/runtime/dialog-answerer.c" -luser32 >"$WORK/dialog-build.log" 2>&1; then
  ( "$RT/bin/wine" "$ANSWERER" --wait 60 --grace 2 dialog-answerer-test.exe </dev/null >"$WORK/dialog-answers.txt" 2>/dev/null ) &
  apid=$!
  # Windows message boxes, as the app gives a game the answerer serves: a Mac alert (runtime 0103)
  # has no box for it to click.
  out="$(FINEWINE_NATIVE_MESSAGE_BOXES=0 "$RT/bin/wine" "$WORK/dialog-answerer-test.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  n=0; while kill -0 "$apid" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 1; n=$((n+1)); done
  if kill -0 "$apid" 2>/dev/null; then kill "$apid" 2>/dev/null; stayed=" (the answerer did not end after the program)"; else stayed=""; fi
  answers="$(grep -c '^dialog-answerer: answered' "$WORK/dialog-answers.txt" || true)"
  case "$out|$answers$stayed" in
    "dialog-answerer: ok|3") pass "dialog answerer: No to safe mode and optimal settings, Yes to the requirements warning, other boxes left alone, and it ended with the program" ;;
    *) fail "dialog answerer: '$out', $answers answers$stayed"; tail -n 4 "$WORK/dialog-answers.txt" ;;
  esac
else
  fail "could not build tests/runtime/dialog-answerer.c"; tail -n 3 "$WORK/dialog-build.log"
fi
# What macOS calls a program, and its tray icon. A small window and a menu bar item appear for
# a few seconds.
MINGWA="$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang"
if [ -x "$MINGWA" ] && "$MINGWA" -O1 -mwindows -o "$WORK/CoolGame.exe" "$REPO/tests/runtime/tray.c" -lshell32 >"$WORK/tray-build.log" 2>&1; then
  # The tray item is made by explorer.exe, which writes the FINEWINE_TRAY_LOG line to the
  # output of whichever program started it. So no Wine may still be running in the prefix from
  # the checks before (the dialog answerer's leaves explorer behind): this program starts it.
  perl -e 'alarm 30; exec @ARGV' "$RT/bin/wineserver" -w 2>/dev/null || "$RT/bin/wineserver" -k 2>/dev/null
  # The icon FineWine shows for the program goes into its bundle before it starts (runtime 0147).
  given_icon=/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns
  ( FINEWINE_TRAY_LOG=1 FINEWINE_APP_NAME="Cool Game Deluxe" FINEWINE_APP_EXE=coolgame.exe FINEWINE_APP_ICON="$given_icon" \
      "$RT/bin/wine" "$WORK/CoolGame.exe" 7 </dev/null >"$WORK/tray.log" 2>&1 ) &
  sleep 5
  tpid="$(ps -axww -o pid,command | grep '[C]oolGame.exe' | awk '{print $1}' | head -n 1)"
  shown="$(lsappinfo info -only name "$tpid" 2>/dev/null | head -n 1 || true)"
  # The Dock goes by the bundle the process runs from, which is one of the program's own name.
  bundle="$(lsappinfo info "$tpid" 2>/dev/null | grep "bundle path" || true)"
  bundle_id="$(lsappinfo info -only bundleid "$tpid" 2>/dev/null | head -n 1 || true)"
  wait
  case "$bundle" in *'/.finewine-apps/'*'/Cool Game Deluxe.app"'*) pass "a program runs from a bundle of its own name, which is what the Dock shows" ;;
    *) fail "the program's bundle is $bundle, expected one named Cool Game Deluxe.app in the prefix" ;; esac
  # Game Mode's notice reads the icon from the bundle on disk: a bundle has one from the start
  # (FineWine's, until the program sets its own; runtime patch 0145).
  cool="$(find "$WINEPREFIX/.finewine-apps" -maxdepth 2 -name 'Cool Game Deluxe.app' 2>/dev/null | head -n 1)"
  if [ -n "$cool" ] && [ "$(plutil -extract CFBundleIconFile raw "$cool/Contents/Info.plist" 2>/dev/null)" = AppIcon ] \
     && [ -s "$cool/Contents/Resources/AppIcon.icns" ]; then
    pass "a program's bundle has an icon from its first start, so Game Mode's notice is never blank"
  else fail "the program's bundle has no icon (${cool:-no bundle found})"; fi
  # Screen Time and Game Mode's notice go by the bundle identifier: one of the program's own
  # (runtime 0147), and the bundle has the icon FineWine gave it before it started.
  case "$bundle_id" in *'"org.finewine.program.Cool-Game-Deluxe-'*|*'"org.finewine.game.Cool-Game-Deluxe-'*)
      pass "a program's bundle has an identifier of its own, which is what Screen Time counts" ;;
    *) fail "the program runs as $bundle_id, expected an identifier of its own (org.finewine.*.Cool-Game-Deluxe-…)" ;; esac
  if [ -n "$cool" ] && cmp -s "$cool/Contents/Resources/AppIcon.icns" "$given_icon"; then
    pass "a program's bundle has FineWine's icon for the program before it starts (Game Mode's notice shows the game)"
  else fail "the program's bundle does not have the icon given in FINEWINE_APP_ICON"; fi
  tray="$(grep -c 'tray item visible=1 image=yes' "$WORK/tray.log" || true)"
  case "$shown" in *'"Cool Game Deluxe"'*)
      if [ "$tray" -ge 1 ]; then pass "macOS calls a program by its own name, and its tray icon is a menu bar item"
      else fail "the tray icon did not become a visible menu bar item"; grep finewine "$WORK/tray.log" | tail -n 2; fi ;;
    *) fail "macOS calls the program $shown, expected \"Cool Game Deluxe\"" ;; esac
else
  echo "  - program name and tray icon check skipped: could not build tests/runtime/tray.c"
fi
# Command-V pastes into a Windows text field. The Mac's clipboard is used for a moment and put
# back; the key is sent to the test program only. Needs the Accessibility permission.
MINGWA="$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang"
if swiftc -O -o "$WORK/axmenu" "$REPO/tests/runtime/axmenu.swift" >"$WORK/paste-build.log" 2>&1 \
   && [ "$("$WORK/axmenu" trusted)" = yes ] \
   && swiftc -O -o "$WORK/command-key" "$REPO/tests/runtime/command-key.swift" >>"$WORK/paste-build.log" 2>&1 \
   && "$MINGWA" -O1 -mwindows -o "$WORK/PasteTest.exe" "$REPO/tests/runtime/paste.c" >>"$WORK/paste-build.log" 2>&1; then
  saved="$(pbpaste 2>/dev/null || true)"
  printf 'finewine paste check' | pbcopy
  ( "$RT/bin/wine" "$WORK/PasteTest.exe" 9 </dev/null >/dev/null 2>&1 ) &
  sleep 6
  ppid_="$(ps -axww -o pid,command | grep '[P]asteTest.exe' | grep -v -e zsh -e bash | awk '{print $1}' | head -n 1)"
  "$WORK/command-key" "$ppid_" 9 || true
  wait
  printf '%s' "$saved" | pbcopy
  got="$(cat "$WORK/paste.txt" 2>/dev/null || true)"
  if [ "$got" = "finewine paste check" ]; then pass "Command-V pastes the Mac's clipboard into a Windows text field"
  else fail "Command-V left the text field with: '${got}'"; fi
else
  echo "  - paste check skipped: needs the Accessibility permission for the terminal (and swiftc)"
fi
# Raw mouse input when GameController gives a program nothing (runtime patch 0144): the moves
# posted here reach the program as Mac mouse events but never GameController, as with a game
# macOS has not made active. Its raw input must still move. Needs the Accessibility permission.
if [ "$("$WORK/axmenu" trusted 2>/dev/null)" = yes ] \
   && swiftc -O -o "$WORK/mouse-moves" "$REPO/tests/runtime/mouse-moves.swift" >"$WORK/rawmouse-build.log" 2>&1 \
   && "$MINGWA" -O1 -mwindows -o "$WORK/RawMouse.exe" "$REPO/tests/runtime/raw-mouse.c" >>"$WORK/rawmouse-build.log" 2>&1; then
  ( perl -e 'alarm 40; exec @ARGV' "$RT/bin/wine" "$WORK/RawMouse.exe" 8 </dev/null >"$WORK/rawmouse.txt" 2>/dev/null ) &
  sleep 4
  rpid="$(ps -axww -o pid,command | grep '[R]awMouse.exe' | grep -v -e zsh -e bash | awk '{print $1}' | head -n 1)"
  [ -n "$rpid" ] && "$WORK/mouse-moves" "$rpid" 200 250 300 || true
  wait
  read -r _ rcount rsum _ rmoves < <(tr -d '\r' < "$WORK/rawmouse.txt" 2>/dev/null) || true
  if [ "${rmoves:-0}" -gt 0 ] && [ "${rsum:-0}" -gt 0 ]; then
    pass "raw mouse input moves when GameController gives nothing ($rcount raw messages, $rsum points)"
  elif [ "${rmoves:-0}" -gt 0 ]; then fail "raw mouse input stood still while the mouse moved ($rcount raw messages, all zero)"
  else echo "  - raw mouse check inconclusive: the program got no mouse moves"; fi
else
  echo "  - raw mouse check skipped: needs the Accessibility permission for the terminal (and swiftc)"
fi
# Mac scroll events become Windows wheel steps as a wheel with clicks gives them on Windows: one
# step of 120 per click whatever the speed, trackpad movement in whole steps, no momentum
# (runtime patch 0115). Events go to the test program only. Needs the Accessibility permission.
if [ "$("$WORK/axmenu" trusted 2>/dev/null)" = yes ] \
   && swiftc -O -o "$WORK/wheel-events" "$REPO/tests/runtime/wheel-events.swift" >"$WORK/wheel-build.log" 2>&1 \
   && "$MINGWA" -O1 -mwindows -o "$WORK/WheelTest.exe" "$REPO/tests/runtime/wheel.c" >>"$WORK/wheel-build.log" 2>&1; then
  ( "$RT/bin/wine" "$WORK/WheelTest.exe" 10 </dev/null >/dev/null 2>&1 ) &
  sleep 5
  wpid="$(ps -axww -o pid,command | grep '[W]heelTest.exe' | grep -v -e zsh -e bash | awk '{print $1}' | head -n 1)"
  "$WORK/wheel-events" "$wpid" 400 300 || true
  wait
  got="$(grep -v end "$WORK/wheel.txt" 2>/dev/null | tr '\n' ' ')"
  if [ "$got" = "v 120 v 120 v 120 v 120 v 120 v 120 " ]; then pass "wheel clicks are one step each, trackpad movement whole steps, momentum dropped"
  else fail "scroll events became: '${got}' (expected six steps of v 120)"; fi
else
  echo "  - wheel check skipped: needs the Accessibility permission for the terminal (and swiftc)"
fi
# Direct3D 11 into a window, through a swap chain, on DXMT: what every Direct3D 11 game does.
# (The other Direct3D 11 checks render off screen.) A small window appears for a moment.
MINGWX="$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang"
if [ ! -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && [ ! -d "$RT/lib/dxmt" ]; then
  echo "  - Direct3D 11 window check skipped: DXMT is not in this runtime"
elif "$MINGWA" -O1 -o "$WORK/d3dwin-arm64.exe" "$REPO/tests/runtime/d3d11-window.c" -ld3d11 -ldxgi -ldxguid -luuid >"$WORK/d3dwin-build.log" 2>&1 \
     && "$MINGWX" -O1 -o "$WORK/d3dwin-x64.exe" "$REPO/tests/runtime/d3d11-window.c" -ld3d11 -ldxgi -ldxguid -luuid >>"$WORK/d3dwin-build.log" 2>&1; then
  one="$(WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-arm64.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  two="$(WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-x64.exe" 0 0 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  case "$one|$two" in "d3d11-window: ok|d3d11-window: ok") pass "Direct3D 11 presents into a window through DXMT (swap chain, clear, present, read back): ARM64 and x64" ;;
    *) fail "Direct3D 11 could not present into a window (ARM64: '$one', x64: '$two')" ;; esac
  recreate="$(D3D11_WINDOW_RECREATE=1 WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-x64.exe" 0 0 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  case "$recreate" in "d3d11-window: ok") pass "Direct3D 11 keeps presenting after recreating a swap chain on the same window" ;;
    *) fail "Direct3D 11 swap chain recreation failed ('$recreate')" ;; esac
  # A picture smaller than its window in display pixels is upscaled by MetalFX, unless that is turned off.
  mkdir -p "$WORK/fxlog"
  small="$(DXMT_LOG_PATH="$WORK/fxlog" DXMT_LOG_LEVEL=info WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-x64.exe" 0 0 240 160 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  scaled="$(cat "$WORK"/fxlog/*.log 2>/dev/null | grep -c 'MetalFX spatial upscaling 240x160' || true)"
  rm -f "$WORK"/fxlog/*.log
  FINEWINE_METALFX_AUTO=0 DXMT_LOG_PATH="$WORK/fxlog" DXMT_LOG_LEVEL=info WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-x64.exe" 0 0 240 160 </dev/null >/dev/null 2>&1 || true
  plain="$(cat "$WORK"/fxlog/*.log 2>/dev/null | grep -c 'MetalFX spatial upscaling' || true)"
  if [ "$small" = "d3d11-window: ok" ] && [ "$scaled" -ge 1 ] && [ "$plain" -eq 0 ]; then
    pass "a Direct3D 11 picture smaller than its window is upscaled with MetalFX, and not when that is turned off"
  else fail "MetalFX upscaling of a small picture: program said '$small', upscaled $scaled time(s), and $plain time(s) when turned off"; fi
else
  fail "could not build tests/runtime/d3d11-window.c"; tail -n 3 "$WORK/d3dwin-build.log"
fi
# The menu bar. Opening a menu once left the program stuck in the menu's event loop for good,
# so: open the application menu, close it, and see that the program still answers; then use
# its window commands. Done through the accessibility interface, so it needs that permission.
if [ -x "$MINGWA" ] && swiftc -O -o "$WORK/axmenu" "$REPO/tests/runtime/axmenu.swift" >"$WORK/axmenu-build.log" 2>&1 \
   && [ "$("$WORK/axmenu" trusted)" = yes ] \
   && "$MINGWA" -O1 -mwindows -o "$WORK/MenuTest.exe" "$REPO/tests/runtime/borderless.c" >>"$WORK/axmenu-build.log" 2>&1; then
  ( "$RT/bin/wine" "$WORK/MenuTest.exe" 800 500 22 </dev/null >/dev/null 2>&1 ) &
  sleep 6
  mpid="$(ps -axww -o pid,command | grep '[M]enuTest.exe' | grep -v -e zsh -e bash | awk '{print $1}' | head -n 1)"
  ( "$WORK/axmenu" "$mpid" press 1 >/dev/null 2>&1 & ); sleep 2
  ( "$WORK/axmenu" "$mpid" cancel >/dev/null 2>&1 & ); sleep 2
  answer="$("$WORK/axmenu" "$mpid" list 2>&1 | sed -n 2p || true)"
  ( "$WORK/axmenu" "$mpid" press 1 >/dev/null 2>&1 & ); sleep 1.5
  closed="$("$WORK/axmenu" "$mpid" pick 1 "Close Window" 2>&1 || true)"; sleep 2
  left="$(ps -axww -o pid,command | grep -c '[M]enuTest.exe' || true)"
  kill -9 "$mpid" 2>/dev/null || true; wait 2>/dev/null || true
  case "$answer" in *"Close Window"*)
      case "$closed" in *"enabled true"*) pass "the menu bar opens and closes without hanging the program; its window commands are there and usable" ;;
        *) fail "the application menu's Close Window could not be used: $closed" ;; esac ;;
    *) fail "the program stopped answering after its menu was opened (got: ${answer:-nothing})" ;; esac
else
  echo "  - menu bar check skipped: needs the Accessibility permission for the terminal (and swiftc)"
fi
# Vulkan and Direct3D 12, both through MoltenVK. These must work in every prefix, so each is run
# twice: with Wine's built-in Direct3D, and with DXMT selected the way FineWine selects it.
build_arm64(){ # output source [libs...]
  local out="$1" src="$2"; shift 2
  [ -d "$SRC/include" ] && "$RT/bin/winegcc" -b aarch64-windows -I"$SRC/include" -I"$SRC/include/msvcrt" \
    -I"$OBJ/include" -L"$RT/lib/wine/aarch64-windows" -mconsole -o "$out" "$src" "$@" >>"$WORK/gfx-build.log" 2>&1
}
have_x64=0; [ -x "$MINGW" ] && [ -f "$RT/lib/wine/aarch64-windows/xtajit64.dll.winestub" ] && have_x64=1
for t in vulkan-device d3d12-clear d3d12-guards; do
  libs=""; case "$t" in d3d12-*) libs="-ld3d12 -ldxgi -ldxguid -luuid" ;; esac
  label="Vulkan device"; [ "$t" = d3d12-clear ] && label="Direct3D 12 (Apple GPU reported, render, read back, swap chain, present)"
  # Answers games rely on (runtime patch 0081): monitor enumeration, one memory node, a
  # compute-only 1_0_CORE device, the destruction notifier.
  [ "$t" = d3d12-guards ] && label="Direct3D 12 and DXGI answers games rely on (monitor enumeration, one memory node, 1_0_CORE device, destruction notifier)"
  # shellcheck disable=SC2086
  build_arm64 "$WORK/$t-arm64.exe" "$REPO/tests/runtime/$t.c" $libs || { fail "could not build tests/runtime/$t.c for ARM64"; continue; }
  exes="$WORK/$t-arm64.exe"
  if [ "$have_x64" = 1 ]; then
    # shellcheck disable=SC2086
    if "$MINGW" -O1 -o "$WORK/$t-x64.exe" "$REPO/tests/runtime/$t.c" $libs >>"$WORK/gfx-build.log" 2>&1; then exes="$exes $WORK/$t-x64.exe"
    else fail "could not build tests/runtime/$t.c for x64"; fi
  fi
  bad=""
  for exe in $exes; do
    for mode in builtin dxmt; do
      [ "$mode" = dxmt ] && [ ! -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && continue
      if [ "$mode" = dxmt ]; then export WINEDLLPATH="$RT/lib/dxmt"; else unset WINEDLLPATH; fi
      out="$("$RT/bin/wine" "$exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"$t: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode"; echo "$out" | tail -n 2 ;; esac
      # Whichever Direct3D layer the prefix uses, the program must be told about the Apple GPU.
      if [ "$t" = d3d12-clear ]; then
        case "$out" in *"adapter: Apple "*"vendor 106b"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode(adapter)"; echo "$out" | grep '^adapter' ;; esac
      fi
    done
  done
  unset WINEDLLPATH
  archs="ARM64"; [ "$have_x64" = 1 ] && archs="ARM64 and x64"
  if [ -z "$bad" ]; then pass "$label through MoltenVK: $archs, with and without DXMT selected"
  else fail "$label failed for:$bad"; fi
done
# HDR output (docs/project-information/46-hdr.md): on a Mac screen with EDR, a game sees an HDR10
# output, and HDR10 (R10G10B10A2 + PQ) and scRGB (R16G16B16A16_FLOAT) swapchains reach the
# Mac's layer tagged PQ / extended linear sRGB with EDR on and HDR10 metadata attached (Vulkan
# drivers) — through DXMT (Direct3D 11), Wine's DXGI with vkd3d on MoltenVK and vkd3d-proton
# on KosmicKrisp (Direct3D 12). WineD3D's Direct3D 11 must say it presents SDR only. The layers
# print what they did with FINEWINE_HDR_LOG=1. Two small windows appear for a moment each.
if ! build_arm64 "$WORK/hdr-arm64.exe" "$REPO/tests/runtime/hdr-swapchain.c" -ld3d11 -ld3d12 -ldxgi -ldxguid -luuid; then
  fail "could not build tests/runtime/hdr-swapchain.c for ARM64"
else
  hdr_exes="$WORK/hdr-arm64.exe"
  if [ "$have_x64" = 1 ] && "$MINGW" -O1 -o "$WORK/hdr-x64.exe" "$REPO/tests/runtime/hdr-swapchain.c" -ld3d11 -ld3d12 -ldxgi -ldxguid -luuid >>"$WORK/gfx-build.log" 2>&1; then
    hdr_exes="$hdr_exes $WORK/hdr-x64.exe"
  fi
  hdr_run(){ # exe api env...
    local exe="$1" api="$2"; shift 2
    env FINEWINE_HDR_LOG=1 WINEDEBUG=-all "$@" perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$exe" "$api" </dev/null 2>&1 | tr -d '\r'
  }
  out="$(hdr_run "$WORK/hdr-arm64.exe" d3d12)"
  case "$out" in
    *"hdr-swapchain: sdr output"*)
      echo "  - HDR checks skipped: this Mac's screen has no EDR headroom (an external SDR display?)" ;;
    *)
      bad=""
      for exe in $hdr_exes; do
        n="$(basename "$exe" .exe)"
        if [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ]; then
          out="$(hdr_run "$exe" d3d11 WINEDLLPATH="$RT/lib/dxmt")"
          case "$out" in *"hdr10: presented hdr"*"scrgb: presented hdr"*"hdr-swapchain: ok"*) ;; *) bad="$bad $n/dxmt" ;; esac
          case "$out" in *"dxmt layer colorspace 4 format 90 edr 1"*) ;; *) bad="$bad $n/dxmt(layer)" ;; esac
        fi
        out="$(hdr_run "$exe" d3d11)"
        case "$out" in *"hdr10: sdr swapchain"*"hdr-swapchain: ok"*) ;; *) bad="$bad $n/wined3d" ;; esac
        out="$(hdr_run "$exe" d3d12)"
        case "$out" in *"output: colour space 12"*"hdr10: presented hdr"*"scrgb: presented hdr"*"hdr-swapchain: ok"*) ;; *) bad="$bad $n/vkd3d" ;; esac
        case "$out" in *"moltenvk swapchain colorspace 1000104008 format 90 edr 1 metadata 1 scale 10000"*) ;; *) bad="$bad $n/vkd3d(pq layer)" ;; esac
        case "$out" in *"moltenvk swapchain colorspace 1000104002 format 115 edr 1 metadata 1 scale 80"*) ;; *) bad="$bad $n/vkd3d(scrgb layer)" ;; esac
        if [ -f "$RT/lib/kosmickrisp/libvulkan_kosmickrisp.dylib" ] && [ -f "$RT/lib/vkd3d-proton/aarch64-windows/d3d12.dll" ] \
           && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]; then
          out="$(hdr_run "$exe" d3d12 WINEDLLPATH="$RT/lib/vkd3d-proton:$RT/lib/dxmt" FINEWINE_VULKAN_DRIVER=kosmickrisp)"
          case "$out" in *"hdr10: presented hdr"*"scrgb: presented hdr"*"hdr-swapchain: ok"*) ;; *) bad="$bad $n/vkd3d-proton" ;; esac
          case "$out" in *"kosmickrisp swapchain colorspace 1000104008 format 90 edr 1 metadata 1"*) ;; *) bad="$bad $n/vkd3d-proton(pq layer)" ;; esac
        fi
      done
      if [ -z "$bad" ]; then pass "HDR10 and scRGB reach the Mac's layer as EDR through DXMT, vkd3d on MoltenVK and vkd3d-proton on KosmicKrisp; WineD3D says SDR only"
      else fail "HDR output failed for:$bad"; fi ;;
  esac
fi
# Ray tracing: acceleration structures and ray queries (patches/moltenvk). A triangle is put in a
# bottom-level structure, instanced in a top-level one, and a compute shader traces two rays.
VKH="$REPO/build/vulkan-headers-finewine-src/include"; [ -d "$VKH" ] || VKH="$REPO/build/vulkan-headers-src/include"
# (grep -c rather than -q: with pipefail, -q closing the pipe early would count as a failure.)
if [ "$(nm -gU "$RT/lib/libMoltenVK.dylib" 2>/dev/null | grep -c 'vkCreateAccelerationStructureKHR')" = 0 ]; then
  echo "  - ray tracing check skipped: this runtime's MoltenVK has no ray tracing (MVK_FLAVOR=finewine scripts/build-moltenvk.sh all)"
elif ! command -v glslangValidator >/dev/null || [ ! -d "$VKH" ]; then
  echo "  - ray tracing check skipped: needs glslangValidator (brew install glslang) and the Vulkan headers in build/"
elif ! glslangValidator -V --target-env vulkan1.2 --vn rayquery_spv -o "$WORK/rayquery_spv.h" "$REPO/tests/moltenvk/rayquery.comp" >"$WORK/rt-build.log" 2>&1; then
  fail "could not compile tests/moltenvk/rayquery.comp"; tail -n 3 "$WORK/rt-build.log"
elif ! build_arm64 "$WORK/rt-arm64.exe" "$REPO/tests/moltenvk/raytracing.c" -I"$VKH" -I"$WORK"; then
  fail "could not build tests/moltenvk/raytracing.c for ARM64"; tail -n 3 "$WORK/gfx-build.log"
else
  exes="$WORK/rt-arm64.exe"
  if [ "$have_x64" = 1 ]; then
    if "$MINGW" -O1 -I"$VKH" -I"$WORK" -o "$WORK/rt-x64.exe" "$REPO/tests/moltenvk/raytracing.c" >>"$WORK/gfx-build.log" 2>&1; then exes="$exes $WORK/rt-x64.exe"
    else fail "could not build tests/moltenvk/raytracing.c for x64"; fi
  fi
  bad=""
  for exe in $exes; do
    out="$("$RT/bin/wine" "$exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"raytracing: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 ;; esac
  done
  archs="ARM64"; [ "$have_x64" = 1 ] && archs="ARM64 and x64"
  if [ -z "$bad" ]; then pass "Vulkan ray tracing through MoltenVK (acceleration structures, ray queries, host builds, serialization): $archs"
  else fail "Vulkan ray tracing failed for:$bad"; fi

  # Ray tracing pipelines: ray generation, miss, closest-hit, any-hit, intersection and callable
  # shaders, shader records, a second ray from a closest-hit shader, direct and indirect dispatch.
  if [ "$(nm -gU "$RT/lib/libMoltenVK.dylib" 2>/dev/null | grep -c 'vkCmdTraceRaysKHR')" = 0 ]; then
    echo "  - ray tracing pipeline check skipped: this runtime's MoltenVK has none (MVK_FLAVOR=finewine scripts/build-moltenvk.sh all)"
  elif ! "$REPO/scripts/lib/compile-rt-shaders.sh" "$REPO/tests/moltenvk/rt" "$WORK/rtpipeline_spv.h" >"$WORK/rtp-build.log" 2>&1; then
    fail "could not compile the shaders in tests/moltenvk/rt"; tail -n 3 "$WORK/rtp-build.log"
  elif ! build_arm64 "$WORK/rtp-arm64.exe" "$REPO/tests/moltenvk/rtpipeline.c" -I"$VKH" -I"$WORK"; then
    fail "could not build tests/moltenvk/rtpipeline.c for ARM64"; tail -n 3 "$WORK/gfx-build.log"
  else
    exes="$WORK/rtp-arm64.exe"
    if [ "$have_x64" = 1 ]; then
      if "$MINGW" -O1 -I"$VKH" -I"$WORK" -o "$WORK/rtp-x64.exe" "$REPO/tests/moltenvk/rtpipeline.c" >>"$WORK/gfx-build.log" 2>&1; then exes="$exes $WORK/rtp-x64.exe"
      else fail "could not build tests/moltenvk/rtpipeline.c for x64"; fi
    fi
    bad=""
    for exe in $exes; do
      out="$("$RT/bin/wine" "$exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"rtpipeline: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 ;; esac
    done
    if [ -z "$bad" ]; then pass "Vulkan ray tracing pipelines through MoltenVK (all six shader stages, shader records, recursion, indirect): $archs"
    else fail "Vulkan ray tracing pipelines failed for:$bad"; fi
  fi
fi
"$RT/bin/wineserver" -k 2>/dev/null

# DLSS for Direct3D 12 and Vulkan programs: nvngx.dll's entry points, through Wine's vkd3d or
# Wine's Vulkan layer, to MetalFX in MoltenVK. Super resolution and frame generation, from ARM64
# and from x64 programs.
if [ ! -f "$RT/lib/wine/aarch64-windows/nvngx.dll" ]; then
  echo "  - DLSS checks for Direct3D 12 and Vulkan skipped: no nvngx.dll in this runtime (scripts/build-dxmt.sh all)"
else
  exes=""
  if build_arm64 "$WORK/dlss-d3d12-arm64.exe" "$REPO/tests/runtime/dlss-d3d12.c" -ld3d12 -ldxgi -ldxguid -luuid; then exes="$WORK/dlss-d3d12-arm64.exe"
  else fail "could not build tests/runtime/dlss-d3d12.c for ARM64"; fi
  if [ "$have_x64" = 1 ]; then
    if "$MINGW" -O1 -o "$WORK/dlss-d3d12-x64.exe" "$REPO/tests/runtime/dlss-d3d12.c" -ld3d12 -ldxgi -ldxguid -luuid >>"$WORK/gfx-build.log" 2>&1; then exes="$exes $WORK/dlss-d3d12-x64.exe"
    else fail "could not build tests/runtime/dlss-d3d12.c for x64"; fi
  fi
  bad=""
  for exe in $exes; do
    for mode in builtin dxmt; do
      [ "$mode" = dxmt ] && [ ! -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && continue
      if [ "$mode" = dxmt ]; then export WINEDLLPATH="$RT/lib/dxmt"; else unset WINEDLLPATH; fi
      out="$(FINEWINE_DLSS=1 "$RT/bin/wine" "$exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"dlss-d3d12: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode"; echo "$out" | tail -n 2 ;; esac
    done
  done
  unset WINEDLLPATH
  archs="ARM64"; [ "$have_x64" = 1 ] && archs="ARM64 and x64"
  if [ -n "$exes" ]; then
    if [ -z "$bad" ]; then pass "DLSS for Direct3D 12 as MetalFX (super resolution, frame generation): $archs, with and without DXMT selected"
    else fail "DLSS for Direct3D 12 failed for:$bad"; fi
  fi

  exes=""
  if [ -d "$VKH" ]; then
    if build_arm64 "$WORK/dlss-vulkan-arm64.exe" "$REPO/tests/moltenvk/metalfx.c" -DVIA_NGX -I"$VKH"; then exes="$WORK/dlss-vulkan-arm64.exe"
    else fail "could not build tests/moltenvk/metalfx.c for ARM64"; fi
    if [ "$have_x64" = 1 ]; then
      if "$MINGW" -O1 -DVIA_NGX -I"$VKH" -o "$WORK/dlss-vulkan-x64.exe" "$REPO/tests/moltenvk/metalfx.c" >>"$WORK/gfx-build.log" 2>&1; then exes="$exes $WORK/dlss-vulkan-x64.exe"
      else fail "could not build tests/moltenvk/metalfx.c for x64"; fi
    fi
  fi
  bad=""
  for exe in $exes; do
    out="$(FINEWINE_DLSS=1 "$RT/bin/wine" "$exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"requests go through nvngx.dll"*"metalfx: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 ;; esac
  done
  if [ -n "$exes" ]; then
    if [ -z "$bad" ]; then pass "DLSS for Vulkan as MetalFX (super resolution, frame generation): $archs"
    else fail "DLSS for Vulkan failed for:$bad"; fi
  fi
fi

# The "Let Streamline load FineWine's DLSS" setting (runtime patch 0099): the signature that
# scripts/build-dxmt.sh puts on nvngx.dll is seen (by CryptQueryObject and WinVerifyTrust, the
# way Streamline's NGX loader checks it) only for C:\windows\system32\nvngx.dll and only when the
# prefix opted in (FINEWINE_TRUST_FINEWINE_NVNGX=1); other paths, a handle to another file, a
# changed file and files that are not Wine built-ins behave as before. No GPU work.
NVNGX="$RT/lib/wine/aarch64-windows/nvngx.dll"
if [ ! -f "$NVNGX" ]; then
  echo "  - Streamline signature check skipped: no nvngx.dll in this runtime (scripts/build-dxmt.sh all)"
else
  export WINEPREFIX="$WORK/pfx1"
  # The prefix's own system32 nvngx.dll (which Wine put there) is kept aside and put back
  # after, since the DLSS checks for Direct3D 11 below load it.
  sys_nvngx="$WINEPREFIX/drive_c/windows/system32/nvngx.dll"
  rm -f "$WORK/nvngx-kept.dll"; [ -f "$sys_nvngx" ] && cp -p "$sys_nvngx" "$WORK/nvngx-kept.dll"
  cp "$NVNGX" "$sys_nvngx"
  mkdir -p "$WINEPREFIX/drive_c/wtn"
  if build_arm64 "$WORK/wtn.exe" "$REPO/tests/runtime/wintrust-finewine-nvngx.c" -lwintrust -lcrypt32 -limagehlp; then
    off="$("$RT/bin/wine" "$WORK/wtn.exe" 'C:\wtn' </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    on="$(FINEWINE_TRUST_FINEWINE_NVNGX=1 "$RT/bin/wine" "$WORK/wtn.exe" 'C:\wtn' </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$off|$on" in
      "wintrust-finewine-nvngx: ok|wintrust-finewine-nvngx: ok")
        pass "Streamline signature: FineWine's signed nvngx.dll counts only at system32 and only when the prefix opts in; other paths, handles, changed and non-built-in files unchanged" ;;
      *"skipped"*) echo "  - Streamline signature check skipped: this runtime's nvngx.dll is not signed (scripts/build-dxmt.sh install signs it)" ;;
      *) fail "Streamline signature gate is not narrow (off: '$off', on: '$on')" ;;
    esac
  else
    fail "could not build tests/runtime/wintrust-finewine-nvngx.c"
  fi
  if [ -f "$WORK/nvngx-kept.dll" ]; then mv -f "$WORK/nvngx-kept.dll" "$sys_nvngx"; else rm -f "$sys_nvngx"; fi
fi
"$RT/bin/wineserver" -k 2>/dev/null

# The GPU a prefix can ask to be reported: an NVIDIA GeForce RTX 5080, by name and by its ids
# (10de:2c02). Set the way FineWine sets them, they must reach Vulkan, Direct3D 12 and Direct3D
# 11; left unset, with DLSS on, every layer must still say Apple (106b).
if [ "$have_x64" = 1 ] && [ -d "$VKH" ] && "$MINGW" -O1 -I"$VKH" -o "$WORK/ids-vulkan.exe" "$REPO/tests/moltenvk/metalfx.c" >"$WORK/ids-build.log" 2>&1 \
   && "$MINGW" -O1 -o "$WORK/ids-d3d12.exe" "$REPO/tests/runtime/d3d12-clear.c" -ld3d12 -ldxgi -ldxguid -luuid >>"$WORK/ids-build.log" 2>&1 \
   && "$MINGW" -O1 -o "$WORK/ids-d3d11.exe" "$REPO/tests/runtime/d3d11-clear.c" -ld3d11 -ldxgi -ldxguid -luuid >>"$WORK/ids-build.log" 2>&1; then
  bad=""
  # Run in a subshell with its messages discarded: a DXMT program is ended by Wine's server
  # when its main thread returns, and the shell would otherwise report that as "Killed".
  ids_of()( # asked(0|1) program -> the lines that carry the adapter's name and ids, joined
    exec 2>/dev/null
    if [ "$1" = 1 ]; then
      FINEWINE_DLSS=1 FINEWINE_GPU_VENDOR_ID=10de FINEWINE_GPU_DEVICE_ID=2c02 FINEWINE_GPU_NAME="NVIDIA GeForce RTX 5080" \
        WINE_D3D_CONFIG="VideoPciVendorID=0x10de,VideoPciDeviceID=0x2c02" DXMT_ENABLE_NVEXT=1 \
        DXMT_CONFIG='dxgi.customVendorId=10de;dxgi.customDeviceId=2c02;dxgi.customDeviceDesc="NVIDIA GeForce RTX 5080"' "$RT/bin/wine" "$2" </dev/null 2>/dev/null
    else
      FINEWINE_DLSS=1 DXMT_ENABLE_NVEXT=1 DXMT_CONFIG="dxgi.customVendorId=106b" "$RT/bin/wine" "$2" </dev/null 2>/dev/null
    fi | tr -d '\r' | grep -i -E '^gpu:|^adapter' | tr '\n' ' '
  )
  case "$(ids_of 1 "$WORK/ids-vulkan.exe")" in *"NVIDIA GeForce RTX 5080, vendor 10de, device 2c02"*) ;; *) bad="$bad vulkan" ;; esac
  case "$(ids_of 0 "$WORK/ids-vulkan.exe")" in *"Apple "*"vendor 106b"*) ;; *) bad="$bad vulkan(unasked)" ;; esac
  case "$(ids_of 1 "$WORK/ids-d3d12.exe")" in *"NVIDIA GeForce RTX 5080 "*"vendor 10de device 2c02"*) ;; *) bad="$bad d3d12" ;; esac
  case "$(ids_of 0 "$WORK/ids-d3d12.exe")" in *"Apple "*"vendor 106b"*) ;; *) bad="$bad d3d12(unasked)" ;; esac
  if [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ]; then
    export WINEDLLPATH="$RT/lib/dxmt"
    case "$(ids_of 1 "$WORK/ids-d3d11.exe")" in *"NVIDIA GeForce RTX 5080 "*"vendor 10de device 2c02"*) ;; *) bad="$bad d3d11" ;; esac
    case "$(ids_of 0 "$WORK/ids-d3d11.exe")" in *"Apple "*"vendor 106b"*) ;; *) bad="$bad d3d11(unasked)" ;; esac
    case "$(ids_of 1 "$WORK/ids-d3d12.exe")" in *"NVIDIA GeForce RTX 5080 "*"vendor 10de device 2c02"*) ;; *) bad="$bad d3d12/dxmt" ;; esac
    unset WINEDLLPATH
  fi
  if [ -z "$bad" ]; then pass "Reported GPU: Apple's unless asked, an NVIDIA GeForce RTX 5080 by name and ids when asked, in Vulkan, Direct3D 12 and Direct3D 11"
  else fail "reported GPU wrong for:$bad"; fi
elif [ "$have_x64" = 1 ]; then
  fail "could not build the GPU id test programs"; tail -n 3 "$WORK/ids-build.log"
fi
"$RT/bin/wineserver" -k 2>/dev/null

# Game Mode. macOS only turns it on for an app that says it is a game, which for Wine means a
# second copy of the loader, in an app bundle whose Info.plist says so. Checked here: that copy exists and says so; a program told to use
# it runs under it; and the marker by which FineWine learns that a program renders appears for
# Vulkan and Direct3D programs and not for one that draws nothing. Whether macOS then turns
# Game Mode on needs a game in full screen, which this script does not show.
GAME_APP="$RT/lib/wine/aarch64-unix/FineWine Game.app"
GAME_LOADER="$GAME_APP/Contents/MacOS/wine-game"
if [ ! -x "$GAME_LOADER" ]; then
  echo "  - Game Mode check skipped: this runtime has no game loader (scripts/build-finewine-runtime.sh package)"
else
  bad=""
  [ "$(/usr/libexec/PlistBuddy -c 'Print :LSApplicationCategoryType' "$GAME_APP/Contents/Info.plist" 2>/dev/null)" = "public.app-category.games" ] || bad="$bad plist(category)"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :GCSupportsGameMode' "$GAME_APP/Contents/Info.plist" 2>/dev/null)" = "true" ] || bad="$bad plist(game-mode)"
  codesign --verify "$GAME_APP" 2>/dev/null || bad="$bad signature"
  # A program told to use the game loader, and what it starts, run under it.
  if [ -f "$WORK/x64-stress.exe" ]; then
    FINEWINE_LOADER="FineWine Game.app/Contents/MacOS/wine-game" "$RT/bin/wine" "$WORK/x64-stress.exe" </dev/null >/dev/null 2>&1 &
    stress_pid=$!; seen=0
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
      case "$(ps -axww -o command)" in *wine-game*x64-stress*) seen=1; break ;; esac
      kill -0 "$stress_pid" 2>/dev/null || break
      perl -e 'select(undef, undef, undef, 0.1)'
    done
    wait "$stress_pid" 2>/dev/null
    [ "$seen" = 1 ] || bad="$bad loader-not-used"
  fi
  marker_after(){ # program [env...] -> yes if running it creates the marker
    local exe="$1" marker="$WORK/marker-$RANDOM"; shift
    env FINEWINE_GAME_MARKER="$marker" "$@" "$RT/bin/wine" "$exe" </dev/null >/dev/null 2>&1
    [ -f "$marker" ] && echo yes || echo no
  }
  [ -f "$WORK/vulkan-device-arm64.exe" ] && [ "$(marker_after "$WORK/vulkan-device-arm64.exe")" != yes ] && bad="$bad marker(vulkan)"
  [ -f "$WORK/d3d12-clear-arm64.exe" ] && [ "$(marker_after "$WORK/d3d12-clear-arm64.exe")" != yes ] && bad="$bad marker(d3d12)"
  [ -f "$WORK/jit.exe" ] && [ "$(marker_after "$WORK/jit.exe")" != no ] && bad="$bad marker(console-program)"
  if [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && [ -f "$WORK/ids-d3d11.exe" ]; then
    [ "$(marker_after "$WORK/ids-d3d11.exe" WINEDLLPATH="$RT/lib/dxmt")" != yes ] && bad="$bad marker(d3d11)"
  fi
  if [ -z "$bad" ]; then pass "Game Mode: the game loader says it is a game and is used when asked; Vulkan, Direct3D 12 and Direct3D 11 programs are recognised as rendering, a console program is not"
  else fail "Game Mode:$bad"; fi
fi
"$RT/bin/wineserver" -k 2>/dev/null

# Finding a prefix's processes from outside, which FineWine's Force Shut Down depends on: every
# Wine process keeps <prefix>/.finewine-alive open, and lsof says who has it open.
if [ -f "$WORK/x64-stress.exe" ]; then
  MTL_HUD_ENABLED=1 FINEWINE_METAL_HUD=0 "$RT/bin/wine" "$WORK/x64-stress.exe" </dev/null >/dev/null 2>&1 &
  held_pid=$!; holders=0
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    holders="$(/usr/sbin/lsof -t "$WINEPREFIX/.finewine-alive" 2>/dev/null | wc -l | tr -d ' ')"
    [ "$holders" -gt 0 ] && break
    kill -0 "$held_pid" 2>/dev/null || break
    perl -e 'select(undef, undef, undef, 0.1)'
  done
  wait "$held_pid" 2>/dev/null
  if [ "$holders" -gt 0 ]; then pass "a prefix's processes can be found from outside ($holders were holding its marker)"
  else fail "no process was holding $WINEPREFIX/.finewine-alive open"; fi
fi

# Full screen the way a Mac game has it, and Game Mode with it. This one covers the display with
# a black window for a few seconds, so it only runs when asked: FINEWINE_TEST_FULLSCREEN=1.
if [ "${FINEWINE_TEST_FULLSCREEN:-0}" = 1 ] && [ -x "$GAME_LOADER" ]; then
  if build_arm64 "$WORK/fullscreen.exe" "$REPO/tests/runtime/fullscreen.c" -luser32 -lgdi32; then
    # gamepolicyctl comes with Xcode, which need not be the selected developer directory.
    GP="$(xcrun --find gamepolicyctl 2>/dev/null || true)"
    [ -n "$GP" ] || GP="$(ls /Applications/Xcode*.app/Contents/Developer/usr/bin/gamepolicyctl 2>/dev/null | tail -n 1 || true)"
    FINEWINE_FULLSCREEN=space FINEWINE_LOADER="FineWine Game.app/Contents/MacOS/wine-game" \
      "$RT/bin/wine" "$WORK/fullscreen.exe" 7 </dev/null >"$WORK/fullscreen.txt" 2>/dev/null &
    fs_pid=$!; game_mode="unknown"
    if [ -n "$GP" ]; then
      game_mode="off"
      for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
        case "$("$GP" game-mode status 2>/dev/null)" in *"Game mode is "*on*) game_mode="on"; break ;; esac
        perl -e 'select(undef, undef, undef, 0.5)'
      done
    fi
    wait "$fs_pid" 2>/dev/null
    out="$(tr -d '\r' < "$WORK/fullscreen.txt")"
    case "$out" in
      *"fullscreen: ok"*)
        if [ "$game_mode" = off ]; then fail "full screen worked but macOS did not turn Game Mode on"
        else pass "full screen in a Space of its own, and back to a window (Game Mode: $game_mode)"; fi ;;
      *) fail "the full-screen test program did not finish:"; echo "$out" | tail -n 2 ;;
    esac
  else
    fail "could not build tests/runtime/fullscreen.c"; tail -n 3 "$WORK/gfx-build.log"
  fi
  # A game's overlay program (patches/runtime/0113): a window of another process owned by the
  # game's window is shown over the game in its full-screen Space, not on the desktop.
  if [ -f "$WORK/fullscreen.exe" ] && build_arm64 "$WORK/foreign-owner.exe" "$REPO/tests/runtime/foreign-owner.c" -luser32 -lgdi32 \
     && swiftc -O -o "$WORK/onscreen" "$REPO/tests/runtime/onscreen.swift" >>"$WORK/gfx-build.log" 2>&1; then
    FINEWINE_FULLSCREEN=space "$RT/bin/wine" "$WORK/fullscreen.exe" 12 </dev/null >"$WORK/fo-game.txt" 2>/dev/null &
    fo_game=$!
    perl -e 'select(undef, undef, undef, 5)'
    FINEWINE_FULLSCREEN=space "$RT/bin/wine" "$WORK/foreign-owner.exe" 4 </dev/null >"$WORK/fo-overlay.txt" 2>/dev/null &
    fo_overlay=$!
    perl -e 'select(undef, undef, undef, 2.5)'
    "$WORK/onscreen" >"$WORK/fo-onscreen.txt"
    wait "$fo_overlay" "$fo_game" 2>/dev/null
    if grep -q "800x500 .*foreign-owner" "$WORK/fo-onscreen.txt" && grep -q " fullscreen$" "$WORK/fo-onscreen.txt"; then
      pass "a game's overlay program is shown over the game in its full-screen Space"
    else
      fail "the overlay window of another process was not on screen with the full-screen game:"; tail -n 6 "$WORK/fo-onscreen.txt"
    fi
  else
    fail "could not build tests/runtime/foreign-owner.c or onscreen.swift"; tail -n 3 "$WORK/gfx-build.log"
  fi
  # A Direct3D 9 game in exclusive full screen at a small mode (Portal: 960x600), 32-bit and x64
  # (patches/runtime/0047): the Mac's own display mode must stay as it is, the program's window
  # and screen must agree, and the pointer put in the middle of its screen must be in the
  # middle of the Mac's. Covers the display for a few seconds and moves the pointer and back.
  cat > "$WORK/macstate.swift" <<'SWIFT'
import CoreGraphics
let m = CGDisplayCopyDisplayMode(CGMainDisplayID())!
let p = CGEvent(source: nil)!.location
print("\(m.pixelWidth)x\(m.pixelHeight) \(Int(p.x)) \(Int(p.y)) \(m.width) \(m.height)")
SWIFT
  if swiftc -O -o "$WORK/macstate" "$WORK/macstate.swift" >"$WORK/d9fs-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang" -O1 -o "$WORK/d9fs-x64.exe" "$REPO/tests/runtime/d3d9-fullscreen.c" -ld3d9 >>"$WORK/d9fs-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang" -O1 -o "$WORK/d9fs-32.exe" "$REPO/tests/runtime/d3d9-fullscreen.c" -ld3d9 >>"$WORK/d9fs-build.log" 2>&1; then
    mac_before="$("$WORK/macstate" | cut -d' ' -f1)"; bad=""
    # Twice each: Direct3D's exclusive mode, and the way SDL does it (the program sets the mode
    # and sizes its own window; Portal), which needs the program run as DPI aware, as FineWine
    # runs games.
    for run in "d9fs-x64 0 0" "d9fs-32 0 0" "d9fs-x64 2 1" "d9fs-32 2 1"; do
      set -- $run; exe="$1"; how="$2"; aware="$3"
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$exe" = d9fs-x64 ] || continue
      FINEWINE_FULLSCREEN=space FINEWINE_DPI_AWARE="$aware" perl -e 'alarm 60; exec @ARGV' "$RT/bin/wine" "$WORK/$exe.exe" 960 600 5 "$how" </dev/null >"$WORK/$exe.txt" 2>/dev/null &
      during=""
      for _ in $(seq 1 40); do
        if grep -q '^state' "$WORK/$exe.txt" 2>/dev/null; then perl -e 'select(undef, undef, undef, 0.5)'; during="$("$WORK/macstate")"; break; fi
        perl -e 'select(undef, undef, undef, 0.25)'
      done
      wait
      out="$(tr -d '\r' < "$WORK/$exe.txt")"
      state="$(echo "$out" | sed -n 's/^state: //p')"; pointer="$(echo "$out" | sed -n 's/^pointer: //p')"
      w="$(echo "$state" | sed -n 's/.* screen \([0-9]*\)x.*/\1/p')"; h="$(echo "$state" | sed -n 's/.* screen [0-9]*x\([0-9]*\).*/\1/p')"
      exe="$exe/$how"
      case "$out" in *"d3d9-fullscreen: ok"*) ;; *) bad="$bad $exe/$how:did-not-finish" ;; esac
      case "$state" in "window 0,0-$w,$h client ${w}x$h mode 960x600 "*) ;; *) bad="$bad $exe/$how:window($state)" ;; esac
      case "$pointer" in "set $((w/2)),$((h/2)) got $((w/2)),$((h/2)) client middle $((w/2)),$((h/2))") ;; *) bad="$bad $exe/$how:pointer($pointer)" ;; esac
      set -- $during
      [ "${1:-}" = "$mac_before" ] || bad="$bad $exe/$how:mac-mode-changed(${1:-none})"
      # the middle of the Mac's display, within the height of a menu bar
      if [ -n "${5:-}" ]; then
        dx=$(( ${2:-0} - $4 / 2 )); dy=$(( ${3:-0} - $5 / 2 ))
        [ "${dx#-}" -le 4 ] && [ "${dy#-}" -le 40 ] || bad="$bad $exe/$how:mac-pointer(${2:-},${3:-})"
      fi
    done
    "$RT/bin/wineserver" -k 2>/dev/null
    if [ -z "$bad" ]; then pass "Direct3D 9 full screen at 960x600 fills a Space, in exclusive mode and SDL's way: the Mac's mode is untouched, window and pointer agree (x64 and 32-bit)"
    else fail "Direct3D 9 full screen in a Space:$bad"; fi
  else
    fail "could not build the Direct3D 9 full-screen check"; tail -n 3 "$WORK/d9fs-build.log"
  fi
else
  echo "  - full-screen and Game Mode activation not checked: they cover the display (FINEWINE_TEST_FULLSCREEN=1 to run them)"
fi
"$RT/bin/wineserver" -k 2>/dev/null

# Direct3D 11 through DXMT: create a device, clear a render target on the GPU, read a pixel back.
# Run as a native ARM64 program and, when the x64 tools are there, as an x64 program under FEX.
if [ ! -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ]; then
  echo "  - Direct3D checks skipped: DXMT is not installed in this runtime (scripts/build-dxmt.sh all)"
else
  export WINEDLLPATH="$RT/lib/dxmt"
  if [ -d "$SRC/include" ] && "$RT/bin/winegcc" -b aarch64-windows -I"$SRC/include" -I"$SRC/include/msvcrt" \
       -I"$OBJ/include" -L"$RT/lib/wine/aarch64-windows" -mconsole -o "$WORK/d3d-arm64.exe" \
       "$REPO/tests/runtime/d3d11-clear.c" -ld3d11 -ldxgi -ldxguid -luuid >"$WORK/d3d-build.log" 2>&1; then
    out="$("$RT/bin/wine" "$WORK/d3d-arm64.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"d3d11-clear: ok"*) pass "Direct3D 11 on Metal, ARM64 program ($(echo "$out" | sed -n 's/^adapter: //p'))" ;;
      *) fail "Direct3D 11 (ARM64):"; echo "$out" | tail -n 3 ;; esac
  else
    fail "could not build tests/runtime/d3d11-clear.c for ARM64"; tail -n 3 "$WORK/d3d-build.log"
  fi
  if [ -x "$MINGW" ] && [ -f "$RT/lib/wine/aarch64-windows/xtajit64.dll.winestub" ]; then
    if "$MINGW" -O1 -o "$WORK/d3d-x64.exe" "$REPO/tests/runtime/d3d11-clear.c" -ld3d11 -ldxgi -ldxguid -luuid >"$WORK/d3d-build.log" 2>&1; then
      out="$("$RT/bin/wine" "$WORK/d3d-x64.exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"d3d11-clear: ok"*) pass "Direct3D 11 on Metal, x64 program under FEX" ;;
        *) fail "Direct3D 11 (x64 under FEX):"; echo "$out" | tail -n 3 ;; esac
    else
      fail "could not build tests/runtime/d3d11-clear.c for x64"; tail -n 3 "$WORK/d3d-build.log"
    fi
  fi
  # Direct3D 9 is older than anything DXMT covers and goes through WineD3D, also with DXMT selected.
  if [ "$have_x64" = 1 ]; then
    if "$MINGW" -O1 -o "$WORK/d3d9-x64.exe" "$REPO/tests/runtime/d3d9-clear.c" -ld3d9 >"$WORK/d3d9-build.log" 2>&1; then
      out="$("$RT/bin/wine" "$WORK/d3d9-x64.exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"adapter: Apple "*"d3d9-clear: ok"*) pass "Direct3D 9 through WineD3D, x64 program under FEX" ;;
        *) fail "Direct3D 9:"; echo "$out" | tail -n 3 ;; esac
    else
      fail "could not build tests/runtime/d3d9-clear.c"; tail -n 3 "$WORK/d3d9-build.log"
    fi
  fi
  # DLSS as MetalFX: NGX initialises on a DXMT device and NVAPI answers. x64 is what games are.
  if [ -f "$RT/lib/wine/aarch64-windows/nvngx.dll" ] && [ "$have_x64" = 1 ]; then
    if "$MINGW" -O1 -o "$WORK/dlss-x64.exe" "$REPO/tests/runtime/dlss-metalfx.c" -ld3d11 -ldxguid -luuid >"$WORK/dlss-build.log" 2>&1; then
      out="$(DXMT_ENABLE_NVEXT=1 "$RT/bin/wine" "$WORK/dlss-x64.exe" </dev/null 2>/dev/null | tr -d '\r')"
      case "$out" in *"dlss-metalfx: ok"*) pass "DLSS entry points (NGX and NVAPI) initialise on DXMT, x64 under FEX" ;;
        *) fail "DLSS through MetalFX:"; echo "$out" | tail -n 3 ;; esac
    else
      fail "could not build tests/runtime/dlss-metalfx.c"; tail -n 3 "$WORK/dlss-build.log"
    fi
  fi
  unset WINEDLLPATH
fi

# Chinese, Japanese and Korean text (tests/runtime/cjk.c): each East Asian code page converts,
# the ANSI code page follows the locale a prefix is started with (FineWine's "Language for
# non-Unicode programs" sets LC_CTYPE), every font programs ask for draws all three scripts
# through GDI, also with FineWine's Mac dialog font, and DirectWrite's fallback finds a font for
# each in each locale.
if "$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang" -O1 -mconsole -municode -o "$WORK/cjk.exe" "$REPO/tests/runtime/cjk.c" \
     -lgdi32 -ldwrite -luuid >"$WORK/cjk-build.log" 2>&1; then
  cjk(){ "$RT/bin/wineserver" -k 2>/dev/null; env -u LANG -u LC_ALL "$@" "$RT/bin/wine" "$WORK/cjk.exe" ${CJK_CP:-0} </dev/null 2>/dev/null | tr -d '\r'; }
  out="$(cjk)"
  case "$out" in *"cjk: all checks passed"*) pass "Chinese, Japanese and Korean: code pages convert, every font draws all three (GDI), DirectWrite falls back to fonts that have them" ;;
    *) fail "Chinese, Japanese and Korean text:"; echo "$out" | grep -E "^FAIL" | head -n 5 ;; esac
  bad=""
  for pair in ja_JP:932 zh_CN:936 zh_TW:950 ko_KR:949; do
    out="$(CJK_CP="${pair#*:}" cjk LC_CTYPE="${pair%:*}.UTF-8")"
    case "$out" in *"cjk: all checks passed"*) ;; *) bad="$bad ${pair%:*}" ;; esac
  done
  [ -z "$bad" ] && pass "with each East Asian language for non-Unicode programs, the ANSI code page is that language's (932, 936, 950, 949) and text still draws" \
    || fail "language for non-Unicode programs:$bad"
  for name in "MS Shell Dlg" "MS Shell Dlg 2" "Tahoma"; do
    "$RT/bin/wine" reg add 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes' /v "$name" /d "Helvetica Neue" /f >/dev/null 2>&1
  done
  out="$(cjk)"
  case "$out" in *"cjk: all checks passed"*) pass "the same with FineWine's Mac dialog font (Helvetica Neue for MS Shell Dlg and Tahoma)" ;;
    *) fail "Chinese, Japanese and Korean text with the Mac dialog font:"; echo "$out" | grep -E "^FAIL" | head -n 5 ;; esac
else
  fail "could not build tests/runtime/cjk.c"; tail -n 3 "$WORK/cjk-build.log"
fi

# "Lucida Console" is a Mac monospaced font (runtime patch 0129, from Proton 11.0-3): without
# it Wine falls back to a proportional font and text laid out in columns overlaps.
if "$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang" -O1 -o "$WORK/lucida-console.exe" "$REPO/tests/runtime/lucida-console.c" \
     -lgdi32 >"$WORK/lucida-console-build.log" 2>&1; then
  out="$("$RT/bin/wine" "$WORK/lucida-console.exe" </dev/null 2>/dev/null | tr -d '\r')"
  case "$out" in *"lucida-console: ok"*) pass "Lucida Console is a fixed-pitch Mac font" ;;
    *) fail "Lucida Console:"; echo "$out" | head -n 2 ;; esac
else
  fail "could not build tests/runtime/lucida-console.c"; tail -n 3 "$WORK/lucida-console-build.log"
fi

# The Dock icon (tests/runtime/app-icon.c, icons from tests/runtime/make-icons.py): every size of
# a program's own icon reaches the Dock, a window's larger icon replaces a small one (from a file,
# and from another module's group), Wine's stand-in logo never does, and the icon is drawn as a
# Mac app icon (1024 pixels) unless FINEWINE_MAC_ICONS=0. Each case shows a window for 2 seconds.
ICONS="$WORK/icons"
MINGWA="$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-clang"
if python3 -I "$REPO/tests/runtime/make-icons.py" "$ICONS" >"$WORK/icon-build.log" 2>&1 \
   && ( for k in round tiny; do printf '1 ICON "%s/%s.ico"\n' "$ICONS" "$k" > "$ICONS/$k.rc" \
        && "$REPO/build/llvm-mingw/bin/aarch64-w64-mingw32-windres" "$ICONS/$k.rc" -O coff -o "$ICONS/$k.res" \
        && "$MINGWA" -O1 -mwindows -o "$ICONS/icon-$k.exe" "$REPO/tests/runtime/app-icon.c" "$ICONS/$k.res" || exit 1; done ) >>"$WORK/icon-build.log" 2>&1; then
  dock(){ local out="$1"; shift; rm -f "${out:?}"; FINEWINE_APP_ICON_DUMP="$out" WINEDEBUG=+macdrv,+image "$RT/bin/wine" "$@" </dev/null 2>&1 | tr -d '\r'; }
  width(){ [ -f "$1" ] && sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/{print $2}'; }
  log1="$(dock "$ICONS/round.png" "$ICONS/icon-round.exe" own)"
  case "$log1" in *"offered 4 images, largest 256 pixels"*) [ "$(width "$ICONS/round.png")" = 1024 ] \
      && pass "the Dock gets every size of a program's icon (4 of 4, up to 256 pixels), drawn as a 1024-pixel Mac app icon" \
      || fail "Dock icon not drawn as a Mac app icon (width $(width "$ICONS/round.png"))" ;;
    *) fail "the Dock did not get every size of the program's icon:"; echo "$log1" | grep -E "offered|entry" | head -n 5 ;; esac
  # Game Mode's menu and notice take the icon from the bundle on disk, not from the Dock.
  bundle="$(find "$WINEPREFIX/.finewine-apps" -maxdepth 2 -name 'icon-round*.app' 2>/dev/null | head -n 1)"
  if [ -n "$bundle" ] && [ "$(plutil -extract CFBundleIconFile raw "$bundle/Contents/Info.plist" 2>/dev/null)" = AppIcon ] \
     && sips -g pixelWidth "$bundle/Contents/Resources/AppIcon.icns" 2>/dev/null | grep -q 'pixelWidth: 1024'; then
    pass "the program's bundle carries its icon too (AppIcon.icns, 1024 pixels), which is what Game Mode shows"
  else fail "no icon in the program's bundle (${bundle:-no bundle found})"; fi
  log2="$(dock "$ICONS/tiny.png" "$ICONS/icon-tiny.exe" own)"
  case "$log2" in *"Dock icon now 32 pixels"*) case "$log2" in *"Dock icon now 256"*) fail "Wine's stand-in icon replaced a program's own" ;;
      *) pass "a window without an icon does not put Wine's logo in the Dock in place of the program's own" ;; esac ;;
    *) fail "a 32-pixel program got no Dock icon" ;; esac
  log3="$(dock "$ICONS/file.png" "$ICONS/icon-tiny.exe" file "Z:$ICONS/round.ico")"
  log4="$(dock "$ICONS/module.png" "$ICONS/icon-tiny.exe" module "Z:$ICONS/icon-round.exe")"
  case "$log3|$log4" in *"Dock icon now 256 pixels"*"|"*"Dock icon now 256 pixels"*)
      pass "a window's 256-pixel icon replaces a program's 32-pixel one: loaded from a file, and from another module's group" ;;
    *) fail "a window's larger icon did not reach the Dock (file: $(echo "$log3" | grep -c 'now 256'), module: $(echo "$log4" | grep -c 'now 256'))" ;; esac
  FINEWINE_MAC_ICONS=0 dock "$ICONS/plain.png" "$ICONS/icon-round.exe" own >/dev/null
  [ "$(width "$ICONS/plain.png")" = 256 ] && pass "FINEWINE_MAC_ICONS=0 leaves the icon as it is" \
    || fail "FINEWINE_MAC_ICONS=0 still changed the icon (width $(width "$ICONS/plain.png"))"
else
  fail "could not build the Dock icon test programs"; tail -n 3 "$WORK/icon-build.log"
fi
"$RT/bin/wineserver" -k 2>/dev/null

# MSync announces itself only once per user session, so the check is that the prefix boots
# with it switched on; a broken MSync hangs or aborts here.
# Switching to a Wine program made Wine read every display again (modes, EDID, GPUs, registry) on
# the program's message thread: 2.4 seconds in a game at each switch back to it. It now does so
# only when the displays changed (patch 0033). The check switches apps, so it runs only when asked.
if [ "${FINEWINE_TEST_ACTIVATE:-0}" = 1 ] && [ -x "$MINGW" ] && "$MINGW" -O1 -o "$WORK/idle-window.exe" "$REPO/tests/runtime/idle-window.c" -luser32 -lgdi32 >"$WORK/idle-build.log" 2>&1; then
  WINEDEBUG=trace+display "$RT/bin/wine" "$WORK/idle-window.exe" 9 >"$WORK/idle.out" 2>"$WORK/idle.err" </dev/null &
  for _ in $(seq 1 60); do grep -c ready "$WORK/idle.out" >/dev/null 2>&1 && break; sleep 0.25; done
  sleep 1; idle_pid="$(pgrep -f 'idle-window.exe' | head -n 1)"
  swift "$REPO/tests/runtime/activate.swift" "$idle_pid" 3 >/dev/null 2>&1
  sleep 1; reads="$(grep -c 'GPU count' "$WORK/idle.err")"; wait
  if [ "$reads" -le 1 ]; then pass "switching to a program three times read the displays $reads time(s), not three"
  else fail "switching to a program three times read the displays $reads times"; fi
else
  echo "  - display reads on switching to a program not checked: it switches apps (FINEWINE_TEST_ACTIVATE=1 to run it)"
fi

# Discord finds a game by the file name of a running app that is not in a bundle and has a
# window. A program runs from a bundle of its own name, so the Mac driver starts a small
# program next to it under the Windows file name (patch 0039, runtime-extras/presence-helper):
# it must be there with the program's folder and file name while the program shows a window,
# and gone when the program ends.
if [ -x "$RT/lib/wine/aarch64-unix/finewine-presence" ] && [ -x "$MINGW" ] \
   && "$MINGW" -O1 -o "$WORK/presence-game.exe" "$REPO/tests/runtime/idle-window.c" -luser32 -lgdi32 >"$WORK/presence-build.log" 2>&1; then
  mkdir -p "$WINEPREFIX/drive_c/Presence Test"
  cp "$WORK/presence-game.exe" "$WINEPREFIX/drive_c/Presence Test/presence-game.exe"
  "$RT/bin/wine" 'C:\Presence Test\presence-game.exe' 4 </dev/null >/dev/null 2>&1 &
  presence_pid=$!; seen=0
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
    case "$(ps -axww -o command)" in *"/.finewine-apps/presence/Presence Test/presence-game.exe "*) seen=1; break ;; esac
    kill -0 "$presence_pid" 2>/dev/null || break
    perl -e 'select(undef, undef, undef, 0.1)'
  done
  wait "$presence_pid" 2>/dev/null
  # The program's process can take a few seconds to finish after its launcher has returned.
  left=1
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
    case "$(ps -axww -o command)" in *"/.finewine-apps/presence/Presence Test/presence-game.exe "*) ;; *) left=0; break ;; esac
    perl -e 'select(undef, undef, undef, 0.5)'
  done
  if [ "$seen" = 1 ] && [ "$left" = 0 ]; then pass "a program has a stand-in under its Windows file name while it runs (for Discord)"
  else fail "presence stand-in: seen=$seen still-there=$left"; ps -axww -o pid,ppid,etime,command | grep -E "presence|Presence" | grep -v grep | cut -c1-260; fi
else
  echo "  - presence stand-in not checked: no finewine-presence in this runtime, or no llvm-mingw"
fi

# A Vulkan swap chain smaller than its window in display pixels is upscaled by MetalFX in
# MoltenVK (patches/moltenvk/0006), the switch for it can be thrown while the program runs,
# and a render size makes programs see a smaller screen (runtime patch 0040). The test
# prefix has Wine's Retina mode off, so on a display with two pixels to the point the
# program's 480x300 swap chain is half its window. A small window appears for a few seconds.
UPVKH="$REPO/build/moltenvk-finewine-src/Package/Release/MoltenVK/include"
if [ ! -x "$MINGW" ] || [ ! -f "$UPVKH/vulkan/vulkan_core.h" ]; then
  echo "  - Vulkan upscaling not checked: no llvm-mingw, or no Vulkan headers from the MoltenVK build"
elif ! "$MINGW" -O1 -I"$UPVKH" -o "$WORK/vulkan-upscale.exe" "$REPO/tests/runtime/vulkan-upscale.c" -luser32 -lgdi32 >"$WORK/upscale-build.log" 2>&1; then
  fail "could not build tests/runtime/vulkan-upscale.c"; tail -n 3 "$WORK/upscale-build.log"
else
  up_run(){ # log seconds [env...] -> runs the program, its output and MoltenVK's log in the file
    local log="$1" secs="$2"; shift 2
    env FINEWINE_GAME_PRESENCE=0 "$@" "$RT/bin/wine" "$WORK/vulkan-upscale.exe" "$secs" >"$log" 2>&1 </dev/null
  }
  up_run "$WORK/up-on.log" 2
  up_run "$WORK/up-off.log" 2 FINEWINE_METALFX_AUTO=0
  # started switched off, switched on from outside as the FineWine app does it
  up_run "$WORK/up-live.log" 6 FINEWINE_METALFX_AUTO=0 &
  up_pid=$!; live_pid=""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if grep -aq 'vulkan-upscale: ready' "$WORK/up-live.log" 2>/dev/null; then live_pid="$(pgrep -f 'vulkan-upscale.exe 6' | tail -n 1)"; break; fi
    perl -e 'select(undef, undef, undef, 0.25)'
  done
  [ -n "$live_pid" ] && for p in $(pgrep -f 'vulkan-upscale.exe 6'); do notifyutil -s "finewine.metalfx.$p" 1 >/dev/null 2>&1; done
  wait "$up_pid" 2>/dev/null
  base="$(tr -d '\r' <"$WORK/up-on.log" | sed -n 's/.*vulkan-upscale: ok .* screen \([0-9]*\)x\([0-9]*\).*/\1 \2/p')"
  # a render size: the display's modes are set up when Wine's server starts
  "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
  up_run "$WORK/up-size.log" 2 FINEWINE_RENDER_SCALE=75
  "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
  sized="$(tr -d '\r' <"$WORK/up-size.log" | sed -n 's/.*vulkan-upscale: ok .* screen \([0-9]*\)x\([0-9]*\).*/\1 \2/p')"
  bad=""
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && system_profiler SPDisplaysDataType 2>/dev/null | grep -q Retina; then
    grep -aq "MetalFX upscales the swapchain's 480 x 300 picture to 960 x 600" "$WORK/up-on.log" || bad="$bad not-upscaled"
    grep -aq "MetalFX upscales" "$WORK/up-off.log" && bad="$bad upscaled-when-off"
    grep -aq "upscaling of the swapchain switched on" "$WORK/up-live.log" || bad="$bad not-switched-live"
  fi
  for f in on off live size; do grep -aq 'vulkan-upscale: ok' "$WORK/up-$f.log" || bad="$bad program($f)"; done
  # 75% of the screen in each direction, to within a few pixels of rounding
  if [ -n "$base" ] && [ -n "$sized" ]; then
    set -- $base $sized
    [ $(( $3 * 100 - $1 * 75 )) -gt -1700 ] && [ $(( $3 * 100 - $1 * 75 )) -lt 1700 ] \
      && [ $(( $4 * 100 - $2 * 75 )) -gt -1700 ] && [ $(( $4 * 100 - $2 * 75 )) -lt 1700 ] || bad="$bad render-size($sized of $base)"
  else bad="$bad render-size(no sizes)"; fi
  if [ -z "$bad" ]; then pass "a Vulkan picture smaller than its window is upscaled with MetalFX, switched while running, and a render size shrinks the screen programs see ($sized of $base)"
  else fail "Vulkan upscaling:$bad"; grep -ah "FineWine\|vulkan-upscale" "$WORK"/up-*.log | tail -n 8; fi
fi

# Playback follows the Mac's output device (headphones connected while a game runs, patch
# 0041): a stream is given a new audio unit and must go on playing. The check does not change
# the Mac's output; it has the driver re-open the stream's device two seconds in, which is the
# same swap, and looks at how much the device took in each second. Silence is played.
if [ -x "$MINGW" ] && "$MINGW" -O1 -o "$WORK/audio-follow.exe" "$REPO/tests/runtime/audio-follow.c" -lole32 >"$WORK/audio-build.log" 2>&1; then
  out="$(FINEWINE_AUDIO_REOPEN_AFTER=2 "$RT/bin/wine" "$WORK/audio-follow.exe" 5 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  case "$out" in
    "audio-follow: no output device") echo "  - audio following the output device not checked: this Mac has no output device" ;;
    "audio-follow: ok rate "*)
      rate="$(printf '%s' "$out" | sed -n 's/.* rate \([0-9]*\) .*/\1/p')"
      slow=""
      # every second, the one with the swap in it included, the device took most of a second of audio
      for frames in ${out##*per-second }; do [ "$frames" -ge $(( rate * 3 / 4 )) ] || slow="$slow $frames"; done
      if [ -n "$rate" ] && [ -z "$slow" ]; then pass "playback carries on when a stream is moved to another audio unit (the Mac's output device changing)"
      else fail "audio stalled across the swap: $out"; fi ;;
    *) fail "audio-follow: $out" ;;
  esac
else
  echo "  - audio following the output device not checked: no llvm-mingw, or the test did not build"
fi

# 32-bit programs. macOS gives an arm64 process no memory below 4 GB, so a 32-bit program's
# 4 GB are a window higher up (patches/runtime/0043, patches/fex/0011). The suite covers what
# that touches: memory, threads, exceptions, code written at run time, window messages, a small
# window with controls shown for a moment, drawing, and starting another 32-bit program.
MINGW32="$REPO/build/llvm-mingw/bin/i686-w64-mingw32-clang"
export WINEPREFIX="$WORK/pfx1"
if [ ! -f "$RT/lib/wine/aarch64-windows/xtajit.dll" ] || [ ! -f "$RT/lib/wine/i386-windows/ntdll.dll" ]; then
  echo "  - 32-bit checks skipped: this runtime has no 32-bit side (scripts/build-fex.sh and build-finewine-runtime.sh)"
elif [ ! -x "$MINGW32" ]; then
  echo "  - 32-bit checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
elif "$MINGW32" -O1 -o "$WORK/suite32.exe" "$REPO/tests/runtime/suite32.c" -luser32 -lgdi32 -ladvapi32 >"$WORK/suite32-build.log" 2>&1; then
  if [ -f "$WINEPREFIX/drive_c/windows/syswow64/kernel32.dll" ]; then
    pass "a new prefix gets its 32-bit system folder ($(ls "$WINEPREFIX/drive_c/windows/syswow64" | wc -l | tr -d ' ') files)"
  else fail "a new prefix has no 32-bit system folder (syswow64)"; fi
  out="$(WINEMSYNC=0 "$RT/bin/wine" "$WORK/suite32.exe" </dev/null 2>/dev/null | tr -d '\r')"
  case "$out" in *"
0 failure(s)") pass "32-bit programs: $(echo "$out" | grep -c '^ok ') checks of memory, address space, threads, exceptions, x87, segments, generated code, window messages, drawing, child processes" ;;
    *) fail "32-bit suite:"; echo "$out" | grep -v '^ok ' | tail -n 8 ;; esac
  # MSync is decided when a prefix's server starts, so the server is stopped first.
  "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
  out="$(WINEMSYNC=1 "$RT/bin/wine" "$WORK/suite32.exe" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
  case "$out" in "0 failure(s)") pass "32-bit programs: the same with MSync on" ;;
    *) fail "32-bit suite with MSync on: $out" ;; esac
  "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
  out="$("$RT/bin/wine" 'C:\windows\syswow64\cmd.exe' /c 'echo %PROCESSOR_ARCHITECTURE%' </dev/null 2>/dev/null | tr -d '\r')"
  case "$out" in x86) pass "the 32-bit command prompt runs and sees an x86 processor" ;;
    *) fail "32-bit cmd.exe printed: $out" ;; esac
  # A library whose imports are missing does not stay mapped (patches/runtime/0046): 32-bit and x64.
  mkdir -p "$WORK/fl32" "$WORK/fl64"; fl_ok=1
  for pair in "fl32:$MINGW32" "fl64:$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang"; do
    d="$WORK/${pair%%:*}"; cc="${pair#*:}"
    ( cd "$d" && "$cc" -shared -DDEP -o dep.dll "$REPO/tests/runtime/failed-load.c" \
        && "$cc" -shared -DBIG -o big.dll "$REPO/tests/runtime/failed-load.c" -L. -l:dep.dll \
        && "$cc" -O1 -o failed-load.exe "$REPO/tests/runtime/failed-load.c" && rm dep.dll ) >"$d/build.log" 2>&1 || fl_ok=0
  done
  if [ "$fl_ok" = 1 ]; then
    one="$(cd "$WORK/fl32" && "$RT/bin/wine" failed-load.exe </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$(cd "$WORK/fl64" && "$RT/bin/wine" failed-load.exe </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "failed-load: ok|failed-load: ok") pass "a library whose imports are missing is unmapped again: 32-bit and x64" ;;
      *) fail "a library that failed to load stays mapped (32-bit: '$one', x64: '$two')" ;; esac
  else
    fail "could not build tests/runtime/failed-load.c"; tail -n 3 "$WORK/fl32/build.log" "$WORK/fl64/build.log"
  fi
  # Direct3D 11 from a 32-bit program, through DXMT's 32-bit Windows side: off screen, then
  # into a window (a small one appears for a moment).
  if [ ! -f "$RT/lib/dxmt/i386-windows/d3d11.dll" ]; then
    echo "  - 32-bit Direct3D 11 checks skipped: DXMT has no 32-bit side in this runtime (scripts/build-dxmt.sh build install)"
  elif "$MINGW32" -O1 -o "$WORK/d3d-32.exe" "$REPO/tests/runtime/d3d11-clear.c" -ld3d11 -ldxgi -ldxguid -luuid >"$WORK/d3d32-build.log" 2>&1 \
       && "$MINGW32" -O1 -o "$WORK/d3dwin-32.exe" "$REPO/tests/runtime/d3d11-window.c" -ld3d11 -ldxgi -ldxguid -luuid >>"$WORK/d3d32-build.log" 2>&1; then
    out="$(WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3d-32.exe" </dev/null 2>/dev/null | tr -d '\r')"
    case "$out" in *"d3d11-clear: ok"*) pass "Direct3D 11 on Metal, 32-bit program ($(echo "$out" | sed -n 's/^adapter: //p'))" ;;
      *) fail "Direct3D 11 from a 32-bit program: $(echo "$out" | tail -n 1)" ;; esac
    out="$(WINEDLLPATH="$RT/lib/dxmt" "$RT/bin/wine" "$WORK/d3dwin-32.exe" 0 0 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$out" in "d3d11-window: ok") pass "Direct3D 11 presents into a window from a 32-bit program" ;;
      *) fail "Direct3D 11 could not present into a window from a 32-bit program: '$out'" ;; esac
  else
    fail "could not build the Direct3D 11 test programs as 32-bit"; tail -n 3 "$WORK/d3d32-build.log"
  fi
  # Direct3D 9 from a 32-bit program, which is what most 32-bit games use. It goes through
  # WineD3D's OpenGL renderer and Wine's OpenGL call layer (patches/runtime/0044): a device and a
  # clear, then buffers, a texture, a draw from memory, a read-back and presenting into a window
  # (a small one appears for a moment). The OpenGL program checks the arguments that are an
  # address or an offset into a buffer; it and the drawing test are also run as x64.
  if "$MINGW32" -O1 -o "$WORK/d3d9-32.exe" "$REPO/tests/runtime/d3d9-clear.c" -ld3d9 >"$WORK/d3d9-32-build.log" 2>&1 \
     && "$MINGW32" -O1 -o "$WORK/d3d9draw-32.exe" "$REPO/tests/runtime/d3d9-draw.c" -ld3d9 >>"$WORK/d3d9-32-build.log" 2>&1 \
     && "$MINGW32" -O1 -o "$WORK/glo-32.exe" "$REPO/tests/runtime/gl-buffer-offsets.c" -lopengl32 -lgdi32 >>"$WORK/d3d9-32-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang" -O1 -o "$WORK/d3d9draw-x64.exe" "$REPO/tests/runtime/d3d9-draw.c" -ld3d9 >>"$WORK/d3d9-32-build.log" 2>&1 \
     && "$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang" -O1 -o "$WORK/glo-x64.exe" "$REPO/tests/runtime/gl-buffer-offsets.c" -lopengl32 -lgdi32 >>"$WORK/d3d9-32-build.log" 2>&1; then
    # With a time limit: closing an OpenGL context in the Mac driver hangs once in a while (a
    # known fault, see docs/project-information/25), and the script must not hang with it.
    # perl's alarm stands in for `timeout`, which macOS does not have.
    last(){ perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$1" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
            pkill -f "$(basename "$1")" 2>/dev/null || true; }
    out="$(last "$WORK/d3d9-32.exe")"
    case "$out" in "d3d9-clear: ok") pass "Direct3D 9, 32-bit program: device, clear, read back" ;;
      *) fail "Direct3D 9 from a 32-bit program: '$out'" ;; esac
    one="$(last "$WORK/d3d9draw-x64.exe")"; two="$(last "$WORK/d3d9draw-32.exe")"
    case "$one|$two" in "d3d9-draw: ok|d3d9-draw: ok") pass "Direct3D 9 draws from buffers, a texture and memory, and presents into a window: x64 and 32-bit" ;;
      *) fail "Direct3D 9 drawing (x64: '$one', 32-bit: '$two')" ;; esac
    # The same drawing on Vulkan, which is DXVK's Direct3D 9 on the runtime's MoltenVK (the
    # prefix setting "Direct3D 9 and older on Vulkan"; scripts/build-dxvk.sh). The 32-bit runs
    # are also the check of Vulkan in a 32-bit program (patch 0048). "msaa" is an antialiased
    # back buffer, as a game with antialiasing on has.
    if [ -f "$RT/lib/dxvk/i386-windows/d3d9.dll" ] && [ -f "$RT/lib/dxvk/aarch64-windows/d3d9.dll" ]; then
      dxvk(){ WINEDLLPATH="$RT/lib/dxvk:$RT/lib/dxmt" FINEWINE_DXVK_FEATURES=1 DXVK_LOG_LEVEL=none "$@"; }
      one="$(dxvk last "$WORK/d3d9draw-x64.exe")"; two="$(dxvk last "$WORK/d3d9draw-32.exe")"
      case "$one|$two" in "d3d9-draw: ok|d3d9-draw: ok") pass "Direct3D 9 on Vulkan (DXVK) draws and presents: x64 and 32-bit" ;;
        *) fail "Direct3D 9 on Vulkan (x64: '$one', 32-bit: '$two')" ;; esac
      out="$(dxvk perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$WORK/d3d9draw-32.exe" msaa </dev/null 2>&1 | tr -d '\r')"
      pkill -f d3d9draw-32.exe 2>/dev/null || true
      case "$out" in
        *mvk-error*) fail "Direct3D 9 on Vulkan with antialiasing: MoltenVK reports an error" ;;
        *"d3d9-draw: ok"*) pass "Direct3D 9 on Vulkan (DXVK) with an antialiased back buffer (32-bit)" ;;
        *) fail "Direct3D 9 on Vulkan with antialiasing: '$(printf '%s' "$out" | tail -n 1)'" ;; esac
    else
      fail "the runtime has no DXVK (lib/dxvk): run scripts/build-dxvk.sh"
    fi
    # Every texture format on both of WineD3D's renderers (patch 0050; its Vulkan renderer is
    # not what the prefix setting uses, but it is kept working): the Vulkan renderer must offer
    # what the OpenGL one offers and draw the same: whole textures, parts of them, each mip level
    # and the sampler's largest level (patch 0052). Left out of the comparison: the refilled
    # cases (ATI formats have an odd pitch), the gamma cases (the Vulkan renderer has no sRGB
    # reading or writing for Direct3D 9 yet), X1R5G5B5, which differs by one step of rounding,
    # and three rare formats the Vulkan renderer does not have.
    if "$MINGW32" -O1 -o "$WORK/d3d9formats-32.exe" "$REPO/tests/runtime/d3d9-formats.c" -ld3d9 >>"$WORK/d3d9-32-build.log" 2>&1; then
      formats(){ perl -e 'alarm 300; exec @ARGV' "$RT/bin/wine" "$WORK/d3d9formats-32.exe" </dev/null 2>/dev/null | tr -d '\r' \
                 | grep -E ' (managed|updated|dynamic|large|parts|repart|level|maxlevel|unsupported)|^d3d9-formats' \
                 | grep -vE '^(X1R5G5B5|X4R4G4B4|L6V5U5|X8L8V8U8) '
                 pkill -f d3d9formats-32.exe 2>/dev/null || true; }
      formats > "$WORK/formats-gl.txt"; WINE_D3D_CONFIG=renderer=vulkan formats > "$WORK/formats-vk.txt"
      if grep -q "d3d9-formats: done" "$WORK/formats-vk.txt" && cmp -s "$WORK/formats-gl.txt" "$WORK/formats-vk.txt"; then
        pass "Direct3D 9 texture formats: the Vulkan renderer offers and draws what the OpenGL one does ($(grep -c . "$WORK/formats-vk.txt") cases)"
      else
        fail "Direct3D 9 texture formats differ between OpenGL and Vulkan"; diff "$WORK/formats-gl.txt" "$WORK/formats-vk.txt" | head -n 8
      fi
      # The same on DXVK. Its output is not compared line by line with WineD3D's: it has
      # formats WineD3D lacks and rounds a few differently. It has to get through, and to
      # have the formats games are made of.
      WINEDLLPATH="$RT/lib/dxvk:$RT/lib/dxmt" FINEWINE_DXVK_FEATURES=1 DXVK_LOG_LEVEL=none formats > "$WORK/formats-dxvk.txt"
      missing="$(grep -E '^(A8R8G8B8|X8R8G8B8|R5G6B5|L8|A8L8|A8|DXT1|DXT3|DXT5|ATI2|RGBA16F) +unsupported' "$WORK/formats-dxvk.txt" | awk '{print $1}' | tr '\n' ' ')"
      if grep -q "d3d9-formats: done" "$WORK/formats-dxvk.txt" && [ -z "$missing" ]; then
        pass "Direct3D 9 texture formats on DXVK ($(grep -c . "$WORK/formats-dxvk.txt") cases)"
      else
        fail "Direct3D 9 texture formats on DXVK (not supported: ${missing:-none}; finished: $(grep -c 'd3d9-formats: done' "$WORK/formats-dxvk.txt"))"
      fi
    else
      fail "could not build the Direct3D 9 format test"
    fi
    # The same drawing on mtld3d, Direct3D 9 straight to Metal (scripts/build-mtld3d.sh): mtld3d
    # writes a log per process into mtld3d-logs beside the program, which shows that it, not
    # WineD3D, drew. The 32-bit run goes through patches/mtld3d (the memory window).
    if [ -f "$RT/lib/mtld3d/aarch64-windows/d3d9.dll" ]; then
      bad=""
      for exe in d3d9draw-x64 d3d9draw-32; do
        [ "$exe" = d3d9draw-32 ] && [ ! -f "$RT/lib/mtld3d/i386-windows/d3d9.dll" ] && { printf '  - %s\n' "mtld3d for 32-bit programs not installed (no built mtld3d.so)"; continue; }
        before="$(ls "$WORK/mtld3d-logs/$exe-"*.log 2>/dev/null | wc -l | tr -d ' ')"
        out="$(WINEDLLPATH="$RT/lib/mtld3d" perl -e 'alarm 90; exec @ARGV' "$RT/bin/wine" "$WORK/$exe.exe" </dev/null 2>"$WORK/$exe-mtld3d.err" | tr -d '\r' | tail -n 1)"
        pkill -f "$exe.exe" 2>/dev/null || true
        after="$(ls "$WORK/mtld3d-logs/$exe-"*.log 2>/dev/null | wc -l | tr -d ' ')"
        if [ "$out" != "d3d9-draw: ok" ] || [ "$after" -le "$before" ]; then
          bad="$bad $exe: '$out' (logs $before -> $after);"; grep -v '^\[mvk-\|^\t' "$WORK/$exe-mtld3d.err" | tail -n 4
          cp "$WORK/$exe-mtld3d.err" "$REPO/build/mtld3d-suite-$exe.err" 2>/dev/null || true
        fi
      done
      if [ -z "$bad" ]; then pass "Direct3D 9 on Metal (mtld3d) draws and presents: x64 and 32-bit"
      else fail "Direct3D 9 on Metal (mtld3d):$bad"; fi
    else
      printf '  - %s\n' "Direct3D 9 on Metal not checked: the runtime has no mtld3d (scripts/build-mtld3d.sh)"
    fi
    # OpenGL 1.x on Direct3D 9 (GLDirect, scripts/build-gldirect.sh): a textured triangle with
    # fog and an alpha test, read back with glReadPixels. On Wine's own OpenGL this is a real
    # check, and it checks the test itself. Through GLDirect (beside the program, where Wine
    # takes a native opengl32 from) and DXVK's Direct3D 9 it needs runtime patch 0090 (fx_2_0
    # shaders and samplers in Wine's effect compiler).
    # no3d keeps WineD3D's OpenGL renderer from starting on GLDirect.
    if "$MINGW32" -O1 -o "$WORK/glod3d9-32.exe" "$REPO/tests/runtime/gl-on-d3d9.c" -lopengl32 -lgdi32 >>"$WORK/d3d9-32-build.log" 2>&1; then
      out="$(last "$WORK/glod3d9-32.exe")"
      case "$out" in "gl-on-d3d9: ok "*) pass "OpenGL 1.x texture, fog and alpha test on Wine's OpenGL (32-bit)" ;;
        *) fail "OpenGL 1.x texture, fog and alpha test on Wine's OpenGL: '$out'" ;; esac
      gld="$RT/lib/gldirect/i386-windows"
      if [ -f "$gld/opengl32.dll" ] && [ -f "$RT/lib/dxvk/i386-windows/d3d9.dll" ]; then
        mkdir -p "$WORK/gldirect"
        cp "$WORK/glod3d9-32.exe" "$gld/opengl32.dll" "$gld/gldirect.ini" "$WORK/gldirect/"
        out="$(WINEDLLOVERRIDES="$WINEDLLOVERRIDES;opengl32=n,b" WINE_D3D_CONFIG=renderer=no3d WINEDLLPATH="$RT/lib/dxvk:$RT/lib/dxmt" FINEWINE_DXVK_FEATURES=1 DXVK_LOG_LEVEL=none last "$WORK/gldirect/glod3d9-32.exe")"
        case "$out" in
          "gl-on-d3d9: ok GLDirect"*) pass "OpenGL 1.x through GLDirect on DXVK (32-bit): ${out#gl-on-d3d9: ok }" ;;
          *) fail "OpenGL 1.x through GLDirect on DXVK (32-bit): '$out'" ;;
        esac
      else
        printf '  - %s\n' "OpenGL 1.x through GLDirect not checked: this runtime has no lib/gldirect or no DXVK"
      fi
    else
      fail "could not build tests/runtime/gl-on-d3d9.c"
    fi
    one="$(last "$WORK/glo-x64.exe")"; two="$(last "$WORK/glo-32.exe")"
    case "$one|$two" in "gl-buffer-offsets: ok|gl-buffer-offsets: ok") pass "OpenGL arguments that are an address or a buffer offset: x64 and 32-bit" ;;
      *) fail "OpenGL addresses and buffer offsets (x64: '$one', 32-bit: '$two')" ;; esac
  else
    fail "could not build the Direct3D 9 and OpenGL test programs"; tail -n 3 "$WORK/d3d9-32-build.log"
  fi
else
  fail "could not build tests/runtime/suite32.c"; tail -n 3 "$WORK/suite32-build.log"
fi

# The Mac's open and save panels in place of the Windows file dialogs (runtime patch 0056).
# The item dialog, GetOpenFileName / GetSaveFileName and SHBrowseForFolder are each given the
# answer a person would give in the panel, as Unix paths, and must hand the program the
# Windows paths the way the Windows dialog does. No panel appears, except in the last two
# checks, where a real one is on screen for a second or two and nobody has to touch it.
FDM="$REPO/build/llvm-mingw/bin"
if [ ! -x "$FDM/x86_64-w64-mingw32-clang" ]; then
  echo "  - file dialog checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  fd_ok=1
  for pair in "x86_64:fd-x64" "aarch64:fd-arm64" "i686:fd-32"; do
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/${pair##*:}.exe" "$REPO/tests/runtime/file-dialogs.c" \
      -lole32 -lshell32 -lcomdlg32 -lshlwapi -luuid >>"$WORK/fd-build.log" 2>&1 || fd_ok=0
  done
  if [ "$fd_ok" = 1 ]; then
    FD="$WINEPREFIX/drive_c/fwdlg"; FDOUT="$WORK/fd outside"
    mkdir -p "$FD/sub" "$FDOUT"; echo a > "$FD/a.txt"; echo b > "$FD/b.txt"; echo o > "$FDOUT/o.txt"
    fdrun(){   # <answer> <filter or ""> <delay or ""> <program> <mode> [expected...]
      local answer="$1" filter="$2" delay="$3"; shift 3
      ( export FINEWINE_FILE_PANEL_ANSWER="$answer"
        [ -n "$filter" ] && export FINEWINE_FILE_PANEL_ANSWER_FILTER="$filter"
        [ -n "$delay" ] && export FINEWINE_FILE_PANEL_ANSWER_DELAY="$delay"
        "$RT/bin/wine" "$@" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1 )
    }
    nl=$'\n'
    for exe in fd-x64 fd-arm64 fd-32; do
      bad=""
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$exe" != fd-32 ] || continue
      e="$WORK/$exe.exe"
      [ "$(fdrun "$FD/a.txt" 2 "" "$e" open 'C:\fwdlg\a.txt')" = "file-dialogs open: ok" ] || bad="$bad open"
      [ "$(fdrun "$FD/a.txt$nl$FD/b.txt" "" "" "$e" open-multi 'C:\fwdlg\a.txt' 'C:\fwdlg\b.txt')" = "file-dialogs open-multi: ok" ] || bad="$bad open-multi"
      [ "$(fdrun "$FD/sub" "" "" "$e" folder 'C:\fwdlg\sub')" = "file-dialogs folder: ok" ] || bad="$bad folder"
      [ "$(fdrun "$FD/new file.txt" "" "" "$e" save 'C:\fwdlg\new file.txt')" = "file-dialogs save: ok" ] || bad="$bad save"
      [ "$(fdrun "$FD/a.txt" 2 "" "$e" ofn 'C:\fwdlg\a.txt')" = "file-dialogs ofn: ok" ] || bad="$bad ofn"
      [ "$(fdrun "$FD/a.txt$nl$FD/b.txt" "" "" "$e" ofn-multi 'C:\fwdlg' a.txt b.txt)" = "file-dialogs ofn-multi: ok" ] || bad="$bad ofn-multi"
      [ "$(fdrun "$FD/sub" "" "" "$e" browse 'C:\fwdlg\sub')" = "file-dialogs browse: ok" ] || bad="$bad browse"
      [ "$(fdrun cancel "" "" "$e" cancel)" = "file-dialogs cancel: ok" ] || bad="$bad cancel"
      # outside the prefix: through drive Z:
      [ "$(fdrun "$FDOUT/o.txt" 2 "" "$e" open "Z:$(printf '%s' "$FDOUT/o.txt" | tr / '\\')")" = "file-dialogs open: ok" ] || bad="$bad outside-the-prefix"
      if [ -z "$bad" ]; then pass "file dialogs answer through the Mac's panels, $exe: item dialog, GetOpenFileName, SHBrowseForFolder"
      else fail "file dialogs through the Mac's panels, $exe, wrong in:$bad"; fi
    done
    one="$(FINEWINE_NATIVE_FILE_DIALOGS=0 "$RT/bin/wine" "$WORK/fd-x64.exe" enabled </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    two="$("$RT/bin/wine" "$WORK/fd-x64.exe" enabled </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one|$two" in "file-dialogs enabled: no|file-dialogs enabled: yes") pass "FINEWINE_NATIVE_FILE_DIALOGS=0 turns the Mac's panels off" ;;
      *) fail "the switch for the Mac's panels (off: '$one', on: '$two')" ;; esac
    # With a real panel on screen: an answer that comes after a delay, and a program that
    # closes its dialog itself.
    one="$(fdrun "$FD/sub" "" 1200 "$WORK/fd-x64.exe" folder 'C:\fwdlg\sub')"
    two="$(fdrun cancel "" 30000 "$WORK/fd-x64.exe" close)"
    case "$one|$two" in "file-dialogs folder: ok|file-dialogs close: ok") pass "a real open panel is shown, answers, and closes when the program closes its dialog" ;;
      *) fail "a real open panel (answer after a delay: '$one', closed by the program: '$two')" ;; esac
  else
    fail "could not build tests/runtime/file-dialogs.c"; tail -n 3 "$WORK/fd-build.log"
  fi
fi

# Wine's own windows drawn as a Mac's (runtime patch 0103). Message boxes: the alert's answer is
# set from outside (FINEWINE_ALERT_ANSWER, the index of the button, the default one first), no
# alert appears, and MessageBox must return the Windows id of that button. Controls: a window of
# controls is shown for a moment, classic and themed (comctl32 6), and its default push button
# must be in the accent colour; with FINEWINE_MAC_CONTROLS=0 it must not be.
if [ ! -x "$FDM/x86_64-w64-mingw32-clang" ]; then
  echo "  - Mac look checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  ml_ok=1
  for pair in "x86_64:ml-x64" "aarch64:ml-arm64" "i686:ml-32"; do
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/${pair##*:}.exe" "$REPO/tests/runtime/mac-look.c" \
      -lcomctl32 -lgdi32 -luser32 >>"$WORK/ml-build.log" 2>&1 || ml_ok=0
  done
  if [ "$ml_ok" = 1 ]; then
    mlbox(){   # <answer index> <program> <type> <expected id>
      FINEWINE_ALERT_ANSWER="$1" "$RT/bin/wine" "$WORK/$2.exe" msgbox "$3" "$4" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
    }
    for exe in ml-x64 ml-arm64 ml-32; do
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$exe" != ml-32 ] || continue
      bad=""
      [ "$(mlbox 0 $exe 0 1)" = "mac-look msgbox: ok" ] || bad="$bad ok"
      [ "$(mlbox 0 $exe 260 7)" = "mac-look msgbox: ok" ] || bad="$bad yesno-default-no"
      [ "$(mlbox 1 $exe 260 6)" = "mac-look msgbox: ok" ] || bad="$bad yesno-second"
      [ "$(mlbox 2 $exe 3 2)" = "mac-look msgbox: ok" ] || bad="$bad yesnocancel"
      [ "$(mlbox 1 $exe 2 4)" = "mac-look msgbox: ok" ] || bad="$bad abortretryignore"
      if [ -z "$bad" ]; then pass "message boxes answer through Mac alerts, $exe"
      else fail "message boxes through Mac alerts, $exe, wrong in:$bad"; fi
    done
    for exe in ml-arm64 ml-x64; do
      one="$("$RT/bin/wine" "$WORK/$exe.exe" controls 'C:\ml-classic.bmp' </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      two="$("$RT/bin/wine" "$WORK/$exe.exe" controls 'C:\ml-v6.bmp' v6 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
      case "$one|$two" in "mac-look controls: ok|mac-look controls: ok") pass "controls drawn by AppKit, classic and themed, $exe" ;;
        *) fail "controls drawn by AppKit, $exe (classic: '$one', themed: '$two')" ;; esac
    done
    one="$(FINEWINE_MAC_CONTROLS=0 "$RT/bin/wine" "$WORK/ml-arm64.exe" controls 'C:\ml-off.bmp' v6 </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one" in "mac-look controls: the default button is not in the accent colour"*) pass "FINEWINE_MAC_CONTROLS=0 hands the controls back to Wine's theme" ;;
      *) fail "the switch for AppKit controls ('$one')" ;; esac
  else
    fail "could not build tests/runtime/mac-look.c"; tail -n 3 "$WORK/ml-build.log"
  fi
fi

# Windows menus as Mac menus (runtime patch 0107). Pop-up menus: the item a person would click
# is set from outside (FINEWINE_MENU_ANSWER, its position, "/" into submenus), no menu appears,
# and TrackPopupMenu must return its id or post its WM_COMMAND, after WM_INITMENUPOPUP for the
# menu and its submenu. Menu bars: a window's bar is in the Mac's menu bar, so the window keeps
# no room for one; with FINEWINE_MAC_MENU_BAR=0 it does again.
if [ ! -x "$FDM/x86_64-w64-mingw32-clang" ]; then
  echo "  - Mac menu checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  nm_ok=1
  for pair in "x86_64:nm-x64" "aarch64:nm-arm64" "i686:nm-32"; do
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/${pair##*:}.exe" "$REPO/tests/runtime/native-menus.c" \
      -luser32 >>"$WORK/nm-build.log" 2>&1 || nm_ok=0
  done
  if [ "$nm_ok" = 1 ]; then
    nmrun(){   # <answer> <program> <mode> [expected id]
      FINEWINE_MENU_ANSWER="$1" "$RT/bin/wine" "$WORK/$2.exe" "$3" ${4:+"$4"} </dev/null 2>/dev/null | tr -d '\r' | tail -n 1
    }
    for exe in nm-x64 nm-arm64 nm-32; do
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$exe" != nm-32 ] || continue
      bad=""
      [ "$(nmrun 0 $exe popup 101)" = "native-menus popup: ok" ] || bad="$bad item"
      [ "$(nmrun 3/1 $exe popup 202)" = "native-menus popup: ok" ] || bad="$bad submenu-item"
      [ "$(nmrun 4 $exe popup 0)" = "native-menus popup: ok" ] || bad="$bad disabled-item"
      [ "$(nmrun cancel $exe popup 0)" = "native-menus popup: ok" ] || bad="$bad cancel"
      [ "$(nmrun 2 $exe command 102)" = "native-menus command: ok" ] || bad="$bad wm-command"
      [ "$(nmrun '' $exe menubar)" = "native-menus menubar: ok" ] || bad="$bad menu-bar"
      [ "$(nmrun 2 $exe combo)" = "native-menus combo: ok" ] || bad="$bad combo-box"
      if [ -z "$bad" ]; then pass "menus as Mac menus, $exe: pop-up menus, the menu bar and combo box lists"
      else fail "menus as Mac menus, $exe, wrong in:$bad"; fi
    done
    one="$(FINEWINE_MAC_MENU_BAR=0 "$RT/bin/wine" "$WORK/nm-arm64.exe" menubar </dev/null 2>/dev/null | tr -d '\r' | tail -n 1)"
    case "$one" in "native-menus menubar: AdjustWindowRect keeps room"*) pass "FINEWINE_MAC_MENU_BAR=0 keeps menu bars in their windows" ;;
      *) fail "the switch for menu bars in the Mac's menu bar ('$one')" ;; esac
  else
    fail "could not build tests/runtime/native-menus.c"; tail -n 3 "$WORK/nm-build.log"
  fi
fi

# Taskbar progress and balloons (runtime patch 0108), task dialogs, SHMessageBoxCheck, message
# boxes with Help or their own icon, and the colour and font panels (runtime patch 0109).
# Answers come from outside (FINEWINE_ALERT_ANSWER "button,radio,check box",
# FINEWINE_PICKER_ANSWER), so no alert or panel appears. The balloon check makes macOS ask once
# whether notifications may be shown, so it only runs with FINEWINE_TEST_NOTIFICATIONS=1.
if [ ! -x "$FDM/x86_64-w64-mingw32-clang" ]; then
  echo "  - Dock, notification and dialog checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  md_ok=1
  for pair in "x86_64:x64" "aarch64:arm64" "i686:32"; do
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/ms-${pair##*:}.exe" "$REPO/tests/runtime/mac-shell.c" \
      -lole32 -luuid -lshell32 -luser32 >>"$WORK/md-build.log" 2>&1 || md_ok=0
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/md-${pair##*:}.exe" "$REPO/tests/runtime/mac-dialogs.c" \
      -lcomctl32 -lcomdlg32 -lshlwapi -ladvapi32 -lgdi32 -luser32 >>"$WORK/md-build.log" 2>&1 || md_ok=0
  done
  if [ "$md_ok" = 1 ]; then
    mdrun(){ "$RT/bin/wine" "$WORK/$1.exe" "${@:2}" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1; }
    for arch in x64 arm64 32; do
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$arch" != 32 ] || continue
      bad=""
      [ "$(mdrun ms-$arch progress)" = "mac-shell progress: ok" ] || bad="$bad dock-progress"
      if [ "${FINEWINE_TEST_NOTIFICATIONS:-0}" = 1 ]; then
        [ "$(mdrun ms-$arch balloon)" = "mac-shell balloon: ok" ] || bad="$bad balloon"
      fi
      [ "$(FINEWINE_ALERT_ANSWER=1,1,1 mdrun md-$arch taskdialog)" = "mac-dialogs taskdialog: ok" ] || bad="$bad taskdialog"
      [ "$(FINEWINE_ALERT_ANSWER=1,0,1 mdrun md-$arch msgboxcheck)" = "mac-dialogs msgboxcheck: ok" ] || bad="$bad msgboxcheck"
      [ "$(FINEWINE_ALERT_ANSWER=0 mdrun md-$arch msgboxhelp)" = "mac-dialogs msgboxhelp: ok" ] || bad="$bad msgbox-help-icon"
      [ "$(FINEWINE_PICKER_ANSWER='#336699' mdrun md-$arch color 336699)" = "mac-dialogs color: ok" ] || bad="$bad color"
      [ "$(FINEWINE_PICKER_ANSWER=cancel mdrun md-$arch cancel)" = "mac-dialogs cancel: ok" ] || bad="$bad color-cancel"
      [ "$(FINEWINE_PICKER_ANSWER='Helvetica Neue,14' mdrun md-$arch font 'Helvetica Neue' 14)" = "mac-dialogs font: ok" ] || bad="$bad font"
      if [ -z "$bad" ]; then pass "Dock progress, task dialogs, SHMessageBoxCheck and colour and font panels, $arch"
      else fail "Dock progress and Mac dialogs, $arch, wrong in:$bad"; fi
    done
  else
    fail "could not build tests/runtime/mac-shell.c or mac-dialogs.c"; tail -n 3 "$WORK/md-build.log"
  fi
fi

# Live AppKit controls over Win32 controls (runtime patch 0110, experimental). The controls window
# of tests/runtime/mac-look.c is shown with FINEWINE_LIVE_CONTROLS=1; the driver's trace must show
# push buttons, check boxes, radio buttons and a progress bar going live (what they look like is
# seen by eye with "mac-look.exe demo"), and none without the switch.
if [ -x "$FDM/x86_64-w64-mingw32-clang" ] && [ -f "$WORK/ml-arm64.exe" ]; then
  livekinds="$(FINEWINE_LIVE_CONTROLS=1 WINEDEBUG=-all,trace+macdrv "$RT/bin/wine" "$WORK/ml-arm64.exe" controls 'C:\ml-live.bmp' v6 </dev/null 2>&1 \
    | tr -d '\r' | grep 'macdrv_live_control' | grep ': live$' | sed 's/.* kind \([0-9]*\) .*/\1/' | sort -u | tr -d '\n')"
  offcount="$(WINEDEBUG=-all,trace+macdrv "$RT/bin/wine" "$WORK/ml-arm64.exe" controls 'C:\ml-nolive.bmp' v6 </dev/null 2>&1 \
    | tr -d '\r' | grep -c ': live$')"
  case "$livekinds|$offcount" in
    *1*2*3*4*"|0") pass "live AppKit controls: push buttons, check boxes, radio buttons and a progress bar, only when switched on" ;;
    *) fail "live AppKit controls (kinds live: '$livekinds', live without the switch: $offcount)" ;;
  esac
else
  echo "  - live control check skipped: needs the Mac look check's programs (6f)"
fi

# Wine's own dialogs as Mac panels and alerts, and the Mac system font for Wine's own UI only
# (runtime patches 0130-0138, docs/project-information/55-native-mac-ui-by-default.md). Alerts
# are answered from outside (FINEWINE_ALERT_ANSWER); a progress panel shows for half a second.
# The font check is the promise to games: a program's own dialog keeps its font, the face a DC
# selects and its dialog units whether the Mac font is on or off, while a dialog template of
# Wine's own (shell32) gets the Mac's system font, and gets it back with FINEWINE_MAC_FONT=0.
if [ ! -x "$FDM/x86_64-w64-mingw32-clang" ]; then
  echo "  - native Wine UI checks skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
else
  nw_ok=1
  for pair in "x86_64:x64" "aarch64:arm64" "i686:32"; do
    "$FDM/${pair%%:*}-w64-mingw32-clang" -O1 -municode -o "$WORK/nw-${pair##*:}.exe" "$REPO/tests/runtime/native-wine-ui.c" \
      -lole32 -luuid -lshell32 -lgdi32 -luser32 >>"$WORK/nw-build.log" 2>&1 || nw_ok=0
  done
  if [ "$nw_ok" = 1 ]; then
    nwrun(){ "$RT/bin/wine" "$WORK/$1.exe" "${@:2}" </dev/null 2>/dev/null | tr -d '\r' | tail -n 1; }
    for arch in x64 arm64 32; do
      [ -f "$RT/lib/wine/i386-windows/ntdll.dll" ] || [ "$arch" != 32 ] || continue
      bad=""
      [ "$(nwrun nw-$arch progress)" = "panel" ] || bad="$bad progress-panel"
      [ "$(FINEWINE_NATIVE_PROGRESS=0 nwrun nw-$arch progress)" = "dialog" ] || bad="$bad progress-switch"
      [ "$(FINEWINE_ALERT_ANSWER=0 nwrun nw-$arch confirm)" = "deleted" ] || bad="$bad confirm-yes"
      [ "$(FINEWINE_ALERT_ANSWER=1 nwrun nw-$arch confirm)" = "kept" ] || bad="$bad confirm-no"
      [ "$(FINEWINE_ALERT_ANSWER=0 nwrun nw-$arch about)" = "about returned" ] || bad="$bad about"
      own_on="$(nwrun nw-$arch ownfont)"; own_off="$(FINEWINE_MAC_FONT=0 nwrun nw-$arch ownfont)"
      case "$own_on" in "face MS Shell Dlg height "*" units "*) ;; *) bad="$bad own-font($own_on)" ;; esac
      [ "$own_on" = "$own_off" ] || bad="$bad own-font-changed($own_on|$own_off)"
      [ "$(nwrun nw-$arch winefont)" = "face System Font" ] || bad="$bad wine-font"
      [ "$(FINEWINE_MAC_FONT=0 nwrun nw-$arch winefont)" != "face System Font" ] || bad="$bad wine-font-switch"
      if [ -z "$bad" ]; then pass "Wine's progress, confirmations and About as Mac panels; Mac font for Wine's dialogs only, $arch"
      else fail "native Wine UI, $arch, wrong in:$bad"; fi
    done
  else
    fail "could not build tests/runtime/native-wine-ui.c"; tail -n 3 "$WORK/nw-build.log"
  fi
fi

# KosmicKrisp, the runtime's second Vulkan driver (runtime patch 0095; macOS 26 and later), and
# vkd3d-proton, the second Direct3D 12, which needs it (runtime patches 0096 and 0097,
# docs/project-information/37-kosmickrisp-and-vkd3d-proton.md). A prefix uses one Vulkan driver
# for all its programs (Wine's server keeps the GPU's ids from the first one), so everything on
# KosmicKrisp runs in a prefix of its own, and what must give MoltenVK runs in the first prefix.
# FINEWINE_DLSS is set only for the DLSS checks, and only when runtime.json says the driver takes
# FineWine's MetalFX request ("metalfx": true, patches/kosmickrisp/0019); a driver without it
# would misread the request. A small window appears three times for two seconds.
KK_LIB="$RT/lib/kosmickrisp/libvulkan_kosmickrisp.dylib"
KK_MACOS="$(sw_vers -productVersion 2>/dev/null)"
if [ ! -f "$KK_LIB" ]; then
  echo "  - KosmicKrisp checks skipped: this runtime has no lib/kosmickrisp (scripts/build-kosmickrisp.sh all)"
elif ! [ "${KK_MACOS%%.*}" -ge 26 ] 2>/dev/null; then
  echo "  - KosmicKrisp checks skipped: the driver needs macOS 26 or later, and this Mac has macOS ${KK_MACOS:-of an unknown version}"
else
  kk_archs="ARM64"; kk_count=1
  [ "$have_x64" = 1 ] && { kk_archs="ARM64 and x64"; kk_count=2; }
  kk_programs(){ # test [libs...] -> the test's programs, built now if an earlier check did not
    local t="$1" list=""; shift
    [ -f "$WORK/$t-arm64.exe" ] || build_arm64 "$WORK/$t-arm64.exe" "$REPO/tests/runtime/$t.c" "$@"
    [ -f "$WORK/$t-arm64.exe" ] && list="$WORK/$t-arm64.exe"
    if [ "$have_x64" = 1 ]; then
      [ -f "$WORK/$t-x64.exe" ] || "$MINGW" -O1 -o "$WORK/$t-x64.exe" "$REPO/tests/runtime/$t.c" "$@" >>"$WORK/gfx-build.log" 2>&1
      [ -f "$WORK/$t-x64.exe" ] && list="$list $WORK/$t-x64.exe"
    fi
    echo "$list"
  }
  # program [variable=value...] -> the program's output and what Wine and the Direct3D layer say
  # Written to a file, not a pipe: a prefix's background programs inherit a pipe and can keep
  # it open for some seconds after the program has ended, and the check would wait for them.
  # With a time limit (perl's alarm stands in for `timeout`, which macOS does not have): an x64
  # program here has been seen to spin for many minutes. A program stopped at the limit leaves
  # a mark that kk_late finds, so that the check fails and says why.
  kk_limit=120
  mkdir -p "$WORK/kk-late"
  kk_run(){
    local exe="$1" name; shift
    name="$(basename "$exe")"; rm -f "$WORK/kk-late/$name"
    env "$@" perl -e "alarm $kk_limit; exec @ARGV" "$RT/bin/wine" "$exe" </dev/null >"$WORK/kk-run.log" 2>&1
    # 142: ended by the alarm's signal
    [ $? = 142 ] && { : >"$WORK/kk-late/$name"; pkill -f "$name" 2>/dev/null; }
    tr -d '\r' <"$WORK/kk-run.log"
  }
  kk_late(){ [ -f "$WORK/kk-late/$(basename "$1")" ]; }   # program -> stopped at the time limit?
  kk_built(){ # source file, programs... -> fails the check unless every program was built
    local src="$1"; shift
    [ $# = "$kk_count" ] && return 0
    fail "could not build tests/runtime/$src"; tail -n 3 "$WORK/gfx-build.log"; return 1
  }
  D3D12_LIBS="-ld3d12 -ldxgi -ldxguid -luuid"
  # Whether runtime.json says this KosmicKrisp takes FineWine's MetalFX request (DLSS, and the
  # swap chain upscale that comes with it), as the app reads it.
  kk_metalfx="$(python3 -c 'import json,sys; e=json.load(open(sys.argv[1])).get("graphics",{}).get("vulkan-kosmickrisp",{}); print(1 if e.get("metalfx") is True else 0)' "$RT/runtime.json" 2>/dev/null || echo 0)"
  kk_device="$(kk_programs vulkan-device)"
  kk_layered="$(kk_programs vulkan-layered-api)"
  # shellcheck disable=SC2086
  kk_clear="$(kk_programs d3d12-clear $D3D12_LIBS)"
  # shellcheck disable=SC2086
  kk_built vulkan-device.c $kk_device || kk_device=""
  # shellcheck disable=SC2086
  kk_built vulkan-layered-api.c $kk_layered || kk_layered=""
  # shellcheck disable=SC2086
  kk_built d3d12-clear.c $kk_clear || kk_clear=""

  # In the first prefix, which is on MoltenVK: a driver that cannot be loaded leaves the
  # program on MoltenVK with one line that says so, and the question vkd3d-proton asks a driver
  # about what it is layered on (runtime patch 0097) is answered there too.
  export WINEPREFIX="$WORK/pfx1"
  unset WINEDLLPATH FINEWINE_VULKAN_DRIVER
  bad=""
  for exe in $kk_device; do
    out="$(kk_run "$exe" WINEDEBUG=fixme-all FINEWINE_VULKAN_DRIVER=kosmickrisp FINEWINE_VULKAN_DRIVER_PATH=/nonexistent/libvulkan_kosmickrisp.dylib \
           | grep -a 'finewine: \|using MoltenVK\|^gpu: \|^vulkan-device: ')"
    was="$bad"
    kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
    case "$out" in *"vulkan-device: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)" ;; esac
    case "$out" in *"finewine: Vulkan driver: MoltenVK"*) ;; *) bad="$bad $(basename "$exe" .exe)(MoltenVK not named)" ;; esac
    case "$out" in *"Failed to load KosmicKrisp"*"using MoltenVK"*) ;; *) bad="$bad $(basename "$exe" .exe)(no error line)" ;; esac
    case "$out" in *"Vulkan driver: KosmicKrisp"*) bad="$bad $(basename "$exe" .exe)(KosmicKrisp named)" ;; esac
    [ "$was" = "$bad" ] || echo "$out" | tail -n 4 | cut -c1-200
  done
  if [ -n "$kk_device" ] && [ -z "$bad" ]; then pass "a KosmicKrisp library that cannot be loaded leaves the program on MoltenVK, with a line that says so: $kk_archs"
  elif [ -n "$kk_device" ]; then fail "falling back from KosmicKrisp to MoltenVK:$bad"; fi
  bad=""
  for exe in $kk_layered; do
    out="$(kk_run "$exe" | grep -a '^gpu: \|^layered APIs\|^  [0-9]*: \|^vulkan-layered-api: ')"
    kk_late "$exe" && bad="$bad $(basename "$exe" .exe)/MoltenVK(timed out after $kk_limit s)"
    case "$out" in *"vulkan-layered-api: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/MoltenVK"; echo "$out" | tail -n 2 ;; esac
  done

  # Everything else in a prefix that is on KosmicKrisp from its first program on.
  export WINEPREFIX="$WORK/pfxkk" FINEWINE_VULKAN_DRIVER=kosmickrisp
  if "$RT/bin/wine" wineboot --init </dev/null >"$WORK/kk-boot.log" 2>&1 && [ -f "$WINEPREFIX/.update-timestamp" ]; then
    for exe in $kk_layered; do
      out="$(kk_run "$exe" | grep -a 'finewine: \|^gpu: \|^layered APIs\|^  [0-9]*: \|^vulkan-layered-api: ')"
      kk_late "$exe" && bad="$bad $(basename "$exe" .exe)/KosmicKrisp(timed out after $kk_limit s)"
      case "$out" in *"Vulkan driver: KosmicKrisp"*"vulkan-layered-api: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/KosmicKrisp"; echo "$out" | tail -n 2 ;; esac
    done
    if [ -n "$kk_layered" ] && [ -z "$bad" ]; then pass "a Vulkan driver asked what it is layered on, the way vkd3d-proton asks, answers on MoltenVK and on KosmicKrisp: $kk_archs"
    elif [ -n "$kk_layered" ]; then fail "asking a Vulkan driver what it is layered on failed for:$bad"; fi

    bad=""; kk_gpu=""
    for exe in $kk_device; do
      out="$(kk_run "$exe" | grep -a 'finewine: \|^gpu: \|^vulkan-device: ')"
      kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
      case "$out" in *"finewine: Vulkan driver: KosmicKrisp"*"vulkan-device: ok"*) kk_gpu="$(echo "$out" | sed -n 's/^gpu: //p' | tail -n 1)" ;;
        *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 3 ;; esac
    done
    if [ -n "$kk_device" ] && [ -z "$bad" ]; then pass "Vulkan device through KosmicKrisp when the prefix asks for it ($kk_gpu): $kk_archs"
    elif [ -n "$kk_device" ]; then fail "Vulkan device through KosmicKrisp failed for:$bad"; fi

    # A window presented to for two seconds, then the same with a smaller render size (runtime
    # patch 0040), where the screen programs see shrinks and the picture is stretched to the
    # window (patches/kosmickrisp/0005). The program ends with an error when acquiring or
    # presenting fails; it does not tell whether the driver called a swap chain suboptimal.
    if [ ! -x "$MINGW" ] || [ ! -f "$UPVKH/vulkan/vulkan_core.h" ]; then
      echo "  - presenting to a window through KosmicKrisp not checked: no llvm-mingw, or no Vulkan headers from the MoltenVK build"
    elif [ ! -f "$WORK/vulkan-upscale.exe" ] \
         && ! "$MINGW" -O1 -I"$UPVKH" -o "$WORK/vulkan-upscale.exe" "$REPO/tests/runtime/vulkan-upscale.c" -luser32 -lgdi32 >"$WORK/kk-upscale-build.log" 2>&1; then
      fail "could not build tests/runtime/vulkan-upscale.c"; tail -n 3 "$WORK/kk-upscale-build.log"
    else
      # Each run with a time limit, as for kk_run: the program presents for 2 seconds.
      up_limit=60; up_late=""
      env FINEWINE_GAME_PRESENCE=0 perl -e "alarm $up_limit; exec @ARGV" "$RT/bin/wine" "$WORK/vulkan-upscale.exe" 2 >"$WORK/kk-up.log" 2>&1 </dev/null
      [ $? = 142 ] && { up_late="$up_late timed-out(after $up_limit s)"; pkill -f vulkan-upscale.exe 2>/dev/null; }
      # MetalFX's upscale in place of the present blit (patches/kosmickrisp/0020), switched off
      env FINEWINE_GAME_PRESENCE=0 FINEWINE_METALFX_AUTO=0 perl -e "alarm $up_limit; exec @ARGV" "$RT/bin/wine" "$WORK/vulkan-upscale.exe" 2 >"$WORK/kk-up-off.log" 2>&1 </dev/null
      [ $? = 142 ] && { up_late="$up_late timed-out-with-upscaling-off(after $up_limit s)"; pkill -f vulkan-upscale.exe 2>/dev/null; }
      # a render size: the display's modes are set up when Wine's server starts
      "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
      env FINEWINE_GAME_PRESENCE=0 FINEWINE_RENDER_SCALE=75 perl -e "alarm $up_limit; exec @ARGV" "$RT/bin/wine" "$WORK/vulkan-upscale.exe" 2 >"$WORK/kk-up-size.log" 2>&1 </dev/null
      [ $? = 142 ] && { up_late="$up_late timed-out-at-render-size(after $up_limit s)"; pkill -f vulkan-upscale.exe 2>/dev/null; }
      "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
      kk_line='s/.*vulkan-upscale: ok frames \([0-9]*\) extent \([0-9]*x[0-9]*\) screen \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/p'
      base="$(tr -d '\r' <"$WORK/kk-up.log" | sed -n "$kk_line")"
      sized="$(tr -d '\r' <"$WORK/kk-up-size.log" | sed -n "$kk_line")"
      bad="$up_late"
      grep -aq 'finewine: Vulkan driver: KosmicKrisp' "$WORK/kk-up.log" || bad="$bad not-KosmicKrisp"
      grep -aq 'finewine: Vulkan driver: KosmicKrisp' "$WORK/kk-up-size.log" || bad="$bad not-KosmicKrisp(render size)"
      grep -aq 'vulkan-upscale: ok' "$WORK/kk-up-off.log" || bad="$bad program(upscaling off)"
      # As in the MoltenVK check: the test prefix has Wine's Retina mode off, so on a display
      # with two pixels to the point the 480x300 swap chain is half its window.
      kk_upscaled=""
      if [ "$kk_metalfx" = 1 ]; then
        if system_profiler SPDisplaysDataType 2>/dev/null | grep -q Retina; then
          grep -aq "MetalFX upscales the swapchain's 480 x 300 picture to 960 x 600" "$WORK/kk-up.log" || bad="$bad not-upscaled"
          grep -aq "MetalFX upscales" "$WORK/kk-up-off.log" && bad="$bad upscaled-when-off"
          kk_upscaled=", upscaled by MetalFX and not when switched off"
        fi
      fi
      if [ -n "$base" ] && [ -n "$sized" ]; then
        # shellcheck disable=SC2086
        set -- $base $sized   # frames, picture size, screen width, screen height; twice
        # At least 20 frames a second: a swap chain made again for every frame does not get there.
        [ "$1" -ge 40 ] || bad="$bad slow($1 frames in 2 s)"
        [ "$5" -ge 40 ] || bad="$bad slow-at-render-size($5 frames in 2 s)"
        # 75% of the screen in each direction, to within a few pixels of rounding
        [ $(( $7 * 100 - $3 * 75 )) -gt -1700 ] && [ $(( $7 * 100 - $3 * 75 )) -lt 1700 ] \
          && [ $(( $8 * 100 - $4 * 75 )) -gt -1700 ] && [ $(( $8 * 100 - $4 * 75 )) -lt 1700 ] || bad="$bad render-size($7x$8 of $3x$4)"
        if [ -z "$bad" ]; then pass "a window is presented to through KosmicKrisp ($1 frames in 2 s, picture $2$kk_upscaled), and with a render size of 75% ($5 frames, picture $6, screen $7x$8 of $3x$4)"
        else fail "presenting to a window through KosmicKrisp:$bad"; fi
      else
        fail "presenting to a window through KosmicKrisp:$bad the program did not finish (normal: '${base:-no result}', render size: '${sized:-no result}')"
        grep -ah 'finewine: \|FineWine: \|vulkan-upscale' "$WORK/kk-up.log" "$WORK/kk-up-off.log" "$WORK/kk-up-size.log" | tail -n 8
      fi
    fi

    # Direct3D 12 with Wine's own vkd3d, as in every prefix, but on KosmicKrisp.
    bad=""
    for exe in $kk_clear; do
      out="$(kk_run "$exe" | grep -a 'finewine: \|^adapter\|^d3d12-clear: ')"
      kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
      case "$out" in *"Vulkan driver: KosmicKrisp"*"d3d12-clear: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 ;; esac
      case "$out" in *"adapter: Apple "*"vendor 106b"*) ;; *) bad="$bad $(basename "$exe" .exe)(adapter)" ;; esac
    done
    if [ -n "$kk_clear" ] && [ -z "$bad" ]; then pass "Direct3D 12 (Apple GPU reported, render, read back, swap chains, present) through Wine's vkd3d on KosmicKrisp: $kk_archs"
    elif [ -n "$kk_clear" ]; then fail "Direct3D 12 through Wine's vkd3d on KosmicKrisp failed for:$bad"; fi

    # DLSS as MetalFX on KosmicKrisp (patches/kosmickrisp/0019, patches/dxmt/0015): the same
    # programs as in the DLSS checks above, with FINEWINE_DLSS=1, for Vulkan through nvngx.dll
    # and for Direct3D 12 through Wine's vkd3d. nvngx.dll asks the driver before it sends a
    # request and says so in a line of its own.
    kk_dlss_ok=0
    if [ "$kk_metalfx" != 1 ]; then
      echo "  - DLSS on KosmicKrisp not checked: runtime.json does not say this KosmicKrisp takes FineWine's MetalFX request"
    elif [ ! -f "$RT/lib/wine/aarch64-windows/nvngx.dll" ]; then
      echo "  - DLSS on KosmicKrisp not checked: no nvngx.dll in this runtime (scripts/build-dxmt.sh all)"
    else
      kk_dlss_ok=1
      # shellcheck disable=SC2086
      kk_dlss="$(kk_programs dlss-d3d12 $D3D12_LIBS)"
      # shellcheck disable=SC2086
      kk_built dlss-d3d12.c $kk_dlss || kk_dlss=""
      kk_ngxvk=""
      for exe in "$WORK/dlss-vulkan-arm64.exe" "$WORK/dlss-vulkan-x64.exe"; do [ -f "$exe" ] && kk_ngxvk="$kk_ngxvk $exe"; done
      bad=""; kk_dlss_said=""
      for exe in $kk_ngxvk; do
        out="$(kk_run "$exe" FINEWINE_DLSS=1 | grep -a 'finewine: \|NGX: \|requests go through\|^metalfx: ')"
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
        case "$out" in *"Vulkan driver: KosmicKrisp"*"requests go through nvngx.dll"*"metalfx: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 | cut -c1-200 ;; esac
        case "$out" in *"takes FineWine's MetalFX request"*) ;; *) bad="$bad $(basename "$exe" .exe)(driver not asked)" ;; esac
      done
      [ -n "$kk_ngxvk" ] && kk_dlss_said="Vulkan"
      for exe in $kk_dlss; do
        out="$(kk_run "$exe" FINEWINE_DLSS=1 | grep -a 'finewine: \|NGX: \|^super resolution\|^dlss-d3d12: ')"
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)/vkd3d(timed out after $kk_limit s)"
        case "$out" in *"Vulkan driver: KosmicKrisp"*"dlss-d3d12: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/vkd3d"; echo "$out" | tail -n 2 | cut -c1-200 ;; esac
      done
      [ -n "$kk_dlss" ] && kk_dlss_said="${kk_dlss_said:+$kk_dlss_said, }Direct3D 12 on Wine's vkd3d"
      if [ -n "$kk_dlss_said" ] && [ -z "$bad" ]; then pass "DLSS as MetalFX (super resolution, frame generation) on KosmicKrisp: $kk_dlss_said, $kk_archs"
      elif [ -n "$kk_dlss_said" ]; then fail "DLSS as MetalFX on KosmicKrisp failed for:$bad"; fi
    fi

    # vkd3d-proton: chosen by its folder coming first on WINEDLLPATH, with no DLL overrides, for
    # 64-bit programs. That it is the one in use is read from its own log (a line names its
    # build), which Wine's vkd3d does not write.
    if [ ! -f "$RT/lib/vkd3d-proton/aarch64-windows/d3d12core.dll" ]; then
      echo "  - vkd3d-proton checks skipped: this runtime has no lib/vkd3d-proton (scripts/build-vkd3d-proton.sh all)"
    else
      mkdir -p "$WORK/vkd3d-proton-cache"
      kk_proton(){ # program [dll path [variable=value...]] -> its output and vkd3d-proton's log
        local exe="$1" path="${2:-$RT/lib/vkd3d-proton}"; shift; [ $# = 0 ] || shift
        kk_run "$exe" WINEDLLPATH="$path" VKD3D_DEBUG=info VKD3D_SHADER_CACHE_PATH="$WORK/vkd3d-proton-cache" "$@"
      }
      # What games check before they start: Shader Model 6.5 and resource binding tier 3 are
      # what Wine's vkd3d does not offer (6.0 and, on MoltenVK, tier 1).
      # shellcheck disable=SC2086
      kk_caps="$(kk_programs d3d12-caps $D3D12_LIBS)"
      bad=""; said=""
      # shellcheck disable=SC2086
      kk_built d3d12-caps.c $kk_caps || kk_caps=""
      for exe in $kk_caps; do
        out="$(kk_proton "$exe")"
        sm="$(echo "$out" | sed -n 's/^highest shader model: \([0-9]*\)\.\([0-9]*\)$/\1 \2/p')"
        tier="$(echo "$out" | sed -n 's/^resource binding tier: \([0-9]*\)$/\1/p')"
        level="$(echo "$out" | sed -n 's/^maximum feature level: \([0-9_]*\) .*/\1/p')"
        # shellcheck disable=SC2086
        set -- ${sm:-0 0}
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
        case "$out" in *"d3d12-caps: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | grep -a '^d3d12-caps\|^D3D12CreateDevice' | tail -n 2 ;; esac
        case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)(not vkd3d-proton)" ;; esac
        [ "$1" -gt 6 ] || { [ "$1" = 6 ] && [ "$2" -ge 5 ]; } || bad="$bad $(basename "$exe" .exe)(shader model $1.$2)"
        [ "${tier:-0}" -ge 3 ] || bad="$bad $(basename "$exe" .exe)(resource binding tier ${tier:-not said})"
        # Unreal Engine 5 offers Direct3D 12 only at 12_0 and above (patches/vkd3d-proton/0011).
        case "$level" in 12_*) ;; *) bad="$bad $(basename "$exe" .exe)(feature level ${level:-not said})" ;; esac
        said="feature level $level, shader model $1.$2, resource binding tier $tier"
      done
      if [ -n "$kk_caps" ] && [ -z "$bad" ]; then pass "vkd3d-proton on KosmicKrisp offers what newer games ask for ($said): $kk_archs"
      elif [ -n "$kk_caps" ]; then fail "what vkd3d-proton on KosmicKrisp offers:$bad"; fi

      # The same render, read back, swap chains and presents as above, with vkd3d-proton behind
      # Wine's DXGI (runtime patch 0096) and behind DXMT's, which hands Direct3D 12 on to Wine's.
      # Which DXGI it was is read from DXMT's log: only DXMT's dxgi writes <program>_dxgi.log into
      # DXMT_LOG_PATH (it opens the file with its first message, and vkd3d-proton's question for
      # an interface DXMT does not have is always one), and Wine's dxgi writes none.
      bad=""; kk_fronts="Wine's DXGI"
      [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && kk_fronts="Wine's DXGI and DXMT's"
      for exe in $kk_clear; do
        for mode in builtin dxmt; do
          [ "$mode" = dxmt ] && [ ! -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ] && continue
          path="$RT/lib/vkd3d-proton"; [ "$mode" = dxmt ] && path="$RT/lib/vkd3d-proton:$RT/lib/dxmt"
          rm -rf "$WORK/kk-dxmt-log"; mkdir -p "$WORK/kk-dxmt-log"
          out="$(kk_proton "$exe" "$path" DXMT_LOG_PATH="$WORK/kk-dxmt-log" DXMT_LOG_LEVEL=info \
                 | grep -a 'finewine: \|vkd3d-proton - build:\|^adapter\|^waitable\|^d3d12-clear: ')"
          kk_late "$exe" && bad="$bad $(basename "$exe" .exe)/$mode(timed out after $kk_limit s)"
          dxmt_log="$WORK/kk-dxmt-log/$(basename "$exe" .exe)_dxgi.log"
          if [ "$mode" = dxmt ]; then [ -s "$dxmt_log" ] || bad="$bad $(basename "$exe" .exe)/$mode(not DXMT's DXGI)"
          else [ ! -e "$dxmt_log" ] || bad="$bad $(basename "$exe" .exe)/$mode(DXMT's DXGI, not Wine's)"; fi
          case "$out" in *"d3d12-clear: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode"; echo "$out" | tail -n 2 | cut -c1-200 ;; esac
          case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode(not vkd3d-proton)" ;; esac
          case "$out" in *"Vulkan driver: KosmicKrisp"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode(not KosmicKrisp)" ;; esac
          case "$out" in *"adapter: Apple "*"vendor 106b"*) ;; *) bad="$bad $(basename "$exe" .exe)/$mode(adapter)" ;; esac
        done
      done
      if [ -n "$kk_clear" ] && [ -z "$bad" ]; then pass "Direct3D 12 (Apple GPU reported, render, read back, swap chains, waitable present) through vkd3d-proton on KosmicKrisp, behind $kk_fronts: $kk_archs"
      elif [ -n "$kk_clear" ]; then fail "Direct3D 12 through vkd3d-proton on KosmicKrisp failed for:$bad"; fi

      # Shader Model 6 shaders (DXIL), drawn and computed off screen and compared with known
      # numbers: the translation in vkd3d-proton and the driver's own shader compiler.
      # shellcheck disable=SC2086
      kk_dxil="$(kk_programs d3d12-dxil-draw $D3D12_LIBS)"
      bad=""; said=""
      # shellcheck disable=SC2086
      kk_built d3d12-dxil-draw.c $kk_dxil || kk_dxil=""
      for exe in $kk_dxil; do
        out="$(kk_proton "$exe" | grep -a 'vkd3d-proton - build:\|^draw, \|^compute, \|^d3d12-dxil-draw: ')"
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
        case "$out" in *"d3d12-dxil-draw: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | grep -a 'FAILED\|failed' | head -n 4 | cut -c1-200 ;; esac
        case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)(not vkd3d-proton)" ;; esac
        said="$(echo "$out" | grep -ac '^\(draw\|compute\), .*: ok$') checks, $(echo "$out" | grep -ac ': skipped') skipped"
      done
      if [ -n "$kk_dxil" ] && [ -z "$bad" ]; then pass "Shader Model 6 shaders draw and compute the right numbers through vkd3d-proton on KosmicKrisp ($said): $kk_archs"
      elif [ -n "$kk_dxil" ]; then fail "Shader Model 6 shaders through vkd3d-proton on KosmicKrisp failed for:$bad"; fi

      # Minimum and maximum filtering (D3D12_FILTER_MINIMUM_* / MAXIMUM_*), which engines build
      # depth pyramids and occlusion culling on. vkd3d-proton makes averaging samplers of them
      # when the driver lacks samplerFilterMinmax (patches/kosmickrisp/0006 emulates it); the
      # program says when a result is an average.
      # shellcheck disable=SC2086
      kk_minmax="$(kk_programs d3d12-minmax $D3D12_LIBS)"
      bad=""; said=""
      # shellcheck disable=SC2086
      kk_built d3d12-minmax.c $kk_minmax || kk_minmax=""
      for exe in $kk_minmax; do
        out="$(kk_proton "$exe" | grep -a 'vkd3d-proton - build:\|: ok\|FAILED\|skipped\|averages\|^d3d12-minmax: ')"
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
        case "$out" in *"d3d12-minmax: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | grep -a 'FAILED\|averages\|skipped' | head -n 4 | cut -c1-200 ;; esac
        case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)(not vkd3d-proton)" ;; esac
        case "$out" in *": skipped"*) bad="$bad $(basename "$exe" .exe)(a check skipped)" ;; esac
        said="$(echo "$out" | grep -a -v '^d3d12-minmax' | grep -ac ': ok')"
      done
      if [ -n "$kk_minmax" ] && [ -z "$bad" ]; then pass "minimum and maximum filtering samplers reduce, not average, through vkd3d-proton on KosmicKrisp ($said checks): $kk_archs"
      elif [ -n "$kk_minmax" ]; then fail "minimum and maximum filtering through vkd3d-proton on KosmicKrisp failed for:$bad"; fi

      # ExecuteIndirect with command signatures that change root constants, vertex and index
      # buffer views per command, which games that draw from the GPU use. vkd3d-proton turns them
      # into VK_EXT_device_generated_commands (patches/kosmickrisp/0022-0024); without it every
      # command draws with the state bound before, and the program reads back wrong cells.
      # shellcheck disable=SC2086
      kk_indirect="$(kk_programs d3d12-execute-indirect $D3D12_LIBS)"
      bad=""; said=""
      # shellcheck disable=SC2086
      kk_built d3d12-execute-indirect.c $kk_indirect || kk_indirect=""
      for exe in $kk_indirect; do
        out="$(kk_proton "$exe" | grep -a 'vkd3d-proton - build:\|: ok\|FAILED\|Device generated commands is not supported\|^device: \|^d3d12-execute-indirect: ')"
        kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
        case "$out" in *"d3d12-execute-indirect: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | grep -a 'FAILED\|not supported' | head -n 4 | cut -c1-200 ;; esac
        case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)(not vkd3d-proton)" ;; esac
        case "$out" in *"Device generated commands is not supported"*) bad="$bad $(basename "$exe" .exe)(no device generated commands)" ;; esac
        said="$(echo "$out" | grep -a -v '^d3d12-execute-indirect' | grep -ac ': ok')"
      done
      if [ -n "$kk_indirect" ] && [ -z "$bad" ]; then pass "ExecuteIndirect with per-command root constants and buffer views through vkd3d-proton on KosmicKrisp ($said checks): $kk_archs"
      elif [ -n "$kk_indirect" ]; then fail "ExecuteIndirect through vkd3d-proton on KosmicKrisp failed for:$bad"; fi

      # DLSS for Direct3D 12 on vkd3d-proton: nvngx.dll records the request through
      # vkd3d-proton's interop interface (patches/dxmt/0015) after asking vkd3d-proton's own
      # Vulkan device whether its driver takes it.
      if [ "$kk_dlss_ok" = 1 ] && [ -n "$kk_dlss" ]; then
        bad=""
        for exe in $kk_dlss; do
          out="$(kk_proton "$exe" "$RT/lib/vkd3d-proton" FINEWINE_DLSS=1 | grep -a 'vkd3d-proton - build:\|NGX: \|^super resolution\|^dlss-d3d12: ')"
          kk_late "$exe" && bad="$bad $(basename "$exe" .exe)(timed out after $kk_limit s)"
          case "$out" in *"dlss-d3d12: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)"; echo "$out" | tail -n 2 | cut -c1-200 ;; esac
          case "$out" in *"vkd3d-proton - build:"*) ;; *) bad="$bad $(basename "$exe" .exe)(not vkd3d-proton)" ;; esac
          case "$out" in *"vkd3d-proton) takes FineWine's MetalFX request"*) ;; *) bad="$bad $(basename "$exe" .exe)(not through vkd3d-proton's device)" ;; esac
        done
        if [ -z "$bad" ]; then pass "DLSS for Direct3D 12 as MetalFX (super resolution, frame generation) through vkd3d-proton on KosmicKrisp: $kk_archs"
        else fail "DLSS for Direct3D 12 through vkd3d-proton on KosmicKrisp failed for:$bad"; fi
      fi

      # What NVIDIA's Streamline checks before it offers DLSS to a Direct3D 12 game
      # (tests/runtime/streamline-gates.c): the adapter's ids and LUID through DXGI, D3DKMT,
      # NVAPI and the device, hardware GPU scheduling, NGXPath and nvngx.dll's answers. Run the
      # way the app runs a prefix with "DLSS through MetalFX", "Report an NVIDIA GPU" and DXMT on,
      # Direct3D 12 on vkd3d-proton. Its last line says whether Streamline's NGX loader would take
      # the system nvngx.dll: only with "Let Streamline load FineWine's DLSS" on
      # (FINEWINE_TRUST_FINEWINE_NVNGX=1, runtime patch 0099). No frames are drawn.
      if [ "$kk_dlss_ok" = 1 ] && [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ]; then
        # shellcheck disable=SC2086
        kk_slg="$(kk_programs streamline-gates $D3D12_LIBS -lwintrust -lcrypt32)"
        bad=""
        # shellcheck disable=SC2086
        kk_built streamline-gates.c $kk_slg || kk_slg=""
        for exe in $kk_slg; do
          for trust in 0 1; do
            out="$(kk_proton "$exe" "$RT/lib/vkd3d-proton:$RT/lib/dxmt" FINEWINE_DLSS=1 DXMT_ENABLE_NVEXT=1 \
                   FINEWINE_GPU_VENDOR_ID=10de FINEWINE_GPU_DEVICE_ID=2c02 FINEWINE_GPU_NAME="NVIDIA GeForce RTX 5080" \
                   WINE_D3D_CONFIG="VideoPciVendorID=0x10de,VideoPciDeviceID=0x2c02" \
                   DXMT_CONFIG='dxgi.customVendorId=10de;dxgi.customDeviceId=2c02;dxgi.customDeviceDesc="NVIDIA GeForce RTX 5080"' \
                   FINEWINE_TRUST_FINEWINE_NVNGX=$trust | grep -a '^ok  \|^FAIL\|^info \|^streamline-gates: ')"
            kk_late "$exe" && bad="$bad $(basename "$exe" .exe)/$trust(timed out after $kk_limit s)"
            case "$out" in *"streamline-gates: ok"*) ;; *) bad="$bad $(basename "$exe" .exe)/$trust"; echo "$out" | grep -a '^FAIL\|^streamline' | head -n 4 | cut -c1-200 ;; esac
            if [ "$trust" = 1 ]; then want="would load"; else want="refuses"; fi
            case "$out" in *"Streamline's NGX loader $want it"*) ;; *) bad="$bad $(basename "$exe" .exe)/$trust(signature: expected '$want')"; echo "$out" | grep -a '^info ' | cut -c1-200 ;; esac
          done
        done
        if [ -n "$kk_slg" ] && [ -z "$bad" ]; then pass "Streamline's DLSS checks pass on vkd3d-proton with DXMT's DXGI (NVIDIA ids, LUIDs, GPU scheduling, NVAPI, NGX), and its NGX loader takes nvngx.dll only when the prefix opts in: $kk_archs"
        elif [ -n "$kk_slg" ]; then fail "Streamline's DLSS checks on vkd3d-proton failed for:$bad"; fi
      fi

      # The window, swap chain and OpenGL churn of a game turning frame generation on (Control):
      # a swap chain made again with the tearing flag, wined3d's OpenGL probe on windows of its
      # own, parent windows destroyed (tests/runtime/swapchain-churn.c). Before runtime patch 0100
      # an OpenGL context freed on a Wine thread was released again on the Cocoa main thread and
      # the process hung; NSZombieEnabled makes such a release stop the program. That release
      # needs the main thread a little ahead, so it does not come every round: 25 rounds with
      # Direct3D 12 caught it in about half the runs of the old runtime, 150 rounds of the OpenGL
      # steps alone (quicker) in every run. Wine's usual error output is left on (with all output
      # off it was caught less often). ARM64 only; the windows are shown without taking the
      # focus; 128x128 clears.
      if build_arm64 "$WORK/swapchain-churn-arm64.exe" "$REPO/tests/runtime/swapchain-churn.c" $D3D12_LIBS -lopengl32 -lgdi32; then
        bad=""
        for args in "rounds=25 show" "rounds=150 show nod3d"; do
          # shellcheck disable=SC2086
          env WINEDLLPATH="$RT/lib/vkd3d-proton" WINEDEBUG=fixme-all NSZombieEnabled=YES FINEWINE_FULLSCREEN=space \
            perl -e "alarm $kk_limit; exec @ARGV" "$RT/bin/wine" "$WORK/swapchain-churn-arm64.exe" $args \
            </dev/null >"$WORK/churn.log" 2>&1
          st=$?
          [ $st = 142 ] && pkill -f swapchain-churn-arm64.exe 2>/dev/null
          if ! grep -aq '^swapchain-churn: ok' "$WORK/churn.log" || grep -aq 'deallocated instance' "$WORK/churn.log"; then
            bad="$bad '$args'(exit status $st)"
            grep -a 'swapchain-churn\|deallocated instance\|not a Windows thread' "$WORK/churn.log" | tail -n 2 | cut -c1-200
          fi
        done
        if [ -z "$bad" ]; then pass "swap chains, OpenGL contexts and windows made and destroyed over and over, with no object released once too often (vkd3d-proton on KosmicKrisp): ARM64"
        else fail "swap chain, OpenGL and window churn:$bad"; fi
      else
        fail "could not build tests/runtime/swapchain-churn.c"; tail -n 3 "$WORK/gfx-build.log"
      fi
    fi
  else
    fail "a prefix on KosmicKrisp could not be created (see below)"; tail -n 5 "$WORK/kk-boot.log"
  fi
  "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
  unset FINEWINE_VULKAN_DRIVER WINEDLLPATH
  export WINEPREFIX="$WORK/pfx1"
fi

# The overlay shown while shaders compile (runtime patch 0098, with patches/dxmt/0016,
# patches/mtld3d/0002, patches/moltenvk/0008 and patches/kosmickrisp/0025;
# docs/project-information/38-shader-compilation-overlay.md). First the counter on its own: the
# sleep and wake protocol, and what MoltenVK and KosmicKrisp count, natively. Then the overlay
# with compiles made by a library put into the process (window: ARM64, x64, 32-bit; the macOS 15
# material; a console program), and with real compiles: Direct3D 11 through DXMT, and Vulkan
# through MoltenVK and KosmicKrisp, followed by the overlay's +fwoverlay trace. Each window run
# shows a small topmost window for a few seconds; it never takes the focus.
export WINEPREFIX="$WORK/pfx1"
unset WINEDLLPATH FINEWINE_VULKAN_DRIVER
if clang -O2 -I"$SRC/include" -o "$WORK/shader-activity-protocol" "$REPO/tests/runtime/shader-activity-protocol.c" >"$WORK/ov-build.log" 2>&1; then
  out="$("$WORK/shader-activity-protocol" 20000 2>&1)"
  case "$out" in *"shader-activity-protocol: ok"*) pass "the shader-compile counter's sleep and wake protocol loses no wake" ;;
    *) fail "shader-compile counter protocol:"; echo "$out" | tail -n 4 ;; esac
else fail "could not build tests/runtime/shader-activity-protocol.c"; tail -n 3 "$WORK/ov-build.log"; fi
# What the two Vulkan drivers count, step by step: libraries, specializations and pipeline
# states, but not cache hits, their own kernels or vk_meta's pipelines (tests/moltenvk/shader-activity.c).
VKH="$REPO/build/vulkan-headers-finewine-src/include"; [ -d "$VKH" ] || VKH="$REPO/build/vulkan-headers-src/include"
ov_glsl=0
if command -v glslangValidator >/dev/null && [ -d "$VKH" ]; then
  ov_glsl=1
  for x in "comp shader-activity.comp" "plain shader-activity-plain.comp" "vert shader-activity.vert" "frag shader-activity.frag"; do
    set -- $x
    glslangValidator -V --target-env vulkan1.3 --vn "spv_fw_$1" -o "$WORK/fw_$1.h" "$REPO/tests/moltenvk/$2" >>"$WORK/ov-build.log" 2>&1 || ov_glsl=0
  done
  glslangValidator -V --target-env vulkan1.1 --vn shader_overlay_comp -o "$WORK/shader_overlay_comp.h" \
    "$REPO/tests/runtime/shader-overlay-compile.comp" >>"$WORK/ov-build.log" 2>&1 || ov_glsl=0
fi
if [ "$ov_glsl" = 0 ]; then
  echo "  - shader-compile checks on Vulkan skipped: need glslangValidator (brew install glslang) and the Vulkan headers in build/"
elif clang -O1 -Wno-missing-braces -I"$VKH" -I"$SRC/include" -I"$WORK" -o "$WORK/shader-activity" "$REPO/tests/moltenvk/shader-activity.c" >>"$WORK/ov-build.log" 2>&1 \
     && clang -O1 -Wno-missing-braces -DFW_NO_BLOCK -I"$VKH" -I"$SRC/include" -I"$WORK" -o "$WORK/shader-activity-noblock" "$REPO/tests/moltenvk/shader-activity.c" >>"$WORK/ov-build.log" 2>&1; then
  ov_drivers="mvk:$RT/lib/libMoltenVK.dylib"
  [ -f "$KK_LIB" ] && [ "${KK_MACOS%%.*}" -ge 26 ] 2>/dev/null && ov_drivers="$ov_drivers kk:$KK_LIB"
  for d in $ov_drivers; do
    name="${d%%:*}"; lib="${d#*:}"; bad=""
    out="$(MVK_CONFIG_LOG_LEVEL=1 "$WORK/shader-activity" "$lib" "$name" 2>&1)"
    case "$out" in *"fwcount: ok"*) ;; *) bad="$bad counts"; echo "$out" | grep -a 'FAIL' | tail -n 4 ;; esac
    out="$(MVK_CONFIG_LOG_LEVEL=1 "$WORK/shader-activity-noblock" "$lib" "$name" 2>&1)"
    case "$out" in *"fwcount: ok"*) ;; *) bad="$bad without-the-block"; echo "$out" | tail -n 2 ;; esac
    label="MoltenVK"; [ "$name" = kk ] && label="KosmicKrisp"
    if [ -z "$bad" ]; then pass "$label counts each Metal library, specialization and pipeline state it compiles, and not its own or cached ones; it works unchanged without the counter"
    else fail "$label's shader-compile counting:$bad"; fi
  done
else fail "could not build tests/moltenvk/shader-activity.c"; tail -n 3 "$WORK/ov-build.log"; fi
# The overlay itself, with compiles counted by a library put into the process.
if clang -dynamiclib -fobjc-arc -framework AppKit -I"$SRC/include" -o "$WORK/shader-overlay-driver.dylib" \
     "$REPO/tests/runtime/shader-overlay-driver.m" >>"$WORK/ov-build.log" 2>&1; then
  ov_n=0
  ov_run(){ # <exe> <mode> <label> [VAR=value ...]
    local exe="$1" mode="$2" label="$3" rep; shift 3
    ov_n=$((ov_n+1)); rep="$WORK/ov-$ov_n.report"; : > "$rep"
    ( for kv in "$@"; do export "$kv"; done
      export FW_OVERLAY_TEST_REPORT="$rep" FW_OVERLAY_TEST_DONE="$rep.done" FW_OVERLAY_TEST_MODE="$mode"
      DYLD_INSERT_LIBRARIES="$WORK/shader-overlay-driver.dylib" "$RT/bin/wine" "$exe" "$mode" "Z:$rep.done" 40 </dev/null >/dev/null 2>&1 )
    if tail -n 1 "$rep" | grep -q '^shader-overlay: \[.*\] ok$'; then pass "$label"
    else fail "$label:"; grep -E 'FAILED|did not answer' "$rep" | tail -n 6; fi
  }
  for arch in aarch64 x86_64 i686; do
    cc="$REPO/build/llvm-mingw/bin/$arch-w64-mingw32-clang"
    [ -x "$cc" ] || continue
    case "$arch" in x86_64|i686) [ -f "$RT/lib/wine/aarch64-windows/xtajit64.dll.winestub" ] || continue ;; esac
    "$cc" -O1 -o "$WORK/shader-overlay-$arch.exe" "$REPO/tests/runtime/shader-overlay.c" -luser32 -lgdi32 >>"$WORK/ov-build.log" 2>&1 \
      || { fail "could not build tests/runtime/shader-overlay.c for $arch"; continue; }
    ov_run "$WORK/shader-overlay-$arch.exe" window "an overlay over a $arch program's window while it compiles: counts, progress bar, material, fades, takes no focus"
  done
  if [ -f "$WORK/shader-overlay-aarch64.exe" ]; then
    ov_run "$WORK/shader-overlay-aarch64.exe" window "the overlay's macOS 15 material (NSVisualEffectView), forced for the test" \
      FINEWINE_TEST_OVERLAY_FALLBACK_MATERIAL=1 FW_OVERLAY_TEST_MATERIAL=visualeffect
    ov_run "$WORK/shader-overlay-aarch64.exe" console "no overlay for a console program that compiles"
    ov_run "$WORK/shader-overlay-aarch64.exe" offscreen "the overlay stays on screen over a window partly past the screen's edge"
    ov_run "$WORK/shader-overlay-aarch64.exe" mostlyoff "the overlay goes to the screen's corner when too little of the window is on screen"
  fi
else fail "could not build tests/runtime/shader-overlay-driver.m"; tail -n 3 "$WORK/ov-build.log"; fi
# Real compiles (tests/runtime/shader-overlay-compile.c). The overlay's trace says when it was
# shown (with the compiles finished by then) and when it went (with the compiles finished in
# all): it must have been shown, gone after the program stopped compiling, with the count
# risen in between and at least the compiles the program made.
if [ "$ov_glsl" = 1 ]; then
  ov_exes=""
  for arch in aarch64 x86_64 i686; do
    cc="$REPO/build/llvm-mingw/bin/$arch-w64-mingw32-clang"
    [ -x "$cc" ] || continue
    case "$arch" in x86_64|i686) [ -f "$RT/lib/wine/aarch64-windows/xtajit64.dll.winestub" ] || continue ;; esac
    if "$cc" -O1 -I"$VKH" -I"$WORK" -o "$WORK/shader-overlay-compile-$arch.exe" "$REPO/tests/runtime/shader-overlay-compile.c" \
         -ld3d11 -ldxgi -ld3dcompiler_47 -ldxguid -luuid -lgdi32 >>"$WORK/ov-build.log" 2>&1; then ov_exes="$ov_exes $arch"
    else fail "could not build tests/runtime/shader-overlay-compile.c for $arch"; tail -n 3 "$WORK/ov-build.log"; fi
  done
  # arch mode count pause min [VAR=value ...] -> "" when the overlay did what it should, else why not
  ov_real(){
    local arch="$1" mode="$2" count="$3" pause="$4" min="$5" log shown hidden; shift 5
    log="$WORK/ovr-$arch-$mode.log"
    env "$@" WINEDEBUG=-all,+fwoverlay DXMT_SHADER_CACHE=0 perl -e 'alarm 120; exec @ARGV' \
      "$RT/bin/wine" "$WORK/shader-overlay-compile-$arch.exe" "$mode" "$count" "$pause" 4 </dev/null >"$log" 2>&1
    grep -aq "shader-overlay-compile: ok $mode $count" "$log" || { echo " $arch/$mode(program: $(grep -a '^shader-overlay-compile: ' "$log" | tail -n 1 | tr -d '\r'))"; return; }
    shown="$(grep -a 'shown over window' "$log" | head -n 1 | tr -d '\r' | sed -n 's/.* finished \([0-9]*\)$/\1/p')"
    hidden="$(grep -a 'hidden after' "$log" | tail -n 1 | tr -d '\r' | sed -n 's/.* finished \([0-9]*\)$/\1/p')"
    if [ "$mode" = vulkan-console ]; then
      [ -z "$shown" ] || echo " $arch/$mode(shown for a console program)"
      return
    fi
    [ -n "$shown" ] || { echo " $arch/$mode(never shown)"; return; }
    [ -n "$hidden" ] || { echo " $arch/$mode(never hidden)"; return; }
    [ "$hidden" -gt "$shown" ] && [ "$hidden" -ge "$min" ] || echo " $arch/$mode(shown at $shown, hidden at $hidden, expected at least $min)"
  }
  if [ -f "$RT/lib/dxmt/aarch64-windows/d3d11.dll" ]; then
    bad=""; archs=""
    for arch in $ov_exes; do
      [ "$arch" = i686 ] && [ ! -f "$RT/lib/dxmt/i386-windows/d3d11.dll" ] && continue
      # Each round: a vertex and a pixel shader translated, and a pipeline state.
      bad="$bad$(ov_real "$arch" d3d11 20 0 60 WINEDLLPATH="$RT/lib/dxmt")"; archs="$archs $arch"
    done
    if [ -n "$archs" ] && [ -z "$bad" ]; then pass "the overlay shows while Direct3D 11 shaders compile through DXMT, counts them and goes:$archs"
    elif [ -n "$archs" ]; then fail "the overlay with Direct3D 11 compiles through DXMT:$bad"; fi
  fi
  bad=""; archs=""
  for arch in $ov_exes; do
    # Each pipeline: at least a specialization (or library) and a pipeline state.
    bad="$bad$(ov_real "$arch" vulkan 20 20 40)"; archs="$archs $arch"
    bad="$bad$(ov_real "$arch" vulkan-console 20 0 0)"
  done
  if [ -n "$archs" ] && [ -z "$bad" ]; then pass "the overlay shows while Vulkan pipelines compile through MoltenVK, counts them and goes, and never for a console program:$archs"
  elif [ -n "$archs" ]; then fail "the overlay with Vulkan compiles through MoltenVK:$bad"; fi
  # On KosmicKrisp, in the suite's KosmicKrisp prefix (a prefix keeps the Vulkan driver it started with).
  if [ -f "$KK_LIB" ] && [ "${KK_MACOS%%.*}" -ge 26 ] 2>/dev/null && [ -f "$WORK/pfxkk/.update-timestamp" ]; then
    export WINEPREFIX="$WORK/pfxkk" FINEWINE_VULKAN_DRIVER=kosmickrisp
    bad=""; archs=""
    for arch in $ov_exes; do
      [ "$arch" = i686 ] && continue
      bad="$bad$(ov_real "$arch" vulkan 20 20 40)"; archs="$archs $arch"
    done
    if [ -n "$archs" ] && [ -z "$bad" ]; then pass "the overlay shows while Vulkan pipelines compile through KosmicKrisp, counts them and goes:$archs"
    elif [ -n "$archs" ]; then fail "the overlay with Vulkan compiles through KosmicKrisp:$bad"; fi
    # Detailed (runtime 0117, KosmicKrisp 0040): whole pipelines are counted, all 20 of them.
    case " $ov_exes " in *" aarch64 "*)
      ov_real aarch64 vulkan 20 20 40 FINEWINE_SHADER_OVERLAY=detailed >/dev/null
      if grep -aq 'text Building pipelines… 20' "$WORK/ovr-aarch64-vulkan.log"; then
        pass "the detailed overlay counts the 20 pipelines KosmicKrisp builds"
      else fail "the detailed overlay with KosmicKrisp: $(grep -a 'text ' "$WORK/ovr-aarch64-vulkan.log" | tail -n 1 | tr -d '\r')"; fi
      # Off: counted, never shown.
      ov_real aarch64 vulkan 20 0 0 FINEWINE_SHADER_OVERLAY=off >/dev/null
      if grep -aq 'the overlay off' "$WORK/ovr-aarch64-vulkan.log" && ! grep -aq 'shown over window' "$WORK/ovr-aarch64-vulkan.log"; then
        pass "the overlay set off shows nothing while pipelines compile"
      else fail "the overlay set off was shown (or never ran)"; fi ;;
    esac
    "$RT/bin/wineserver" -k 2>/dev/null; "$RT/bin/wineserver" -w 2>/dev/null
    unset FINEWINE_VULKAN_DRIVER
    export WINEPREFIX="$WORK/pfx1"
  fi
fi
unset WINEDLLPATH

export WINEPREFIX="$WORK/pfx2" WINEMSYNC=1 WINEDEBUG=-all
if "$RT/bin/wine" wineboot --init </dev/null >"$WORK/msync.log" 2>&1 && [ -f "$WINEPREFIX/.update-timestamp" ] \
   && [ "$("$RT/bin/wine" cmd /c echo msync-ok </dev/null 2>/dev/null | tr -d '\r')" = "msync-ok" ]; then
  pass "boots with MSync on"
else fail "MSync boot failed (see below)"; tail -n 5 "$WORK/msync.log"; fi

[ "$failed" = 0 ] && echo "all runtime checks passed" || echo "some runtime checks FAILED"
exit "$failed"
