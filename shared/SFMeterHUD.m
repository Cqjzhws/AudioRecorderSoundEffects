//
//  SFMeterHUD.m
//  AudioRecorderSoundEffects
//

#import "SFMeterHUD.h"
#import "SFMeterView.h"
#import "SFDouyinProcessor.h"
#import "SFEffectSettings.h"
#import "SFOverlayManager.h"
#import "SFLog.h"
#import "SFHelp.h"

static const CGFloat kHUDWidth = 280.0;
static const CGFloat kHUDHeight = 14.0;
static const CGFloat kHUDCollapsedWidth = 30.0;
static const CGFloat kHUDCollapsedHeight = 12.0;

@interface SFMeterHUD ()
@property (nonatomic, strong) SFMeterView *meter;
@property (nonatomic, strong) UIView *dot;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) BOOL collapsed;
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, weak) UIView *host;
@property (nonatomic, assign) NSUInteger tickCount;
@property (nonatomic, assign) NSInteger lastDotState;
@end

static SFMeterHUD *gSFMeterHUD;

@implementation SFMeterHUD

+ (void)start {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gSFMeterHUD) {
            return;
        }
        gSFMeterHUD = [[SFMeterHUD alloc] init];
        [gSFMeterHUD installOnCurrentHost];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:gSFMeterHUD
                   selector:@selector(hostChanged:)
                       name:UIWindowDidBecomeKeyNotification
                     object:nil];
        [center addObserver:gSFMeterHUD
                   selector:@selector(hostChanged:)
                       name:UIApplicationDidBecomeActiveNotification
                     object:nil];
        [gSFMeterHUD startTimer];
        // Re-run the placement after the host has finished laying out, because
        // safeAreaInsets are still zero on the first pass.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [gSFMeterHUD installOnCurrentHost];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [gSFMeterHUD installOnCurrentHost];
        });
    });
}

- (instancetype)init {
    self = [super initWithFrame:CGRectMake(0, 0, kHUDWidth, kHUDHeight)];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.22];
        self.layer.cornerRadius = 7.0;
        self.layer.masksToBounds = YES;

        _meter = [[SFMeterView alloc] init];
        _meter.backgroundColor = [UIColor clearColor];
        _meter.statusTextColor = [UIColor colorWithWhite:1.0 alpha:0.95];
        [self addSubview:_meter];

        _dot = [[UIView alloc] initWithFrame:CGRectZero];
        _dot.backgroundColor = [UIColor colorWithWhite:0.6 alpha:1.0];
        _dot.layer.cornerRadius = 4.0;
        _dot.hidden = YES;
        [self addSubview:_dot];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.cancelsTouchesInView = NO;
        [self addGestureRecognizer:pan];

        UITapGestureRecognizer *doubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(handleDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:doubleTap];

        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.cancelsTouchesInView = NO;
        [tap requireGestureRecognizerToFail:doubleTap];
        [self addGestureRecognizer:tap];

        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        _collapsed = NO;
        _lastDotState = -1;
        if (settings.hudPositionX >= 0.0f && settings.hudPositionY >= 0.0f) {
            self.frame = CGRectMake(settings.hudPositionX, settings.hudPositionY,
                                    kHUDWidth, kHUDHeight);
        }
    }
    return self;
}

- (void)hostChanged:(__unused NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self installOnCurrentHost];
    });
}

- (void)installOnCurrentHost {
    UIView *host = [SFOverlayManager hostView];
    if (!host) {
        return;
    }
    self.host = host;
    if (self.superview != host) {
        [self removeFromSuperview];
        [host addSubview:self];
    }
    [host bringSubviewToFront:self];
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    if (settings.hudPositionX < 0.0f || settings.hudPositionY < 0.0f) {
        [self placeAtDefaultPosition];
    }
    [self clampToHost];
}

// The key window reports zero safe-area insets during the first runloop pass,
// which used to park the HUD inside the status-bar strip where its own drag
// gesture never receives touches.  Fall back to the status-bar height (and a
// sane floor) so the HUD always starts below the system UI.
- (CGFloat)topInsetForHost:(UIView *)host {
    CGFloat inset = 0.0;
    if (@available(iOS 11.0, *)) {
        inset = host.safeAreaInsets.top;
    }
    if (inset < 24.0) {
        CGRect status = [UIApplication sharedApplication].statusBarFrame;
        inset = MAX(inset, MIN(status.size.width, status.size.height));
    }
    if (inset < 24.0) {
        inset = 24.0;
    }
    return inset;
}

- (CGFloat)bottomInsetForHost:(UIView *)host {
    if (@available(iOS 11.0, *)) {
        return host.safeAreaInsets.bottom;
    }
    return 0.0;
}

