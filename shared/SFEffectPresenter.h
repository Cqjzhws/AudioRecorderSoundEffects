//
//  SFEffectPresenter.h
//  AudioRecorderSoundEffects
//

#import <UIKit/UIKit.h>
#import "SFEffectSettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFEffectPresenter : NSObject

+ (void)presentEffect:(SFEffectType)type
   fromViewController:(nullable UIViewController *)viewController;

@end

NS_ASSUME_NONNULL_END
