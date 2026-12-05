//
//  SFEQCurveView.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import "SFEQCurveView.h"

static const CGFloat kSFCurveLineHitMargin = 14.0;  // grab band around the curve
static const CGFloat kSFCurvePointHitRadius = 10.0; // keep band handles for sliders

@interface SFEQCurveView () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic, strong) UILongPressGestureRecognizer *press;
@property (nonatomic, assign) BOOL fineMode;
@property (nonatomic, copy) NSArray<NSNumber *> *startValues;
@property (nonatomic, assign) CGPoint startPoint;
@end

@implementation SFEQCurveView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.multipleTouchEnabled = NO;
        _minimumValue = -12.0f;
        _maximumValue = 12.0f;
        _bandCount = 10;
        _plotTopInset = 15.0;
        _plotBottomInset = 16.0;

        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handlePan:)];
        _pan.cancelsTouchesInView = NO;
        _pan.delegate = self;
        [self addGestureRecognizer:_pan];

        _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                               action:@selector(handlePress:)];
        _press.minimumPressDuration = 0.35;
        _press.allowableMovement = 12.0;
        _press.cancelsTouchesInView = NO;
        _press.delegate = self;
        [self addGestureRecognizer:_press];

        UITapGestureRecognizer *doubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(handleDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:doubleTap];
    }
    return self;
}

- (void)reload {
    [self setNeedsDisplay];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self setNeedsDisplay];
}

#pragma mark - Geometry

- (CGRect)plotRect {
    CGFloat top = self.plotTopInset > 0.0 ? self.plotTopInset : 15.0;
    CGFloat bottom = self.plotBottomInset > 0.0 ? self.plotBottomInset : 16.0;
    CGFloat height = MAX(1.0, self.bounds.size.height - top - bottom);
    return CGRectMake(0.0, top, self.bounds.size.width, height);
}

- (NSArray<NSNumber *> *)currentValues {
    NSMutableArray<NSNumber *> *values = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.bandCount; i++) {
        float value = self.valueAtIndex ? self.valueAtIndex(i) : 0.0f;
        [values addObject:@(value)];
    }
    return values;
}

- (CGPoint)pointForBand:(NSUInteger)index value:(float)value {
    CGFloat width = self.columnWidth > 0.0
        ? self.columnWidth
        : self.bounds.size.width / MAX(1.0, (CGFloat)self.bandCount);
    CGFloat x = (CGFloat)index * (width + self.columnGap) + width * 0.5f;
    CGRect plot = [self plotRect];
    CGFloat span = (CGFloat)self.maximumValue - (CGFloat)self.minimumValue;
    CGFloat t = span > 0.0 ? ((CGFloat)value - (CGFloat)self.minimumValue) / span : 0.5f;
    t = MIN(1.0, MAX(0.0, t));
    CGFloat y = CGRectGetMaxY(plot) - t * CGRectGetHeight(plot);
    return CGPointMake(x, y);
}

- (NSArray<NSValue *> *)currentPoints {
    NSArray<NSNumber *> *values = [self currentValues];
    NSMutableArray<NSValue *> *points = [NSMutableArray array];
    for (NSUInteger i = 0; i < values.count; i++) {
        [points addObject:[NSValue valueWithCGPoint:
                           [self pointForBand:i value:values[i].floatValue]]];
    }
    return points;
}

static CGFloat SFSegmentDistance(CGPoint p, CGPoint a, CGPoint b) {
    CGFloat dx = b.x - a.x;
    CGFloat dy = b.y - a.y;
    CGFloat lengthSquared = dx * dx + dy * dy;
    if (lengthSquared < 0.0001f) {
        return hypot(p.x - a.x, p.y - a.y);
    }
    CGFloat t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared;
    t = MIN(1.0f, MAX(0.0f, t));
    CGFloat px = a.x + t * dx;
    CGFloat py = a.y + t * dy;
    return hypot(p.x - px, p.y - py);
}

// Only the part of the curve that is away from the 10 band handles is
// grabbable; touching a handle or an empty slot still reaches the slider.
- (BOOL)pointIsGrabbableCurve:(CGPoint)point {
    NSArray<NSValue *> *points = [self currentPoints];
    if (points.count == 0) {
        return NO;
    }
    for (NSValue *value in points) {
        CGPoint p = value.CGPointValue;
        if (hypot(point.x - p.x, point.y - p.y) <= kSFCurvePointHitRadius) {
            return NO;
        }
    }
    if (points.count == 1) {
        CGPoint p = points.firstObject.CGPointValue;
        return hypot(point.x - p.x, point.y - p.y) <= kSFCurveLineHitMargin;
    }
    for (NSUInteger i = 0; i + 1 < points.count; i++) {
        CGPoint a = points[i].CGPointValue;
        CGPoint b = points[i + 1].CGPointValue;
        if (SFSegmentDistance(point, a, b) <= kSFCurveLineHitMargin) {
            return YES;
        }
    }
    return NO;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01f || !self.userInteractionEnabled) {
        return nil;
    }
    if (!CGRectContainsPoint(self.bounds, point)) {
        return nil;
    }
    if (![self pointIsGrabbableCurve:point]) {
        return nil; // let the slider underneath handle it
    }
    return [super hitTest:point withEvent:event];
}

