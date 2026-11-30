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

// Tesla 5-band EQ: captions, one-tap preset names, immersion levels.
extern NSString * _Nonnull const kSFTeslaBandCaptions[5];
#define SF_TESLA_PRESET_COUNT 13
extern NSString * _Nonnull const kSFTeslaPresetNames[SF_TESLA_PRESET_COUNT];
extern NSString * _Nonnull const kSFTeslaImmersionNames[3];

// iPhone headphone accommodation levels: 关 / 弱 / 中 / 强.
extern NSString * _Nonnull const kSFPhoneLevelNames[4];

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
// Processing bypass: keep the takeover wired but run no DSP at all.  Used to
// tell apart takeover-side noise from DSP-side distortion.
@property (nonatomic, assign) BOOL processingBypass;
// Last applied EQ preset name, shown in the effects menu.
@property (nonatomic, copy) NSString *eqPresetName;
@property (nonatomic, assign) NSInteger eqPresetIndex;
@property (nonatomic, copy) NSString *reverbPresetName;
@property (nonatomic, assign) NSInteger reverbPresetIndex;

// Independent section switches; all three can stack on top of the standard set.
@property (nonatomic, assign) BOOL teslaEnabled;
@property (nonatomic, assign) BOOL phoneEnabled;
@property (nonatomic, assign) BOOL maxEnabled;

// Tesla section (independent storage; never overwrites the standard values).
@property (nonatomic, assign) NSInteger teslaImmersion; // 0 off / 1 standard / 2 high
@property (nonatomic, assign) float teslaBalance;      // -1 left ... +1 right
@property (nonatomic, assign) float teslaFade;         // kept for UI, not applied
@property (nonatomic, assign) NSInteger teslaPresetIndex;
@property (nonatomic, copy) NSString *teslaPresetName;
// Spatial (Tesla immersive presets): M/S width, cross-feed, Haas delay.
@property (nonatomic, assign) float teslaSpatialWidth;  // 0..1
@property (nonatomic, assign) float teslaCrossfeed;     // 0..0.35
@property (nonatomic, assign) float teslaHaasMs;        // 0..12 ms

- (float)teslaGainAtIndex:(NSUInteger)index;
- (void)setTeslaGain:(float)value atIndex:(NSUInteger)index;
- (void)applyTeslaPresetAtIndex:(NSInteger)index;

// iPhone headphone-accommodation section.
@property (nonatomic, assign) NSInteger phoneTone;       // 平衡音 0..3
@property (nonatomic, assign) NSInteger phoneVocal;      // 音域 0..3
@property (nonatomic, assign) NSInteger phoneBrightness; // 明亮度 0..3
@property (nonatomic, assign) float phoneStrength;       // 总强度 0..1

// 最强音效 (max) mastering chain.
@property (nonatomic, assign) float maxSub;        // 60 Hz low shelf, 0..12 dB
@property (nonatomic, assign) float maxBass;       // 120 Hz low shelf, 0..12 dB
@property (nonatomic, assign) float maxPresence;   // 3.2 kHz peak, 0..12 dB
@property (nonatomic, assign) float maxAir;        // 10 kHz high shelf, 0..12 dB
@property (nonatomic, assign) float maxExciter;    // harmonic exciter 0..1
@property (nonatomic, assign) float maxWidth;      // stereo width 0..1
@property (nonatomic, assign) float maxThreshold;  // compressor threshold -40..0 dB
@property (nonatomic, assign) float maxRatio;      // compressor ratio 1..8
@property (nonatomic, assign) float maxAttack;     // compressor attack 1..100 ms
@property (nonatomic, assign) float maxRelease;    // compressor release 50..500 ms
@property (nonatomic, assign) float maxOutput;     // output trim -12..+12 dB
@property (nonatomic, assign) BOOL maxCompressor;  // linked compressor
@property (nonatomic, assign) BOOL maxLimiter;     // end-of-chain soft limiter

- (NSInteger)enabledSectionCount;
- (void)disableAllSections;

// Section-aware values used by every playback path.
- (BOOL)effectiveEQEnabled;
- (float)effectiveEQGlobalGain;
- (float)effectiveEQGainAtIndex:(NSUInteger)band;
- (BOOL)getEffectiveReverbValues:(float * _Nonnull)values enabled:(BOOL * _Nonnull)enabled;
- (BOOL)getEffectiveDelayValues:(float * _Nonnull)values enabled:(BOOL * _Nonnull)enabled;
- (float)effectiveBalance;
- (NSString *)currentPresetDisplayName;

- (float)delayValueAtIndex:(NSUInteger)index;
- (void)setDelayValue:(float)value atIndex:(NSUInteger)index;

// Snapshot / restore is used by the panels: the original previews edits live
// on the AudioUnit and discards them when "Cancel" is tapped.
- (NSDictionary *)snapshot;
- (void)restoreSnapshot:(NSDictionary *)snapshot;

- (BOOL)isEnabledForType:(SFEffectType)type;
- (void)setEnabled:(BOOL)enabled forType:(SFEffectType)type;

// Main-thread persistence (NSUserDefaults suite per host bundle id).
- (void)save;
- (void)resetToDefaults;

@end

NS_ASSUME_NONNULL_END
