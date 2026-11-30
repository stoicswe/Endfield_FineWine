/* The Mac half of the test of the overlay shown while shaders compile
 * (patches/runtime/0098, dlls/winemac.drv/cocoa_shaderoverlay.m).
 *
 * A library put into tests/runtime/shader-overlay.c's process with DYLD_INSERT_LIBRARIES. It
 * counts compiles into win32u.so's finewine_shader_activity block with the very functions a
 * graphics layer uses (include/wine/finewine_shader_activity.h), from several threads, and
 * looks at the overlay from inside the process (on the main thread) and from the window
 * server (CGWindowListCopyWindowInfo). It does nothing in any other process: it acts only when
 * FW_OVERLAY_TEST_REPORT is set and the process was started for shader-overlay.exe.
 *
 * Environment:
 *   FW_OVERLAY_TEST_REPORT  file to write the results to (one "shader-overlay: ..." per line,
 *                           the last one "shader-overlay: ok" or "shader-overlay: FAILED n")
 *   FW_OVERLAY_TEST_DONE    file to create when finished (the Windows half waits for it)
 *   FW_OVERLAY_TEST_MODE    "window" (default) or "console"
 *   FW_OVERLAY_TEST_MATERIAL  "glass" or "visualeffect": the material expected (default:
 *                           glass on macOS 26 and later); see FINEWINE_TEST_OVERLAY_FALLBACK_MATERIAL
 *   FW_OVERLAY_TEST_SHOT    if set, a file to save a picture of the window's top right corner
 *                           to while the overlay is up (screencapture -R; needs the screen
 *                           recording permission of whatever started the test)
 *
 * What a window run checks:
 *   - nothing is shown before the first compile;
 *   - during a burst (4 threads, 20 compiles each, 60 ms each, 80 queued): the overlay is on
 *     screen as a child of the program's window, in its top right corner, with the expected
 *     material, "Compiling shaders… N (M waiting)", ignoring the mouse, never key;
 *   - 0.4 s after the burst: still shown, "Compiling shaders… 80" and nothing waiting;
 *   - it is gone between 1.5 and 3.0 s after the last compile;
 *   - a single compile after that wakes it again (the sleep and wake protocol), and it goes again;
 *   - the app in front and this app's key window are the same before and after.
 * A console run: compiles are counted, and no overlay window exists or is on screen.
 *
 * Build: clang -dynamiclib -fobjc-arc -framework AppKit -I<wine source>/include
 *              -o shader-overlay-driver.dylib shader-overlay-driver.m */
#import <AppKit/AppKit.h>
#include <crt_externs.h>
#include <objc/runtime.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "wine/finewine_shader_activity.h"

static FILE *report;
static int failures;
static const char *mode = "window";
static const char *want_material;
static double t0;
static double max_probe_latency;   /* how long the main thread took to answer, at most */

static double now(void) { return [[NSProcessInfo processInfo] systemUptime]; }

static void say(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(report, "shader-overlay: [%5.2f] ", now() - t0);
    vfprintf(report, fmt, ap);
    fputc('\n', report);
    fflush(report);
    va_end(ap);
}

static void check(int ok, const char *fmt, ...)
{
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (!ok) failures++;
    say("%s %s", ok ? "ok:" : "FAILED:", buf);
}

struct probe
{
    int has_app, panel_exists, visible, key, can_key, ignores_mouse, child_of_wine, on_screen;
    double alpha, ws_alpha;
    long panel_number, parent_number, panel_level, parent_level;
    char material[64], text[160], key_class[64];
    NSRect frame, parent_content;
    pid_t front_pid;
    int app_active, wine_windows_visible;
};

static NSString *find_text(NSView *view)
{
    if ([view isKindOfClass:[NSTextField class]]) return [(NSTextField *)view stringValue];
    for (NSView *sub in [view subviews])
    {
        NSString *s = find_text(sub);
        if (s) return s;
    }
    return nil;
}

