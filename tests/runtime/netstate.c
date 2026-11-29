/* netstate: InternetGetConnectedState called 2000 times in a row.
 * Prints the time per call and the state. Fails only when a call fails with an
 * error or when the answer changes between calls (a real network change during
 * the run would also do that).
 * Then it waits so that the later calls go through the other paths of runtime
 * patch 0075: a call over 1 s after the kept answer (queues a refresh on the
 * thread pool), a call over 3 s after it (works the answer out on the caller's
 * thread), and a queued refresh while wininet.dll is freed (the thread pool must
 * keep the DLL loaded until the refresh is done). The waits add about 6.5 s.
 * When a call takes more than 500 us on average, " slow" is added after "ok":
 * the answer is then not kept (an unpatched runtime takes milliseconds per call).
 *
 * Build: x86_64-w64-mingw32-clang -O2 -o netstate.exe netstate.c
 */
#include <windows.h>
#include <stdio.h>

#define CALLS 2000

typedef BOOL (WINAPI *state_fn)(DWORD *, DWORD);
typedef BOOL (WINAPI *state_ex_fn)(DWORD *, WCHAR *, DWORD, DWORD);

static int check_call(state_fn get_state, const char *what, BOOL first_ret, DWORD first_flags)
{
    DWORD flags = 0, err;
    BOOL ret;

    SetLastError(0xdeadbeef);
    ret = get_state(&flags, 0);
    err = GetLastError();
    if (!ret && err != ERROR_SUCCESS)
    {
        printf("netstate: failed: %s call returned FALSE, error %lu\n", what, err);
        return 0;
    }
    if (ret != first_ret || flags != first_flags)
    {
        printf("netstate: failed: %s call gave %d/%#lx, first call gave %d/%#lx\n",
               what, ret, flags, first_ret, first_flags);
        return 0;
    }
    return 1;
}

int main(void)
{
    HMODULE mod = LoadLibraryW(L"wininet.dll");
    state_fn get_state;
    state_ex_fn get_state_ex;
    LARGE_INTEGER freq, t0, t1, t2;
    DWORD first_flags = 0, flags, err;
    BOOL first_ret, ret;
    WCHAR name[64];
    double first_ms, per_call_us;
    int i;

    if (!mod) { printf("netstate: failed: LoadLibrary wininet.dll %lu\n", GetLastError()); return 1; }
    get_state = (state_fn)GetProcAddress(mod, "InternetGetConnectedState");
    get_state_ex = (state_ex_fn)GetProcAddress(mod, "InternetGetConnectedStateExW");
    if (!get_state || !get_state_ex) { printf("netstate: failed: missing exports\n"); return 1; }

    QueryPerformanceFrequency(&freq);

    QueryPerformanceCounter(&t0);
    SetLastError(0xdeadbeef);
    first_ret = get_state(&first_flags, 0);
    err = GetLastError();
    QueryPerformanceCounter(&t1);
    if (!first_ret && err != ERROR_SUCCESS)
    {
        printf("netstate: failed: first call returned FALSE, error %lu\n", err);
        return 1;
    }
    first_ms = (t1.QuadPart - t0.QuadPart) * 1000.0 / freq.QuadPart;

    for (i = 0; i < CALLS; i++)
    {
        flags = 0;
        SetLastError(0xdeadbeef);
        ret = get_state(&flags, 0);
        err = GetLastError();
        if (!ret && err != ERROR_SUCCESS)
        {
            printf("netstate: failed: call %d returned FALSE, error %lu\n", i, err);
            return 1;
        }
        if (ret != first_ret || flags != first_flags)
        {
            printf("netstate: failed: call %d gave %d/%#lx, first call gave %d/%#lx\n",
                   i, ret, flags, first_ret, first_flags);
            return 1;
        }
    }
    QueryPerformanceCounter(&t2);
    per_call_us = (t2.QuadPart - t1.QuadPart) * 1000000.0 / freq.QuadPart / CALLS;

    /* the Ex form with a name buffer goes through the same answer */
    flags = 0;
    name[0] = 0;
    ret = get_state_ex(&flags, name, sizeof(name) / sizeof(name[0]), 0);
    if (ret != first_ret || flags != first_flags)
    {
        printf("netstate: failed: Ex call gave %d/%#lx, first call gave %d/%#lx\n",
               ret, flags, first_ret, first_flags);
        return 1;
    }

    /* over 1 s old: this call gets the kept answer and queues a refresh */
    Sleep(1200);
    if (!check_call(get_state, "refresh-queuing", first_ret, first_flags)) return 1;
    Sleep(200);
    if (!check_call(get_state, "after-refresh", first_ret, first_flags)) return 1;

    /* over 3 s old: the caller works it out itself */
    Sleep(3200);
    if (!check_call(get_state, "over-3-s", first_ret, first_flags)) return 1;

    /* queue a refresh and free wininet at once; the refresh must not run in unloaded code */
    Sleep(1200);
    if (!check_call(get_state, "refresh-before-unload", first_ret, first_flags)) return 1;
    FreeLibrary(mod);
    Sleep(500);

    printf("netstate: ok%s connected=%d flags=%#lx name=\"%ls\" first call %.2f ms, %d calls %.1f us per call\n",
           per_call_us > 500.0 ? " slow" : "", first_ret, first_flags, name, first_ms, CALLS, per_call_us);
    return 0;
}
