//
//  SFTeslaPanel.m
//  AudioRecorderSoundEffects
//
//  Tesla Model Y style audio profile: 5-band EQ, immersion, balance/fader.
//  Parameters are stored independently from the standard section.
//

#import <math.h>
#import "SFTeslaPanel.h"
#import "SFVerticalSlider.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFTheme.h"

@interface SFTeslaPanel ()
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) NSArray<UIButton *> *presetButtons;
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@property (nonatomic, strong) UISegmentedControl *immersionControl;
@property (nonatomic, strong) UISlider *balanceSlider;
@property (nonatomic, strong) UILabel *balanceValueLabel;
@property (nonatomic, strong) UILabel *fadeValueLabel;
@property (nonatomic, strong) UILabel *noteLabel;
@end

@implementation SFTeslaPanel

- (instancetype)init {
    self = [super initWithTitle:@"特斯拉专区" panelHeight:565.0];
    if (self) {
        [self setTitleSymbol:@"car.fill" color:[UIColor systemRedColor]];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];

        _enableSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
        _enableSwitch.onTintColor = [SFTheme accentColor];
        _enableSwitch.on = settings.teslaEnabled;
        [_enableSwitch addTarget:self
                          action:@selector(enableChanged:)
                forControlEvents:UIControlEventValueChanged];
        [self addSubview:_enableSwitch];

        UILabel *enableTitle = [self makeRowTitle:@"启用特斯拉专区" tag:303];
        [self addSubview:enableTitle];

        NSMutableArray<UIButton *> *presetButtons = [NSMutableArray array];
        for (NSUInteger i = 0; i < SF_TESLA_PRESET_COUNT; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            [button setTitle:kSFTeslaPresetNames[i] forState:UIControlStateNormal];
            button.titleLabel.font = [UIFont systemFontOfSize:10.5];
            button.titleLabel.adjustsFontSizeToFitWidth = YES;
            button.titleLabel.minimumScaleFactor = 0.7;
            button.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
            button.layer.cornerRadius = 5.0;
            button.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
            button.layer.borderColor = [SFTheme panelBorder].CGColor;
            button.tag = (NSInteger)i;
            [button addTarget:self
                       action:@selector(presetTapped:)
             forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:button];
            [presetButtons addObject:button];
        }
        _presetButtons = presetButtons;

        _immersionControl =
            [[UISegmentedControl alloc] initWithItems:@[@"关", @"标准", @"高"]];
        [self styleSegmented:_immersionControl];
        _immersionControl.selectedSegmentIndex = MAX(0, MIN(2, settings.teslaImmersion));
        [_immersionControl addTarget:self
                              action:@selector(immersionChanged:)
                    forControlEvents:UIControlEventValueChanged];
        [self addSubview:_immersionControl];

        UILabel *immersionTitle = [self makeRowTitle:@"沉浸式" tag:302];
        [self addSubview:immersionTitle];

        NSMutableArray<SFVerticalSlider *> *sliders = [NSMutableArray array];
        for (NSUInteger i = 0; i < 5; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFTeslaBandCaptions[i]];
            slider.minimumValue = -12.0f;
            slider.maximumValue = 12.0f;
            slider.resetValue = 0.0f;
            slider.valueFormatter = ^NSString *(float value) {
                return [NSString stringWithFormat:@"%+.1f dB", value];
            };
            slider.value = [settings teslaGainAtIndex:i];
            __weak typeof(self) weakSelf = self;
            slider.onValueChanged = ^(float value) {
                __strong typeof(weakSelf) self = weakSelf;
                [self handleSliderChangeAtIndex:i value:value];
            };
            [self addSubview:slider];
            [sliders addObject:slider];
        }
        _sliders = sliders;

        _balanceSlider = [[UISlider alloc] initWithFrame:CGRectZero];
        _balanceSlider.minimumValue = -1.0f;
        _balanceSlider.maximumValue = 1.0f;
        _balanceSlider.value = settings.teslaBalance;
        _balanceSlider.minimumTrackTintColor = [SFTheme sliderTrack];
        _balanceSlider.maximumTrackTintColor = [SFTheme sliderTrack];
        [_balanceSlider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        [_balanceSlider addTarget:self
                           action:@selector(balanceChanged:)
                 forControlEvents:UIControlEventValueChanged];
        [self addSubview:_balanceSlider];

        UILabel *balanceTitle = [self makeRowTitle:@"左右平衡" tag:300];
        [self addSubview:balanceTitle];

        _balanceValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _balanceValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                                   weight:UIFontWeightMedium];
        _balanceValueLabel.textColor = [SFTheme accentColor];
        _balanceValueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_balanceValueLabel];

        UISlider *fadeSlider = [[UISlider alloc] initWithFrame:CGRectZero];
        fadeSlider.minimumValue = -1.0f;
        fadeSlider.maximumValue = 1.0f;
        fadeSlider.value = 0.0f;
        fadeSlider.enabled = NO;
        fadeSlider.userInteractionEnabled = NO;
        fadeSlider.minimumTrackTintColor = [UIColor colorWithWhite:0.3 alpha:1.0];
        fadeSlider.maximumTrackTintColor = [UIColor colorWithWhite:0.3 alpha:1.0];
        [fadeSlider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        fadeSlider.alpha = 0.5;
        fadeSlider.tag = 200;
        [self addSubview:fadeSlider];

        UILabel *fadeTitle = [self makeRowTitle:@"前后衰减" tag:301];
        [self addSubview:fadeTitle];

        _fadeValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _fadeValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                                weight:UIFontWeightMedium];
        _fadeValueLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _fadeValueLabel.textAlignment = NSTextAlignmentRight;
        _fadeValueLabel.text = @"不适用";
        [self addSubview:_fadeValueLabel];

        _noteLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _noteLabel.text = @"低音 125/250 · 中低音 500/1k · 中音 2k/4k · 中高音 8k/16k · 高音 32k/64k（Hz）";
        _noteLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _noteLabel.font = [UIFont systemFontOfSize:8.0];
        _noteLabel.textAlignment = NSTextAlignmentCenter;
        _noteLabel.adjustsFontSizeToFitWidth = YES;
        _noteLabel.minimumScaleFactor = 0.6;
        [self addSubview:_noteLabel];

        [self refreshPresetButtons];
        [self updateBalanceLabel];
    }
    return self;
}

