//
//  SFEffectSettings.m
//  AudioRecorderSoundEffects
//

#import <math.h>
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

NSString *const kSFTeslaBandCaptions[5] = {
    @"低音", @"中低音", @"中音", @"中高音", @"高音"
};
NSString *const kSFTeslaPresetNames[SF_TESLA_PRESET_COUNT] = {
    @"原车默认", @"人声清晰", @"低音增强", @"DJ 电音", @"古典",
    @"电影院", @"现场", @"环绕", @"深夜",
    @"杜比全景声", @"3D 环绕", @"音乐厅", @"宽银幕"
};
NSString *const kSFTeslaImmersionNames[3] = {@"关", @"标准", @"高"};

NSString *const kSFPhoneLevelNames[4] = {@"关", @"弱", @"中", @"强"};

// Tesla 5-band -> existing 10-band groups (adjacent pairs).
//   低音   -> 125 / 250 Hz      (bands 0,1)
//   中低音 -> 500 / 1k Hz       (bands 2,3)
//   中音   -> 2k / 4k Hz        (bands 4,5)
//   中高音 -> 8k / 16k Hz       (bands 6,7)
//   高音   -> 32k / 64k Hz      (bands 8,9)
static const float kSFTeslaPresetGains[SF_TESLA_PRESET_COUNT][5] = {
    {0.0f, 0.0f, 0.0f, 0.0f, 0.0f},        // 原车默认
    {-1.0f, 1.0f, 3.0f, 2.0f, 0.0f},       // 人声清晰
    {3.0f, 1.0f, 0.0f, -1.0f, 0.0f},       // 低音增强（已压低电平）
    {3.0f, 1.0f, -1.0f, 1.0f, 1.0f},       // DJ 电音（已压低电平）
    {2.0f, 1.0f, 0.0f, 1.0f, 2.0f},        // 古典
    {3.0f, 1.0f, -1.0f, 0.5f, 1.0f},       // 电影院
    {2.0f, 1.0f, 0.0f, 1.5f, 0.5f},        // 现场
    {2.0f, 1.0f, -1.0f, 1.5f, 1.5f},       // 环绕
    {1.5f, 0.5f, 0.0f, -1.5f, -2.0f},      // 深夜
    {1.5f, 0.5f, 0.0f, 0.5f, 0.5f},        // 杜比全景声
    {2.0f, 1.0f, -1.0f, 1.0f, 1.0f},       // 3D 环绕
    {1.5f, 0.5f, 0.0f, 0.5f, 1.0f},        // 音乐厅
    {2.0f, 1.0f, -1.0f, 1.0f, 1.0f}        // 宽银幕
};
static const NSInteger kSFTeslaPresetImmersion[SF_TESLA_PRESET_COUNT] = {
    0, 1, 0, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1
};
static const float kSFTeslaPresetWidth[SF_TESLA_PRESET_COUNT] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0.65f, 1.0f, 0.5f, 0.8f
};
static const float kSFTeslaPresetCrossfeed[SF_TESLA_PRESET_COUNT] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0.15f, 0.28f, 0.12f, 0.20f
};
static const float kSFTeslaPresetHaasMs[SF_TESLA_PRESET_COUNT] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 4.0f, 8.0f, 11.0f, 3.0f
};

// iPhone headphone accommodation: per-band dB at level 3 before the master
// strength is applied. 平衡音 is a broad tonal lift, 音域 focuses 500 Hz-4 kHz,
// 明亮度 focuses 4k-16 kHz.
static const float kSFPhoneToneCurve[10] = {
    1.5f, 2.5f, 2.0f, 1.5f, 2.5f, 3.0f, 2.0f, 1.5f, 0.5f, 0.0f
};
static const float kSFPhoneVocalCurve[10] = {
    0.0f, 0.0f, 2.0f, 3.0f, 3.0f, 1.5f, 0.0f, 0.0f, 0.0f, 0.0f
};
static const float kSFPhoneBrightCurve[10] = {
    0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.5f, 3.0f, 2.5f, 1.0f, 0.0f
};

