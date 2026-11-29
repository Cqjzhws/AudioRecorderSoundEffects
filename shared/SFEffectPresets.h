//
//  SFEffectPresets.h
//  AudioRecorderSoundEffects
//
//  EQ preset table extracted from EQView's acoustic/electronic/latin/piano/pop/
//  rock/bass/treble/flat methods in AudioRecorder 6.0.3.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFEffectPresets : NSObject

+ (NSArray<NSString *> *)eqPresetNames;      // lower-case, as stored in the binary
+ (NSArray<NSString *> *)eqPresetTitles;
+ (NSString *)chineseNameForReverbPreset:(NSString *)englishName;     // capitalized, as displayed in the picker
+ (const float *)eqGainsForPresetAtIndex:(NSUInteger)index; // 10 floats
+ (NSUInteger)indexForPresetName:(NSString *)name;

// The original computes the global gain slider after loading a preset:
//     newGlobalGain = (sum of the 11 slider values) / -10.0 * 2.0
+ (float)globalGainAfterPresetWithBandGains:(const float *)gains
                            currentGlobalGain:(float)currentGlobalGain;

@end

NS_ASSUME_NONNULL_END
