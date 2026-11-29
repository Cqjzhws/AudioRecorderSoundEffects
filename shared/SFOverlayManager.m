//
//  SFOverlayManager.m
//  AudioRecorderSoundEffects
//

#import "SFOverlayManager.h"
#import "SFAuditionEngine.h"

static __weak UIView *SFOverlayContentView;
static UIWindow *SFOverlayCreatedWindow;

@interface SFOverlayManager ()
+ (void)refreshCreatedWindowFrame;
@end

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
        [self refreshCreatedWindowFrame];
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
    CGRect windowFrame = UIScreen.mainScreen.bounds;
    if (@available(iOS 13.0, *)) {
        if (activeSceneObject) {
            CGRect sceneBounds = ((UIWindowScene *)activeSceneObject).coordinateSpace.bounds;
            if (!CGRectIsEmpty(sceneBounds)) {
                windowFrame = sceneBounds;
            }
        }
    }
    window.frame = windowFrame;
    window.windowLevel = UIWindowLevelAlert + 50.0;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.opaque = NO;
    window.rootViewController = root;
    root.view.frame = window.bounds;
    window.hidden = NO;
    [window makeKeyAndVisible];
    SFOverlayCreatedWindow = window;
    return window;
}

+ (void)refreshCreatedWindowFrame {
    UIWindow *window = SFOverlayCreatedWindow;
    if (!window) {
        return;
    }
    CGRect frame = UIScreen.mainScreen.bounds;
    if (@available(iOS 13.0, *)) {
        if (window.windowScene) {
            CGRect sceneBounds = window.windowScene.coordinateSpace.bounds;
            if (!CGRectIsEmpty(sceneBounds)) {
                frame = sceneBounds;
            }
        }
    }
    if (!CGRectEqualToRect(window.frame, frame)) {
        window.frame = frame;
    }
    window.rootViewController.view.frame = window.bounds;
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
        [self refreshCreatedWindowFrame];
        window.hidden = NO;
    }

    UIView *previous = SFOverlayContentView;
    if (previous && previous != contentView) {
        [previous removeFromSuperview];
    }

    CGRect contentBounds = window.bounds;
    if (CGRectIsEmpty(contentBounds)) {
        contentBounds = UIScreen.mainScreen.bounds;
        window.frame = contentBounds;
    }
    contentView.frame = contentBounds;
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
    [[SFAuditionEngine sharedEngine] pause];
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
