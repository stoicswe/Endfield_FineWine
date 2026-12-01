/*
 * FineWine's stand-in for Paradox's "dowser" (Launcher\dowser.exe in Paradox games such as
 * Cities: Skylines II). It does dowser's job, so the real Paradox Launcher starts as on Windows.
 *
 * Why: dowser.exe is an x64 Go 1.13 program linked at 0x400000 with its relocations stripped.
 * It can only run at that address, and a macOS ARM64 process can never map memory below 4 GB,
 * so Wine fails to create it (STATUS_CONFLICTING_ADDRESSES) and nothing appears. The Paradox
 * Launcher itself (its WiX installer, bootstrapper-v2.exe, the Electron app) loads anywhere.
 *
 * What dowser does, as watched under an x86_64 Wine that has low memory (2026-12-01,
 * dowser 2024.2, installer 2024.15):
 *   1. The game folder it passes on is its own folder (not the working folder).
 *   2. It reads %LOCALAPPDATA%\Paradox Interactive\launcherpath (the launcher's folder, one
 *      line). If the file is missing, or the newest launcher-v2.<version> folder there is
 *      older than the launcher-installer-windows_<version>.exe beside dowser, it runs that
 *      installer with "/passive" and waits for it. The installer writes launcherpath.
 *   3. It starts <launcher folder>\bootstrapper-v2.exe --pdxlGameDir <dir> --gameDir <dir>
 *      followed by its own arguments (a --gameDir of its own is dropped), and ends without
 *      waiting. The bootstrapper picks the newest launcher-v2.* and starts Paradox Launcher.exe.
 * dowser also sends telemetry and asks about custom install folders; this does neither.
 *
 * bootstrapper-v2.exe is the same kind of Go program, and the launcher starts it itself to
 * restart after updating, so this does its job too: start the newest installed
 * launcher-v2.<version>\Paradox Launcher.exe with --pdxlLauncherInvokedTimestamp <ms> and the
 * bootstrapper's own arguments.
 *
 * Usage: finewine-paradox-dowser.exe <path of dowser.exe or bootstrapper-v2.exe> [its arguments...]
 * or started by the runtime in place of either, with that program's own command line.
 * Writes what it does to standard output (FineWine's game log). Written for FineWine.
 */

#include <windows.h>
#include <stdio.h>
#include <wchar.h>

#define MAX_VER 4

typedef struct { int n; long part[MAX_VER]; } version;

static void say(const WCHAR *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fputws(L"paradox-dowser: ", stdout);
    vfwprintf(stdout, fmt, ap);
    fputwc(L'\n', stdout);
    fflush(stdout);
    va_end(ap);
}

static void fail(const WCHAR *what, const WCHAR *detail)
{
    WCHAR text[2048];
    _snwprintf(text, ARRAYSIZE(text), L"%ls\n\n%ls", what, detail ? detail : L"");
    text[ARRAYSIZE(text) - 1] = 0;
    say(L"%ls %ls", what, detail ? detail : L"");
    MessageBoxW(NULL, text, L"Paradox Launcher", MB_OK | MB_ICONERROR);
}

/* "2024.15", "2026.15-beta" → {2024, 15}; false when it does not start with a digit. */
static BOOL parse_version(const WCHAR *s, version *v)
{
    v->n = 0;
    while (v->n < MAX_VER && *s >= L'0' && *s <= L'9') {
        long value = 0;
        while (*s >= L'0' && *s <= L'9') value = value * 10 + (*s++ - L'0');
        v->part[v->n++] = value;
        if (*s != L'.') break;
        s++;
    }
    return v->n > 0;
}

static int compare_versions(const version *a, const version *b)
{
    for (int i = 0; i < MAX_VER; i++) {
        long x = i < a->n ? a->part[i] : 0, y = i < b->n ? b->part[i] : 0;
        if (x != y) return x < y ? -1 : 1;
    }
    return 0;
}

