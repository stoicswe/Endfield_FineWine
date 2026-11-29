/* Three checks for runtime patch 0062.
 *
 * 1. Several threads call FlushProcessWriteBuffers at the same time, in a loop, for 3 s,
 *    while another thread suspends one of them, flushes and resumes it (as a garbage
 *    collector does). On macOS two threads in that call at once could wait for each other
 *    for good. A watchdog reports a failure when no call finished for 3 s.
 * 2. An overlapped pipe read is completed later, into an OVERLAPPED whose status crosses a
 *    16-byte boundary (it starts 14 bytes into a 16-byte block). The release store of that
 *    status used to fault on Apple silicon, and so did the acquire load of it in
 *    GetOverlappedResult(Ex). The OVERLAPPED is read with plain loads first, then with
 *    GetOverlappedResult and GetOverlappedResultEx.
 * 3. A waitable timer set with a huge relative due time (-0x7fffffffffffffff) must be sent to
 *    wineserver as -2^62: NtQueryTimer must report about 2^62 ticks remaining. Without the
 *    fix wineserver's subtraction wraps, and the timer reads as due in about 2^63 ticks (or,
 *    if the clocks are one tick apart, it fires at once). The timer must also not fire, and
 *    with it and an unset threadpool timer the process must stay idle: under 0.3 s of CPU in
 *    2 s. The idle check alone may pass without the fix, since the wrap usually lands far in
 *    the future too.
 *
 * Prints "flush-buffers: ok ..." when all three pass, else what failed. Build it for x64
 * (x86_64-w64-mingw32-clang) and, for the 32-bit path of check 2, for x86 (i686-).
 */
#include <windows.h>
#include <winternl.h>
#include <stdio.h>

#define FLUSHERS 8

static volatile LONG stop;
static volatile LONG calls;

static DWORD WINAPI flusher(void *arg)
{
    (void)arg;
    while (!stop)
    {
        FlushProcessWriteBuffers();
        InterlockedIncrement(&calls);
    }
    return 0;
}

static DWORD WINAPI suspender(void *arg)
{
    HANDLE *threads = arg;
    unsigned int i = 0;

    while (!stop)
    {
        HANDLE t = threads[i++ % FLUSHERS];
        if (SuspendThread(t) != (DWORD)-1)
        {
            FlushProcessWriteBuffers();
            ResumeThread(t);
        }
        InterlockedIncrement(&calls);
        Sleep(1);
    }
    return 0;
}

static int check_flush(void)
{
    HANDLE threads[FLUSHERS], sus;
    LONG last = 0, now;
    DWORD start = GetTickCount(), still = GetTickCount();
    int i;

    for (i = 0; i < FLUSHERS; i++)
        if (!(threads[i] = CreateThread(NULL, 0, flusher, NULL, 0, NULL)))
        {
            printf("flush-buffers: FAILED CreateThread (error %lu)\n", GetLastError());
            return 0;
        }
    sus = CreateThread(NULL, 0, suspender, threads, 0, NULL);

    while (GetTickCount() - start < 3000)
    {
        Sleep(250);
        now = calls;
        if (now != last) { last = now; still = GetTickCount(); }
        else if (GetTickCount() - still > 3000) break;
    }
    if (GetTickCount() - still > 3000)
    {
        printf("flush-buffers: FAILED FlushProcessWriteBuffers stopped after %ld calls (threads waiting for each other)\n", last);
        fflush(stdout);
        TerminateProcess(GetCurrentProcess(), 3);
    }
    stop = 1;
    if (WaitForMultipleObjects(FLUSHERS, threads, TRUE, 5000) != WAIT_OBJECT_0
        || (sus && WaitForSingleObject(sus, 5000) != WAIT_OBJECT_0))
    {
        printf("flush-buffers: FAILED flushing threads did not finish\n");
        fflush(stdout);
        TerminateProcess(GetCurrentProcess(), 3);
    }
    printf("flushes: %ld calls from %d threads in 3 s\n", calls, FLUSHERS + 1);
    return 1;
}

