/* Target for the hang snapshot check (runtime-extras/hang-snapshot): an x64 program frozen the
 * way Genshin Impact froze on 2026-12-12, its main thread spinning in its own code with no
 * system calls while every other thread waits.
 *
 * The main thread calls hang_outer -> hang_middle -> hang_spin, which loops until the flag is set
 * (it never is), counting in a structure it reaches through a pointer (marker "HANGSTAT"). The functions are exported, so the snapshot can name them. Three more threads
 * wait on an event that is never set. Prints "hang-target: spinning" once everything is in place;
 * the check then runs finewine-hang-snapshot.exe on it and kills it.
 *
 * Build: x86_64-w64-mingw32-clang -O1 -o hang-target.exe hang-target.c */
#include <windows.h>
#include <stdio.h>

volatile LONG hang_flag;

/* What the loop works on, reached through a register: the snapshot writes out the memory each
 * register points to, so the marker shows up there and the count can be seen going up. */
struct hang_state
{
    char marker[8];          /* "HANGSTAT" */
    volatile LONG64 count;
};
static struct hang_state state = { { 'H','A','N','G','S','T','A','T' }, 0 };

__declspec(dllexport) __attribute__((noinline)) void hang_spin( struct hang_state *s )
{
    /* a loop with a little work in it, like a polling loop */
    while (!hang_flag)
    {
        s->count++;
        if (s->count % 1000 == 0) s->count += s->count & 1;
    }
}

__declspec(dllexport) __attribute__((noinline)) void hang_middle( void )
{
    hang_spin( &state );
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