static void probe_main(struct probe *p)
{
    Class panel_class = NSClassFromString(@"FWShaderOverlayPanel");
    Class wine_class = NSClassFromString(@"WineWindow");
    NSWindow *panel = nil;

    memset(p, 0, sizeof(*p));
    p->front_pid = [[[NSWorkspace sharedWorkspace] frontmostApplication] processIdentifier];
    if (!NSApp) return;
    p->has_app = 1;
    p->app_active = [NSApp isActive];
    if ([NSApp keyWindow]) snprintf(p->key_class, sizeof(p->key_class), "%s", class_getName([[NSApp keyWindow] class]));
    for (NSWindow *w in [NSApp windows])
    {
        if (panel_class && [w isKindOfClass:panel_class]) panel = w;
        else if (wine_class && [w isKindOfClass:wine_class] && [w isVisible]) p->wine_windows_visible++;
    }
    if (!panel) return;
    p->panel_exists = 1;
    p->visible = [panel isVisible];
    p->key = [panel isKeyWindow];
    p->can_key = [panel canBecomeKeyWindow];
    p->ignores_mouse = [panel ignoresMouseEvents];
    p->alpha = [panel alphaValue];
    p->frame = [panel frame];
    p->panel_number = [panel windowNumber];
    p->panel_level = [panel level];
    snprintf(p->material, sizeof(p->material), "%s", class_getName([[panel contentView] class]));
    snprintf(p->text, sizeof(p->text), "%s", [find_text([panel contentView]) UTF8String] ?: "");
    if ([panel parentWindow])
    {
        NSWindow *parent = [panel parentWindow];
        p->child_of_wine = wine_class && [parent isKindOfClass:wine_class];
        p->parent_number = [parent windowNumber];
        p->parent_level = [parent level];
        p->parent_content = [parent contentRectForFrameRect:[parent frame]];
    }
    if (p->panel_number > 0)
    {
        NSArray *info = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,
                                                                     (CGWindowID)p->panel_number));
        for (NSDictionary *d in info)
            if ([d[(id)kCGWindowNumber] longValue] == p->panel_number)
            {
                p->on_screen = [d[(id)kCGWindowIsOnscreen] boolValue];
                p->ws_alpha = [d[(id)kCGWindowAlpha] doubleValue];
            }
    }
}

/* Runs probe_main on the main thread, in the common modes (where Cocoa runs), and waits. */
static int probe(struct probe *p)
{
    double asked = now();
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block struct probe result;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        @autoreleasepool { probe_main(&result); }
        dispatch_semaphore_signal(sem);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)))
    {
        say("the main thread did not answer within 3 s");
        memset(p, 0, sizeof(*p));
        return 0;
    }
    *p = result;
    {
        double took = now() - asked;
        if (took > max_probe_latency) max_probe_latency = took;
    }
    return 1;
}

static int shown(const struct probe *p) { return p->visible && p->on_screen; }

static void describe(const char *when, const struct probe *p)
{
    say("%s: panel %s, visible %d, window server on screen %d alpha %.2f, alpha %.2f, material %s, text \"%s\", "
        "key %d, ignores mouse %d, parent %ld (Wine window %d), frame %.0f,%.0f %.0fx%.0f, parent content %.0f,%.0f %.0fx%.0f, "
        "levels %ld/%ld, front app pid %d, app active %d",
        when, p->panel_exists ? "exists" : "none", p->visible, p->on_screen, p->ws_alpha, p->alpha, p->material, p->text,
        p->key, p->ignores_mouse, p->parent_number, p->child_of_wine, p->frame.origin.x, p->frame.origin.y,
        p->frame.size.width, p->frame.size.height, p->parent_content.origin.x, p->parent_content.origin.y,
        p->parent_content.size.width, p->parent_content.size.height, p->panel_level, p->parent_level,
        (int)p->front_pid, p->app_active);
}

struct worker { int count; useconds_t each; };

static void *compile_thread(void *arg)
{
    struct worker *w = arg;
    for (int i = 0; i < w->count; i++)
    {
        struct finewine_shader_activity *t;
        finewine_shader_queue_add(-1);
        t = finewine_shader_compile_begin();
        usleep(w->each);
        finewine_shader_compile_end(t);
    }
    return NULL;
}

static void burst(int threads, int count, useconds_t each, int queue)
{
    pthread_t tid[16];
    struct worker w = { count, each };
    if (queue) finewine_shader_queue_add(threads * count);
    for (int i = 0; i < threads; i++) pthread_create(&tid[i], NULL, compile_thread, &w);
    for (int i = 0; i < threads; i++) pthread_join(tid[i], NULL);
}

