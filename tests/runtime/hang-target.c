/* Target for the hang snapshot check (runtime-extras/hang-snapshot): an x64 program frozen the
 * way Genshin Impact froze on 2026-12-12, its main thread spinning in its own code with no
 * system calls while every other thread waits.
 *
 * The main thread calls hang_outer -> hang_middle -> hang_spin, which loops until the flag is set
 * (it never is), counting in a structure it reaches through a pointer (marker "HANGSTAT"). The functions are exported, so the snapshot can name them. Three more threads
 * wait on an event that is never set.
 *
 * Like Genshin's world-entry freeze (2026-12-17 snapshot), the loop also takes a float step from
 * another function, hang_step (a leaf: no unwind entry), that returns 0, and subtracts it from an
 * accumulator that therefore never shrinks; a float it multiplies by (1234.5) stays in an SSE
 * register across the call. The snapshot has to show that register, write out hang_step as a
 * function hang_spin calls, and read the structure through the exported pointer hang_state_ptr
 * when asked with --mem. hang_report is called only on a branch the loop never takes, so no sample
 * lands in it: it must still be written out, as a function hang_spin calls. Prints "hang-target: spinning" once everything is in place;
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
    float acc, step, scale;
};
static struct hang_state state = { { 'H','A','N','G','S','T','A','T' }, 0, 0.5f, 0.0f, 1234.5f };
__declspec(dllexport) struct hang_state *hang_state_ptr = &state;

__declspec(dllexport) __attribute__((noinline)) float hang_step( struct hang_state *s )
{
    return s->step;
}

__declspec(dllexport) __attribute__((noinline)) void hang_report( struct hang_state *s )
{
    printf( "hang-target: count %lld\n", (long long)s->count );
}

__declspec(dllexport) __attribute__((noinline)) void hang_spin( struct hang_state *s )
{
    float scale = s->scale; /* kept in a callee-saved SSE register across hang_step */

    /* a loop with a little work in it, like a polling loop */
    while (!hang_flag)
    {
        float step = hang_step( s );
        if (s->acc >= step) s->acc -= step * scale;
        s->count++;
        if (s->count < 0) hang_report( s );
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
