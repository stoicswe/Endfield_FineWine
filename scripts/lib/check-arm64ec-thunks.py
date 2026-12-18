# SPDX-License-Identifier: LGPL-2.1-or-later
"""Reject lld ARM64EC import thunks that would jump to the image base for an x64 target."""

import argparse
from collections import deque
from pathlib import Path
import re
import struct
import subprocess
import sys


def image_base(path):
    with path.open('rb') as f:
        dos = f.read(64)
        if len(dos) != 64 or dos[:2] != b'MZ':
            raise ValueError('not a PE file')
        f.seek(struct.unpack_from('<I', dos, 0x3c)[0])
        pe = f.read(56)
        if len(pe) != 56 or pe[:4] != b'PE\0\0' or pe[24:26] != b'\x0b\x02':
            raise ValueError('not a PE32+ file')
        return struct.unpack_from('<Q', pe, 24 + 24)[0]


def import_slots(output, base):
    # ARM64X can have a second (ARM64EC) view. Index both by the actual IAT
    # address, not by name or import order. Repeated imports share a slot.
    slots = {}
    dll = iat = None
    for line in output.splitlines():
        key, _, value = line.strip().partition(':')
        key, value = key.lower(), value.strip()
        if key == 'name':
            dll, iat = value, None
        elif key == 'importaddresstablerva':
            iat = base + int(value, 16)
        elif key == 'symbol' and iat is not None:
            if not dll or not value:
                raise ValueError('incomplete llvm-readobj import')
            symbol = value.split()[0]
            library, name = slots.setdefault(iat, (dll, symbol))
            if library.lower() != dll.lower() or name != symbol:
                raise ValueError(f'conflicting imports at IAT slot {iat:#x}')
            iat += 8
    if not slots:
        raise ValueError('no imports recognized in llvm-readobj output')
    return slots


# lld emits these four instructions immediately before the branch. x11 loads
# the import, x10 points to its exit thunk. A missing thunk has RVA zero.
# The symbol printed next to adrp is just the start of a page, not the import.
IMM = r'(0x[0-9a-f]+|[0-9]+)'
THUNK = re.compile(
    r'\s*[0-9a-f]+:\s*adrp\s+x11,\s*(0x[0-9a-f]+)\b[^\n]*\n'
    r'\s*[0-9a-f]+:\s*ldr\s+x11,\s*\[x11(?:,\s*#' + IMM + r')?\]\s*\n'
    r'\s*[0-9a-f]+:\s*adrp\s+x10,\s*(0x[0-9a-f]+)\b[^\n]*\n'
    r'\s*[0-9a-f]+:\s*add\s+x10,\s*x10,\s*#' + IMM + r'\s*', re.I)
HELPER = re.compile(r'^\s*[0-9a-f]+:\s*b\s+0x[0-9a-f]+\s+<#?__icall_helper_arm64ec(?:\+0x0+)?>', re.I)


def null_exit_thunks(lines, slots, base, dll):
    previous = deque(maxlen=4)
    checked = 0
    missing = set()
    for line in lines:
        if HELPER.match(line):
            m = THUNK.fullmatch(''.join(previous))
            if not m:
                raise ValueError(f'unrecognized import thunk at {line.strip()}')
            page, offset, exit_page, exit_offset = m.groups()
            slot = int(page, 16) + int(offset or '0', 0)
            if slot not in slots:
                raise ValueError(f'unknown import address table slot {slot:#x}')
            library, symbol = slots[slot]
            if not dll or library.lower() == dll.lower():
                checked += 1
                if int(exit_page, 16) + int(exit_offset, 0) == base:
                    missing.add(f'{library}!{symbol}')
        previous.append(line)
    if not checked:
        raise ValueError(f'no ARM64EC import thunks recognized for {dll or "any DLL"}')
    return sorted(missing)


def check(path, llvm, dll):
    base = image_base(path)
    imports = subprocess.check_output([llvm / 'llvm-readobj', '--coff-imports', path], text=True)
    slots = import_slots(imports, base)
    # Stream the disassembly: even a stripped icu.dll produces ~80 MB of text.
    cmd = [llvm / 'llvm-objdump', '-d', '--no-show-raw-insn', path]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, text=True) as proc:
        missing = null_exit_thunks(proc.stdout, slots, base, dll)
    if proc.returncode:
        raise subprocess.CalledProcessError(proc.returncode, cmd)
    return missing


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--llvm-bin', required=True, type=Path, help='directory with llvm-readobj and llvm-objdump')
    parser.add_argument('--dll', help='only check imports from this DLL (case insensitive)')
    parser.add_argument('paths', type=Path, nargs='+', metavar='PE')
    args = parser.parse_args()
    status = 0
    for path in args.paths:
        try:
            missing = check(path, args.llvm_bin, args.dll)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(f'{path}: cannot verify ARM64EC exit thunks: {error}', file=sys.stderr)
            status = 2
        else:
            if missing:
                print(f'{path}: missing ARM64EC exit thunks: {", ".join(missing)}', file=sys.stderr)
                status = max(status, 1)
    return status


if __name__ == '__main__':
    raise SystemExit(main())
