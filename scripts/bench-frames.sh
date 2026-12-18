#!/usr/bin/env bash
# bench-frames.sh — frame times, 1% lows, shader start-up and memory of one Direct3D 11 test
# program (tests/runtime/bench-frames.c), on FineWine's runtime and, to compare, on CrossOver.
#
# The same x64 Windows program runs on both: on FineWine through FEX, on CrossOver through
# Rosetta, each with DXMT. It draws off screen, so no window, display or refresh rate gets into
# the numbers. Results go to build/bench/<time>/ (one file of frame times and one of memory
# samples per run) and a table is printed:
#   avg ms / p50 / p99   frame time, without the first 5 frames (warm-up)
#   1% low fps           1000 / the average of the slowest 1% of frames
#   compile / create / first use   ms to compile 32 pixel shaders (HLSL), create them, and
#                        draw once with each (where DXMT builds the Metal pipelines; its
#                        cache for the test program is emptied first, so it is a cold start:
#                        ~250 ms on an M-series Mac, against ~20 ms with the cache kept)
#   peak MB              the program's largest footprint (`top`'s MEM: what macOS charges its
#                        processes for, compressed and swapped pages included). The test
#                        program needs ~100 MB, so it shows the cost of each runtime, not
#                        swap pressure; for that, watch a real game with --observe.
#   swap+ / compr+ MB    how much macOS' swap and memory compressor grew during the run, for
#                        the whole Mac: other programs count too, so run it on an idle Mac
# Memory is read with `top` every half second during each run, which costs a few percent of
# frame time (about 5% here); both runtimes pay it alike.
# Each runtime runs --runs times (3 by default); the last row of each is the median.
#
# Usage:
#   scripts/bench-frames.sh [--finewine RUNTIME] [--crossover APP] [--frames N] [--runs N]
#     --finewine   a FineWine runtime folder (default: build/finewine-runtime, else the one
#                  inside /Applications/FineWine.app)
#     --crossover  a CrossOver app (/Applications/CrossOver.app or a patched copy). A bottle
#                  named finewine-bench-<pid> set to DXMT is made for the run and deleted after.
#   scripts/bench-frames.sh --observe PID [SECONDS]
#     Only samples the memory of a program that is already running (footprint, swap,
#     compressor), until it exits or SECONDS pass. It reads what `top`, `sysctl` and `vm_stat`
#     show and does nothing to the process, so it can watch a game with an anti-cheat.
#
# Never point this at a game: it starts only its own test program. CrossOver is not part of
# FineWine and is not in CI, so the comparison runs only where CrossOver is installed.
# Needs a Windows x64 compiler: build/llvm-mingw (scripts/build-fex.sh toolchain) or
# Homebrew's mingw-w64.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"

FW_RT=""; CX_APP=""; FRAMES=600; RUNS=3; OBSERVE=""; OBSERVE_SECONDS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --finewine)  FW_RT="${2:?--finewine needs a folder}"; shift 2 ;;
    --crossover) CX_APP="${2:?--crossover needs an app}"; shift 2 ;;
    --frames)    FRAMES="${2:?--frames needs a number}"; shift 2 ;;
    --runs)      RUNS="${2:?--runs needs a number}"; shift 2 ;;
    --observe)   OBSERVE="${2:?--observe needs a process id}"; OBSERVE_SECONDS="${3:-}"; break ;;
    -h|--help)   sed -n '2,32p' "$0"; exit 0 ;;
    *)           echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done
case "$FRAMES$RUNS" in *[!0-9]*) echo "--frames and --runs take whole numbers" >&2; exit 2 ;; esac
[ "$FRAMES" -ge 100 ] || { echo "--frames must be 100 or more (a 1% low needs at least one frame)" >&2; exit 2; }
[ "$RUNS" -ge 1 ] || { echo "--runs must be 1 or more" >&2; exit 2; }

PAGE_SIZE="$(/usr/sbin/sysctl -n hw.pagesize)"

