//
//  SFPitchPanel.m
//  AudioRecorderSoundEffects
//

#import "SFPitchPanel.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"
#import "SFTheme.h"

@interface SFPitchPanel ()
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UIButton *resetButton;
@property (nonatomic, strong) UILabel *noteLabel;
@end

@implementation SFPitchPanel

- (instancetype)init {
    self = [super initWithTitle:@"变调" panelHeight:222.0];
    if (self) {
        [self setTitleSymbol:@"tuningfork" color:[UIColor systemGreenColor]];
        [self addEnableToggleForType:SFEffectTypePitch];
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];

        _slider = [[UISlider alloc] initWithFrame:CGRectZero];
        _slider.minimumValue = kSFPitchMin;
        _slider.maximumValue = kSFPitchMax;
        _slider.value = settings.pitchCents;
        _slider.minimumTrackTintColor = [SFTheme sliderTrack];
        _slider.maximumTrackTintColor = [SFTheme sliderTrack];
        [_slider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        [_slider addTarget:self
                    action:@selector(sliderChanged:)
          forControlEvents:UIControlEventValueChanged];
        [self addSubview:_slider];

        _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _valueLabel.textColor = [UIColor whiteColor];
        _valueLabel.font = [UIFont systemFontOfSize:12.0];
        _valueLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_valueLabel];

        _noteLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _noteLabel.text = @"实时路径不含变调";
        _noteLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _noteLabel.font = [UIFont systemFontOfSize:8.5];
        _noteLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_noteLabel];

        _resetButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_resetButton setTitle:@"重置" forState:UIControlStateNormal];
        [_resetButton setTitleColor:[SFTheme accentColor] forState:UIControlStateNormal];
        _resetButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
        [_resetButton addTarget:self action:@selector(resetTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_resetButton];

        [self updateValueLabel];
        [SFEffectChain applyAllSettings];
    }
    return self;
}

- (void)layoutContent {
    CGRect content = [self contentRect];
    CGFloat centerY = content.origin.y + content.size.height / 2.0;
    self.slider.frame = CGRectMake(24, centerY - 34, self.bounds.size.width - 48, 24);
    self.valueLabel.frame = CGRectMake(0, centerY - 2, self.bounds.size.width, 18);
    self.resetButton.frame = CGRectMake(self.bounds.size.width / 2.0 - 40,
                                        centerY + 16, 80, 28);
    self.noteLabel.frame = CGRectMake(0, CGRectGetMaxY(content) - 14,
                                      self.bounds.size.width, 14);
}

- (void)sliderChanged:(UISlider *)slider {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.pitchCents = slider.value;
    [self updateValueLabel];
    [self markEffectEdited:SFEffectTypePitch];
}

- (void)resetTapped {
    self.slider.value = kSFPitchDefault;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.pitchCents = kSFPitchDefault;
    [self updateValueLabel];
    [self markEffectEdited:SFEffectTypePitch];
}

- (void)updateValueLabel {
    // The original label uses a "%.2f" format (Pitch value in cents).
    self.valueLabel.text = [NSString stringWithFormat:@"%.2f", self.slider.value];
}

@end
