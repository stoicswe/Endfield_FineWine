/* An instruction that runs into a page it cannot execute names that page in its access violation.
 *
 * Code protectors decrypt a program a page at a time: code runs into a page that is not yet
 * decrypted, the access violation handler decrypts the page the violation names, and the code goes
 * on. When an instruction begins in a page that is ready and runs into one that is not, Windows
 * names the first byte it could not fetch. FEX named the start of the instruction whenever the 0
 * it reads for a missing byte made the decode fail early (a VEX prefix with no map, 0F 3A with no
 * opcode): the handler was told about the page it had already decrypted, did nothing, and the
 * program faulted on the same instruction forever (Silver Palace entering its world,
 * patches/fex/0019).
 *
 * Each instruction below is put across a page boundary at every split, the second page made
 * inaccessible, and called. The handler only unlocks the page it is told about; it must be told
 * about the second page, once. After three faults naming anything else the case fails (and the
 * page is unlocked so the program can go on).
 *
 * Prints "straddle-fault: ok <cases>" on success.
 * Build: x86_64-w64-mingw32-clang -O1 -o straddle-fault.exe straddle-fault.c */
#include <windows.h>
#include <stdio.h>
#include <string.h>

struct insn { const char *name; unsigned char bytes[16]; int len; };

static const struct insn insns[] = {
    /* decode reaches its end with zeros in place of the missing bytes: always worked */
    { "mov rax, imm64",          { 0x48, 0xb8, 1, 2, 3, 4, 5, 6, 7, 8 }, 10 },
    { "nop dword [rax+rax+0]",   { 0x0f, 0x1f, 0x44, 0x00, 0x00 }, 5 },
    /* a zero byte makes decoding stop early at some splits: the Silver Palace case */
    { "vxorps xmm0, xmm0, xmm0", { 0xc4, 0xe1, 0x78, 0x57, 0xc0 }, 5 },
    { "palignr xmm0, xmm1, 8",   { 0x66, 0x0f, 0x3a, 0x0f, 0xc1, 0x08 }, 6 },
    { "pfmul mm0, mm1",          { 0x0f, 0x0f, 0xc1, 0xb4 }, 4 },
};

static unsigned char *base;      /* two pages */
static SYSTEM_INFO si;
static volatile LONG right, wrong;
static volatile ULONG_PTR last_wrong;

static LONG CALLBACK handler( EXCEPTION_POINTERS *ep )
{
    EXCEPTION_RECORD *rec = ep->ExceptionRecord;
    unsigned char *second = base + si.dwPageSize;
    DWORD old;

    if (rec->ExceptionCode != EXCEPTION_ACCESS_VIOLATION || rec->NumberParameters < 2)
        return EXCEPTION_CONTINUE_SEARCH;
    if (rec->ExceptionInformation[0] == EXCEPTION_EXECUTE_FAULT &&
        (unsigned char *)rec->ExceptionInformation[1] == second)
    {
        right++;
        VirtualProtect( second, si.dwPageSize, PAGE_EXECUTE_READ, &old );
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if ((unsigned char *)rec->ExceptionAddress < base ||
        (unsigned char *)rec->ExceptionAddress >= second + si.dwPageSize)
        return EXCEPTION_CONTINUE_SEARCH;
    last_wrong = rec->ExceptionInformation[1];
    if (++wrong >= 3) VirtualProtect( second, si.dwPageSize, PAGE_EXECUTE_READ, &old );
    return EXCEPTION_CONTINUE_EXECUTION;
}

int main( void )
{
    int cases = 0, failed = 0;
    size_t i;
    int split;
    DWORD old;

    GetSystemInfo( &si );
    base = VirtualAlloc( NULL, 2 * si.dwPageSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE );
    if (!base) { printf( "straddle-fault: VirtualAlloc failed %lu\n", GetLastError() ); return 1; }
    AddVectoredExceptionHandler( 1, handler );

    for (i = 0; i < sizeof(insns) / sizeof(insns[0]); i++)
    {
        for (split = 1; split < insns[i].len; split++)
        {
            unsigned char *start = base + si.dwPageSize - split;
            void (*fn)(void) = (void (*)(void))start;

            VirtualProtect( base, 2 * si.dwPageSize, PAGE_READWRITE, &old );
            memset( base, 0xcc, 2 * si.dwPageSize );
            memcpy( start, insns[i].bytes, insns[i].len );
            start[insns[i].len] = 0xc3; /* ret */
            VirtualProtect( base, si.dwPageSize, PAGE_EXECUTE_READ, &old );
            VirtualProtect( base + si.dwPageSize, si.dwPageSize, PAGE_NOACCESS, &old );
            FlushInstructionCache( GetCurrentProcess(), base, 2 * si.dwPageSize );

            right = wrong = 0;
            fn();
            cases++;
            if (right != 1 || wrong)
            {
                failed++;
                printf( "straddle-fault: %s split after %d byte(s): %ld fault(s) naming the second page, "
                        "%ld naming %p (second page %p)\n", insns[i].name, split, right, wrong,
                        (void *)last_wrong, base + si.dwPageSize );
            }
        }
    }

    if (failed) { printf( "straddle-fault: FAILED %d of %d\n", failed, cases ); return 1; }
    printf( "straddle-fault: ok %d\n", cases );
    return 0;
}
