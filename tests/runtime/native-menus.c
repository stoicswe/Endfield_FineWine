/* Windows menus shown as Mac menus (runtime patch 0107).
 *
 * Pop-up menus. With FINEWINE_MENU_ANSWER set to an item's position ("3/1": the second item of
 * the fourth item's submenu; separators count), no menu is shown and that item answers. The
 * menu here is:
 *
 *   0  &Open<tab>Ctrl+O          id 101
 *   1  ----
 *   2  &Checked                  id 102, checked
 *   3  &More  >  0 Radio &A      id 201, radio-checked
 *                1 Radio &B      id 202
 *   4  &Disabled                 id 103, greyed
 *
 *   native-menus.exe popup <expected id>     TrackPopupMenu with TPM_RETURNCMD; also checks that
 *                                            the menu and its submenu got WM_INITMENUPOPUP
 *   native-menus.exe command <expected id>   without TPM_RETURNCMD: the WM_COMMAND that arrives
 *
 * Menu bars. A window's menu bar is in the Mac's menu bar, so it takes no room in the window:
 *
 *   native-menus.exe menubar                 the client area and AdjustWindowRect are those of a
 *                                            window with no menu; the window stays up for a few
 *                                            seconds so its menus can be looked at
 *
 * Combo boxes (runtime patch 0112): a drop-down list opens as a Mac menu, answered the same way:
 *
 *   native-menus.exe combo                   a list with First, Second and Third, opened with
 *                                            CB_SHOWDROPDOWN; with FINEWINE_MENU_ANSWER=2 the
 *                                            selection must become Third, with CBN_SELCHANGE
 *
 * By hand:
 *
 *   native-menus.exe demo                    a window whose File and Edit menus are in the Mac's
 *                                            menu bar; right-click it for the pop-up menu above.
 *                                            The title shows the last command; closing the
 *                                            window ends it
 *
 * Prints "native-menus <mode>: ok", or what was wrong.
 *
 * Build: <llvm-mingw>/bin/x86_64-w64-mingw32-clang -O1 -municode -o native-menus.exe native-menus.c -luser32
 */
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <stdio.h>

static int initmenupopup_count, command_id = -1, selchange_count;
static BOOL demo_mode;
static HMENU make_popup(void);

static LRESULT CALLBACK proc( HWND hwnd, UINT msg, WPARAM wp, LPARAM lp )
{
    switch (msg)
    {
    case WM_INITMENUPOPUP: initmenupopup_count++; break;
    case WM_COMMAND:
        if (lp && HIWORD(wp) == CBN_SELCHANGE) selchange_count++;
        if (!lp) command_id = LOWORD(wp);
        if (demo_mode && !lp)
        {
            WCHAR title[64];
            swprintf( title, 64, L"Native menus — command %d", LOWORD(wp) );
            SetWindowTextW( hwnd, title );
            if (LOWORD(wp) == 303) DestroyWindow( hwnd );
        }
        break;
    case WM_CONTEXTMENU:
        if (demo_mode)
        {
            HMENU menu = make_popup();
            TrackPopupMenu( menu, TPM_LEFTALIGN | TPM_TOPALIGN, (short)LOWORD(lp), (short)HIWORD(lp), 0, hwnd, NULL );
            DestroyMenu( menu );
            return 0;
        }
        break;
    case WM_DESTROY:
        if (demo_mode) PostQuitMessage( 0 );
        break;
    }
    return DefWindowProcW( hwnd, msg, wp, lp );
}

static HWND make_window( DWORD style, HMENU bar )
{
    WNDCLASSW wc = { 0, proc, 0, 0, GetModuleHandleW( NULL ), 0, LoadCursorW( 0, (LPCWSTR)IDC_ARROW ),
                     (HBRUSH)(COLOR_WINDOW + 1), 0, L"native-menus" };
    RegisterClassW( &wc );
    return CreateWindowExW( 0, L"native-menus", L"Native menus", style, 200, 200, 400, 300, 0, bar, wc.hInstance, 0 );
}

