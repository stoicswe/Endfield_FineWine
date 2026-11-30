/* The sleep and wake protocol of the shader-compile counter (include/wine/finewine_shader_activity.h,
 * patches/runtime/0098), on its own, without Wine: many compiling threads against one consumer
 * that does what the overlay in dlls/winemac.drv/cocoa_shaderoverlay.m does. A wake that is
 * lost leaves the consumer asleep while a compile it never saw has begun.
 *
 * The consumer's wake is a stub that sets a flag and signals a condition (the overlay's wake
 * signals a run loop source the same way: the signal stays pending until it is served).
 *
 *   1. start-up: compiles run before wake is published (they must not call it), then wake is
 *      published and the start-up check runs: work in flight starts a burst, else it sleeps;
 *   2. rounds: each round every producer makes a few compiles; every other round starts a
 *      random moment after the last, while the consumer may be deciding to sleep, and after
 *      the others the consumer must end up asleep having seen every compile that began (its
 *      basis equals `started`). Many short rounds to hit the moment the consumer goes to sleep.
 *   3. the same rounds with the order of the protocol as first written (the basis read after
 *      the idle decision instead of the started count the decision was made on): counted, for
 *      information; that order can lose a compile that begins between the two.
 *
 * Prints "shader-activity-protocol: ok" when 1 and 2 pass.
 * Build: clang -O2 -I<wine source>/include -o shader-activity-protocol shader-activity-protocol.c */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "wine/finewine_shader_activity.h"

/* found by finewine_shader_activity_get() through dlsym, as win32u.so's is */
__attribute__((visibility("default"), used))
struct finewine_shader_activity finewine_shader_activity =
    { FINEWINE_SHADER_ACTIVITY_VERSION, sizeof(struct finewine_shader_activity) };

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
static int pending, quit, literal_order;
static volatile int asleep;
static volatile uint64_t basis_seen;
static unsigned long wakes;

static void stub_wake(void)
{
    pthread_mutex_lock(&lock);
    pending = 1;
    wakes++;
    pthread_cond_signal(&cond);
    pthread_mutex_unlock(&lock);
}

static int go_to_sleep(uint64_t basis)
{
    struct finewine_shader_activity *a = &finewine_shader_activity;
    /* the overlay fades out between the decision and the sleep: model a gap */
    basis_seen = basis;   /* what the consumer saw: every compile up to here was shown */
    if (literal_order) { usleep(20); basis = __atomic_load_n(&a->started, __ATOMIC_SEQ_CST); }
    __atomic_store_n(&a->sleeping, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&a->started, __ATOMIC_SEQ_CST) != basis &&
        __atomic_exchange_n(&a->sleeping, 0, __ATOMIC_SEQ_CST) == 1)
        return 1;
    return 0;
}

/* a burst: poll until nothing is in flight and nothing changed for a few polls, then sleep */
static void burst(void)
{
    struct finewine_shader_activity *a = &finewine_shader_activity;
    uint64_t last = ~0ull;
    int stable = 0;

    asleep = 0;
    for (;;)
    {
        uint64_t f = __atomic_load_n(&a->finished, __ATOMIC_ACQUIRE);
        uint64_t s = __atomic_load_n(&a->started, __ATOMIC_ACQUIRE);
        if (s == f && s == last) stable++;
        else stable = 0;
        last = s;
        if (stable >= 3)
        {
            if (go_to_sleep(s)) { stable = 0; continue; }
            asleep = 1;
            return;
        }
        usleep(50);
    }
}

static void *consumer(void *arg)
{
    for (;;)
    {
        pthread_mutex_lock(&lock);
        while (!pending && !quit) pthread_cond_wait(&cond, &lock);
        if (quit) { pthread_mutex_unlock(&lock); return NULL; }
        pending = 0;
        pthread_mutex_unlock(&lock);
        burst();
    }
}

static int per_round = 3;
static void *producer(void *arg)
{
    unsigned seed = (unsigned)(uintptr_t)arg;
    for (int i = 0; i < per_round; i++)
    {
        struct finewine_shader_activity *t = finewine_shader_compile_begin();
        if (rand_r(&seed) & 1) usleep(rand_r(&seed) % 40);
        finewine_shader_compile_end(t);
    }
    return NULL;
}

