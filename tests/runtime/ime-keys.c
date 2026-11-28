/* What a game's window receives for a key press when the keyboard layout is Chinese (an IME
 * layout), the way FineWine's Mac driver reports it whenever a Chinese input method such as
 * Pinyin is the selected input source.
 *
 * Usage: ime-keys.exe <layout> <mode>
 *   layout  a KLID, e.g. 00000409 (US English) or 00000804 (Chinese, Simplified)
 *   mode    plain      the default input context, the message loop calls TranslateMessage
 *           notranslate  the same without TranslateMessage (engines that read WM_KEYDOWN raw)
 *           closed     the input context is closed with ImmSetOpenStatus(FALSE), as games do
 *           detached   no input context: ImmAssociateContext(hwnd, NULL), as games do
 *
 * Sends W and A down and up with SendInput and prints what the window procedure got, one
 * token per message: D57 = WM_KEYDOWN 'W', U57 = WM_KEYUP 'W', DE5/UE5 = VK_PROCESSKEY,
 * C77 = WM_CHAR 'w'. Then "first-keydown=<hex>" for the first WM_KEYDOWN's wParam.
 *
 * Run without a display driver (Graphics=null), so the Mac's input sources are never touched:
 * the Chinese layout is then an IME layout with no host input method behind it, and since
 * runtime patch 0061 a key goes to the input method only when the host's input method takes
 * it, so every run must give the plain keys. Before, every key came first as VK_PROCESSKEY
 * and, without TranslateMessage, the keys were lost. */
#include <windows.h>
#include <imm.h>
#include <stdio.h>
#include <string.h>

static char log_buf[4096];

static void note(const char *fmt, unsigned v)
{
    size_t len = strlen(log_buf);
    if (len < sizeof(log_buf) - 16) snprintf(log_buf + len, sizeof(log_buf) - len, fmt, v);
}

static unsigned first_keydown = 0xffff;

static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg)
    {
    case WM_KEYDOWN: note("D%02X ", (unsigned)wp); if (first_keydown == 0xffff) first_keydown = (unsigned)wp; return 0;
    case WM_KEYUP: note("U%02X ", (unsigned)wp); return 0;
    case WM_CHAR: note("C%02X ", (unsigned)wp); return 0;
    case WM_IME_STARTCOMPOSITION: note("IS ", 0); break;
    case WM_IME_COMPOSITION: note("IC ", 0); break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static void press(WORD vk, BOOL up)
{
    INPUT in = { INPUT_KEYBOARD };
    in.ki.wVk = vk;
    in.ki.wScan = MapVirtualKeyW(vk, MAPVK_VK_TO_VSC);
    in.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
    SendInput(1, &in, sizeof(in));
}

int main(int argc, char **argv)
{
    const char *klid = argc > 1 ? argv[1] : "00000409", *mode = argc > 2 ? argv[2] : "plain";
    WCHAR klidW[16];
    WNDCLASSW cls = { 0 };
    HWND hwnd;
    HKL hkl;
    MSG msg;
    DWORD start;

    MultiByteToWideChar(CP_ACP, 0, klid, -1, klidW, 16);
    hkl = LoadKeyboardLayoutW(klidW, KLF_ACTIVATE);

    cls.lpfnWndProc = proc;
    cls.lpszClassName = L"imekeys";
    RegisterClassW(&cls);
    hwnd = CreateWindowW(L"imekeys", L"imekeys", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, 200, 100, NULL, NULL, NULL, NULL);
    SetForegroundWindow(hwnd);
    SetFocus(hwnd);

    if (!strcmp(mode, "closed")) { HIMC imc = ImmGetContext(hwnd); ImmSetOpenStatus(imc, FALSE); ImmReleaseContext(hwnd, imc); }
    if (!strcmp(mode, "detached")) ImmAssociateContext(hwnd, NULL);

    press('W', FALSE); press('W', TRUE); press('A', FALSE); press('A', TRUE);

    start = GetTickCount();
    while (GetTickCount() - start < 1500)
    {
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE))
        {
            if (strcmp(mode, "notranslate")) TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        Sleep(10);
    }
    printf("ime-keys: layout=%08lx mode=%s got: %s first-keydown=%x\n",
           (unsigned long)(ULONG_PTR)GetKeyboardLayout(0), mode, log_buf, first_keydown);
    return 0;
}
