//
//  SFFloatingWindow.h
//  AudioRecorderSoundEffects
//
//  Despite the historical name, this is now a plain view-hosted controller:
//  it attaches the floating button to the host app's current key window instead
//  of creating a private UIWindow.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFFloatingWindow : NSObject

+ (instancetype)sharedWindow;
- (void)showFloatingButton;
- (void)hideFloatingButton;

@end

NS_ASSUME_NONNULL_END