#pragma mark - Drawing

static UIBezierPath *SFCurvePath(NSArray<NSValue *> *points) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    NSUInteger count = points.count;
    if (count == 0) {
        return path;
    }
    if (count == 1) {
        [path moveToPoint:points[0].CGPointValue];
        return path;
    }
    [path moveToPoint:points[0].CGPointValue];
    for (NSUInteger i = 0; i + 1 < count; i++) {
        CGPoint p1 = points[i].CGPointValue;
        CGPoint p2 = points[i + 1].CGPointValue;
        CGPoint p0 = (i == 0) ? points[i].CGPointValue : points[i - 1].CGPointValue;
        CGPoint p3 = (i + 2 < count) ? points[i + 2].CGPointValue
                                     : points[count - 1].CGPointValue;
        CGPoint c1 = CGPointMake(p1.x + (p2.x - p0.x) / 6.0f,
                                 p1.y + (p2.y - p0.y) / 6.0f);
        CGPoint c2 = CGPointMake(p2.x - (p3.x - p1.x) / 6.0f,
                                 p2.y - (p3.y - p1.y) / 6.0f);
        [path addCurveToPoint:p2 controlPoint1:c1 controlPoint2:c2];
    }
    return path;
}

- (void)drawRect:(CGRect)rect {
    [super drawRect:rect];
    if (self.bandCount == 0 || !self.valueAtIndex) {
        return;
    }
    NSArray<NSValue *> *points = [self currentPoints];
    UIBezierPath *path = SFCurvePath(points);
    path.lineWidth = 3.0f;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;

    // Blue gradient stroke: clip to the stroked curve, then paint a horizontal
    // deep-blue -> light-blue gradient across the plot.
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSaveGState(ctx);
        CGPathRef outline = CGPathCreateCopyByStrokingPath(path.CGPath,
                                                           NULL,
                                                           path.lineWidth,
                                                           kCGLineCapRound,
                                                           kCGLineJoinRound,
                                                           0.0f);
        if (outline) {
            CGContextAddPath(ctx, outline);
            CGContextClip(ctx);
            UIColor *deep = [UIColor colorWithRed:0.16f green:0.40f blue:1.0f alpha:1.0f];
            UIColor *light = [UIColor colorWithRed:0.38f green:0.80f blue:1.0f alpha:1.0f];
            NSArray *colors = @[(id)deep.CGColor, (id)light.CGColor];
            CGFloat locations[] = {0.0f, 1.0f};
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGGradientRef gradient =
                CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
            if (gradient) {
                CGContextDrawLinearGradient(ctx,
                                            gradient,
                                            CGPointMake(CGRectGetMinX(self.bounds), 0.0f),
                                            CGPointMake(CGRectGetMaxX(self.bounds), 0.0f),
                                            0);
                CGGradientRelease(gradient);
            }
            CGColorSpaceRelease(space);
            CGPathRelease(outline);
        }
        CGContextRestoreGState(ctx);
    }

    for (NSValue *value in points) {
        CGPoint p = value.CGPointValue;
        CGRect dot = CGRectMake(p.x - 3.5f, p.y - 3.5f, 7.0f, 7.0f);
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:dot];
        // Translucent dark node, thin light ring keeps it readable.
        [[UIColor colorWithWhite:0.0f alpha:0.45f] setFill];
        [circle fill];
        [[UIColor colorWithWhite:0.95f alpha:0.45f] setStroke];
        circle.lineWidth = 1.0f;
        [circle stroke];
    }
}

#pragma mark - Gestures

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.startValues = [self currentValues];
        self.startPoint = [recognizer locationInView:self];
        return;
    }
    if (recognizer.state != UIGestureRecognizerStateChanged &&
        recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }

    CGRect plot = [self plotRect];
    CGFloat span = (CGFloat)self.maximumValue - (CGFloat)self.minimumValue;
    if (span <= 0.0f || CGRectGetHeight(plot) <= 0.0f || self.startValues.count == 0) {
        return;
    }
    CGFloat dy = [recognizer locationInView:self].y - self.startPoint.y;
    CGFloat sensitivity = self.fineMode ? 0.25f : 1.0f;
    float delta = (float)(-dy / CGRectGetHeight(plot) * span * sensitivity);

    NSMutableArray<NSNumber *> *values = [NSMutableArray array];
    for (NSNumber *number in self.startValues) {
        float value = number.floatValue + delta;
        value = MIN(self.maximumValue, MAX(self.minimumValue, value));
        [values addObject:@(value)];
    }
    if (self.onValuesChanged) {
        self.onValuesChanged(values);
    }
    [self setNeedsDisplay];
}

- (void)handlePress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.fineMode = YES;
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
    NSMutableArray<NSNumber *> *values = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.bandCount; i++) {
        [values addObject:@(0.0f)];
    }
    if (self.onValuesChanged) {
        self.onValuesChanged(values);
    }
    [self setNeedsDisplay];
}

- (BOOL)gestureRecognizer:(__unused UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(__unused UIGestureRecognizer *)other {
    return YES;
}

@end
