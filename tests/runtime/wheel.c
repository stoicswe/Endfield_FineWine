/* A window that writes every WM_MOUSEWHEEL and WM_MOUSEHWHEEL it gets to wheel.txt beside the
 * program, one line each: "v <delta>" or "h <delta>". Usage: wheel.exe [seconds]. Used with
 * wheel-events.swift to check how Mac scroll events become wheel steps (runtime patch 0115). */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static FILE *out;

static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL)
    {
        fprintf(out, "%c %d\n", msg == WM_MOUSEWHEEL ? 'v' : 'h', GET_WHEEL_DELTA_WPARAM(wp));
        fflush(out);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show)
{
    WNDCLASSA cls = { 0 };
    DWORD end = GetTickCount() + (cmd && atoi(cmd) > 0 ? atoi(cmd) : 10) * 1000;
    char path[MAX_PATH], *p;
    MSG msg;

    GetModuleFileNameA(NULL, path, MAX_PATH);
    if ((p = strrchr(path, '\\'))) strcpy(p + 1, "wheel.txt");
    if (!(out = fopen(path, "w"))) return 1;
    cls.lpfnWndProc = proc;
    cls.hInstance = inst;
    cls.lpszClassName = "FineWineWheelTest";
    cls.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    RegisterClassA(&cls);
    CreateWindowA(cls.lpszClassName, "Wheel test", WS_POPUP | WS_VISIBLE, 200, 200, 400, 200, NULL, NULL, inst, NULL);
    while (GetTickCount() < end)
    {
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        Sleep(10);
    }
    fprintf(out, "end\n");
    fclose(out);
    return 0;
}