# MB of footprint of the given processes together, as `top` shows it ("56M", "1.2G", "980K",
# with a + or - after it when it changed): what macOS charges them for, compressed and swapped
# pages included, unlike their resident size. `top` reads it from the kernel's accounting
# (proc_pid_rusage) without opening the process, unlike `footprint` or `vmmap`.
footprint_mb(){ # pid...
  local args="" pid
  for pid in "$@"; do args="$args -pid $pid"; done
  # shellcheck disable=SC2086
  top -l 1 $args -stats pid,mem 2>/dev/null | awk '
    $1 ~ /^[0-9]+$/ { v = $2; sub(/[+-]$/, "", v); u = substr(v, length(v)); v = substr(v, 1, length(v) - 1)
                      if (v !~ /^[0-9.]+$/) { bad = 1; next }
                      if (u == "K") v /= 1024; else if (u == "G") v *= 1024; else if (u == "B") v /= 1048576; else if (u != "M") { bad = 1; next }
                      total += v }
    END { if (bad) exit 1; printf "%d\n", total }'
}

# One sample: footprint MB of the given pids, swap used MB, compressor MB. Fails when macOS'
# numbers do not read, rather than writing a zero.
memory_sample(){ # pid...
  local total=0 swap comp
  if [ $# -gt 0 ]; then
    total="$(footprint_mb "$@")" || { echo "could not read the footprint from top" >&2; return 1; }
  fi
  swap="$(/usr/sbin/sysctl -n vm.swapusage | sed -n 's/.*used = \([0-9]*\)\.[0-9]*M.*/\1/p')"
  comp="$(vm_stat | sed -n 's/^Pages occupied by compressor: *\([0-9]*\)\./\1/p')"
  if [ -z "$swap" ] || [ -z "$comp" ]; then
    echo "could not read swap (sysctl vm.swapusage) or the compressor (vm_stat)" >&2; return 1
  fi
  printf '%s,%s,%s,%s\n' "$(date +%s)" "$total" "$swap" "$((comp * PAGE_SIZE / 1048576))"
}

# The test program's own processes: those whose command line names bench-frames.exe, but not
# CrossOver's launcher script (--bottle) or its winewrapper.exe, which only wait for it.
program_pids(){
  ps -axww -o pid=,command= | awk '/bench-frames\.exe/ && !/--bottle/ && !/winewrapper\.exe/ && !/awk/ { print $1 }'
}

# Samples every half second, into $1, until process $3 is gone (or the time is up). With a
# 4th argument the processes measured are found again at each sample (program_pids): the
# Windows program starts a moment after its launcher. Without it, $3 alone is measured.
sample_memory(){ # csv seconds-or-empty pid [find]
  local csv="$1" limit="$2" watched="$3" find="${4:-}" start pids
  start="$(date +%s)"
  echo "time,footprint_mb,swap_mb,compressed_mb" > "$csv"
  while kill -0 "$watched" 2>/dev/null; do
    if [ -n "$find" ]; then pids="$(program_pids)"; else pids="$watched"; fi
    # shellcheck disable=SC2086
    memory_sample $pids >> "$csv" || exit 1
    if [ -n "$limit" ] && [ $(( $(date +%s) - start )) -ge "$limit" ]; then break; fi
    sleep 0.5
  done
}

memory_summary(){ # csv -> "peak swap+ compr+"
  awk -F, 'NR == 2 { s0 = $3; c0 = $4 }
           NR > 1  { if ($2 > p) p = $2; if ($3 - s0 > ds) ds = $3 - s0; if ($4 - c0 > dc) dc = $4 - c0 }
           END     { printf "%d %d %d\n", p, ds, dc }' "$1"
}

if [ -n "$OBSERVE" ]; then
  case "$OBSERVE" in *[!0-9]*) echo "--observe takes a process id" >&2; exit 2 ;; esac
  kill -0 "$OBSERVE" 2>/dev/null || { echo "no process $OBSERVE" >&2; exit 2; }
  OUT="$REPO/build/bench/observe-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"
  echo "sampling $OBSERVE ($(ps -o comm= -p "$OBSERVE")) into $OUT/memory.csv; Ctrl-C stops"
  trap 'echo; echo "peak MB, swap+ MB, compressor+ MB: $(memory_summary "$OUT/memory.csv")"; exit 0' INT
  sample_memory "$OUT/memory.csv" "$OBSERVE_SECONDS" "$OBSERVE"
  echo "peak MB, swap+ MB, compressor+ MB: $(memory_summary "$OUT/memory.csv")"
  exit 0
