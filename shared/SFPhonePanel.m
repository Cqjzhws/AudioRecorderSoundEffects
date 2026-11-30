//
//  SFPhonePanel.m
//  AudioRecorderSoundEffects
//
//  iPhone headphone-accommodation style controls: 平衡音 / 音域 / 明亮度
//  with per-type levels and a master strength.
//

#import <math.h>
#import "SFPhonePanel.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFTheme.h"

@interface SFPhonePanel ()
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UISegmentedControl *toneControl;
@property (nonatomic, strong) UISegmentedControl *vocalControl;
@property (nonatomic, strong) UISegmentedControl *brightnessControl;
@property (nonatomic, strong) UISlider *strengthSlider;
@property (nonatomic, strong) UILabel *strengthValueLabel;
@end

@implementation SFPhonePanel

- (instancetype)init {
    self = [super initWithTitle:@"iPhone 专区" panelHeight:380.0];
    if (self) {
        [self setTitleSymbol:@"iphone" color:[UIColor systemBlueColor]];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];

        _enableSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
        _enableSwitch.onTintColor = [SFTheme accentColor];
        _enableSwitch.on = settings.phoneEnabled;
        [_enableSwitch addTarget:self
                          action:@selector(enableChanged:)
                forControlEvents:UIControlEventValueChanged];
        [self addSubview:_enableSwitch];
        [self addSubview:[self makeRowTitle:@"启用 iPhone 专区" tag:400]];

        _toneControl = [self makeLevelControlWithTag:401
                                              action:@selector(toneChanged:)];
        _toneControl.selectedSegmentIndex = MAX(0, MIN(3, settings.phoneTone));
        [self addSubview:_toneControl];
        [self addSubview:[self makeRowTitle:@"平衡音" tag:410]];

        _vocalControl = [self makeLevelControlWithTag:402
                                               action:@selector(vocalChanged:)];
        _vocalControl.selectedSegmentIndex = MAX(0, MIN(3, settings.phoneVocal));
        [self addSubview:_vocalControl];
        [self addSubview:[self makeRowTitle:@"音域" tag:411]];

        _brightnessControl = [self makeLevelControlWithTag:403
                                                    action:@selector(brightnessChanged:)];
        _brightnessControl.selectedSegmentIndex = MAX(0, MIN(3, settings.phoneBrightness));
        [self addSubview:_brightnessControl];
        [self addSubview:[self makeRowTitle:@"明亮度" tag:412]];

        [self addSubview:[self makeRowTitle:@"总强度" tag:413]];
        _strengthSlider = [[UISlider alloc] initWithFrame:CGRectZero];
        _strengthSlider.minimumValue = 0.0f;
        _strengthSlider.maximumValue = 1.0f;
        _strengthSlider.value = settings.phoneStrength;
        _strengthSlider.minimumTrackTintColor = [SFTheme sliderTrack];
        _strengthSlider.maximumTrackTintColor = [SFTheme sliderTrack];
        [_strengthSlider setThumbImage:[SFTheme roundThumbImage]
                              forState:UIControlStateNormal];
        [_strengthSlider addTarget:self
                            action:@selector(strengthChanged:)
                  forControlEvents:UIControlEventValueChanged];
        [self addSubview:_strengthSlider];

        _strengthValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _strengthValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.0
                                                                    weight:UIFontWeightMedium];
        _strengthValueLabel.textColor = [SFTheme accentColor];
        _strengthValueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_strengthValueLabel];
        [self updateStrengthLabel];

        UILabel *note = [[UILabel alloc] initWithFrame:CGRectZero];
        note.tag = 420;
        note.text = @"平衡音→低频/中频；音域→500Hz–4kHz＋短延迟；明亮度→4k–16kHz";
        note.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        note.font = [UIFont systemFontOfSize:8.0];
        note.textAlignment = NSTextAlignmentCenter;
        note.adjustsFontSizeToFitWidth = YES;
        note.minimumScaleFactor = 0.6;
        [self addSubview:note];
    }
    return self;
}

