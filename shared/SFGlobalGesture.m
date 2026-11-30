//
//  SFGlobalGesture.m
//  AudioRecorderSoundEffects
//

#import "SFGlobalGesture.h"
#import "SFEffectsMenu.h"
#import "SFOverlayManager.h"
#import "SFLog.h"

@interface SFGlobalGesture () <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UITapGestureRecognizer *recognizer;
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
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleDoubleTap:)];
    tap.numberOfTapsRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delegate = self;
    [host addGestureRecognizer:tap];
    self.recognizer = tap;
    self.hostView = host;
    SFLog(@"global double-tap installed on %@", NSStringFromClass(host.class));
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    if ([SFOverlayManager isOpen]) {
        return;
    }
    SFLog(@"global double tap -> effects panel");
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
        if ([view isKindOfClass:[UIControl class]]) {
            return NO;
        }
        for (UIGestureRecognizer *other in view.gestureRecognizers) {
            if (other == gestureRecognizer) {
                continue;
            }
            if ([other isKindOfClass:[UITapGestureRecognizer class]] &&
                ((UITapGestureRecognizer *)other).numberOfTapsRequired >= 2) {
                // The host already owns a double tap here (e.g. like/collect).
                return NO;
            }
        }
        if (view == limit) {
            break;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    if ([other isKindOfClass:[UITapGestureRecognizer class]]) {
        return NO;
    }
    return YES;
}

@end
