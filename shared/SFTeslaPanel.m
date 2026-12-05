//
//  SFTeslaPanel.m
//  AudioRecorderSoundEffects
//
//  Tesla Model Y style audio profile: 10-band EQ (32 Hz - 16 kHz), immersion,
//  balance/fader.  Parameters are stored independently from the standard
//  section.
//

#import <math.h>
#import "SFTeslaPanel.h"
#import "SFMeterView.h"
#import "SFEQCurveView.h"
#import "SFVerticalSlider.h"
#import "SFSlider.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFTheme.h"

@interface SFTeslaPanel ()
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) SFMeterView *meterView;
@property (nonatomic, strong) NSArray<UIButton *> *presetButtons;
@property (nonatomic, assign) NSInteger presetSelectionIndex;
@property (nonatomic, assign) NSInteger presetSelectionTotal;
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@property (nonatomic, strong) SFEQCurveView *eqCurveView;
@property (nonatomic, strong) UISlider *immersionSlider;
@property (nonatomic, strong) UILabel *immersionValueLabel;
@property (nonatomic, strong) UISlider *widthSlider;
@property (nonatomic, strong) UILabel *widthValueLabel;
@property (nonatomic, strong) UISlider *crossfeedSlider;
@property (nonatomic, strong) UILabel *crossfeedValueLabel;
@property (nonatomic, strong) UISlider *haasSlider;
@property (nonatomic, strong) UILabel *haasValueLabel;
@property (nonatomic, strong) UISlider *balanceSlider;
@property (nonatomic, strong) UILabel *balanceValueLabel;
@property (nonatomic, strong) UIButton *savePresetButton;
@property (nonatomic, strong) UISlider *preGainSlider;
@property (nonatomic, strong) UILabel *preGainValueLabel;
@property (nonatomic, strong) UILabel *noteLabel;

- (UISlider *)addRowSliderWithTitle:(NSString *)title
                                tag:(NSInteger)tag
                                min:(float)minimum
                                max:(float)maximum
                              value:(float)value
                             action:(SEL)action
                         valueLabel:(UILabel * __strong *)outLabel;
- (void)widthChanged:(UISlider *)sender;
- (void)crossfeedChanged:(UISlider *)sender;
- (void)haasChanged:(UISlider *)sender;
- (void)applyCurveValues:(NSArray<NSNumber *> *)values;
- (void)markPresetCustom;
- (void)presetLongPressed:(UILongPressGestureRecognizer *)recognizer;
- (void)savePresetTapped;
- (void)commitPresetNamed:(NSString *)name;
- (void)confirmOverwritePresetNamed:(NSString *)name;
- (void)showSimpleAlert:(NSString *)title message:(NSString *)message;
- (UIViewController *)topViewController;
- (void)presentAlert:(UIAlertController *)alert;
@end

@implementation SFTeslaPanel

