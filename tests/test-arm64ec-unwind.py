# SPDX-License-Identifier: LGPL-2.1-or-later
"""Run the ARM64EC exception search with a bounded, scripted unwinder.

Usage: python3 tests/test-arm64ec-unwind.py build/finewine-runtime-src
"""

import argparse
import subprocess
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('wine_source', type=Path)
    args = parser.parse_args()
    source = (args.wine_source / 'dlls/ntdll/signal_arm64ec.c').read_text()
    start = source.index('\nNTSTATUS call_seh_handlers(')
    function = source[start:source.index('\n}', start) + 2]
    fixture = Path(__file__).parent / 'fixtures/arm64ec-unwind.c'
    with tempfile.TemporaryDirectory(prefix='arm64ec-unwind-') as tmp:
        c_file, binary = Path(tmp) / 'search.c', Path(tmp) / 'search'
        c_file.write_text(fixture.read_text().replace('/* @implementation */', function))
        subprocess.run(['clang', '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
                        c_file, '-o', binary], check=True)
        return subprocess.run([binary], timeout=5).returncode


if __name__ == '__main__':
    raise SystemExit(main())
