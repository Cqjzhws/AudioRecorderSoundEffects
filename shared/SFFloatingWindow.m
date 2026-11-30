//
//  SFFloatingWindow.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import "SFFloatingWindow.h"
#import "SFEffectsMenu.h"
#import "SFOverlayManager.h"
#import "SFEffectChain.h"
#import "SFLog.h"

static NSString *const SFBuildTag = @"v4.13-1130";
static NSString *const SFFloatingDefaultsSuite = @"com.trae.soundeffects.overlay";
static NSString *const SFFloatingXRatioKey = @"SFButtonXRatio";
static NSString *const SFFloatingYRatioKey = @"SFButtonYRatio";
static const CGFloat SFFloatingEdgeMargin = 8.0;
static const CGFloat SFFloatingButtonSize = 58.0;

/// Button subclass that logs hit-testing so we can see whether the host window
/// actually routes touches to it.
@interface SFFloatingButtonView : UIView
@property (nonatomic, copy) void (^onTouchActivityChanged)(BOOL active);
@end

@implementation SFFloatingButtonView

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.onTouchActivityChanged) {
        self.onTouchActivityChanged(YES);
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (self.onTouchActivityChanged) {
        self.onTouchActivityChanged(NO);
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    if (self.onTouchActivityChanged) {
        self.onTouchActivityChanged(NO);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    static NSTimeInterval lastLogTime = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - lastLogTime > 0.2) {
        lastLogTime = now;
        CGRect windowRect = [self convertRect:self.bounds toView:self.window];
        CGRect hostRect = self.superview ? [self convertRect:self.bounds toView:self.superview] : CGRectZero;
        SFLog(@"hitTest localPoint=%@ bounds=%@ windowRect=%@ hostRect=%@ hit=%@",
              NSStringFromCGPoint(point), NSStringFromCGRect(self.bounds),
              NSStringFromCGRect(windowRect), NSStringFromCGRect(hostRect),
              hit ? NSStringFromClass(hit.class) : @"nil");
    }
    return hit;
}

@end

@interface SFFloatingWindow ()
@property (nonatomic, strong) UIView *floatingButton;
@property (nonatomic, assign) CGPoint lastPanCenter;
@property (nonatomic, assign) CGFloat buttonXRatio;
@property (nonatomic, assign) CGFloat buttonYRatio;
@property (nonatomic, assign) CGSize lastLayoutSize;
@property (nonatomic, assign) BOOL positionLoaded;
@property (nonatomic, assign) NSTimeInterval lastTapTime;
@property (nonatomic, assign) CGPoint lastTapPoint;
@property (nonatomic, strong) NSTimer *keepOnTopTimer;
- (void)installButtonIfNeeded;
- (void)refreshHostAndPosition;
- (void)applySavedPosition;
- (CGRect)safeButtonRectForHost:(UIView *)host;
- (CGPoint)clampCenter:(CGPoint)center half:(CGFloat)half inRect:(CGRect)rect;
@end

@implementation SFFloatingWindow

+ (instancetype)sharedWindow {
    static SFFloatingWindow *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[SFFloatingWindow alloc] init];
        SFLog(@"SFFloatingWindow init build=%@ logPaths=%@",
              SFBuildTag, SFLogFilePaths());
        [[NSNotificationCenter defaultCenter] addObserver:shared
                                                 selector:@selector(hostDidChange:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:shared
                                                 selector:@selector(hostDidChange:)
                                                     name:UIWindowDidBecomeKeyNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:shared
                                                 selector:@selector(hostDidChange:)
                                                     name:UIWindowDidResignKeyNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:shared
                                                 selector:@selector(hostDidChange:)
                                                     name:UIApplicationDidChangeStatusBarOrientationNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:shared
                                                 selector:@selector(hostDidChange:)
                                                     name:UIDeviceOrientationDidChangeNotification
                                                   object:nil];
        shared.keepOnTopTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                                 target:shared
                                                               selector:@selector(keepButtonOnTop)
                                                               userInfo:nil
                                                                repeats:YES];
    });
    return shared;
}

