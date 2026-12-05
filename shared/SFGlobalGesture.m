//
//  SFGlobalGesture.m
//  AudioRecorderSoundEffects
//

#import "SFGlobalGesture.h"
#import "SFEffectsMenu.h"
#import "SFMeterHUD.h"
#import "SFOverlayManager.h"
#import "SFLog.h"

@interface SFGlobalGesture () <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UILongPressGestureRecognizer *recognizer;
@property (nonatomic, weak) UIView *hostView;
@end

@implementation SFGlobalGesture

+ (instancetype)shared {
    static SFGlobalGesture *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[SFGlobalGesture alloc] init];
    });
    return shared;
}

+ (void)start {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[self shared] installOnCurrentHost];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self
                   selector:@selector(hostChanged:)
                       name:UIWindowDidBecomeKeyNotification
                     object:nil];
        [center addObserver:self
                   selector:@selector(hostChanged:)
                       name:UIApplicationDidBecomeActiveNotification
                     object:nil];
        [center addObserver:self
                   selector:@selector(hostChanged:)
                       name:UIWindowDidResignKeyNotification
                     object:nil];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[self shared] installOnCurrentHost];
    });
}

+ (void)hostChanged:(__unused NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[self shared] installOnCurrentHost];
    });
}

- (void)installOnCurrentHost {
    UIView *host = [SFOverlayManager hostView];
    if (!host) {
        return;
    }
    if (self.recognizer && self.recognizer.view == host) {
        return;
    }
    if (self.recognizer) {
        [self.recognizer.view removeGestureRecognizer:self.recognizer];
        self.recognizer = nil;
    }
    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handleLongPress:)];
    press.minimumPressDuration = 0.6;
    press.allowableMovement = 12.0;
    press.cancelsTouchesInView = NO;
    press.delaysTouchesBegan = NO;
    press.delaysTouchesEnded = NO;
    press.delegate = self;
    [host addGestureRecognizer:press];
    self.recognizer = press;
    self.hostView = host;
    SFLog(@"global long-press installed on %@", NSStringFromClass(host.class));
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) {
        return;
    }
    if ([SFOverlayManager isOpen]) {
        return;
    }
    SFLog(@"global long press -> effects panel");
    [SFEffectsMenu toggleWithBufferEditHandler:nil];
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([SFOverlayManager isOpen]) {
        return NO;
    }
    UIView *limit = gestureRecognizer.view;
    for (UIView *view = touch.view; view; view = view.superview) {
        // Never steal touches from buttons/switches (including our own menu
        // and floating button).
        if ([view isKindOfClass:[UIControl class]]) {
            return NO;
        }
        // The HUD owns its drag/tap gestures; never let the global long-press
        // compete with them (that also prevented dragging near the top edge).
        if ([view isKindOfClass:[SFMeterHUD class]]) {
            return NO;
        }
        if (view == limit) {
            break;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    // A host pan/swipe means the user is scrolling the feed, not summoning
    // the panel: let the host win so navigation stays untouched.
    if ([other isKindOfClass:[UIPanGestureRecognizer class]] ||
        [other isKindOfClass:[UISwipeGestureRecognizer class]]) {
        return NO;
    }
    return YES;
}

@end
