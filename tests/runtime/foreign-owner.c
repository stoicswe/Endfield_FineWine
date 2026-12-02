/* foreign-owner.c: a window owned by a window of another process, the way a game's overlay
 * program puts itself over the game (Hypergryph's PlatformProcess: it is given the game's pid,
 * finds the game's window and makes it its owner with SetWindowLongPtrW(GWLP_HWNDPARENT)).
 *
 * Run it while fullscreen.exe (the "game") runs in the same prefix. It finds that program's
 * window by class, shows an owned 800x500 popup over it for a few seconds and exits. With the
 * game in a full-screen Space, the popup should be shown in that Space, not on the desktop:
 * the runtime's test script checks that from outside (tests/runtime/onscreen.swift).
 * Usage: foreign-owner.exe [seconds shown, default 4] */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static void pump(DWORD ms)
{
    DWORD end = GetTickCount() + ms; MSG msg;
    while (GetTickCount() < end) {
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
        Sleep(10);
    }
}

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 4;
    setvbuf(stdout, NULL, _IONBF, 0);
    HWND game = NULL;
    for (int i = 0; i < 100 && !game; i++) {
        game = FindWindowW(L"FineWineFullscreenTest", NULL);
        if (!game) Sleep(100);
    }
    if (!game) { printf("foreign-owner: no game window found\n"); return 1; }
    DWORD game_pid = 0;
    GetWindowThreadProcessId(game, &game_pid);
    printf("foreign-owner: game window %p in process %lu, this is %lu\n", game, game_pid, GetCurrentProcessId());

    WNDCLASSW wc = {0}; wc.lpfnWndProc = DefWindowProcW; wc.hInstance = GetModuleHandleW(NULL);
    wc.hbrBackground = CreateSolidBrush(RGB(255, 0, 255)); wc.lpszClassName = L"FineWineForeignOwnerTest";
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    RegisterClassW(&wc);
    int w = 800, h = 500, x = (GetSystemMetrics(SM_CXSCREEN) - w) / 2, y = (GetSystemMetrics(SM_CYSCREEN) - h) / 2;
    HWND overlay = CreateWindowExW(0, wc.lpszClassName, L"FineWine foreign owner test", WS_POPUP, x, y, w, h,
                                   NULL, NULL, wc.hInstance, NULL);
    if (!overlay) { printf("foreign-owner: CreateWindow failed %lu\n", GetLastError()); return 1; }
    SetWindowLongPtrW(overlay, GWLP_HWNDPARENT, (LONG_PTR)game);
    printf("foreign-owner: owner is %p\n", GetWindow(overlay, GW_OWNER));
    SetWindowPos(overlay, HWND_TOP, x, y, w, h, SWP_SHOWWINDOW);
    SetForegroundWindow(overlay);
    printf("foreign-owner: shown %dx%d\n", w, h);
    pump(seconds * 1000);
    DestroyWindow(overlay);
    printf("foreign-owner: ok\n");
    return 0;
}
