/* Target for the hang snapshot check (runtime-extras/hang-snapshot): an x64 program frozen the
 * way Genshin Impact froze on 2026-12-12, its main thread spinning in its own code with no
 * system calls while every other thread waits.
 *
 * The main thread calls hang_outer -> hang_middle -> hang_spin, which loops until the flag is set
 * (it never is). The functions are exported, so the snapshot can name them. Three more threads
 * wait on an event that is never set. Prints "hang-target: spinning" once everything is in place;
 * the check then runs finewine-hang-snapshot.exe on it and kills it.
 *
 * Build: x86_64-w64-mingw32-clang -O1 -o hang-target.exe hang-target.c */
#include <windows.h>
#include <stdio.h>

volatile LONG hang_flag;
volatile LONG64 hang_count;

__declspec(dllexport) __attribute__((noinline)) void hang_spin( void )
{
    /* a loop with a little work in it, like a polling loop */
    while (!hang_flag)
    {
        hang_count++;
        if (hang_count % 1000 == 0) hang_count += hang_count & 1;
    }
}

__declspec(dllexport) __attribute__((noinline)) void hang_middle( void )
{
    hang_spin();
    __asm__ volatile( "" ::: "memory" ); /* keep the call from becoming a jump */
}

__declspec(dllexport) __attribute__((noinline)) void hang_outer( void )
{
    hang_middle();
    __asm__ volatile( "" ::: "memory" );
}

static DWORD WINAPI waiter( void *event )
{
    WaitForSingleObject( event, INFINITE );
    return 0;
}

int main( void )
{
    HANDLE event = CreateEventW( NULL, TRUE, FALSE, NULL );
    for (int i = 0; i < 3; i++) CloseHandle( CreateThread( NULL, 0, waiter, event, 0, NULL ) );
    Sleep( 200 );
    printf( "hang-target: spinning\n" );
    fflush( stdout );
    hang_outer();
    return 0;
}