/* waits for the consumer to settle; returns 1 if it is asleep without having seen everything */
static int lost_after_round(void)
{
    struct finewine_shader_activity *a = &finewine_shader_activity;
    for (int i = 0; i < 2000; i++)
    {
        int idle;
        pthread_mutex_lock(&lock);
        idle = asleep && !pending;
        pthread_mutex_unlock(&lock);
        if (idle)
        {
            if (basis_seen == __atomic_load_n(&a->started, __ATOMIC_SEQ_CST)) return 0;
            /* asleep, nothing pending, and a compile it never saw: lost. Wake it by hand for the next round. */
            if (i > 20)
            {
                __atomic_store_n(&a->sleeping, 0, __ATOMIC_SEQ_CST);
                stub_wake();
                return 1;
            }
        }
        usleep(100);
    }
    fprintf(stderr, "consumer did not settle\n");
    return 1;
}

static int rounds(int count, int threads)
{
    int lost = 0;
    for (int r = 0; r < count; r++)
    {
        pthread_t tid[8];
        for (int i = 0; i < threads; i++) pthread_create(&tid[i], NULL, producer, (void *)(uintptr_t)(r * 31 + i));
        for (int i = 0; i < threads; i++) pthread_join(tid[i], NULL);
        /* every other round the next one starts while the consumer is still deciding to sleep */
        if (r & 1) lost += lost_after_round();
        else usleep(rand() % 300);
    }
    return lost;
}

int main(int argc, char **argv)
{
    struct finewine_shader_activity *a = &finewine_shader_activity;
    int n = argc > 1 ? atoi(argv[1]) : 20000, failures = 0, lost;
    pthread_t cons;

    /* 1. start-up: before wake is published nobody may be woken */
    finewine_shader_activity_get();   /* the first lookup; threads racing it would go uncounted */
    {
        pthread_t tid[4];
        for (int i = 0; i < 4; i++) pthread_create(&tid[i], NULL, producer, (void *)(uintptr_t)i);
        for (int i = 0; i < 4; i++) pthread_join(tid[i], NULL);
        if (wakes) { printf("shader-activity-protocol: FAILED: woken before wake was published\n"); failures++; }
        if (a->started != 12 || a->finished != 12 || finewine_shader_activity_get() != a)
        { printf("shader-activity-protocol: FAILED: counts before start-up %llu/%llu\n",
                 (unsigned long long)a->started, (unsigned long long)a->finished); failures++; }
    }
    pthread_create(&cons, NULL, consumer, NULL);
    __atomic_store_n(&a->wake, stub_wake, __ATOMIC_RELEASE);
    {
        /* the start-up check of macdrv_shader_overlay_start */
        uint64_t f = __atomic_load_n(&a->finished, __ATOMIC_ACQUIRE), s = __atomic_load_n(&a->started, __ATOMIC_ACQUIRE);
        if (s != f || go_to_sleep(s)) stub_wake();
        else { asleep = 1; }
    }
    if (lost_after_round()) { printf("shader-activity-protocol: FAILED: start-up\n"); failures++; }
    else printf("shader-activity-protocol: start-up: compiles before wake was published woke nobody; asleep after\n");

    /* 2. the protocol as the overlay does it */
    lost = rounds(n, 4);
    printf("shader-activity-protocol: %d rounds of 4 threads x %d compiles: %d lost wakes, %lu wakes, started %llu finished %llu\n",
           n, per_round, lost, wakes, (unsigned long long)a->started, (unsigned long long)a->finished);
    if (lost || a->started != a->finished) failures++;

    /* 3. the first order, for information */
    literal_order = 1;
    lost = rounds(n / 2, 4);
    printf("shader-activity-protocol: (for information) basis read after the idle decision: %d lost wakes in %d rounds\n",
           lost, n / 2);

    pthread_mutex_lock(&lock); quit = 1; pthread_cond_signal(&cond); pthread_mutex_unlock(&lock);
    pthread_join(cons, NULL);
    printf(failures ? "shader-activity-protocol: FAILED\n" : "shader-activity-protocol: ok\n");
    return failures != 0;
}
