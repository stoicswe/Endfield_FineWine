/* A fixed, low x64 MinGW image. Exercise both ends of the CRT lifetime, and
 * make sure a number in the image's address range is not treated as a VA. */
#include <windows.h>
#include <stdio.h>

static volatile ULONG_PTR number = 0x601000;
static volatile int state;

static void NTAPI on_tls(void *module, DWORD reason, void *reserved)
{
    if (reason == DLL_PROCESS_ATTACH) state = 1;
}

PIMAGE_TLS_CALLBACK const callback __attribute__((section(".CRT$XLY"), used)) = on_tls;

static void __attribute__((constructor)) start(void)
{
    if (state == 1) state = 2;
}

static void __attribute__((destructor)) finish(void)
{
    if (state == 3) puts("fixed-x64: ok");
}

int main(void)
{
    if ((ULONG_PTR)GetModuleHandleW(NULL) < 0x100000000ULL || state != 2 || number != 0x601000)
        return 1;
    state = 3;
    return 0;
}
