//
//  SFOverlayManager.m
//  AudioRecorderSoundEffects
//

#import "SFOverlayManager.h"
#import "SFLog.h"

static __weak UIView *SFOverlayContentView;
static __weak UIView *SFFloatingButtonView;
static __weak UIView *SFCurrentHostView;

@implementation SFOverlayManager

+ (NSArray<UIWindow *> *)allWindows {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
            }
        }
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (![windows containsObject:window]) {
            [windows addObject:window];
        }
    }
    return windows;
}

+ (UIWindow *)sceneKeyWindow {
    if (@available(iOS 13.0, *)) {
        NSArray<NSNumber *> *states = @[
            @(UISceneActivationStateForegroundActive),
            @(UISceneActivationStateForegroundInactive)
        ];
        for (NSNumber *stateNumber in states) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:[UIWindowScene class]]) {
                    continue;
                }
                UIWindowScene *windowScene = (UIWindowScene *)scene;
                if (windowScene.activationState != stateNumber.integerValue) {
                    continue;
                }
                for (UIWindow *window in windowScene.windows) {
                    if (window.isKeyWindow && !window.hidden && window.alpha > 0.01) {
                        return window;
                    }
                }
            }
        }
    }
    return nil;
}

// Log only when the resolved host actually changes. hostView is polled at
// 25 Hz by the HUD, so logging every call wrote hundreds of MB to disk and
// stalled the main thread long enough to glitch audio.
static void SFLogHostChange(UIView *view) {
    static __weak UIView *lastView;
    static NSString *lastDesc;
    if (!view) {
        return;
    }
    NSString *desc = [NSString stringWithFormat:@"%@ level=%.1f bounds=%@",
                      NSStringFromClass(view.class),
                      [view isKindOfClass:[UIWindow class]]
                          ? ((UIWindow *)view).windowLevel : 0.0,
                      NSStringFromCGRect(view.bounds)];
    if (lastView == view && [lastDesc isEqualToString:desc]) {
        return;
    }
    lastView = view;
    lastDesc = desc;
    SFLog(@"host: %@", desc);
}

+ (UIView *)hostView {
    if (![NSThread isMainThread]) {
        SFLog(@"hostView called off main thread");
        return nil;
    }

    UIWindow *keyWindow = [self sceneKeyWindow];
    if (keyWindow) {
        SFLogHostChange(keyWindow);
        return keyWindow;
    }

    UIWindow *appKeyWindow = UIApplication.sharedApplication.keyWindow;
    if (appKeyWindow && !appKeyWindow.hidden && appKeyWindow.alpha > 0.01) {
        SFLogHostChange(appKeyWindow);
        return appKeyWindow;
    }

    for (UIWindow *window in [self allWindows]) {
        if (!window.hidden && window.alpha > 0.01) {
            SFLogHostChange(window);
            return window;
        }
    }

    for (UIWindow *window in [self allWindows]) {
        if (window.rootViewController.view) {
            SFLog(@"host fallback: rootViewController.view of %@ bounds=%@",
                  NSStringFromClass(window.class),
                  NSStringFromCGRect(window.rootViewController.view.bounds));
            return window.rootViewController.view;
        }
    }

    SFLog(@"host: none found");
    return nil;
}

+ (void)adoptHostIfNeeded:(UIView *)host {
    if (!host || host == SFCurrentHostView) {
        return;
    }
    SFLog(@"host changed: %@ -> %@", NSStringFromClass(SFCurrentHostView.class),
          NSStringFromClass(host.class));
    if (SFOverlayContentView) {
        [SFOverlayContentView removeFromSuperview];
        SFOverlayContentView = nil;
    }
    SFCurrentHostView = host;
}

+ (void)registerFloatingButton:(UIView *)button {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self registerFloatingButton:button];
        });
        return;
    }
    if (!button) {
        return;
    }
    SFFloatingButtonView = button;
    UIView *host = [self hostView];
    if (!host) {
        SFLog(@"button attach failed: no host view");
        return;
    }
    [self adoptHostIfNeeded:host];

    if (button.superview != host) {
        [button removeFromSuperview];
        [host addSubview:button];
    }
    [host bringSubviewToFront:button];
    SFLog(@"button attached to %@ frame=%@", NSStringFromClass(host.class),
          NSStringFromCGRect(button.frame));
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

    UIView *host = [self hostView];
    if (!host) {
        SFLog(@"content attach failed: no host view");
        return;
    }
    [self adoptHostIfNeeded:host];
    if (SFFloatingButtonView && SFFloatingButtonView.superview != host) {
        [self registerFloatingButton:SFFloatingButtonView];
    }

    UIView *previous = SFOverlayContentView;
    if (previous && previous != contentView) {
        [previous removeFromSuperview];
    }

    contentView.frame = host.bounds;
    contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                   UIViewAutoresizingFlexibleHeight;
    if (SFFloatingButtonView && SFFloatingButtonView.superview == host) {
        [host insertSubview:contentView belowSubview:SFFloatingButtonView];
    } else {
        [host addSubview:contentView];
    }
    SFOverlayContentView = contentView;
    contentView.alpha = 0.0;
    [UIView animateWithDuration:0.16 animations:^{
        contentView.alpha = 1.0;
    }];
    SFLog(@"content attached to %@ frame=%@", NSStringFromClass(host.class),
          NSStringFromCGRect(contentView.frame));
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
        return;
    }
    SFLog(@"close overlay content %@", NSStringFromClass(content.class));
    [UIView animateWithDuration:0.14 animations:^{
        content.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        [content removeFromSuperview];
    }];
}

+ (BOOL)isOpen {
    return SFOverlayContentView != nil;
}

+ (void)reattachFloatingButton {
    if (SFFloatingButtonView) {
        [self registerFloatingButton:SFFloatingButtonView];
    }
}

@end