fi

if [ -z "$FW_RT" ]; then
  FW_RT="$REPO/build/finewine-runtime"
  [ -x "$FW_RT/bin/wine" ] || FW_RT="/Applications/FineWine.app/Contents/Resources/Runtime"
fi
[ -x "$FW_RT/bin/wine" ] || { echo "no FineWine runtime at $FW_RT (give one with --finewine)" >&2; exit 2; }
[ -d "$FW_RT/lib/dxmt" ] || { echo "the runtime at $FW_RT has no DXMT (lib/dxmt)" >&2; exit 2; }
CX_ROOT=""
if [ -n "$CX_APP" ]; then
  CX_ROOT="$CX_APP/Contents/SharedSupport/CrossOver"
  [ -x "$CX_ROOT/bin/wine" ] && [ -x "$CX_ROOT/bin/cxbottle" ] || { echo "no CrossOver at $CX_APP" >&2; exit 2; }
fi

CC="$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang"
[ -x "$CC" ] || CC="$(command -v x86_64-w64-mingw32-gcc || true)"
# Homebrew's folder is not on the PATH of every shell (a clean environment, a launchd job).
if [ -z "$CC" ] && [ -x /opt/homebrew/bin/x86_64-w64-mingw32-gcc ]; then CC=/opt/homebrew/bin/x86_64-w64-mingw32-gcc; fi
[ -n "$CC" ] || { echo "no Windows x64 compiler: scripts/build-fex.sh toolchain, or brew install mingw-w64" >&2; exit 2; }

WORK="$(mktemp -d)"
# DXMT keeps the Metal shaders it built per executable name here. It is emptied before each
# run, so that every "first use" is a cold start, and after the last.
DXMT_CACHE="$(getconf DARWIN_USER_CACHE_DIR)dxmt/bench-frames.exe"
BOTTLE="finewine-bench-$$"
cleanup(){
  WINEPREFIX="$WORK/pfx" "$FW_RT/bin/wineserver" -k 2>/dev/null || true
  if [ -n "$CX_ROOT" ]; then "$CX_ROOT/bin/cxbottle" --bottle "$BOTTLE" --delete --force >/dev/null 2>&1 || true; fi
  rm -rf "$WORK" "$DXMT_CACHE"
}
trap cleanup EXIT

"$CC" -O2 -o "$WORK/bench-frames.exe" "$REPO/tests/runtime/bench-frames.c" -ld3d11 -ld3dcompiler_47 -ldxguid -luuid \
  > "$WORK/build.log" 2>&1 || { echo "could not build tests/runtime/bench-frames.c:"; tail -n 5 "$WORK/build.log"; exit 1; }

OUT="$REPO/build/bench/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"

# Start the test program in the background; LAUNCHER is the pid to wait on.
LAUNCHER=""
start_finewine(){ # frames-file
  WINEPREFIX="$WORK/pfx" WINEDEBUG=-all WINEMSYNC=1 WINEDLLPATH="$FW_RT/lib/dxmt" \
    WINEDLLOVERRIDES="winedbg.exe=d;winemenubuilder.exe=d;mscoree=d;mshtml=d" \
    "$FW_RT/bin/wine" "$WORK/bench-frames.exe" "$FRAMES" </dev/null 2>/dev/null > "$1" &
  LAUNCHER=$!
}
start_crossover(){ # frames-file
  "$CX_ROOT/bin/wine" --bottle "$BOTTLE" --wait-children --no-convert 'C:\bench-frames.exe' "$FRAMES" \
    </dev/null 2>/dev/null > "$1" &
  LAUNCHER=$!
}

