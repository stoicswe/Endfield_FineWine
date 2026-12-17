/* focus-clip.c: a full-screen window that confines the cursor the way Unity games do, for
 * checking that the game keeps Wine's foreground (keyboard focus) and its cursor clip.
 *
 * Like a Unity player with a confined or locked cursor, it clips the cursor to its window when it
 * is activated and lets go when it is deactivated. Every half second it prints whether it is the
 * foreground window, whether it has the keyboard focus, and the clip rectangle Wine has, plus a
 * line for every activation and focus message.
 * Usage: focus-clip.exe [seconds, default 10] [small] [width height]
 * "small" clips to a 2x2 square at the window's centre, as Unity does for a locked cursor; a
 * width and height first change the display mode, as a game choosing its resolution does. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static HWND window;
static DWORD start;
static BOOL small_clip;

static void clip_to_window(void)
{
    RECT r;
    GetWindowRect(window, &r);
    if (small_clip)
    {
        int x = (r.left + r.right) / 2, y = (r.top + r.bottom) / 2;
        SetRect(&r, x - 1, y - 1, x + 1, y + 1);
    }
    ClipCursor(&r);
}

static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    DWORD t = GetTickCount() - start;
    switch (msg)
    {
    case WM_ACTIVATE:
        printf("%5lu WM_ACTIVATE %s\n", t, LOWORD(wp) ? "active" : "inactive");
        /* like Unity, clip after the activation has been handled, not inside it (and here
         * after the window has settled in its full-screen Space) */
        if (LOWORD(wp)) SetTimer(hwnd, 1, 2000, NULL); else ClipCursor(NULL);
        break;
    case WM_TIMER: KillTimer(hwnd, 1); clip_to_window(); printf("%5lu clipped\n", t); break;
    case WM_LBUTTONDOWN: printf("%5lu WM_LBUTTONDOWN\n", t); break;
    case WM_ACTIVATEAPP: printf("%5lu WM_ACTIVATEAPP %d\n", t, (int)wp); break;
    case WM_SETFOCUS: printf("%5lu WM_SETFOCUS\n", t); break;
    case WM_KILLFOCUS: printf("%5lu WM_KILLFOCUS to %p\n", t, (void *)wp); break;
    case WM_CANCELMODE: printf("%5lu WM_CANCELMODE\n", t); break;
    case WM_KEYDOWN: printf("%5lu WM_KEYDOWN %#lx\n", t, (unsigned long)wp); break;
    case WM_DESTROY: PostQuitMessage(0); break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 10;
    WNDCLASSW wc = {0};
    DWORD end, next = 0;
    MSG msg;

    setvbuf(stdout, NULL, _IONBF, 0);
    start = GetTickCount();
    small_clip = argc > 2 && !strcmp(argv[2], "small");
    if (argc > 4)
    {
        DEVMODEW mode = {.dmSize = sizeof(mode), .dmFields = DM_PELSWIDTH | DM_PELSHEIGHT};
        mode.dmPelsWidth = atoi(argv[3]); mode.dmPelsHeight = atoi(argv[4]);
        printf("mode %lux%lu: %ld\n", mode.dmPelsWidth, mode.dmPelsHeight,
               ChangeDisplaySettingsW(&mode, CDS_FULLSCREEN));
    }
    wc.lpfnWndProc = proc; wc.hInstance = GetModuleHandleW(NULL);
    wc.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH); wc.lpszClassName = L"FineWineFocusClip";
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    RegisterClassW(&wc);
    window = CreateWindowExW(0, wc.lpszClassName, L"FineWine focus test", WS_POPUP, 0, 0,
                             GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN),
                             NULL, NULL, wc.hInstance, NULL);
    ShowWindow(window, SW_SHOW);
    SetForegroundWindow(window);

    end = start + seconds * 1000;
    while (GetTickCount() < end)
    {
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
        if (GetTickCount() >= next)
        {
            RECT clip, screen = {0, 0, GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN)};
            BOOL clipped;
            GetClipCursor(&clip);
            clipped = !EqualRect(&clip, &screen);
            printf("%5lu state fg=%d focus=%d clip=%s (%ld,%ld)-(%ld,%ld)\n", GetTickCount() - start,
                   GetForegroundWindow() == window, GetFocus() == window, clipped ? "yes" : "no",
                   clip.left, clip.top, clip.right, clip.bottom);
            next = GetTickCount() + 500;
        }
        Sleep(10);
    }
    DestroyWindow(window);
    printf("end\n");
    return 0;
}
