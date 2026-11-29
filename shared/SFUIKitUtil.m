//
//  SFUIKitUtil.m
//  AudioRecorderSoundEffects
//

#import "SFUIKitUtil.h"

static void SFCollectWindows(NSMutableArray<UIWindow *> *windows) {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            [windows addObjectsFromArray:windowScene.windows];
        }
    }
}

UIWindow *SFCurrentKeyWindow(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    SFCollectWindows(windows);
    if (windows.count == 0) {
        [windows addObjectsFromArray:UIApplication.sharedApplication.windows];
    }

    UIWindow *bestNormal = nil;
    UIWindow *visible = nil;
    for (UIWindow *window in windows) {
        if (window.hidden || window.alpha <= 0.01) {
            continue;
        }
        // Skip overlay windows such as the floating "音效" button window.
        if (window.windowLevel > UIWindowLevelNormal + 1.0) {
            continue;
        }
        if (window.isKeyWindow) {
            return window;
        }
        if (!visible) {
            visible = window;
        }
        if (!bestNormal && window.windowLevel <= UIWindowLevelNormal) {
            bestNormal = window;
        }
    }
    if (bestNormal) {
        return bestNormal;
    }
    if (visible) {
        return visible;
    }
    if (UIApplication.sharedApplication.keyWindow) {
        return UIApplication.sharedApplication.keyWindow;
    }
    return windows.firstObject;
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
