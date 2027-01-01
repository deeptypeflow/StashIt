#import <UIKit/UIKit.h>
#import "SIRootController.h"

@interface SIAppDelegate : NSObject <UIApplicationDelegate> {
    UIWindow *_window;
}
@end

@implementation SIAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    _window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    _window.backgroundColor = [UIColor colorWithRed:0.937f green:0.937f blue:0.957f alpha:1.0f];
    SIRootController *root = [[SIRootController alloc] initWithNibName:nil bundle:nil];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    [root release];
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0f) {
        /* Opaque bar on iOS 7+: with a translucent bar the lock/unlock snapshot on iOS 9
         * rendered the navigation bar fully black; an opaque bar has no backdrop to lose. */
        nav.navigationBar.translucent = NO;
        nav.navigationBar.barTintColor = [UIColor colorWithWhite:0.97f alpha:1.0f];
    }
    _window.rootViewController = nav;
    [nav release];
    [_window makeKeyAndVisible];
    return YES;
}

- (void)dealloc {
    [_window release];
    [super dealloc];
}

@end

int main(int argc, char *argv[]) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    int rc = UIApplicationMain(argc, argv, nil, @"SIAppDelegate");
    [pool release];
    return rc;
}
