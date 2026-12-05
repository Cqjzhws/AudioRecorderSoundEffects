//
//  SFMeterView.m
//  AudioRecorderSoundEffects
//

#import "SFMeterView.h"
#import <math.h>
#import "SFDouyinProcessor.h"
#import "SFTheme.h"
#import "SFEffectSettings.h"

// Widest the meter ever asks for; the floating bar also caps itself here.
static const CGFloat kSFMeterMaxWidth = 300.0;

// Map linear RMS to a 0..1 meter value on a dB scale.  The old sqrt*2.4 curve
// pinned loud tracks at 100 %; -55 dB .. 0 dB leaves headroom and keeps the bar
// moving instead of sitting full.
static float SFMeterLevelForRms(float rms) {
    if (!(rms > 0.00001f)) {
        return 0.0f;
    }
    float db = 20.0f * log10f(rms);
    float level = (db + 55.0f) / 55.0f;
    return MIN(1.0f, MAX(0.0f, level));
}

static UIColor *SFMeterStepColor(NSUInteger step) {
    static UIColor *colors[16];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSUInteger i = 0; i < 16; i++) {
            CGFloat t = (CGFloat)i / 15.0;
            // Full rainbow across the level: violet -> blue -> cyan -> green ->
            // yellow -> orange -> red, so the filled part reads as a rainbow.
            CGFloat hue = 0.75f * (1.0f - t);
            colors[i] = [UIColor colorWithHue:hue saturation:0.92f brightness:1.0f alpha:1.0f];
        }
    });
    return colors[MIN((NSUInteger)15, step)];
}

static UIColor *SFMeterStatusCodeColor(BOOL active, BOOL repaired) {
    if (repaired) return [UIColor systemOrangeColor];
    if (active) return [UIColor colorWithRed:0.35 green:0.88 blue:0.50 alpha:1.0];
    return [UIColor colorWithRed:0.72 green:0.42 blue:0.42 alpha:1.0];
}

@interface SFMeterView () {
    CGFloat _columnLevels[18];
    CFTimeInterval _styleTime;
}
@property (nonatomic, strong) UILabel *inLabel;
@property (nonatomic, strong) UILabel *outLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIView *inTrack;
@property (nonatomic, strong) UIView *inFill;
@property (nonatomic, strong) UIView *outTrack;
@property (nonatomic, strong) UIView *outFill;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, copy) NSString *lastStatus;
@property (nonatomic, assign) CGFloat lastInLevel;
@property (nonatomic, assign) CGFloat lastOutLevel;
@property (nonatomic, strong) UIView *inGlow;
@property (nonatomic, strong) UIView *outGlow;
@property (nonatomic, strong) UIView *divider;
@property (nonatomic, assign) NSUInteger lastInStep;
@property (nonatomic, assign) NSUInteger lastOutStep;
@end

@implementation SFMeterView

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.meterStyle = (SFMeterStyle)-1; // apply the saved style on first tick

        _inTrack = [[UIView alloc] initWithFrame:CGRectZero];
        _inTrack.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
        _outTrack = [[UIView alloc] initWithFrame:CGRectZero];
        _outTrack.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
        [self addSubview:_inTrack];
        [self addSubview:_outTrack];

        _inFill = [[UIView alloc] initWithFrame:CGRectZero];
        _inFill.backgroundColor = SFMeterStepColor(8);
        _outFill = [[UIView alloc] initWithFrame:CGRectZero];
        _outFill.backgroundColor = SFMeterStepColor(8);
        _inGlow = [[UIView alloc] initWithFrame:CGRectZero];
        _inGlow.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        _outGlow = [[UIView alloc] initWithFrame:CGRectZero];
        _outGlow.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        [_inTrack addSubview:_inFill];
        [_inTrack addSubview:_inGlow];
        [_outTrack addSubview:_outFill];
        [_outTrack addSubview:_outGlow];

        _divider = [[UIView alloc] initWithFrame:CGRectZero];
        _divider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.35];
        [self addSubview:_divider];

        _lastInStep = NSUIntegerMax;
        _lastOutStep = NSUIntegerMax;

        _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLabel.font = [UIFont systemFontOfSize:8.0 weight:UIFontWeightMedium];
        _statusLabel.textAlignment = NSTextAlignmentRight;
        _statusLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        _statusLabel.adjustsFontSizeToFitWidth = YES;
        _statusLabel.minimumScaleFactor = 0.6;
        _statusLabel.text = @"自定义";
        [self addSubview:_statusLabel];

        // Professional annotations: left half is input, right half is output.
        _inLabel = [self makeCaption:@"IN"];
        [self addSubview:_inLabel];
        _outLabel = [self makeCaption:@"OUT"];
        [self addSubview:_outLabel];
    }
    return self;
}