- (instancetype)init {
    self = [super initWithTitle:@"座舱声场调校" panelHeight:720.0];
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

        UILabel *enableTitle = [self makeRowTitle:@"启用座舱声场调校" tag:303];
        [self addSubview:enableTitle];

        _meterView = [[SFMeterView alloc] init];
        [self addSubview:_meterView];

        // Fixed 5-column grid of preset buttons (no scroll container).
        NSMutableArray<UIButton *> *presetButtons = [NSMutableArray array];
        NSUInteger buttonCount = SF_TESLA_PRESET_COUNT + SF_TESLA_CUSTOM_MAX;
        for (NSUInteger i = 0; i < buttonCount; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            [SFTheme stylePresetButton:button selected:NO];
            button.titleLabel.lineBreakMode = NSLineBreakByCharWrapping;
            button.tag = (NSInteger)i;
            [button addTarget:self
                       action:@selector(presetTapped:)
             forControlEvents:UIControlEventTouchUpInside];
            UILongPressGestureRecognizer *lp =
                [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                              action:@selector(presetLongPressed:)];
            lp.minimumPressDuration = 0.6;
            lp.allowableMovement = 12.0;
            lp.cancelsTouchesInView = YES;
            [button addGestureRecognizer:lp];
            [self addSubview:button];
            [presetButtons addObject:button];
        }
        _presetButtons = presetButtons;
        _presetSelectionIndex = -2;

        _savePresetButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_savePresetButton setTitle:@"保存为自定义预设" forState:UIControlStateNormal];
        [SFTheme styleSecondaryButton:_savePresetButton];

        UILabel *presetCaption = [[UILabel alloc] initWithFrame:CGRectZero];
        presetCaption.text = @"预设";
        presetCaption.tag = 320;
        presetCaption.textColor = [SFTheme accentColor];
        presetCaption.font = [UIFont systemFontOfSize:10.5
                                               weight:UIFontWeightSemibold];
        [self addSubview:presetCaption];
        [_savePresetButton addTarget:self
                              action:@selector(savePresetTapped)
                    forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_savePresetButton];

        UILabel *immersionLabel = nil;
        _immersionSlider = [self addRowSliderWithTitle:@"沉浸式" tag:302
                                                   min:0.0f
                                                   max:1.0f
                                                 value:MIN(1.0f, MAX(0.0f, settings.teslaImmersion))
                                                action:@selector(immersionChanged:)
                                            valueLabel:&immersionLabel];
        _immersionValueLabel = immersionLabel;
        [self updateImmersionLabel];

        UILabel *eqSectionTitle = [self makeRowTitle:@"十段参量均衡" tag:313];
        eqSectionTitle.font = [UIFont systemFontOfSize:10.5
                                               weight:UIFontWeightSemibold];
        eqSectionTitle.textColor = [SFTheme accentColor];

        NSMutableArray<SFVerticalSlider *> *sliders = [NSMutableArray array];
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFTeslaBandCaptions[i]];
            slider.minimumValue = -12.0f;
            slider.maximumValue = 12.0f;
            slider.resetValue = 0.0f;
            slider.valueFormatter = ^NSString *(float value) {
                return [NSString stringWithFormat:@"%+.1f", value];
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
        __weak typeof(self) weakSelf = self;

        // Smooth curve over the 10 bands: dragging the line itself moves every
        // band together, while the individual sliders keep working underneath.
        _eqCurveView = [[SFEQCurveView alloc] initWithFrame:CGRectZero];
        _eqCurveView.bandCount = SF_TESLA_BAND_COUNT;
        _eqCurveView.minimumValue = -12.0f;
        _eqCurveView.maximumValue = 12.0f;
        _eqCurveView.plotTopInset = 15.0;
        _eqCurveView.plotBottomInset = 16.0;
        _eqCurveView.valueAtIndex = ^float(NSUInteger index) {
            __strong typeof(weakSelf) self = weakSelf;
            if (self && index < self.sliders.count) {
                return self.sliders[index].value;
            }
            return 0.0f;
        };
        _eqCurveView.onValuesChanged = ^(NSArray<NSNumber *> *values) {
            __strong typeof(weakSelf) self = weakSelf;
            [self applyCurveValues:values];
        };
        [self addSubview:_eqCurveView];

        // Three independent spatial sliders: width / cross-feed / Haas.
        UILabel *widthLabel = nil;
        _widthSlider = [self addRowSliderWithTitle:@"声场宽度" tag:310
                                               min:0.0f
                                               max:1.0f
                                             value:MIN(1.0f, MAX(0.0f, settings.teslaSpatialWidth))
                                            action:@selector(widthChanged:)
                                        valueLabel:&widthLabel];
        _widthValueLabel = widthLabel;

        UILabel *crossfeedLabel = nil;
        _crossfeedSlider = [self addRowSliderWithTitle:@"交叉馈送" tag:311
                                                   min:0.0f
                                                   max:0.35f
                                                 value:MIN(0.35f, MAX(0.0f, settings.teslaCrossfeed))
                                                action:@selector(crossfeedChanged:)
                                            valueLabel:&crossfeedLabel];
        _crossfeedValueLabel = crossfeedLabel;

        UILabel *haasLabel = nil;
        _haasSlider = [self addRowSliderWithTitle:@"哈斯延时" tag:312
                                              min:0.0f
                                              max:12.0f
                                            value:MIN(12.0f, MAX(0.0f, settings.teslaHaasMs))
                                           action:@selector(haasChanged:)
                                       valueLabel:&haasLabel];
        _haasValueLabel = haasLabel;

        _balanceSlider = [[SFSlider alloc] initWithFrame:CGRectZero];
        _balanceSlider.minimumValue = -1.0f;
        _balanceSlider.maximumValue = 1.0f;
        _balanceSlider.value = settings.teslaBalance;
        [_balanceSlider addTarget:self
                           action:@selector(balanceChanged:)
                 forControlEvents:UIControlEventValueChanged];
        [self addSubview:_balanceSlider];

        UILabel *balanceTitle = [self makeRowTitle:@"声道平衡" tag:300];
        [self addSubview:balanceTitle];

        _balanceValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _balanceValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                                   weight:UIFontWeightMedium];
        _balanceValueLabel.textColor = [SFTheme accentColor];
        _balanceValueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_balanceValueLabel];

        _preGainSlider = [[SFSlider alloc] initWithFrame:CGRectZero];
        _preGainSlider.minimumValue = -12.0f;
        _preGainSlider.maximumValue = 0.0f;
        _preGainSlider.value = [settings teslaEffectivePreGainDb];
        [_preGainSlider addTarget:self
                           action:@selector(preGainChanged:)
                 forControlEvents:UIControlEventValueChanged];
        [self addSubview:_preGainSlider];
        // Double-tap the slider to go back to the automatic headroom value.
        UITapGestureRecognizer *preGainDoubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(preGainDoubleTapped:)];
        preGainDoubleTap.numberOfTapsRequired = 2;
        preGainDoubleTap.cancelsTouchesInView = NO;
        [_preGainSlider addGestureRecognizer:preGainDoubleTap];

        UILabel *preGainTitle = [self makeRowTitle:@"余量管理" tag:301];
        [self addSubview:preGainTitle];

        _preGainValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _preGainValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                                   weight:UIFontWeightMedium];
        _preGainValueLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _preGainValueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_preGainValueLabel];

        _noteLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _noteLabel.text = @"32 · 64 · 125 · 250 · 500 · 1k · 2k · 4k · 8k · 16k（Hz）长按微调 / 双击复位 / 拖红线整体升降";
        _noteLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _noteLabel.font = [UIFont systemFontOfSize:8.0];
        _noteLabel.textAlignment = NSTextAlignmentCenter;
        _noteLabel.adjustsFontSizeToFitWidth = YES;
        _noteLabel.minimumScaleFactor = 0.6;
        [self addSubview:_noteLabel];

        [self refreshPresetName];
        [self updateBalanceLabel];
        [self updateSpatialLabels];
        [self updatePreGainLabel];
    }
    return self;
}