static HMENU make_popup(void)
{
    HMENU menu = CreatePopupMenu(), more = CreatePopupMenu();
    AppendMenuW( more, MF_STRING, 201, L"Radio &A" );
    AppendMenuW( more, MF_STRING, 202, L"Radio &B" );
    CheckMenuRadioItem( more, 201, 202, 201, MF_BYCOMMAND );
    AppendMenuW( menu, MF_STRING, 101, L"&Open\tCtrl+O" );
    AppendMenuW( menu, MF_SEPARATOR, 0, NULL );
    AppendMenuW( menu, MF_STRING | MF_CHECKED, 102, L"&Checked" );
    AppendMenuW( menu, MF_POPUP, (UINT_PTR)more, L"&More" );
    AppendMenuW( menu, MF_STRING | MF_GRAYED, 103, L"&Disabled" );
    return menu;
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

static int popup( int expected, BOOL returncmd )
{
    HWND hwnd = make_window( WS_OVERLAPPEDWINDOW, 0 );
    HMENU menu = make_popup();
    int ret;

    ShowWindow( hwnd, SW_SHOWNOACTIVATE );
    pump( 300 );
    ret = TrackPopupMenu( menu, TPM_LEFTALIGN | TPM_TOPALIGN | (returncmd ? TPM_RETURNCMD : 0), 260, 260, 0, hwnd, NULL );
    pump( 200 );
    DestroyWindow( hwnd );

    if (returncmd && ret != expected)
    {
        printf( "native-menus popup: returned %d, expected %d\n", ret, expected );
        return 1;
    }
    if (!returncmd && (!ret || (expected ? command_id != expected : command_id != -1)))
    {
        printf( "native-menus command: returned %d, WM_COMMAND %d, expected %d\n", ret, command_id, expected );
        return 1;
    }
    if (initmenupopup_count != 2)
    {
        printf( "native-menus %s: %d WM_INITMENUPOPUP, expected 2\n", returncmd ? "popup" : "command", initmenupopup_count );
        return 1;
    }
    printf( "native-menus %s: ok\n", returncmd ? "popup" : "command" );
    return 0;
}

static int menubar(void)
{
    HMENU bar = CreateMenu(), file = CreatePopupMenu(), edit = CreatePopupMenu();
    RECT with = { 0, 0, 100, 100 }, without = { 0, 0, 100, 100 }, client, plain_client;
    DWORD style = WS_OVERLAPPEDWINDOW;
    HWND hwnd, plain;

    AppendMenuW( file, MF_STRING, 301, L"&New\tCtrl+N" );
    AppendMenuW( file, MF_STRING, 302, L"&Open…\tCtrl+O" );
    AppendMenuW( file, MF_SEPARATOR, 0, NULL );
    AppendMenuW( file, MF_STRING, 303, L"E&xit" );
    AppendMenuW( edit, MF_STRING | MF_GRAYED, 311, L"&Undo\tCtrl+Z" );
    AppendMenuW( edit, MF_STRING, 312, L"&Copy\tCtrl+C" );
    AppendMenuW( bar, MF_POPUP, (UINT_PTR)file, L"&File" );
    AppendMenuW( bar, MF_POPUP, (UINT_PTR)edit, L"&Edit" );

    hwnd = make_window( style, bar );
    plain = make_window( style, 0 );
    ShowWindow( hwnd, SW_SHOW );
    pump( 500 );

    AdjustWindowRectEx( &with, style, TRUE, 0 );
    AdjustWindowRectEx( &without, style, FALSE, 0 );
    GetClientRect( hwnd, &client );
    GetClientRect( plain, &plain_client );

    {
        const char *hold = getenv( "NATIVE_MENUS_HOLD" );
        pump( hold ? atoi( hold ) : 1500 );
    }
    DestroyWindow( hwnd );
    DestroyWindow( plain );

    if (with.bottom - with.top != without.bottom - without.top)
    {
        printf( "native-menus menubar: AdjustWindowRect keeps room for a menu (%ld vs %ld)\n",
                with.bottom - with.top, without.bottom - without.top );
        return 1;
    }
    if (client.bottom != plain_client.bottom)
    {
        printf( "native-menus menubar: the client area is %ld high, %ld without a menu\n", client.bottom, plain_client.bottom );
        return 1;
    }
    printf( "native-menus menubar: ok\n" );
    return 0;
}

static int demo(void)
{
    HMENU bar = CreateMenu(), file = CreatePopupMenu(), edit = CreatePopupMenu(), view = CreatePopupMenu();
    HWND hwnd;
    MSG msg;

    demo_mode = TRUE;
    AppendMenuW( file, MF_STRING, 301, L"&New\tCtrl+N" );
    AppendMenuW( file, MF_STRING, 302, L"&Open…\tCtrl+O" );
    AppendMenuW( file, MF_SEPARATOR, 0, NULL );
    AppendMenuW( file, MF_STRING, 303, L"E&xit" );
    AppendMenuW( edit, MF_STRING | MF_GRAYED, 311, L"&Undo\tCtrl+Z" );
    AppendMenuW( edit, MF_STRING, 312, L"&Copy\tCtrl+C" );
    AppendMenuW( edit, MF_STRING, 313, L"&Paste\tCtrl+V" );
    AppendMenuW( view, MF_STRING | MF_CHECKED, 321, L"&Status Bar" );
    AppendMenuW( view, MF_POPUP, (UINT_PTR)make_popup(), L"&More" );
    AppendMenuW( bar, MF_POPUP, (UINT_PTR)file, L"&File" );
    AppendMenuW( bar, MF_POPUP, (UINT_PTR)edit, L"&Edit" );
    AppendMenuW( bar, MF_POPUP, (UINT_PTR)view, L"&View" );

    hwnd = make_window( WS_OVERLAPPEDWINDOW, bar );
    SetWindowTextW( hwnd, L"Native menus — right-click here, or use the menu bar" );
    ShowWindow( hwnd, SW_SHOW );
    SetForegroundWindow( hwnd );
    while (GetMessageW( &msg, NULL, 0, 0 ))
    {
        TranslateMessage( &msg );
        DispatchMessageW( &msg );
    }
    printf( "native-menus demo: last command %d\n", command_id );
    return 0;
}

static int combo(void)
{
    HWND hwnd = make_window( WS_OVERLAPPEDWINDOW, 0 ), box;
    int sel;

    box = CreateWindowExW( 0, L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST, 20, 20, 200, 200,
                           hwnd, (HMENU)50, GetModuleHandleW( NULL ), NULL );
    SendMessageW( box, CB_ADDSTRING, 0, (LPARAM)L"First" );
    SendMessageW( box, CB_ADDSTRING, 0, (LPARAM)L"Second" );
    SendMessageW( box, CB_ADDSTRING, 0, (LPARAM)L"Third" );
    SendMessageW( box, CB_SETCURSEL, 0, 0 );
    ShowWindow( hwnd, SW_SHOWNOACTIVATE );
    pump( 300 );
    SendMessageW( box, CB_SHOWDROPDOWN, TRUE, 0 );
    pump( 300 );
    sel = SendMessageW( box, CB_GETCURSEL, 0, 0 );
    DestroyWindow( hwnd );
    if (sel != 2 || !selchange_count)
    {
        printf( "native-menus combo: selection %d, %d CBN_SELCHANGE\n", sel, selchange_count );
        return 1;
    }
    printf( "native-menus combo: ok\n" );
    return 0;
}

int wmain( int argc, WCHAR **argv )
{
    if (argc >= 2 && !wcscmp( argv[1], L"combo" )) return combo();
    if (argc >= 2 && !wcscmp( argv[1], L"demo" )) return demo();
    if (argc >= 3 && !wcscmp( argv[1], L"popup" )) return popup( _wtoi( argv[2] ), TRUE );
    if (argc >= 3 && !wcscmp( argv[1], L"command" )) return popup( _wtoi( argv[2] ), FALSE );
    if (argc >= 2 && !wcscmp( argv[1], L"menubar" )) return menubar();
    printf( "usage: native-menus.exe popup <id> | command <id> | menubar\n" );
    return 2;
}
