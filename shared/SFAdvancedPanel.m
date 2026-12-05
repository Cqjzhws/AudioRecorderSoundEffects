//
//  SFAdvancedPanel.m
//  AudioRecorderSoundEffects
//

#import "SFAdvancedPanel.h"
#import "SFMeterView.h"
#import "SFTheme.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"
#import "SFSlider.h"

static const float kSFAdvancedFrequencies[10] = {
    32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
};
static NSString *const kSFAdvancedBandTitles[10] = {
    @"32", @"64", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"
};

@interface SFAdvancedPanel ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) SFMeterView *meterView;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *flow;
@property (nonatomic, strong) NSMutableArray<UIButton *> *bandButtons;
@property (nonatomic, strong) UIView *bandRow;
@property (nonatomic, strong) UISlider *qSlider;
@property (nonatomic, strong) UISlider *freqSlider;
@property (nonatomic, strong) UILabel *qValueLabel;
@property (nonatomic, strong) UILabel *freqValueLabel;
@property (nonatomic, strong) UISegmentedControl *typeControl;
@property (nonatomic, assign) NSInteger selectedBand;
@property (nonatomic, strong) UIView *quickRow;
@property (nonatomic, strong) NSMutableArray<UIButton *> *quickButtons;
@property (nonatomic, strong) UIView *eqQuickRow;
@property (nonatomic, strong) NSMutableArray<UIButton *> *eqQuickButtons;
@property (nonatomic, strong) UIView *backupRow;
@property (nonatomic, assign) NSInteger selectedQuickPreset;
@property (nonatomic, assign) NSInteger selectedEQQuickPreset;
@end

@implementation SFAdvancedPanel

