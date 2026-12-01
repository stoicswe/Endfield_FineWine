/*
 * FineWine Notifications: posts Windows programs' balloon messages as macOS notifications.
 *
 * macOS only lets an app with a bundle identifier and a matching signature post notifications.
 * Wine's processes are not such apps (explorer.exe, which owns the notification area icons, runs
 * from the plain loader), so the Mac driver hands each balloon to this small app
 * (dlls/winemac.drv/cocoa_shell.m, runtime patch 0108):
 *
 *  - when it is not running, by starting it with the notification in its arguments:
 *      --id <id> --title <t> --subtitle <s> --body <b> [--sound]
 *  - when it is, by the distributed notification "org.finewine.notifications.post", whose
 *    userInfo has the same keys.
 *
 * When a notification is clicked, this posts "org.finewine.notifications.clicked" with the id,
 * and the driver that showed it tells the program (NIN_BALLOONUSERCLICK). macOS asks the user
 * once whether "FineWine" may show notifications. With nothing to do for a minute it quits;
 * clicking an old notification starts it again, and the click is passed on then.
 *
 * Built by scripts/lib/build-notification-helper.sh into
 * <runtime>/lib/wine/aarch64-unix/FineWine Notifications.app.
 */

#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

static NSString* const PostName = @"org.finewine.notifications.post";
static NSString* const ClickedName = @"org.finewine.notifications.clicked";

@interface Notifier : NSObject <NSApplicationDelegate, UNUserNotificationCenterDelegate>
{
    NSMutableArray<NSDictionary*>* pending;   /* waiting for the user's answer to macOS */
    BOOL authorized, asked;
    NSTimer* idle;
}
@end

@implementation Notifier

    - (void) restartIdle
    {
        [idle invalidate];
        idle = [NSTimer scheduledTimerWithTimeInterval:60 repeats:NO block:^(NSTimer* t) {
            [NSApp terminate:nil];
        }];
    }

    - (void) post:(NSDictionary*)info
    {
        UNMutableNotificationContent* content = [[UNMutableNotificationContent alloc] init];
        NSString* title = info[@"title"], *subtitle = info[@"subtitle"], *body = info[@"body"], *ident = info[@"id"];

        if (![ident length]) return;
        content.title = [title length] ? title : (subtitle ?: @"");
        if ([title length] && [subtitle length]) content.subtitle = subtitle;
        content.body = body ?: @"";
        if ([info[@"sound"] boolValue]) content.sound = [UNNotificationSound defaultSound];
        content.userInfo = @{ @"id": ident };
        [[UNUserNotificationCenter currentNotificationCenter]
            addNotificationRequest:[UNNotificationRequest requestWithIdentifier:ident content:content trigger:nil]
             withCompletionHandler:^(NSError* error) {
                if (error) NSLog(@"FineWine Notifications: not shown: %@", error);
            }];
        [self restartIdle];
    }

    - (void) postOrQueue:(NSDictionary*)info
    {
        if (authorized) [self post:info];
        else
        {
            [pending addObject:info];
            [self restartIdle];
        }
    }

    - (void) postReceived:(NSNotification*)note
    {
        if (note.userInfo) [self postOrQueue:note.userInfo];
    }

    - (void) applicationWillFinishLaunching:(NSNotification*)note
    {
        /* before launching ends, so a click that started this app is delivered */
        [UNUserNotificationCenter currentNotificationCenter].delegate = self;
    }

    - (void) applicationDidFinishLaunching:(NSNotification*)note
    {
        NSArray<NSString*>* args = [[NSProcessInfo processInfo] arguments];
        NSMutableDictionary* first = [NSMutableDictionary dictionary];
        NSUInteger i;

        pending = [NSMutableArray array];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(postReceived:)
                                                                name:PostName object:nil
                                                  suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

        for (i = 1; i < [args count]; i++)
        {
            NSString* key = args[i];
            if ([key isEqualToString:@"--sound"]) first[@"sound"] = @YES;
            else if ([key hasPrefix:@"--"] && i + 1 < [args count]) first[[key substringFromIndex:2]] = args[++i];
        }
        if ([first[@"id"] length]) [pending addObject:first];

        [[UNUserNotificationCenter currentNotificationCenter]
            requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                          completionHandler:^(BOOL granted, NSError* error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                authorized = granted;
                asked = YES;
                if (granted) for (NSDictionary* info in pending) [self post:info];
                else NSLog(@"FineWine Notifications: not allowed to show notifications (%@)", error);
                [pending removeAllObjects];
            });
        }];
        [self restartIdle];
    }

    /* shown even while a Windows program is the frontmost app, as a balloon is */
    - (void) userNotificationCenter:(UNUserNotificationCenter*)center
            willPresentNotification:(UNNotification*)notification
              withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler
    {
        completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList |
                          UNNotificationPresentationOptionSound);
    }

    - (void) userNotificationCenter:(UNUserNotificationCenter*)center
     didReceiveNotificationResponse:(UNNotificationResponse*)response
              withCompletionHandler:(void (^)(void))completionHandler
    {
        NSString* ident = response.notification.request.content.userInfo[@"id"];

        if (ident && [response.actionIdentifier isEqualToString:UNNotificationDefaultActionIdentifier])
            [[NSDistributedNotificationCenter defaultCenter] postNotificationName:ClickedName object:nil
                                                                         userInfo:@{ @"id": ident }
                                                               deliverImmediately:YES];
        [self restartIdle];
        completionHandler();
    }

@end

int main(int argc, const char* argv[])
{
    @autoreleasepool
    {
        Notifier* notifier = [[Notifier alloc] init];
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSApp.delegate = notifier;
        [NSApp run];
    }
    return 0;
}
