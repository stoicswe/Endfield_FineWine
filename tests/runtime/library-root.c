/* Proton's Steam-library root case (runtime patch 0123): the root of the volume a Steam game is
 * installed on is not reported as a mount point. Z:\ is the Mac's root; with
 * STEAM_COMPAT_INSTALL_PATH=/ it is that volume's root. Prints "library-root: reparse=<0|1>";
 * expected 1 without the variable and 0 with it. */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    DWORD attr = GetFileAttributesW(L"Z:\\");
    printf("library-root: reparse=%d\n", attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_REPARSE_POINT) ? 1 : 0);
    return 0;
}
