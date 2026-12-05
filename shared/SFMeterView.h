//
//  SFMeterView.h
//  AudioRecorderSoundEffects
//
//  Simple input/output level bars + 生效/未生效 status.  Data is published by
//  the audio thread as atomics and polled here at ~25 Hz while on screen.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SFMeterStyle) {
    SFMeterStyleColumns = 0, // rainbow columns bouncing with the music
    SFMeterStyleBars = 1,    // classic horizontal in/out bars
    SFMeterStylePulse = 2    // neon LED pulse
};

@interface SFMeterView : UIView

// 0 columns / 1 bars / 2 pulse.  The view also follows
// SFEffectSettings.meterStyle on every tick.
@property (nonatomic, assign) SFMeterStyle meterStyle;

// When set, the preset-name label always uses this colour instead of the
// green/orange status colour (used by the floating HUD).
@property (nonatomic, strong, nullable) UIColor *statusTextColor;

- (instancetype)init;

// Height the meter needs for its current drawing: bar height plus the real
// line height of the preset-name label. Used by the floating bar so the pill
// wraps its content instead of using a fixed height.
- (CGFloat)preferredHeight;

// Narrowest width that still fits the IN/OUT captions, a usable bar length and
// the current preset name. The floating bar uses it to shrink-wrap the meter.
- (CGFloat)preferredWidth;

@end

NS_ASSUME_NONNULL_END
