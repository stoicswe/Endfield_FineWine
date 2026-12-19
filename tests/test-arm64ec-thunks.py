# SPDX-License-Identifier: LGPL-2.1-or-later
"""Exercise the build scripts' exit thunk check without LLVM or a Wine tree."""

from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest


CHECK = Path(__file__).resolve().parents[1] / 'scripts/lib/check-exit-thunks.py'
IMPORTS = '''Format: COFF-ARM64X
Import {
  Name: ucrtbase.dll
  ImportAddressTableRVA: 0xB0028
  Symbol: memmove (65)
}
HybridObject {
  Import {
    Name: VCRUNTIME140.dll
    ImportAddressTableRVA: 0xB0000
    Symbol: memcpy (64)
    Symbol: memmove (65)
  }
}
'''
THUNK = '''18008ec9c:   adrp x11, 0x1800b0000 <__imp_memcpy>
18008eca0:   ldr x11, [x11, #0x8]
18008eca4:   adrp x10, 0x180000000
18008eca8:   add x10, x10, #0x0
18008ecac:   b 0x18007e870 <__icall_helper_arm64ec>
'''
OTHER = THUNK.replace('#0x8', '#0x28')
GOOD = THUNK.replace('#0x0', '#0x30')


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
        self.tool('llvm-objdump', THUNK + OTHER)

    def tool(self, name, output, status=0):
        script = self.root / name
        script.write_text(f"#!/bin/sh\ncat <<'EOF'\n{output}\nEOF\nexit {status}\n")
        script.chmod(0o700)

    def check(self, *args):
        return subprocess.run([sys.executable, '-I', CHECK, '--llvm', self.root, *args],
                              text=True, capture_output=True, timeout=10)

    def test_unfiltered_and_filtered_output(self):
        # The helper checks everything. The runtime checks only selected DLLs.
        result = self.check(self.pe)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [f'{self.pe} VCRUNTIME140.dll!memmove',
                                                      f'{self.pe} ucrtbase.dll!memmove'])
        result = self.check('--only', r'vcruntime140(_1)?\.dll', self.pe)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f'{self.pe} VCRUNTIME140.dll!memmove\n')

    def test_filled_thunk(self):
        self.tool('llvm-objdump', GOOD)
        result = self.check(self.pe)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, '')

    def test_runtime_glob_includes_archives(self):
        archive = self.root / 'libexample.a'
        archive.write_bytes(b'!<arch>\n')
        result = self.check(archive, self.pe)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(str(archive), result.stdout)
        self.assertIn('VCRUNTIME140.dll!memmove', result.stdout)

    def test_unrelated_imports_skip_disassembly(self):
        (self.root / 'llvm-objdump').unlink()
        result = self.check('--only', r'msvcr90\.dll', self.pe)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, '')

    def test_missing_tool(self):
        (self.root / 'llvm-readobj').unlink()
        result = self.check(self.pe)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('llvm-readobj', result.stderr)

    def test_failed_tools_even_with_output(self):
        for name, output in [('llvm-objdump', GOOD), ('llvm-readobj', IMPORTS)]:
            with self.subTest(name=name):
                self.tool(name, output, status=1)
                result = self.check('--only', r'vcruntime140\.dll', self.pe)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(name, result.stderr)
                self.assertIn(str(self.pe), result.stderr)

    def test_truncated_pe_does_not_hide_other_findings(self):
        bad = self.root / 'bad.dll'
        bad.write_bytes(b'MZ')
        result = self.check(bad, self.pe)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(str(bad), result.stderr)
        self.assertIn('VCRUNTIME140.dll!memmove', result.stdout)


if __name__ == '__main__':
    unittest.main()
