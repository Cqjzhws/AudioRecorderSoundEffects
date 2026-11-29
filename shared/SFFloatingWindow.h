//
//  SFFloatingWindow.h
//  AudioRecorderSoundEffects
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFFloatingWindow : UIWindow

+ (instancetype)sharedWindow;
- (void)showFloatingButton;
- (void)hideFloatingButton;

@end

NS_ASSUME_NONNULL_END