- (void)keepButtonOnTop {
    UIView *host = self.floatingButton.superview;
    if (host && !self.floatingButton.hidden) {
        [host bringSubviewToFront:self.floatingButton];
    }
}

- (void)setButtonActive:(BOOL)active {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(fadeButtonToIdle)
                                               object:nil];
    [UIView animateWithDuration:0.15
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.floatingButton.alpha = active ? 1.0 : 0.35;
    } completion:nil];
}

- (void)scheduleIdleFade {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(fadeButtonToIdle)
                                               object:nil];
    [self performSelector:@selector(fadeButtonToIdle) withObject:nil afterDelay:3.0];
}

- (void)fadeButtonToIdle {
    [UIView animateWithDuration:0.4 animations:^{
        self.floatingButton.alpha = 0.35;
    }];
}

- (void)hostDidChange:(__unused NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshHostAndPosition];
    });
}

- (void)showFloatingButton {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showFloatingButton];
        });
        return;
    }
    [self installButtonIfNeeded];
    [self refreshHostAndPosition];
    self.floatingButton.hidden = NO;
    self.floatingButton.alpha = 0.35;
    static dispatch_once_t onceApply;
    dispatch_once(&onceApply, ^{
        // Push the persisted settings into whichever chain is already alive.
        [SFEffectChain applyAllSettings];
    });
    SFLog(@"showFloatingButton final frame=%@ superview=%@",
          NSStringFromCGRect(self.floatingButton.frame),
          NSStringFromClass(self.floatingButton.superview.class));
}

- (void)hideFloatingButton {
    self.floatingButton.hidden = YES;
}

- (void)installButtonIfNeeded {
    if (self.floatingButton) {
        return;
    }

    SFFloatingButtonView *button =
        [[SFFloatingButtonView alloc] initWithFrame:CGRectMake(0, 0,
                                                               SFFloatingButtonSize,
                                                               SFFloatingButtonSize)];
    button.backgroundColor = [UIColor colorWithWhite:0.16 alpha:0.96];
    button.layer.cornerRadius = SFFloatingButtonSize / 2.0;
    button.layer.borderWidth = 0.5;
    button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.4;
    button.layer.shadowRadius = 5.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);

    UILabel *title = [[UILabel alloc]
        initWithFrame:CGRectMake(0, (SFFloatingButtonSize - 20.0) / 2.0,
                                 SFFloatingButtonSize, 20)];
    title.text = @"音效";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    title.textAlignment = NSTextAlignmentCenter;
    title.userInteractionEnabled = NO;
    [button addSubview:title];

    button.alpha = 0.35;
    __weak typeof(self) weakSelf = self;
    button.onTouchActivityChanged = ^(BOOL active) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf setButtonActive:active];
        if (!active) {
            [strongSelf scheduleIdleFade];
        }
    };

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    tap.numberOfTapsRequired = 1;
    [button addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.cancelsTouchesInView = NO;
    [button addGestureRecognizer:pan];

    self.floatingButton = button;
    [self loadSavedPositionRatios];
    SFLog(@"button created size=%@", NSStringFromCGSize(button.bounds.size));
}

- (void)refreshHostAndPosition {
    if (!self.floatingButton) {
        return;
    }
    UIView *host = [SFOverlayManager hostView];
    if (!host) {
        SFLog(@"refreshHost: no host");
        return;
    }
    [SFOverlayManager registerFloatingButton:self.floatingButton];
    self.lastLayoutSize = host.bounds.size;
    [self applySavedPosition];
    SFLog(@"refreshHost done host=%@ bounds=%@ buttonFrame=%@",
          NSStringFromClass(host.class), NSStringFromCGRect(host.bounds),
          NSStringFromCGRect(self.floatingButton.frame));
}

- (NSUserDefaults *)positionDefaults {
    return [[NSUserDefaults alloc] initWithSuiteName:SFFloatingDefaultsSuite];
}