- (instancetype)init {
    self = [super initWithTitle:@"高级调音" panelHeight:700.0];
    if (self) {
        [self setTitleSymbol:@"slider.horizontal.3" color:[UIColor systemPurpleColor]];
        _flow = [NSMutableArray array];
        _bandButtons = [NSMutableArray array];
        _quickButtons = [NSMutableArray array];
        _eqQuickButtons = [NSMutableArray array];
        _selectedQuickPreset = -1;
        _selectedEQQuickPreset = -1;
        _selectedBand = 5; // 1 kHz

        _scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _scrollView.showsVerticalScrollIndicator = YES;
        _scrollView.alwaysBounceVertical = YES;
        [self addSubview:_scrollView];

        // Meter lives in the fixed title row so it stays visible while the
        // parameter list scrolls.
        _meterView = [[SFMeterView alloc] init];
        [self setHeaderAccessoryView:_meterView];

        SFEffectSettings *s = [SFEffectSettings sharedSettings];

        _selectedQuickPreset = s.advQuickPresetIndex;
        _selectedEQQuickPreset = s.advEQQuickPresetIndex;
        if (_selectedQuickPreset < -1 ||
            _selectedQuickPreset >= [SFEffectSettings quickPresetCount]) {
            _selectedQuickPreset = -1;
        }
        if (_selectedEQQuickPreset < -1 ||
            _selectedEQQuickPreset >= [SFEffectSettings eqQuickPresetCount]) {
            _selectedEQQuickPreset = -1;
        }

        [self addHeader:@"傻瓜式预选（一键）"];
        [self buildQuickPresetRow];

        [self addHeader:@"压缩器"];
        [self addSliderRow:@"阈值" min:-40.0f max:0.0f
                     value:s.teslaCompThresholdDb
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%+.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompThresholdDb = v;
                    }];
        [self addSliderRow:@"压缩比" min:1.0f max:8.0f
                     value:s.teslaCompRatio
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.1f:1", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompRatio = v;
                    }];
        [self addSliderRow:@"启动" min:0.1f max:100.0f
                     value:s.teslaCompAttackMs
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompAttackMs = v;
                    }];
        [self addSliderRow:@"释放" min:10.0f max:1000.0f
                     value:s.teslaCompReleaseMs
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompReleaseMs = v;
                    }];
        [self addSliderRow:@"补偿增益" min:0.0f max:18.0f
                     value:s.teslaCompMakeupDb
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%+.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompMakeupDb = v;
                    }];
        [self addSliderRow:@"软拐点" min:0.0f max:24.0f
                     value:s.teslaCompKneeDb
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaCompKneeDb = v;
                    }];

        [self addHeader:@"混响空间"];
        [self addSliderRow:@"预延迟" min:0.0f max:80.0f
                     value:s.teslaReverbPreDelayMs
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaReverbPreDelayMs = v;
                    }];
        [self addSliderRow:@"高频阻尼" min:0.0f max:1.0f
                     value:s.teslaReverbDamping
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f%%", v * 100.0f];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaReverbDamping = v;
                    }];
        [self addSliderRow:@"扩散" min:0.0f max:1.0f
                     value:s.teslaReverbDiffusion
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f%%", v * 100.0f];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaReverbDiffusion = v;
                    }];
        [self addSliderRow:@"立体声宽度" min:0.0f max:1.0f
                     value:s.teslaReverbWidth
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.0f%%", v * 100.0f];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaReverbWidth = v;
                    }];

        [self addHeader:@"动态处理"];
        [self addSwitchRow:@"三段压缩" value:s.teslaMultibandEnabled
                    setter:^(BOOL on) {
                        [SFEffectSettings sharedSettings].teslaMultibandEnabled = on;
                    }];
        [self addSliderRow:@"低频阈值" min:-40.0f max:0.0f
                     value:s.teslaLowThresholdDb
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%+.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaLowThresholdDb = v;
                    }];
        [self addSliderRow:@"低频压缩比" min:1.0f max:8.0f
                     value:s.teslaLowRatio
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f:1", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaLowRatio = v;
                    }];
        [self addSliderRow:@"中频阈值" min:-40.0f max:0.0f
                     value:s.teslaMidThresholdDb
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%+.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaMidThresholdDb = v;
                    }];
        [self addSliderRow:@"中频压缩比" min:1.0f max:8.0f
                     value:s.teslaMidRatio
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f:1", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaMidRatio = v;
                    }];
        [self addSliderRow:@"高频阈值" min:-40.0f max:0.0f
                     value:s.teslaHighThresholdDb
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%+.1f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaHighThresholdDb = v;
                    }];
        [self addSliderRow:@"高频压缩比" min:1.0f max:8.0f
                     value:s.teslaHighRatio
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f:1", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaHighRatio = v;
                    }];
        [self addSliderRow:@"齿音抑制" min:0.0f max:1.0f
                     value:s.teslaDeEsserAmount
                    format:^(float v) {
                        return v < 0.005f ? @"关"
                            : [NSString stringWithFormat:@"%.0f%%", v * 100.0f];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaDeEsserAmount = v;
                    }];
        [self addSliderRow:@"目标响度" min:-30.0f max:-9.0f
                     value:s.teslaLoudnessTargetLufs
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.0f LUFS", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaLoudnessTargetLufs = v;
                    }];

        [self addHeader:@"噪声门"];
        [self addSliderRow:@"门限阈值" min:-80.0f max:-20.0f
                     value:s.teslaGateThresholdDb
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.0f dB", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaGateThresholdDb = v;
                    }];
        [self addSliderRow:@"门限启动" min:0.5f max:50.0f
                     value:s.teslaGateAttackMs
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaGateAttackMs = v;
                    }];
        [self addSliderRow:@"门限释放" min:20.0f max:1000.0f
                     value:s.teslaGateReleaseMs
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.0f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaGateReleaseMs = v;
                    }];

        [self addHeader:@"相位与对齐"];
        [self addSwitchRow:@"左声道反相" value:s.teslaPhaseInvertL
                    setter:^(BOOL on) {
                        [SFEffectSettings sharedSettings].teslaPhaseInvertL = on;
                    }];
        [self addSwitchRow:@"右声道反相" value:s.teslaPhaseInvertR
                    setter:^(BOOL on) {
                        [SFEffectSettings sharedSettings].teslaPhaseInvertR = on;
                    }];
        [self addSliderRow:@"左声道延时" min:0.0f max:5.0f
                     value:s.teslaDelayLMs
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaDelayLMs = v;
                    }];
        [self addSliderRow:@"右声道延时" min:0.0f max:5.0f
                     value:s.teslaDelayRMs
                    format:^(float v) {
                        return [NSString stringWithFormat:@"%.1f ms", v];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaDelayRMs = v;
                    }];
        [self addSliderRow:@"M/S 平衡" min:-1.0f max:1.0f
                     value:s.teslaMidSideBalance
                    format:^(float v) {
                        if (fabsf(v) < 0.005f) return @"居中";
                        return v > 0.0f
                            ? [NSString stringWithFormat:@"S +%.0f%%", v * 100.0f]
                            : [NSString stringWithFormat:@"M %.0f%%", v * 100.0f];
                    }
                    setter:^(float v) {
                        [SFEffectSettings sharedSettings].teslaMidSideBalance = v;
                    }];

        [self addHeader:@"EQ 精细（先选频段）"];
        [self buildBandRow];
        [self buildTypeControl];
        [self addHeader:@"EQ 曲线预设"];
        [self buildEQQuickPresetRow];

        __weak typeof(self) weakSelf = self;
        [self addSliderRow:@"Q 值" min:0.3f max:8.0f
                     value:0.8f
                    format:^NSString *(float v) {
                        return [NSString stringWithFormat:@"%.2f", v];
                    }
                    setter:^(float v) {
                        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
                        [settings setTeslaQ:v atIndex:weakSelf.selectedBand];
                    }];
        [self addSliderRow:@"频率微调" min:0.794f max:1.26f
                     value:1.0f
                    format:^NSString *(float v) {
                        NSInteger band = weakSelf.selectedBand;
                        float base = kSFAdvancedFrequencies[band] * v;
                        return base < 1000.0f
                            ? [NSString stringWithFormat:@"%.0f Hz", base]
                            : [NSString stringWithFormat:@"%.1f kHz", base / 1000.0f];
                    }
                    setter:^(float v) {
                        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
                        [settings setTeslaFrequencyFactor:v atIndex:weakSelf.selectedBand];
                    }];

        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectZero];
        hint.text = @"提示：首段(32Hz)可选低架，末段(16k)可选高架；Q 越高影响频带越窄。";
        hint.numberOfLines = 0;
        hint.font = [UIFont systemFontOfSize:9.0];
        hint.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        [_flow addObject:@{@"custom": hint, @"h": @30}];

        [self addHeader:@"配置备份"];
        [self buildBackupRow];

        [self bindRowGetters];
        [self refreshBandControls];
        [self updateQuickHighlights];
    }
    return self;
}

