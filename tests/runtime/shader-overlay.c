/* The Windows half of the test of the overlay shown while shaders compile
 * (patches/runtime/0098, dlls/winemac.drv/cocoa_shaderoverlay.m).
 *
 *   shader-overlay.exe window  <done file> [seconds]   a window, until <done file> exists
 *   shader-overlay.exe console <done file> [seconds]   no window at all, until <done file> exists
 *
 * The compiles themselves are made on the Mac side, by tests/runtime/shader-overlay-driver.m,
 * a library put into this process with DYLD_INSERT_LIBRARIES: it counts compiles into
 * win32u's finewine_shader_activity block exactly as a graphics layer does, and looks at what
 * the overlay does. This program only gives the overlay a window to show on (or none), and
 * stays until the driver writes <done file> (a Windows path; Z:/... works) or the time is up.
 *
 * The window is 640x400, topmost (a floating Mac window, so that the windows of other apps
 * don't cover it and make it count as hidden) and never activated (WS_EX_NOACTIVATE,
 * SW_SHOWNOACTIVATE): it does not take the focus from the app in front.
 *
 * Prints "shader-overlay: ready" once the window is up (or at once for console), and
 * "shader-overlay: done" or "shader-overlay: timed out" at the end.
 *
 * Build (any of the three; the window is the same for each):
 *   aarch64-w64-mingw32-clang -O1 -o shader-overlay.exe shader-overlay.c -luser32 -lgdi32
 *   x86_64-w64-mingw32-clang  -O1 -o shader-overlay.exe shader-overlay.c -luser32 -lgdi32
 *   i686-w64-mingw32-clang    -O1 -o shader-overlay.exe shader-overlay.c -luser32 -lgdi32 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static LRESULT CALLBACK wndproc( HWND hwnd, UINT msg, WPARAM wp, LPARAM lp )
{
    if (msg == WM_PAINT)
    {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint( hwnd, &ps );
        RECT rc;
        HBRUSH brush = CreateSolidBrush( RGB( 40, 90, 160 ) );
        GetClientRect( hwnd, &rc );
        FillRect( dc, &rc, brush );
        DeleteObject( brush );
        EndPaint( hwnd, &ps );
        return 0;
    }
    if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcA( hwnd, msg, wp, lp );
}

int main( int argc, char **argv )
{
    BOOL console = argc > 1 && !strcmp( argv[1], "console" );
    const char *done = argc > 2 ? argv[2] : NULL;
    DWORD end = GetTickCount() + (argc > 3 ? atoi( argv[3] ) : 30) * 1000;
    HWND hwnd = NULL;
    MSG msg;

    if (!console)
    {
        WNDCLASSA wc = {0};
        wc.lpfnWndProc = wndproc;
        wc.hInstance = GetModuleHandleA( NULL );
        wc.lpszClassName = "finewine-shader-overlay";
        wc.hCursor = LoadCursorA( NULL, (LPCSTR)IDC_ARROW );
        RegisterClassA( &wc );
        hwnd = CreateWindowExA( WS_EX_TOPMOST | WS_EX_NOACTIVATE, "finewine-shader-overlay", "shader overlay test",
                                WS_OVERLAPPEDWINDOW, 80, 80, 640, 400, NULL, NULL, wc.hInstance, NULL );
        if (!hwnd) { printf( "shader-overlay: FAILED to create a window\n" ); return 1; }
        ShowWindow( hwnd, SW_SHOWNOACTIVATE );
        UpdateWindow( hwnd );
    }
    printf( "shader-overlay: ready\n" );
    fflush( stdout );

    for (;;)
    {
        if (done && GetFileAttributesA( done ) != INVALID_FILE_ATTRIBUTES)
        {
            printf( "shader-overlay: done\n" );
            break;
        }
        if ((int)(end - GetTickCount()) <= 0)
        {
            printf( "shader-overlay: timed out\n" );
            break;
        }
        if (hwnd) while (PeekMessageA( &msg, NULL, 0, 0, PM_REMOVE )) DispatchMessageA( &msg );
        Sleep( 20 );
    }
    if (hwnd) DestroyWindow( hwnd );
    return 0;
}
