//
//  SFEngineInjector.h
//  AudioRecorderSoundEffects
//
//  Best-effort insertion of the ported effect chain into a host application's
//  AVAudioEngine: any node that is connected to the engine's main mixer is
//  routed through source -> EQ -> Pitch -> Reverb -> Delay -> main mixer.
//

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFEngineInjector : NSObject

+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;

+ (BOOL)shouldInterceptFrom:(AVAudioNode *)source
                         to:(AVAudioNode *)destination
                   inEngine:(AVAudioEngine *)engine;

+ (void)connectFrom:(AVAudioNode *)source
            toMixer:(AVAudioNode *)mixer
           inEngine:(AVAudioEngine *)engine
             format:(nullable AVAudioFormat *)format;

@end

NS_ASSUME_NONNULL_END
