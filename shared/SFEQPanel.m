//
//  SFEQPanel.m
//  AudioRecorderSoundEffects
//

#import "SFEQPanel.h"
#import "SFVerticalSlider.h"
#import "SFEffectPresets.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"
#import "SFTheme.h"
#import "SFUIKitUtil.h"

@interface SFEQPanel ()
@property (nonatomic, strong) UILabel *presetLabel;
@property (nonatomic, strong) UIButton *presetButton;
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@property (nonatomic, assign) NSUInteger presetIndex;
@end

@implementation SFEQPanel

- (instancetype)init {
    self = [super initWithTitle:@"参数均衡器" panelHeight:264.0];
    if (self) {
        _presetIndex = 0;

        _presetLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _presetLabel.text = @"预设：";
        _presetLabel.textColor = [UIColor colorWithWhite:0.8 alpha:1.0];
        _presetLabel.font = [UIFont systemFontOfSize:12.0];
        [self addSubview:_presetLabel];

        _presetButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_presetButton setTitle:@"Flat" forState:UIControlStateNormal];
        [_presetButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _presetButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
        _presetButton.backgroundColor = [SFTheme fieldBackground];
        _presetButton.layer.cornerRadius = 6.0;
        [_presetButton addTarget:self action:@selector(showPresetPicker)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_presetButton];

        NSMutableArray *sliders = [NSMutableArray array];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        for (NSUInteger i = 0; i < 11; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFEQBandCaptions[i]];
            slider.minimumValue = kSFEQGainMin;
            slider.maximumValue = kSFEQGainMax;
            if (i == 0) {
                slider.value = settings.eqGlobalGain;
            } else {
                slider.value = [settings eqGainAtIndex:i - 1];
            }
            __weak typeof(self) weakSelf = self;
            slider.onValueChanged = ^(float value) {
                __strong typeof(weakSelf) self = weakSelf;
                [self handleSliderChangeAtIndex:i value:value];
            };
            [self addSubview:slider];
            [sliders addObject:slider];
        }
        _sliders = sliders;

        // The original creates a fresh AUNBandEQ (gain 0 on every band) and a
        // fresh EQView (every slider at 0) each time the panel is opened.
        SFEffectSettings *fresh = [SFEffectSettings sharedSettings];
        for (NSUInteger i = 0; i < 10; i++) {
            [fresh setEqGain:0.0f atIndex:i];
            [sliders[i + 1] setValueSilently:0.0f];
        }
        fresh.eqGlobalGain = 0.0f;
        [sliders[0] setValueSilently:0.0f];
        [SFEffectChain applyAllSettings];
    }
    return self;
}

- (void)layoutContent {
    CGRect content = [self contentRect];

    CGFloat presetY = content.origin.y + 2.0;
    self.presetLabel.frame = CGRectMake(18, presetY, 52, 22);
    self.presetButton.frame = CGRectMake(72, presetY - 2, self.bounds.size.width - 90, 26);

    CGFloat slidersTop = content.origin.y + 30.0;
    CGFloat slidersHeight = content.size.height - 32.0;
    CGFloat margin = 14.0;
    CGFloat count = (CGFloat)self.sliders.count;
    CGFloat itemWidth = 26.0;
    CGFloat usable = self.bounds.size.width - margin * 2.0;
    CGFloat gap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        SFVerticalSlider *slider = self.sliders[i];
        slider.frame = CGRectMake(margin + i * (itemWidth + gap), slidersTop,
                                  itemWidth, slidersHeight);
    }
}

- (void)handleSliderChangeAtIndex:(NSUInteger)index value:(float)value {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    if (index == 0) {
        settings.eqGlobalGain = value;
    } else {
        [settings setEqGain:value atIndex:index - 1];
    }
    [self markEffectEdited:SFEffectTypeEQ];
}

- (void)showPresetPicker {
    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"预设"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *titles = [SFEffectPresets eqPresetTitles];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < titles.count; i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:titles[i]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            [weakSelf selectPresetAtIndex:i];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.presetButton;
        sheet.popoverPresentationController.sourceRect = self.presetButton.bounds;
    }
    [[self topViewController] presentViewController:sheet animated:YES completion:nil];
}

- (void)selectPresetAtIndex:(NSUInteger)index {
    self.presetIndex = index;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.eqPresetName = [SFEffectPresets eqPresetTitles][index];
    const float *gains = [SFEffectPresets eqGainsForPresetAtIndex:index];
    for (NSUInteger i = 0; i < 10; i++) {
        [settings setEqGain:gains[i] atIndex:i];
        [self.sliders[i + 1] setValueSilently:gains[i]];
    }
    float globalGain =
        [SFEffectPresets globalGainAfterPresetWithBandGains:gains
                                          currentGlobalGain:settings.eqGlobalGain];
    settings.eqGlobalGain = globalGain;
    [self.sliders[0] setValueSilently:globalGain];

    [self.presetButton setTitle:[SFEffectPresets eqPresetTitles][index]
                       forState:UIControlStateNormal];

    [self markEffectEdited:SFEffectTypeEQ];
}

- (UIViewController *)topViewController {
    UIViewController *top = self.window.rootViewController ?: SFCurrentTopViewController();
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

@end
