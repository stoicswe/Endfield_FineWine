/* Wine's own windows drawn the way a Mac draws them (runtime patch 0103).
 *
 * Message boxes. With FINEWINE_ALERT_ANSWER set to the index of a button of the Mac alert,
 * no alert is shown and that button answers (the default button is the first, the others
 * follow in Windows' order). The test checks that MessageBox returns the right Windows id.
 *
 *   mac-look.exe msgbox <type> <expected id>   MessageBoxW with that type (decimal)
 *
 * Controls. A window with a push button, a default push button, check boxes, radio buttons,
 * a group box, a progress bar, a slider, an edit box, a combo box, an up-down control and a
 * scroll bar is shown for a moment and its pixels are written to a .bmp file to look at. With
 * "v6" the controls are comctl32 6's, through an activation context, so they are themed.
 * The test also checks that the default push button is drawn in the accent colour (a bluish
 * pixel in its middle), which only the Mac's drawing does.
 *
 *   mac-look.exe controls <out.bmp> [v6]
 *
 * By hand (with FINEWINE_LIVE_CONTROLS=1, runtime patch 0110, the controls are live AppKit ones):
 *
 *   mac-look.exe demo        the same controls, themed, in a window that stays open, with a
 *                            progress bar that fills over and over and a marquee bar; click,
 *                            tab and drag them. Closing the window ends it
 *
 * Prints "mac-look <mode>: ok", or what was wrong.
 *
 * Build: <llvm-mingw>/bin/x86_64-w64-mingw32-clang -O1 -municode -o mac-look.exe mac-look.c \
 *            -lcomctl32 -lgdi32 -luser32
 */
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <commctrl.h>
#include <stdio.h>
#include <stdlib.h>

static int msgbox( UINT type, int expected )
{
    int ret = MessageBoxW( NULL, L"The text of the message, which can be long enough to wrap.",
                           L"FineWine test", type );
    if (ret != expected)
    {
        printf( "mac-look msgbox: returned %d, expected %d\n", ret, expected );
        return 1;
    }
    printf( "mac-look msgbox: ok\n" );
    return 0;
}

