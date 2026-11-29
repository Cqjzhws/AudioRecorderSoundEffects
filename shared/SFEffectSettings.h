//
//  SFEffectSettings.h
//  AudioRecorderSoundEffects
//
//  Parameter model ported 1:1 from AudioRecorder 6.0.3 (net.limneos.AudioRecorder).
//  All ranges / defaults below are taken from the original binary, not invented.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SFEffectType) {
    SFEffectTypeEQ = 0,
    SFEffectTypePitch,
    SFEffectTypeReverb,
    SFEffectTypeDelay
};

// 10 parametric bands, exactly the frequencies shown in the original EQ panel.
extern const float kSFEQBandFrequencies[10];
extern NSString * _Nonnull const kSFEQBandCaptions[11];

// Original EQ slider range: min -24 dB / max +24 dB / default 0.
extern const float kSFEQGainMin;
extern const float kSFEQGainMax;

// Original Pitch slider: min -2400 cents / max +2400 cents / default 1.0.
extern const float kSFPitchMin;
extern const float kSFPitchMax;
extern const float kSFPitchDefault;

// Reverb2 sliders (valueID 0..5) as laid out by ARReverbView.
extern const float kSFReverbMins[6];
extern const float kSFReverbMaxs[6];
extern const float kSFReverbDefaults[6];
extern NSString * _Nonnull const kSFReverbCaptions[6];

// Delay sliders (valueID 0..3) as laid out by ARDelayView.
extern const float kSFDelayDefaults[4];
extern NSString * _Nonnull const kSFDelayCaptions[4];

@interface SFEffectSettings : NSObject

+ (SFEffectSettings *)sharedSettings;

// EQ
@property (nonatomic, assign) BOOL eqEnabled;
@property (nonatomic, assign) float eqGlobalGain;
- (float)eqGainAtIndex:(NSUInteger)index;
- (void)setEqGain:(float)value atIndex:(NSUInteger)index;

// Pitch
@property (nonatomic, assign) BOOL pitchEnabled;
@property (nonatomic, assign) float pitchCents;

// Reverb (ids 0..5: Wet/Dry, Gain, MinDelay, MaxDelay, Decay0Hz, DecayNyq)
@property (nonatomic, assign) BOOL reverbEnabled;
- (float)reverbValueAtIndex:(NSUInteger)index;
- (void)setReverbValue:(float)value atIndex:(NSUInteger)index;

// Delay (ids 0..3: Wet/Dry, DelayTime, Feedback, LowCut)
@property (nonatomic, assign) BOOL delayEnabled;

// Realtime AudioQueue takeover switch (default NO).
@property (nonatomic, assign) BOOL applyToPlayback;
// Last applied EQ preset name, shown in the effects menu.
@property (nonatomic, copy) NSString *eqPresetName;

- (float)delayValueAtIndex:(NSUInteger)index;
- (void)setDelayValue:(float)value atIndex:(NSUInteger)index;

// Snapshot / restore is used by the panels: the original previews edits live
// on the AudioUnit and discards them when "Cancel" is tapped.
- (NSDictionary *)snapshot;
- (void)restoreSnapshot:(NSDictionary *)snapshot;

- (BOOL)isEnabledForType:(SFEffectType)type;
- (void)setEnabled:(BOOL)enabled forType:(SFEffectType)type;

@end

NS_ASSUME_NONNULL_END