struct burst_args { int threads, count, queue; useconds_t each; volatile int finished; double end; };
static void *burst_thread(void *arg)
{
    struct burst_args *b = arg;
    burst(b->threads, b->count, b->each, b->queue);
    b->end = now();
    b->finished = 1;
    return NULL;
}

/* Waits for the overlay to go; returns seconds after `since`, or -1. */
static double wait_hidden(double since, double limit, struct probe *p)
{
    while (now() - since < limit)
    {
        probe(p);
        if (!shown(p)) return now() - since;
        usleep(50000);
    }
    return -1;
}

static void maybe_screenshot(const struct probe *p)
{
    const char *shot = getenv("FW_OVERLAY_TEST_SHOT");
    NSRect r = p->parent_content;
    char cmd[1024];
    CGFloat primary;

    if (!shot || !*shot || r.size.width <= 0) return;
    /* the window's top right 360x90 points, in the top-left-origin coordinates screencapture takes */
    primary = NSMaxY([[NSScreen screens][0] frame]);
    snprintf(cmd, sizeof(cmd), "/usr/sbin/screencapture -x -R%d,%d,%d,%d '%s'",
             (int)(NSMaxX(r) - 360), (int)(primary - NSMaxY(r)), 360, 90, shot);
    say("screenshot: %s -> %d", cmd, system(cmd));
}

static void run_window(void)
{
    struct finewine_shader_activity *a = NULL;
    struct probe p, before;
    double start = now(), t_end, hidden;
    struct burst_args b = { 4, 20, 1, 60000, 0, 0 };
    pthread_t tid;
    NSString *glass_class = @"NSGlassEffectView";
    const char *expect = want_material;

    if (!expect) expect = [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){26, 0, 0}]
                          ? "glass" : "visualeffect";

    /* the counter block, Cocoa running (wake set) and the program's window on screen */
    for (;;)
    {
        if (!a) a = dlsym(RTLD_DEFAULT, FINEWINE_SHADER_ACTIVITY_SYMBOL);
        probe(&p);
        if (a && __atomic_load_n(&a->wake, __ATOMIC_ACQUIRE) && p.wine_windows_visible) break;
        if (now() - start > 30)
        {
            check(0, "the window came up (counter block %p, wake %p, visible Wine windows %d)",
                  a, a ? a->wake : NULL, p.wine_windows_visible);
            return;
        }
        usleep(100000);
    }
    check(a->version == FINEWINE_SHADER_ACTIVITY_VERSION && a->size == sizeof(*a),
          "win32u.so exports finewine_shader_activity, version %u size %u", a->version, a->size);
    usleep(1000000);
    probe(&before);
    describe("before any compile", &before);
    check(!shown(&before), "nothing is shown before the first compile");

    pthread_create(&tid, NULL, burst_thread, &b);
    usleep(600000);
    probe(&p);
    describe("during the burst", &p);
    check(shown(&p) && p.alpha > 0.9, "shown during the burst (visible, on screen, alpha %.2f)", p.alpha);
    check(!strcmp(expect, "glass") ? !strcmp(p.material, [glass_class UTF8String]) : !strcmp(p.material, "NSVisualEffectView"),
          "material %s (expected %s)", p.material, expect);
    check(!strncmp(p.text, "Compiling shaders\xe2\x80\xa6 ", 21) && strstr(p.text, "waiting"),
          "text \"%s\" counts and says what is waiting", p.text);
    check(p.child_of_wine, "a child window of the program's window");
    check(!p.key && !p.can_key && p.ignores_mouse, "never key, ignores the mouse");
    check(p.panel_level == p.parent_level, "at the window's level (%ld)", p.panel_level);
    check(NSMaxX(p.frame) <= NSMaxX(p.parent_content) && NSMaxX(p.frame) >= NSMaxX(p.parent_content) - 40 &&
          NSMaxY(p.frame) <= NSMaxY(p.parent_content) && NSMaxY(p.frame) >= NSMaxY(p.parent_content) - 40,
          "in the top right corner of the window's content");
    check(p.front_pid == before.front_pid && p.app_active == before.app_active,
          "the app in front is unchanged (pid %d, this app active %d)", (int)p.front_pid, p.app_active);
    maybe_screenshot(&p);

    while (!b.finished) usleep(10000);
    pthread_join(tid, NULL);
    t_end = b.end;   /* the last compile, not now: the screenshot may have taken a while */
    say("burst done: started %llu finished %llu queued %lld", (unsigned long long)a->started,
        (unsigned long long)a->finished, (long long)a->queued);
    if (now() < t_end + 0.4) usleep((useconds_t)((t_end + 0.4 - now()) * 1e6));
    probe(&p);
    describe("0.4 s after the burst", &p);
    check(shown(&p) && !strcmp(p.text, "Compiling shaders\xe2\x80\xa6 80"), "still shown, \"%s\"", p.text);
    if (now() < t_end + 1.7) usleep((useconds_t)((t_end + 1.7 - now()) * 1e6));   /* idle delay passed, fading */
    probe(&p);
    describe("1.7 s after the burst", &p);
    hidden = wait_hidden(t_end, 6.0, &p);
    check(hidden >= 1.5 && hidden <= 3.0, "gone %.2f s after the last compile (1.5 to 3.0)", hidden);
    describe("after it went", &p);

    usleep(1000000);
    {
        struct finewine_shader_activity *t = finewine_shader_compile_begin();
        double begun = now();
        usleep(20000);
        finewine_shader_compile_end(t);
        usleep(280000);
        probe(&p);
        describe("0.3 s after a single compile", &p);
        check(shown(&p) && !strcmp(p.text, "Compiling shaders\xe2\x80\xa6 81"),
              "a single compile after sleep wakes it: \"%s\"", p.text);
        hidden = wait_hidden(begun, 6.0, &p);
        check(hidden >= 1.5 && hidden <= 3.2, "and it goes again %.2f s later", hidden);
    }
    probe(&p);
    check(p.front_pid == before.front_pid && p.app_active == before.app_active && !strcmp(p.key_class, before.key_class),
          "the app in front, this app's activity and key window are as before (pid %d, active %d, key \"%s\")",
          (int)p.front_pid, p.app_active, p.key_class);
}