static HANDLE activate_v6( ULONG_PTR *cookie )
{
    static const char manifest[] =
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        "<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">\n"
        "<dependency><dependentAssembly><assemblyIdentity type=\"win32\" name=\"Microsoft.Windows.Common-Controls\" "
        "version=\"6.0.0.0\" processorArchitecture=\"*\" publicKeyToken=\"6595b64144ccf1df\" language=\"*\"/>"
        "</dependentAssembly></dependency></assembly>\n";
    WCHAR dir[MAX_PATH], path[MAX_PATH];
    ACTCTXW ctx = { sizeof(ctx) };
    HANDLE file, act;
    DWORD written;

    GetTempPathW( MAX_PATH, dir );
    swprintf( path, MAX_PATH, L"%lsmac-look-v6.manifest", dir );
    file = CreateFileW( path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    if (file == INVALID_HANDLE_VALUE) return INVALID_HANDLE_VALUE;
    WriteFile( file, manifest, sizeof(manifest) - 1, &written, NULL );
    CloseHandle( file );
    ctx.lpSource = path;
    act = CreateActCtxW( &ctx );
    if (act != INVALID_HANDLE_VALUE) ActivateActCtx( act, cookie );
    return act;
}

static void save_bmp( const WCHAR *name, HDC dc, HBITMAP bitmap, int width, int height )
{
    BITMAPINFO info = { { sizeof(info.bmiHeader), width, height, 1, 32, BI_RGB } };
    BITMAPFILEHEADER header = { 0x4d42 };
    DWORD size = width * height * 4, written;
    void *bits = malloc( size );
    HANDLE file;

    GetDIBits( dc, bitmap, 0, height, bits, &info, DIB_RGB_COLORS );
    header.bfOffBits = sizeof(header) + sizeof(info.bmiHeader);
    header.bfSize = header.bfOffBits + size;
    file = CreateFileW( name, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    WriteFile( file, &header, sizeof(header), &written, NULL );
    WriteFile( file, &info.bmiHeader, sizeof(info.bmiHeader), &written, NULL );
    WriteFile( file, bits, size, &written, NULL );
    CloseHandle( file );
    free( bits );
}

static void pump( DWORD ms )
{
    DWORD end = GetTickCount() + ms;
    MSG msg;
    while ((int)(end - GetTickCount()) > 0)
    {
        MsgWaitForMultipleObjects( 0, NULL, FALSE, 20, QS_ALLINPUT );
        while (PeekMessageW( &msg, NULL, 0, 0, PM_REMOVE ))
        {
            TranslateMessage( &msg );
            DispatchMessageW( &msg );
        }
    }
}

static int controls( const WCHAR *out, BOOL v6 )
{
    INITCOMMONCONTROLSEX icc = { sizeof(icc), ICC_PROGRESS_CLASS | ICC_BAR_CLASSES | ICC_UPDOWN_CLASS | ICC_STANDARD_CLASSES };
    HINSTANCE inst = GetModuleHandleW( NULL );
    NONCLIENTMETRICSW ncm = { sizeof(ncm) };
    ULONG_PTR cookie = 0;
    HWND main, w, def;
    HFONT font;
    HDC dc, mem;
    HBITMAP bitmap;
    RECT rc, defrc;
    COLORREF mid;
    int width, height;

    if (v6 && activate_v6( &cookie ) == INVALID_HANDLE_VALUE)
    {
        printf( "mac-look controls: no activation context\n" );
        return 1;
    }
    InitCommonControlsEx( &icc );
    SystemParametersInfoW( SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0 );
    font = CreateFontIndirectW( &ncm.lfMessageFont );

    main = CreateWindowExW( 0, L"#32770", L"Mac look", WS_POPUP | WS_CAPTION | WS_SYSMENU,
                            120, 120, 470, 330, NULL, NULL, inst, NULL );
#define CHILD(cls, text, style, x, y, cx, cy) \
    (w = CreateWindowExW( 0, cls, text, WS_CHILD | WS_VISIBLE | (style), x, y, cx, cy, main, NULL, inst, NULL ), \
     SendMessageW( w, WM_SETFONT, (WPARAM)font, 0 ), w)

    CHILD( L"BUTTON", L"Cancel", BS_PUSHBUTTON, 16, 16, 90, 26 );
    def = CHILD( L"BUTTON", L"Install", BS_DEFPUSHBUTTON, 116, 16, 90, 26 );
    CHILD( L"BUTTON", L"Disabled", BS_PUSHBUTTON | WS_DISABLED, 216, 16, 90, 26 );
    w = CHILD( L"BUTTON", L"Checked", BS_AUTOCHECKBOX, 16, 54, 110, 20 );
    SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
    CHILD( L"BUTTON", L"Unchecked", BS_AUTOCHECKBOX, 130, 54, 110, 20 );
    w = CHILD( L"BUTTON", L"Mixed", BS_AUTO3STATE, 250, 54, 100, 20 );
    SendMessageW( w, BM_SETCHECK, BST_INDETERMINATE, 0 );
    w = CHILD( L"BUTTON", L"Radio on", BS_AUTORADIOBUTTON | WS_GROUP, 16, 80, 110, 20 );
    SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
    CHILD( L"BUTTON", L"Radio off", BS_AUTORADIOBUTTON, 130, 80, 110, 20 );
    CHILD( L"BUTTON", L"Group", BS_GROUPBOX, 16, 106, 300, 64 );
    w = CHILD( PROGRESS_CLASSW, L"", 0, 30, 130, 270, 16 );
    SendMessageW( w, PBM_SETPOS, 40, 0 );
    w = CHILD( TRACKBAR_CLASSW, L"", TBS_NOTICKS, 16, 180, 200, 30 );
    SendMessageW( w, TBM_SETPOS, TRUE, 30 );
    CHILD( L"EDIT", L"Some text", WS_BORDER | ES_AUTOHSCROLL, 16, 220, 160, 24 );
    w = CHILD( L"COMBOBOX", L"", CBS_DROPDOWNLIST, 190, 220, 140, 200 );
    SendMessageW( w, CB_ADDSTRING, 0, (LPARAM)L"First choice" );
    SendMessageW( w, CB_SETCURSEL, 0, 0 );
    CHILD( UPDOWN_CLASSW, L"", UDS_ARROWKEYS, 340, 220, 18, 26 );
    w = CHILD( L"SCROLLBAR", L"", SBS_VERT, 420, 16, 17, 220 );
    { SCROLLINFO si = { sizeof(si), SIF_ALL, 0, 100, 25, 20 }; SetScrollInfo( w, SB_CTL, &si, TRUE ); }
    w = CHILD( L"SCROLLBAR", L"", SBS_HORZ, 16, 260, 300, 17 );
    { SCROLLINFO si = { sizeof(si), SIF_ALL, 0, 100, 25, 50 }; SetScrollInfo( w, SB_CTL, &si, TRUE ); }
#undef CHILD

    ShowWindow( main, SW_SHOWNOACTIVATE );
    UpdateWindow( main );
    pump( 1500 );

    GetClientRect( main, &rc );
    width = rc.right;
    height = rc.bottom;
    dc = GetDC( main );
    mem = CreateCompatibleDC( dc );
    bitmap = CreateCompatibleBitmap( dc, width, height );
    SelectObject( mem, bitmap );
    BitBlt( mem, 0, 0, width, height, dc, 0, 0, SRCCOPY );

    GetWindowRect( def, &defrc );
    MapWindowPoints( NULL, main, (POINT *)&defrc, 2 );
    mid = GetPixel( mem, defrc.left + 8, (defrc.top + defrc.bottom) / 2 );

    save_bmp( out, mem, bitmap, width, height );
    ReleaseDC( main, dc );
    DeleteDC( mem );
    DestroyWindow( main );

    if (!(GetBValue( mid ) > 160 && GetBValue( mid ) > GetRValue( mid ) + 60))
    {
        printf( "mac-look controls: the default button is not in the accent colour (%06lx)\n", mid );
        return 1;
    }
    printf( "mac-look controls: ok\n" );
    return 0;
}

static HWND demo_progress, demo_pages[2], demo_moving, demo_tab;

static LRESULT CALLBACK demo_proc( HWND hwnd, UINT msg, WPARAM wp, LPARAM lp )
{
    switch (msg)
    {
    case WM_TIMER:
    {
        int pos = SendMessageW( demo_progress, PBM_GETPOS, 0, 0 );
        SendMessageW( demo_progress, PBM_SETPOS, pos >= 100 ? 0 : pos + 2, 0 );
        return 0;
    }
    case WM_COMMAND:
        if (LOWORD(wp) == IDCANCEL || LOWORD(wp) == IDOK) DestroyWindow( hwnd );
        if (LOWORD(wp) == 120)
        {
            /* move the other button along, and back to the start at the end */
            RECT r;
            GetWindowRect( demo_moving, &r );
            MapWindowPoints( NULL, hwnd, (POINT *)&r, 2 );
            SetWindowPos( demo_moving, NULL, r.left >= 380 ? 140 : r.left + 60, r.top, 0, 0,
                          SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE );
        }
        return 0;
    case WM_NOTIFY:
        if (((NMHDR *)lp)->hwndFrom == demo_tab && ((NMHDR *)lp)->code == TCN_SELCHANGE)
        {
            int page = SendMessageW( demo_tab, TCM_GETCURSEL, 0, 0 );
            ShowWindow( demo_pages[0], page == 0 ? SW_SHOW : SW_HIDE );
            ShowWindow( demo_pages[1], page == 1 ? SW_SHOW : SW_HIDE );
        }
        return 0;
    case WM_HSCROLL:
        printf( "mac-look demo: slider at %d\n", (int)SendMessageW( (HWND)lp, TBM_GETPOS, 0, 0 ) );
        fflush( stdout );
        return 0;
    case WM_DESTROY:
        PostQuitMessage( 0 );
        return 0;
    }
    return DefDlgProcW( hwnd, msg, wp, lp );
}

static int demo(void)
{
    INITCOMMONCONTROLSEX icc = { sizeof(icc), ICC_PROGRESS_CLASS | ICC_BAR_CLASSES | ICC_STANDARD_CLASSES };
    WNDCLASSW wc = { 0, demo_proc, 0, DLGWINDOWEXTRA, GetModuleHandleW( NULL ), 0, LoadCursorW( 0, (LPCWSTR)IDC_ARROW ),
                     (HBRUSH)(COLOR_BTNFACE + 1), 0, L"mac-look-demo" };
    NONCLIENTMETRICSW ncm = { sizeof(ncm) };
    HINSTANCE inst = wc.hInstance;
    HWND main, w;
    HFONT font;
    MSG msg;

    activate_v6( &(ULONG_PTR){0} );
    InitCommonControlsEx( &icc );
    RegisterClassW( &wc );
    SystemParametersInfoW( SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0 );
    font = CreateFontIndirectW( &ncm.lfMessageFont );

    main = CreateWindowExW( WS_EX_CONTROLPARENT, L"mac-look-demo", L"Live controls", WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU,
                            160, 60, 520, 760, NULL, NULL, inst, NULL );
#define CHILD(cls, text, style, id, x, y, cx, cy) \
    (w = CreateWindowExW( 0, cls, text, WS_CHILD | WS_VISIBLE | WS_TABSTOP | (style), x, y, cx, cy, main, (HMENU)(id), inst, NULL ), \
     SendMessageW( w, WM_SETFONT, (WPARAM)font, 0 ), w)
    CHILD( L"BUTTON", L"Cancel", BS_PUSHBUTTON, IDCANCEL, 300, 286, 90, 28 );
    CHILD( L"BUTTON", L"Done", BS_DEFPUSHBUTTON, IDOK, 400, 286, 90, 28 );
    CHILD( L"BUTTON", L"Disabled", BS_PUSHBUTTON | WS_DISABLED, 100, 20, 286, 120, 28 );
    w = CHILD( L"BUTTON", L"Start at login", BS_AUTOCHECKBOX, 101, 20, 20, 200, 22 );
    SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
    CHILD( L"BUTTON", L"Check for updates", BS_AUTOCHECKBOX, 102, 20, 46, 200, 22 );
    w = CHILD( L"BUTTON", L"Some of these", BS_AUTO3STATE, 103, 20, 72, 200, 22 );
    SendMessageW( w, BM_SETCHECK, BST_INDETERMINATE, 0 );
    w = CHILD( L"BUTTON", L"Light", BS_AUTORADIOBUTTON | WS_GROUP, 104, 260, 20, 200, 22 );
    SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
    CHILD( L"BUTTON", L"Dark", BS_AUTORADIOBUTTON, 105, 260, 46, 200, 22 );
    CHILD( L"BUTTON", L"Automatic", BS_AUTORADIOBUTTON, 106, 260, 72, 200, 22 );
    demo_progress = CHILD( PROGRESS_CLASSW, L"", 0, 107, 20, 120, 470, 20 );
    CHILD( PROGRESS_CLASSW, L"", PBS_MARQUEE, 108, 20, 156, 470, 20 );
    SendMessageW( w, PBM_SETMARQUEE, TRUE, 30 );
    w = CHILD( TRACKBAR_CLASSW, L"", TBS_AUTOTICKS, 109, 20, 196, 470, 36 );
    SendMessageW( w, TBM_SETRANGE, TRUE, MAKELPARAM( 0, 10 ) );
    SendMessageW( w, TBM_SETPOS, TRUE, 4 );
    w = CHILD( TRACKBAR_CLASSW, L"", TBS_NOTICKS, 110, 20, 246, 470, 30 );
    SendMessageW( w, TBM_SETPOS, TRUE, 70 );
    /* a control that moves when the button beside it is clicked */
    CHILD( L"BUTTON", L"Move it", BS_PUSHBUTTON, 120, 20, 330, 110, 28 );
    demo_moving = CHILD( L"BUTTON", L"Moving", BS_PUSHBUTTON, 121, 140, 330, 110, 28 );
    /* tab pages: the hidden page's live controls must go away, and come back */
    {
        TCITEMW item = { TCIF_TEXT };
        HWND page;
        int i;

        demo_tab = CHILD( WC_TABCONTROLW, L"", 0, 122, 20, 376, 470, 200 );
        item.pszText = (WCHAR *)L"General";
        SendMessageW( demo_tab, TCM_INSERTITEMW, 0, (LPARAM)&item );
        item.pszText = (WCHAR *)L"Advanced";
        SendMessageW( demo_tab, TCM_INSERTITEMW, 1, (LPARAM)&item );
        for (i = 0; i < 2; i++)
        {
            page = demo_pages[i] = CreateWindowExW( WS_EX_CONTROLPARENT, L"mac-look-demo", L"", WS_CHILD | (i ? 0 : WS_VISIBLE),
                                                    30, 410, 450, 150, main, NULL, inst, NULL );
#define PAGE(cls, text, style, id, x, y, cx, cy) \
    (w = CreateWindowExW( 0, cls, text, WS_CHILD | WS_VISIBLE | WS_TABSTOP | (style), x, y, cx, cy, page, (HMENU)(id), inst, NULL ), \
     SendMessageW( w, WM_SETFONT, (WPARAM)font, 0 ), w)
            if (!i)
            {
                w = PAGE( L"BUTTON", L"On the first page", BS_AUTOCHECKBOX, 130, 10, 10, 220, 22 );
                SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
                w = PAGE( TRACKBAR_CLASSW, L"", TBS_NOTICKS, 131, 10, 50, 420, 30 );
                SendMessageW( w, TBM_SETPOS, TRUE, 25 );
            }
            else
            {
                w = PAGE( L"BUTTON", L"On the second page", BS_AUTORADIOBUTTON | WS_GROUP, 132, 10, 10, 220, 22 );
                SendMessageW( w, BM_SETCHECK, BST_CHECKED, 0 );
                PAGE( L"BUTTON", L"Second choice", BS_AUTORADIOBUTTON, 133, 10, 36, 220, 22 );
                w = PAGE( PROGRESS_CLASSW, L"", 0, 134, 10, 74, 420, 20 );
                SendMessageW( w, PBM_SETPOS, 60, 0 );
                PAGE( L"BUTTON", L"A page button", BS_PUSHBUTTON, 135, 10, 106, 140, 28 );
            }
#undef PAGE
        }
        SetWindowPos( demo_pages[0], HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE );
        SetWindowPos( demo_pages[1], HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE );
    }
#undef CHILD
    SetTimer( main, 1, 150, NULL );
    ShowWindow( main, SW_SHOW );
    SetForegroundWindow( main );
    while (GetMessageW( &msg, NULL, 0, 0 ))
    {
        if (IsDialogMessageW( main, &msg )) continue;
        TranslateMessage( &msg );
        DispatchMessageW( &msg );
    }
    printf( "mac-look demo: closed\n" );
    return 0;
}

int wmain( int argc, WCHAR **argv )
{
    if (argc >= 2 && !wcscmp( argv[1], L"demo" )) return demo();
    if (argc >= 4 && !wcscmp( argv[1], L"msgbox" )) return msgbox( wcstoul( argv[2], NULL, 10 ), _wtoi( argv[3] ) );
    if (argc >= 3 && !wcscmp( argv[1], L"controls" )) return controls( argv[2], argc >= 4 && !wcscmp( argv[3], L"v6" ) );
    printf( "usage: mac-look.exe msgbox <type> <id> | controls <out.bmp> [v6]\n" );
    return 2;
}
