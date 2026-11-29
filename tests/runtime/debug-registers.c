/* x64 debug registers are kept and read back, as on Windows (runtime patch 0094).
 *
 * Under the emulator SetThreadContext(CONTEXT_DEBUG_REGISTERS) reported success and the next
 * GetThreadContext gave zeros; copy protection writes them and checks (Call of Duty: Infinite
 * Warfare quit a second after its first frame). This checks, for an x64 program:
 *  - the thread reads back Dr0-Dr3 and Dr7 it set on itself, and another (suspended) thread's;
 *  - an address above user space reads back as 0 and Dr7 keeps only its legal bits, as Windows
 *    sanitizes them;
 *  - an exception handler's context has CONTEXT_SEGMENTS and CONTEXT_DEBUG_REGISTERS and the
 *    thread's values, and a value the handler writes there is kept after it continues;
 *  - a real handle to the calling thread with a full context (which does not return) keeps them;
 *  - a thread created suspended keeps what was set on it right away;
 *  - a set that fails (a handle without THREAD_SET_CONTEXT) changes nothing;
 *  - with no breakpoint enabled in Dr7, and after clearing, they read back as zeros, as on Windows.
 * The registers do not fire (nothing is programmed into the processor): not checked.
 * Prints "debug-registers: ok" or what failed. x64 only. */
#include <windows.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("debug-registers: " __VA_ARGS__); printf("\n"); } } while (0)

static volatile LONG target[4];
static DWORD seen_flags;
static DWORD64 seen_dr0, seen_dr7;
static int handler_writes;

static LONG CALLBACK handler(EXCEPTION_POINTERS *e)
{
    CONTEXT *c = e->ContextRecord;

    if (e->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION) return EXCEPTION_CONTINUE_SEARCH;
    seen_flags = c->ContextFlags;
    seen_dr0 = c->Dr0;
    seen_dr7 = c->Dr7;
    if (handler_writes)
    {
        c->Dr1 = (DWORD64)&target[1];
        c->Dr7 |= 1 << 2;
    }
    c->Rip += 2;  /* ud2 */
    return EXCEPTION_CONTINUE_EXECUTION;
}

static DWORD WINAPI idle(void *arg)
{
    for (;;) Sleep(1000);
    return 0;
}

static BOOL get(HANDLE thread, CONTEXT *c)
{
    memset(c, 0, sizeof(*c));
    c->ContextFlags = CONTEXT_DEBUG_REGISTERS;
    return GetThreadContext(thread, c);
}

