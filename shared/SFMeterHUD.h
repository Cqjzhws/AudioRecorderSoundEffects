//
//  SFMeterHUD.h
//  AudioRecorderSoundEffects
//
//  Always-on translucent HUD showing input/output levels and effect status.
//  Draggable, tappable to collapse, remembers its position.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFMeterHUD : UIView

+ (void)start;

@end

NS_ASSUME_NONNULL_END
