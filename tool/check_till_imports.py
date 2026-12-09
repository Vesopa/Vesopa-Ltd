"""Check that our own Windows programs start on every Windows 10 a till runs.

Nicky, 2026-12-09, a till on Windows 10 IoT Enterprise 2016 (build 14393):
"The program can't start because api-ms-win-core-console-l1-2-0.dll is
missing from your computer." vesopa_epos.exe had taken kernel32's functions
from windowsapp.lib, which routes them through API sets, some newer than the
PC's Windows. The runner now links kernel32.lib first (windows/runner/
CMakeLists.txt); this script fails the build if an API set slips back in.

Usage: python tool/check_till_imports.py <Release folder> [...]
Checks the programs we build (vesopa_*.exe); Google's flutter_windows.dll and
the plugins are left alone. Only WinRT's own API sets and the C runtime's
(api-ms-win-crt-*, the Universal CRT built into every Windows 10) are allowed.
No packages needed: it reads the PE import tables itself.
"""
import os
import struct
import sys

# In every Windows 10 since 1507.
ALLOWED = {
    'api-ms-win-core-winrt-l1-1-0.dll',
    'api-ms-win-core-winrt-error-l1-1-0.dll',
    'api-ms-win-core-winrt-error-l1-1-1.dll',
    'api-ms-win-core-winrt-string-l1-1-0.dll',
}


def imports(path):
    """Names of the DLLs a PE file imports, normal and delay-loaded."""
    data = open(path, 'rb').read()
    pe = struct.unpack_from('<I', data, 0x3C)[0]
    if data[pe:pe + 4] != b'PE\0\0':
        raise ValueError('not a PE file')
    n_sections, = struct.unpack_from('<H', data, pe + 6)
    opt_size, = struct.unpack_from('<H', data, pe + 20)
    opt = pe + 24
    magic, = struct.unpack_from('<H', data, opt)
    dirs = opt + (112 if magic == 0x20B else 96)
    sections = []
    for i in range(n_sections):
        s = opt + opt_size + i * 40
        vsize, va, rsize, raw = struct.unpack_from('<IIII', data, s + 8)
        sections.append((va, max(vsize, rsize), raw))

    def off(rva):
        for va, size, raw in sections:
            if va <= rva < va + size:
                return rva - va + raw
        raise ValueError('rva %x outside sections' % rva)

    def name_at(rva):
        o = off(rva)
        return data[o:data.index(b'\0', o)].decode('ascii')

    names = []
    imp_rva, _ = struct.unpack_from('<II', data, dirs + 8 * 1)
    if imp_rva:
        o = off(imp_rva)
        while True:
            desc = struct.unpack_from('<IIIII', data, o)
            if not any(desc):
                break
            names.append(name_at(desc[3]))
            o += 20
    delay_rva, _ = struct.unpack_from('<II', data, dirs + 8 * 13)
    if delay_rva:
        o = off(delay_rva)
        while True:
            desc = struct.unpack_from('<8I', data, o)
            if not any(desc):
                break
            names.append(name_at(desc[1]))
            o += 32
    return names


def main(folders):
    bad = 0
    checked = 0
    for folder in folders:
        for f in sorted(os.listdir(folder)):
            if not (f.lower().startswith('vesopa') and f.lower().endswith('.exe')):
                continue
            checked += 1
            sets = [n for n in imports(os.path.join(folder, f))
                    if n.lower().startswith('api-ms-win-') and n.lower() not in ALLOWED
                    and not n.lower().startswith('api-ms-win-crt-')]
            if sets:
                bad += 1
                print('%s needs API sets an older Windows 10 may not have:' % f)
                for n in sets:
                    print('   ', n)
            else:
                print('%s: ok' % f)
    if not checked:
        print('No vesopa*.exe found in', ', '.join(folders))
        return 1
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:] or ['vesopa_epos/build/windows/x64/runner/Release']))
