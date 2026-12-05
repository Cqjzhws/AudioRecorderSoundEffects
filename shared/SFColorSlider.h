//
//  SFColorSlider.h
//  AudioRecorderSoundEffects
//
//  Horizontal slider with a pre-rendered colour gradient track, hold-to-fine
//  and double-tap-to-reset, using the same colours as the level meter.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFColorSlider : UIView

@property (nonatomic, assign) float value; // 0..1
@property (nonatomic, copy, nullable) void (^onValueChanged)(float value);
- (void)setValueSilently:(float)value;

@end

NS_ASSUME_NONNULL_END
