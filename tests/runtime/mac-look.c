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

int wmain( int argc, WCHAR **argv )
{
    if (argc >= 4 && !wcscmp( argv[1], L"msgbox" )) return msgbox( wcstoul( argv[2], NULL, 10 ), _wtoi( argv[3] ) );
    if (argc >= 3 && !wcscmp( argv[1], L"controls" )) return controls( argv[2], argc >= 4 && !wcscmp( argv[3], L"v6" ) );
    printf( "usage: mac-look.exe msgbox <type> <id> | controls <out.bmp> [v6]\n" );
    return 2;
}
