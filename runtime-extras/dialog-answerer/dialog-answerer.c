/*
 * FineWine's dialog answerer: answers a game's start-up questions in Windows message boxes.
 *
 * Call of Duty games ask, before they read their settings:
 *   - "Set Optimal Settings?" or "Recommended Settings Updated": their hardware check finds
 *     Wine's graphics adapter new. "Yes" puts the game's guesses over the player's settings.
 *   - "Run In Safe Mode?": the game did not quit properly last time (it was stopped, or it
 *     crashed). "Yes" lowers every video setting.
 *   - "Minimum System Requirements Warning" (Black Ops 4): asked when the graphics memory
 *     reads too low. "Yes" plays.
 * Each box waits for a click. This answers "No" to the first two and "Yes" to the third, as
 * soon as they appear, and only in the programs named on the command line. It presses the
 * box's own button (WM_COMMAND to the box, as a click does) inside Wine: nothing on the Mac is
 * clicked. It does nothing else.
 *
 * Usage: finewine-dialog-answerer.exe [--wait <s>] [--grace <s>] <program.exe> [...]
 *   --wait   how long to wait for one of the programs to appear (default 300 s)
 *   --grace  how long one of them may be gone before this ends (default 10 s): a game that
 *            starts itself again through its launcher is still watched
 * It ends by itself once the programs have gone. Every answer is written to standard output.
 *
 * After Siliconium's dialog-guard.c and bnet-guard.c (MIT, Copyright (c) 2026 Siliconium
 * contributors; see LICENSE.txt), which found the questions, their titles in eight languages
 * and the answers. Written for FineWine.
 */

#include <windows.h>
#include <tlhelp32.h>
#include <shellapi.h>
#include <wchar.h>

#define MAX_NAMES 16
#define MAX_PIDS 64
#define MAX_ANSWERED 32
#define TICK_MS 200

static const WCHAR *names[MAX_NAMES];
static int name_count;
static DWORD pids[MAX_PIDS];
static int pid_count;
static HWND answered[MAX_ANSWERED];
static int answered_next;

/* Titles that ask to play anyway: "Yes". */
static const WCHAR *const play_keys[] = {
    L"minimum system requirements",
};

/* Titles of the safe-mode and optimal-settings questions, lower case: "No". */
static const WCHAR *const keep_keys[] = {
    L"optimal settings", L"recommended settings", L"safe mode",
    L"modo seguro", L"ajustes recomendados", L"configuraci",
    L"mode sans", L"recommand",
    L"abgesicherten", L"empfohlenen",
    L"consigliate", L"modalit",
    L"trybie awaryjnym", L"zalecanych", L"optymalne",
    L"modo de seguran", L"recomendadas",
};

static void write_out(const WCHAR *text)
{
    HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    char buffer[4096];
    DWORD written;
    int len;

    if (!out || out == INVALID_HANDLE_VALUE) return;
    len = WideCharToMultiByte(CP_UTF8, 0, text, -1, buffer, sizeof(buffer) - 1, NULL, NULL);
    if (len <= 1) return;
    WriteFile(out, buffer, len - 1, &written, NULL);
}

static int has_key(const WCHAR *lower, const WCHAR *const *keys, int count)
{
    for (int i = 0; i < count; i++)
        if (wcsstr(lower, keys[i])) return 1;
    return 0;
}

/* The programs' processes right now. */
static void find_processes(void)
{
    PROCESSENTRY32W entry;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);

    ZeroMemory(&entry, sizeof(entry));
    entry.dwSize = sizeof(entry);

    pid_count = 0;
    if (snapshot == INVALID_HANDLE_VALUE) return;
    if (Process32FirstW(snapshot, &entry))
    {
        do
        {
            const WCHAR *base = wcsrchr(entry.szExeFile, '\\');
            base = base ? base + 1 : entry.szExeFile;
            for (int i = 0; i < name_count && pid_count < MAX_PIDS; i++)
                if (!lstrcmpiW(base, names[i])) { pids[pid_count++] = entry.th32ProcessID; break; }
        } while (Process32NextW(snapshot, &entry));
    }
    CloseHandle(snapshot);
}