- (UILabel *)makeRowTitle:(NSString *)text tag:(NSInteger)tag {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.tag = tag;
    label.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    label.font = [UIFont systemFontOfSize:11.0];
    [self addSubview:label];
    return label;
}

- (UISlider *)addRowSliderWithTitle:(NSString *)title
                                tag:(NSInteger)tag
                                min:(float)minimum
                                max:(float)maximum
                              value:(float)value
                             action:(SEL)action
                         valueLabel:(UILabel * __strong *)outLabel {
    [self makeRowTitle:title tag:tag];

    SFSlider *slider = [[SFSlider alloc] initWithFrame:CGRectZero];
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.value = value;
    [slider addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [self addSubview:slider];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                   weight:UIFontWeightMedium];
    label.textColor = [SFTheme accentColor];
    label.textAlignment = NSTextAlignmentRight;
    [self addSubview:label];
    if (outLabel) {
        *outLabel = label;
    }
    return slider;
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

    self.meterView.frame = CGRectMake(12.0, y, width - 24.0, 26.0);
    y += 30.0;

    UILabel *presetCaption = (UILabel *)[self viewWithTag:320];
    presetCaption.frame = CGRectMake(18.0, y + 6.0, 70.0, 16.0);
    self.savePresetButton.frame = CGRectMake(width * 0.40, y,
                                             width * 0.60 - 16.0, 26.0);
    y += 30.0;

    // Fixed preset grid: 5 columns, rows from the actual button count.
    const NSUInteger columns = 5;
    const CGFloat gap = 5.0;
    const CGFloat rowGap = 5.0;
    const CGFloat buttonHeight = 34.0;
    CGFloat buttonWidth = (width - 24.0 - gap * (CGFloat)(columns - 1)) /
                          (CGFloat)columns;
    NSUInteger visibleCount = (NSUInteger)MAX(0, [[SFEffectSettings sharedSettings] totalPresetCount]);
    visibleCount = MIN(visibleCount, self.presetButtons.count);
    for (NSUInteger i = 0; i < visibleCount; i++) {
        NSUInteger row = i / columns;
        NSUInteger column = i % columns;
        self.presetButtons[i].frame =
            CGRectMake(12.0 + (CGFloat)column * (buttonWidth + gap),
                       y + (CGFloat)row * (buttonHeight + rowGap),
                       buttonWidth, buttonHeight);
    }
    NSUInteger rows = (visibleCount + columns - 1) / columns;
    y += (CGFloat)rows * (buttonHeight + rowGap) + 6.0;

    UILabel *immersionTitle = (UILabel *)[self viewWithTag:302];
    immersionTitle.frame = CGRectMake(18.0, y + 5.0, 60.0, 20.0);
    CGFloat immersionValueWidth = 40.0;
    CGFloat immersionSliderWidth = 150.0;
    self.immersionValueLabel.frame =
        CGRectMake(width - 18.0 - immersionValueWidth, y + 5.0,
                   immersionValueWidth, 20.0);
    self.immersionSlider.frame =
        CGRectMake(width - 18.0 - immersionValueWidth - 8.0 - immersionSliderWidth,
                   y, immersionSliderWidth, 28.0);
    y += 28.0 + 8.0;

    UILabel *eqTitle = (UILabel *)[self viewWithTag:313];
    eqTitle.frame = CGRectMake(14.0, y, 160.0, 16.0);
    y += 18.0;

    // Bottom fixed rows (three spatial sliders + balance + pre-gain + note).
    CGFloat noteHeight = 12.0;
    CGFloat bottomRows = 5 * 30.0 + noteHeight + 10.0;
    CGFloat sliderBottom = self.bounds.size.height - 88.0 - bottomRows;
    CGFloat sliderHeight = MAX(24.0, sliderBottom - y);
    CGFloat margin = 22.0;
    CGFloat usable = width - margin * 2.0;
    CGFloat count = (CGFloat)self.sliders.count;
    CGFloat itemWidth = MIN(52.0, MAX(20.0, usable / MAX(1.0, count) - 6.0));
    CGFloat itemGap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        self.sliders[i].frame = CGRectMake(margin + i * (itemWidth + itemGap), y,
                                           itemWidth, sliderHeight);
    }
    self.eqCurveView.frame = CGRectMake(margin, y, usable, sliderHeight);
    self.eqCurveView.columnWidth = itemWidth;
    self.eqCurveView.columnGap = itemGap;
    [self.eqCurveView reload];

    CGFloat rowY = y + sliderHeight + 2.0;
    UILabel *widthTitle = [self viewWithTag:310];
    widthTitle.frame = CGRectMake(14.0, rowY + 4.0, 70.0, 20.0);
    self.widthSlider.frame = CGRectMake(82.0, rowY + 2.0, width - 82.0 - 70.0, 24.0);
    self.widthValueLabel.frame = CGRectMake(width - 68.0, rowY + 4.0, 56.0, 20.0);
    rowY += 30.0;

    UILabel *crossfeedTitle = [self viewWithTag:311];
    crossfeedTitle.frame = CGRectMake(14.0, rowY + 4.0, 70.0, 20.0);
    self.crossfeedSlider.frame = CGRectMake(82.0, rowY + 2.0, width - 82.0 - 70.0, 24.0);
    self.crossfeedValueLabel.frame = CGRectMake(width - 68.0, rowY + 4.0, 56.0, 20.0);
    rowY += 30.0;

    UILabel *haasTitle = [self viewWithTag:312];
    haasTitle.frame = CGRectMake(14.0, rowY + 4.0, 70.0, 20.0);
    self.haasSlider.frame = CGRectMake(82.0, rowY + 2.0, width - 82.0 - 80.0, 24.0);
    self.haasValueLabel.frame = CGRectMake(width - 78.0, rowY + 4.0, 66.0, 20.0);
    rowY += 30.0;

    UILabel *balanceTitle = [self viewWithTag:300];
    balanceTitle.frame = CGRectMake(14.0, rowY + 4.0, 58.0, 20.0);
    self.balanceSlider.frame = CGRectMake(74.0, rowY + 2.0, width - 74.0 - 74.0, 24.0);
    self.balanceValueLabel.frame = CGRectMake(width - 70.0, rowY + 4.0, 58.0, 20.0);
    rowY += 30.0;

    UILabel *preGainTitle = [self viewWithTag:301];
    preGainTitle.frame = CGRectMake(14.0, rowY + 4.0, 60.0, 20.0);
    self.preGainSlider.frame = CGRectMake(76.0, rowY + 2.0, width - 76.0 - 78.0, 24.0);
    self.preGainValueLabel.frame = CGRectMake(width - 74.0, rowY + 4.0, 62.0, 20.0);

    // Keep the hint below the pre-gain row; placing it at rowY + 4 drew it on
    // top of the pre-gain slider because it is added last.
    self.noteLabel.frame = CGRectMake(10.0, rowY + 26.0, width - 20.0, noteHeight);
}

