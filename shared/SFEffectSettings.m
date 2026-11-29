//
//  SFEffectSettings.m
//  AudioRecorderSoundEffects
//

#import <string.h>
#import "SFEffectSettings.h"

const float kSFEQBandFrequencies[10] = {
    125.0f, 250.0f, 500.0f, 1000.0f, 2000.0f,
    4000.0f, 8000.0f, 16000.0f, 32000.0f, 64000.0f
};

const float kSFEQGainMin = -24.0f;
const float kSFEQGainMax = 24.0f;

const float kSFPitchMin = -2400.0f;
const float kSFPitchMax = 2400.0f;
const float kSFPitchDefault = 1.0f;

const float kSFReverbMins[6]     = {0.0f, -20.0f, 0.0001f, 0.0001f, 0.001f, 0.001f};
const float kSFReverbMaxs[6]     = {100.0f, 20.0f, 1.0f, 1.0f, 20.0f, 20.0f};
const float kSFReverbDefaults[6] = {70.0f, 0.0f, 0.008f, 0.05f, 1.0f, 0.5f};
NSString *const kSFReverbCaptions[6] = {
    @"Wet/Dry", @"Gain", @"MinDelay", @"MaxDelay", @"Decay0Hz", @"DecayNyq"
};

const float kSFDelayDefaults[4] = {50.0f, 0.15f, 50.0f, 15000.0f};
NSString *const kSFDelayCaptions[4] = {
    @"Wet/Dry", @"Delay", @"Feedback", @"LowCut"
};

NSString *const kSFEQBandCaptions[11] = {
    @"增益", @"125", @"250", @"500", @"1K", @"2K",
    @"4K", @"8K", @"16K", @"32K", @"64K"
};

@implementation SFEffectSettings {
    float _eqGains[10];
    float _reverbValues[6];
    float _delayValues[4];
}

+ (SFEffectSettings *)sharedSettings {
    static SFEffectSettings *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[SFEffectSettings alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        memset(_eqGains, 0, sizeof(_eqGains));
        _eqGlobalGain = 0.0f;
        _pitchCents = kSFPitchDefault;
        memcpy(_reverbValues, kSFReverbDefaults, sizeof(_reverbValues));
        memcpy(_delayValues, kSFDelayDefaults, sizeof(_delayValues));
        _eqEnabled = NO;
        _pitchEnabled = NO;
        _reverbEnabled = NO;
        _delayEnabled = NO;
        _applyToPlayback = NO;
        _eqPresetName = @"Flat";
    }
    return self;
}

- (float)eqGainAtIndex:(NSUInteger)index {
    if (index >= 10) {
        return 0.0f;
    }
    return _eqGains[index];
}

- (void)setEqGain:(float)value atIndex:(NSUInteger)index {
    if (index < 10) {
        _eqGains[index] = value;
    }
}

- (float)reverbValueAtIndex:(NSUInteger)index {
    if (index >= 6) {
        return 0.0f;
    }
    return _reverbValues[index];
}

- (void)setReverbValue:(float)value atIndex:(NSUInteger)index {
    if (index < 6) {
        _reverbValues[index] = value;
    }
}

- (float)delayValueAtIndex:(NSUInteger)index {
    if (index >= 4) {
        return 0.0f;
    }
    return _delayValues[index];
}

- (void)setDelayValue:(float)value atIndex:(NSUInteger)index {
    if (index < 4) {
        _delayValues[index] = value;
    }
}

- (NSDictionary *)snapshot {
    return @{
        @"eqEnabled": @(_eqEnabled),
        @"eqGains": [NSData dataWithBytes:_eqGains length:sizeof(_eqGains)],
        @"eqGlobalGain": @(_eqGlobalGain),
        @"pitchEnabled": @(_pitchEnabled),
        @"pitchCents": @(_pitchCents),
        @"reverbEnabled": @(_reverbEnabled),
        @"reverbValues": [NSData dataWithBytes:_reverbValues length:sizeof(_reverbValues)],
        @"delayEnabled": @(_delayEnabled),
        @"delayValues": [NSData dataWithBytes:_delayValues length:sizeof(_delayValues)]
    };
}

- (void)restoreSnapshot:(NSDictionary *)snapshot {
    if (!snapshot) {
        return;
    }
    _eqEnabled = [snapshot[@"eqEnabled"] boolValue];
    [(NSData *)snapshot[@"eqGains"] getBytes:_eqGains length:sizeof(_eqGains)];
    _eqGlobalGain = [snapshot[@"eqGlobalGain"] floatValue];

    _pitchEnabled = [snapshot[@"pitchEnabled"] boolValue];
    _pitchCents = [snapshot[@"pitchCents"] floatValue];

    _reverbEnabled = [snapshot[@"reverbEnabled"] boolValue];
    [(NSData *)snapshot[@"reverbValues"] getBytes:_reverbValues length:sizeof(_reverbValues)];

    _delayEnabled = [snapshot[@"delayEnabled"] boolValue];
    [(NSData *)snapshot[@"delayValues"] getBytes:_delayValues length:sizeof(_delayValues)];
}

- (BOOL)isEnabledForType:(SFEffectType)type {
    switch (type) {
        case SFEffectTypeEQ: return _eqEnabled;
        case SFEffectTypePitch: return _pitchEnabled;
        case SFEffectTypeReverb: return _reverbEnabled;
        case SFEffectTypeDelay: return _delayEnabled;
    }
    return NO;
}

- (void)setEnabled:(BOOL)enabled forType:(SFEffectType)type {
    switch (type) {
        case SFEffectTypeEQ: _eqEnabled = enabled; break;
        case SFEffectTypePitch: _pitchEnabled = enabled; break;
        case SFEffectTypeReverb: _reverbEnabled = enabled; break;
        case SFEffectTypeDelay: _delayEnabled = enabled; break;
    }
}

@end
