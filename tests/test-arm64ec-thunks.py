# SPDX-License-Identifier: LGPL-2.1-or-later
"""Run with python3 tests/test-arm64ec-thunks.py; no LLVM or Wine build required."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest


CHECK = Path(__file__).resolve().parents[1] / 'scripts/lib/check-arm64ec-thunks.py'
IMPORTS = '''Format: COFF-ARM64X
Import {
  Name: ucrtbase.dll
  ImportAddressTableRVA: 0xB0028
  Symbol: memmove (65)
}
HybridObject {
  Format: COFF-ARM64EC
  Import {
    Name: VCRUNTIME140.dll
    ImportAddressTableRVA: 0xB0000
    Symbol: memcpy (64)
    Symbol: memmove (65)
  }
}
'''
# dmsynth.dll: the page symbol is the same even for the next IAT slot.
THUNK = '''18008ec9c:   adrp x11, 0x1800b0000 <__imp_memcpy>
18008eca0:   ldr x11, [x11]
18008eca4:   adrp x10, 0x180000000 <__arm64x_extra_rfe_table_size+0x17fffffd0>
18008eca8:   add x10, x10, #0x0
18008ecac:   b 0x18007e870 <__icall_helper_arm64ec>
'''
GOOD = THUNK.replace('#0x0', '#0x30')
OTHER = THUNK.replace('[x11]', '[x11, #0x28]')


class CheckThunks(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.pe = self.root / 'test module.dll'
        data = bytearray(256)
        data[:2] = b'MZ'
        struct.pack_into('<I', data, 0x3c, 128)
        struct.pack_into('<4sH18xH22xQ', data, 128, b'PE\0\0', 0xaa64, 0x20b, 0x180000000)
        self.pe.write_bytes(data)
        self.tool('llvm-readobj', IMPORTS)

    def tool(self, name, output, status=0):
        script = self.root / name
        script.write_text(f"#!/bin/sh\ncat <<'EOF'\n{output}\nEOF\nexit {status}\n")
        script.chmod(0o700)

    def check(self, disassembly, *args, status=0):
        self.tool('llvm-objdump', disassembly, status)
        return subprocess.run([sys.executable, CHECK, '--llvm-bin', self.root, *args, self.pe],
                              text=True, capture_output=True, timeout=10)

    def test_all_imports_and_multiple_files(self):
        other = self.root / 'steam.exe'
        other.write_bytes(self.pe.read_bytes())
        result = self.check(THUNK + OTHER, other)
        self.assertEqual(result.returncode, 1, result.stderr)
        for name in ('steam.exe', 'test module.dll', 'VCRUNTIME140.dll!memcpy', 'ucrtbase.dll!memmove'):
            self.assertIn(name, result.stderr)

    def test_filter_uses_slot_not_symbol_and_handles_case(self):
        thunk = THUNK.replace('[x11]', '[x11, #8]').replace('<__icall', '<#__icall').upper()
        result = self.check(thunk + OTHER, '--dll', 'vcruntime140.DLL')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('VCRUNTIME140.dll!memmove', result.stderr)
        self.assertNotIn('ucrtbase', result.stderr)
        self.assertNotIn('memcpy', result.stderr)

    def test_repeated_views_and_conflicting_slots(self):
        self.tool('llvm-readobj', IMPORTS + IMPORTS.replace('VCRUNTIME', 'vcruntime'))
        result = self.check(THUNK + THUNK)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stderr.count('!memcpy'), 1)
        self.tool('llvm-readobj', IMPORTS + IMPORTS.replace('memcpy', 'memset'))
        self.assertEqual(self.check(GOOD).returncode, 2)

    def test_other_library_and_unrelated_branch_do_not_fail_check(self):
        unrelated = THUNK.replace('__icall_helper_arm64ec', 'other_function')
        result = self.check(GOOD + OTHER + unrelated, '--dll', 'vcruntime140.dll')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_unverifiable_disassembly_fails_closed(self):
        for dis in ('', 'not disassembly', OTHER, THUNK.replace('[x11]', '[x11, #0x78]'),
                    GOOD + THUNK.replace('add x10, x10, #0x0', 'ret')):
            with self.subTest(dis=dis):
                result = self.check(dis, '--dll', 'vcruntime140.dll')
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn('cannot verify', result.stderr)

    def test_failed_tools_do_not_pass_even_with_output(self):
        self.assertEqual(self.check(GOOD, status=1).returncode, 2)
        self.tool('llvm-readobj', IMPORTS, status=1)
        self.assertEqual(self.check(GOOD).returncode, 2)
        self.tool('llvm-readobj', 'Format: COFF-ARM64X')
        self.assertEqual(self.check(GOOD).returncode, 2)

    def test_invalid_pe_does_not_hide_another_failure(self):
        bad = self.root / 'bad.dll'
        bad.write_bytes(b'MZ')
        result = self.check(THUNK, bad)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn('bad.dll: cannot verify', result.stderr)
        self.assertIn('VCRUNTIME140.dll!memcpy', result.stderr)


if __name__ == '__main__':
    unittest.main()
