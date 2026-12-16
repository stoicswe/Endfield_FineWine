/* A 4K page of a program's image set to PAGE_NOACCESS must fault when read, even when it shares
 * a 16K host page (Apple silicon) with pages that stay accessible; the accessible ones must keep
 * working, for loads and stores. Copy protection that decrypts its image 4K piece by piece on
 * first touch depends on it (Silver Palace: runtime patch 0151). Last, an atomic operation on
 * such a page, which the runtime cannot perform for the program, must still work: the runtime
 * then gives up the locking for the process.
 *
 * Prints "precise-pages: ok" or what went wrong. With FINEWINE_PRECISE_PAGES=0 the no-access
 * read does not fault on a 16K-page Mac; the test then prints "precise-pages: off". */
#include <windows.h>
#include <stdio.h>

static unsigned char area[0x10000 + 0x4000] = { 1 };   /* in the image's .data */
static unsigned char *block;
static volatile LONG faults;

static LONG CALLBACK handler(EXCEPTION_POINTERS *ptrs)
{
    EXCEPTION_RECORD *rec = ptrs->ExceptionRecord;
    DWORD old;
    unsigned char *addr;

    if (rec->ExceptionCode != EXCEPTION_ACCESS_VIOLATION) return EXCEPTION_CONTINUE_SEARCH;
    addr = (unsigned char *)rec->ExceptionInformation[1];
    if (addr < block + 0x1000 || addr >= block + 0x2000) return EXCEPTION_CONTINUE_SEARCH;
    faults++;
    /* what a protector does: decrypt the piece and let the access run again */
    VirtualProtect(block + 0x1000, 0x1000, PAGE_READWRITE, &old);
    return EXCEPTION_CONTINUE_EXECUTION;
}

int main(void)
{
    volatile unsigned char *v;
    unsigned int i, sum = 0;
    DWORD old;
    LONG value;

    block = (unsigned char *)(((ULONG_PTR)area + 0x3fff) & ~(ULONG_PTR)0x3fff);
    v = block;
    for (i = 0; i < 0x4000; i++) block[i] = (unsigned char)(i >> 12) + 0x10;   /* 0x10..0x13 per piece */

    AddVectoredExceptionHandler(1, handler);
    if (!VirtualProtect(block + 0x1000, 0x1000, PAGE_NOACCESS, &old))
    {
        printf("precise-pages: VirtualProtect failed %lu\n", GetLastError());
        return 1;
    }

    /* the accessible pieces keep working while their host page is locked */
    if (v[0] != 0x10 || v[0x2fff] != 0x12 || v[0x3000] != 0x13)
    {
        printf("precise-pages: accessible pieces read %#x %#x %#x\n", v[0], v[0x2fff], v[0x3000]);
        return 1;
    }
    v[0x10] = 0x55; v[0x2010] = 0x66;
    *(volatile ULONG64 *)(block + 0x3ff8) = 0x1122334455667788ull;
    if (v[0x10] != 0x55 || v[0x2010] != 0x66 || *(volatile ULONG64 *)(block + 0x3ff8) != 0x1122334455667788ull)
    {
        printf("precise-pages: stores to accessible pieces were lost\n");
        return 1;
    }
    if (faults)
    {
        printf("precise-pages: %ld faults from accessible pieces\n", faults);
        return 1;
    }

    /* the no-access piece faults once, then reads what it holds */
    sum = v[0x1800];
    if (!faults)
    {
        printf(sum == 0x11 ? "precise-pages: off\n" : "precise-pages: read %#x without a fault\n", sum);
        return sum == 0x11 ? 0 : 1;
    }
    if (faults != 1 || sum != 0x11)
    {
        printf("precise-pages: %ld faults, read %#x\n", faults, sum);
        return 1;
    }

    /* an atomic operation on a locked host page: the runtime cannot perform it, gives up the
     * locking, and the operation must still happen */
    VirtualProtect(block + 0x1000, 0x1000, PAGE_NOACCESS, &old);
    value = InterlockedIncrement((LONG *)(block + 0x2100));
    if (value != 0x12121213)
    {
        printf("precise-pages: atomic increment gave %#lx\n", value);
        return 1;
    }
    printf("precise-pages: ok\n");
    return 0;
}
