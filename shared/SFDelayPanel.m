//
//  SFDelayPanel.m
//  AudioRecorderSoundEffects
//

#import "SFDelayPanel.h"
#import "SFVerticalSlider.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"

@interface SFDelayPanel ()
@property (nonatomic, strong) NSArray<SFVerticalSlider *> *sliders;
@end

@implementation SFDelayPanel

- (instancetype)init {
    self = [super initWithTitle:@"延迟" panelHeight:316.0];
    if (self) {
        [self setTitleSymbol:@"clock.arrow.circlepath" color:[UIColor systemPurpleColor]];
        [self addEnableToggleForType:SFEffectTypeDelay];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        float mins[4] = {0.0f, 0.0f, -100.0f, 10.0f};
        float maxs[4] = {100.0f, 2.0f, 100.0f, [[SFEffectChain sharedChain] delayLowCutMaximum]};

        NSMutableArray *sliders = [NSMutableArray array];
        for (NSUInteger i = 0; i < 4; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFDelayCaptions[i]];
            slider.minimumValue = mins[i];
            slider.maximumValue = maxs[i];
            slider.resetValue = kSFDelayDefaults[i];
            slider.valueFormatter = ^NSString *(float value) {
                return [NSString stringWithFormat:@"%.3g", value];
            };
            slider.value = [settings delayValueAtIndex:i];
            __weak typeof(self) weakSelf = self;
            slider.onValueChanged = ^(float value) {
                __strong typeof(weakSelf) self = weakSelf;
                SFEffectSettings *s = [SFEffectSettings sharedSettings];
                [s setDelayValue:value atIndex:i];
                [self markEffectEdited:SFEffectTypeDelay];
            };
            [self addSubview:slider];
            [sliders addObject:slider];
        }
        _sliders = sliders;
    }
    return self;
}

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat slidersTop = content.origin.y + 8.0;
    CGFloat slidersHeight = content.size.height - 14.0;
    CGFloat margin = 26.0;
    CGFloat count = (CGFloat)self.sliders.count;
    CGFloat usable = self.bounds.size.width - margin * 2.0;
    CGFloat itemWidth = MIN(46.0, MAX(32.0, usable / MAX(1.0, count) - 2.0));
    CGFloat gap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        SFVerticalSlider *slider = self.sliders[i];
        slider.frame = CGRectMake(margin + i * (itemWidth + gap), slidersTop,
                                  itemWidth, slidersHeight);
    }
}

@end
