/* Task dialogs, SHMessageBoxCheck, message boxes with Help or their own icon, and the colour
 * and font dialogs, on a Mac (runtime patch 0109).
 *
 * Nothing is clicked: FINEWINE_ALERT_ANSWER says which button of the Mac alert answers (the
 * default one is 0), then which radio button, then whether the check box is checked ("1,1,1"),
 * and FINEWINE_PICKER_ANSWER what the colour or font panel gives ("#336699", "Helvetica,14",
 * "cancel"). With them no alert or panel is shown.
 *
 *   mac-dialogs.exe taskdialog      buttons Install (100, default), Later (101) and Cancel, radio
 *                                   buttons 200 and 201, a verification check box; with "1,1,1"
 *                                   it must answer 101, 201 and checked
 *   mac-dialogs.exe msgboxcheck     SHMessageBoxCheckW with Yes and No; with "1,0,1" it answers
 *                                   IDCANCEL and is not shown the next time
 *   mac-dialogs.exe msgboxhelp      MessageBoxIndirect with MB_HELP and MB_USERICON; with "0"
 *                                   it answers IDOK
 *   mac-dialogs.exe color <rrggbb>  ChooseColorW: must give that colour
 *   mac-dialogs.exe font <family> <points>   ChooseFontW and ChooseFontA: must give that font
 *   mac-dialogs.exe cancel          ChooseColorW with "cancel": must return FALSE
 *
 * Prints "mac-dialogs <mode>: ok", or what was wrong.
 *
 * Build: <llvm-mingw>/bin/x86_64-w64-mingw32-clang -O1 -municode -o mac-dialogs.exe mac-dialogs.c \
 *            -lcomctl32 -lcomdlg32 -lshlwapi -ladvapi32 -lgdi32 -luser32
 */
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <commctrl.h>
#include <commdlg.h>
#include <stdio.h>
#include <stdlib.h>

typedef HRESULT (WINAPI *task_dialog_indirect)(const TASKDIALOGCONFIG *, int *, int *, BOOL *);
typedef INT_PTR (WINAPI *shmessageboxcheckw)(HWND, LPCWSTR, LPCWSTR, DWORD, INT_PTR, LPCWSTR);

