/* FineWine: checks the "game windows type in English" logic of runtime patch 0142
 * (dlls/winemac.drv/cocoa_app.m) against a fake input-source system, so the Mac's real input
 * sources are never touched. Run tests/winemac/run-game-input-source.sh, which takes the code
 * from the patched Wine tree (block.inc) and builds this with AddressSanitizer.
 */
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include <errno.h>
#include <signal.h>
#define TRACE(...) do { if (verbose) printf("  trace: " __VA_ARGS__); } while (0)
#define WARN(...) do { if (verbose) printf("  warn: " __VA_ARGS__); } while (0)
static int verbose;

/* ---- fake input sources: dictionaries with the TIS properties the code reads ---- */
static NSMutableArray *installed;          /* every source */
static NSDictionary *current;              /* selected source */
static NSDictionary *lastASCII;            /* what TISCopyCurrentASCIICapableKeyboardLayoutInputSource gives */
static int selects;

static NSDictionary *src(NSString *sid, CFStringRef type, BOOL ascii, BOOL enabled, NSString *mode, NSString *layoutID)
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"id"] = sid; d[@"type"] = (NSString *)type; d[@"ascii"] = @(ascii); d[@"enabled"] = @(enabled);
    if (mode) d[@"mode"] = mode;
    if (layoutID) d[@"layout"] = layoutID;   /* the layout an input method types with */
    [installed addObject:d];
    return d;
}
static NSDictionary *byID(NSString *sid) { for (NSDictionary *d in installed) if ([d[@"id"] isEqual:sid]) return d; return nil; }

static TISInputSourceRef fake_current(void) { return (TISInputSourceRef)CFRetain(current); }
static TISInputSourceRef fake_ascii(void) { return lastASCII ? (TISInputSourceRef)CFRetain(lastASCII) : NULL; }
static TISInputSourceRef fake_layout(void)
{
    NSDictionary *l = current[@"layout"] ? byID(current[@"layout"]) : ([current[@"type"] isEqual:(NSString *)kTISTypeKeyboardLayout] ? current : nil);
    return l ? (TISInputSourceRef)CFRetain(l) : NULL;
}
static void *fake_get(TISInputSourceRef s, CFStringRef key)
{
    NSDictionary *d = (NSDictionary *)s;
    if (CFEqual(key, kTISPropertyInputSourceID)) return d[@"id"];
    if (CFEqual(key, kTISPropertyInputSourceType)) return d[@"type"];
    if (CFEqual(key, kTISPropertyInputModeID)) return d[@"mode"];
    if (CFEqual(key, kTISPropertyInputSourceIsASCIICapable)) return [d[@"ascii"] boolValue] ? (void *)kCFBooleanTrue : (void *)kCFBooleanFalse;
    if (CFEqual(key, kTISPropertyInputSourceIsEnabled)) return [d[@"enabled"] boolValue] ? (void *)kCFBooleanTrue : (void *)kCFBooleanFalse;
    if (CFEqual(key, kTISPropertyInputSourceIsSelectCapable)) return [d[@"enabled"] boolValue] ? (void *)kCFBooleanTrue : (void *)kCFBooleanFalse;
    return NULL;
}
static OSStatus fake_select(TISInputSourceRef s)
{
    if (![((NSDictionary *)s)[@"enabled"] boolValue]) return paramErr;
    current = (NSDictionary *)s; selects++;
    return noErr;
}
static CFArrayRef fake_list(CFDictionaryRef props, Boolean all)
{
    NSDictionary *want = (NSDictionary *)props;
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *d in installed)
    {
        if (!all && (![d[@"enabled"] boolValue] || d[@"listedOnlyWithAll"])) continue;
        if (want[(NSString *)kTISPropertyInputSourceID] && ![d[@"id"] isEqual:want[(NSString *)kTISPropertyInputSourceID]]) continue;
        if (want[(NSString *)kTISPropertyInputModeID] && ![d[@"mode"] isEqual:want[(NSString *)kTISPropertyInputModeID]]) continue;
        [a addObject:d];
    }
    return (CFArrayRef)CFRetain(a);
}
static CFArrayRef fake_ascii_list(void)
{
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *d in installed) if ([d[@"ascii"] boolValue]) [a addObject:d];
    return (CFArrayRef)CFRetain(a);
}
#define TISCopyCurrentKeyboardInputSource fake_current
#define TISCopyCurrentASCIICapableKeyboardLayoutInputSource fake_ascii
#define TISCopyCurrentKeyboardLayoutInputSource fake_layout
#define TISGetInputSourceProperty fake_get
#define TISSelectInputSource fake_select
#define TISCreateInputSourceList fake_list
#define TISCreateASCIICapableInputSourceList fake_ascii_list

