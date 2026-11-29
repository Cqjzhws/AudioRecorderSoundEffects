//
//  SFFloatingWindow.m
//  AudioRecorderSoundEffects
//

#import "SFFloatingWindow.h"
#import "SFEffectsMenu.h"
#import "SFUIKitUtil.h"

@interface SFFloatingWindow ()
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, assign) CGPoint lastPanCenter;
@end

@implementation SFFloatingWindow

+ (instancetype)sharedWindow {
    static SFFloatingWindow *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIWindowScene *windowScene = nil;
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if ([scene isKindOfClass:[UIWindowScene class]]) {
                    windowScene = (UIWindowScene *)scene;
                    break;
                }
            }
        }
        if (windowScene) {
            shared = [[SFFloatingWindow alloc] initWithWindowScene:windowScene];
        } else {
            shared = [[SFFloatingWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        }
        shared.windowLevel = UIWindowLevelAlert + 1;
        shared.backgroundColor = [UIColor clearColor];
        shared.rootViewController = [[UIViewController alloc] init];
        shared.rootViewController.view.backgroundColor = [UIColor clearColor];
    });
    return shared;
}

- (void)showFloatingButton {
    if (!self.floatingButton) {
        CGFloat size = 56.0;
        CGRect screen = UIScreen.mainScreen.bounds;
        self.floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
        self.floatingButton.frame = CGRectMake(CGRectGetWidth(screen) - size - 12.0,
                                               CGRectGetMidY(screen) - size / 2.0,
                                               size, size);
        self.floatingButton.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.92];
        self.floatingButton.layer.cornerRadius = size / 2.0;
        self.floatingButton.layer.borderWidth = 0.5;
        self.floatingButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        self.floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
        self.floatingButton.layer.shadowOpacity = 0.35;
        self.floatingButton.layer.shadowRadius = 6.0;
        self.floatingButton.layer.shadowOffset = CGSizeMake(0, 2);
        [self.floatingButton setTitle:@"音效" forState:UIControlStateNormal];
        [self.floatingButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.floatingButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        [self.floatingButton addTarget:self
                                action:@selector(openEffectsMenu)
                      forControlEvents:UIControlEventTouchUpInside];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self.floatingButton addGestureRecognizer:pan];

        [self addSubview:self.floatingButton];
    }
    self.floatingButton.hidden = NO;
    self.hidden = NO;
}

- (void)hideFloatingButton {
    self.floatingButton.hidden = YES;
    self.hidden = YES;
}

- (void)openEffectsMenu {
    [SFEffectsMenu presentFromViewController:SFCurrentTopViewController()
                           bufferEditHandler:nil];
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