static BOOL is_file(const WCHAR *path)
{
    DWORD attrs = GetFileAttributesW(path);
    return attrs != INVALID_FILE_ATTRIBUTES && !(attrs & FILE_ATTRIBUTE_DIRECTORY);
}

static void strip_trailing_slashes(WCHAR *path)
{
    size_t len = wcslen(path);
    while (len > 3 && (path[len - 1] == L'\\' || path[len - 1] == L'/')) path[--len] = 0;
}

/* The newest launcher-installer-windows_<version>.exe in dir. */
static BOOL find_installer(const WCHAR *dir, WCHAR *path, size_t size, version *ver)
{
    static const WCHAR prefix[] = L"launcher-installer-windows_";
    WCHAR pattern[MAX_PATH * 2];
    WIN32_FIND_DATAW fd;
    BOOL found = FALSE;
    _snwprintf(pattern, ARRAYSIZE(pattern), L"%ls\\%ls*.exe", dir, prefix);
    pattern[ARRAYSIZE(pattern) - 1] = 0;
    HANDLE h = FindFirstFileW(pattern, &fd);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    do {
        version v;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
        if (!parse_version(fd.cFileName + wcslen(prefix), &v)) continue;
        if (found && compare_versions(&v, ver) <= 0) continue;
        *ver = v;
        _snwprintf(path, size, L"%ls\\%ls", dir, fd.cFileName);
        path[size - 1] = 0;
        found = TRUE;
    } while (FindNextFileW(h, &fd));
    FindClose(h);
    return found;
}