static float SFPhoneLevelFactor(NSInteger level) {
    switch (level) {
        case 1: return 0.4f;
        case 2: return 0.7f;
        case 3: return 1.0f;
        default: return 0.0f;
    }
}

NSString *const kSFEQBandCaptions[11] = {
    @"增益", @"125", @"250", @"500", @"1K", @"2K",
    @"4K", @"8K", @"16K", @"32K", @"64K"
};

@implementation SFEffectSettings {
    float _eqGains[10];
    float _reverbValues[6];
    float _delayValues[4];
    float _teslaGains[5];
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
        _processingBypass = NO;
        _eqPresetName = @"平坦";
        _eqPresetIndex = 0;
        _reverbPresetName = @"小房间";
        _reverbPresetIndex = 0;

        _teslaEnabled = NO;
        _phoneEnabled = NO;
        _maxEnabled = NO;
        memset(_teslaGains, 0, sizeof(_teslaGains));
        _teslaImmersion = 0;
        _teslaBalance = 0.0f;
        _teslaFade = 0.0f;
        _teslaPresetIndex = 0;
        _teslaPresetName = @"原车默认";
        _teslaSpatialWidth = 0.0f;
        _teslaCrossfeed = 0.0f;
        _teslaHaasMs = 0.0f;
        _phoneTone = 0;
        _phoneVocal = 0;
        _phoneBrightness = 0;
        _phoneStrength = 1.0f;
        _maxSub = 3.0f;
        _maxBass = 5.0f;
        _maxPresence = 4.0f;
        _maxAir = 3.0f;
        _maxExciter = 0.35f;
        _maxWidth = 0.4f;
        _maxThreshold = -20.0f;
        _maxRatio = 3.0f;
        _maxAttack = 10.0f;
        _maxRelease = 120.0f;
        _maxOutput = 0.0f;
        _maxCompressor = YES;
        _maxLimiter = YES;
        [self load];
    }
    return self;
}

- (NSUserDefaults *)persistentDefaults {
    NSString *bundleID = [NSBundle mainBundle].bundleIdentifier ?: @"unknown";
    NSString *suite = [@"com.trae.soundeffects.settings." stringByAppendingString:bundleID];
    return [[NSUserDefaults alloc] initWithSuiteName:suite];
}

