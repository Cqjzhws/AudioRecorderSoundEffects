//
//  SFVerticalSlider.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import "SFVerticalSlider.h"
#import "SFTheme.h"

@interface SFVerticalSlider () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *captionLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UIPanGestureRecognizer *panRecognizer;
@property (nonatomic, assign) CGPoint lastPanTranslation;
@property (nonatomic, assign) BOOL fineMode;
@end

@implementation SFVerticalSlider

- (instancetype)initWithCaption:(NSString *)caption {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _caption = [caption copy];
        _minimumValue = 0.0f;
        _maximumValue = 1.0f;
        _resetValue = 0.0f;

        // The UISlider is display only; gestures on this container drive it so
        // we can implement hold-to-fine-adjust and double-tap-to-reset.
        _slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 110, 20)];
        _slider.userInteractionEnabled = NO;
        _slider.minimumTrackTintColor = [SFTheme sliderTrack];
        _slider.maximumTrackTintColor = [SFTheme sliderTrack];
        _slider.thumbTintColor = [UIColor colorWithWhite:0.5 alpha:1.0];
        [_slider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        _slider.transform = CGAffineTransformMakeRotation(-M_PI_2);
        [self addSubview:_slider];

        _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _valueLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:7.5
                                                           weight:UIFontWeightMedium];
        _valueLabel.textAlignment = NSTextAlignmentCenter;
        _valueLabel.adjustsFontSizeToFitWidth = YES;
        _valueLabel.minimumScaleFactor = 0.5;
        [self addSubview:_valueLabel];

        _captionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _captionLabel.text = caption;
        _captionLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        _captionLabel.font = [SFTheme captionFont];
        _captionLabel.textAlignment = NSTextAlignmentCenter;
        _captionLabel.adjustsFontSizeToFitWidth = YES;
        _captionLabel.minimumScaleFactor = 0.6;
        [self addSubview:_captionLabel];

        _panRecognizer =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        _panRecognizer.cancelsTouchesInView = NO;
        _panRecognizer.delegate = self;
        [self addGestureRecognizer:_panRecognizer];

        UILongPressGestureRecognizer *longPress =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(handleLongPress:)];
        longPress.minimumPressDuration = 0.35;
        longPress.allowableMovement = 12.0;
        longPress.cancelsTouchesInView = NO;
        longPress.delegate = self;
        [self addGestureRecognizer:longPress];

        UITapGestureRecognizer *doubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(handleDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:doubleTap];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat valueHeight = 13.0;
    CGFloat captionHeight = 14.0;
    CGFloat gap = 2.0;
    CGFloat usable = MAX(20.0, self.bounds.size.height - valueHeight - captionHeight - gap * 2.0);

    self.valueLabel.frame = CGRectMake(0, 0, self.bounds.size.width, valueHeight);
    self.captionLabel.frame = CGRectMake(0, self.bounds.size.height - captionHeight,
                                         self.bounds.size.width, captionHeight);
    self.slider.bounds = CGRectMake(0, 0, usable, 24);
    self.slider.center = CGPointMake(self.bounds.size.width / 2.0,
                                     valueHeight + gap + usable / 2.0);
}

- (void)setCaption:(NSString *)caption {
    _caption = [caption copy];
    self.captionLabel.text = caption;
}

- (void)setMinimumValue:(float)minimumValue {
    _minimumValue = minimumValue;
    self.slider.minimumValue = minimumValue;
}

- (void)setMaximumValue:(float)maximumValue {
    _maximumValue = maximumValue;
    self.slider.maximumValue = maximumValue;
}

- (void)setValueFormatter:(NSString * _Nonnull (^)(float))valueFormatter {
    _valueFormatter = [valueFormatter copy];
    [self updateValueLabel];
}

- (float)value {
    return self.slider.value;
}

- (void)setValue:(float)value {
    self.slider.value = value;
    [self updateValueLabel];
}

- (void)setValueSilently:(float)value {
    self.slider.value = value;
    [self updateValueLabel];
}

- (void)updateValueLabel {
    float value = self.slider.value;
    if (self.valueFormatter) {
        self.valueLabel.text = self.valueFormatter(value);
    } else {
        self.valueLabel.text = [NSString stringWithFormat:@"%.2f", value];
    }
}

- (void)applyChangeToValue:(float)value {
    value = MIN(self.maximumValue, MAX(self.minimumValue, value));
    if (value == self.slider.value) {
        return;
    }
    self.slider.value = value;
    [self updateValueLabel];
    if (self.onValueChanged) {
        self.onValueChanged(value);
    }
}

#pragma mark - Gestures

- (BOOL)gestureRecognizer:(__unused UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(__unused UIGestureRecognizer *)other {
    // Let the hold-to-fine long press stay active while the pan keeps tracking.
    return YES;
}

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    CGPoint translation = [recognizer translationInView:self];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.lastPanTranslation = translation;
        return;
    }

    CGFloat deltaY = translation.y - self.lastPanTranslation.y;
    self.lastPanTranslation = translation;
    if (recognizer.state != UIGestureRecognizerStateChanged &&
        recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }

    CGFloat length = MAX(20.0, self.bounds.size.height - 33.0);
    CGFloat span = (CGFloat)self.maximumValue - (CGFloat)self.minimumValue;
    CGFloat sensitivity = self.fineMode ? 0.2 : 1.0; // hold to slow down to 1/5
    float next = self.slider.value - (float)(deltaY / length * span * sensitivity);
    [self applyChangeToValue:next];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.fineMode = YES;
        self.lastPanTranslation = [self.panRecognizer translationInView:self];
        self.valueLabel.textColor = [SFTheme accentColor];
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        self.fineMode = NO;
        self.valueLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    }
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    [self applyChangeToValue:self.resetValue];
    [self updateValueLabel];
}

@end
