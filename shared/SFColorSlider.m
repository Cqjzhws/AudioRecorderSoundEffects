//
//  SFColorSlider.m
//  AudioRecorderSoundEffects
//

#import "SFColorSlider.h"
#import "SFTheme.h"

@interface SFColorSlider () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic, assign) CGPoint lastPan;
@property (nonatomic, assign) BOOL fineMode;
@end

static UIImage *SFColorSliderTrackImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGSize size = CGSizeMake(128.0, 8.0);
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:size];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextRef ctx = context.CGContext;
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGFloat colors[5][4] = {
                {0.20f, 0.85f, 1.00f, 1.0f}, // cyan
                {0.35f, 0.95f, 0.55f, 1.0f}, // green
                {0.95f, 0.90f, 0.25f, 1.0f}, // yellow
                {1.00f, 0.60f, 0.15f, 1.0f}, // orange
                {1.00f, 0.25f, 0.20f, 1.0f}  // red
            };
            CGFloat locations[5] = {0.0f, 0.30f, 0.60f, 0.80f, 1.0f};
            CGGradientRef gradient = CGGradientCreateWithColorComponents(
                space, (const CGFloat *)colors, locations, 5);
            CGContextDrawLinearGradient(ctx, gradient, CGPointZero,
                                        CGPointMake(size.width, 0), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }];
        image = [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, 4, 0, 4)];
    });
    return image;
}

@implementation SFColorSlider

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _slider = [[UISlider alloc] initWithFrame:CGRectZero];
        _slider.minimumValue = 0.0f;
        _slider.maximumValue = 1.0f;
        _slider.userInteractionEnabled = NO;
        [_slider setMinimumTrackImage:SFColorSliderTrackImage()
                             forState:UIControlStateNormal];
        [_slider setMaximumTrackImage:SFColorSliderTrackImage()
                             forState:UIControlStateNormal];
        [_slider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        [self addSubview:_slider];

        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _pan.cancelsTouchesInView = NO;
        _pan.delegate = self;
        [self addGestureRecognizer:_pan];

        UILongPressGestureRecognizer *press =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handlePress:)];
        press.minimumPressDuration = 0.35;
        press.allowableMovement = 12.0;
        press.cancelsTouchesInView = NO;
        press.delegate = self;
        [self addGestureRecognizer:press];

        UITapGestureRecognizer *doubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:doubleTap];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.slider.frame = CGRectMake(0, (self.bounds.size.height - 24.0) * 0.5f,
                                   self.bounds.size.width, 24.0);
}

- (float)value {
    return self.slider.value;
}

- (void)setValue:(float)value {
    self.slider.value = MIN(1.0f, MAX(0.0f, value));
}

- (void)setValueSilently:(float)value {
    self.slider.value = MIN(1.0f, MAX(0.0f, value));
}

- (void)applyChange:(float)value {
    value = MIN(1.0f, MAX(0.0f, value));
    if (fabsf(value - self.slider.value) < 0.0005f) {
        return;
    }
    self.slider.value = value;
    if (self.onValueChanged) {
        self.onValueChanged(value);
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    CGPoint translation = [recognizer translationInView:self];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.lastPan = translation;
        return;
    }
    if (recognizer.state != UIGestureRecognizerStateChanged &&
        recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    CGFloat deltaX = translation.x - self.lastPan.x;
    self.lastPan = translation;
    CGFloat width = MAX(40.0, self.bounds.size.width);
    CGFloat sensitivity = self.fineMode ? 0.2 : 1.0;
    [self applyChange:self.slider.value + (float)(deltaX / width * sensitivity)];
}

- (void)handlePress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.fineMode = YES;
        self.lastPan = [self.pan translationInView:self];
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        self.fineMode = NO;
    }
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    [self applyChange:0.0f];
}

- (BOOL)gestureRecognizer:(__unused UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(__unused UIGestureRecognizer *)other {
    return YES;
}

@end