- (void)load {
    NSUserDefaults *defaults = [self persistentDefaults];
    if ([defaults integerForKey:@"SFSchemaVersion"] == 0) {
        return;
    }
    _applyToPlayback = [defaults boolForKey:@"SFApplyToPlayback"];
    _processingBypass = [defaults boolForKey:@"SFProcessingBypass"];
    _eqEnabled = [defaults boolForKey:@"SFEQEnabled"];
    _eqGlobalGain = [defaults floatForKey:@"SFEQGlobalGain"];
    for (NSUInteger i = 0; i < 10; i++) {
        _eqGains[i] = [defaults floatForKey:[NSString stringWithFormat:@"SFEQGain%lu", (unsigned long)i]];
    }
    _eqPresetName = [defaults stringForKey:@"SFEQPresetName"] ?: @"平坦";
    _eqPresetIndex = [defaults integerForKey:@"SFEQPresetIndex"];
    _pitchEnabled = [defaults boolForKey:@"SFPitchEnabled"];
    _pitchCents = [defaults objectForKey:@"SFPitchCents"] ? [defaults floatForKey:@"SFPitchCents"] : kSFPitchDefault;
    _reverbEnabled = [defaults boolForKey:@"SFReverbEnabled"];
    for (NSUInteger i = 0; i < 6; i++) {
        _reverbValues[i] = [defaults floatForKey:[NSString stringWithFormat:@"SFReverbValue%lu", (unsigned long)i]];
    }
    _reverbPresetName = [defaults stringForKey:@"SFReverbPresetName"] ?: @"小房间";
    _reverbPresetIndex = [defaults integerForKey:@"SFReverbPresetIndex"];
    _delayEnabled = [defaults boolForKey:@"SFDelayEnabled"];
    for (NSUInteger i = 0; i < 4; i++) {
        _delayValues[i] = [defaults floatForKey:[NSString stringWithFormat:@"SFDelayValue%lu", (unsigned long)i]];
    }

    _teslaEnabled = [defaults boolForKey:@"SFTeslaEnabled"];
    _phoneEnabled = [defaults boolForKey:@"SFPhoneEnabled"];
    _maxEnabled = [defaults boolForKey:@"SFMaxEnabled"];
    _teslaGains[0] = [defaults floatForKey:@"SFTeslaBass"];
    _teslaGains[1] = [defaults floatForKey:@"SFTeslaMidBass"];
    _teslaGains[2] = [defaults floatForKey:@"SFTeslaMid"];
    _teslaGains[3] = [defaults floatForKey:@"SFTeslaMidHigh"];
    _teslaGains[4] = [defaults floatForKey:@"SFTeslaTreble"];
    _teslaImmersion = [defaults integerForKey:@"SFTeslaImmersion"];
    _teslaBalance = [defaults floatForKey:@"SFTeslaBalance"];
    _teslaFade = [defaults floatForKey:@"SFTeslaFade"];
    _teslaPresetIndex = [defaults integerForKey:@"SFTeslaPresetIndex"];
    _teslaPresetName = [defaults stringForKey:@"SFTeslaPresetName"] ?: @"原车默认";
    _teslaSpatialWidth = [defaults floatForKey:@"SFTeslaSpatialWidth"];
    _teslaCrossfeed = [defaults floatForKey:@"SFTeslaCrossfeed"];
    _teslaHaasMs = [defaults floatForKey:@"SFTeslaHaasMs"];
    // Migrate the two presets whose old gains were hot enough to clip.
    if (_teslaPresetIndex >= 0 && _teslaPresetIndex < SF_TESLA_PRESET_COUNT) {
        static const float oldBass[5] = {6.0f, 4.0f, 0.0f, -1.0f, 0.0f};
        static const float oldDJ[5] = {7.0f, 3.0f, -1.0f, 2.0f, 4.0f};
        BOOL matchBass = YES;
        BOOL matchDJ = YES;
        for (NSUInteger i = 0; i < 5; i++) {
            if (fabsf(_teslaGains[i] - oldBass[i]) > 0.001f) matchBass = NO;
            if (fabsf(_teslaGains[i] - oldDJ[i]) > 0.001f) matchDJ = NO;
        }
        if (matchBass || matchDJ) {
            for (NSUInteger i = 0; i < 5; i++) {
                _teslaGains[i] = kSFTeslaPresetGains[_teslaPresetIndex][i];
            }
        }
    }
    _phoneTone = [defaults integerForKey:@"SFPhoneTone"];
    _phoneVocal = [defaults integerForKey:@"SFPhoneVocal"];
    _phoneBrightness = [defaults integerForKey:@"SFPhoneBrightness"];
    _phoneStrength = [defaults objectForKey:@"SFPhoneStrength"]
                         ? [defaults floatForKey:@"SFPhoneStrength"] : 1.0f;
    _maxSub = [defaults objectForKey:@"SFMaxSub"]
                  ? [defaults floatForKey:@"SFMaxSub"] : 3.0f;
    _maxBass = [defaults objectForKey:@"SFMaxBass"]
                   ? [defaults floatForKey:@"SFMaxBass"]
                   : ([defaults objectForKey:@"SFMaxLow"]
                          ? [defaults floatForKey:@"SFMaxLow"] : 5.0f);
    _maxPresence = [defaults objectForKey:@"SFMaxPresence"]
                       ? [defaults floatForKey:@"SFMaxPresence"] : 4.0f;
    _maxAir = [defaults objectForKey:@"SFMaxAir"]
                  ? [defaults floatForKey:@"SFMaxAir"] : 3.0f;
    _maxExciter = [defaults objectForKey:@"SFMaxExciter"]
                      ? [defaults floatForKey:@"SFMaxExciter"] : 0.35f;
    _maxWidth = [defaults objectForKey:@"SFMaxWidth"]
                    ? [defaults floatForKey:@"SFMaxWidth"] : 0.4f;
    _maxThreshold = [defaults objectForKey:@"SFMaxThreshold"]
                        ? [defaults floatForKey:@"SFMaxThreshold"] : -20.0f;
    _maxRatio = [defaults objectForKey:@"SFMaxRatio"]
                    ? [defaults floatForKey:@"SFMaxRatio"] : 3.0f;
    _maxAttack = [defaults objectForKey:@"SFMaxAttack"]
                     ? [defaults floatForKey:@"SFMaxAttack"] : 10.0f;
    _maxRelease = [defaults objectForKey:@"SFMaxRelease"]
                      ? [defaults floatForKey:@"SFMaxRelease"] : 120.0f;
    _maxOutput = [defaults objectForKey:@"SFMaxOutput"]
                     ? [defaults floatForKey:@"SFMaxOutput"] : 0.0f;
    _maxCompressor = [defaults objectForKey:@"SFMaxCompressor"]
                         ? [defaults boolForKey:@"SFMaxCompressor"] : YES;
    _maxLimiter = [defaults objectForKey:@"SFMaxLimiter"]
                      ? [defaults boolForKey:@"SFMaxLimiter"] : YES;
}

