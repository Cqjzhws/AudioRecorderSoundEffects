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

// Mirrors the original "Effects" action sheet (Fade In / Fade Out / Parametric EQ /
// Mute / Pitch / Reverb / Delay / Insert Silence). Buffer edits are only offered
// when a handler is supplied (standalone app); the injected dylib passes nil.
+ (void)presentFromViewController:(nullable UIViewController *)viewController
               bufferEditHandler:(nullable SFBufferEditHandler)bufferEditHandler;

@end

NS_ASSUME_NONNULL_END
