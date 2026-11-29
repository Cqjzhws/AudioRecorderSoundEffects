//
//  SFOverlayManager.h
//  AudioRecorderSoundEffects
//
//  Hosts the floating button, menus and panels as subviews of the host app's
//  key window (or rootViewController.view as a fallback). No private UIWindow.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFOverlayManager : NSObject

// Foreground key window if possible, else a visible window's rootViewController.view.
+ (nullable UIView *)hostView;

// Keeps the floating button on the host view's topmost layer.
+ (void)registerFloatingButton:(UIView *)button;

// Replaces any existing overlay content, inserting it below the floating button.
+ (void)showContentView:(UIView *)contentView;

+ (void)close;
+ (BOOL)isOpen;
+ (void)reattachFloatingButton;

@end

NS_ASSUME_NONNULL_END