#pragma mark - Actions

- (void)enableChanged:(UISwitch *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = sender.isOn;
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)presetTapped:(UIButton *)sender {
    [self applyPresetAtIndex:sender.tag];
}

- (void)applyPresetAtIndex:(NSInteger)index {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    if (![settings applyPresetAtIndex:index]) {
        return;
    }
    [self refreshFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)presetLongPressed:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) {
        return;
    }
    NSInteger index = recognizer.view.tag;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    if (index < SF_TESLA_PRESET_COUNT || index >= [settings totalPresetCount]) {
        return; // built-in presets are fixed; only custom ones can be deleted.
    }
    NSString *name = [settings presetNameAtIndex:index];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"删除自定义预设"
                                            message:[NSString stringWithFormat:@"「%@」及其参数将被删除。", name]
                                     preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings deleteCustomPresetAtCustomIndex:index - SF_TESLA_PRESET_COUNT];
        [self refreshFromSettings];
        [self setNeedsLayout];
        [SFEffectChain applyAllSettings];
    }]];
    [self presentAlert:alert];
}

- (void)savePresetTapped {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"保存为自定义预设"
                                            message:@"保存当前十段参量均衡、空间渲染、声场与余量管理等全部参数。"
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"预设名称";
        NSString *current = settings.teslaPresetName;
        textField.text = [current isEqualToString:@"自定义"] ? @"" : current;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        NSString *name = alert.textFields.firstObject.text ?: @"";
        [self commitPresetNamed:name];
    }]];
    [self presentAlert:alert];
}

