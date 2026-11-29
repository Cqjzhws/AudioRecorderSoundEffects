//
//  SFAuditionEngine.h
//  AudioRecorderSoundEffects
//
//  Built-in audition player for the injected dylib. Uses its own AVAudioEngine
//  and its own SFEffectChain instance, so it never fights with the host app's
//  engine that SFEngineInjector may have hooked.
//

#import <Foundation/Foundation.h>
#import "SFEffectsMenu.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFAuditionEngine : NSObject

+ (instancetype)sharedEngine;

- (BOOL)prepare;
- (void)play;
- (void)pause;
- (void)togglePlayback;
- (BOOL)isPlaying;

// Applies fade in/out, mute or insert-silence to the built-in test audio and
// restarts playback so the change is immediately audible.
- (void)applyBufferEdit:(SFBufferEdit)edit;
- (void)resetAuditionBuffer;

@property (nonatomic, readonly) BOOL muted;
@property (nonatomic, readonly) BOOL fadeInApplied;
@property (nonatomic, readonly) BOOL fadeOutApplied;

@end

NS_ASSUME_NONNULL_END
