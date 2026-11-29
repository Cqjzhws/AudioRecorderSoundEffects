//
//  SFFloatingWindow.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import "SFFloatingWindow.h"
#import "SFEffectsMenu.h"
#import "SFAuditionEngine.h"

static NSString *const SFFloatingDefaultsSuite = @"com.trae.soundeffects.overlay";
static NSString *const SFFloatingXRatioKey = @"SFButtonXRatio";
static NSString *const SFFloatingYRatioKey = @"SFButtonYRatio";
static const CGFloat SFFloatingEdgeMargin = 8.0;

@interface SFFloatingWindow ()
@property (nonatomic, strong) UIView *floatingButton;
@property (nonatomic, assign) CGPoint lastPanCenter;
@property (nonatomic, assign) CGFloat buttonXRatio;
@property (nonatomic, assign) CGFloat buttonYRatio;
@property (nonatomic, assign) CGSize lastLayoutSize;
@property (nonatomic, assign) BOOL positionLoaded;
- (void)refreshWindowFrame;
- (void)applySavedPosition;
- (CGRect)safeButtonRect;
- (CGPoint)clampCenter:(CGPoint)center half:(CGFloat)half inRect:(CGRect)rect;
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

// The button is always kept fully inside the safe area, at least 8 pt from
// every edge. Any stored position that falls outside is discarded.
- (CGRect)safeButtonRect {
    CGRect available = self.bounds;
    if (available.size.width <= 0.0 || available.size.height <= 0.0) {
        available = UIScreen.mainScreen.bounds;
    }
    // Guard against a scene/window that reports a larger coordinate space than
    // the actual display (Stage Manager, compatibility windows, etc.).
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
    UIEdgeInsets safeInsets = self.safeAreaInsets;
    CGFloat top = safeInsets.top + SFFloatingEdgeMargin;
    CGFloat left = safeInsets.left + SFFloatingEdgeMargin;
    CGFloat bottom = safeInsets.bottom + SFFloatingEdgeMargin;
    CGFloat right = safeInsets.right + SFFloatingEdgeMargin;
    if (available.size.width - left - right < 60.0 ||
        available.size.height - top - bottom < 60.0) {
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
}

- (void)savePositionRatios {
    NSUserDefaults *defaults = [self positionDefaults];
    [defaults setDouble:self.buttonXRatio forKey:SFFloatingXRatioKey];
    [defaults setDouble:self.buttonYRatio forKey:SFFloatingYRatioKey];
    [defaults synchronize];
}

- (void)applySavedPosition {
    if (!self.floatingButton) {
        return;
    }
    [self loadSavedPositionRatios];

    CGRect safeRect = [self safeButtonRect];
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

    // Out-of-bounds saved location: reset to the default right-middle position.
    if (fabs(raw.x - clamped.x) > 0.5 || fabs(raw.y - clamped.y) > 0.5) {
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
}

- (void)showFloatingButton {
    [self refreshWindowFrame];
    if (!self.floatingButton) {
        CGFloat size = 56.0;
        UIView *button = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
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
        tap.numberOfTapsRequired = 1;
        [button addGestureRecognizer:tap];

        UITapGestureRecognizer *tripleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(fallbackOpen)];
        tripleTap.numberOfTapsRequired = 3;
        [button addGestureRecognizer:tripleTap];
        [tap requireGestureRecognizerToFail:tripleTap];

        UILongPressGestureRecognizer *longPress =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPressed:)];
        longPress.minimumPressDuration = 0.6;
        longPress.allowableMovement = 12.0;
        [button addGestureRecognizer:longPress];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.cancelsTouchesInView = NO;
        [button addGestureRecognizer:pan];

        [self addSubview:button];
    }
    self.lastLayoutSize = self.bounds.size;
    [self applySavedPosition];
    self.floatingButton.hidden = NO;
    self.hidden = NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.floatingButton &&
        !CGSizeEqualToSize(self.lastLayoutSize, self.bounds.size)) {
        self.lastLayoutSize = self.bounds.size;
        [self applySavedPosition];
    }
}

- (void)hideFloatingButton {
    self.floatingButton.hidden = YES;
    self.hidden = YES;
}

- (void)openEffectsMenu {
    [SFEffectsMenu toggleWithBufferEditHandler:^(SFBufferEdit edit) {
        [[SFAuditionEngine sharedEngine] applyBufferEdit:edit];
    }];
}

- (void)fallbackOpen {
    [self openEffectsMenu];
}

- (void)longPressed:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        [self openEffectsMenu];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.lastPanCenter = self.floatingButton.center;
    }
    CGRect safeRect = [self safeButtonRect];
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
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}

@end