- (UILabel *)makeRowTitle:(NSString *)text tag:(NSInteger)tag {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.tag = tag;
    label.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    label.font = [UIFont systemFontOfSize:10.0];
    [self addSubview:label];
    return label;
}

- (void)styleSegmented:(UISegmentedControl *)control {
    control.tintColor = [SFTheme accentColor];
    if (@available(iOS 13.0, *)) {
        control.selectedSegmentTintColor = [UIColor colorWithWhite:0.28 alpha:1.0];
    }
    NSDictionary *attributes = @{NSForegroundColorAttributeName: [UIColor whiteColor],
                                 NSFontAttributeName: [UIFont systemFontOfSize:11.0]};
    [control setTitleTextAttributes:attributes forState:UIControlStateNormal];
    [control setTitleTextAttributes:attributes forState:UIControlStateSelected];
}

#pragma mark - Layout

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat width = self.bounds.size.width;
    CGFloat y = content.origin.y + 4.0;

    UILabel *enableTitle = (UILabel *)[self viewWithTag:303];
    enableTitle.frame = CGRectMake(18.0, y + 4.0, width - 100.0, 20.0);
    self.enableSwitch.center = CGPointMake(width - 18.0 - 25.0, y + 14.0);
    y += 34.0;

    CGFloat gap = 5.0;
    NSUInteger presetCount = self.presetButtons.count;
    NSUInteger columns = 5;
    CGFloat buttonHeight = 26.0;
    CGFloat rowGap = 4.0;
    CGFloat buttonWidth = (width - 24.0 - gap * (CGFloat)(columns - 1)) / (CGFloat)columns;
    for (NSUInteger i = 0; i < presetCount; i++) {
        NSUInteger row = i / columns;
        NSUInteger column = i % columns;
        self.presetButtons[i].frame =
            CGRectMake(12.0 + (CGFloat)column * (buttonWidth + gap),
                       y + (CGFloat)row * (buttonHeight + rowGap),
                       buttonWidth, buttonHeight);
    }
    NSUInteger presetRows = (presetCount + columns - 1) / columns;
    y += (CGFloat)presetRows * (buttonHeight + rowGap) + 4.0;

    UILabel *immersionTitle = (UILabel *)[self viewWithTag:302];
    immersionTitle.frame = CGRectMake(18.0, y + 5.0, 60.0, 20.0);
    self.immersionControl.frame = CGRectMake(width - 18.0 - 170.0, y, 170.0, 28);
    y = CGRectGetMaxY(self.immersionControl.frame) + 8.0;

    // Bottom fixed rows (balance + fade + note).
    CGFloat noteHeight = 12.0;
    CGFloat bottomRows = 2 * 30.0 + noteHeight + 10.0;
    CGFloat sliderBottom = self.bounds.size.height - 88.0 - bottomRows;
    CGFloat sliderHeight = MAX(24.0, sliderBottom - y);
    CGFloat margin = 22.0;
    CGFloat usable = width - margin * 2.0;
    CGFloat count = (CGFloat)self.sliders.count;
    CGFloat itemWidth = MIN(52.0, MAX(30.0, usable / MAX(1.0, count) - 6.0));
    CGFloat itemGap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        self.sliders[i].frame = CGRectMake(margin + i * (itemWidth + itemGap), y,
                                           itemWidth, sliderHeight);
    }

    CGFloat rowY = y + sliderHeight + 2.0;
    UILabel *balanceTitle = [self viewWithTag:300];
    balanceTitle.frame = CGRectMake(14.0, rowY + 4.0, 44.0, 20.0);
    self.balanceSlider.frame = CGRectMake(60.0, rowY + 2.0, width - 60.0 - 74.0, 24.0);
    self.balanceValueLabel.frame = CGRectMake(width - 70.0, rowY + 4.0, 58.0, 20.0);
    rowY += 30.0;

    UILabel *fadeTitle = [self viewWithTag:301];
    fadeTitle.frame = CGRectMake(14.0, rowY + 4.0, 60.0, 20.0);
    UISlider *fadeSlider = (UISlider *)[self viewWithTag:200];
    fadeSlider.frame = CGRectMake(76.0, rowY + 2.0, width - 76.0 - 74.0, 24.0);
    self.fadeValueLabel.frame = CGRectMake(width - 70.0, rowY + 4.0, 58.0, 20.0);

    self.noteLabel.frame = CGRectMake(10.0, rowY + 26.0, width - 20.0, noteHeight);
}

