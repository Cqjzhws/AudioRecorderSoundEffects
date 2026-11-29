//
//  SFEffectChain.h
//  AudioRecorderSoundEffects
//
//  Real-time re-creation of the AudioRecorder 6.0.3 effect chain:
//    EQ      -> AUNBandEQ        (aufx / nbeq)
//    Pitch   -> NewTimePitch     (aufx / nutp)
//    Reverb  -> Reverb2          (aufx / rvb2)
//    Delay   -> Delay            (aufx / dely)
//
//  Parameter ids, ranges and defaults are the ones used by the original app.
//

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "SFEffectSettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFEffectChain : NSObject

@property (nonatomic, readonly) AVAudioUnitEQ *eqUnit;
@property (nonatomic, readonly) AVAudioUnitTimePitch *pitchUnit;
@property (nonatomic, readonly) AVAudioUnitEffect *reverbUnit;   // nil if Reverb2 unavailable
@property (nonatomic, readonly) AVAudioUnitReverb *reverbFallbackUnit;
@property (nonatomic, readonly) AVAudioUnitEffect *delayUnit;    // nil if Delay unavailable
@property (nonatomic, readonly) AVAudioUnitDelay *delayFallbackUnit;

@property (nonatomic, readonly) NSArray<AVAudioNode *> *orderedNodes;
@property (nonatomic, assign) double sampleRate;
@property (nonatomic, weak, readonly, nullable) AVAudioEngine *attachedEngine;

+ (instancetype)sharedChain;

// Applies SFEffectSettings to every live chain (host injection + built-in audition).
+ (void)applyAllSettings;

// Attaches all effect nodes to an engine. Safe to call more than once.
- (void)attachToEngine:(AVAudioEngine *)engine;

// source -> EQ -> Pitch -> Reverb -> Delay -> mixer
- (void)connectSource:(AVAudioNode *)source
              toMixer:(AVAudioNode *)mixer
               engine:(AVAudioEngine *)engine
               format:(nullable AVAudioFormat *)format;

// Pushes SFEffectSettings into the AudioUnits. Disabled effects are made neutral.
- (void)applySettings;

// Reverb2 factory presets (names shown in the original preset picker).
- (NSArray<NSString *> *)reverbPresetNames;
- (void)applyReverbPresetAtIndex:(NSInteger)index;  // also refreshes settings ids 0..5
- (void)reloadReverbValuesFromUnit;

// LowCut slider upper bound for the current sample rate (sampleRate / 2).
- (float)delayLowCutMaximum;

@end

NS_ASSUME_NONNULL_END
