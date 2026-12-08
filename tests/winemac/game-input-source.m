/* FineWine: checks the "game windows type in English" logic of runtime patch 0142
 * (dlls/winemac.drv/cocoa_app.m) against a fake input-source system, so the Mac's real input
 * sources are never touched. Run tests/winemac/run-game-input-source.sh, which takes the code
 * from the patched Wine tree (block.inc) and builds this with AddressSanitizer.
 */
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include <errno.h>
#include <signal.h>
#define TRACE(...) printf("  trace: " __VA_ARGS__)
#define WARN(...) printf("  warn: " __VA_ARGS__)

/* fake input sources: dictionaries with an ID and a type */
static NSMutableDictionary *srcPinyin, *srcABC, *srcJapanese, *current;
static int selects;
static NSDictionary *mk(NSString *sid, CFStringRef type) { return [@{ @"id" : sid, @"type" : (NSString *)type } mutableCopy]; }
static TISInputSourceRef fake_current(void) { return (TISInputSourceRef)CFRetain(current); }
static TISInputSourceRef fake_ascii(void) { return (TISInputSourceRef)CFRetain(srcABC); }
static void *fake_get(TISInputSourceRef s, CFStringRef key)
{
    NSDictionary *d = (NSDictionary *)s;
    if (CFEqual(key, kTISPropertyInputSourceID)) return d[@"id"];
    if (CFEqual(key, kTISPropertyInputSourceType)) return d[@"type"];
    return NULL;
}
static OSStatus fake_select(TISInputSourceRef s) { current = (NSMutableDictionary *)s; selects++; return noErr; }
static CFArrayRef fake_list(CFDictionaryRef props, Boolean all)
{
    NSString *want = ((NSDictionary *)props)[(NSString *)kTISPropertyInputSourceID];
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *d in @[srcPinyin, srcABC, srcJapanese]) if ([d[@"id"] isEqual:want]) [a addObject:d];
    return (CFArrayRef)CFRetain(a);
}
#define TISCopyCurrentKeyboardInputSource fake_current
#define TISCopyCurrentASCIICapableKeyboardLayoutInputSource fake_ascii
#define TISGetInputSourceProperty fake_get
#define TISSelectInputSource fake_select
#define TISCreateInputSourceList fake_list

/* fake app and windows */
@interface WineWindow : NSObject @property BOOL gpu; - (BOOL) finewineDrawsWithGPU; @end
@implementation WineWindow - (BOOL) finewineDrawsWithGPU { return self.gpu; } @end
@interface FakeApp : NSObject @property (retain) id keyWindow; @property BOOL isActive; @end
@implementation FakeApp @end
static FakeApp *fakeApp;
#undef NSApp
#define NSApp fakeApp
static int envOff;
#define getenv(n) (envOff ? "0" : NULL)
#define dispatch_async(q, b) ((void)0)

static int announced;
static void finewine_game_input_source_changed(void);
@interface WineApplicationController : NSObject + (id) sharedController; - (void) keyboardSelectionDidChange:(BOOL)force; @end
@implementation WineApplicationController + (id) sharedController { return [[self new] autorelease]; } - (void) keyboardSelectionDidChange:(BOOL)force { announced++; finewine_game_input_source_changed(); } @end
#include "block.inc"

static int failures;
static void check(const char *what, BOOL ok) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); if (!ok) failures++; }
static NSString *cur(void) { return current[@"id"]; }
static BOOL recordExists(void) { return [[NSFileManager defaultManager] fileExistsAtPath:finewine_game_input_record_path()]; }

