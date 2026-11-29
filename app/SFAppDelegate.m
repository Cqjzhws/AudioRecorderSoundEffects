//
//  SFAppDelegate.m
//  SoundEffects
//

#import "SFAppDelegate.h"
#import "SFViewController.h"

@implementation SFAppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.backgroundColor = [UIColor blackColor];
    self.window.rootViewController = [[SFViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

@end
