/* Runtime patch 0126: a thread that waits for a critical section whose owner waits, without a
 * timeout, for that thread to end, ends (Tom Clancy's The Division's worker on quit).
 *
 *   join-deadlock join   the owner wakes a worker, then joins it while holding the worker's lock:
 *                        prints "join-deadlock: ended=1 code=0" (or "stuck" after 15 s)
 *   join-deadlock other  the owner, holding the lock, waits for a different thread that ends
 *                        after 7 s: the lock's waiter must get the lock, not end:
 *                        prints "join-deadlock: other got=1 code=7"
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

static CRITICAL_SECTION lock;
static HANDLE wake;
static volatile LONG got_lock;

static DWORD WINAPI watchdog(void *arg)
{
    Sleep(15000);
    printf("join-deadlock: stuck\n");
    fflush(stdout);
    ExitProcess(2);
}

static DWORD WINAPI worker(void *arg)
{
    WaitForSingleObject(wake, INFINITE);
    EnterCriticalSection(&lock);   /* held by the main thread */
    got_lock = 1;
    LeaveCriticalSection(&lock);
    return 7;
}

static DWORD WINAPI sleeper(void *arg)
{
    Sleep(7000);
    return 0;
}

int main(int argc, char **argv)
{
    HANDLE thread, other;
    DWORD code = 0;

    InitializeCriticalSection(&lock);
    wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    CloseHandle(CreateThread(NULL, 0, watchdog, NULL, 0, NULL));
    thread = CreateThread(NULL, 0, worker, NULL, 0, NULL);

    EnterCriticalSection(&lock);
    SetEvent(wake);
    Sleep(200);   /* the worker is now waiting for the lock */
    if (argc > 1 && !strcmp(argv[1], "other"))
    {
        other = CreateThread(NULL, 0, sleeper, NULL, 0, NULL);
        WaitForSingleObject(other, INFINITE);
        LeaveCriticalSection(&lock);
        WaitForSingleObject(thread, INFINITE);
        GetExitCodeThread(thread, &code);
        printf("join-deadlock: other got=%ld code=%lu\n", got_lock, code);
    }
    else
    {
        WaitForSingleObject(thread, INFINITE);
        LeaveCriticalSection(&lock);
        GetExitCodeThread(thread, &code);
        /* the lock must still work afterwards */
        EnterCriticalSection(&lock);
        LeaveCriticalSection(&lock);
        printf("join-deadlock: ended=%d code=%lu\n", !got_lock, code);
    }
    fflush(stdout);
    ExitProcess(0);
}