// iPhone 14 Pro and newer expose a ~59pt top safe area because of the Dynamic
// Island. A 44pt inset on older notched phones stays below this threshold.
- (BOOL)hostHasDynamicIsland:(UIView *)host {
    if (@available(iOS 16.0, *)) {
        if (host.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
            return NO;
        }
        return [self topInsetForHost:host] >= 50.0;
    }
    return NO;
}

- (CGRect)dynamicIslandRectForHost:(UIView *)host {
    if (![self hostHasDynamicIsland:host]) {
        return CGRectNull;
    }
    CGFloat width = host.bounds.size.width;
    CGFloat islandWidth = MIN(150.0, MAX(110.0, width * 0.33));
    // The island (camera + face id) occupies roughly y 11..37 on a 393pt screen.
    return CGRectMake((width - islandWidth) * 0.5, 8.0, islandWidth, 31.0);
}

// Keeps the floating bar out of the island cut-out: if it would overlap, push
// it below the island, or slide it sideways when there is no room below.
- (void)avoidDynamicIslandInHost:(UIView *)host {
    CGRect island = [self dynamicIslandRectForHost:host];
    if (CGRectIsNull(island)) {
        return;
    }
    CGRect frame = self.frame;
    CGRect danger = CGRectInset(island, -6.0, -6.0);
    if (!CGRectIntersectsRect(frame, danger)) {
        return;
    }
    CGFloat below = CGRectGetMaxY(danger) + 6.0;
    CGFloat maxBottom = host.bounds.size.height -
                       [self bottomInsetForHost:host] - frame.size.height - 6.0;
    if (below <= maxBottom) {
        frame.origin.y = below;
    } else {
        // No vertical room: park it under the island anyway rather than behind it.
        frame.origin.y = MAX(below, [self topInsetForHost:host] + 6.0);
    }
    self.frame = frame;
}

- (CGFloat)expandedHeight {
    NSInteger style = [SFEffectSettings sharedSettings].meterStyle;
    CGFloat base = kHUDHeight;
    if (style == SFMeterStylePulse) {
        base = 18.0;
    } else if (style == 9) {
        base = 16.0;
    }
    // Wrap the meter's own content (bar + preset-name line height) so the pill
    // always hugs what is drawn inside it.
    CGFloat content = self.meter ? [self.meter preferredHeight] : base;
    CGFloat height = MAX(base, content);
    if (height < 14.0) height = 14.0;
    if (height > 22.0) height = 22.0;
    return height;
}

- (CGFloat)expandedWidth {
    CGFloat content = self.meter ? [self.meter preferredWidth] : kHUDWidth;
    CGFloat width = MIN(kHUDWidth, content + 12.0); // 6pt inset on both sides
    if (width < 150.0) width = 150.0;
    UIView *host = self.host;
    if (host && width > host.bounds.size.width - 12.0) {
        width = MAX(120.0, host.bounds.size.width - 12.0);
    }
    return width;
}

- (void)placeAtDefaultPosition {
    UIView *host = self.host;
    if (!host) {
        return;
    }
    CGFloat width = self.collapsed ? kHUDCollapsedWidth : [self expandedWidth];
    CGFloat height = self.collapsed ? kHUDCollapsedHeight : [self expandedHeight];
    CGFloat top = [self topInsetForHost:host];
    // Upper-middle of the screen, clear of the status bar so it can be grabbed.
    self.frame = CGRectMake((host.bounds.size.width - width) * 0.5f,
                            top + 14.0, width, height);
    [self avoidDynamicIslandInHost:host];
}

- (void)clampToHost {
    UIView *host = self.host;
    if (!host) {
        return;
    }
    CGRect bounds = host.bounds;
    CGRect frame = self.frame;
    if (frame.size.width > bounds.size.width) {
        frame.size.width = bounds.size.width;
    }
    CGFloat minX = 6.0;
    CGFloat maxX = bounds.size.width - frame.size.width - 6.0;
    if (maxX < minX) maxX = minX;
    CGFloat minY = [self topInsetForHost:host] + 6.0;
    CGFloat maxY = bounds.size.height - [self bottomInsetForHost:host] -
                   frame.size.height - 6.0;
    if (maxY < minY) maxY = minY;
    frame.origin.x = MIN(MAX(frame.origin.x, minX), maxX);
    frame.origin.y = MIN(MAX(frame.origin.y, minY), maxY);
    self.frame = frame;
    [self avoidDynamicIslandInHost:host];
}

- (void)startTimer {
    [self.timer invalidate];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.04
                                                  target:self
                                                selector:@selector(tick)
                                                userInfo:nil
                                                 repeats:YES];
}