#pragma mark - Row builders

- (void)addHeader:(NSString *)text {
    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.tag = 7001;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.tag = 7002;
    label.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    label.textColor = [SFTheme accentColor];
    [container addSubview:label];
    UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
    line.tag = 7003;
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    [container addSubview:line];
    [self.scrollView addSubview:container];
    [_flow addObject:@{@"custom": container, @"h": @28}];
}

- (void)addSliderRow:(NSString *)title
                 min:(float)minimum
                 max:(float)maximum
               value:(float)value
              format:(NSString * (^)(float))format
              setter:(void (^)(float))setter {
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:11.0];
    titleLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [self.scrollView addSubview:titleLabel];

    SFSlider *slider = [[SFSlider alloc] initWithFrame:CGRectZero];
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.value = MIN(maximum, MAX(minimum, value));
    [slider addTarget:self
               action:@selector(sliderChanged:)
     forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:slider];

    UILabel *valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.0
                                                       weight:UIFontWeightMedium];
    valueLabel.textColor = [SFTheme accentColor];
    valueLabel.textAlignment = NSTextAlignmentRight;
    valueLabel.text = format(slider.value);
    [self.scrollView addSubview:valueLabel];

    slider.tag = (NSInteger)_flow.count;
    NSMutableDictionary *row = [NSMutableDictionary dictionary];
    row[@"title"] = titleLabel;
    row[@"slider"] = slider;
    row[@"value"] = valueLabel;
    row[@"format"] = [format copy];
    row[@"setter"] = [setter copy];
    [_flow addObject:row];
}

- (void)addSwitchRow:(NSString *)title
               value:(BOOL)value
              setter:(void (^)(BOOL))setter {
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:11.0];
    titleLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [self.scrollView addSubview:titleLabel];

    UISwitch *control = [[UISwitch alloc] initWithFrame:CGRectZero];
    control.onTintColor = [SFTheme accentColor];
    control.on = value;
    control.tag = (NSInteger)self.flow.count;
    [control addTarget:self
                action:@selector(switchChanged:)
      forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:control];

    NSMutableDictionary *row = [NSMutableDictionary dictionary];
    row[@"title"] = titleLabel;
    row[@"switch"] = control;
    row[@"setter"] = [setter copy];
    [self.flow addObject:row];
}

