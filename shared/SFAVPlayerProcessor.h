//
//  SFAVPlayerProcessor.h
//  AudioRecorderSoundEffects
//
//  AVPlayer / MTAudioProcessingTap takeover sharing the same DSP formulas and
//  SFEffectSettings as the AudioQueue path.
//

#import <Foundation/Foundation.h>

@class AVPlayerItem;

NS_ASSUME_NONNULL_BEGIN

@interface SFAVPlayerProcessor : NSObject

+ (void)applyCurrentSettings;
+ (void)ensureTapForItem:(AVPlayerItem *)item attempts:(NSInteger)attempts;

// nil if no AVPlayer tap is installed.
+ (nullable NSString *)statusText;

@end

NS_ASSUME_NONNULL_END
