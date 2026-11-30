//
//  SFMaxPanel.m
//  AudioRecorderSoundEffects
//
//  最强音效: a mastering-style chain with 10 independent stages plus output
//  trim, linked compressor and end-of-chain limiter.
//

#import <math.h>
#import "SFMaxPanel.h"
#import "SFVerticalSlider.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFTheme.h"

@interface SFMaxPanel ()
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@property (nonatomic, strong) UISlider *outputSlider;
@property (nonatomic, strong) UILabel *outputValueLabel;
@property (nonatomic, strong) UISwitch *compressorSwitch;
@property (nonatomic, strong) UISwitch *limiterSwitch;
@end

@implementation SFMaxPanel

- (instancetype)init {
    self = [super initWithTitle:@"最强音效" panelHeight:520.0];
    if (self) {
        [self setTitleSymbol:@"bolt.fill" color:[UIColor systemOrangeColor]];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];

        _enableSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
        _enableSwitch.onTintColor = [SFTheme accentColor];
        _enableSwitch.on = settings.maxEnabled;
        [_enableSwitch addTarget:self
                          action:@selector(enableChanged:)
                forControlEvents:UIControlEventValueChanged];
        [self addSubview:_enableSwitch];
        [self addSubview:[self makeRowTitle:@"启用最强音效" tag:500]];

        NSArray<NSString *> *captions = @[@"低频下潜", @"低频厚度", @"中高频", @"空气感", @"谐波激励",
                                          @"立体声展宽", @"压缩阈值", @"压缩比率", @"启动", @"释放"];
        NSArray<NSNumber *> *minimums = @[@0.0, @0.0, @0.0, @0.0, @0.0,
                                          @0.0, @-40.0, @1.0, @1.0, @50.0];
        NSArray<NSNumber *> *maximums = @[@12.0, @12.0, @12.0, @12.0, @100.0,
                                          @100.0, @0.0, @8.0, @100.0, @500.0];
        NSArray<NSNumber *> *resets = @[@3.0, @5.0, @4.0, @3.0, @35.0,
                                        @40.0, @-20.0, @3.0, @10.0, @120.0];
        NSArray<NSNumber *> *initial = @[@(settings.maxSub), @(settings.maxBass),
                                         @(settings.maxPresence), @(settings.maxAir),
                                         @(settings.maxExciter * 100.0f),
                                         @(settings.maxWidth * 100.0f),
                                         @(settings.maxThreshold), @(settings.maxRatio),
                                         @(settings.maxAttack), @(settings.maxRelease)];
        NSMutableArray<SFVerticalSlider *> *sliders = [NSMutableArray array];
        for (NSUInteger i = 0; i < captions.count; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:captions[i]];
            slider.minimumValue = minimums[i].floatValue;
            slider.maximumValue = maximums[i].floatValue;
            slider.resetValue = resets[i].floatValue;
            slider.valueFormatter = [self formatterForIndex:i];
            slider.value = initial[i].floatValue;
            __weak typeof(self) weakSelf = self;
            slider.onValueChanged = ^(float value) {
                __strong typeof(weakSelf) self = weakSelf;
                [self handleSliderChangeAtIndex:i value:value];
            };
            [self addSubview:slider];
            [sliders addObject:slider];
        }
        _sliders = sliders;

        [self addSubview:[self makeRowTitle:@"输出增益" tag:501]];
        _outputSlider = [[UISlider alloc] initWithFrame:CGRectZero];
        _outputSlider.minimumValue = -12.0f;
        _outputSlider.maximumValue = 12.0f;
        _outputSlider.value = settings.maxOutput;
        _outputSlider.minimumTrackTintColor = [SFTheme sliderTrack];
        _outputSlider.maximumTrackTintColor = [SFTheme sliderTrack];
        [_outputSlider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        [_outputSlider addTarget:self
                          action:@selector(outputChanged:)
                forControlEvents:UIControlEventValueChanged];
        [self addSubview:_outputSlider];

        _outputValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _outputValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                                   weight:UIFontWeightMedium];
        _outputValueLabel.textColor = [SFTheme accentColor];
        _outputValueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_outputValueLabel];
        [self updateOutputLabel];

        [self addSubview:[self makeRowTitle:@"动态压缩" tag:502]];
        _compressorSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
        _compressorSwitch.transform = CGAffineTransformMakeScale(0.75, 0.75);
        _compressorSwitch.onTintColor = [SFTheme accentColor];
        _compressorSwitch.on = settings.maxCompressor;
        [_compressorSwitch addTarget:self
                              action:@selector(compressorChanged:)
                    forControlEvents:UIControlEventValueChanged];
        [self addSubview:_compressorSwitch];

        [self addSubview:[self makeRowTitle:@"末端软限幅" tag:503]];
        _limiterSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
        _limiterSwitch.transform = CGAffineTransformMakeScale(0.75, 0.75);
        _limiterSwitch.onTintColor = [SFTheme accentColor];
        _limiterSwitch.on = settings.maxLimiter;
        [_limiterSwitch addTarget:self
                           action:@selector(limiterChanged:)
                 forControlEvents:UIControlEventValueChanged];
        [self addSubview:_limiterSwitch];

        UILabel *note = [[UILabel alloc] initWithFrame:CGRectZero];
        note.tag = 504;
        note.text = @"60Hz/120Hz 搁架 · 3.2k presence · 10k air · 联动压缩＋末端限幅";
        note.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        note.font = [UIFont systemFontOfSize:8.0];
        note.textAlignment = NSTextAlignmentCenter;
        note.adjustsFontSizeToFitWidth = YES;
        note.minimumScaleFactor = 0.6;
        [self addSubview:note];
    }
    return self;
}

