/* Proton's WINE_IGNORE_STARTUP_SHOW_WINDOW (runtime patch 0122): a program started minimised
 * (STARTF_USESHOWWINDOW with SW_SHOWMINNOACTIVE) shows its first window minimised, unless the
 * variable is set. Starts itself with "child"; the child creates a window, shows it with
 * SW_SHOWNORMAL (the first ShowWindow takes the start-up state) and exits with IsIconic.
 * Prints "startup-show: iconic=<0|1>". */
#include <windows.h>
#include <stdio.h>

int wmain(int argc, WCHAR **argv)
{
    WCHAR self[MAX_PATH], cmd[MAX_PATH + 16];
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    DWORD code = 2;

    if (argc > 1 && !wcscmp(argv[1], L"child"))
    {
        HWND hwnd = CreateWindowW(L"static", L"startup-show", WS_OVERLAPPEDWINDOW, 0, 0, 200, 100, NULL, NULL, NULL, NULL);
        BOOL iconic;
        ShowWindow(hwnd, SW_SHOWNORMAL);
        iconic = IsIconic(hwnd);
        DestroyWindow(hwnd);
        return iconic ? 1 : 0;
    }
    GetModuleFileNameW(NULL, self, MAX_PATH);
    swprintf(cmd, ARRAYSIZE(cmd), L"\"%ls\" child", self);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_SHOWMINNOACTIVE;
    if (CreateProcessW(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
    {
        WaitForSingleObject(pi.hProcess, 20000);
        GetExitCodeProcess(pi.hProcess, &code);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
    }
    printf("startup-show: iconic=%lu\n", (unsigned long)code);
    return 0;
}
