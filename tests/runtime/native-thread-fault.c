/*
 * native-thread-fault.c: a fault on a thread Wine did not create must crash the process, not
 * hang it (runtime patch 0101).
 *
 * Built as a Mac dylib and put into a Wine process with DYLD_INSERT_LIBRARIES. In the process
 * whose command line contains $NATIVEFAULT, it writes to address 16 after 3 seconds:
 *
 *   NATIVEFAULT_ON=thread  (default) on a pthread of its own: no Wine thread data at all, like
 *                          the threads macOS starts for GCD, Metal and Core Audio;
 *   NATIVEFAULT_ON=main    on the process's main thread (through the main dispatch queue), which
 *                          has Wine thread data but no TEB: the thread Cocoa runs on.
 *
 * Before patch 0101 the process stayed alive at full CPU (Wine's handler faulted reading the
 * TEB); with it, the process dies by SIGSEGV. The caller checks the exit status under a time
 * limit. No GPU work.
 *
 *   clang -O1 -dynamiclib -o native-thread-fault.dylib tests/runtime/native-thread-fault.c
 */
#include <crt_externs.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void fault(void)
{
    fprintf(stderr, "native-thread-fault: pid %d faulting on a %s thread\n", getpid(),
            pthread_main_np() ? "main" : "native");
    *(volatile int *)16 = 1;
}

static void *thread_main(void *arg)
{
    sleep(3);
    fault();
    return NULL;
}

__attribute__((constructor)) static void init(void)
{
    const char *want = getenv("NATIVEFAULT"), *on = getenv("NATIVEFAULT_ON");
    int i;

    if (!want || !*want) return;
    for (i = 0; i < *_NSGetArgc(); i++)
    {
        if (!strstr((*_NSGetArgv())[i], want)) continue;
        if (on && !strcmp(on, "main"))
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ fault(); });
        else
        {
            pthread_t t;
            pthread_create(&t, NULL, thread_main, NULL);
            pthread_detach(t);
        }
        return;
    }
}
