//
//  SFOverlayManager.m
//  AudioRecorderSoundEffects
//

#import "SFOverlayManager.h"

static __weak UIView *SFOverlayContentView;
static UIWindow *SFOverlayCreatedWindow;

@implementation SFOverlayManager

+ (UIWindow *)presentationWindow {
    if (![NSThread isMainThread]) {
        return nil;
    }

    UIWindow *fallback = nil;
    id activeSceneObject = nil;

    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            UISceneActivationState state = windowScene.activationState;
            if (state != UISceneActivationStateForegroundActive &&
                state != UISceneActivationStateForegroundInactive) {
                continue;
            }
            if (!activeSceneObject) {
                activeSceneObject = windowScene;
            }
            for (UIWindow *window in windowScene.windows) {
                if (window.hidden || window.alpha <= 0.01) {
                    continue;
                }
                // Never use our own high-level floating button window as host.
                if (window.windowLevel > UIWindowLevelAlert) {
                    continue;
                }
                if (window.isKeyWindow) {
                    return window;
                }
                if (!fallback) {
                    fallback = window;
                }
            }
        }
    }

    if (!fallback) {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if (window.hidden || window.alpha <= 0.01) {
                continue;
            }
            if (window.windowLevel > UIWindowLevelAlert) {
                continue;
            }
            if (window.isKeyWindow) {
                return window;
            }
            if (!fallback) {
                fallback = window;
            }
        }
    }
    if (fallback) {
        return fallback;
    }

    if (SFOverlayCreatedWindow) {
        return SFOverlayCreatedWindow;
    }

    UIWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        if (!activeSceneObject) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if ([scene isKindOfClass:[UIWindowScene class]]) {
                    activeSceneObject = scene;
                    break;
                }
            }
        }
        if (activeSceneObject) {
            window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)activeSceneObject];
        }
    }
    if (!window) {
        window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    }
    window.windowLevel = UIWindowLevelAlert + 50.0;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.opaque = NO;
    window.rootViewController = root;
    window.hidden = NO;
    [window makeKeyAndVisible];
    SFOverlayCreatedWindow = window;
    return window;
}

+ (void)showContentView:(UIView *)contentView {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showContentView:contentView];
        });
        return;
    }
    if (!contentView) {
        return;
    }

    UIWindow *window = [self presentationWindow];
    if (!window) {
        return;
    }
    if (window == SFOverlayCreatedWindow) {
        window.hidden = NO;
    }

    UIView *previous = SFOverlayContentView;
    if (previous && previous != contentView) {
        [previous removeFromSuperview];
    }

    contentView.frame = window.bounds;
    contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                   UIViewAutoresizingFlexibleHeight;
    SFOverlayContentView = contentView;
    [window addSubview:contentView];

    contentView.alpha = 0.0;
    [UIView animateWithDuration:0.16 animations:^{
        contentView.alpha = 1.0;
    }];
}

+ (void)close {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self close];
        });
        return;
    }
    UIView *content = SFOverlayContentView;
    SFOverlayContentView = nil;
    if (!content) {
        if (SFOverlayCreatedWindow) {
            SFOverlayCreatedWindow.hidden = YES;
        }
        return;
    }
    [UIView animateWithDuration:0.14 animations:^{
        content.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [content removeFromSuperview];
        if (!SFOverlayContentView && SFOverlayCreatedWindow) {
            SFOverlayCreatedWindow.hidden = YES;
        }
    }];
}

+ (BOOL)isOpen {
    return SFOverlayContentView != nil;
}

@end