#pragma mark - Actions

- (void)enableChanged:(UISwitch *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = sender.isOn;
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)presetTapped:(UIButton *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    [settings applyTeslaPresetAtIndex:sender.tag];
    [self refreshFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)handleSliderChangeAtIndex:(NSUInteger)index value:(float)value {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    [settings setTeslaGain:value atIndex:index];
    settings.teslaPresetIndex = -1;
    settings.teslaPresetName = @"自定义";
    [self refreshPresetButtons];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)immersionChanged:(UISegmentedControl *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    settings.teslaImmersion = sender.selectedSegmentIndex;
    settings.teslaPresetIndex = -1;
    settings.teslaPresetName = @"自定义";
    [self refreshPresetButtons];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)balanceChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    settings.teslaBalance = sender.value;
    [self updateBalanceLabel];
    [settings save];
    [SFEffectChain applyAllSettings];
}

#pragma mark - Refresh

- (void)refreshPresetButtons {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    for (NSUInteger i = 0; i < self.presetButtons.count; i++) {
        UIButton *button = self.presetButtons[i];
        BOOL selected = (settings.teslaPresetIndex == (NSInteger)i);
        [button setTitleColor:(selected ? [SFTheme accentColor] : [UIColor whiteColor])
                     forState:UIControlStateNormal];
        button.layer.borderColor = (selected ? [SFTheme accentColor].CGColor
                                             : [SFTheme panelBorder].CGColor);
    }
}

- (void)refreshFromSettings {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    self.enableSwitch.on = settings.teslaEnabled;
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        [self.sliders[i] setValueSilently:[settings teslaGainAtIndex:i]];
    }
    self.immersionControl.selectedSegmentIndex = MAX(0, MIN(2, settings.teslaImmersion));
    self.balanceSlider.value = settings.teslaBalance;
    [self updateBalanceLabel];
    [self refreshPresetButtons];
}

- (void)updateBalanceLabel {
    float value = self.balanceSlider.value;
    if (fabsf(value) < 0.02f) {
        self.balanceValueLabel.text = @"居中";
    } else if (value < 0.0f) {
        self.balanceValueLabel.text =
            [NSString stringWithFormat:@"左 %d%%", (int)lroundf(-value * 100.0f)];
    } else {
        self.balanceValueLabel.text =
            [NSString stringWithFormat:@"右 %d%%", (int)lroundf(value * 100.0f)];
    }
}

@end
