/* The 32-bit memory size of a GPU is cut to 32 bits, not wrapped to 0 (runtime patch 0073).
 *
 * win32u writes each GPU's memory size twice under
 * HKLM\System\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\NNNN:
 * HardwareInformation.qwMemorySize (REG_QWORD) and HardwareInformation.MemorySize (REG_DWORD).
 * On the Mac side ULONG_MAX is 64 bits, so a size of 4 GiB or more was written modulo 4 GiB,
 * and an exact multiple of 4 GiB as MemorySize 0. Battle.net and Black Ops 4 read it.
 * The size is the Vulkan device-local heap size; when it is below 4 GiB the unfixed runtime
 * gives the same answer, and the test prints a note saying this run cannot tell them apart.
 *
 * Prints "gpu-memory-size: ok ..." on success, or what failed. */

#include <windows.h>
#include <stdio.h>

#define CLASS_KEY L"System\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}"

int main( void )
{
    DISPLAY_DEVICEW dd = { sizeof(dd) };
    WCHAR name[64];
    HKEY class_key, key;
    DWORD i, size, type, value;
    ULONGLONG qw, expect;
    int found = 0, failed = 0;

    /* makes win32u fill in the display device keys */
    if (!EnumDisplayDevicesW( NULL, 0, &dd, 0 ))
    {
        printf( "gpu-memory-size: EnumDisplayDevicesW failed, error %lu\n", GetLastError() );
        return 1;
    }

    if (RegOpenKeyExW( HKEY_LOCAL_MACHINE, CLASS_KEY, 0, KEY_READ, &class_key ))
    {
        printf( "gpu-memory-size: cannot open the display class key\n" );
        return 1;
    }

    for (i = 0; ; i++)
    {
        size = sizeof(name) / sizeof(name[0]);
        if (RegEnumKeyExW( class_key, i, name, &size, NULL, NULL, NULL, NULL )) break;
        if (RegOpenKeyExW( class_key, name, 0, KEY_READ, &key )) continue;

        size = sizeof(qw);
        if (RegQueryValueExW( key, L"HardwareInformation.qwMemorySize", NULL, &type, (BYTE *)&qw, &size ) ||
            type != REG_QWORD)
        {
            RegCloseKey( key );
            continue;
        }
        found++;

        size = sizeof(value);
        if (RegQueryValueExW( key, L"HardwareInformation.MemorySize", NULL, &type, (BYTE *)&value, &size ) ||
            type != REG_DWORD)
        {
            printf( "gpu-memory-size: %ls has qwMemorySize but no REG_DWORD MemorySize\n", name );
            failed = 1;
        }
        else
        {
            expect = qw > 0xffffffff ? 0xffffffff : qw;
            printf( "gpu-memory-size: %ls qwMemorySize %#I64x MemorySize %#lx\n", name, qw, value );
            if (qw <= 0xffffffff)
                printf( "gpu-memory-size: note, %ls is below 4 GiB, so this run cannot tell fixed from unfixed\n", name );
            else if (!(qw & 0xffffffff))
                printf( "gpu-memory-size: %ls is a multiple of 4 GiB (the unfixed runtime wrote 0)\n", name );
            else
                printf( "gpu-memory-size: %ls is 4 GiB or more (the unfixed runtime wrote %#I64x)\n", name, qw & 0xffffffff );
            if (!value || value != expect)
            {
                printf( "gpu-memory-size: %ls MemorySize %#lx, expected %#I64x\n", name, value, expect );
                failed = 1;
            }
        }
        RegCloseKey( key );
    }
    RegCloseKey( class_key );

    if (!found)
    {
        printf( "gpu-memory-size: no GPU has HardwareInformation.qwMemorySize\n" );
        return 1;
    }
    if (failed) return 1;
    printf( "gpu-memory-size: ok, %d GPU(s), MemorySize = min(qwMemorySize, 0xffffffff)\n", found );
    return 0;
}
