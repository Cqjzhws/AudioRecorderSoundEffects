//
//  SFAudioQueueProcessor.h
//  AudioRecorderSoundEffects
//
//  Best-effort realtime AudioQueue takeover: hooks AudioQueueEnqueueBuffer and
//  processes LPCM buffers in place with AUNBandEQ -> Reverb2 -> Delay.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFAudioQueueProcessor : NSObject

// Called on the main thread whenever SFEffectSettings change.
+ (void)applyCurrentSettings;

@end

NS_ASSUME_NONNULL_END
