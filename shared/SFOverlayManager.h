//
//  SFOverlayManager.h
//  AudioRecorderSoundEffects
//
//  Single-window overlay host. Menu and effect panels are added directly as
//  subviews of a real foreground window, so nothing depends on
//  presentViewController / a host view controller.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFOverlayManager : NSObject

// Main-thread only. Returns the key window of a foreground scene, then any
// visible app window, then a lazily-created overlay window.
+ (nullable UIWindow *)presentationWindow;

// Replaces any existing overlay content (menu or panel), so layers never stack.
+ (void)showContentView:(UIView *)contentView;

+ (void)close;
+ (BOOL)isOpen;

@end

NS_ASSUME_NONNULL_END
