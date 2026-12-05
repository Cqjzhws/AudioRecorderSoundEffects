//
//  SFEffectSettings.h
//  AudioRecorderSoundEffects
//
//  Settings model: playback switch + the Tesla section (19 presets, 10-band
//  EQ, spatial fine-tune, pre-attenuation and the preset engine modules).
//  All other sections were removed together with their menu entries.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Standard 10-band frequencies still used by the AVAudioUnit EQ path.
extern const float kSFEQBandFrequencies[10];

// Tesla 10-band EQ (32/64/125/250/500/1k/2k/4k/8k/16k Hz).
extern NSString * _Nonnull const kSFTeslaBandCaptions[10];
#define SF_TESLA_BAND_COUNT 10
#define SF_TESLA_PRESET_COUNT 19
#define SF_TESLA_CUSTOM_MAX 8
extern NSString * _Nonnull const kSFTeslaPresetNames[SF_TESLA_PRESET_COUNT];

@interface SFEffectSettings : NSObject

+ (SFEffectSettings *)sharedSettings;

// Realtime AudioQueue takeover switch (default NO).
@property (nonatomic, assign) BOOL applyToPlayback;
// Diagnostic switch: 0 = normal, 1 = full bypass, 2 = minimal chain (EQ +
// limiter only). Used to attribute an artifact to a specific module.
@property (nonatomic, assign) NSInteger diagnosticMode;
// Floating HUD meter (default ON).
@property (nonatomic, assign) BOOL hudEnabled;
@property (nonatomic, assign) NSInteger meterStyle; // 0..9
@property (nonatomic, assign) float hudOpacity;        // 0.2..1.0
@property (nonatomic, assign) float hudPositionX; // <0 = default position
@property (nonatomic, assign) float hudPositionY;

// Tesla section switch.
@property (nonatomic, assign) BOOL teslaEnabled;

// Per-section master switches so the two tuning modules can be compared
// independently (both default YES).  "座舱" owns the soundstage engine
// (spatial / reverb / early / virtual-bass / HRTF / compressor / dynamics),
// "高级" owns the 10-band EQ and the headroom trim.
@property (nonatomic, assign) BOOL cabinEnabled;
@property (nonatomic, assign) BOOL advancedEQEnabled;

// Tesla section.
@property (nonatomic, assign) float teslaImmersion; // 0 off ... 1 maximum
@property (nonatomic, assign) float teslaBalance;      // -1 left ... +1 right
@property (nonatomic, assign) float teslaFade;         // kept for UI, not applied
@property (nonatomic, assign) NSInteger teslaPresetIndex;
@property (nonatomic, copy) NSString *teslaPresetName;

// Tesla pre-attenuation (headroom).  "Auto" follows the gains/spatial trim;
// once the user drags the slider the manual value is used instead.
@property (nonatomic, assign) BOOL teslaPreGainManual;
@property (nonatomic, assign) float teslaPreGainValue;   // -12..0 dB (manual)
- (float)teslaAutoPreGainDb;
- (float)teslaEffectivePreGainDb;

// Spatial (Tesla presets): M/S width, cross-feed, Haas delay.
@property (nonatomic, assign) float teslaSpatialWidth;  // 0..1
@property (nonatomic, assign) float teslaCrossfeed;     // 0..0.35
@property (nonatomic, assign) float teslaHaasMs;        // 0..12 ms
@property (nonatomic, assign) BOOL teslaStereoExpandEnabled; // +35% side expansion

// Tesla preset engine modules.  Filled by a preset, then independently
// persisted so editing the EQ/spatial sliders never loses them.
@property (nonatomic, assign) float teslaReverbWet;         // 0..1
@property (nonatomic, assign) float teslaReverbDecay;       // RT60 seconds
@property (nonatomic, assign) float teslaReverbPreDelayMs;  // 0..80 ms
@property (nonatomic, assign) float teslaReverbDamping;     // 0..1 HF damping
@property (nonatomic, assign) float teslaReverbDiffusion;   // 0..1 allpass diffusion
@property (nonatomic, assign) float teslaReverbWidth;       // 0..1 wet stereo width
@property (nonatomic, assign) float teslaEarlyReflection;   // 0..1
@property (nonatomic, assign) float teslaVirtualBass;       // 0..1
@property (nonatomic, assign) float teslaHRTF;              // 0..1
@property (nonatomic, assign) float teslaCompRatio;         // 1..8
@property (nonatomic, assign) float teslaCompThresholdDb;   // -40..0 dBFS
@property (nonatomic, assign) float teslaCompAttackMs;      // 0.1..100 ms
@property (nonatomic, assign) float teslaCompReleaseMs;     // 10..1000 ms
@property (nonatomic, assign) float teslaCompMakeupDb;      // 0..18 dB
@property (nonatomic, assign) float teslaCompKneeDb;        // 0..24 dB
@property (nonatomic, assign) float teslaLimiterCeilingDb;  // -20..0 dBFS
@property (nonatomic, assign) BOOL teslaLimiterHard;