- (void)commitPresetNamed:(NSString *)name {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    NSString *trimmed = [name stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        [self showSimpleAlert:@"无法保存" message:@"预设名称不能为空。"];
        return;
    }
    if ([settings customPresetIndexForName:trimmed] >= 0) {
        [self confirmOverwritePresetNamed:trimmed];
        return;
    }
    if ([settings customPresetCount] >= SF_TESLA_CUSTOM_MAX) {
        [self showSimpleAlert:@"无法保存"
                      message:[NSString stringWithFormat:
                               @"最多 %d 个自定义预设，请长按列表中的自定义预设删除一个。",
                               SF_TESLA_CUSTOM_MAX]];
        return;
    }
    if ([settings saveCustomPresetNamed:trimmed overwrite:NO] < 0) {
        [self showSimpleAlert:@"无法保存" message:@"自定义预设已满。"];
        return;
    }
    [self refreshFromSettings];
    [self setNeedsLayout];
    [SFEffectChain applyAllSettings];
}

- (void)confirmOverwritePresetNamed:(NSString *)name {
    // Let the naming alert finish dismissing before showing the next one.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"名称已存在"
                                                message:[NSString stringWithFormat:@"已有名为「%@」的自定义预设。", name]
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                                  style:UIAlertActionStyleCancel
                                                handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"改名"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [strongSelf savePresetTapped];
            });
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"覆盖"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(__unused UIAlertAction *action) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            SFEffectSettings *settings = [SFEffectSettings sharedSettings];
            if ([settings saveCustomPresetNamed:name overwrite:YES] < 0) {
                return;
            }
            [strongSelf refreshFromSettings];
            [strongSelf setNeedsLayout];
            [SFEffectChain applyAllSettings];
        }]];
        [self presentAlert:alert];
    });
}

