#!/bin/bash
# capture-hang.sh — while a Windows program in FineWine is frozen, write down where its threads are.
#
# Runs FineWine's hang snapshot (runtime-extras/hang-snapshot) in the frozen program's prefix,
# with the runtime and sync mode its Wine server was started with, and saves the report on the
# Desktop. The report names, for each thread, the x64 code it was stopped in (module+offset,
# export names where there are any) and the return addresses on its stack; macOS's `sample`
# cannot name code run by the x64 emulator. Threads that look busy come first.
#
# The program is stopped one thread at a time for a moment, 20 times; it is left running.
#
#   scripts/capture-hang.sh [--prefix <folder or name>] [--process <name.exe or Windows pid>]
#                           [--samples N] [--interval MS] [--out <file>]
#                           [--code SPEC]... [--mem SPEC[:LEN]]...
#
# --code and --mem go to the tool as they are (version 3): --code writes out the function at
# SPEC and what it calls, --mem reads memory at SPEC after each sample. SPEC is module+0xOFF,
# module!export or 0xADDRESS, then ",OFF" steps that follow pointers (see hang-snapshot.c).
#
# Without --prefix it uses the FineWine prefix whose Wine server is running (it asks if there
# are several). Without --process it picks the program with the most threads that is not one of
# Wine's own. Needs a runtime with lib/finewine/hang-snapshot (scripts/build-hang-snapshot.sh);
# HANG_SNAPSHOT_EXE=<path> uses another copy of finewine-hang-snapshot.exe, and one beside this
# script is used when the runtime has none.
#
# Written for macOS /bin/bash 3.2.
set -uo pipefail

PREFIX_ARG="" PROCESS="--busiest" SAMPLES=20 INTERVAL=100 OUT=""
EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX_ARG="${2:?}"; shift 2 ;;
    --process) PROCESS="${2:?}"; shift 2 ;;
    --samples) SAMPLES="${2:?}"; shift 2 ;;
    --interval) INTERVAL="${2:?}"; shift 2 ;;
    --out) OUT="${2:?}"; shift 2 ;;
    --code|--mem) EXTRA+=("$1" "${2:?}"); shift 2 ;;
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "capture-hang: unknown argument $1 (see --help)" >&2; exit 2 ;;
  esac
done

die() { echo "capture-hang: $*" >&2; exit 1; }
SUPPORT="$HOME/Library/Application Support/FineWine"
SERVER_ROOT="/tmp/.wine-$(id -u)"

# The folder name Wine's server uses for a prefix: server-<device>-<inode> of the prefix folder.
server_dir_for() {
  local s; s="$(stat -f '%d %i' "$1" 2>/dev/null)" || return 1
  printf '%s/server-%x-%x' "$SERVER_ROOT" ${s% *} ${s#* }
}

# Every FineWine prefix: the app's folder, and <drive>/FineWine/Prefixes on drives it knows.
list_prefixes() {
  local d
  for d in "$SUPPORT/Prefixes"/*/; do [ -f "$d/finewine.json" ] && echo "${d%/}"; done
  if [ -f "$SUPPORT/prefix-drives.json" ]; then
    /usr/bin/python3 -I -c 'import json,sys
for d in json.load(open(sys.argv[1])).get("drives", []):
    p = d.get("path") if isinstance(d, dict) else d
    if p: print(p)' "$SUPPORT/prefix-drives.json" 2>/dev/null | while read -r drive; do
      for d in "$drive/FineWine/Prefixes"/*/; do [ -f "$d/finewine.json" ] && echo "${d%/}"; done
    done
  fi
}

PREFIX=""
if [ -n "$PREFIX_ARG" ]; then
  if [ -d "$PREFIX_ARG" ]; then PREFIX="$(cd "$PREFIX_ARG" && pwd)"
  else
    while read -r p; do
      case "$(basename "$p")" in "$PREFIX_ARG"*) PREFIX="$p"; break ;; esac
    done < <(list_prefixes)
    [ -n "$PREFIX" ] || die "no FineWine prefix called $PREFIX_ARG"
  fi