- (UILabel *)makeCaption:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.font = [UIFont systemFontOfSize:6.0 weight:UIFontWeightSemibold];
    label.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
    label.textAlignment = NSTextAlignmentCenter;
    return label;
}

- (CGFloat)preferredHeight {
    UIFont *statusFont = self.statusLabel.font;
    UIFont *captionFont = self.inLabel.font;
    CGFloat textLine = statusFont ? ceilf(statusFont.lineHeight) : 10.0f;
    CGFloat captionLine = captionFont ? ceilf(captionFont.lineHeight) : 8.0f;
    const CGFloat barHeight = 3.0f;
    // Captions sit beside the bars: keep room for the taller of the two.
    CGFloat content = MAX(textLine, captionLine + barHeight + 4.0f);
    CGFloat height = content + 6.0f; // breathing room above and below
    if (height < 14.0f) height = 14.0f;
    if (height > 22.0f) height = 22.0f;
    return height;
}

- (CGFloat)preferredWidth {
    UIFont *statusFont = self.statusLabel.font;
    NSString *name = self.statusLabel.text ?: @"";
    NSDictionary *attributes = statusFont
        ? @{NSFontAttributeName: statusFont} : @{};
    CGFloat textWidth = ceil([name sizeWithAttributes:attributes].width) + 4.0f;
    CGFloat statusWidth = MIN(96.0f, MAX(28.0f, textWidth));
    // 2 left + caption + bar + gap + caption + 6 + name + 4 right
    CGFloat width = 2.0f + 14.0f + 120.0f + 6.0f + 18.0f + 6.0f +
                    statusWidth + 4.0f;
    if (width < 150.0f) width = 150.0f;
    if (width > kSFMeterMaxWidth) width = kSFMeterMaxWidth;
    return width;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    CGFloat inCaptionWidth = 14.0;
    CGFloat outCaptionWidth = 18.0;
    // Size the preset-name area by its actual text so the bar expands right up
    // against the name instead of leaving a fixed empty block.
    CGFloat naturalStatusWidth = [self.statusLabel sizeThatFits:
        CGSizeMake(width, height)].width;
    CGFloat maxStatusWidth = MAX(30.0, width * 0.55);
    CGFloat statusWidth = MIN(maxStatusWidth,
                              MAX(24.0, ceil(naturalStatusWidth) + 2.0));
    CGFloat barLeft = 2.0 + inCaptionWidth;
    CGFloat barRight = width - statusWidth - 6.0 - outCaptionWidth;
    CGFloat barWidth = MAX(20.0, barRight - barLeft);
    CGFloat gap = 6.0;
    CGFloat half = MAX(6.0, (barWidth - gap) * 0.5f);
    CGFloat barHeight = 3.0;
    CGFloat barY = (height - barHeight) * 0.5f;

    self.inTrack.frame = CGRectMake(barLeft, barY, half, barHeight);
    self.outTrack.frame = CGRectMake(barLeft + half + gap, barY, half, barHeight);
    self.inTrack.layer.cornerRadius = barHeight * 0.5f;
    self.inTrack.layer.masksToBounds = YES;
    self.outTrack.layer.cornerRadius = barHeight * 0.5f;
    self.outTrack.layer.masksToBounds = YES;
    self.divider.frame = CGRectMake(barLeft + half + gap * 0.5f - 0.5f,
                                    barY - 3.0, 1.0, barHeight + 6.0);
    CGFloat statusHeight = MIN(13.0, height);
    self.statusLabel.frame = CGRectMake(width - statusWidth - 4.0,
                                        (height - statusHeight) * 0.5f,
                                        statusWidth, statusHeight);
    self.inLabel.frame = CGRectMake(2.0, (height - 8.0) * 0.5f,
                                    inCaptionWidth, 8.0);
    self.outLabel.frame = CGRectMake(barRight + 2.0, (height - 8.0) * 0.5f,
                                     outCaptionWidth, 8.0);
    [self updateFills];
}

