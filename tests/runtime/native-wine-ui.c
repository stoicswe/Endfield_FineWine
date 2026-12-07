/* Wine's own dialogs as Mac panels and alerts, and the Mac system font for Wine's own UI only
 * (runtime patches 0130-0138, docs/project-information/55-native-mac-ui-by-default.md).
 *
 * Nothing is clicked: FINEWINE_ALERT_ANSWER says which button of a Mac alert answers (the
 * default one is 0), so no alert stays on screen. A progress panel shows for a moment.
 *
 *   native-wine-ui.exe progress        IProgressDialog: prints "panel" when its Win32 window
 *                                      stays hidden (the Mac panel shows instead), "dialog" when
 *                                      the classic window is shown (FINEWINE_NATIVE_PROGRESS=0)
 *   native-wine-ui.exe confirm         SHFileOperation FO_DELETE of a new file, with the
 *                                      confirmation asked; prints "deleted" or "kept"
 *   native-wine-ui.exe about           ShellAboutW; prints "about returned"
 *   native-wine-ui.exe ownfont         this program's own DS_SETFONT "MS Shell Dlg" 8 pt dialog:
 *                                      prints its font's face and height, the face a DC selects,
 *                                      and MapDialogRect of 100x100 units; must be the same with
 *                                      and without FINEWINE_MAC_FONT=0
 *   native-wine-ui.exe winefont        shell32's own SHELL_YESTOALL_MSGBOX dialog template: prints
 *                                      its font's face ("System Font" with the Mac font on)
 *
 * Build: <llvm-mingw>/bin/x86_64-w64-mingw32-clang -O1 -municode -o native-wine-ui.exe \
 *            native-wine-ui.c -lole32 -luuid -lshell32 -lgdi32 -luser32
 */
#ifndef UNICODE
#define UNICODE
#endif
#define COBJMACROS
#include <windows.h>
#include <shlobj.h>
#include <shellapi.h>
#include <stdio.h>
#include <string.h>

/* llvm-mingw's shlobj.h declares IProgressDialog for C++ only (its C vtable lacks IUnknown's
 * methods), so it is declared here as Windows lays it out. */
typedef struct progress_dialog progress_dialog;
struct progress_dialog_vtbl
{
    HRESULT (WINAPI *QueryInterface)(progress_dialog *, REFIID, void **);
    ULONG (WINAPI *AddRef)(progress_dialog *);
    ULONG (WINAPI *Release)(progress_dialog *);
    HRESULT (WINAPI *StartProgressDialog)(progress_dialog *, HWND, IUnknown *, DWORD, void *);
    HRESULT (WINAPI *StopProgressDialog)(progress_dialog *);
    HRESULT (WINAPI *SetTitle)(progress_dialog *, const WCHAR *);
    HRESULT (WINAPI *SetAnimation)(progress_dialog *, HINSTANCE, UINT);
    BOOL (WINAPI *HasUserCancelled)(progress_dialog *);
    HRESULT (WINAPI *SetProgress)(progress_dialog *, DWORD, DWORD);
    HRESULT (WINAPI *SetProgress64)(progress_dialog *, ULONGLONG, ULONGLONG);
    HRESULT (WINAPI *SetLine)(progress_dialog *, DWORD, const WCHAR *, BOOL, void *);
};
struct progress_dialog { const struct progress_dialog_vtbl *lpVtbl; };
static const CLSID clsid_progress_dialog = { 0xf8383852, 0xfcd3, 0x11d1, { 0xa6, 0xb9, 0x00, 0x60, 0x97, 0xdf, 0x5b, 0xd4 } };
static const IID iid_progress_dialog = { 0xebbc7c04, 0x315e, 0x11d2, { 0xb6, 0x2f, 0x00, 0x60, 0x97, 0xdf, 0x5b, 0xd4 } };

static INT_PTR CALLBACK quiet_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    return msg == WM_INITDIALOG;
}

static void print_dialog_font(HWND dlg, BOOL details)
{
    HFONT font = (HFONT)SendMessageW(dlg, WM_GETFONT, 0, 0);
    LOGFONTW lf = { 0 };
    WCHAR face[LF_FACESIZE] = L"";
    RECT r = { 0, 0, 100, 100 };
    HDC dc;

    if (!font || !GetObjectW(font, sizeof(lf), &lf)) { printf("no font\n"); return; }
    if (!details) { printf("face %ls\n", lf.lfFaceName); return; }
    dc = GetDC(dlg);
    SelectObject(dc, font);
    GetTextFaceW(dc, LF_FACESIZE, face);
    ReleaseDC(dlg, dc);
    MapDialogRect(dlg, &r);
    printf("face %ls height %ld selected %ls units %ldx%ld\n", lf.lfFaceName, lf.lfHeight, face, r.right, r.bottom);
}