- (void)dealloc {
    [self.timer invalidate];
}

- (void)tick {
    self.tickCount++;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    BOOL overlayOpen = [SFOverlayManager isOpen];
    BOOL shouldShow = settings.hudEnabled && !overlayOpen;
    if (self.hidden == shouldShow) {
        self.hidden = !shouldShow;
    }
    if (!shouldShow) {
        return;
    }
    CGFloat opacity = MIN(1.0f, MAX(0.2f, settings.hudOpacity));
    if (fabs(self.alpha - opacity) > 0.01f) {
        self.alpha = opacity;
    }
    if (!self.collapsed) {
        CGFloat desiredHeight = [self expandedHeight];
        CGFloat desiredWidth = [self expandedWidth];
        CGRect frame = self.frame;
        BOOL changed = NO;
        if (fabs(CGRectGetHeight(frame) - desiredHeight) > 0.5) {
            frame.size.height = desiredHeight;
            changed = YES;
        }
        if (fabs(CGRectGetWidth(frame) - desiredWidth) > 0.5) {
            frame.size.width = desiredWidth;
            changed = YES;
        }
        if (changed) {
            self.frame = frame;
            [self clampToHost];
            [self setNeedsLayout];
        }
    }
    UIView *host = [SFOverlayManager hostView];
    if (host && self.superview != host) {
        [self installOnCurrentHost];
    }
    if (host && self.tickCount % 25 == 0) {
        [host bringSubviewToFront:self];
        if (!self.dragging) {
            // Re-apply the default placement once the real safe area is known,
            // and keep saved positions out of the status bar / home indicator.
            if (settings.hudPositionX < 0.0f || settings.hudPositionY < 0.0f) {
                [self placeAtDefaultPosition];
            }
            [self clampToHost];
        }
    }

    float inRms = 0.0f;
    float outRms = 0.0f;
    BOOL active = SFMeterRead(&inRms, &outRms);
    NSInteger dotState = SFDMeterRepairActive() ? 2 : (active ? 1 : 0);
    if (dotState != self.lastDotState) {
        self.lastDotState = dotState;
        if (dotState == 2) {
            self.dot.backgroundColor = [UIColor systemOrangeColor];
        } else if (dotState == 1) {
            self.dot.backgroundColor =
                [UIColor colorWithRed:0.35 green:0.88 blue:0.50 alpha:1.0];
        } else {
            self.dot.backgroundColor =
                [UIColor colorWithRed:0.72 green:0.42 blue:0.42 alpha:1.0];
        }
    }
}

// The pill is deliberately thin; widen the touch area a little so it stays
// easy to grab and drag without making the visible HUD taller.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect expanded = CGRectInset(self.bounds, -4.0, -6.0);
    return CGRectContainsPoint(expanded, point);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    self.layer.cornerRadius = MIN(9.0, height * 0.5);
    if (self.collapsed) {
        self.meter.hidden = YES;
        self.dot.hidden = NO;
        CGFloat dotSize = MIN(8.0, MAX(4.0, height - 4.0));
        self.dot.frame = CGRectMake((width - dotSize) * 0.5f,
                                    (height - dotSize) * 0.5f, dotSize, dotSize);
        self.dot.layer.cornerRadius = dotSize * 0.5f;
    } else {
        self.meter.hidden = NO;
        self.dot.hidden = YES;
        self.meter.frame = CGRectInset(self.bounds, 6.0, 1.0);
    }
}

- (void)applyCollapsed:(BOOL)collapsed {
    self.collapsed = collapsed;
    CGFloat width = collapsed ? kHUDCollapsedWidth : [self expandedWidth];
    CGFloat height = collapsed ? kHUDCollapsedHeight : [self expandedHeight];
    CGPoint center = self.center;
    self.bounds = CGRectMake(0, 0, width, height);
    self.center = center;
    [self clampToHost];
    [self setNeedsLayout];
}

- (void)handleTap:(__unused UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    SFShowTutorial();
}

- (void)handleDoubleTap:(__unused UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    [self applyCollapsed:!self.collapsed];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *host = self.host;
    if (!host) {
        return;
    }
    CGPoint translation = [pan translationInView:host];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.dragging = YES;
        [host bringSubviewToFront:self];
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGRect frame = self.frame;
        frame.origin.x += translation.x;
        frame.origin.y += translation.y;
        self.frame = frame;
        [pan setTranslation:CGPointZero inView:host];
        return;
    }
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        self.dragging = NO;
        [self clampToHost];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        settings.hudPositionX = self.frame.origin.x;
        settings.hudPositionY = self.frame.origin.y;
        [settings save];
    }
}

@end
