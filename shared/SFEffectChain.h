//
//  SFEffectChain.h
//  AudioRecorderSoundEffects
//
//  AVAudioEngine chain driven by the Tesla section: 10-band EQ + reverb.
//

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "SFEffectSettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFEffectChain : NSObject

@property (nonatomic, readonly) AVAudioUnitEQ *eqUnit;
@property (nonatomic, readonly) AVAudioUnitEffect *reverbUnit;   // nil if Reverb2 unavailable
@property (nonatomic, readonly) AVAudioUnitReverb *reverbFallbackUnit;

@property (nonatomic, readonly) NSArray<AVAudioNode *> *orderedNodes;
@property (nonatomic, assign) double sampleRate;
@property (nonatomic, weak, readonly, nullable) AVAudioEngine *attachedEngine;

+ (instancetype)sharedChain;

// Applies SFEffectSettings to every live chain (host injection + built-in audition).
+ (void)applyAllSettings;

// Attaches all effect nodes to an engine. Safe to call more than once.
- (void)attachToEngine:(AVAudioEngine *)engine;

// source -> EQ -> Reverb -> mixer
- (void)connectSource:(AVAudioNode *)source
              toMixer:(AVAudioNode *)mixer
               engine:(AVAudioEngine *)engine
               format:(nullable AVAudioFormat *)format;

// Pushes SFEffectSettings into the AudioUnits. Disabled effects are made neutral.
- (void)applySettings;

@end

NS_ASSUME_NONNULL_END
