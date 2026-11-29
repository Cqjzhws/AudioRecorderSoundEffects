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
    self = [super initWithTitle:@"延迟" panelHeight:226.0];
    if (self) {
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        float mins[4] = {0.0f, 0.0f, -100.0f, 10.0f};
        float maxs[4] = {100.0f, 2.0f, 100.0f, [[SFEffectChain sharedChain] delayLowCutMaximum]};

        NSMutableArray *sliders = [NSMutableArray array];
        for (NSUInteger i = 0; i < 4; i++) {
            SFVerticalSlider *slider =
                [[SFVerticalSlider alloc] initWithCaption:kSFDelayCaptions[i]];
            slider.minimumValue = mins[i];
            slider.maximumValue = maxs[i];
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

        // Fresh Delay unit defaults, as in the original addDelay flow.
        SFEffectSettings *fresh = [SFEffectSettings sharedSettings];
        for (NSUInteger i = 0; i < 4; i++) {
            [fresh setDelayValue:kSFDelayDefaults[i] atIndex:i];
            [sliders[i] setValueSilently:kSFDelayDefaults[i]];
        }
        [[SFEffectChain sharedChain] applySettings];
    }
    return self;
}

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat slidersTop = content.origin.y + 8.0;
    CGFloat slidersHeight = content.size.height - 14.0;
    CGFloat margin = 26.0;
    CGFloat count = (CGFloat)self.sliders.count;
    CGFloat itemWidth = 44.0;
    CGFloat usable = self.bounds.size.width - margin * 2.0;
    CGFloat gap = (usable - itemWidth * count) / MAX(1.0, count - 1.0);
    for (NSUInteger i = 0; i < self.sliders.count; i++) {
        SFVerticalSlider *slider = self.sliders[i];
        slider.frame = CGRectMake(margin + i * (itemWidth + gap), slidersTop,
                                  itemWidth, slidersHeight);
    }
}

@end