- (void)save {
    NSUserDefaults *defaults = [self persistentDefaults];
    [defaults setInteger:1 forKey:@"SFSchemaVersion"];
    [defaults setBool:_applyToPlayback forKey:@"SFApplyToPlayback"];
    [defaults setBool:_processingBypass forKey:@"SFProcessingBypass"];
    [defaults setBool:_eqEnabled forKey:@"SFEQEnabled"];
    [defaults setFloat:_eqGlobalGain forKey:@"SFEQGlobalGain"];
    for (NSUInteger i = 0; i < 10; i++) {
        [defaults setFloat:_eqGains[i]
                    forKey:[NSString stringWithFormat:@"SFEQGain%lu", (unsigned long)i]];
    }
    [defaults setObject:_eqPresetName ?: @"平坦" forKey:@"SFEQPresetName"];
    [defaults setInteger:_eqPresetIndex forKey:@"SFEQPresetIndex"];
    [defaults setBool:_pitchEnabled forKey:@"SFPitchEnabled"];
    [defaults setFloat:_pitchCents forKey:@"SFPitchCents"];
    [defaults setBool:_reverbEnabled forKey:@"SFReverbEnabled"];
    for (NSUInteger i = 0; i < 6; i++) {
        [defaults setFloat:_reverbValues[i]
                    forKey:[NSString stringWithFormat:@"SFReverbValue%lu", (unsigned long)i]];
    }
    [defaults setObject:_reverbPresetName ?: @"小房间" forKey:@"SFReverbPresetName"];
    [defaults setInteger:_reverbPresetIndex forKey:@"SFReverbPresetIndex"];
    [defaults setBool:_delayEnabled forKey:@"SFDelayEnabled"];
    for (NSUInteger i = 0; i < 4; i++) {
        [defaults setFloat:_delayValues[i]
                    forKey:[NSString stringWithFormat:@"SFDelayValue%lu", (unsigned long)i]];
    }

    [defaults setBool:_teslaEnabled forKey:@"SFTeslaEnabled"];
    [defaults setBool:_phoneEnabled forKey:@"SFPhoneEnabled"];
    [defaults setBool:_maxEnabled forKey:@"SFMaxEnabled"];
    [defaults setFloat:_teslaGains[0] forKey:@"SFTeslaBass"];
    [defaults setFloat:_teslaGains[1] forKey:@"SFTeslaMidBass"];
    [defaults setFloat:_teslaGains[2] forKey:@"SFTeslaMid"];
    [defaults setFloat:_teslaGains[3] forKey:@"SFTeslaMidHigh"];
    [defaults setFloat:_teslaGains[4] forKey:@"SFTeslaTreble"];
    [defaults setInteger:_teslaImmersion forKey:@"SFTeslaImmersion"];
    [defaults setFloat:_teslaBalance forKey:@"SFTeslaBalance"];
    [defaults setFloat:_teslaFade forKey:@"SFTeslaFade"];
    [defaults setInteger:_teslaPresetIndex forKey:@"SFTeslaPresetIndex"];
    [defaults setObject:_teslaPresetName ?: @"原车默认" forKey:@"SFTeslaPresetName"];
    [defaults setFloat:_teslaSpatialWidth forKey:@"SFTeslaSpatialWidth"];
    [defaults setFloat:_teslaCrossfeed forKey:@"SFTeslaCrossfeed"];
    [defaults setFloat:_teslaHaasMs forKey:@"SFTeslaHaasMs"];
    [defaults setInteger:_phoneTone forKey:@"SFPhoneTone"];
    [defaults setInteger:_phoneVocal forKey:@"SFPhoneVocal"];
    [defaults setInteger:_phoneBrightness forKey:@"SFPhoneBrightness"];
    [defaults setFloat:_phoneStrength forKey:@"SFPhoneStrength"];
    [defaults setFloat:_maxSub forKey:@"SFMaxSub"];
    [defaults setFloat:_maxBass forKey:@"SFMaxBass"];
    [defaults setFloat:_maxPresence forKey:@"SFMaxPresence"];
    [defaults setFloat:_maxAir forKey:@"SFMaxAir"];
    [defaults setFloat:_maxExciter forKey:@"SFMaxExciter"];
    [defaults setFloat:_maxWidth forKey:@"SFMaxWidth"];
    [defaults setFloat:_maxThreshold forKey:@"SFMaxThreshold"];
    [defaults setFloat:_maxRatio forKey:@"SFMaxRatio"];
    [defaults setFloat:_maxAttack forKey:@"SFMaxAttack"];
    [defaults setFloat:_maxRelease forKey:@"SFMaxRelease"];
    [defaults setFloat:_maxOutput forKey:@"SFMaxOutput"];
    [defaults setBool:_maxCompressor forKey:@"SFMaxCompressor"];
    [defaults setBool:_maxLimiter forKey:@"SFMaxLimiter"];
    [defaults synchronize];
}