int main(void)
{
    const DWORD64 dr7 = 1 | (3 << 16) | (3 << 18);  /* L0, write, 4 bytes */
    CONTEXT c;
    HANDLE other;

    AddVectoredExceptionHandler(1, handler);

    memset(&c, 0, sizeof(c));
    c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    c.Dr0 = (DWORD64)&target[0];
    c.Dr3 = 0xffff800000001000ull;  /* kernel address: Windows keeps 0 */
    c.Dr7 = dr7 | 0x2000;           /* GD is not a user-mode bit */
    CHECK(SetThreadContext(GetCurrentThread(), &c), "SetThreadContext on itself failed (%lu)", GetLastError());
    CHECK(get(GetCurrentThread(), &c), "GetThreadContext on itself failed (%lu)", GetLastError());
    CHECK(c.ContextFlags & 0x10, "GetThreadContext dropped CONTEXT_DEBUG_REGISTERS (flags %lx)", c.ContextFlags);
    CHECK(c.Dr0 == (DWORD64)&target[0], "own Dr0 read back %llx, wrote %llx", c.Dr0, (DWORD64)&target[0]);
    CHECK(c.Dr3 == 0, "own Dr3 with a kernel address read back %llx, Windows gives 0", c.Dr3);
    CHECK(c.Dr7 == dr7, "own Dr7 read back %llx, expected %llx", c.Dr7, dr7);

    __asm__ volatile("ud2");
    CHECK((seen_flags & 0x10001f) == 0x10001f, "an exception handler's context flags are %lx, Windows has 0x10001f in them", seen_flags);
    CHECK(seen_dr0 == (DWORD64)&target[0] && seen_dr7 == dr7, "an exception handler sees Dr0 %llx Dr7 %llx", seen_dr0, seen_dr7);

    handler_writes = 1;
    __asm__ volatile("ud2");
    handler_writes = 0;
    get(GetCurrentThread(), &c);
    CHECK(c.Dr1 == (DWORD64)&target[1] && c.Dr7 == (dr7 | 4), "Dr1/Dr7 a handler set read back %llx/%llx", c.Dr1, c.Dr7);

    other = CreateThread(NULL, 0, idle, NULL, 0, NULL);
    Sleep(50);
    SuspendThread(other);
    memset(&c, 0, sizeof(c));
    c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    c.Dr2 = 0x12340000;
    c.Dr7 = 1 << 4;
    CHECK(SetThreadContext(other, &c), "SetThreadContext on another thread failed (%lu)", GetLastError());
    CHECK(get(other, &c), "GetThreadContext on another thread failed (%lu)", GetLastError());
    CHECK(c.Dr2 == 0x12340000 && c.Dr7 == (1 << 4), "another thread's Dr2/Dr7 read back %llx/%llx", c.Dr2, c.Dr7);
    get(GetCurrentThread(), &c);
    CHECK(c.Dr2 == 0, "this thread's Dr2 is %llx after setting another thread's", c.Dr2);
    ResumeThread(other);

    {
        static volatile int resumed;
        HANDLE self;
        CONTEXT full;

        DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &self, 0, FALSE, DUPLICATE_SAME_ACCESS);
        memset(&full, 0, sizeof(full));
        RtlCaptureContext(&full);
        if (!resumed)
        {
            resumed = 1;
            full.ContextFlags = CONTEXT_ALL;
            full.Dr0 = (DWORD64)&target[2];
            full.Dr7 = 1;
            SetThreadContext(self, &full);  /* resumes after RtlCaptureContext */
            CHECK(0, "SetThreadContext with a full context returned");
        }
        get(GetCurrentThread(), &c);
        CHECK(c.Dr0 == (DWORD64)&target[2] && c.Dr7 == 1, "a full context set through a real handle to itself read back Dr0 %llx Dr7 %llx", c.Dr0, c.Dr7);
        CloseHandle(self);
    }

    {
        HANDLE fresh = CreateThread(NULL, 0, idle, NULL, CREATE_SUSPENDED, NULL), limited;

        memset(&c, 0, sizeof(c));
        c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
        c.Dr1 = 0x56780000;
        c.Dr7 = 1 << 2;
        CHECK(SetThreadContext(fresh, &c), "SetThreadContext on a new suspended thread failed (%lu)", GetLastError());
        get(fresh, &c);
        CHECK(c.Dr1 == 0x56780000 && c.Dr7 == (1 << 2), "a new suspended thread's Dr1/Dr7 read back %llx/%llx", c.Dr1, c.Dr7);
        TerminateThread(fresh, 0);
        CloseHandle(fresh);

        limited = OpenThread(THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, GetCurrentThreadId());
        get(GetCurrentThread(), &c);
        {
            DWORD64 before = c.Dr0;
            memset(&c, 0, sizeof(c));
            c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
            c.Dr0 = 0x9abc0000;
            c.Dr7 = 1;
            CHECK(!SetThreadContext(limited, &c), "SetThreadContext through a handle without THREAD_SET_CONTEXT succeeded");
            get(GetCurrentThread(), &c);
            CHECK(c.Dr0 == before, "a failed SetThreadContext changed Dr0 to %llx (was %llx)", c.Dr0, before);
        }
        CloseHandle(limited);
    }

    memset(&c, 0, sizeof(c));
    c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    c.Dr0 = (DWORD64)&target[3];  /* no enable bit in Dr7 */
    SetThreadContext(GetCurrentThread(), &c);
    get(GetCurrentThread(), &c);
    CHECK(!c.Dr0, "Dr0 without an enable bit in Dr7 read back %llx, Windows gives 0", c.Dr0);

    memset(&c, 0, sizeof(c));
    c.ContextFlags = CONTEXT_DEBUG_REGISTERS;
    SetThreadContext(GetCurrentThread(), &c);
    get(GetCurrentThread(), &c);
    CHECK(!c.Dr0 && !c.Dr1 && !c.Dr7, "cleared registers read back Dr0 %llx Dr1 %llx Dr7 %llx", c.Dr0, c.Dr1, c.Dr7);

    if (failures) { printf("debug-registers: failed (%d)\n", failures); return 1; }
    printf("debug-registers: ok (kept per thread, sanitized, in exception contexts, through a full context, cleared)\n");
    return 0;
}
