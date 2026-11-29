//
//  SFEffectPresets.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPresets.h"

// Values are exactly the setValue: constants found in the nine preset methods.
static const float kFlat[10]       = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
static const float kAcoustic[10]   = {9.6f, 8.4f, 7.2f, 0.0f, 3.6f, 2.4f, 6.0f, 7.2f, 4.8f, 2.4f};
static const float kElectronic[10] = {9.6f, 8.4f, 1.2f, 0.0f, -2.4f, 3.6f, 1.2f, 2.4f, 8.4f, 9.6f};
static const float kLatin[10]      = {9.6f, 7.2f, 0.0f, 0.0f, -2.4f, -2.4f, -2.4f, 0.0f, 7.2f, 9.6f};
static const float kPiano[10]      = {7.2f, 6.0f, 0.0f, 7.2f, 8.4f, 3.6f, 8.4f, 9.6f, 6.0f, 7.2f};
static const float kPop[10]        = {-3.6f, -2.4f, 0.0f, 3.6f, -7.2f, -7.2f, -2.4f, 0.0f, -2.4f, -3.6f};
static const float kRock[10]       = {7.2f, 4.8f, 3.6f, 2.4f, -1.2f, -1.2f, 2.4f, 3.6f, 4.8f, 7.2f};
static const float kBass[10]       = {14.4f, 9.6f, 7.2f, 4.8f, 2.4f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
static const float kTreble[10]     = {0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 2.4f, 4.8f, 7.2f, 9.6f, 14.4f};

@implementation SFEffectPresets

+ (NSArray<NSString *> *)eqPresetNames {
    // Same order as the original picker data source.
    return @[@"flat", @"acoustic", @"electronic", @"latin", @"piano",
             @"pop", @"rock", @"bass", @"treble"];
}

+ (NSArray<NSString *> *)eqPresetTitles {
    NSMutableArray *titles = [NSMutableArray array];
    for (NSString *name in [self eqPresetNames]) {
        [titles addObject:[name capitalizedString]];
    }
    return titles;
}

+ (const float *)eqGainsForPresetAtIndex:(NSUInteger)index {
    switch (index) {
        case 1: return kAcoustic;
        case 2: return kElectronic;
        case 3: return kLatin;
        case 4: return kPiano;
        case 5: return kPop;
        case 6: return kRock;
        case 7: return kBass;
        case 8: return kTreble;
        case 0:
        default: return kFlat;
    }
}

+ (NSUInteger)indexForPresetName:(NSString *)name {
    NSUInteger idx = [[self eqPresetNames] indexOfObject:name.lowercaseString];
    return idx == NSNotFound ? 0 : idx;
}

+ (float)globalGainAfterPresetWithBandGains:(const float *)gains
                            currentGlobalGain:(float)currentGlobalGain {
    // EQView enumerates every FreqSlider subview (the 10 band sliders *and*
    // the global gain slider) and sums their current values, then:
    //     global = sum / -10.0 * 2.0
    double sum = currentGlobalGain;
    for (NSUInteger i = 0; i < 10; i++) {
        sum += gains[i];
    }
    return (float)(sum / -10.0 * 2.0);
}

@end
