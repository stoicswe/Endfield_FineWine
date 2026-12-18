/*
 * ec_exit_thunks.c — FineWine's, not from NotProton: gives steam.exe's ARM64EC imports of
 * memcpy, memmove, memset, _purecall, __CxxFrameHandler3 and DefWindowProcW the exit thunks
 * clang leaves out.
 *
 * steam.exe is built as ARM64EC (it runs as an x64 program). An ARM64EC call to an import goes
 * through a thunk that the linker makes: when the function turns out to be x64 code, the
 * thunk passes the call on through an "exit thunk" that moves the arguments into x64
 * registers. clang emits the exit thunk for each function the source calls by name, but not
 * for the ones the compiler calls on its own: memcpy, memmove and memset for copies, _purecall
 * in vtables, __CxxFrameHandler3 in unwind data; nor for DefWindowProcW, whose address the
 * source only takes. lld then fills in 0 (the image base) for them.
 *
 * Wine's built-in vcruntime140 sends these to its built-in ucrtbase, ARM64EC code, so the
 * exit thunk is never used. Microsoft's vcruntime140 (FineWine loads it first when a game's
 * installer put it in the prefix) is ARM64X, and its memcpy is x64 code: steam.exe jumped to
 * its own image base (issue 167).
 *
 * The calls below are by name and compiled with -fno-builtin, so clang emits the exit thunks;
 * the linker uses them for every call to these imports. The function never runs: the build
 * keeps it with -include and checks the result (scripts/build-steam-bridge.sh).
 */

#include <stddef.h>

void *__cdecl memcpy( void *dst, const void *src, size_t size );
void *__cdecl memmove( void *dst, const void *src, size_t size );
void *__cdecl memset( void *dst, int c, size_t size );
int __cdecl _purecall( void );
/* EXCEPTION_DISPOSITION (EXCEPTION_RECORD *, void *frame, CONTEXT *, DISPATCHER_CONTEXT *) */
int __cdecl __CxxFrameHandler3( void *record, void *frame, void *context, void *dispatch );
/* LRESULT (HWND, UINT, WPARAM, LPARAM). Wine's user32 is always ARM64EC, so this one is safe
 * today; it is here so the build's check can refuse every empty exit thunk. */
long long __stdcall DefWindowProcW( void *hwnd, unsigned int msg, unsigned long long wparam, long long lparam );

void finewine_ec_exit_thunks( void *a, void *b, size_t n )
{
    memcpy( a, b, n );
    memmove( a, b, n );
    memset( a, 0, n );
    _purecall();
    __CxxFrameHandler3( a, b, a, b );
    DefWindowProcW( a, 0, n, 0 );
}
