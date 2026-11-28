/*
 * The dialog answerer (runtime-extras/dialog-answerer) answers a game's start-up questions:
 * "No" to "Run In Safe Mode?" and "Set Optimal Settings?", "Yes" to "Minimum System
 * Requirements Warning", and leaves every other message box alone.
 *
 * Run it as dialog-answerer-test.exe while the answerer watches that name. Each box gets a
 * watchdog that presses the other button after a while, so a box the answerer missed ends
 * with the wrong answer instead of waiting forever. The last box must be left alone: it has
 * Yes, No and Cancel, and its watchdog presses "Cancel" after three seconds, so either
 * answer from the answerer shows.
 *
 * Prints "dialog-answerer: ok" when every box got the expected answer.
 */

#include <windows.h>
#include <stdio.h>

struct watchdog
{
    const WCHAR *title;
    DWORD delay;
    int button;
    HANDLE answered;
};

static DWORD WINAPI press_later(void *arg)
{
    struct watchdog *w = arg;
    HWND box;

    if (WaitForSingleObject(w->answered, w->delay) == WAIT_OBJECT_0) return 0;
    if ((box = FindWindowW(L"#32770", w->title)))
        SendMessageW(box, WM_COMMAND, MAKEWPARAM(w->button, BN_CLICKED), (LPARAM)GetDlgItem(box, w->button));
    return 0;
}

static const char *name(int button)
{
    return button == IDYES ? "Yes" : button == IDNO ? "No" : button == IDCANCEL ? "Cancel" : "something else";
}

static int ask(const WCHAR *title, const WCHAR *text, int expected, DWORD watchdog_delay)
{
    struct watchdog w = { title, watchdog_delay, expected == IDYES ? IDNO : IDYES, CreateEventW(NULL, TRUE, FALSE, NULL) };
    UINT style = MB_YESNO | MB_ICONQUESTION;
    HANDLE thread;
    int got;

    /* the box that must be left alone gets "Cancel" from its watchdog, which is what it expects */
    if (expected == IDCANCEL) style = MB_YESNOCANCEL | MB_ICONQUESTION, w.button = IDCANCEL;
    thread = CreateThread(NULL, 0, press_later, &w, 0, NULL);
    got = MessageBoxW(NULL, text, title, style);
    SetEvent(w.answered);
    WaitForSingleObject(thread, INFINITE);
    CloseHandle(thread);
    CloseHandle(w.answered);
    if (got != expected)
    {
        printf("dialog-answerer: \"%ls\" was answered %s, expected %s\n", title, name(got), name(expected));
        return 0;
    }
    return 1;
}

int main(void)
{
    int ok = 1;

    ok &= ask(L"Run In Safe Mode?", L"The game did not quit properly. Run in safe mode?", IDNO, 20000);
    ok &= ask(L"Set Optimal Settings?", L"Set the recommended settings for your hardware?", IDNO, 20000);
    ok &= ask(L"Minimum System Requirements Warning",
              L"At least 2 GB of video memory are required. Run anyway?", IDYES, 20000);
    ok &= ask(L"Save changes?", L"Save your changes before quitting?", IDCANCEL, 3000);
    if (ok) printf("dialog-answerer: ok\n");
    fflush(stdout);
    return ok ? 0 : 1;
}