static int check_iosb(void)
{
    static const char name[] = "\\\\.\\pipe\\finewine-flush-buffers-iosb";
    static const char msg[] = "status across 16 bytes";
    char *block, buffer[64];
    OVERLAPPED *ov;
    HANDLE server, client;
    DWORD written, wait, got;
    ULONG_PTR status, info;

    /* the OVERLAPPED starts 14 bytes into a 16-byte block: its status takes bytes 14-17 */
    block = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!block) { printf("flush-buffers: FAILED VirtualAlloc\n"); return 0; }
    ov = (OVERLAPPED *)(block + 32 + 14);
    ov->hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);

    server = CreateNamedPipeA(name, PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
                              PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT, 1, 4096, 4096, 0, NULL);
    if (server == INVALID_HANDLE_VALUE) { printf("flush-buffers: FAILED CreateNamedPipe (error %lu)\n", GetLastError()); return 0; }
    client = CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (client == INVALID_HANDLE_VALUE) { printf("flush-buffers: FAILED CreateFile on the pipe (error %lu)\n", GetLastError()); return 0; }

    memset(buffer, 0, sizeof(buffer));
    if (ReadFile(server, buffer, sizeof(msg), NULL, ov))
    {
        printf("flush-buffers: FAILED the read finished at once (nothing was written yet)\n");
        return 0;
    }
    if (GetLastError() != ERROR_IO_PENDING)
    {
        printf("flush-buffers: FAILED ReadFile (error %lu)\n", GetLastError());
        return 0;
    }
    Sleep(100);
    if (!WriteFile(client, msg, sizeof(msg), &written, NULL))
    {
        printf("flush-buffers: FAILED WriteFile (error %lu)\n", GetLastError());
        return 0;
    }
    wait = WaitForSingleObject(ov->hEvent, 5000);
    status = *(volatile ULONG_PTR *)&ov->Internal;
    info = *(volatile ULONG_PTR *)&ov->InternalHigh;
    if (wait != WAIT_OBJECT_0 || (LONG)status != 0 || info != sizeof(msg) || memcmp(buffer, msg, sizeof(msg)))
    {
        printf("flush-buffers: FAILED read into an OVERLAPPED at offset 14: wait %lu, status %#lx, %lu bytes, \"%s\"\n",
               wait, (unsigned long)status, (unsigned long)info, buffer);
        return 0;
    }
    got = 0;
    if (!GetOverlappedResult(server, ov, &got, FALSE) || got != sizeof(msg))
    {
        printf("flush-buffers: FAILED GetOverlappedResult on an OVERLAPPED at offset 14 (error %lu, %lu bytes)\n",
               GetLastError(), got);
        return 0;
    }
    got = 0;
    if (!GetOverlappedResultEx(server, ov, &got, 0, FALSE) || got != sizeof(msg))
    {
        printf("flush-buffers: FAILED GetOverlappedResultEx on an OVERLAPPED at offset 14 (error %lu, %lu bytes)\n",
               GetLastError(), got);
        return 0;
    }
    printf("iosb: a read completed into an OVERLAPPED at %p (status at offset %u of 16), GetOverlappedResult(Ex) read it\n",
           ov, (unsigned int)((ULONG_PTR)ov & 15));
    CloseHandle(client);
    CloseHandle(server);
    CloseHandle(ov->hEvent);
    VirtualFree(block, 0, MEM_RELEASE);
    return 1;
}

static void CALLBACK never_called(PTP_CALLBACK_INSTANCE instance, void *context, PTP_TIMER timer)
{
    (void)instance; (void)context; (void)timer;
}

static double cpu_seconds(void)
{
    FILETIME created, exited, kernel, user;
    ULARGE_INTEGER k, u;

    GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user);
    k.LowPart = kernel.dwLowDateTime; k.HighPart = kernel.dwHighDateTime;
    u.LowPart = user.dwLowDateTime; u.HighPart = user.dwHighDateTime;
    return (double)(k.QuadPart + u.QuadPart) / 1e7;
}

typedef struct
{
    LARGE_INTEGER RemainingTime;
    BOOLEAN TimerState;
} TIMER_BASIC_INFO;

static int check_timer(void)
{
    NTSTATUS (WINAPI *pNtQueryTimer)(HANDLE, int, void *, ULONG, ULONG *) =
        (void *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtQueryTimer");
    TIMER_BASIC_INFO info;
    LONGLONG diff;
    NTSTATUS status;
    PTP_TIMER pool_timer = CreateThreadpoolTimer(never_called, NULL, NULL);
    HANDLE timer = CreateWaitableTimerA(NULL, TRUE, NULL);
    LARGE_INTEGER due;
    double before, spent;
    DWORD wait;

    if (!pool_timer || !timer) { printf("flush-buffers: FAILED could not make the timers\n"); return 0; }
    due.QuadPart = -0x7fffffffffffffffLL;
    if (!SetWaitableTimer(timer, &due, 0, NULL, NULL, FALSE))
    {
        printf("flush-buffers: FAILED SetWaitableTimer (error %lu)\n", GetLastError());
        return 0;
    }
    if (!pNtQueryTimer) { printf("flush-buffers: FAILED no NtQueryTimer\n"); return 0; }
    memset(&info, 0, sizeof(info));
    if ((status = pNtQueryTimer(timer, 0 /* TimerBasicInformation */, &info, sizeof(info), NULL)))
    {
        printf("flush-buffers: FAILED NtQueryTimer (status %#lx)\n", (unsigned long)status);
        return 0;
    }
    /* -2^62 relative, give or take the time between the two clock reads (allow 1000 s) */
    diff = info.RemainingTime.QuadPart - ((LONGLONG)1 << 62);
    if (diff > 10000000000LL || diff < -10000000000LL)
    {
        printf("flush-buffers: FAILED a timer due in -0x7fffffffffffffff has %#llx ticks left, not about 2^62 (expiry not clamped)\n",
               (unsigned long long)info.RemainingTime.QuadPart);
        return 0;
    }
    Sleep(300);
    before = cpu_seconds();
    wait = WaitForSingleObject(timer, 2000);
    spent = cpu_seconds() - before;
    CloseThreadpoolTimer(pool_timer);
    CloseHandle(timer);
    if (wait != WAIT_TIMEOUT)
    {
        printf("flush-buffers: FAILED a timer due in 14,600 years fired (wait %lu)\n", wait);
        return 0;
    }
    if (spent >= 0.3)
    {
        printf("flush-buffers: FAILED %.2f s of CPU in 2 s with idle timers (timer thread spinning)\n", spent);
        return 0;
    }
    printf("timers: expiry sent as -2^62, %.2f s of CPU in 2 s, far timer did not fire\n", spent);
    return 1;
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    if (!check_flush()) return 1;
    if (!check_iosb()) return 1;
    if (!check_timer()) return 1;
    printf("flush-buffers: ok (concurrent flushes, OVERLAPPED across 16 bytes, far timers)\n");
    return 0;
}
