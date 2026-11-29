//
//  SFVerticalSlider.h
//  AudioRecorderSoundEffects
//
//  Vertical slider + caption, matching the look of the FreqSlider / ReverbSlider
//  / DelaySlider views in the original app (rotated UISlider, round gray thumb).
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFVerticalSlider : UIView

@property (nonatomic, assign) float minimumValue;
@property (nonatomic, assign) float maximumValue;
@property (nonatomic, assign) float value;
@property (nonatomic, copy, nullable) void (^onValueChanged)(float value);
@property (nonatomic, copy) NSString *caption;

- (instancetype)initWithCaption:(NSString *)caption;

// Updates the slider without firing onValueChanged (used for preset loading).
- (void)setValueSilently:(float)value;

@end

NS_ASSUME_NONNULL_END
