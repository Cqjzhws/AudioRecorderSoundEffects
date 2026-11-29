//
//  SFUIKitUtil.m
//  AudioRecorderSoundEffects
//

#import "SFUIKitUtil.h"

UIWindow *SFCurrentKeyWindow(void) {
    UIWindow *keyWindow = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow) {
                    keyWindow = window;
                    break;
                }
            }
            if (keyWindow) {
                break;
            }
        }
    }
    if (!keyWindow) {
        keyWindow = UIApplication.sharedApplication.keyWindow;
    }
    if (!keyWindow) {
        keyWindow = UIApplication.sharedApplication.windows.firstObject;
    }
    return keyWindow;
}

UIViewController *SFCurrentTopViewController(void) {
    UIViewController *top = SFCurrentKeyWindow().rootViewController;
    if (!top) {
        return nil;
    }
    while (top.presentedViewController &&
           !top.presentedViewController.isBeingDismissed) {
        top = top.presentedViewController;
    }
    if ([top isKindOfClass:[UINavigationController class]]) {
        top = ((UINavigationController *)top).visibleViewController ?: top;
    } else if ([top isKindOfClass:[UITabBarController class]]) {
        top = ((UITabBarController *)top).selectedViewController ?: top;
    }
    return top;
}