- (void)resetToDefaults {
    _applyToPlayback = NO;
    _processingBypass = NO;
    _eqEnabled = NO;
    _eqGlobalGain = 0.0f;
    memset(_eqGains, 0, sizeof(_eqGains));
    _eqPresetName = @"平坦";
    _eqPresetIndex = 0;
    _pitchEnabled = NO;
    _pitchCents = kSFPitchDefault;
    _reverbEnabled = NO;
    memcpy(_reverbValues, kSFReverbDefaults, sizeof(_reverbValues));
    _reverbPresetName = @"小房间";
    _reverbPresetIndex = 0;
    _delayEnabled = NO;
    memcpy(_delayValues, kSFDelayDefaults, sizeof(_delayValues));
    _teslaEnabled = NO;
    _phoneEnabled = NO;
    _maxEnabled = NO;
    memset(_teslaGains, 0, sizeof(_teslaGains));
    _teslaImmersion = 0;
    _teslaBalance = 0.0f;
    _teslaFade = 0.0f;
    _teslaPresetIndex = 0;
    _teslaPresetName = @"原车默认";
    _teslaSpatialWidth = 0.0f;
    _teslaCrossfeed = 0.0f;
    _teslaHaasMs = 0.0f;
    _phoneTone = 0;
    _phoneVocal = 0;
    _phoneBrightness = 0;
    _phoneStrength = 1.0f;
    _maxSub = 3.0f;
    _maxBass = 5.0f;
    _maxPresence = 4.0f;
    _maxAir = 3.0f;
    _maxExciter = 0.35f;
    _maxWidth = 0.4f;
    _maxThreshold = -20.0f;
    _maxRatio = 3.0f;
    _maxAttack = 10.0f;
    _maxRelease = 120.0f;
    _maxOutput = 0.0f;
    _maxCompressor = YES;
    _maxLimiter = YES;
    [self save];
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
        @"delayValues": [NSData dataWithBytes:_delayValues length:sizeof(_delayValues)],
        @"teslaEnabled": @(_teslaEnabled),
        @"phoneEnabled": @(_phoneEnabled),
        @"maxEnabled": @(_maxEnabled),
        @"teslaGains": [NSData dataWithBytes:_teslaGains length:sizeof(_teslaGains)],
        @"teslaImmersion": @(_teslaImmersion),
        @"teslaBalance": @(_teslaBalance),
        @"teslaFade": @(_teslaFade),
        @"teslaPresetIndex": @(_teslaPresetIndex),
        @"teslaPresetName": _teslaPresetName ?: @"原车默认",
        @"teslaSpatialWidth": @(_teslaSpatialWidth),
        @"teslaCrossfeed": @(_teslaCrossfeed),
        @"teslaHaasMs": @(_teslaHaasMs),
        @"phoneTone": @(_phoneTone),
        @"phoneVocal": @(_phoneVocal),
        @"phoneBrightness": @(_phoneBrightness),
        @"phoneStrength": @(_phoneStrength),
        @"maxSub": @(_maxSub),
        @"maxBass": @(_maxBass),
        @"maxPresence": @(_maxPresence),
        @"maxAir": @(_maxAir),
        @"maxExciter": @(_maxExciter),
        @"maxWidth": @(_maxWidth),
        @"maxThreshold": @(_maxThreshold),
        @"maxRatio": @(_maxRatio),
        @"maxAttack": @(_maxAttack),
        @"maxRelease": @(_maxRelease),
        @"maxOutput": @(_maxOutput),
        @"maxCompressor": @(_maxCompressor),
        @"maxLimiter": @(_maxLimiter)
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

    if (snapshot[@"teslaEnabled"]) {
        _teslaEnabled = [snapshot[@"teslaEnabled"] boolValue];
        _phoneEnabled = [snapshot[@"phoneEnabled"] boolValue];
        _maxEnabled = [snapshot[@"maxEnabled"] boolValue];
        [(NSData *)snapshot[@"teslaGains"] getBytes:_teslaGains length:sizeof(_teslaGains)];
        _teslaImmersion = [snapshot[@"teslaImmersion"] integerValue];
        _teslaBalance = [snapshot[@"teslaBalance"] floatValue];
        _teslaFade = [snapshot[@"teslaFade"] floatValue];
        _teslaPresetIndex = [snapshot[@"teslaPresetIndex"] integerValue];
        _teslaPresetName = snapshot[@"teslaPresetName"] ?: @"原车默认";
        _teslaSpatialWidth = [snapshot[@"teslaSpatialWidth"] floatValue];
        _teslaCrossfeed = [snapshot[@"teslaCrossfeed"] floatValue];
        _teslaHaasMs = [snapshot[@"teslaHaasMs"] floatValue];
        _phoneTone = [snapshot[@"phoneTone"] integerValue];
        _phoneVocal = [snapshot[@"phoneVocal"] integerValue];
        _phoneBrightness = [snapshot[@"phoneBrightness"] integerValue];
        _phoneStrength = [snapshot[@"phoneStrength"] floatValue];
        _maxSub = [snapshot[@"maxSub"] floatValue];
        _maxBass = [snapshot[@"maxBass"] floatValue];
        _maxPresence = [snapshot[@"maxPresence"] floatValue];
        _maxAir = [snapshot[@"maxAir"] floatValue];
        _maxExciter = [snapshot[@"maxExciter"] floatValue];
        _maxWidth = [snapshot[@"maxWidth"] floatValue];
        _maxThreshold = [snapshot[@"maxThreshold"] floatValue];
        _maxRatio = [snapshot[@"maxRatio"] floatValue];
        _maxAttack = [snapshot[@"maxAttack"] floatValue];
        _maxRelease = [snapshot[@"maxRelease"] floatValue];
        _maxOutput = [snapshot[@"maxOutput"] floatValue];
        _maxCompressor = [snapshot[@"maxCompressor"] boolValue];
        _maxLimiter = [snapshot[@"maxLimiter"] boolValue];
    }
}