- (void)updateFills {
    CGFloat inW = self.inTrack.bounds.size.width;
    CGFloat outW = self.outTrack.bounds.size.width;
    CGFloat h = self.inTrack.bounds.size.height;
    CGFloat inLevel = inW * _lastInLevel;
    CGFloat outLevel = outW * _lastOutLevel;
    self.inFill.frame = CGRectMake(0, 0, inLevel, h);
    self.outFill.frame = CGRectMake(0, 0, outLevel, h);
    self.inGlow.frame = CGRectMake(0, 0, inW, 1.0);
    self.outGlow.frame = CGRectMake(0, 0, outW, 1.0);

    NSUInteger inStep = (NSUInteger)lround(MAX(0.0, MIN(1.0, _lastInLevel)) * 15.0);
    if (inStep != _lastInStep) {
        _lastInStep = inStep;
        self.inFill.backgroundColor = SFMeterStepColor(inStep);
    }
    NSUInteger outStep = (NSUInteger)lround(MAX(0.0, MIN(1.0, _lastOutLevel)) * 15.0);
    if (outStep != _lastOutStep) {
        _lastOutStep = outStep;
        self.outFill.backgroundColor = SFMeterStepColor(outStep);
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        [self startTimer];
    } else {
        [self stopTimer];
    }
}

- (void)startTimer {
    [self.timer invalidate];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.025
                                                  target:self
                                                selector:@selector(tick)
                                                userInfo:nil
                                                 repeats:YES];
}

- (void)stopTimer {
    [self.timer invalidate];
    self.timer = nil;
}

- (void)dealloc {
    [self.timer invalidate];
}

- (void)tick {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    NSInteger rawStyle = settings.meterStyle;
    SFMeterStyle style = (rawStyle == SFMeterStylePulse || rawStyle == 9)
        ? (SFMeterStyle)rawStyle : SFMeterStyleBars;
    if (style != self.meterStyle) {
        self.meterStyle = style;
        [self applyMeterStyle];
    }
    _styleTime += 0.025;

    float inRms = 0.0f;
    float outRms = 0.0f;
    BOOL active = SFMeterRead(&inRms, &outRms);
    CGFloat inTarget = active ? SFMeterLevelForRms(inRms) : 0.0f;
    CGFloat outTarget = active ? SFMeterLevelForRms(outRms) : 0.0f;
    // Fast attack + quicker release so the bar bounces with the music instead
    // of hanging at the top.
    const CGFloat attack = 0.70f;
    const CGFloat release = 0.20f;
    CGFloat inLevel = self.lastInLevel;
    inLevel += (inTarget - inLevel) * (inTarget > inLevel ? attack : release);
    CGFloat outLevel = self.lastOutLevel;
    outLevel += (outTarget - outLevel) * (outTarget > outLevel ? attack : release);
    self.lastInLevel = inLevel;
    self.lastOutLevel = outLevel;

    if (self.meterStyle == SFMeterStyleBars) {
        [self updateFills];
    } else {
        CGFloat driver = MIN(1.0f, MAX(inTarget, outTarget));
        for (NSUInteger i = 0; i < 18; i++) {
            CGFloat phase = _styleTime * 3.2 + (CGFloat)i * 1.37;
            CGFloat wobble = 0.55 + 0.25 * sin(phase) +
                             0.20 * sin(phase * 0.53 + (CGFloat)i * 0.7);
            wobble = MIN(1.0f, MAX(0.12f, wobble));
            CGFloat target = driver * wobble;
            CGFloat current = _columnLevels[i];
            CGFloat coeff = target > current ? 0.55 : 0.25;
            _columnLevels[i] = current + (target - current) * coeff;
        }
        [self setNeedsDisplay];
    }

    NSString *name = settings.teslaPresetName.length > 0
        ? settings.teslaPresetName : @"自定义";
    if (![name isEqualToString:self.lastStatus]) {
        self.lastStatus = name;
        self.statusLabel.text = name;
        [self setNeedsLayout];
    }
    self.statusLabel.textColor = self.statusTextColor ?:
        SFMeterStatusCodeColor(active, SFDMeterRepairActive());
}