- (void)showSimpleAlert:(NSString *)title message:(NSString *)message {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:title
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [self presentAlert:alert];
    });
}

- (UIViewController *)topViewController {
    UIWindow *window = nil;
    for (UIWindow *candidate in [UIApplication sharedApplication].windows) {
        if (candidate.isKeyWindow) {
            window = candidate;
            break;
        }
    }
    if (!window) {
        window = [UIApplication sharedApplication].keyWindow;
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController) {
        controller = controller.presentedViewController;
    }
    return controller;
}

- (void)presentAlert:(UIAlertController *)alert {
    UIViewController *host = [self topViewController];
    if (host) {
        [host presentViewController:alert animated:YES completion:nil];
    }
}

- (void)handleSliderChangeAtIndex:(NSUInteger)index value:(float)value {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    [settings setTeslaGain:value atIndex:index];
    settings.teslaPresetIndex = -1;
    settings.teslaPresetName = @"自定义";
    [self refreshPresetName];
    [self refreshPreGainFromSettings];
    [self.eqCurveView reload];
    [settings save];
    [SFEffectChain applyAllSettings];
}

// "One line adjusts all": the curve view hands back the full 10-band set and
// every slider is updated in place, so the individual handles stay in sync.
- (void)applyCurveValues:(NSArray<NSNumber *> *)values {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    for (NSUInteger i = 0; i < self.sliders.count && i < values.count; i++) {
        float value = values[i].floatValue;
        [settings setTeslaGain:value atIndex:i];
        [self.sliders[i] setValueSilently:value];
    }
    settings.teslaPresetIndex = -1;
    settings.teslaPresetName = @"自定义";
    [self refreshPresetName];
    [self refreshPreGainFromSettings];
    [self.eqCurveView reload];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)immersionChanged:(UISlider *)sender {
    float value = MIN(1.0f, MAX(0.0f, sender.value));
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    settings.teslaImmersion = value;
    // Immersion is a per-preset tweak: keep the preset (and its name/selection)
    // instead of turning it into 自定义.
    if (settings.teslaPresetIndex >= 0) {
        [settings setImmersion:value forPresetIndex:settings.teslaPresetIndex];
    }
    [self updateImmersionLabel];
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)updateImmersionLabel {
    float value = MIN(1.0f, MAX(0.0f, self.immersionSlider.value));
    self.immersionValueLabel.text = value <= 0.001f
        ? @"关闭" : [NSString stringWithFormat:@"%.0f%%", value * 100.0f];
}

- (void)balanceChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaBalance = sender.value;
    [self markPresetCustom];
    [self updateBalanceLabel];
    [self updatePreGainLabel];
    [settings save];
    [SFEffectChain applyAllSettings];
}

#pragma mark - Spatial fine-tune

- (void)markPresetCustom {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaEnabled = YES;
    self.enableSwitch.on = YES;
    settings.teslaPresetIndex = -1;
    settings.teslaPresetName = @"自定义";
    [self refreshPresetName];
}