int main(void)
{
    @autoreleasepool {
    srcPinyin = (id)mk(@"com.apple.inputmethod.SCIM.ITABC", kTISTypeKeyboardInputMode);
    srcABC = (id)mk(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout);
    srcJapanese = (id)mk(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", kTISTypeKeyboardInputMode);
    fakeApp = [FakeApp new];
    WineWindow *game = [WineWindow new]; game.gpu = YES;
    WineWindow *other = [WineWindow new];
    [[NSFileManager defaultManager] removeItemAtPath:finewine_game_input_record_path() error:NULL];

    puts("1. Pinyin on, game comes to the front, then leaves");
    current = srcPinyin; fakeApp.isActive = YES; fakeApp.keyWindow = game;
    macdrv_finewine_update_game_input_source();
    check("switched to ABC", [cur() isEqual:@"com.apple.keylayout.ABC"]);
    check("restore record written", recordExists());
    check("Wine threads told at once", announced == 1 && finewine_game_input_engaged);
    macdrv_finewine_update_game_input_source();
    check("second update changes nothing", selects == 1);
    fakeApp.isActive = NO;
    macdrv_finewine_update_game_input_source();
    check("Pinyin back after the game left the front", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"]);
    check("record removed", !recordExists());

    puts("2. user picks Pinyin while the game is in front (chat)");
    fakeApp.isActive = YES; macdrv_finewine_update_game_input_source();
    check("ABC again on return", [cur() isEqual:@"com.apple.keylayout.ABC"]);
    selects = 0;
    current = srcPinyin; finewine_game_input_source_changed();
    macdrv_finewine_update_game_input_source();
    check("user's Pinyin stands while the game stays in front", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"] && selects == 0);
    check("restore plan kept", finewine_game_input_engaged && recordExists());
    fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("leaving on Pinyin: Pinyin stays, plan done", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"] && !recordExists());

    puts("2b. Pinyin for chat, then back to ABC by hand, then the game leaves");
    fakeApp.keyWindow = game; macdrv_finewine_update_game_input_source();
    check("ABC on return", [cur() isEqual:@"com.apple.keylayout.ABC"]);
    current = srcPinyin; finewine_game_input_source_changed();
    current = srcABC; finewine_game_input_source_changed();
    fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("the user's original Pinyin comes back", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"]);

    puts("2c. switch to Japanese in the game, then the game leaves");
    fakeApp.keyWindow = game; macdrv_finewine_update_game_input_source();
    current = srcJapanese; finewine_game_input_source_changed(); fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("Japanese stays", [cur() hasSuffix:@"Japanese"]);

    puts("3. ABC already on");
    current = srcABC; selects = 0; fakeApp.keyWindow = game;
    macdrv_finewine_update_game_input_source();
    check("no switch", selects == 0 && !finewine_game_input_engaged);
    fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("no restore", selects == 0);

    puts("4. non-game window with Pinyin");
    current = srcPinyin; fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("Pinyin kept in the launcher", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"] && selects == 0);

    puts("5. game ends by Force Quit, then another FineWine program becomes active");
    [@{ @"saved" : @"com.apple.inputmethod.SCIM.ITABC", @"selected" : @"com.apple.keylayout.ABC", @"pid" : @(999999) }
        writeToFile:finewine_game_input_record_path() atomically:YES];
    current = srcABC; fakeApp.keyWindow = other; macdrv_finewine_update_game_input_source();
    check("Pinyin restored for the ended process", [cur() isEqual:@"com.apple.inputmethod.SCIM.ITABC"] && !recordExists());
    [@{ @"saved" : @"com.apple.inputmethod.SCIM.ITABC", @"selected" : @"com.apple.keylayout.ABC", @"pid" : @(getppid()) }
        writeToFile:finewine_game_input_record_path() atomically:YES];
    current = srcABC; macdrv_finewine_update_game_input_source();
    check("record of a running process is left alone", [cur() isEqual:@"com.apple.keylayout.ABC"] && recordExists());
    [@{ @"saved" : @"com.apple.inputmethod.SCIM.ITABC", @"selected" : @"com.apple.keylayout.ABC", @"pid" : @(999999) }
        writeToFile:finewine_game_input_record_path() atomically:YES];
    current = srcJapanese; macdrv_finewine_update_game_input_source();
    check("user moved on since: their source kept, stale record dropped", [cur() hasSuffix:@"Japanese"] && !recordExists());

    puts("6. turned off");
    envOff = 1;
    current = srcPinyin; fakeApp.keyWindow = game;
    BOOL wasEnabled = finewine_game_input_enabled();
    check("(setting read once per process, as designed)", wasEnabled);

    printf("%s\n", failures ? "SOME FAILED" : "all passed");
    return failures != 0;
    }
}