else
  live=()
  while read -r p; do
    sd="$(server_dir_for "$p")" && [ -S "$sd/socket" ] && live+=("$p")
  done < <(list_prefixes)
  [ ${#live[@]} -gt 0 ] || die "no FineWine prefix has a running Wine server: is the program still running? (or pass --prefix)"
  if [ ${#live[@]} -eq 1 ]; then PREFIX="${live[0]}"
  else
    echo "Several prefixes are running:"
    i=1; for p in "${live[@]}"; do echo "  $i) $(basename "$p")"; i=$((i + 1)); done
    printf "Which one? "; read -r n
    PREFIX="${live[$((n - 1))]:-}"; [ -n "$PREFIX" ] || die "no such choice"
  fi
fi
SDIR="$(server_dir_for "$PREFIX")" || die "cannot read $PREFIX"
[ -S "$SDIR/socket" ] || die "the Wine server of $(basename "$PREFIX") is not running"

# The runtime: the one the running server was started from (a different Wine could not talk to it).
RT=""
for pid in $(pgrep -x wineserver 2>/dev/null); do
  cwd="$(lsof -a -d cwd -p "$pid" -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)"
  # /tmp is /private/tmp on macOS
  case "$cwd" in "$SDIR"|"/private$SDIR")
    exe="$(ps -o comm= -p "$pid" 2>/dev/null)"
    case "$exe" in */bin/wineserver) RT="${exe%/bin/wineserver}" ;; esac ;;
  esac
done
[ -n "$RT" ] || RT="/Applications/FineWine.app/Contents/Resources/Runtime"
RT="$(cd "$RT" 2>/dev/null && pwd -P)" || die "the runtime folder is gone"
[ -x "$RT/bin/wine" ] || die "no Wine in $RT"

TOOL="${HANG_SNAPSHOT_EXE:-}"
[ -n "$TOOL" ] || TOOL="$RT/lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe"
[ -f "$TOOL" ] || TOOL="$(cd "$(dirname "$0")" && pwd)/finewine-hang-snapshot.exe"
[ -f "$TOOL" ] || die "this runtime has no hang snapshot (scripts/build-hang-snapshot.sh), and there is no finewine-hang-snapshot.exe beside this script"

# The sync mode is a server setting: use the one the prefix's programs were started with.
SYNC="$(plutil -extract settings.syncMode raw "$PREFIX/finewine.json" 2>/dev/null || echo standard)"
export WINEPREFIX="$PREFIX" WINEDEBUG=-all
if [ "$SYNC" = msync ]; then export WINEMSYNC=1; else unset WINEMSYNC; fi

[ -n "$OUT" ] || OUT="$HOME/Desktop/FineWine hang snapshot $(date '+%Y-%m-%d %H.%M.%S').txt"
echo "Prefix:  $PREFIX"
echo "Runtime: $RT"
echo "Taking $SAMPLES samples of ${PROCESS#--} ..."
{
  echo "capture-hang: prefix $(basename "$PREFIX"), runtime $RT, sync $SYNC"
  [ -f "$RT/runtime.json" ] && echo "runtime.json: $(tr -d '\n' < "$RT/runtime.json" | cut -c1-400)"
  echo
} > "$OUT"
# ${EXTRA[@]+...}: bash 3.2 calls an empty array unbound under set -u
"$RT/bin/wine" "$TOOL" --samples "$SAMPLES" --interval "$INTERVAL" ${EXTRA[@]+"${EXTRA[@]}"} "$PROCESS" </dev/null 2>/dev/null \
  | tr -d '\r' >> "$OUT"
status=${PIPESTATUS[0]}
if [ "$status" -ne 0 ]; then
  echo "capture-hang: the snapshot failed (exit $status); what it said is in $OUT" >&2
  exit 1
fi
echo "Saved: $OUT"