static int is_watched(DWORD pid)
{
    for (int i = 0; i < pid_count; i++)
        if (pids[i] == pid) return 1;
    return 0;
}

/* A message box's text is its static control with the id 0xFFFF. */
static BOOL CALLBACK find_message(HWND child, LPARAM out)
{
    WCHAR cls[16];
    if (GetDlgCtrlID(child) == 0xFFFF && GetClassNameW(child, cls, ARRAYSIZE(cls)) && !lstrcmpiW(cls, L"Static"))
    {
        InternalGetWindowText(child, (WCHAR *)out, 512);
        return FALSE;
    }
    return TRUE;
}

static BOOL CALLBACK answer(HWND window, LPARAM unused)
{
    WCHAR cls[16], title[256], lower[256], message[512] = L"", line[1024];
    DWORD pid = 0, ignored;
    HWND button;
    int id;

    (void)unused;
    if (!IsWindowVisible(window)) return TRUE;
    if (!GetClassNameW(window, cls, ARRAYSIZE(cls)) || lstrcmpW(cls, L"#32770")) return TRUE;   /* a dialog box */
    GetWindowThreadProcessId(window, &pid);
    if (!is_watched(pid)) return TRUE;
    for (int i = 0; i < MAX_ANSWERED; i++)
        if (answered[i] == window) return TRUE;
    /* Read without sending the box a message: a program that is busy cannot hold this up. */
    if (!InternalGetWindowText(window, title, ARRAYSIZE(title))) return TRUE;
    lstrcpynW(lower, title, ARRAYSIZE(lower));
    CharLowerBuffW(lower, lstrlenW(lower));

    if (has_key(lower, play_keys, ARRAYSIZE(play_keys))) id = IDYES;
    else if (has_key(lower, keep_keys, ARRAYSIZE(keep_keys))) id = IDNO;
    else return TRUE;
    if (!(button = GetDlgItem(window, id))) return TRUE;

    /* The text is read before the box goes away with the answer. */
    EnumChildWindows(window, find_message, (LPARAM)message);
    for (WCHAR *c = message; *c; c++) if (*c == '\r' || *c == '\n') *c = ' ';
    /* A game that is busy starting may not take the answer in time: the box is then tried
     * again on a later round, and only counted as answered once the answer went through. */
    if (!SendMessageTimeoutW(window, WM_COMMAND, MAKEWPARAM(id, BN_CLICKED), (LPARAM)button,
                             SMTO_ABORTIFHUNG, 2000, (DWORD_PTR *)&ignored)) return TRUE;
    answered[answered_next] = window;
    answered_next = (answered_next + 1) % MAX_ANSWERED;
    wsprintfW(line, L"dialog-answerer: answered %s to \"%s\": %s\n", id == IDYES ? L"Yes" : L"No", title, message);
    write_out(line);
    return TRUE;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, WCHAR *command_line, int show)
{
    int argc, wait = 300, grace = 10;
    WCHAR **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    ULONGLONG start, last_seen = 0;
    int seen = 0, tick = 0;

    (void)instance; (void)previous; (void)command_line; (void)show;
    if (!argv) return 2;
    for (int i = 1; i < argc; i++)
    {
        if (!lstrcmpW(argv[i], L"--wait") && i + 1 < argc) wait = _wtoi(argv[++i]);
        else if (!lstrcmpW(argv[i], L"--grace") && i + 1 < argc) grace = _wtoi(argv[++i]);
        else if (name_count < MAX_NAMES) names[name_count++] = argv[i];
    }
    if (!name_count) return 2;
    if (wait < 1) wait = 1;
    if (grace < 1) grace = 1;

    start = GetTickCount64();
    for (;; tick++)
    {
        ULONGLONG now = GetTickCount64();
        if (tick % (1000 / TICK_MS) == 0)
        {
            find_processes();
            if (pid_count) { seen = 1; last_seen = now; }
            else if (!seen && now - start >= (ULONGLONG)wait * 1000) break;
            else if (seen && now - last_seen >= (ULONGLONG)grace * 1000) break;
        }
        if (pid_count) EnumWindows(answer, 0);
        Sleep(TICK_MS);
    }
    return 0;
}
