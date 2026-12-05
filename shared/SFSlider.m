//
//  SFSlider.m
//  AudioRecorderSoundEffects
//

#import "SFSlider.h"

// Knob: translucent glass dot. No solid white fill, only a light ring so it
// stays visible on top of the track.
static UIImage *SFSliderThumbImage(CGFloat diameter) {
    CGFloat canvas = 20.0;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(canvas, canvas)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGRect rect = CGRectMake((canvas - diameter) * 0.5,
                                 (canvas - diameter) * 0.5, diameter, diameter);
        CGContextSetFillColorWithColor(c,
            [UIColor colorWithWhite:0.0 alpha:0.40].CGColor);
        CGContextFillEllipseInRect(c, rect);
        CGContextSetStrokeColorWithColor(c,
            [UIColor colorWithWhite:0.96 alpha:0.45].CGColor);
        CGContextSetLineWidth(c, 1.0);
        CGContextStrokeEllipseInRect(c, CGRectInset(rect, 0.5, 0.5));
    }];
}

static UIImage *SFSliderClearImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1.0, 1.0)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            (void)ctx;
        }];
    });
    return image;
}

@interface SFSlider ()
@property (nonatomic, strong) CAGradientLayer *sfTrackBase;
@property (nonatomic, strong) CAGradientLayer *sfTrackFill;
@end

@implementation SFSlider

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self sf_applyStyle];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self sf_applyStyle];
    }
    return self;
}

- (void)sf_applyStyle {
    // System drawing is disabled; the track is rendered by the two gradient
    // layers below so it can go green instead of a flat tinted bar.
    UIImage *clear = SFSliderClearImage();
    [self setMinimumTrackImage:clear forState:UIControlStateNormal];
    [self setMaximumTrackImage:clear forState:UIControlStateNormal];

    [self setThumbImage:SFSliderThumbImage(12.0) forState:UIControlStateNormal];
    [self setThumbImage:SFSliderThumbImage(13.5)
               forState:UIControlStateHighlighted];

    self.sfTrackBase = [CAGradientLayer layer];
    self.sfTrackBase.startPoint = CGPointMake(0.0, 0.5);
    self.sfTrackBase.endPoint = CGPointMake(1.0, 0.5);
    self.sfTrackBase.colors = @[
        (id)[UIColor colorWithRed:0.16 green:0.80 blue:0.54 alpha:0.22].CGColor,
        (id)[UIColor colorWithRed:0.16 green:0.80 blue:0.54 alpha:0.10].CGColor,
    ];
    self.sfTrackBase.cornerRadius = 1.5;
    [self.layer insertSublayer:self.sfTrackBase atIndex:0];

    self.sfTrackFill = [CAGradientLayer layer];
    self.sfTrackFill.startPoint = CGPointMake(0.0, 0.5);
    self.sfTrackFill.endPoint = CGPointMake(1.0, 0.5);
    self.sfTrackFill.colors = @[
        (id)[UIColor colorWithRed:0.10 green:0.76 blue:0.48 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.46 green:0.96 blue:0.70 alpha:1.0].CGColor,
    ];
    self.sfTrackFill.cornerRadius = 1.5;
    [self.layer insertSublayer:self.sfTrackFill above:self.sfTrackBase];

    [self addTarget:self
             action:@selector(sf_valueChanged)
   forControlEvents:UIControlEventValueChanged];
}

- (void)sf_valueChanged {
    [self setNeedsLayout];
}

- (void)setValue:(float)value animated:(BOOL)animated {
    [super setValue:value animated:animated];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect track = [self trackRectForBounds:self.bounds];
    CGFloat centerX =
        CGRectGetMidX([self thumbRectForBounds:self.bounds
                                     trackRect:track
                                         value:self.value]);
    CGFloat filled = MAX(0.0, centerX - CGRectGetMinX(track));
    filled = MIN(filled, CGRectGetWidth(track));

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.sfTrackBase.frame = track;
    self.sfTrackFill.frame = CGRectMake(CGRectGetMinX(track),
                                        CGRectGetMinY(track),
                                        filled,
                                        CGRectGetHeight(track));
    [CATransaction commit];
}

- (CGRect)trackRectForBounds:(CGRect)bounds {
    const CGFloat trackHeight = 3.0;
    return CGRectMake(1.0, (bounds.size.height - trackHeight) * 0.5f,
                      MAX(1.0, bounds.size.width - 2.0), trackHeight);
}

- (CGRect)thumbRectForBounds:(CGRect)bounds
                   trackRect:(CGRect)rect
                       value:(float)value {
    const CGFloat side = 20.0;
    CGFloat span = MAX(1.0, bounds.size.width - side);
    CGFloat range = self.maximumValue - self.minimumValue;
    CGFloat progress = range > 0.0f
        ? (value - self.minimumValue) / range : 0.0f;
    if (!isfinite(progress)) {
        progress = 0.0f;
    }
    progress = MIN(1.0f, MAX(0.0f, progress));
    return CGRectMake(span * progress, (bounds.size.height - side) * 0.5f,
                      side, side);
}

@end
