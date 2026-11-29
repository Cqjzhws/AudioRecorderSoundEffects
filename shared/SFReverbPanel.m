//
//  SFReverbPanel.m
//  AudioRecorderSoundEffects
//

#import "SFReverbPanel.h"
#import "SFVerticalSlider.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"
#import "SFEffectPresets.h"
#import "SFTheme.h"
#import "SFUIKitUtil.h"

@interface SFReverbPanel ()
@property (nonatomic, strong) UILabel *presetLabel;
@property (nonatomic, strong) UIButton *presetButton;
@property (nonatomic, strong) NSArray<NSString *> *presetNames;
@property (nonatomic, strong) NSArray<NSString *> *presetDisplayNames;
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@property (nonatomic, assign) NSInteger presetIndex;
@end

@implementation SFReverbPanel

- (instancetype)init {
    self = [super initWithTitle:@"混响" panelHeight:264.0];
    if (self) {
        _presetIndex = 0;
        _presetNames = [[SFEffectChain sharedChain] reverbPresetNames];
        NSMutableArray<NSString *> *displayNames = [NSMutableArray array];
        for (NSString *name in _presetNames) {
            [displayNames addObject:[SFEffectPresets chineseNameForReverbPreset:name]];
        }
        _presetDisplayNames = displayNames;

        _presetLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _presetLabel.text = @"预设：";
        _presetLabel.textColor = [UIColor colorWithWhite:0.8 alpha:1.0];
        _presetLabel.font = [UIFont systemFontOfSize:12.0];
        [self addSubview:_presetLabel];

        _presetButton = [UIButton buttonWithType:UIButtonTypeSystem];
        NSString *title = self.presetDisplayNames.count ? self.presetDisplayNames[0] : @"默认";
        [_presetButton setTitle:title forState:UIControlStateNormal];
        [_presetButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _presetButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
        _presetButton.backgroundColor = [SFTheme fieldBackground];
        _presetButton.layer.cornerRadius = 6.0;
        [_presetButton addTarget:self action:@selector(showPresetPicker)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_presetButton];

        NSMutableArray *sliders = [NSMutableArray array];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        for (NSUInteger i = 0; i < 6; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFReverbCaptions[i]];
            slider.minimumValue = kSFReverbMins[i];
            slider.maximumValue = kSFReverbMaxs[i];
            slider.value = [settings reverbValueAtIndex:i];
            __weak typeof(self) weakSelf = self;
            slider.onValueChanged = ^(float value) {
                __strong typeof(weakSelf) self = weakSelf;
                SFEffectSettings *s = [SFEffectSettings sharedSettings];
                [s setReverbValue:value atIndex:i];
                [self markEffectEdited:SFEffectTypeReverb];
            };
            [self addSubview:slider];
            [sliders addObject:slider];
        }
        _sliders = sliders;

        // Fresh Reverb2 unit defaults, as in the original addReverb flow.
        SFEffectSettings *fresh = [SFEffectSettings sharedSettings];
        for (NSUInteger i = 0; i < 6; i++) {
            [fresh setReverbValue:kSFReverbDefaults[i] atIndex:i];
            [sliders[i] setValueSilently:kSFReverbDefaults[i]];
        }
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
    CGFloat itemWidth = 34.0;
    CGFloat usable = self.bounds.size.width - margin * 2.0;
    CGFloat gap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        SFVerticalSlider *slider = self.sliders[i];
        slider.frame = CGRectMake(margin + i * (itemWidth + gap), slidersTop,
                                  itemWidth, slidersHeight);
    }
}

- (void)showPresetPicker {
    if (!self.presetNames.count) {
        return;
    }
    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"预设"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < self.presetNames.count; i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:self.presetDisplayNames[i]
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
    self.presetIndex = (NSInteger)index;
    [[SFEffectChain sharedChain] applyReverbPresetAtIndex:(NSInteger)index];
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    for (NSUInteger i = 0; i < 6; i++) {
        [self.sliders[i] setValueSilently:[settings reverbValueAtIndex:i]];
    }
    [self.presetButton setTitle:self.presetDisplayNames[index] forState:UIControlStateNormal];
    [self markEffectEdited:SFEffectTypeReverb];
}

- (UIViewController *)topViewController {
    UIViewController *top = self.window.rootViewController ?: SFCurrentTopViewController();
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

@end