static void run_console(void)
{
    struct finewine_shader_activity *a;
    struct probe p;

    usleep(2000000);
    a = dlsym(RTLD_DEFAULT, FINEWINE_SHADER_ACTIVITY_SYMBOL);
    say("console: counter block %s, wake %s, NSApp %s", a ? "present" : "absent (win32u.so not loaded)",
        a && a->wake ? "set" : "not set", NSApp ? "exists" : "none");
    burst(2, 10, 50000, 1);
    usleep(300000);
    probe(&p);
    describe("console, after 20 compiles", &p);
    check(!p.panel_exists || !shown(&p), "no overlay for a console program");
    if (a) check(a->finished >= 20, "the compiles were counted (finished %llu)", (unsigned long long)a->finished);
}

static void *driver(void *arg)
{
    @autoreleasepool
    {
        if (!strcmp(mode, "console")) run_console();
        else run_window();
        say("the main thread answered within %.0f ms at most", max_probe_latency * 1000);
        say(failures ? "FAILED %d" : "ok", failures);
        fclose(report);
        if (getenv("FW_OVERLAY_TEST_DONE"))
        {
            FILE *f = fopen(getenv("FW_OVERLAY_TEST_DONE"), "w");
            if (f) fclose(f);
        }
    }
    return NULL;
}

static void start_driver(CFRunLoopTimerRef timer, void *info)
{
    pthread_t tid;
    pthread_create(&tid, NULL, driver, NULL);
    pthread_detach(tid);
}

__attribute__((constructor)) static void init(void)
{
    const char *path = getenv("FW_OVERLAY_TEST_REPORT");
    char **argv = *_NSGetArgv();
    int argc = *_NSGetArgc(), mine = 0;
    CFRunLoopTimerRef timer;

    if (!path) return;
    for (int i = 0; i < argc; i++) if (argv[i] && strstr(argv[i], "shader-overlay")) mine = 1;
    if (!mine) return;
    if (getenv("FW_OVERLAY_TEST_MODE")) mode = getenv("FW_OVERLAY_TEST_MODE");
    want_material = getenv("FW_OVERLAY_TEST_MATERIAL");
    if (!(report = fopen(path, "a"))) return;
    t0 = now();
    /* Start once Wine is up: the main thread runs its run loop from then on (Wine's own, then
     * Cocoa's). Nothing is made here, before Wine has set up its address space. */
    timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 1.5, 0, 0, 0, start_driver, NULL);
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopCommonModes);
}
