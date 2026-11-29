//
//  SFFloatingWindow.m
//  AudioRecorderSoundEffects
//

#import "SFFloatingWindow.h"
#import "SFEffectsMenu.h"
#import "SFUIKitUtil.h"

@interface SFFloatingWindow ()
@property (nonatomic, strong) UIView *floatingButton;
@property (nonatomic, assign) CGPoint lastPanCenter;
- (void)refreshWindowFrame;
@end

@implementation SFFloatingWindow

+ (instancetype)sharedWindow {
    static SFFloatingWindow *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if ([scene isKindOfClass:[UIWindowScene class]]) {
                    shared = [[SFFloatingWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
                    break;
                }
            }
        }
        if (!shared) {
            shared = [[SFFloatingWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        }
        [shared refreshWindowFrame];
        shared.windowLevel = UIWindowLevelAlert + 100.0;
        shared.backgroundColor = [UIColor clearColor];
        shared.opaque = NO;
        shared.rootViewController = [[UIViewController alloc] init];
        shared.rootViewController.view.backgroundColor = [UIColor clearColor];
        shared.rootViewController.view.opaque = NO;
        shared.rootViewController.view.frame = shared.bounds;
    });
    return shared;
}

- (void)refreshWindowFrame {
    CGRect frame = UIScreen.mainScreen.bounds;
    if (@available(iOS 13.0, *)) {
        if (self.windowScene) {
            CGRect sceneBounds = self.windowScene.coordinateSpace.bounds;
            if (!CGRectIsEmpty(sceneBounds)) {
                frame = sceneBounds;
            }
        }
    }
    if (!CGRectEqualToRect(self.frame, frame)) {
        self.frame = frame;
    }
    self.rootViewController.view.frame = self.bounds;
}

- (void)showFloatingButton {
    [self refreshWindowFrame];
    if (!self.floatingButton) {
        CGFloat size = 56.0;
        CGRect screen = self.bounds;
        UIView *button = [[UIView alloc] initWithFrame:CGRectMake(CGRectGetWidth(screen) - size - 12.0,
                                                                   CGRectGetMidY(screen) - size / 2.0,
                                                                   size, size)];
        button.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.92];
        button.layer.cornerRadius = size / 2.0;
        button.layer.borderWidth = 0.5;
        button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        button.layer.shadowColor = [UIColor blackColor].CGColor;
        button.layer.shadowOpacity = 0.35;
        button.layer.shadowRadius = 6.0;
        button.layer.shadowOffset = CGSizeMake(0, 2);

        UILabel *label = [[UILabel alloc] initWithFrame:button.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.text = @"音效";
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        [button addSubview:label];
        self.floatingButton = button;

        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openEffectsMenu)];
        [button addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.cancelsTouchesInView = NO;
        [button addGestureRecognizer:pan];

        [self addSubview:button];
    } else {
        CGFloat half = self.floatingButton.bounds.size.width / 2.0;
        CGPoint center = self.floatingButton.center;
        center.x = MAX(half + 4.0, MIN(CGRectGetWidth(self.bounds) - half - 4.0, center.x));
        center.y = MAX(half + 4.0, MIN(CGRectGetHeight(self.bounds) - half - 4.0, center.y));
        self.floatingButton.center = center;
    }
    self.floatingButton.hidden = NO;
    self.hidden = NO;
}

- (void)hideFloatingButton {
    self.floatingButton.hidden = YES;
    self.hidden = YES;
}

- (void)openEffectsMenu {
    [SFEffectsMenu toggleWithBufferEditHandler:nil];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.lastPanCenter = self.floatingButton.center;
    }
    CGPoint center = CGPointMake(self.lastPanCenter.x + translation.x,
                                 self.lastPanCenter.y + translation.y);
    CGRect bounds = self.bounds;
    CGFloat half = self.floatingButton.bounds.size.width / 2.0;
    center.x = MAX(half + 4.0, MIN(CGRectGetWidth(bounds) - half - 4.0, center.x));
    center.y = MAX(half + 4.0, MIN(CGRectGetHeight(bounds) - half - 4.0, center.y));
    self.floatingButton.center = center;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}

@end