run_one(){ # label start-function run-number
  local label="$1" start="$2" n="$3" frames="$OUT/$1-$3-frames.txt" csv="$OUT/$1-$3-memory.csv" summary
  rm -rf "$DXMT_CACHE"
  "$start" "$frames"
  sample_memory "$csv" "" "$LAUNCHER" find
  wait "$LAUNCHER" || true
  tr -d '\r' < "$frames" > "$frames.tmp" && mv "$frames.tmp" "$frames"
  if ! grep -q '^frame_ms' "$frames"; then
    echo "$label run $n gave no frame times:" >&2; tail -n 3 "$frames" >&2; return 1
  fi
  # Without DXMT the numbers would be Wine's own Direct3D (wined3d), not the comparison asked for.
  if ! grep -qx 'dxmt 1' "$frames"; then
    echo "$label run $n did not draw with DXMT (winemetal.dll not loaded)" >&2; return 1
  fi
  summary="$(memory_summary "$csv")"
  if [ "${summary%% *}" = 0 ]; then
    echo "$label run $n: the program was never seen while sampling memory ($csv)" >&2; return 1
  fi
  echo "$label $n $frames $csv $summary" >> "$OUT/runs.txt"
}

echo "FineWine: $FW_RT ($("$FW_RT/bin/wine" --version 2>/dev/null))"
WINEPREFIX="$WORK/pfx" WINEDEBUG=-all "$FW_RT/bin/wine" wineboot --init </dev/null >/dev/null 2>&1
if [ -n "$CX_ROOT" ]; then
  echo "CrossOver: $CX_APP (bottle $BOTTLE, DXMT)"
  "$CX_ROOT/bin/cxbottle" --bottle "$BOTTLE" --create --template win10_64 \
    --param 'EnvironmentVariables:CX_GRAPHICS_BACKEND=dxmt' >/dev/null 2>&1 \
    || { echo "could not make the CrossOver bottle $BOTTLE" >&2; exit 1; }
  cp "$WORK/bench-frames.exe" "$HOME/Library/Application Support/CrossOver/Bottles/$BOTTLE/drive_c/"
fi
echo "$FRAMES frames, $RUNS runs each; results in $OUT"
: > "$OUT/runs.txt"
n=1
while [ "$n" -le "$RUNS" ]; do
  run_one finewine start_finewine "$n"
  if [ -n "$CX_ROOT" ]; then run_one crossover start_crossover "$n"; fi
  n=$((n + 1))
done

python3 - "$OUT/runs.txt" <<'PY' | tee "$OUT/summary.txt"
import statistics, sys

WARM_UP = 5
rows = {}
for line in open(sys.argv[1]):
    label, n, frames, _csv, peak, swap, comp = line.split()
    values, extra = [], {}
    for entry in open(frames):
        parts = entry.split()
        if parts[0] == "frame_ms":
            values.append(float(parts[1]))
        elif parts[0] in ("compile_ms", "create_ms", "first_use_ms"):
            extra[parts[0]] = float(parts[1])
    missing = {"compile_ms", "create_ms", "first_use_ms"} - extra.keys()
    if missing:
        sys.exit("%s: no %s" % (frames, ", ".join(sorted(missing))))
    values = values[WARM_UP:]
    ordered = sorted(values)
    slowest = ordered[-max(1, len(ordered) // 100):]
    row = [statistics.fmean(values), statistics.median(values), ordered[int(0.99 * (len(ordered) - 1))],
           1000 / statistics.fmean(slowest), extra["compile_ms"], extra["create_ms"],
           extra["first_use_ms"], float(peak), float(swap), float(comp)]
    rows.setdefault(label, []).append((n, row))

head = ["avg ms", "p50", "p99", "1% low fps", "compile", "create", "first use", "peak MB", "swap+ MB", "compr+ MB"]
print("%-16s" % "" + "".join("%11s" % h for h in head))
for label, runs in rows.items():
    for n, row in runs:
        print("%-16s" % ("%s #%s" % (label, n)) + "".join("%11.2f" % v for v in row))
    median = [statistics.median(r[i] for _, r in runs) for i in range(len(head))]
    print("%-16s" % ("%s median" % label) + "".join("%11.2f" % v for v in median))
PY