#pragma mark - Tesla / iPhone sections

- (float)teslaGainAtIndex:(NSUInteger)index {
    return index < 5 ? _teslaGains[index] : 0.0f;
}

- (void)setTeslaGain:(float)value atIndex:(NSUInteger)index {
    if (index < 5) {
        _teslaGains[index] = value;
    }
}

- (void)applyTeslaPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= SF_TESLA_PRESET_COUNT) {
        return;
    }
    for (NSUInteger i = 0; i < 5; i++) {
        _teslaGains[i] = kSFTeslaPresetGains[index][i];
    }
    _teslaImmersion = kSFTeslaPresetImmersion[index];
    _teslaSpatialWidth = kSFTeslaPresetWidth[index];
    _teslaCrossfeed = kSFTeslaPresetCrossfeed[index];
    _teslaHaasMs = kSFTeslaPresetHaasMs[index];
    _teslaPresetIndex = index;
    _teslaPresetName = kSFTeslaPresetNames[index];
    _teslaEnabled = YES;
}

- (float)phoneGainForBand:(NSUInteger)band {
    if (band >= 10) {
        return 0.0f;
    }
    float strength = MIN(1.0f, MAX(0.0f, _phoneStrength));
    if (strength <= 0.001f) {
        return 0.0f;
    }
    float tone = SFPhoneLevelFactor(_phoneTone);
    float vocal = SFPhoneLevelFactor(_phoneVocal);
    float bright = SFPhoneLevelFactor(_phoneBrightness);
    float gain = kSFPhoneToneCurve[band] * tone +
                 kSFPhoneVocalCurve[band] * vocal +
                 kSFPhoneBrightCurve[band] * bright;
    gain *= strength;
    return MIN(12.0f, MAX(-12.0f, gain));
}

