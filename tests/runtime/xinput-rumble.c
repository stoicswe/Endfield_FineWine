/* XInputSetState hands the vibration to a thread of xinput's own (runtime patch 0069).
 * Without a controller this checks what can be checked: the return values, that
 * many calls from several threads return quickly and do not hang, and that
 * xinput keeps working after FreeLibrary and a second LoadLibrary (a regression
 * check only: the update thread already keeps the module loaded). Without a
 * controller XInputSetState returns ERROR_DEVICE_NOT_CONNECTED before anything
 * is queued, so the rumble thread's writes are not reached.
 * Prints "xinput-rumble: ok ..." on success. */
#include <windows.h>
#include <xinput.h>
#include <stdio.h>

typedef DWORD (WINAPI *set_state_fn)(DWORD, XINPUT_VIBRATION *);
typedef DWORD (WINAPI *get_state_fn)(DWORD, XINPUT_STATE *);

static set_state_fn pXInputSetState;
static get_state_fn pXInputGetState;
static LONG bad_results;

static BOOL load(HMODULE *module)
{
    if (!(*module = LoadLibraryA("xinput1_3.dll"))) return FALSE;
    pXInputSetState = (set_state_fn)GetProcAddress(*module, "XInputSetState");
    pXInputGetState = (get_state_fn)GetProcAddress(*module, "XInputGetState");
    return pXInputSetState && pXInputGetState;
}

static DWORD WINAPI hammer(void *arg)
{
    XINPUT_VIBRATION vib;
    DWORD i, ret, index = (DWORD)(ULONG_PTR)arg;

    for (i = 0; i < 2000; i++)
    {
        vib.wLeftMotorSpeed = (WORD)(i * 37);
        vib.wRightMotorSpeed = (WORD)(65535 - i * 37);
        ret = pXInputSetState(index, &vib);
        if (ret != ERROR_SUCCESS && ret != ERROR_DEVICE_NOT_CONNECTED) InterlockedIncrement(&bad_results);
    }
    return 0;
}

int main(void)
{
    XINPUT_VIBRATION zero = {0};
    XINPUT_STATE state;
    HANDLE threads[4];
    HMODULE module;
    DWORD i, ret, get, start, elapsed, connected = 0;

    if (!load(&module)) { printf("xinput-rumble: FAILED to load xinput1_3.dll\n"); return 1; }

    if ((ret = pXInputSetState(XUSER_MAX_COUNT, &zero)) != ERROR_BAD_ARGUMENTS)
    {
        printf("xinput-rumble: FAILED index 4 returned %lu, not ERROR_BAD_ARGUMENTS\n", ret);
        return 1;
    }

    for (i = 0; i < XUSER_MAX_COUNT; i++)
    {
        ret = pXInputSetState(i, &zero);
        get = pXInputGetState(i, &state);
        if (ret != ERROR_SUCCESS && ret != ERROR_DEVICE_NOT_CONNECTED)
        {
            printf("xinput-rumble: FAILED slot %lu returned %lu\n", i, ret);
            return 1;
        }
        if ((ret == ERROR_SUCCESS) != (get == ERROR_SUCCESS))
        {
            printf("xinput-rumble: FAILED slot %lu: set state %lu, get state %lu disagree\n", i, ret, get);
            return 1;
        }
        if (ret == ERROR_SUCCESS) connected++;
    }

    start = GetTickCount();
    for (i = 0; i < 4; i++) threads[i] = CreateThread(NULL, 0, hammer, (void *)(ULONG_PTR)i, 0, NULL);
    if (WaitForMultipleObjects(4, threads, TRUE, 20000))
    {
        printf("xinput-rumble: FAILED 8000 XInputSetState calls did not finish in 20 s\n");
        return 1;
    }
    elapsed = GetTickCount() - start;
    for (i = 0; i < 4; i++) CloseHandle(threads[i]);
    if (bad_results)
    {
        printf("xinput-rumble: FAILED %ld calls returned an unexpected error\n", bad_results);
        return 1;
    }

    /* regression check: xinput keeps working after a reload */
    FreeLibrary(module);
    if (!load(&module)) { printf("xinput-rumble: FAILED to load xinput1_3.dll again\n"); return 1; }
    if ((ret = pXInputSetState(0, &zero)) != ERROR_SUCCESS && ret != ERROR_DEVICE_NOT_CONNECTED)
    {
        printf("xinput-rumble: FAILED after reload slot 0 returned %lu\n", ret);
        return 1;
    }
    /* if a controller is attached, stop its motors before exiting */
    for (i = 0; i < XUSER_MAX_COUNT; i++) pXInputSetState(i, &zero);
    Sleep(100);

    printf("xinput-rumble: ok (%lu controller(s), 8000 calls in %lu ms)\n", connected, elapsed);
    return 0;
}