- (NSString * _Nonnull (^)(float))formatterForIndex:(NSUInteger)index {
    switch (index) {
        case 0:
        case 1:
        case 2:
        case 3:
            return ^NSString *(float value) {
                return [NSString stringWithFormat:@"+%.1f dB", value];
            };
        case 4:
        case 5:
            return ^NSString *(float value) {
                return [NSString stringWithFormat:@"%d%%", (int)lroundf(value)];
            };
        case 6:
            return ^NSString *(float value) {
                return [NSString stringWithFormat:@"%.1f dB", value];
            };
        case 7:
            return ^NSString *(float value) {
                return [NSString stringWithFormat:@"%.1f:1", value];
            };
        default:
            return ^NSString *(float value) {
                return [NSString stringWithFormat:@"%.0f ms", value];
            };
    }
}

- (UILabel *)makeRowTitle:(NSString *)text tag:(NSInteger)tag {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.tag = tag;
    label.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    label.font = [UIFont systemFontOfSize:10.5];
    [self addSubview:label];
    return label;
}

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat width = self.bounds.size.width;
    CGFloat y = content.origin.y + 4.0;

    UILabel *enableTitle = (UILabel *)[self viewWithTag:500];
    enableTitle.frame = CGRectMake(18.0, y + 4.0, width - 100.0, 20.0);
    self.enableSwitch.center = CGPointMake(width - 18.0 - 25.0, y + 14.0);
    y += 34.0;

    CGFloat bottomReserved = 28.0 + 28.0 + 14.0 + 16.0; // output + switches + note
    CGFloat sliderArea = self.bounds.size.height - 88.0 - y - bottomReserved;
    CGFloat rowGap = 6.0;
    CGFloat rowHeight = MAX(70.0, (sliderArea - rowGap) / 2.0);
    CGFloat margin = 16.0;
    CGFloat usable = width - margin * 2.0;
    CGFloat itemWidth = MIN(54.0, MAX(40.0, usable / 5.0 - 6.0));
    CGFloat gap = (usable - itemWidth * 5.0) / 4.0;

    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        NSUInteger row = i / 5;
        NSUInteger column = i % 5;
        CGFloat rowY = y + row * (rowHeight + rowGap);
        self.sliders[i].frame = CGRectMake(margin + column * (itemWidth + gap), rowY,
                                           itemWidth, rowHeight);
    }
    y += rowHeight * 2.0 + rowGap + 6.0;

    UILabel *outputTitle = (UILabel *)[self viewWithTag:501];
    outputTitle.frame = CGRectMake(18.0, y + 4.0, 64.0, 20.0);
    self.outputSlider.frame = CGRectMake(84.0, y + 2.0, width - 84.0 - 82.0, 24.0);
    self.outputValueLabel.frame = CGRectMake(width - 78.0, y + 4.0, 64.0, 20.0);
    y += 30.0;

    UILabel *compressorTitle = (UILabel *)[self viewWithTag:502];
    compressorTitle.frame = CGRectMake(18.0, y + 2.0, 64.0, 20.0);
    self.compressorSwitch.center = CGPointMake(112.0, y + 14.0);
    UILabel *limiterTitle = (UILabel *)[self viewWithTag:503];
    limiterTitle.frame = CGRectMake(width / 2.0 + 10.0, y + 2.0, 80.0, 20.0);
    self.limiterSwitch.center = CGPointMake(width - 18.0 - 26.0, y + 14.0);

    UILabel *note = (UILabel *)[self viewWithTag:504];
    note.frame = CGRectMake(10.0, y + 32.0, width - 20.0, 14.0);
}

#pragma mark - Actions

- (void)applyAndSave {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    // Any Max edit must be audible immediately: enable the realtime master too.
    settings.applyToPlayback = YES;
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)enableChanged:(UISwitch *)sender {
    [SFEffectSettings sharedSettings].maxEnabled = sender.isOn;
    [self applyAndSave];
}

- (void)compressorChanged:(UISwitch *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.maxEnabled = YES;
    self.enableSwitch.on = YES;
    settings.maxCompressor = sender.isOn;
    [self applyAndSave];
}

- (void)limiterChanged:(UISwitch *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.maxEnabled = YES;
    self.enableSwitch.on = YES;
    settings.maxLimiter = sender.isOn;
    [self applyAndSave];
}

- (void)outputChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.maxEnabled = YES;
    self.enableSwitch.on = YES;
    settings.maxOutput = sender.value;
    [self updateOutputLabel];
    [self applyAndSave];
}

- (void)handleSliderChangeAtIndex:(NSUInteger)index value:(float)value {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.maxEnabled = YES;
    self.enableSwitch.on = YES;
    switch (index) {
        case 0: settings.maxSub = value; break;
        case 1: settings.maxBass = value; break;
        case 2: settings.maxPresence = value; break;
        case 3: settings.maxAir = value; break;
        case 4: settings.maxExciter = value / 100.0f; break;
        case 5: settings.maxWidth = value / 100.0f; break;
        case 6: settings.maxThreshold = value; break;
        case 7: settings.maxRatio = value; break;
        case 8: settings.maxAttack = value; break;
        case 9: settings.maxRelease = value; break;
        default: break;
    }
    [self applyAndSave];
}

- (void)updateOutputLabel {
    self.outputValueLabel.text =
        [NSString stringWithFormat:@"%+.1f dB", self.outputSlider.value];
}

@end