- (BOOL)effectiveEQEnabled {
    if (_eqEnabled) {
        return YES;
    }
    if (_teslaEnabled) {
        for (NSUInteger i = 0; i < 5; i++) {
            if (fabsf(_teslaGains[i]) > 0.01f) {
                return YES;
            }
        }
    }
    if (_phoneEnabled && _phoneStrength > 0.001f &&
        (_phoneTone > 0 || _phoneVocal > 0 || _phoneBrightness > 0)) {
        return YES;
    }
    return NO;
}

- (float)effectiveEQGlobalGain {
    float gain = _eqEnabled ? _eqGlobalGain : 0.0f;
    // Tesla presets boost bass/presence heavily; give back proportional
    // headroom here so loud tracks do not hit the limiter and clip.
    if (_teslaEnabled) {
        float positive = 0.0f;
        for (NSUInteger i = 0; i < 5; i++) {
            if (_teslaGains[i] > 0.0f) {
                positive += _teslaGains[i];
            }
        }
        if (positive > 0.0f) {
            gain -= MIN(5.0f, positive * 0.35f);
        }
        // Spatial widening/cross-feed/Haas also raise peak energy; make room.
        float spatialTrim = _teslaSpatialWidth * 4.0f +
                            _teslaCrossfeed * 6.0f +
                            _teslaHaasMs * 0.10f;
        if (spatialTrim > 0.0f) {
            gain -= MIN(8.0f, spatialTrim);
        }
    }
    return gain;
}

- (float)effectiveEQGainAtIndex:(NSUInteger)band {
    float gain = 0.0f;
    if (_eqEnabled) {
        gain += [self eqGainAtIndex:band];
    }
    if (_teslaEnabled) {
        gain += [self teslaGainAtIndex:band / 2];
    }
    if (_phoneEnabled) {
        gain += [self phoneGainForBand:band];
    }
    // Sum the sections, then keep the result inside the 10-band unit's range.
    // The 最强音效 shelves/compressor run as a separate DSP stage.
    return MIN(24.0f, MAX(-24.0f, gain));
}