- (void)applyMeterStyle {
    BOOL bars = (self.meterStyle == SFMeterStyleBars);
    self.inTrack.hidden = !bars;
    self.outTrack.hidden = !bars;
    self.inFill.hidden = !bars;
    self.outFill.hidden = !bars;
    self.inGlow.hidden = !bars;
    self.outGlow.hidden = !bars;
    self.divider.hidden = !bars;
    self.inLabel.hidden = !bars;
    self.outLabel.hidden = !bars;
    // Keep the meter background clear: the floating pill / panel card already
    // provides a translucent layer, and an extra opaque rect inside it produced
    // a hard-edged dark rectangle on top of app content.
    self.backgroundColor = [UIColor clearColor];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    NSInteger style = self.meterStyle;
    if (style != SFMeterStylePulse && style != 9) {
        return;
    }
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    CGFloat right = self.statusLabel.frame.origin.x - 4.0;
    if (right < 24.0) {
        right = width - 6.0;
    }
    CGFloat left = 4.0;
    CGFloat area = MAX(20.0, right - left);
    CGFloat midY = height * 0.5;
    CGFloat level = 0.0f;
    for (int i = 0; i < 18; i++) {
        level = MAX(level, _columnLevels[i]);
    }
    level = MIN(1.0, MAX(0.0, level));
    double t = _styleTime;

    if (style == SFMeterStylePulse) {
        const int segments = 32;
        CGFloat gap = 1.6;
        CGFloat segW = MAX(1.5, (area - gap * (segments - 1)) / segments);
        CGFloat segY = midY - 2.0;
        CGFloat lit = level * segments;
        for (int i = 0; i < segments; i++) {
            BOOL on = (CGFloat)i < lit;
            UIColor *c = on
                ? [UIColor colorWithHue:fmod((double)i / segments * 0.8 + t * 0.08, 1.0)
                             saturation:0.85
                             brightness:1.0
                                  alpha:1.0]
                : [UIColor colorWithWhite:0.55 alpha:0.16];
            UIBezierPath *seg = [UIBezierPath
                bezierPathWithRoundedRect:CGRectMake(left + i * (segW + gap),
                                                     segY, segW, 4.0)
                             cornerRadius:2.0];
            [c setFill];
            [seg fill];
        }
        return;
    }

    // Thin line with a shifting rainbow colour.
    UIBezierPath *track = [UIBezierPath
        bezierPathWithRoundedRect:CGRectMake(left, midY - 1.0, area, 2.0)
                     cornerRadius:1.0];
    [[UIColor colorWithWhite:1.0 alpha:0.10] setFill];
    [track fill];
    CGFloat w = MAX(2.0, area * level);
    const int segs = 18;
    for (int i = 0; i < segs; i++) {
        CGFloat x0 = left + w * (CGFloat)i / segs;
        CGFloat x1 = left + w * (CGFloat)(i + 1) / segs;
        if (x1 - x0 < 0.3) {
            continue;
        }
        // Same colour behaviour as the neon-pulse style: a rainbow gradient
        // that slowly flows over time instead of staying fixed.
        CGFloat hue = fmod((CGFloat)i / (CGFloat)(segs - 1) * 0.8 + t * 0.08, 1.0);
        UIColor *c = [UIColor colorWithHue:hue
                                saturation:0.85
                                brightness:1.0
                                     alpha:0.92];
        UIBezierPath *seg = [UIBezierPath
            bezierPathWithRoundedRect:CGRectMake(x0, midY - 1.0,
                                                 x1 - x0 + 0.4, 2.0)
                         cornerRadius:1.0];
        [c setFill];
        [seg fill];
    }
}

@end