- (void)switchChanged:(UISwitch *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.flow.count) {
        return;
    }
    NSDictionary *row = self.flow[(NSUInteger)sender.tag];
    void (^setter)(BOOL) = row[@"setter"];
    if (setter) {
        setter(sender.isOn);
    }
    [self clearPresetSelection];
    [SFEffectChain applyAllSettings];
}

- (void)addToggleButtonRow:(NSString *)title
                     value:(BOOL)value
                    setter:(void (^)(BOOL))setter {
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:11.0];
    titleLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [self.scrollView addSubview:titleLabel];

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.titleLabel.font = [UIFont systemFontOfSize:11.0
                                             weight:UIFontWeightSemibold];
    button.layer.cornerRadius = 7.0;
    button.layer.borderWidth = 0.5;
    button.tag = (NSInteger)self.flow.count;
    [button addTarget:self
               action:@selector(toggleTapped:)
     forControlEvents:UIControlEventTouchUpInside];
    [self.scrollView addSubview:button];
    [self updateToggleButton:button on:value];

    NSMutableDictionary *row = [NSMutableDictionary dictionary];
    row[@"title"] = titleLabel;
    row[@"toggle"] = button;
    row[@"setter"] = [setter copy];
    [self.flow addObject:row];
}

- (void)updateToggleButton:(UIButton *)button on:(BOOL)on {
    [button setTitle:(on ? @"开" : @"关") forState:UIControlStateNormal];
    UIColor *accent = [SFTheme accentColor];
    button.backgroundColor = on ? [accent colorWithAlphaComponent:0.20]
                                : [UIColor colorWithWhite:1.0 alpha:0.05];
    button.layer.borderColor = on ? [accent colorWithAlphaComponent:0.85].CGColor
                                  : [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
    [button setTitleColor:(on ? [UIColor whiteColor]
                              : [UIColor colorWithWhite:0.82 alpha:1.0])
                 forState:UIControlStateNormal];
}

- (void)toggleTapped:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.flow.count) {
        return;
    }
    NSDictionary *row = self.flow[(NSUInteger)sender.tag];
    void (^setter)(BOOL) = row[@"setter"];
    BOOL on = ![sender.titleLabel.text isEqualToString:@"开"];
    if (setter) {
        setter(on);
    }
    [self updateToggleButton:sender on:on];
    [self clearPresetSelection];
    [SFEffectChain applyAllSettings];
}

- (void)clearPresetSelection {
    self.selectedQuickPreset = -1;
    self.selectedEQQuickPreset = -1;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.advQuickPresetIndex = -1;
    settings.advEQQuickPresetIndex = -1;
    [self updateQuickHighlights];
}

