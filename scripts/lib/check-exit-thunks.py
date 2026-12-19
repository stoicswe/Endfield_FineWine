#!/usr/bin/env python3
"""check-exit-thunks.py — list the ARM64EC import thunks whose exit thunk is the image base.

An ARM64EC call to an import goes through a thunk the linker makes; when the function is x64
code, the thunk passes the call on through an exit thunk. clang emits none for the functions
the compiler calls on its own (memcpy for copies and the like), and lld then fills in 0, the
image base: a call through that thunk to x64 code jumps into the module's own header (FineWine
issue 167; runtime patch 0155, steam-helper/ec_exit_thunks.c).

Usage: check-exit-thunks.py --llvm <llvm bin dir> [--only REGEX] FILE...
Prints "<file> <dll>!<function>" for each such thunk. --only keeps the imports whose DLL name
matches REGEX (case ignored), and skips the files that import from no such DLL. A thunk is
named by the import address table slot it loads, so thunks without a symbol of their own are
named too. Import libraries in the runtime glob are skipped. A successful scan exits 0 even
when it prints findings; unreadable images or failed LLVM commands produce diagnostics on
stderr and exit 2 so the build cannot mistake an incomplete scan for a clean one.
"""

import argparse
import re
import struct
import subprocess
import sys


def run(*args):
    return subprocess.run(args, capture_output=True, text=True, check=True).stdout


def image_base(path):
    with open(path, "rb") as f:
        head = f.read(64)
        if head.startswith(b"!<arch>\n"):  # import libraries alongside the runtime DLLs
            return None
        if not head.startswith(b"MZ"):
            raise ValueError("missing DOS header")
        f.seek(struct.unpack_from("<I", head, 0x3c)[0])
        pe = f.read(56)
    if not pe.startswith(b"PE\0\0"):
        raise ValueError("missing PE signature")
    return struct.unpack_from("<Q", pe, 24 + 24)[0]


def imports(llvm, path, base):
    """{address of the slot in the import address table: "dll!function"}"""
    slots, dll, iat = {}, None, None
    for line in run(llvm + "/llvm-readobj", "--coff-imports", path).splitlines():
        m = re.match(r"\s*Name: (\S+)", line)
        if m:
            dll, iat = m.group(1), None
            continue
        m = re.match(r"\s*ImportAddressTableRVA: 0x([0-9A-Fa-f]+)", line)
        if m:
            iat = base + int(m.group(1), 16)
            continue
        m = re.match(r"\s*Symbol: (\S+)", line)
        if m and iat is not None:
            slots[iat] = "%s!%s" % (dll, m.group(1))
            iat += 8
    return slots


def empty_exit_thunks(llvm, path, only):
    base = image_base(path)
    if base is None:
        return []
    slots = imports(llvm, path, base)
    if only and not any(only.match(name.split("!")[0]) for name in slots.values()):
        return []
    found, x10, x11 = [], None, None
    for line in run(llvm + "/llvm-objdump", "-d", "--no-show-raw-insn", path).splitlines():
        if re.match(r"[0-9a-f]+ <", line):
            x10 = x11 = None
            continue
        m = re.search(r"\badrp\s+x11, 0x([0-9a-f]+)", line)
        if m:
            x11 = int(m.group(1), 16)
            continue
        m = re.search(r"\bldr\s+x11, \[x11, #0x([0-9a-f]+)\]", line)
        if m and x11 is not None:
            x11 += int(m.group(1), 16)
            continue
        m = re.search(r"\badrp\s+x10, 0x([0-9a-f]+)", line)
        if m:
            x10 = int(m.group(1), 16)
            continue
        m = re.search(r"\badd\s+x10, x10, #0x([0-9a-f]+)", line)
        if m and x10 is not None:
            x10 += int(m.group(1), 16)
            continue
        if re.search(r"\bb\s+0x[0-9a-f]+ <__icall_helper_arm64ec>", line):
            if x10 == base:
                name = slots.get(x11, "?")
                if not only or only.match(name.split("!")[0]):
                    found.append(name)
            x10 = x11 = None
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--llvm", required=True)
    parser.add_argument("--only")
    parser.add_argument("files", nargs="+")
    args = parser.parse_args()
    only = re.compile(r"(?:%s)$" % args.only, re.I) if args.only else None
    status = 0
    for path in args.files:
        try:
            for name in empty_exit_thunks(args.llvm, path, only):
                print(path, name)
        except (OSError, ValueError, struct.error, subprocess.CalledProcessError) as exc:
            print(f"{path}: cannot check exit thunks: {exc}", file=sys.stderr)
            status = 2
    return status


if __name__ == "__main__":
    sys.exit(main())