- (void)loadSavedPositionRatios {
    if (self.positionLoaded) {
        return;
    }
    self.positionLoaded = YES;
    NSUserDefaults *defaults = [self positionDefaults];
    CGFloat xRatio = [defaults doubleForKey:SFFloatingXRatioKey];
    CGFloat yRatio = [defaults doubleForKey:SFFloatingYRatioKey];
    if (xRatio < 0.0 || xRatio > 1.0) {
        xRatio = 1.0;
    }
    if (yRatio < 0.0 || yRatio > 1.0) {
        yRatio = 0.5;
    }
    self.buttonXRatio = xRatio;
    self.buttonYRatio = yRatio;
    SFLog(@"loaded ratios x=%.3f y=%.3f", xRatio, yRatio);
}

- (void)savePositionRatios {
    NSUserDefaults *defaults = [self positionDefaults];
    [defaults setDouble:self.buttonXRatio forKey:SFFloatingXRatioKey];
    [defaults setDouble:self.buttonYRatio forKey:SFFloatingYRatioKey];
    [defaults synchronize];
    SFLog(@"saved ratios x=%.3f y=%.3f", self.buttonXRatio, self.buttonYRatio);
}

- (CGRect)safeButtonRectForHost:(UIView *)host {
    CGRect available = host.bounds;
    if (available.size.width <= 0.0 || available.size.height <= 0.0) {
        available = UIScreen.mainScreen.bounds;
    }
    CGSize screenSize = UIScreen.mainScreen.bounds.size;
    CGFloat shortSide = MIN(screenSize.width, screenSize.height);
    CGFloat longSide = MAX(screenSize.width, screenSize.height);
    if (available.size.width >= available.size.height) {
        available.size.width = MIN(available.size.width, longSide);
        available.size.height = MIN(available.size.height, shortSide);
    } else {
        available.size.width = MIN(available.size.width, shortSide);
        available.size.height = MIN(available.size.height, longSide);
    }
    UIEdgeInsets safeInsets = host.safeAreaInsets;
    CGFloat top = safeInsets.top + SFFloatingEdgeMargin;
    CGFloat left = safeInsets.left + SFFloatingEdgeMargin;
    CGFloat bottom = safeInsets.bottom + SFFloatingEdgeMargin;
    CGFloat right = safeInsets.right + SFFloatingEdgeMargin;
    if (available.size.width - left - right < SFFloatingButtonSize + 16.0 ||
        available.size.height - top - bottom < SFFloatingButtonSize + 16.0) {
        top = left = bottom = right = SFFloatingEdgeMargin;
    }
    CGRect rect = UIEdgeInsetsInsetRect(available, UIEdgeInsetsMake(top, left, bottom, right));
    if (CGRectIsEmpty(rect)) {
        rect = available;
    }
    return rect;
}

- (CGPoint)clampCenter:(CGPoint)center half:(CGFloat)half inRect:(CGRect)rect {
    CGFloat minX = CGRectGetMinX(rect) + half;
    CGFloat maxX = CGRectGetMaxX(rect) - half;
    CGFloat minY = CGRectGetMinY(rect) + half;
    CGFloat maxY = CGRectGetMaxY(rect) - half;
    if (minX > maxX) {
        center.x = CGRectGetMidX(rect);
    } else {
        center.x = MAX(minX, MIN(maxX, center.x));
    }
    if (minY > maxY) {
        center.y = CGRectGetMidY(rect);
    } else {
        center.y = MAX(minY, MIN(maxY, center.y));
    }
    return center;
}