static HANDLE activate_v6(void)
{
    static const char manifest[] =
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        "<assembly xmlns=\"urn:schemas-microsoft-com:asm.v1\" manifestVersion=\"1.0\">\n"
        "<dependency><dependentAssembly><assemblyIdentity type=\"win32\" name=\"Microsoft.Windows.Common-Controls\" "
        "version=\"6.0.0.0\" processorArchitecture=\"*\" publicKeyToken=\"6595b64144ccf1df\" language=\"*\"/>"
        "</dependentAssembly></dependency></assembly>\n";
    WCHAR dir[MAX_PATH], path[MAX_PATH];
    ACTCTXW ctx = { sizeof(ctx) };
    ULONG_PTR cookie;
    HANDLE file, act;
    DWORD written;

    GetTempPathW( MAX_PATH, dir );
    swprintf( path, MAX_PATH, L"%lsmac-dialogs-v6.manifest", dir );
    file = CreateFileW( path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    WriteFile( file, manifest, sizeof(manifest) - 1, &written, NULL );
    CloseHandle( file );
    ctx.lpSource = path;
    act = CreateActCtxW( &ctx );
    if (act != INVALID_HANDLE_VALUE) ActivateActCtx( act, &cookie );
    return act;
}

static int taskdialog(void)
{
    TASKDIALOG_BUTTON buttons[] = { { 100, L"Install" }, { 101, L"Later" } };
    TASKDIALOG_BUTTON radios[] = { { 200, L"For me only" }, { 201, L"For everyone" } };
    TASKDIALOGCONFIG config = { sizeof(config) };
    task_dialog_indirect pTaskDialogIndirect;
    int button = -1, radio = -1;
    BOOL checked = FALSE;
    HRESULT hr;

    activate_v6();
    pTaskDialogIndirect = (task_dialog_indirect)GetProcAddress( LoadLibraryW( L"comctl32.dll" ), "TaskDialogIndirect" );
    if (!pTaskDialogIndirect)
    {
        printf( "mac-dialogs taskdialog: no TaskDialogIndirect\n" );
        return 1;
    }
    config.pszWindowTitle = L"FineWine test";
    config.pszMainInstruction = L"An update is ready";
    config.pszContent = L"Version 2.0 fixes the <a href=\"x\">things</a> listed in the notes.";
    config.pszFooter = L"It takes about a minute.";
    config.pszMainIcon = TD_INFORMATION_ICON;
    config.dwFlags = TDF_ENABLE_HYPERLINKS;
    config.cButtons = 2;
    config.pButtons = buttons;
    config.dwCommonButtons = TDCBF_CANCEL_BUTTON;
    config.nDefaultButton = 100;
    config.cRadioButtons = 2;
    config.pRadioButtons = radios;
    config.nDefaultRadioButton = 200;
    config.pszVerificationText = L"Don't ask me again";

    hr = pTaskDialogIndirect( &config, &button, &radio, &checked );
    if (hr != S_OK || button != 101 || radio != 201 || !checked)
    {
        printf( "mac-dialogs taskdialog: %#lx, button %d, radio %d, checked %d\n", hr, button, radio, checked );
        return 1;
    }
    printf( "mac-dialogs taskdialog: ok\n" );
    return 0;
}

static int msgboxcheck(void)
{
    shmessageboxcheckw pSHMessageBoxCheckW = (shmessageboxcheckw)GetProcAddress( LoadLibraryW( L"shlwapi.dll" ), (LPCSTR)191 );
    WCHAR id[64];
    INT_PTR first, second;

    swprintf( id, 64, L"FineWineTest%lu", GetTickCount() );
    if (!pSHMessageBoxCheckW)
    {
        printf( "mac-dialogs msgboxcheck: no SHMessageBoxCheckW\n" );
        return 1;
    }
    first = pSHMessageBoxCheckW( NULL, L"Delete the old files?", L"FineWine test", 2, 42, id );
    second = pSHMessageBoxCheckW( NULL, L"Delete the old files?", L"FineWine test", 2, 42, id );
    if (first != IDCANCEL || second != 42)
    {
        printf( "mac-dialogs msgboxcheck: first %Id (expected IDCANCEL), second %Id (expected 42)\n", first, second );
        return 1;
    }
    printf( "mac-dialogs msgboxcheck: ok\n" );
    return 0;
}

static void CALLBACK help_callback( HELPINFO *info )
{
}

static int msgboxhelp(void)
{
    MSGBOXPARAMSW params = { sizeof(params) };
    int ret;

    params.lpszText = L"This message has a Help button and an icon of its own.";
    params.lpszCaption = L"FineWine test";
    params.dwStyle = MB_OK | MB_HELP | MB_USERICON;
    params.lpszIcon = (LPCWSTR)IDI_APPLICATION;
    params.lpfnMsgBoxCallback = help_callback;
    ret = MessageBoxIndirectW( &params );
    if (ret != IDOK)
    {
        printf( "mac-dialogs msgboxhelp: returned %d\n", ret );
        return 1;
    }
    printf( "mac-dialogs msgboxhelp: ok\n" );
    return 0;
}

static int color( const WCHAR *hex )
{
    COLORREF custom[16] = { 0 };
    CHOOSECOLORW cc = { sizeof(cc) };
    unsigned long rgb = wcstoul( hex, NULL, 16 );
    COLORREF expected = RGB( (rgb >> 16) & 0xff, (rgb >> 8) & 0xff, rgb & 0xff );

    cc.lpCustColors = custom;
    cc.rgbResult = RGB( 255, 0, 0 );
    cc.Flags = CC_RGBINIT | CC_FULLOPEN;
    if (!ChooseColorW( &cc ) || cc.rgbResult != expected)
    {
        printf( "mac-dialogs color: %06lx, expected %06lx\n", cc.rgbResult, expected );
        return 1;
    }
    printf( "mac-dialogs color: ok\n" );
    return 0;
}

static int cancel(void)
{
    COLORREF custom[16] = { 0 };
    CHOOSECOLORW cc = { sizeof(cc) };

    cc.lpCustColors = custom;
    if (ChooseColorW( &cc ))
    {
        printf( "mac-dialogs cancel: ChooseColorW returned TRUE\n" );
        return 1;
    }
    printf( "mac-dialogs cancel: ok\n" );
    return 0;
}

static int font( const WCHAR *family, int points )
{
    LOGFONTW lf = { 0 };
    LOGFONTA lfa = { 0 };
    CHOOSEFONTW cf = { sizeof(cf) };
    CHOOSEFONTA cfa = { sizeof(cfa) };
    char familya[LF_FACESIZE];
    HDC hdc = GetDC( 0 );
    int dpi = GetDeviceCaps( hdc, LOGPIXELSY );

    ReleaseDC( 0, hdc );
    lstrcpyW( lf.lfFaceName, L"Tahoma" );
    lf.lfHeight = -12;
    cf.lpLogFont = &lf;
    cf.Flags = CF_SCREENFONTS | CF_INITTOLOGFONTSTRUCT | CF_EFFECTS;
    if (!ChooseFontW( &cf ) || wcscmp( lf.lfFaceName, family ) || cf.iPointSize != points * 10 ||
        lf.lfHeight != -MulDiv( points, dpi, 72 ))
    {
        printf( "mac-dialogs font: W gave %ls, %d tenths, height %ld (dpi %d)\n", lf.lfFaceName, cf.iPointSize, lf.lfHeight, dpi );
        return 1;
    }

    WideCharToMultiByte( CP_ACP, 0, family, -1, familya, sizeof(familya), NULL, NULL );
    cfa.lpLogFont = &lfa;
    cfa.Flags = CF_SCREENFONTS;
    if (!ChooseFontA( &cfa ) || strcmp( lfa.lfFaceName, familya ) || cfa.iPointSize != points * 10)
    {
        printf( "mac-dialogs font: A gave %s, %d tenths\n", lfa.lfFaceName, cfa.iPointSize );
        return 1;
    }
    printf( "mac-dialogs font: ok\n" );
    return 0;
}

int wmain( int argc, WCHAR **argv )
{
    if (argc >= 2 && !wcscmp( argv[1], L"taskdialog" )) return taskdialog();
    if (argc >= 2 && !wcscmp( argv[1], L"msgboxcheck" )) return msgboxcheck();
    if (argc >= 2 && !wcscmp( argv[1], L"msgboxhelp" )) return msgboxhelp();
    if (argc >= 3 && !wcscmp( argv[1], L"color" )) return color( argv[2] );
    if (argc >= 2 && !wcscmp( argv[1], L"cancel" )) return cancel();
    if (argc >= 4 && !wcscmp( argv[1], L"font" )) return font( argv[2], _wtoi( argv[3] ) );
    printf( "usage: mac-dialogs.exe taskdialog | msgboxcheck | msgboxhelp | color <rrggbb> | cancel | font <family> <points>\n" );
    return 2;
}
