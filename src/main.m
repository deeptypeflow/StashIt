#import <UIKit/UIKit.h>
#import "SIRootController.h"

@interface SIAppDelegate : NSObject <UIApplicationDelegate> {
    UIWindow *_window;
}
@end

@implementation SIAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    _window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    SIRootController *root = [[SIRootController alloc] initWithNibName:nil bundle:nil];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    [root release];
    if ([nav.navigationBar respondsToSelector:@selector(setTitleTextAttributes:)]) {
        /* keep default iOS 5/6 look */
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