- (void)applySavedPosition {
    UIView *host = self.floatingButton.superview;
    if (!host) {
        host = [SFOverlayManager hostView];
        if (!host) {
            SFLog(@"applySavedPosition: no host");
            return;
        }
        [SFOverlayManager registerFloatingButton:self.floatingButton];
    }
    [self loadSavedPositionRatios];

    CGRect safeRect = [self safeButtonRectForHost:host];
    CGFloat half = self.floatingButton.bounds.size.width / 2.0;
    CGFloat xRatio = self.buttonXRatio;
    CGFloat yRatio = self.buttonYRatio;
    if (xRatio < 0.0 || xRatio > 1.0 || yRatio < 0.0 || yRatio > 1.0) {
        xRatio = 1.0;
        yRatio = 0.5;
    }

    CGPoint raw = CGPointMake(CGRectGetMinX(safeRect) + xRatio * CGRectGetWidth(safeRect),
                              CGRectGetMinY(safeRect) + yRatio * CGRectGetHeight(safeRect));
    CGPoint clamped = [self clampCenter:raw half:half inRect:safeRect];

    if (fabs(raw.x - clamped.x) > 0.5 || fabs(raw.y - clamped.y) > 0.5) {
        SFLog(@"stored position out of bounds, resetting to default (raw=%@ clamped=%@)",
              NSStringFromCGPoint(raw), NSStringFromCGPoint(clamped));
        xRatio = 1.0;
        yRatio = 0.5;
        raw = CGPointMake(CGRectGetMinX(safeRect) + xRatio * CGRectGetWidth(safeRect),
                          CGRectGetMinY(safeRect) + yRatio * CGRectGetHeight(safeRect));
        clamped = [self clampCenter:raw half:half inRect:safeRect];
    }

    self.buttonXRatio = xRatio;
    self.buttonYRatio = yRatio;
    self.floatingButton.center = clamped;
    [self savePositionRatios];
    SFLog(@"positioned button center=%@ safeRect=%@", NSStringFromCGPoint(clamped),
          NSStringFromCGRect(safeRect));
}

- (void)openEffectsMenuWithReason:(NSString *)reason {
    SFLog(@"open menu reason=%@", reason);
    [SFEffectsMenu toggleWithBufferEditHandler:nil];
    // Keep the button above any newly added overlay content.
    [SFOverlayManager registerFloatingButton:self.floatingButton];
}

- (void)handleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    CGPoint point = [recognizer locationInView:self.floatingButton];
    BOOL isDoubleTap = self.lastTapTime > 0.0 &&
                       now - self.lastTapTime <= 0.30 &&
                       fabs(point.x - self.lastTapPoint.x) <= 30.0 &&
                       fabs(point.y - self.lastTapPoint.y) <= 30.0;
    if (isDoubleTap) {
        self.lastTapTime = 0.0;
        [self scheduleIdleFade];
        [self openEffectsMenuWithReason:@"double tap"];
    } else {
        self.lastTapTime = now;
        self.lastTapPoint = point;
    }
}

- (void)primaryTapped {
    SFLog(@"gesture: single tap (ignored)");
    [self scheduleIdleFade];
}

- (void)fallbackTapped {
    SFLog(@"gesture: triple tap");
    [self scheduleIdleFade];
    [self openEffectsMenuWithReason:@"triple tap"];
}

- (void)longPressed:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        SFLog(@"gesture: long press");
        [self setButtonActive:YES];
        [self openEffectsMenuWithReason:@"long press"];
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        [self scheduleIdleFade];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *host = self.floatingButton.superview;
    if (!host) {
        return;
    }
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.lastPanCenter = self.floatingButton.center;
        [self setButtonActive:YES];
        SFLog(@"gesture: pan begin center=%@", NSStringFromCGPoint(self.lastPanCenter));
    }
    CGPoint translation = [pan translationInView:host];
    CGRect safeRect = [self safeButtonRectForHost:host];
    CGFloat half = self.floatingButton.bounds.size.width / 2.0;
    CGPoint center = CGPointMake(self.lastPanCenter.x + translation.x,
                                 self.lastPanCenter.y + translation.y);
    center = [self clampCenter:center half:half inRect:safeRect];
    self.floatingButton.center = center;

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        CGFloat width = CGRectGetWidth(safeRect);
        CGFloat height = CGRectGetHeight(safeRect);
        if (width > 0.0 && height > 0.0) {
            self.buttonXRatio = (center.x - CGRectGetMinX(safeRect)) / width;
            self.buttonYRatio = (center.y - CGRectGetMinY(safeRect)) / height;
        } else {
            self.buttonXRatio = 1.0;
            self.buttonYRatio = 0.5;
        }
        [self savePositionRatios];
        [self scheduleIdleFade];
        SFLog(@"gesture: pan end center=%@ ratio=(%.3f,%.3f)",
              NSStringFromCGPoint(center), self.buttonXRatio, self.buttonYRatio);
    }
}

@end