- (void)buildQuickPresetRow {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    [self.scrollView addSubview:row];
    NSInteger count = [SFEffectSettings quickPresetCount];
    for (NSInteger i = 0; i < count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [SFTheme stylePresetButton:button selected:NO];
        [button setTitle:[SFEffectSettings quickPresetNameAtIndex:i]
                forState:UIControlStateNormal];
        button.tag = i;
        [button addTarget:self
                   action:@selector(quickPresetTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:button];
        [self.quickButtons addObject:button];
    }
    self.quickRow = row;
    [_flow addObject:@{@"custom": row, @"h": @80}];
}

- (void)quickPresetTapped:(UIButton *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    [settings applyQuickPresetAtIndex:sender.tag];
    settings.advQuickPresetIndex = sender.tag;
    settings.advEQQuickPresetIndex = -1;
    [settings save];
    self.selectedQuickPreset = sender.tag;
    self.selectedEQQuickPreset = -1;
    [self updateQuickHighlights];
    [self refreshAllRows];
    [SFEffectChain applyAllSettings];
}

- (void)buildEQQuickPresetRow {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    [self.scrollView addSubview:row];
    NSInteger count = [SFEffectSettings eqQuickPresetCount];
    for (NSInteger i = 0; i < count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [SFTheme stylePresetButton:button selected:NO];
        [button setTitle:[SFEffectSettings eqQuickPresetNameAtIndex:i]
                forState:UIControlStateNormal];
        button.tag = i;
        [button addTarget:self
                   action:@selector(eqQuickTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:button];
        [self.eqQuickButtons addObject:button];
    }
    self.eqQuickRow = row;
    [_flow addObject:@{@"custom": row, @"h": @80}];
}

- (void)eqQuickTapped:(UIButton *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    [settings applyEQQuickPresetAtIndex:sender.tag];
    settings.advEQQuickPresetIndex = sender.tag;
    settings.advQuickPresetIndex = -1;
    [settings save];
    self.selectedEQQuickPreset = sender.tag;
    self.selectedQuickPreset = -1;
    [self updateQuickHighlights];
    [self refreshAllRows];
    [SFEffectChain applyAllSettings];
}

- (void)updateQuickHighlights {
    for (UIButton *button in self.quickButtons) {
        [SFTheme stylePresetButton:button
                          selected:(button.tag == self.selectedQuickPreset)];
    }
    for (UIButton *button in self.eqQuickButtons) {
        [SFTheme stylePresetButton:button
                          selected:(button.tag == self.selectedEQQuickPreset)];
    }
}

- (void)buildBackupRow {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    [self.scrollView addSubview:row];

    UIButton *exportButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [exportButton setTitle:@"导出配置（复制）" forState:UIControlStateNormal];
    [exportButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    exportButton.titleLabel.font = [UIFont systemFontOfSize:10.0
                                                     weight:UIFontWeightSemibold];
    exportButton.backgroundColor = [SFTheme accentColor];
    exportButton.layer.cornerRadius = 6.0;
    exportButton.tag = 1;
    [exportButton addTarget:self
                     action:@selector(exportConfigTapped)
           forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:exportButton];

    UIButton *importButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [importButton setTitle:@"导入配置（粘贴）" forState:UIControlStateNormal];
    [importButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    importButton.titleLabel.font = [UIFont systemFontOfSize:10.0
                                                     weight:UIFontWeightSemibold];
    importButton.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    importButton.layer.cornerRadius = 6.0;
    importButton.tag = 2;
    [importButton addTarget:self
                     action:@selector(importConfigTapped)
           forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:importButton];

    self.backupRow = row;
    [_flow addObject:@{@"custom": row, @"h": @34}];
}

- (UIViewController *)sfTopViewController {
    UIWindow *window = UIApplication.sharedApplication.keyWindow;
    if (!window || window.hidden) {
        for (UIWindow *candidate in UIApplication.sharedApplication.windows) {
            if (candidate.isKeyWindow) {
                window = candidate;
                break;
            }
        }
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController) {
        controller = controller.presentedViewController;
    }
    return controller;
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIViewController *host = [self sfTopViewController];
    if (!host) {
        return;
    }
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)exportConfigTapped {
    NSString *code = [[SFEffectSettings sharedSettings] exportConfigurationString];
    if (code.length == 0) {
        [self showAlertTitle:@"导出失败" message:@"无法读取当前配置。"];
        return;
    }
    [UIPasteboard generalPasteboard].string = code;
    [self showAlertTitle:@"已复制配置"
                 message:[NSString stringWithFormat:
        @"配置代码已复制到剪贴板（%lu 字符）。\n在另一个 App 打开高级调音 → 导入配置，粘贴即可。",
        (unsigned long)code.length]];
}

- (void)importConfigTapped {
    UIViewController *host = [self sfTopViewController];
    if (!host) {
        return;
    }
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"导入配置"
                                            message:@"粘贴以 SFEQ1: 开头的配置代码"
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"SFEQ1:...";
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"导入"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSString *text = alert.textFields.firstObject.text ?: @"";
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        if (![settings importConfigurationString:text]) {
            [strongSelf showAlertTitle:@"导入失败"
                               message:@"配置代码无效，请确认完整复制。"];
            return;
        }
        strongSelf.selectedQuickPreset = settings.advQuickPresetIndex;
        strongSelf.selectedEQQuickPreset = settings.advEQQuickPresetIndex;
        if (strongSelf.selectedQuickPreset >=
            [SFEffectSettings quickPresetCount]) {
            strongSelf.selectedQuickPreset = -1;
        }
        if (strongSelf.selectedEQQuickPreset >=
            [SFEffectSettings eqQuickPresetCount]) {
            strongSelf.selectedEQQuickPreset = -1;
        }
        [strongSelf refreshAllRows];
        [strongSelf updateQuickHighlights];
        [SFEffectChain applyAllSettings];
        [strongSelf showAlertTitle:@"导入成功" message:@"配置已应用。"];
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)bindRowGetters {
    SFEffectSettings *s = [SFEffectSettings sharedSettings];
    NSDictionary<NSString *, id> *getters = @{
        @"阈值": ^float(void) { return s.teslaCompThresholdDb; },
        @"压缩比": ^float(void) { return s.teslaCompRatio; },
        @"启动": ^float(void) { return s.teslaCompAttackMs; },
        @"释放": ^float(void) { return s.teslaCompReleaseMs; },
        @"补偿增益": ^float(void) { return s.teslaCompMakeupDb; },
        @"软拐点": ^float(void) { return s.teslaCompKneeDb; },
        @"预延迟": ^float(void) { return s.teslaReverbPreDelayMs; },
        @"高频阻尼": ^float(void) { return s.teslaReverbDamping; },
        @"扩散": ^float(void) { return s.teslaReverbDiffusion; },
        @"立体声宽度": ^float(void) { return s.teslaReverbWidth; },
        @"低频阈值": ^float(void) { return s.teslaLowThresholdDb; },
        @"低频压缩比": ^float(void) { return s.teslaLowRatio; },
        @"中频阈值": ^float(void) { return s.teslaMidThresholdDb; },
        @"中频压缩比": ^float(void) { return s.teslaMidRatio; },
        @"高频阈值": ^float(void) { return s.teslaHighThresholdDb; },
        @"高频压缩比": ^float(void) { return s.teslaHighRatio; },
        @"齿音抑制": ^float(void) { return s.teslaDeEsserAmount; },
        @"目标响度": ^float(void) { return s.teslaLoudnessTargetLufs; },
        @"门限阈值": ^float(void) { return s.teslaGateThresholdDb; },
        @"门限启动": ^float(void) { return s.teslaGateAttackMs; },
        @"门限释放": ^float(void) { return s.teslaGateReleaseMs; },
        @"左声道延时": ^float(void) { return s.teslaDelayLMs; },
        @"右声道延时": ^float(void) { return s.teslaDelayRMs; },
        @"M/S 平衡": ^float(void) { return s.teslaMidSideBalance; },
        @"三段压缩": ^BOOL(void) { return s.teslaMultibandEnabled; },
        @"左声道反相": ^BOOL(void) { return s.teslaPhaseInvertL; },
        @"右声道反相": ^BOOL(void) { return s.teslaPhaseInvertR; },
    };
    for (NSDictionary *row in self.flow) {
        UILabel *titleLabel = row[@"title"];
        if (![titleLabel isKindOfClass:[UILabel class]]) {
            continue;
        }
        id getter = getters[titleLabel.text];
        if (getter) {
            [(NSMutableDictionary *)row setObject:getter forKey:@"getter"];
        }
    }
}

- (void)refreshAllRows {
    for (NSDictionary *row in self.flow) {
        id getter = row[@"getter"];
        if (!getter) {
            continue;
        }
        UISlider *slider = row[@"slider"];
        if (slider) {
            float value = ((float (^)(void))getter)();
            slider.value = MIN(slider.maximumValue, MAX(slider.minimumValue, value));
            NSString * (^format)(float) = row[@"format"];
            UILabel *valueLabel = row[@"value"];
            valueLabel.text = format ? format(slider.value) : @"";
            continue;
        }
        UISwitch *control = row[@"switch"];
        if (control) {
            control.on = ((BOOL (^)(void))getter)();
            continue;
        }
        UIButton *toggle = row[@"toggle"];
        if (toggle) {
            [self updateToggleButton:toggle on:((BOOL (^)(void))getter)()];
        }
    }
    [self refreshBandControls];
}

- (void)buildBandRow {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    [self.scrollView addSubview:row];
    for (NSUInteger i = 0; i < 10; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [button setTitle:kSFAdvancedBandTitles[i] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:9.0];
        button.tag = (NSInteger)i;
        button.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
        button.layer.cornerRadius = 5.0;
        [button addTarget:self
                   action:@selector(bandTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:button];
        [_bandButtons addObject:button];
    }
    _bandRow = row;
    [_flow addObject:@{@"custom": row, @"h": @34}];
}

- (void)buildTypeControl {
    UISegmentedControl *control =
        [[UISegmentedControl alloc] initWithItems:@[@"峰值", @"低架", @"高架"]];
    control.tintColor = [SFTheme accentColor];
    if (@available(iOS 13.0, *)) {
        control.selectedSegmentTintColor = [UIColor colorWithWhite:0.28 alpha:1.0];
    }
    NSDictionary *attributes = @{
        NSForegroundColorAttributeName: [UIColor whiteColor],
        NSFontAttributeName: [UIFont systemFontOfSize:10.0]
    };
    [control setTitleTextAttributes:attributes forState:UIControlStateNormal];
    [control setTitleTextAttributes:attributes forState:UIControlStateSelected];
    [control addTarget:self
                action:@selector(typeChanged:)
      forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:control];
    self.typeControl = control;
    [_flow addObject:@{@"custom": control, @"h": @30}];
}

#pragma mark - Actions

- (void)sliderChanged:(UISlider *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)_flow.count) {
        return;
    }
    NSDictionary *row = _flow[(NSUInteger)sender.tag];
    void (^setter)(float) = row[@"setter"];
    if (setter) {
        setter(sender.value);
    }
    NSString * (^format)(float) = row[@"format"];
    UILabel *valueLabel = row[@"value"];
    valueLabel.text = format ? format(sender.value)
                             : [NSString stringWithFormat:@"%.2f", sender.value];
    [self clearPresetSelection];
    [SFEffectChain applyAllSettings];
}

- (void)bandTapped:(UIButton *)sender {
    self.selectedBand = sender.tag;
    [self refreshBandControls];
}

- (void)typeChanged:(UISegmentedControl *)sender {
    NSInteger type = sender.selectedSegmentIndex;
    NSInteger band = self.selectedBand;
    if ((band == 0 && type == 2) || (band == 9 && type == 1)) {
        type = 0;
    }
    sender.selectedSegmentIndex = type;
    [[SFEffectSettings sharedSettings] setTeslaFilterType:type atIndex:band];
    [self clearPresetSelection];
    [SFEffectChain applyAllSettings];
}

- (void)refreshBandControls {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    for (UIButton *button in self.bandButtons) {
        BOOL selected = (button.tag == self.selectedBand);
        button.backgroundColor = selected
            ? [SFTheme accentColor]
            : [UIColor colorWithWhite:0.16 alpha:1.0];
    }

    // The Q / frequency rows live at the end of the flow; update them in place.
    for (NSDictionary *row in self.flow) {
        NSString *title = ((UILabel *)row[@"title"]).text;
        UISlider *slider = row[@"slider"];
        UILabel *valueLabel = row[@"value"];
        if (!slider) {
            continue;
        }
        if ([title isEqualToString:@"Q 值"]) {
            slider.value = [settings teslaQAtIndex:(NSUInteger)self.selectedBand];
        } else if ([title isEqualToString:@"频率微调"]) {
            slider.value =
                [settings teslaFrequencyFactorAtIndex:(NSUInteger)self.selectedBand];
        } else {
            continue;
        }
        NSString * (^format)(float) = row[@"format"];
        valueLabel.text = format ? format(slider.value) : @"";
    }

    NSInteger band = self.selectedBand;
    NSInteger type = [settings teslaFilterTypeAtIndex:(NSUInteger)band];
    if (band != 0 && band != 9) {
        type = 0;
    }
    self.typeControl.selectedSegmentIndex = type;
    self.typeControl.enabled = (band == 0 || band == 9);
    [self.typeControl setEnabled:(band != 9) forSegmentAtIndex:1];
    [self.typeControl setEnabled:(band != 0) forSegmentAtIndex:2];
    self.typeControl.alpha = self.typeControl.enabled ? 1.0 : 0.45;
}

#pragma mark - Layout

- (void)layoutContent {
    CGRect content = [self contentRect];
    self.scrollView.frame = content;
    CGFloat width = content.size.width;
    CGFloat y = 6.0;
    for (NSDictionary *item in self.flow) {
        if (item[@"header"]) {
            UILabel *label = item[@"header"];
            label.frame = CGRectMake(14.0, y, width - 28.0, 20.0);
            y += 26.0;
        } else if (item[@"custom"]) {
            UIView *view = item[@"custom"];
            CGFloat height = [item[@"h"] floatValue];
            view.frame = CGRectMake(12.0, y, width - 24.0, height);
            if (view.tag == 7001) {
                UIView *label = [view viewWithTag:7002];
                UIView *line = [view viewWithTag:7003];
                label.frame = CGRectMake(2.0, 2.0, width - 28.0, 18.0);
                line.frame = CGRectMake(2.0, height - 4.0, width - 28.0, 0.5);
            }
            if (view == self.quickRow || view == self.eqQuickRow) {
                BOOL eqRow = (view == self.eqQuickRow);
                NSArray<UIButton *> *buttons =
                    eqRow ? self.eqQuickButtons : self.quickButtons;
                CGFloat gap = 4.0;
                CGFloat columns = eqRow ? 4.0 : 5.0;
                CGFloat buttonWidth =
                    (width - 24.0 - gap * (columns - 1.0)) / columns;
                CGFloat buttonHeight = 34.0;
                NSUInteger columnCount = (NSUInteger)columns;
                for (NSUInteger i = 0; i < buttons.count; i++) {
                    NSUInteger column = i % columnCount;
                    NSUInteger rowIndex = i / columnCount;
                    buttons[i].frame = CGRectMake(
                        (CGFloat)column * (buttonWidth + gap),
                        (CGFloat)rowIndex * (buttonHeight + 4.0),
                        buttonWidth, buttonHeight);
                }
            }
            if (view == self.backupRow) {
                CGFloat gap = 8.0;
                CGFloat buttonWidth = (width - 24.0 - gap) / 2.0;
                for (UIView *subview in view.subviews) {
                    if (![subview isKindOfClass:[UIButton class]]) {
                        continue;
                    }
                    UIButton *button = (UIButton *)subview;
                    CGFloat x = button.tag == 1 ? 0.0 : buttonWidth + gap;
                    button.frame = CGRectMake(x, 2.0, buttonWidth, 30.0);
                }
            }
            y += height + 8.0;
        } else {
            UILabel *titleLabel = item[@"title"];
            UISlider *slider = item[@"slider"];
            UILabel *valueLabel = item[@"value"];
            UISwitch *switchControl = item[@"switch"];
            UIButton *toggleButton = item[@"toggle"];
            if (switchControl) {
                titleLabel.frame = CGRectMake(14.0, y + 8.0, width - 100.0, 18.0);
                switchControl.frame = CGRectMake(width - 24.0 - 51.0, y + 2.0,
                                                 51.0, 31.0);
                y += 40.0;
                continue;
            }
            if (toggleButton) {
                CGFloat toggleX = 108.0;
                titleLabel.frame = CGRectMake(14.0, y + 7.0, 92.0, 18.0);
                toggleButton.frame = CGRectMake(toggleX, y,
                                                width - 24.0 - toggleX, 30.0);
                y += 38.0;
                continue;
            }
            titleLabel.frame = CGRectMake(14.0, y + 11.0, 92.0, 18.0);
            valueLabel.frame = CGRectMake(width - 62.0, y + 11.0, 50.0, 18.0);
            CGFloat sliderX = 108.0;
            slider.frame = CGRectMake(sliderX, y + 5.0,
                                      width - 62.0 - 6.0 - sliderX, 30.0);
            y += 42.0;
        }
    }
    self.scrollView.contentSize = CGSizeMake(width, y + 12.0);

    CGFloat available = width - 24.0;
    CGFloat gap = 4.0;
    CGFloat buttonWidth = MAX(24.0, (available - gap * 9.0) / 10.0);
    for (NSUInteger i = 0; i < self.bandButtons.count; i++) {
        self.bandButtons[i].frame =
            CGRectMake((CGFloat)i * (buttonWidth + gap), 2.0, buttonWidth, 30.0);
    }

    if (self.typeControl) {
        CGRect current = self.typeControl.frame;
        CGFloat controlWidth = MIN(240.0, width - 60.0);
        self.typeControl.frame = CGRectMake((width - controlWidth) / 2.0,
                                            current.origin.y, controlWidth, 30.0);
    }
}

@end
