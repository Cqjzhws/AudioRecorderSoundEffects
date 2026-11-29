//
//  SFEffectsMenu.h
//  AudioRecorderSoundEffects
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SFBufferEdit) {
    SFBufferEditFadeIn = 0,
    SFBufferEditFadeOut,
    SFBufferEditMute,
    SFBufferEditInsertSilence
};

typedef void (^SFBufferEditHandler)(SFBufferEdit edit);

@interface SFEffectsMenu : NSObject

// Mirrors the original "Effects" action sheet. Buffer edits are only offered
// when a handler is supplied (standalone app); the injected dylib passes nil.
// The menu is added directly to a foreground window; no presentation controller
// is involved.
+ (void)presentFromViewController:(nullable UIViewController *)viewController
               bufferEditHandler:(nullable SFBufferEditHandler)bufferEditHandler;

// Floating-button behaviour: open the menu, or close it if it is already open.
+ (void)toggleWithBufferEditHandler:(nullable SFBufferEditHandler)bufferEditHandler;

+ (BOOL)isMenuOpen;

@end

NS_ASSUME_NONNULL_END
