/* Taskbar progress, overlay icons and balloon messages on a Mac (runtime patch 0108).
 *
 *   mac-shell.exe progress   ITaskbarList3: progress in every state, an overlay icon, then
 *                            neither; checks the calls succeed (what the Dock draws is seen in
 *                            WINEDEBUG=trace+explorerframe, or by eye)
 *   mac-shell.exe balloon    a notification area icon with a balloon message; checks the icon's
 *                            owner is told the balloon was shown (NIN_BALLOONSHOW). The first time,
 *                            macOS asks whether FineWine programs may show notifications
 *   mac-shell.exe demo       by hand: progress filling over 10 s, then indeterminate, paused and
 *                            error, an overlay badge, and a balloon; prints whether the balloon was
 *                            clicked
 *
 * Prints "mac-shell <mode>: ok", or what was wrong.
 *
 * Build: <llvm-mingw>/bin/x86_64-w64-mingw32-clang -O1 -municode -o mac-shell.exe mac-shell.c \
 *            -lole32 -luuid -lshell32 -luser32
 */
#define COBJMACROS
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <shobjidl.h>
#include <shellapi.h>
#include <stdio.h>

#define TRAY_MESSAGE (WM_APP + 1)

static BOOL balloon_shown, balloon_clicked;

static LRESULT CALLBACK proc( HWND hwnd, UINT msg, WPARAM wp, LPARAM lp )
{
    if (msg == TRAY_MESSAGE)
    {
        /* NOTIFYICON_VERSION_4: the event is in the low word */
        if (LOWORD(lp) == NIN_BALLOONSHOW) balloon_shown = TRUE;
        if (LOWORD(lp) == NIN_BALLOONUSERCLICK) balloon_clicked = TRUE;
        return 0;
    }
    return DefWindowProcW( hwnd, msg, wp, lp );
}

static HWND make_window(void)
{
    WNDCLASSW wc = { 0, proc, 0, 0, GetModuleHandleW( NULL ), 0, LoadCursorW( 0, (LPCWSTR)IDC_ARROW ),
                     (HBRUSH)(COLOR_WINDOW + 1), 0, L"mac-shell" };
    HWND hwnd;

    RegisterClassW( &wc );
    hwnd = CreateWindowExW( 0, L"mac-shell", L"Dock progress", WS_OVERLAPPEDWINDOW, 200, 200, 360, 200, 0, 0, wc.hInstance, 0 );
    ShowWindow( hwnd, SW_SHOWNOACTIVATE );
    return hwnd;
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

static ITaskbarList3 *taskbar(void)
{
    ITaskbarList3 *list = NULL;
    CoInitialize( NULL );
    if (FAILED(CoCreateInstance( &CLSID_TaskbarList, NULL, CLSCTX_INPROC_SERVER, &IID_ITaskbarList3, (void **)&list )))
        return NULL;
    ITaskbarList3_HrInit( list );
    return list;
}

static int progress( BOOL slow )
{
    ITaskbarList3 *list = taskbar();
    HWND hwnd = make_window();
    HRESULT hr = S_OK;
    int i;

    if (!list)
    {
        printf( "mac-shell progress: no ITaskbarList3\n" );
        return 1;
    }
    pump( 300 );
    hr |= ITaskbarList3_SetProgressState( list, hwnd, TBPF_NORMAL );
    for (i = 0; i <= 100; i += slow ? 2 : 25)
    {
        hr |= ITaskbarList3_SetProgressValue( list, hwnd, i, 100 );
        pump( slow ? 200 : 50 );
    }
    hr |= ITaskbarList3_SetProgressState( list, hwnd, TBPF_INDETERMINATE );
    pump( slow ? 3000 : 100 );
    hr |= ITaskbarList3_SetProgressValue( list, hwnd, 60, 100 );
    hr |= ITaskbarList3_SetProgressState( list, hwnd, TBPF_PAUSED );
    pump( slow ? 2000 : 100 );
    hr |= ITaskbarList3_SetProgressState( list, hwnd, TBPF_ERROR );
    pump( slow ? 2000 : 100 );
    hr |= ITaskbarList3_SetOverlayIcon( list, hwnd, LoadIconW( NULL, (LPCWSTR)IDI_WARNING ), L"Warning" );
    pump( slow ? 3000 : 100 );
    hr |= ITaskbarList3_SetProgressState( list, hwnd, TBPF_NOPROGRESS );
    pump( slow ? 2000 : 100 );
    hr |= ITaskbarList3_SetOverlayIcon( list, hwnd, NULL, NULL );
    pump( slow ? 500 : 100 );

    ITaskbarList3_Release( list );
    DestroyWindow( hwnd );
    if (hr != S_OK)
    {
        printf( "mac-shell progress: a call failed (%#lx)\n", hr );
        return 1;
    }
    if (!slow) printf( "mac-shell progress: ok\n" );
    return 0;
}

static int balloon( BOOL wait_for_click )
{
    HWND hwnd = make_window();
    NOTIFYICONDATAW nid = { sizeof(nid) };
    DWORD i;

    nid.hWnd = hwnd;
    nid.uID = 1;
    nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    nid.uCallbackMessage = TRAY_MESSAGE;
    nid.hIcon = LoadIconW( NULL, (LPCWSTR)IDI_INFORMATION );
    lstrcpyW( nid.szTip, L"FineWine test" );
    if (!Shell_NotifyIconW( NIM_ADD, &nid ))
    {
        printf( "mac-shell balloon: no notification area icon\n" );
        return 1;
    }
    nid.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW( NIM_SETVERSION, &nid );
    pump( 500 );

    nid.uFlags = NIF_INFO;
    lstrcpyW( nid.szInfoTitle, L"Download finished" );
    lstrcpyW( nid.szInfo, L"FineWine shows a Windows program's balloon message as a Mac notification." );
    nid.dwInfoFlags = NIIF_INFO;
    Shell_NotifyIconW( NIM_MODIFY, &nid );

    for (i = 0; i < (wait_for_click ? 600 : 50) && !(wait_for_click ? balloon_clicked : balloon_shown); i++) pump( 100 );

    Shell_NotifyIconW( NIM_DELETE, &nid );
    DestroyWindow( hwnd );
    if (wait_for_click)
    {
        printf( "mac-shell demo: the balloon was %sclicked\n", balloon_clicked ? "" : "not " );
        return 0;
    }
    if (!balloon_shown)
    {
        printf( "mac-shell balloon: no NIN_BALLOONSHOW\n" );
        return 1;
    }
    printf( "mac-shell balloon: ok\n" );
    return 0;
}

int wmain( int argc, WCHAR **argv )
{
    if (argc >= 2 && !wcscmp( argv[1], L"progress" )) return progress( FALSE );
    if (argc >= 2 && !wcscmp( argv[1], L"balloon" )) return balloon( FALSE );
    if (argc >= 2 && !wcscmp( argv[1], L"demo" ))
    {
        progress( TRUE );
        return balloon( TRUE );
    }
    printf( "usage: mac-shell.exe progress | balloon | demo\n" );
    return 2;
}
