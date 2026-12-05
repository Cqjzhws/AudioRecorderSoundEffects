//
//  SFTheme.h
//  AudioRecorderSoundEffects
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFTheme : NSObject

+ (UIColor *)panelBackground;   // original: white 0.25 alpha 0.4 over dark
+ (UIColor *)panelBorder;
+ (UIColor *)titleColor;        // original: grayColor
+ (UIColor *)accentColor;       // original: r0.388 g0.667 b0.918
+ (UIColor *)fieldBackground;
+ (UIColor *)sliderTrack;
+ (UIFont *)titleFont;          // 13pt
+ (UIFont *)captionFont;        // 9pt
+ (UIFont *)buttonFont;         // 15pt

+ (UIImage *)roundThumbImage;   // 16x16 gray circle, same as the original

// Shared pill styling for preset / quick-preset buttons.
+ (void)stylePresetButton:(UIButton *)button selected:(BOOL)selected;
// Secondary action button (e.g. "保存为自定义预设").
+ (void)styleSecondaryButton:(UIButton *)button;

@end

NS_ASSUME_NONNULL_END