- (UILabel *)makeRowTitle:(NSString *)text tag:(NSInteger)tag {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.tag = tag;
    label.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    label.font = [UIFont systemFontOfSize:11.0];
    [self addSubview:label];
    return label;
}

- (UISegmentedControl *)makeLevelControlWithTag:(NSInteger)tag
                                         action:(SEL)action {
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger i = 0; i < 4; i++) {
        [items addObject:kSFPhoneLevelNames[i]];
    }
    UISegmentedControl *control = [[UISegmentedControl alloc] initWithItems:items];
    control.tag = tag;
    control.tintColor = [SFTheme accentColor];
    if (@available(iOS 13.0, *)) {
        control.selectedSegmentTintColor = [UIColor colorWithWhite:0.28 alpha:1.0];
    }
    NSDictionary *attributes = @{NSForegroundColorAttributeName: [UIColor whiteColor],
                                 NSFontAttributeName: [UIFont systemFontOfSize:11.0]};
    [control setTitleTextAttributes:attributes forState:UIControlStateNormal];
    [control setTitleTextAttributes:attributes forState:UIControlStateSelected];
    [control addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    return control;
}

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat width = self.bounds.size.width;
    CGFloat y = content.origin.y + 4.0;

    UILabel *enableTitle = (UILabel *)[self viewWithTag:400];
    enableTitle.frame = CGRectMake(18.0, y + 4.0, width - 100.0, 20.0);
    self.enableSwitch.center = CGPointMake(width - 18.0 - 25.0, y + 14.0);
    y += 34.0;

    CGFloat rowHeight = 30.0;
    CGFloat rowGap = 10.0;
    CGFloat controlWidth = MIN(190.0, width - 120.0);
    NSArray<NSNumber *> *tags = @[@410, @411, @412];
    NSArray<UISegmentedControl *> *controls =
        @[self.toneControl, self.vocalControl, self.brightnessControl];
    for (NSUInteger i = 0; i < controls.count; i++) {
        UILabel *title = (UILabel *)[self viewWithTag:tags[i].integerValue];
        title.frame = CGRectMake(18.0, y + 5.0, 70.0, 20.0);
        controls[i].frame = CGRectMake(width - 18.0 - controlWidth, y,
                                       controlWidth, rowHeight);
        y += rowHeight + rowGap;
    }

    y += 6.0;
    UILabel *strengthTitle = (UILabel *)[self viewWithTag:413];
    strengthTitle.frame = CGRectMake(18.0, y, 80.0, 20.0);
    self.strengthValueLabel.frame = CGRectMake(width - 70.0, y, 52.0, 20.0);
    y += 24.0;
    self.strengthSlider.frame = CGRectMake(18.0, y, width - 36.0, 24.0);
    y += 34.0;

    UILabel *note = (UILabel *)[self viewWithTag:420];
    note.frame = CGRectMake(10.0, y, width - 20.0, 14.0);
}

#pragma mark - Actions

- (void)applyAndSave {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)enableChanged:(UISwitch *)sender {
    [SFEffectSettings sharedSettings].phoneEnabled = sender.isOn;
    [self applyAndSave];
}

- (void)toneChanged:(UISegmentedControl *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.phoneEnabled = YES;
    self.enableSwitch.on = YES;
    settings.phoneTone = sender.selectedSegmentIndex;
    [self applyAndSave];
}

- (void)vocalChanged:(UISegmentedControl *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.phoneEnabled = YES;
    self.enableSwitch.on = YES;
    settings.phoneVocal = sender.selectedSegmentIndex;
    [self applyAndSave];
}

- (void)brightnessChanged:(UISegmentedControl *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.phoneEnabled = YES;
    self.enableSwitch.on = YES;
    settings.phoneBrightness = sender.selectedSegmentIndex;
    [self applyAndSave];
}

- (void)strengthChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.phoneEnabled = YES;
    self.enableSwitch.on = YES;
    settings.phoneStrength = sender.value;
    [self updateStrengthLabel];
    [self applyAndSave];
}

- (void)updateStrengthLabel {
    self.strengthValueLabel.text =
        [NSString stringWithFormat:@"%ld%%", (long)lroundf(self.strengthSlider.value * 100.0f)];
}

@end