/* ---- fake app and windows ---- */
@interface WineWindow : NSObject @property BOOL gpu; - (BOOL) finewineDrawsWithGPU; @end
@implementation WineWindow - (BOOL) finewineDrawsWithGPU { return self.gpu; } @end
@interface FakeApp : NSObject @property (retain) id keyWindow; @property BOOL isActive; @end
@implementation FakeApp @end
static FakeApp *fakeApp;
#undef NSApp
#define NSApp fakeApp
#define getenv(n) ((const char *)NULL)
#define dispatch_async(q, b) ((void)0)
static int announced;
static void finewine_game_input_source_changed(void);
@interface WineApplicationController : NSObject + (id) sharedController; - (void) keyboardSelectionDidChange:(BOOL)force; @end
@implementation WineApplicationController + (id) sharedController { return [[self new] autorelease]; } - (void) keyboardSelectionDidChange:(BOOL)force { announced++; finewine_game_input_source_changed(); } @end

static bool macdrv_input_source_is_open_ime(TISInputSourceRef input_source);
#include "block.inc"
#include "open_ime.inc"

/* ---- checks ---- */
static int failures, checks;
static void check(NSString *what, BOOL ok)
{
    checks++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", [what UTF8String]);
    if (!ok) failures++;
}
static BOOL recordExists(void) { return [[NSFileManager defaultManager] fileExistsAtPath:finewine_game_input_record_path()]; }
static WineWindow *game, *other;

static void reset(void)
{
    [installed release]; installed = [[NSMutableArray alloc] init];
    current = lastASCII = nil; selects = 0;
    if (finewine_game_input_engaged) finewine_game_input_forget();
    [[NSFileManager defaultManager] removeItemAtPath:finewine_game_input_record_path() error:NULL];
    fakeApp.isActive = YES; fakeApp.keyWindow = other;
    macdrv_finewine_update_game_input_source();
}
static void front(WineWindow *w) { fakeApp.keyWindow = w; macdrv_finewine_update_game_input_source(); }

/* a game comes to the front on `im`, gets `expect` (nil: no switch), leaves, `im` is back */
static void round_trip(NSString *name, NSDictionary *im, NSDictionary *expect)
{
    current = im; selects = 0;
    front(game);
    if (expect)
    {
        check([NSString stringWithFormat:@"%@: game gets %@", name, expect[@"id"]], current == expect);
        front(other);
        check([NSString stringWithFormat:@"%@: back after the game", name], current == im && !recordExists());
    }
    else
    {
        check([NSString stringWithFormat:@"%@: left as it is", name], current == im && selects == 0);
        front(other);
        check([NSString stringWithFormat:@"%@: still as it is after", name], current == im && selects == 0);
    }
}

