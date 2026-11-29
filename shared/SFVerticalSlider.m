//
//  SFVerticalSlider.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import "SFVerticalSlider.h"
#import "SFTheme.h"

@interface SFVerticalSlider ()
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *captionLabel;
@end

@implementation SFVerticalSlider

- (instancetype)initWithCaption:(NSString *)caption {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _caption = [caption copy];
        _minimumValue = 0.0f;
        _maximumValue = 1.0f;
        _value = 0.0f;

        _slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 110, 20)];
        _slider.minimumTrackTintColor = [SFTheme sliderTrack];
        _slider.maximumTrackTintColor = [SFTheme sliderTrack];
        _slider.thumbTintColor = [UIColor colorWithWhite:0.5 alpha:1.0];
        [_slider setThumbImage:[SFTheme roundThumbImage] forState:UIControlStateNormal];
        _slider.transform = CGAffineTransformMakeRotation(-M_PI_2);
        [_slider addTarget:self
                    action:@selector(sliderChanged:)
          forControlEvents:UIControlEventValueChanged];
        [self addSubview:_slider];

        _captionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _captionLabel.text = caption;
        _captionLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        _captionLabel.font = [SFTheme captionFont];
        _captionLabel.textAlignment = NSTextAlignmentCenter;
        _captionLabel.adjustsFontSizeToFitWidth = YES;
        _captionLabel.minimumScaleFactor = 0.6;
        [self addSubview:_captionLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat captionHeight = 14.0;
    CGFloat sliderLength = MAX(20.0, self.bounds.size.height - captionHeight - 4.0);
    self.captionLabel.frame = CGRectMake(0, self.bounds.size.height - captionHeight,
                                         self.bounds.size.width, captionHeight);
    self.slider.bounds = CGRectMake(0, 0, sliderLength, 24);
    self.slider.center = CGPointMake(self.bounds.size.width / 2.0,
                                     (self.bounds.size.height - captionHeight) / 2.0);
}

- (void)setCaption:(NSString *)caption {
    _caption = [caption copy];
    self.captionLabel.text = caption;
}

- (void)setMinimumValue:(float)minimumValue {
    _minimumValue = minimumValue;
    self.slider.minimumValue = minimumValue;
}

- (void)setMaximumValue:(float)maximumValue {
    _maximumValue = maximumValue;
    self.slider.maximumValue = maximumValue;
}

- (float)value {
    return self.slider.value;
}

- (void)setValue:(float)value {
    self.slider.value = value;
}

- (void)setValueSilently:(float)value {
    self.slider.value = value;
}

- (void)sliderChanged:(UISlider *)slider {
    if (self.onValueChanged) {
        self.onValueChanged(slider.value);
    }
}

@end