/* A dialog template of this program's own, as a program's resource compiler writes it. */
static HWND own_dialog(void)
{
    static WORD buffer[256];
    WORD *p = buffer;
    DLGTEMPLATE *t = (DLGTEMPLATE *)p;
    const WCHAR *face = L"MS Shell Dlg";

    t->style = DS_SETFONT | DS_MODALFRAME | WS_POPUP | WS_CAPTION;
    t->cdit = 0;
    t->cx = 200; t->cy = 100;
    p = (WORD *)(t + 1);
    *p++ = 0;   /* menu */
    *p++ = 0;   /* class */
    *p++ = 0;   /* title */
    *p++ = 8;   /* point size */
    while ((*p++ = *face++));
    return CreateDialogIndirectParamW(GetModuleHandleW(NULL), t, NULL, quiet_proc, 0);
}

int wmain(int argc, WCHAR **argv)
{
    const WCHAR *mode = argc > 1 ? argv[1] : L"";

    if (!wcscmp(mode, L"progress"))
    {
        progress_dialog *pd;
        IOleWindow *ow;
        HWND hwnd = NULL;
        MSG msg;
        int i;

        CoInitialize(NULL);
        if (FAILED(CoCreateInstance(&clsid_progress_dialog, NULL, CLSCTX_INPROC_SERVER, &iid_progress_dialog, (void **)&pd)))
        { printf("no progress dialog\n"); return 1; }
        pd->lpVtbl->SetTitle(pd, L"native-wine-ui");
        pd->lpVtbl->SetLine(pd, 1, L"Copying test files", FALSE, NULL);
        pd->lpVtbl->StartProgressDialog(pd, NULL, NULL, PROGDLG_NOMINIMIZE, NULL);
        for (i = 0; i <= 10; i++)
        {
            pd->lpVtbl->SetProgress(pd, i, 10);
            while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
            Sleep(50);
        }
        if (SUCCEEDED(pd->lpVtbl->QueryInterface(pd, &IID_IOleWindow, (void **)&ow)))
        {
            ow->lpVtbl->GetWindow(ow, &hwnd);
            ow->lpVtbl->Release(ow);
        }
        printf("%s\n", !hwnd ? "no window" : IsWindowVisible(hwnd) ? "dialog" : "panel");
        pd->lpVtbl->StopProgressDialog(pd);
        pd->lpVtbl->Release(pd);
        return 0;
    }
    if (!wcscmp(mode, L"confirm"))
    {
        WCHAR dir[MAX_PATH], path[MAX_PATH + 1] = { 0 };
        SHFILEOPSTRUCTW op = { 0 };
        HANDLE file;

        GetTempPathW(MAX_PATH, dir);
        swprintf(path, MAX_PATH, L"%lsnative-wine-ui-confirm.txt", dir);
        file = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
        CloseHandle(file);
        op.wFunc = FO_DELETE;
        op.pFrom = path;    /* double-terminated: path[] is zeroed past the name */
        op.fFlags = FOF_SILENT;
        SHFileOperationW(&op);
        printf("%s\n", GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES ? "deleted" : "kept");
        DeleteFileW(path);
        return 0;
    }
    if (!wcscmp(mode, L"about"))
    {
        ShellAboutW(NULL, L"native-wine-ui#native-wine-ui", L"A test of the Mac About alert.", NULL);
        printf("about returned\n");
        return 0;
    }
    if (!wcscmp(mode, L"ownfont"))
    {
        HWND dlg = own_dialog();
        if (!dlg) { printf("no dialog\n"); return 1; }
        print_dialog_font(dlg, TRUE);
        DestroyWindow(dlg);
        return 0;
    }
    if (!wcscmp(mode, L"winefont"))
    {
        HWND dlg = CreateDialogParamW(GetModuleHandleW(L"shell32.dll"), L"SHELL_YESTOALL_MSGBOX", NULL, quiet_proc, 0);
        if (!dlg) { printf("no dialog\n"); return 1; }
        print_dialog_font(dlg, FALSE);
        DestroyWindow(dlg);
        return 0;
    }
    printf("usage: native-wine-ui.exe progress|confirm|about|ownfont|winefont\n");
    return 2;
}