// Each spatial slider writes its own storage key, so the old per-key archives
// stay fully compatible.
- (void)widthChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaSpatialWidth = MIN(1.0f, MAX(0.0f, sender.value));
    [self markPresetCustom];
    [self updateSpatialLabels];
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)crossfeedChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaCrossfeed = MIN(0.35f, MAX(0.0f, sender.value));
    [self markPresetCustom];
    [self updateSpatialLabels];
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)haasChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaHaasMs = MIN(12.0f, MAX(0.0f, sender.value));
    [self markPresetCustom];
    [self updateSpatialLabels];
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)updateSpatialLabels {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    int widthPercent = (int)lroundf(MIN(1.0f, MAX(0.0f, settings.teslaSpatialWidth)) * 100.0f);
    self.widthValueLabel.text = [NSString stringWithFormat:@"%d%%", widthPercent];
    float crossfeed = MIN(0.35f, MAX(0.0f, settings.teslaCrossfeed));
    int crossfeedPercent = (int)lroundf(crossfeed / 0.35f * 100.0f);
    self.crossfeedValueLabel.text = [NSString stringWithFormat:@"%d%%", crossfeedPercent];
    self.haasValueLabel.text =
        [NSString stringWithFormat:@"%.1f ms",
         MIN(12.0f, MAX(0.0f, settings.teslaHaasMs))];
}

#pragma mark - Pre-gain (headroom)

- (void)preGainChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    // Any manual move takes the slider out of auto mode and is stored under
    // its own key, independent of the auto headroom calculation.
    settings.teslaPreGainManual = YES;
    settings.teslaPreGainValue = sender.value;
    [self markPresetCustom];
    [self updatePreGainLabel];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)preGainDoubleTapped:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.teslaPreGainManual = NO;
    [self refreshPreGainFromSettings];
    [settings save];
    [SFEffectChain applyAllSettings];
}

- (void)refreshPreGainFromSettings {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    self.preGainSlider.value = [settings teslaEffectivePreGainDb];
    [self updatePreGainLabel];
}

- (void)updatePreGainLabel {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    float value = [settings teslaEffectivePreGainDb];
    if (settings.teslaEnabled && settings.teslaPreGainManual) {
        self.preGainValueLabel.text = [NSString stringWithFormat:@"%.1f dB", value];
        self.preGainValueLabel.textColor = [SFTheme accentColor];
    } else {
        self.preGainValueLabel.text = [NSString stringWithFormat:@"自动 %.1f", value];
        self.preGainValueLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    }
}

#pragma mark - Refresh

- (void)refreshPresetName {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    NSInteger selected = settings.teslaPresetIndex;
    NSInteger total = [settings totalPresetCount];
    BOOL countChanged = (total != self.presetSelectionTotal);
    if (selected == self.presetSelectionIndex && !countChanged) {
        return;
    }
    self.presetSelectionIndex = selected;
    for (NSUInteger i = 0; i < self.presetButtons.count; i++) {
        UIButton *button = self.presetButtons[i];
        BOOL available = ((NSInteger)i < total);
        BOOL shouldHide = !available;
        if (button.hidden != shouldHide) {
            button.hidden = shouldHide;
        }
        if (available) {
            NSString *name = [settings presetNameAtIndex:(NSInteger)i];
            if (![name isEqualToString:[button titleForState:UIControlStateNormal]]) {
                [button setTitle:name forState:UIControlStateNormal];
            }
        }
        BOOL isSelected = available && (selected == (NSInteger)i);
        [SFTheme stylePresetButton:button selected:isSelected];
    }
    if (countChanged) {
        self.presetSelectionTotal = total;
        [self setNeedsLayout];
    }
}

- (void)refreshFromSettings {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    self.enableSwitch.on = settings.teslaEnabled;
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        [self.sliders[i] setValueSilently:[settings teslaGainAtIndex:i]];
    }
    self.immersionSlider.value = MIN(1.0f, MAX(0.0f, settings.teslaImmersion));
    [self updateImmersionLabel];
    self.widthSlider.value = MIN(1.0f, MAX(0.0f, settings.teslaSpatialWidth));
    self.crossfeedSlider.value = MIN(0.35f, MAX(0.0f, settings.teslaCrossfeed));
    self.haasSlider.value = MIN(12.0f, MAX(0.0f, settings.teslaHaasMs));
    [self updateSpatialLabels];
    self.balanceSlider.value = settings.teslaBalance;
    [self updateBalanceLabel];
    [self refreshPreGainFromSettings];
    [self refreshPresetName];
    [self.eqCurveView reload];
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
