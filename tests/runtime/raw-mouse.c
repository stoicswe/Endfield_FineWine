/* Raw mouse input from the Mac's own mouse events (runtime patch 0144).
 *
 * raw-mouse <seconds>: a topmost window that registers for raw mouse input and, when the time
 * is up, prints "raw <WM_INPUT messages> <sum of |dx|+|dy|> moves <WM_MOUSEMOVE messages>".
 * tests/runtime/mouse-moves.swift moves the mouse over it with events macOS gives the program
 * but not GameController, as when GameController gives a game nothing: the raw movement must
 * not be zero. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static long raw_count, raw_sum, move_count;

static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_INPUT)
    {
        RAWINPUT ri;
        UINT size = sizeof(ri);
        if (GetRawInputData((HRAWINPUT)lp, RID_INPUT, &ri, &size, sizeof(RAWINPUTHEADER)) != (UINT)-1 &&
            ri.header.dwType == RIM_TYPEMOUSE)
        {
            raw_count++;
            raw_sum += labs(ri.data.mouse.lLastX) + labs(ri.data.mouse.lLastY);
        }
    }
    else if (msg == WM_MOUSEMOVE) move_count++;
    else if (msg == WM_DESTROY) PostQuitMessage(0);
    return DefWindowProcW(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show)
{
    WNDCLASSW wc = { 0 };
    RAWINPUTDEVICE rid = { 1, 2, 0, NULL };  /* generic desktop, mouse */
    int seconds = atoi(cmd) > 0 ? atoi(cmd) : 6;
    DWORD end;
    HWND hwnd;
    MSG msg;

    wc.lpfnWndProc = proc;
    wc.hInstance = inst;
    wc.lpszClassName = L"rawmouse";
    RegisterClassW(&wc);
    hwnd = CreateWindowExW(WS_EX_TOPMOST, L"rawmouse", L"raw mouse", WS_POPUP | WS_VISIBLE,
                           100, 100, 400, 400, NULL, NULL, inst, NULL);
    SetForegroundWindow(hwnd);
    rid.hwndTarget = hwnd;
    RegisterRawInputDevices(&rid, 1, sizeof(rid));
    end = GetTickCount() + seconds * 1000;
    while (GetTickCount() < end)
    {
        MsgWaitForMultipleObjects(0, NULL, FALSE, 50, QS_ALLINPUT);
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
    }
    printf("raw %ld %ld moves %ld\n", raw_count, raw_sum, move_count);
    fflush(stdout);
    return 0;
}
