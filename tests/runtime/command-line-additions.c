/* Proton's per-program command-line additions (runtime patch 0120): a program started from a
 * path that names one of Proton's entries gets its switch appended, whether CreateProcess is
 * given the program's name or only a command line; other programs do not.
 *
 * Copies itself to %TEMP%\8Bit Fiesta Steam\nw.exe and to %TEMP%\finewine-plain\nw.exe, starts
 * them with the argument "child", which print their own command line, and prints
 *
 *   cmdline-additions: named=<0|1> cmdline=<0|1> other=<0|1>
 *
 * where 1 means the child saw --disable_direct_composition=1. Expected: 1 1 0. */
#include <windows.h>
#include <stdio.h>
#include <wchar.h>

static int run(const WCHAR *exe, BOOL with_app_name)
{
    WCHAR cmd[2 * MAX_PATH], out[4096];
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    SECURITY_ATTRIBUTES sa = { sizeof(sa), NULL, TRUE };
    HANDLE rd, wr;
    char buf[8192];
    DWORD got, total = 0;

    if (!CreatePipe(&rd, &wr, &sa, 0)) return -1;
    SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = wr;
    si.hStdError = wr;
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
    swprintf(cmd, ARRAYSIZE(cmd), L"\"%ls\" child", exe);
    if (!CreateProcessW(with_app_name ? exe : NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi))
    {
        CloseHandle(rd);
        CloseHandle(wr);
        return -1;
    }
    CloseHandle(wr);
    while (total < sizeof(buf) - 1 && ReadFile(rd, buf + total, sizeof(buf) - 1 - total, &got, NULL) && got) total += got;
    buf[total] = 0;
    WaitForSingleObject(pi.hProcess, 10000);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    CloseHandle(rd);
    MultiByteToWideChar(CP_UTF8, 0, buf, -1, out, ARRAYSIZE(out));
    return wcsstr(out, L"--disable_direct_composition=1") != NULL;
}

static void place(const WCHAR *self, const WCHAR *temp, const WCHAR *folder, WCHAR *exe)
{
    WCHAR dir[MAX_PATH];
    swprintf(dir, MAX_PATH, L"%ls%ls", temp, folder);
    CreateDirectoryW(dir, NULL);
    swprintf(exe, MAX_PATH, L"%ls\\nw.exe", dir);
    CopyFileW(self, exe, FALSE);
}

int wmain(int argc, WCHAR **argv)
{
    WCHAR self[MAX_PATH], temp[MAX_PATH], game[MAX_PATH], plain[MAX_PATH];

    if (argc > 1 && !wcscmp(argv[1], L"child"))
    {
        printf("%ls\n", GetCommandLineW());
        return 0;
    }
    GetModuleFileNameW(NULL, self, MAX_PATH);
    GetTempPathW(MAX_PATH, temp);
    place(self, temp, L"8Bit Fiesta Steam", game);
    place(self, temp, L"finewine-plain", plain);
    printf("cmdline-additions: named=%d cmdline=%d other=%d\n", run(game, TRUE), run(game, FALSE), run(plain, FALSE));
    return 0;
}