// Dynamic processing (P1).
@property (nonatomic, assign) float teslaGateThresholdDb;   // -80..-20 dBFS
@property (nonatomic, assign) float teslaGateAttackMs;      // 0.5..50 ms
@property (nonatomic, assign) float teslaGateReleaseMs;     // 20..1000 ms
@property (nonatomic, assign) float teslaDeEsserAmount;     // 0..1 (0 = off)
@property (nonatomic, assign) BOOL teslaLoudnessEnabled;
@property (nonatomic, assign) float teslaLoudnessTargetLufs; // -30..-9 LUFS
@property (nonatomic, assign) BOOL teslaMultibandEnabled;
@property (nonatomic, assign) float teslaLowThresholdDb;    // -40..0
@property (nonatomic, assign) float teslaLowRatio;          // 1..8
@property (nonatomic, assign) float teslaMidThresholdDb;    // -40..0
@property (nonatomic, assign) float teslaMidRatio;          // 1..8
@property (nonatomic, assign) float teslaHighThresholdDb;   // -40..0
@property (nonatomic, assign) float teslaHighRatio;         // 1..8

// Phase / alignment.
@property (nonatomic, assign) BOOL teslaPhaseInvertL;
@property (nonatomic, assign) BOOL teslaPhaseInvertR;
@property (nonatomic, assign) float teslaDelayLMs;          // 0..5 ms
@property (nonatomic, assign) float teslaDelayRMs;          // 0..5 ms
@property (nonatomic, assign) float teslaMidSideBalance;    // -1 mid .. +1 side

// Remembered advanced-panel preset selections (-1 = none) so the buttons stay
// highlighted after the panel is closed and reopened.
@property (nonatomic, assign) NSInteger advQuickPresetIndex;
@property (nonatomic, assign) NSInteger advEQQuickPresetIndex;

- (float)teslaGainAtIndex:(NSUInteger)index;
- (void)setTeslaGain:(float)value atIndex:(NSUInteger)index;
// Per-band EQ shape.  Q is 0.3..8, the frequency factor is a +/- 1/3 octave
// trim (0.794..1.26) and the filter type is 0 peaking, 1 low shelf (band 0
// only) or 2 high shelf (band 9 only).
- (float)teslaQAtIndex:(NSUInteger)index;
- (void)setTeslaQ:(float)q atIndex:(NSUInteger)index;
- (float)teslaFrequencyFactorAtIndex:(NSUInteger)index;
- (void)setTeslaFrequencyFactor:(float)factor atIndex:(NSUInteger)index;
- (NSInteger)teslaFilterTypeAtIndex:(NSUInteger)index;
- (void)setTeslaFilterType:(NSInteger)type atIndex:(NSUInteger)index;

// Ten one-tap "傻瓜式" bundles for the advanced panel: they set the EQ curve,
// spatial, compressor, reverb and the P1 dynamic/phase parameters at once.
+ (NSInteger)quickPresetCount;
+ (NSString *)quickPresetNameAtIndex:(NSInteger)index;
- (void)applyQuickPresetAtIndex:(NSInteger)index;

// EQ-only quick curves for the "EQ 精细" section (gains + reset shape).
+ (NSInteger)eqQuickPresetCount;
+ (NSString *)eqQuickPresetNameAtIndex:(NSInteger)index;
- (void)applyEQQuickPresetAtIndex:(NSInteger)index;
- (void)applyTeslaPresetAtIndex:(NSInteger)index;

// Built-in + user presets.
- (NSInteger)customPresetCount;
- (NSString *)customPresetNameAtIndex:(NSInteger)index;
- (NSInteger)totalPresetCount;
- (NSString *)presetNameAtIndex:(NSInteger)index;
- (BOOL)applyPresetAtIndex:(NSInteger)index;
- (NSInteger)customPresetIndexForName:(NSString *)name;
// Returns the combined preset index, or -1 (name empty / duplicate / full).
- (NSInteger)saveCustomPresetNamed:(NSString *)name overwrite:(BOOL)overwrite;
- (void)deleteCustomPresetAtCustomIndex:(NSInteger)index;

// Per-preset immersion amount (0 off ... 1 maximum).  Changing the immersion
// keeps the preset selected instead of switching it to 自定义.
- (float)immersionForPresetIndex:(NSInteger)index;
- (void)setImmersion:(float)level forPresetIndex:(NSInteger)index;

// Derived values used by every playback path (Tesla only).
- (BOOL)effectiveEQEnabled;
- (float)effectiveEQGlobalGain;
// Tesla bands mapped onto the standard 125 Hz..16 kHz EQ slots (used by the
// AVAudioUnit / AudioQueue / AVPlayer paths; 32/64 Hz have no slot there).
- (float)effectiveEQGainAtIndex:(NSUInteger)band;
- (void)getTeslaEQBands:(float * _Nonnull)gains;
- (BOOL)getEffectiveReverbValues:(float * _Nonnull)values enabled:(BOOL * _Nonnull)enabled;
- (float)effectiveBalance;

// Snapshot / restore: live preview edits are discarded on "Cancel".
- (NSDictionary *)snapshot;
- (void)restoreSnapshot:(NSDictionary *)snapshot;

// Main-thread persistence (NSUserDefaults suite per host bundle id).
- (void)save;
- (void)resetToDefaults;

// Clipboard-friendly full configuration export / import ("SFEQ1:" + base64
// JSON).  Importing replaces every stored tuning key.
- (NSString *)exportConfigurationString;
- (BOOL)importConfigurationString:(NSString *)string;

@end

NS_ASSUME_NONNULL_END
