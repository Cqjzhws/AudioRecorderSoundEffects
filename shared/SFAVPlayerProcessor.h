//
//  SFAVPlayerProcessor.h
//  AudioRecorderSoundEffects
//
//  AVPlayer / MTAudioProcessingTap takeover sharing the same DSP formulas and
//  SFEffectSettings as the AudioQueue path.
//

#import <Foundation/Foundation.h>

@class AVPlayerItem;
@class AVPlayer;

NS_ASSUME_NONNULL_BEGIN

@interface SFAVPlayerProcessor : NSObject

+ (void)applyCurrentSettings;
+ (void)ensureTapForItem:(AVPlayerItem *)item attempts:(NSInteger)attempts;
+ (void)kickEnsureForPlayer:(nullable AVPlayer *)player;
+ (void)kickEnsureForPlayer:(nullable AVPlayer *)player attempts:(NSInteger)attempts;

@end

NS_ASSUME_NONNULL_END