/* The launcher folder named in %LOCALAPPDATA%\Paradox Interactive\launcherpath. */
static BOOL read_launcher_path(WCHAR *out, size_t size)
{
    WCHAR local[MAX_PATH], file[MAX_PATH * 2];
    char bytes[4096];
    DWORD got = 0;
    if (!GetEnvironmentVariableW(L"LOCALAPPDATA", local, ARRAYSIZE(local))) return FALSE;
    _snwprintf(file, ARRAYSIZE(file), L"%ls\\Paradox Interactive\\launcherpath", local);
    file[ARRAYSIZE(file) - 1] = 0;
    HANDLE h = CreateFileW(file, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    BOOL ok = ReadFile(h, bytes, sizeof(bytes) - 2, &got, NULL);
    CloseHandle(h);
    if (!ok || !got) return FALSE;
    bytes[got] = bytes[got + 1] = 0;
    if (got >= 2 && (unsigned char)bytes[0] == 0xFF && (unsigned char)bytes[1] == 0xFE) {
        lstrcpynW(out, (const WCHAR *)(bytes + 2), (int)size);
    } else {
        const char *text = bytes;
        if (got >= 3 && !memcmp(text, "\xEF\xBB\xBF", 3)) text += 3;
        if (!MultiByteToWideChar(CP_UTF8, 0, text, -1, out, (int)size)) return FALSE;
    }
    /* One line: drop what follows it and the blanks around it. */
    WCHAR *end = wcspbrk(out, L"\r\n");
    if (end) *end = 0;
    size_t len = wcslen(out);
    while (len && (out[len - 1] == L' ' || out[len - 1] == L'\t')) out[--len] = 0;
    WCHAR *start = out;
    while (*start == L' ' || *start == L'\t') start++;
    memmove(out, start, (wcslen(start) + 1) * sizeof(WCHAR));
    strip_trailing_slashes(out);
    return out[0] != 0;
}

/* The newest launcher-v2.<version> folder in the launcher folder. */
static BOOL newest_installed(const WCHAR *launcher_dir, version *ver)
{
    static const WCHAR prefix[] = L"launcher-v2.";
    WCHAR pattern[MAX_PATH * 2];
    WIN32_FIND_DATAW fd;
    BOOL found = FALSE;
    _snwprintf(pattern, ARRAYSIZE(pattern), L"%ls\\%ls*", launcher_dir, prefix);
    pattern[ARRAYSIZE(pattern) - 1] = 0;
    HANDLE h = FindFirstFileW(pattern, &fd);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    do {
        version v;
        if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (!parse_version(fd.cFileName + wcslen(prefix), &v)) continue;
        if (found && compare_versions(&v, ver) <= 0) continue;
        *ver = v;
        found = TRUE;
    } while (FindNextFileW(h, &fd));
    FindClose(h);
    return found;
}

/* Appends one argument to a command line, quoted the way CommandLineToArgvW reads it back. */
static void append_arg(WCHAR *cmd, size_t size, const WCHAR *arg)
{
    size_t len = wcslen(cmd);
    BOOL quote = !*arg || wcspbrk(arg, L" \t\"") != NULL;
#define PUT(c) do { if (len + 1 < size) cmd[len++] = (c); } while (0)
    if (len) PUT(L' ');
    if (quote) PUT(L'"');
    for (const WCHAR *p = arg; ; p++) {
        size_t slashes = 0;
        while (*p == L'\\') { p++; slashes++; }
        if (!*p) {
            /* Backslashes before the closing quote are doubled. */
            for (size_t i = 0; i < (quote ? slashes * 2 : slashes); i++) PUT(L'\\');
            break;
        }
        if (*p == L'"') {
            for (size_t i = 0; i < slashes * 2 + 1; i++) PUT(L'\\');
        } else {
            for (size_t i = 0; i < slashes; i++) PUT(L'\\');
        }
        PUT(*p);
    }
    if (quote) PUT(L'"');
    cmd[len] = 0;
#undef PUT
}

static BOOL is_game_dir_flag(const WCHAR *arg, BOOL *takes_value)
{
    static const WCHAR *flags[] = { L"--gameDir", L"--pdxlGameDir" };
    for (int i = 0; i < 2; i++) {
        size_t n = wcslen(flags[i]);
        if (!wcscmp(arg, flags[i])) { *takes_value = TRUE; return TRUE; }
        if (!wcsncmp(arg, flags[i], n) && arg[n] == L'=') { *takes_value = FALSE; return TRUE; }
    }
    return FALSE;
}

static BOOL run_installer(const WCHAR *installer, const WCHAR *dir)
{
    WCHAR cmd[MAX_PATH * 3] = L"";
    STARTUPINFOW si = { .cb = sizeof(si) };
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    append_arg(cmd, ARRAYSIZE(cmd), installer);
    append_arg(cmd, ARRAYSIZE(cmd), L"/passive");
    say(L"installing the Paradox Launcher: %ls", cmd);
    if (!CreateProcessW(installer, cmd, NULL, NULL, FALSE, 0, NULL, dir, &si, &pi)) {
        WCHAR detail[64];
        _snwprintf(detail, ARRAYSIZE(detail), L"error %lu", GetLastError());
        fail(L"The Paradox Launcher installer could not be started.", detail);
        return FALSE;
    }
    WaitForSingleObject(pi.hProcess, INFINITE);
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    say(L"installer ended with %lu", code);
    /* 3010 and 1641: installed, a restart is wanted. */
    return code == 0 || code == 3010 || code == 1641;
}

static const WCHAR *base_name(const WCHAR *path)
{
    const WCHAR *a = wcsrchr(path, L'\\'), *b = wcsrchr(path, L'/');
    const WCHAR *p = a > b ? a : b;
    return p ? p + 1 : path;
}

static void parent_dir(const WCHAR *path, WCHAR *dir, size_t size)
{
    if (!GetFullPathNameW(path, (DWORD)size, dir, NULL)) lstrcpynW(dir, path, (int)size);
    WCHAR *slash = wcsrchr(dir, L'\\');
    if (slash) *slash = 0;
    strip_trailing_slashes(dir);
}

/* The newest launcher-v2.<version> folder in the launcher folder that holds Paradox Launcher.exe. */
static BOOL newest_launcher(const WCHAR *launcher_dir, WCHAR *exe, size_t size)
{
    static const WCHAR prefix[] = L"launcher-v2.";
    WCHAR pattern[MAX_PATH * 2], candidate[MAX_PATH * 2];
    WIN32_FIND_DATAW fd;
    version best = {0};
    BOOL found = FALSE;
    _snwprintf(pattern, ARRAYSIZE(pattern), L"%ls\\%ls*", launcher_dir, prefix);
    pattern[ARRAYSIZE(pattern) - 1] = 0;
    HANDLE h = FindFirstFileW(pattern, &fd);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    do {
        version v;
        if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        if (!parse_version(fd.cFileName + wcslen(prefix), &v)) continue;
        _snwprintf(candidate, ARRAYSIZE(candidate), L"%ls\\%ls\\Paradox Launcher.exe", launcher_dir, fd.cFileName);
        candidate[ARRAYSIZE(candidate) - 1] = 0;
        if (!is_file(candidate)) continue;
        if (found && compare_versions(&v, &best) <= 0) continue;
        best = v;
        lstrcpynW(exe, candidate, (int)size);
        found = TRUE;
    } while (FindNextFileW(h, &fd));
    FindClose(h);
    return found;
}

/* The launcher is Electron. Drawing in software, Chromium still sets up Vulkan through the
 * vulkan-1.dll it ships, meant to reach SwiftShader (vk_swiftshader.dll beside it). Wine loads
 * its own vulkan-1.dll in its place, so Chromium reaches the Mac's driver instead, which faults
 * in vkCreateBuffer; the launcher then waits forever behind a hidden 500x500 window. Its own
 * loader is used for this program only (Wine's per-program DllOverrides), so the game and
 * everything else keep Wine's. */
static void use_launchers_own_vulkan_loader(void)
{
    static const WCHAR key[] = L"Software\\Wine\\AppDefaults\\Paradox Launcher.exe\\DllOverrides";
    static const WCHAR value[] = L"native,builtin";
    LSTATUS status = RegSetKeyValueW(HKEY_CURRENT_USER, key, L"vulkan-1", REG_SZ, value, sizeof(value));
    if (status) say(L"could not set the launcher's Vulkan loader (error %ld)", status);
}

/* bootstrapper-v2.exe's job: start the newest installed Paradox Launcher.exe with
 * --pdxlLauncherInvokedTimestamp <ms since 1970> followed by the bootstrapper's own arguments. */
static int bootstrap(const WCHAR *launcher_dir, WCHAR **args, int count)
{
    static WCHAR cmd[32768];
    WCHAR exe[MAX_PATH * 2], work[MAX_PATH * 2], stamp[32];
    FILETIME ft;
    ULARGE_INTEGER now;

    use_launchers_own_vulkan_loader();
    if (!newest_launcher(launcher_dir, exe, ARRAYSIZE(exe))) {
        fail(L"No installed Paradox Launcher (launcher-v2.*\\Paradox Launcher.exe) was found.", launcher_dir);
        return 1;
    }
    GetSystemTimeAsFileTime(&ft);
    now.LowPart = ft.dwLowDateTime;
    now.HighPart = ft.dwHighDateTime;
    _snwprintf(stamp, ARRAYSIZE(stamp), L"%llu", (now.QuadPart - 116444736000000000ULL) / 10000);
    cmd[0] = 0;
    append_arg(cmd, ARRAYSIZE(cmd), exe);
    append_arg(cmd, ARRAYSIZE(cmd), L"--pdxlLauncherInvokedTimestamp");
    append_arg(cmd, ARRAYSIZE(cmd), stamp);
    for (int i = 0; i < count; i++) append_arg(cmd, ARRAYSIZE(cmd), args[i]);
    parent_dir(exe, work, ARRAYSIZE(work));
    say(L"starting %ls", cmd);
    STARTUPINFOW si = { .cb = sizeof(si) };
    PROCESS_INFORMATION pi;
    if (!CreateProcessW(exe, cmd, NULL, NULL, FALSE, 0, NULL, work, &si, &pi)) {
        WCHAR detail[MAX_PATH * 2 + 32];
        _snwprintf(detail, ARRAYSIZE(detail), L"%ls (error %lu)", exe, GetLastError());
        detail[ARRAYSIZE(detail) - 1] = 0;
        fail(L"The Paradox Launcher could not be started.", detail);
        return 1;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 0;
}

/* dowser's job; see the top of this file. */
static int dowse(const WCHAR *dowser, WCHAR **args, int count)
{
    WCHAR dir[MAX_PATH], installer[MAX_PATH * 2], launcher_dir[MAX_PATH], bootstrapper[MAX_PATH * 2] = L"";
    WCHAR *forward[64];
    int forwarded = 0;
    version installer_ver = {0}, installed_ver = {0};

    /* The game folder dowser passes on is its own folder. */
    parent_dir(dowser, dir, ARRAYSIZE(dir));
    say(L"game folder %ls", dir);

    BOOL have_installer = find_installer(dir, installer, ARRAYSIZE(installer), &installer_ver);
    BOOL have_path = read_launcher_path(launcher_dir, ARRAYSIZE(launcher_dir));
    BOOL have_installed = have_path && newest_installed(launcher_dir, &installed_ver);
    if (have_path) {
        _snwprintf(bootstrapper, ARRAYSIZE(bootstrapper), L"%ls\\bootstrapper-v2.exe", launcher_dir);
        bootstrapper[ARRAYSIZE(bootstrapper) - 1] = 0;
    }
    BOOL need_install = !have_path || !have_installed || !is_file(bootstrapper)
        || (have_installer && compare_versions(&installed_ver, &installer_ver) < 0);
    if (have_path) say(L"launcher folder %ls (%ls)", launcher_dir, have_installed ? L"installed" : L"no launcher in it");
    else say(L"no launcherpath: the Paradox Launcher is not installed");

    if (need_install) {
        if (!have_installer) {
            fail(L"The Paradox Launcher is not installed, and its installer (launcher-installer-windows_*.exe) is not in the game's Launcher folder.", dir);
            return 1;
        }
        if (!run_installer(installer, dir)) {
            fail(L"The Paradox Launcher could not be installed.", installer);
            return 1;
        }
        if (!read_launcher_path(launcher_dir, ARRAYSIZE(launcher_dir))) {
            fail(L"The Paradox Launcher installer did not say where it installed the launcher (launcherpath).", NULL);
            return 1;
        }
    }

    /* What dowser passes to bootstrapper-v2.exe, which passes it on to the launcher: the game
     * folder twice, then dowser's own arguments without a --gameDir of their own. The
     * bootstrapper (also fixed below 4 GB) is not started: its job is done here. */
    forward[forwarded++] = L"--pdxlGameDir";
    forward[forwarded++] = dir;
    forward[forwarded++] = L"--gameDir";
    forward[forwarded++] = dir;
    for (int i = 0; i < count && forwarded < (int)ARRAYSIZE(forward); i++) {
        BOOL takes_value;
        if (is_game_dir_flag(args[i], &takes_value)) {
            if (takes_value) i++;
            continue;
        }
        forward[forwarded++] = args[i];
    }
    return bootstrap(launcher_dir, forward, forwarded);
}

int wmain(int argc, WCHAR **argv)
{
    /* Started by FineWine as itself, the program it stands in for comes first; started by the
     * runtime in place of that program (runtime patch: a Paradox program that only loads below
     * 4 GB), the command line is that program's own, so argv[0] is it. */
    int first = 1;
    const WCHAR *original = argv[0];
    if (!_wcsicmp(base_name(argv[0]), L"finewine-paradox-dowser.exe")) {
        if (argc < 2) {
            fail(L"FineWine's Paradox Launcher stand-in was started without the program it stands in for.", NULL);
            return 2;
        }
        original = argv[1];
        first = 2;
    }
    if (!_wcsicmp(base_name(original), L"bootstrapper-v2.exe")) {
        WCHAR launcher_dir[MAX_PATH];
        parent_dir(original, launcher_dir, ARRAYSIZE(launcher_dir));
        say(L"in place of %ls", original);
        return bootstrap(launcher_dir, argv + first, argc - first);
    }
    say(L"in place of %ls", original);
    return dowse(original, argv + first, argc - first);
}