int main(void)
{
    @autoreleasepool {
    fakeApp = [FakeApp new];
    game = [WineWindow new]; game.gpu = YES;
    other = [WineWindow new];
    installed = [[NSMutableArray alloc] init];

    puts("1. every kind of input method, with ABC enabled");
    reset();
    NSDictionary *abc = src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    lastASCII = abc;
    struct { NSString *name, *sid, *mode; } ims[] = {
        { @"Pinyin (Simplified)", @"com.apple.inputmethod.SCIM.ITABC", @"com.apple.inputmethod.SCIM.ITABC" },
        { @"Shuangpin", @"com.apple.inputmethod.SCIM.Shuangpin", @"com.apple.inputmethod.SCIM.Shuangpin" },
        { @"Wubi", @"com.apple.inputmethod.SCIM.WBX", @"com.apple.inputmethod.SCIM.WBX" },
        { @"Zhuyin (Traditional)", @"com.apple.inputmethod.TCIM.Zhuyin", @"com.apple.inputmethod.TCIM.Zhuyin" },
        { @"Cangjie", @"com.apple.inputmethod.TCIM.Cangjie", @"com.apple.inputmethod.TCIM.Cangjie" },
        { @"Cantonese", @"com.apple.inputmethod.TYIM.Cantonese", @"com.apple.inputmethod.TYIM.Cantonese" },
        { @"Japanese Hiragana", @"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", @"com.apple.inputmethod.Japanese" },
        { @"Japanese Katakana", @"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese.Katakana", @"com.apple.inputmethod.Japanese.Katakana" },
        { @"Korean 2-Set", @"com.apple.inputmethod.Korean.2SetKorean", @"com.apple.inputmethod.Korean.2SetKorean" },
        { @"Vietnamese Telex", @"com.apple.inputmethod.VietnameseIM.VietnameseTelex", @"com.apple.inputmethod.VietnameseTelex" },
        { @"Hindi transliteration", @"com.apple.inputmethod.TransliterationIM.hi", @"com.apple.inputmethod.Transliteration.hi" },
        { @"Sogou (third party)", @"com.sogou.inputmethod.sogou.pinyin", nil },
        { @"WeType (third party)", @"com.tencent.inputmethod.wetype.pinyin", nil },
        { @"Rime (third party)", @"im.rime.inputmethod.Squirrel.Hans", nil },
    };
    for (size_t i = 0; i < sizeof(ims) / sizeof(ims[0]); i++)
    {
        CFStringRef type = ims[i].mode ? kTISTypeKeyboardInputMode : kTISTypeKeyboardInputMethodWithoutModes;
        round_trip(ims[i].name, src(ims[i].sid, type, NO, YES, ims[i].mode, @"com.apple.keylayout.ABC"), abc);
    }

    puts("2. plain keyboard layouts of any language are never switched");
    struct { NSString *name, *sid; BOOL ascii; } layouts[] = {
        { @"U.S.", @"com.apple.keylayout.US", YES }, { @"British", @"com.apple.keylayout.British", YES },
        { @"French AZERTY", @"com.apple.keylayout.French", YES }, { @"German QWERTZ", @"com.apple.keylayout.German", YES },
        { @"Dvorak", @"com.apple.keylayout.Dvorak", YES }, { @"Russian", @"com.apple.keylayout.Russian", NO },
        { @"Greek", @"com.apple.keylayout.Greek", NO }, { @"Arabic", @"com.apple.keylayout.Arabic", NO },
        { @"Hebrew", @"com.apple.keylayout.Hebrew", NO }, { @"Thai", @"com.apple.keylayout.Thai", NO },
        { @"Vietnamese layout", @"com.apple.keylayout.Vietnamese", YES }, { @"Hindi Devanagari layout", @"com.apple.keylayout.Devanagari", NO },
        { @"Ukrainian", @"com.apple.keylayout.Ukrainian", NO }, { @"Persian", @"com.apple.keylayout.Persian", NO },
    };
    for (size_t i = 0; i < sizeof(layouts) / sizeof(layouts[0]); i++)
        round_trip(layouts[i].name, src(layouts[i].sid, kTISTypeKeyboardLayout, layouts[i].ascii, YES, nil, nil), nil);

    puts("3. an input method's own Roman (English) mode types as it is: no switch");
    round_trip(@"Japanese Romaji mode", src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Roman", kTISTypeKeyboardInputMode, YES, YES, @"com.apple.inputmethod.Roman", @"com.apple.keylayout.ABC"), nil);

    puts("4. the English layout the user knows is kept");
    reset();
    NSDictionary *azerty = src(@"com.apple.keylayout.French", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    lastASCII = azerty;
    round_trip(@"French AZERTY + Japanese", src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Japanese", @"com.apple.keylayout.ABC"), azerty);
    reset();
    NSDictionary *qwertz = src(@"com.apple.keylayout.German", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    lastASCII = qwertz;
    round_trip(@"German QWERTZ + Korean", src(@"com.apple.inputmethod.Korean.2SetKorean", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Korean.2SetKorean", nil), qwertz);

    puts("5. fallbacks when the last-used English layout is not enabled");
    reset();
    lastASCII = src(@"com.apple.keylayout.US", kTISTypeKeyboardLayout, YES, NO, nil, nil);   /* not enabled */
    NSDictionary *abc5 = src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    round_trip(@"U.S. disabled, Pinyin types with ABC", src(@"com.apple.inputmethod.SCIM.ITABC", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.SCIM.ITABC", @"com.apple.keylayout.ABC"), abc5);
    reset();
    lastASCII = src(@"com.apple.keylayout.US", kTISTypeKeyboardLayout, YES, NO, nil, nil);
    src(@"com.apple.keylayout.Russian", kTISTypeKeyboardLayout, NO, YES, nil, nil);
    NSDictionary *british = src(@"com.apple.keylayout.British", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    round_trip(@"Russian + British + Korean, U.S. disabled", src(@"com.apple.inputmethod.Korean.2SetKorean", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Korean.2SetKorean", @"com.apple.keylayout.US"), british);
    reset();
    lastASCII = src(@"com.apple.keylayout.US", kTISTypeKeyboardLayout, YES, NO, nil, nil);
    src(@"com.apple.keylayout.Russian", kTISTypeKeyboardLayout, NO, YES, nil, nil);
    NSDictionary *romaji = src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Roman", kTISTypeKeyboardInputMode, YES, YES, @"com.apple.inputmethod.Roman", nil);
    round_trip(@"only Russian + Japanese: Japanese Roman mode", src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Japanese", @"com.apple.keylayout.US"), romaji);
    reset();
    lastASCII = src(@"com.apple.keylayout.US", kTISTypeKeyboardLayout, YES, NO, nil, nil);
    src(@"com.apple.keylayout.Russian", kTISTypeKeyboardLayout, NO, YES, nil, nil);
    round_trip(@"only Russian + Korean: nothing to switch to, nothing happens", src(@"com.apple.inputmethod.Korean.2SetKorean", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Korean.2SetKorean", nil), nil);

    puts("6. restoring an input mode missing from the enabled list");
    reset();
    lastASCII = src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    NSMutableDictionary *hidden = (id)src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", kTISTypeKeyboardInputMode, NO, NO, @"com.apple.inputmethod.Japanese", nil);
    current = hidden; hidden[@"enabled"] = @YES;           /* selected and usable... */
    front(game);
    check(@"hidden mode: game gets ABC", current == lastASCII);
    hidden[@"listedOnlyWithAll"] = @YES;                   /* ...but only listed with all installed sources */
    front(other);
    check(@"hidden mode: restored", current == hidden);

    puts("7. manual switches while a game is in front, any language");
    reset();
    NSDictionary *abc7 = src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    lastASCII = abc7;
    NSDictionary *pinyin = src(@"com.apple.inputmethod.SCIM.ITABC", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.SCIM.ITABC", nil);
    NSDictionary *korean = src(@"com.apple.inputmethod.Korean.2SetKorean", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Korean.2SetKorean", nil);
    NSDictionary *russian = src(@"com.apple.keylayout.Russian", kTISTypeKeyboardLayout, NO, YES, nil, nil);
    current = pinyin; front(game);
    check(@"Pinyin → ABC", current == abc7 && announced > 0);
    current = korean; finewine_game_input_source_changed(); macdrv_finewine_update_game_input_source();
    check(@"user picks Korean in the game: it stands", current == korean);
    current = abc7; finewine_game_input_source_changed();
    front(other);
    check(@"back on ABC by hand, game leaves: original Pinyin", current == pinyin);
    front(game); current = russian; finewine_game_input_source_changed(); front(other);
    check(@"user picks Russian in the game and leaves: Russian stays", current == russian && !recordExists());

    puts("8. Force Quit record");
    reset();
    NSDictionary *abc8 = src(@"com.apple.keylayout.ABC", kTISTypeKeyboardLayout, YES, YES, nil, nil);
    NSDictionary *jp = src(@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", kTISTypeKeyboardInputMode, NO, YES, @"com.apple.inputmethod.Japanese", nil);
    [@{ @"saved" : jp[@"id"], @"selected" : abc8[@"id"], @"pid" : @(999999) } writeToFile:finewine_game_input_record_path() atomically:YES];
    current = abc8; front(other);
    check(@"ended process's Japanese restored", current == jp && !recordExists());

    printf("%d checks, %s\n", checks, failures ? "SOME FAILED" : "all passed");
    return failures != 0;
    }
}