- (BOOL)getEffectiveReverbValues:(float *)values enabled:(BOOL *)enabled {
    float best[6] = {0};
    float bestWet = 0.0f;
    BOOL has = NO;

    if (_reverbEnabled) {
        for (NSUInteger i = 0; i < 6; i++) {
            best[i] = [self reverbValueAtIndex:i];
        }
        bestWet = best[0];
        has = YES;
    }

    if (_teslaEnabled && _teslaImmersion > 0) {
        NSInteger level = MAX(0, MIN(2, _teslaImmersion));
        float wet = level == 1 ? 35.0f : 60.0f;
        if (!has || wet > bestWet) {
            best[0] = wet;
            best[1] = 0.0f;
            best[2] = 0.008f;
            best[3] = 0.05f;
            best[4] = level == 1 ? 1.2f : 2.8f;
            best[5] = level == 1 ? 0.6f : 1.4f;
            bestWet = wet;
            has = YES;
        }
    }

    if (_phoneEnabled && _phoneTone > 0 && _phoneStrength > 0.001f) {
        NSInteger level = MAX(0, MIN(3, _phoneTone));
        static const float wetLevels[3] = {8.0f, 14.0f, 20.0f};
        float strength = MIN(1.0f, MAX(0.0f, _phoneStrength));
        float wet = wetLevels[level - 1] * strength;
        if (!has || wet > bestWet) {
            best[0] = wet;
            best[1] = 0.0f;
            best[2] = 0.008f;
            best[3] = 0.03f;
            best[4] = 0.8f + 0.3f * (float)level;
            best[5] = 0.4f + 0.15f * (float)level;
            bestWet = wet;
            has = YES;
        }
    }

    memcpy(values, best, sizeof(best));
    *enabled = has;
    return has;
}

- (BOOL)getEffectiveDelayValues:(float *)values enabled:(BOOL *)enabled {
    float best[4] = {0};
    float bestWet = 0.0f;
    BOOL has = NO;

    if (_delayEnabled) {
        for (NSUInteger i = 0; i < 4; i++) {
            best[i] = [self delayValueAtIndex:i];
        }
        bestWet = best[0];
        has = YES;
    }

    if (_phoneEnabled && _phoneVocal > 0 && _phoneStrength > 0.001f) {
        NSInteger level = MAX(0, MIN(3, _phoneVocal));
        static const float wetLevels[3] = {6.0f, 10.0f, 14.0f};
        static const float times[3] = {0.012f, 0.014f, 0.016f};
        static const float feedbacks[3] = {12.0f, 18.0f, 24.0f};
        float strength = MIN(1.0f, MAX(0.0f, _phoneStrength));
        float wet = wetLevels[level - 1] * strength;
        if (!has || wet > bestWet) {
            best[0] = wet;
            best[1] = times[level - 1];
            best[2] = feedbacks[level - 1];
            best[3] = 6000.0f;
            bestWet = wet;
            has = YES;
        }
    }

    memcpy(values, best, sizeof(best));
    *enabled = has;
    return has;
}

- (float)effectiveBalance {
    return _teslaEnabled ? MIN(1.0f, MAX(-1.0f, _teslaBalance)) : 0.0f;
}

- (NSInteger)enabledSectionCount {
    return (_teslaEnabled ? 1 : 0) + (_phoneEnabled ? 1 : 0) + (_maxEnabled ? 1 : 0);
}

- (void)disableAllSections {
    _teslaEnabled = NO;
    _phoneEnabled = NO;
    _maxEnabled = NO;
}

- (NSString *)currentPresetDisplayName {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (_teslaEnabled) {
        [parts addObject:[@"特斯拉·" stringByAppendingString:_teslaPresetName ?: @"自定义"]];
    }
    if (_phoneEnabled) {
        [parts addObject:@"iPhone 耳机调节"];
    }
    if (_maxEnabled) {
        [parts addObject:@"最强音效"];
    }
    if (parts.count == 0) {
        return _eqPresetName ?: @"平坦";
    }
    return [parts componentsJoinedByString:@" + "];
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
