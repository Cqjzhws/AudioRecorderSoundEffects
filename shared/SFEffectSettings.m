//
//  SFEffectSettings.m
//  AudioRecorderSoundEffects
//

#import <math.h>
#import <string.h>
#import "SFEffectSettings.h"
#import "SFLicense.h"

const float kSFEQBandFrequencies[10] = {
    125.0f, 250.0f, 500.0f, 1000.0f, 2000.0f,
    4000.0f, 8000.0f, 16000.0f, 32000.0f, 64000.0f
};

NSString *const kSFTeslaBandCaptions[10] = {
    @"32", @"64", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"
};
NSString *const kSFTeslaPresetNames[SF_TESLA_PRESET_COUNT] = {
    @"近场影院", @"座舱模式", @"大厅影院", @"AI调音",
    @"维也纳音乐厅", @"现场扩声",
    // v4.31 的 13 个旧预设，参数保持原值，仅更新为描述性名称。
    @"参考平坦", @"人声临场", @"低音增强", @"俱乐部",
    @"电影院", @"现场", @"环绕", @"夜间均衡",
    @"全景声渲染", @"三维空间化", @"音乐厅", @"宽银幕",
    @"德系豪华音场"
};

// Tesla preset engine.  Each preset carries the EQ curve plus the parameters
// of the Tesla modules that are still used (spatial, early reflections,
// reverb, virtual bass, HRTF/height, compressor and limiter ceiling).
// width is the 0..1 M/S value: side gain = 1 + width * 1.4.
typedef struct {
    float gains[SF_TESLA_BAND_COUNT];
    float width;
    float crossfeed;
    float haasMs;
    float reverbWet;      // 0..1
    float reverbDecay;    // RT60 seconds
    float early;          // 0..1
    float virtualBass;    // 0..1
    float hrtf;           // 0..1
    float compRatio;      // 1..8
    float limiterCeilingDb;
    int limiterHard;      // instant attack
} SFTeslaPresetSpec;

// Columns: 32/64/125/250/500/1k/2k/4k/8k/16k Hz.
static const SFTeslaPresetSpec kSFTeslaPresets[SF_TESLA_PRESET_COUNT] = {
    // 1 近场影院.
    {{0, 2, 1, 0, 0, 0, 1.5f, 3, 1, 0}, 0.2857f, 0.10f, 2, 0.08f, 1.0f, 0.35f,
     0, 0, 1.5f, -0.5f, 0},
    // 2 座舱模式.
    {{1.5f, 2.5f, -1.5f, -3, 0, 0, 0, 0, -1, 0}, 0.0714f, 0.04f, 0, 0.03f, 0.8f, 0.10f,
     0, 0, 1.5f, -0.5f, 0},
    // 3 大厅影院.
    {{4, 2, 0, 0, 0, 0, 0, 1, 0, 0}, 0.15f, 0.08f, 2, 0.05f, 0.7f, 0.30f,
     0.45f, 0, 2.0f, -1.0f, 1},
    // 4 AI调音: gentle smile + presence + air, light glue compression and a
    // small room.  Tuned as the "best all-round" starting point.
    {{1.5f, 2.0f, 1.0f, 0, -0.5f, 0, 1.5f, 2.5f, 1.5f, 0.5f}, 0.20f, 0.06f, 1.5f,
     0.12f, 1.4f, 0.30f, 0.10f, 0.20f, 1.6f, -0.5f, 0},
    // 5 维也纳音乐厅.
    {{0, 0, 0, 0, 0, 0, 0.5f, 1, 1, 0.5f}, 0.12f, 0.05f, 0, 0.28f, 2.2f, 0.50f,
     0, 0, 1.0f, -0.5f, 0},
    // 6 现场扩声.
    {{0, 1, 1, 0.5f, 0, 0, 0, 1, 1, 0}, 0.3571f, 0.08f, 6, 0.22f, 1.8f, 0.90f,
     0, 0, 1.5f, -0.5f, 0},

    // ---- v4.31 legacy presets ----
    // 原车默认.
    {{0, 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0, 0, 0, 0, 1.2f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 人声清晰.
    {{0, 0, -1, -1, 1, 1, 3, 3, 2, 2}, 0, 0, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 低音增强.
    {{0, 0, 3, 3, 1, 1, 0, 0, -1, -1}, 0, 0, 0, 0, 1.2f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // DJ 电音.
    {{0, 0, 3, 3, 1, 1, -1, -1, 1, 1}, 0, 0, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 电影院.
    {{0, 0, 3, 3, 1, 1, -1, -1, 0.5f, 0.5f}, 0, 0, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 现场.
    {{0, 0, 2, 2, 1, 1, 0, 0, 1.5f, 1.5f}, 0, 0, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 环绕.
    {{0, 0, 2, 2, 1, 1, -1, -1, 1.5f, 1.5f}, 0, 0, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 深夜.
    {{0, 0, 1.5f, 1.5f, 0.5f, 0.5f, 0, 0, -1.5f, -1.5f}, 0, 0, 0, 0, 1.2f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 全景声渲染 (old).
    {{0, 0, 1.5f, 1.5f, 0.5f, 0.5f, 0, 0, 0.5f, 0.5f}, 0.65f, 0.15f, 4, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 3D 环绕.
    {{0, 0, 2, 2, 1, 1, -1, -1, 1, 1}, 1.0f, 0.28f, 8, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 音乐厅.
    {{0, 0, 1.5f, 1.5f, 0.5f, 0.5f, 0, 0, 0.5f, 1}, 0.5f, 0.12f, 11, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 宽银幕.
    {{0, 0, 2, 2, 1, 1, -1, -1, 1, 1}, 0.8f, 0.20f, 3, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0},
    // 德系豪华音场.
    {{2.5f, 2.0f, 1.5f, 1.0f, 0.5f, 0, 0.5f, 1.5f, 1.0f, -1.0f}, 0.35f, 0.10f, 0, 0.35f, 0.9f, 0,
     0, 0, 1.0f, -0.5f, 0}
};

// Ten one-tap advanced bundles ("傻瓜式").  Gains are 32 Hz..16 kHz.
typedef struct {
    const char *name;
    float gains[10];
    float width, cross, haas;
    float immersion;
    float early, vb, hrtf;
    float compTh, compRatio, compAtt, compRel, compMakeup, compKnee;
    float revWet, revDecay, revPre, revDamp, revDiff, revWidth;
    float deEsser;
    float loudTarget; // 0 = off
    float msBalance;
} SFQuickPresetSpec;

static const SFQuickPresetSpec kSFQuickPresets[] = {    {"一键好听", {2, 2.5f, 1.5f, 0, -0.5f, 0, 1, 2, 1.5f, 0.5f},
     0.22f, 0.06f, 1.5f, 0.20f, 0.10f, 0.20f, 0.10f,
     -22, 2.2f, 12, 180, 2, 8,
     0.18f, 1.4f, 12, 0.40f, 0.55f, 1.0f, 0.10f, 0, 0},
    {"人声清晰", {0, 0, -1, -1, 1, 1.5f, 3, 2.5f, 1.5f, 1},
     0.08f, 0.04f, 0, 0.10f, 0, 0, 0,
     -24, 2.5f, 8, 140, 2, 6,
     0.10f, 0.9f, 8, 0.35f, 0.50f, 1.0f, 0.35f, 0, 0},
    {"低音炮", {4, 4, 2.5f, 1, 0, 0, 0, 0.5f, 1, 0.5f},
     0.10f, 0, 0, 0.08f, 0, 0.45f, 0,
     -20, 3.0f, 15, 200, 2, 6,
     0.08f, 1.1f, 8, 0.35f, 0.50f, 1.0f, 0, 0, 0},
    {"影院环绕", {3, 2.5f, 1, 0, -0.5f, 0, 0.5f, 1.5f, 1, 0.5f},
     0.35f, 0.10f, 3, 0.30f, 0.45f, 0.15f, 0.25f,
     -24, 2.0f, 20, 250, 1, 10,
     0.32f, 2.0f, 20, 0.45f, 0.60f, 1.0f, 0, 0, 0},
    {"深夜耳机", {2, 2, 1, 0, 0, 0.5f, 1, 1, 0, -1},
     0.05f, 0.12f, 0, 0.12f, 0, 0, 0,
     -30, 4.0f, 10, 300, 4, 12,
     0.12f, 1.2f, 8, 0.40f, 0.50f, 1.0f, 0, -18, -0.3f},
    {"现场扩声", {2, 1.5f, 0.5f, 0, 0.5f, 1, 2, 2, 1.5f, 0.5f},
     0.30f, 0.08f, 5, 0.15f, 0.20f, 0, 0,
     -22, 2.5f, 10, 150, 2, 8,
     0.18f, 1.6f, 18, 0.40f, 0.55f, 1.0f, 0.15f, 0, 0},
    {"电音派对", {5, 4, 1, 0, -1, 0, 1, 2, 2, 1},
     0.40f, 0.05f, 2, 0.18f, 0, 0.35f, 0,
     -18, 4.0f, 6, 120, 3, 6,
     0.20f, 1.3f, 10, 0.30f, 0.60f, 1.0f, 0, -12, 0.2f},
    {"有声书", {0, 0, -0.5f, 0, 0.5f, 1, 1.5f, 1, 0.5f, 0},
     0.05f, 0, 0, 0.06f, 0, 0, 0,
     -26, 3.0f, 8, 160, 4, 10,
     0.06f, 0.8f, 8, 0.35f, 0.50f, 1.0f, 0.25f, -16, -0.2f},
    {"老歌修复", {1.5f, 1.5f, 0.5f, 0, -0.5f, -0.5f, 0.5f, 1.5f, 2, 1.5f},
     0.12f, 0.03f, 1, 0.12f, 0, 0, 0,
     -24, 2.2f, 15, 200, 2, 8,
     0.14f, 1.3f, 10, 0.45f, 0.50f, 1.0f, 0.30f, -15, 0},
    {"平直参考", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
     0, 0, 0, 0, 0, 0, 0,
     -18, 1.0f, 10, 120, 0, 0,
     0, 1.2f, 0, 0.35f, 0.50f, 1.0f, 0, 0, 0}
};

typedef struct {
    const char *name;
    float gains[10];
} SFEQQuickPresetSpec;

static const SFEQQuickPresetSpec kSFEQQuickPresets[] = {
    {"平直", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}},
    {"人声", {0, 0, -1, -1, 1, 1.5f, 3, 2.5f, 1.5f, 1}},
    {"低音", {5, 4, 2, 0, 0, 0, 0, 0.5f, 1, 0}},
    {"空气感", {0, 0, 0, 0, 0, 0, 0.5f, 1.5f, 3, 3.5f}},
    {"V 形", {4, 3, 1, 0, -1, -1, 0, 1, 2.5f, 3}},
    {"中频突出", {0, 0, -1, 0, 2, 3, 2, 0, -1, -1}},
    {"柔和", {1, 1, 0, -1, -1, -1, 0, 0.5f, 0.5f, 0}},
    {"老收音机", {-6, -4, -1, 2, 3, 3, 1, -2, -4, -6}}
};

@implementation SFEffectSettings {
    float _teslaGains[SF_TESLA_BAND_COUNT];
    float _teslaQ[SF_TESLA_BAND_COUNT];
    float _teslaFreqFactor[SF_TESLA_BAND_COUNT];
    int _teslaFilterType[SF_TESLA_BAND_COUNT];
    NSMutableArray<NSDictionary *> *_customPresets;
    NSMutableDictionary<NSString *, NSNumber *> *_presetImmersion;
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
        [self resetLocalValues];
        [self load];
    }
    return self;
}

- (void)resetLocalValues {
    _applyToPlayback = NO;
    _diagnosticMode = 0;
    _hudEnabled = YES;
    _meterStyle = 2;
    _hudOpacity = 1.0f;
    _hudPositionX = -1.0f;
    _hudPositionY = -1.0f;
    _teslaEnabled = NO;
    _cabinEnabled = YES;
    _advancedEQEnabled = YES;
    _customPresets = [NSMutableArray array];
    _presetImmersion = [NSMutableDictionary dictionary];
    memset(_teslaGains, 0, sizeof(_teslaGains));
    _teslaImmersion = 0;
    _teslaBalance = 0.0f;
    _teslaFade = 0.0f;
    _teslaPreGainManual = NO;
    _teslaPreGainValue = 0.0f;
    _teslaPresetIndex = -1;
    _teslaPresetName = @"自定义";
    _teslaSpatialWidth = 0.0f;
    _teslaCrossfeed = 0.0f;
    _teslaHaasMs = 0.0f;
    _teslaReverbWet = 0.0f;
    _teslaReverbDecay = 1.2f;
    _teslaReverbPreDelayMs = 8.0f;
    _teslaReverbDamping = 0.35f;
    _teslaReverbDiffusion = 0.5f;
    _teslaReverbWidth = 1.0f;
    _teslaEarlyReflection = 0.0f;
    _teslaVirtualBass = 0.0f;
    _teslaHRTF = 0.0f;
    _teslaCompRatio = 1.0f;
    _teslaCompThresholdDb = -18.0f;
    _teslaCompAttackMs = 10.0f;
    _teslaCompReleaseMs = 120.0f;
    _teslaCompMakeupDb = 0.0f;
    _teslaCompKneeDb = 6.0f;
    _teslaGateThresholdDb = -70.0f;
    _teslaGateAttackMs = 1.0f;
    _teslaGateReleaseMs = 250.0f;
    _teslaDeEsserAmount = 0.0f;
    _teslaLoudnessEnabled = NO;
    _teslaLoudnessTargetLufs = -14.0f;
    _teslaMultibandEnabled = NO;
    _teslaLowThresholdDb = -24.0f;
    _teslaLowRatio = 2.0f;
    _teslaMidThresholdDb = -20.0f;
    _teslaMidRatio = 2.0f;
    _teslaHighThresholdDb = -24.0f;
    _teslaHighRatio = 3.0f;
    _teslaPhaseInvertL = NO;
    _teslaPhaseInvertR = NO;
    _teslaDelayLMs = 0.0f;
    _teslaDelayRMs = 0.0f;
    _teslaMidSideBalance = 0.0f;
    _teslaStereoExpandEnabled = NO;
    _advQuickPresetIndex = -1;
    _advEQQuickPresetIndex = -1;
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        _teslaQ[i] = 0.8f;
        _teslaFreqFactor[i] = 1.0f;
        _teslaFilterType[i] = 0;
    }
    _teslaLimiterCeilingDb = -0.5f;
    _teslaLimiterHard = NO;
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
    // One-time migration after the second built-in preset was removed
    // (built-in count 20 -> 19): saved indices and per-preset immersion keys
    // above it shift down by one.
    BOOL legacyLayout = [defaults integerForKey:@"SFPresetLayoutVersion"] == 0;
    if (legacyLayout) {
        [defaults setInteger:1 forKey:@"SFPresetLayoutVersion"];
    }
    _applyToPlayback = [defaults boolForKey:@"SFApplyToPlayback"];
    _diagnosticMode = 0;
    _hudEnabled = [defaults objectForKey:@"SFHUDEnabled"]
                      ? [defaults boolForKey:@"SFHUDEnabled"] : YES;
    _meterStyle = [defaults objectForKey:@"SFMeterStyle"]
                      ? [defaults integerForKey:@"SFMeterStyle"] : 2;
    if (_meterStyle != 1 && _meterStyle != 2 && _meterStyle != 9) {
        _meterStyle = 2;
    }
    _hudOpacity = [defaults objectForKey:@"SFHUDOpacity"]
                      ? [defaults floatForKey:@"SFHUDOpacity"] : 1.0f;
    _hudPositionX = [defaults objectForKey:@"SFHUDPositionX"]
                        ? [defaults floatForKey:@"SFHUDPositionX"] : -1.0f;
    _hudPositionY = [defaults objectForKey:@"SFHUDPositionY"]
                        ? [defaults floatForKey:@"SFHUDPositionY"] : -1.0f;
    _teslaEnabled = [defaults boolForKey:@"SFTeslaEnabled"];
    _cabinEnabled = [defaults objectForKey:@"SFCabinEnabled"]
        ? [defaults boolForKey:@"SFCabinEnabled"] : YES;
    _advancedEQEnabled = [defaults objectForKey:@"SFAdvancedEQEnabled"]
        ? [defaults boolForKey:@"SFAdvancedEQEnabled"] : YES;

    if ([defaults objectForKey:@"SFTeslaBand0"] != nil) {
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
            _teslaGains[i] = [defaults floatForKey:
                [NSString stringWithFormat:@"SFTeslaBand%lu", (unsigned long)i]];
        }
    } else {
        // Legacy 5-band save -> 10 bands by frequency.  32/64 Hz stay at 0;
        // the old 32k/64k group had no audible effect and is dropped.
        float old0 = [defaults floatForKey:@"SFTeslaBass"];
        float old1 = [defaults floatForKey:@"SFTeslaMidBass"];
        float old2 = [defaults floatForKey:@"SFTeslaMid"];
        float old3 = [defaults floatForKey:@"SFTeslaMidHigh"];
        _teslaGains[0] = 0.0f;
        _teslaGains[1] = 0.0f;
        _teslaGains[2] = old0; _teslaGains[3] = old0;
        _teslaGains[4] = old1; _teslaGains[5] = old1;
        _teslaGains[6] = old2; _teslaGains[7] = old2;
        _teslaGains[8] = old3; _teslaGains[9] = old3;
    }

    // v4.74: immersion became a continuous 0..1 value.  Older builds stored
    // 0 / 1 / 2, so migrate those once (1 -> 0.5, 2 -> 1.0).
    BOOL floatImmersion = [defaults boolForKey:@"SFTeslaImmersionFloat"];
    float storedImmersion = [defaults floatForKey:@"SFTeslaImmersion"];
    if (!floatImmersion) {
        storedImmersion = storedImmersion <= 0.0f
            ? 0.0f : (storedImmersion >= 2.0f ? 1.0f : 0.5f);
    }
    _teslaImmersion = MIN(1.0f, MAX(0.0f, storedImmersion));
    _teslaBalance = [defaults floatForKey:@"SFTeslaBalance"];
    _teslaFade = [defaults floatForKey:@"SFTeslaFade"];
    _teslaPreGainManual = [defaults boolForKey:@"SFTeslaPreGainManual"];
    _teslaPreGainValue = [defaults floatForKey:@"SFTeslaPreGainValue"];
    _teslaSpatialWidth = [defaults floatForKey:@"SFTeslaSpatialWidth"];
    _teslaCrossfeed = [defaults floatForKey:@"SFTeslaCrossfeed"];
    _teslaHaasMs = [defaults floatForKey:@"SFTeslaHaasMs"];

    // v4.75 advanced tuning.  Missing keys keep the old hard-coded defaults.
    _teslaCompThresholdDb = [defaults objectForKey:@"SFTeslaCompThresholdDb"]
        ? [defaults floatForKey:@"SFTeslaCompThresholdDb"] : -18.0f;
    _teslaCompAttackMs = [defaults objectForKey:@"SFTeslaCompAttackMs"]
        ? [defaults floatForKey:@"SFTeslaCompAttackMs"] : 10.0f;
    _teslaCompReleaseMs = [defaults objectForKey:@"SFTeslaCompReleaseMs"]
        ? [defaults floatForKey:@"SFTeslaCompReleaseMs"] : 120.0f;
    _teslaCompMakeupDb = [defaults objectForKey:@"SFTeslaCompMakeupDb"]
        ? [defaults floatForKey:@"SFTeslaCompMakeupDb"] : 0.0f;
    _teslaCompKneeDb = [defaults objectForKey:@"SFTeslaCompKneeDb"]
        ? [defaults floatForKey:@"SFTeslaCompKneeDb"] : 6.0f;
    _teslaReverbPreDelayMs = [defaults objectForKey:@"SFTeslaReverbPreDelayMs"]
        ? [defaults floatForKey:@"SFTeslaReverbPreDelayMs"] : 8.0f;
    _teslaReverbDamping = [defaults objectForKey:@"SFTeslaReverbDamping"]
        ? [defaults floatForKey:@"SFTeslaReverbDamping"] : 0.35f;
    _teslaReverbDiffusion = [defaults objectForKey:@"SFTeslaReverbDiffusion"]
        ? [defaults floatForKey:@"SFTeslaReverbDiffusion"] : 0.5f;
    _teslaReverbWidth = [defaults objectForKey:@"SFTeslaReverbWidth"]
        ? [defaults floatForKey:@"SFTeslaReverbWidth"] : 1.0f;
    _teslaGateThresholdDb = [defaults objectForKey:@"SFTeslaGateThresholdDb"]
        ? [defaults floatForKey:@"SFTeslaGateThresholdDb"] : -70.0f;
    _teslaGateAttackMs = [defaults objectForKey:@"SFTeslaGateAttackMs"]
        ? [defaults floatForKey:@"SFTeslaGateAttackMs"] : 1.0f;
    _teslaGateReleaseMs = [defaults objectForKey:@"SFTeslaGateReleaseMs"]
        ? [defaults floatForKey:@"SFTeslaGateReleaseMs"] : 250.0f;
    _teslaDeEsserAmount = [defaults objectForKey:@"SFTeslaDeEsserAmount"]
        ? [defaults floatForKey:@"SFTeslaDeEsserAmount"] : 0.0f;
    _teslaLoudnessEnabled = [defaults boolForKey:@"SFTeslaLoudnessEnabled"];
    _teslaLoudnessTargetLufs = [defaults objectForKey:@"SFTeslaLoudnessTarget"]
        ? [defaults floatForKey:@"SFTeslaLoudnessTarget"] : -14.0f;
    _teslaMultibandEnabled = [defaults boolForKey:@"SFTeslaMultibandEnabled"];
    _teslaLowThresholdDb = [defaults objectForKey:@"SFTeslaLowThreshold"]
        ? [defaults floatForKey:@"SFTeslaLowThreshold"] : -24.0f;
    _teslaLowRatio = [defaults objectForKey:@"SFTeslaLowRatio"]
        ? [defaults floatForKey:@"SFTeslaLowRatio"] : 2.0f;
    _teslaMidThresholdDb = [defaults objectForKey:@"SFTeslaMidThreshold"]
        ? [defaults floatForKey:@"SFTeslaMidThreshold"] : -20.0f;
    _teslaMidRatio = [defaults objectForKey:@"SFTeslaMidRatio"]
        ? [defaults floatForKey:@"SFTeslaMidRatio"] : 2.0f;
    _teslaHighThresholdDb = [defaults objectForKey:@"SFTeslaHighThreshold"]
        ? [defaults floatForKey:@"SFTeslaHighThreshold"] : -24.0f;
    _teslaHighRatio = [defaults objectForKey:@"SFTeslaHighRatio"]
        ? [defaults floatForKey:@"SFTeslaHighRatio"] : 3.0f;
    _teslaPhaseInvertL = [defaults boolForKey:@"SFTeslaPhaseInvertL"];
    _teslaPhaseInvertR = [defaults boolForKey:@"SFTeslaPhaseInvertR"];
    _teslaDelayLMs = [defaults objectForKey:@"SFTeslaDelayLMs"]
        ? [defaults floatForKey:@"SFTeslaDelayLMs"] : 0.0f;
    _teslaDelayRMs = [defaults objectForKey:@"SFTeslaDelayRMs"]
        ? [defaults floatForKey:@"SFTeslaDelayRMs"] : 0.0f;
    _teslaMidSideBalance = [defaults objectForKey:@"SFTeslaMidSideBalance"]
        ? [defaults floatForKey:@"SFTeslaMidSideBalance"] : 0.0f;
    _teslaStereoExpandEnabled = [defaults objectForKey:@"SFTeslaStereoExpand"]
        ? [defaults boolForKey:@"SFTeslaStereoExpand"] : NO;
    _advQuickPresetIndex = [defaults objectForKey:@"SFAdvQuickPresetIndex"]
        ? [defaults integerForKey:@"SFAdvQuickPresetIndex"] : -1;
    _advEQQuickPresetIndex = [defaults objectForKey:@"SFAdvEQQuickPresetIndex"]
        ? [defaults integerForKey:@"SFAdvEQQuickPresetIndex"] : -1;

    NSArray *savedQ = [defaults arrayForKey:@"SFTeslaBandQ"];
    if ([savedQ isKindOfClass:[NSArray class]] &&
        savedQ.count == SF_TESLA_BAND_COUNT) {
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
            _teslaQ[i] = MIN(8.0f, MAX(0.3f, [savedQ[i] floatValue]));
        }
    }
    NSArray *savedFreq = [defaults arrayForKey:@"SFTeslaBandFreqFactor"];
    if ([savedFreq isKindOfClass:[NSArray class]] &&
        savedFreq.count == SF_TESLA_BAND_COUNT) {
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
            _teslaFreqFactor[i] = MIN(1.26f, MAX(0.794f, [savedFreq[i] floatValue]));
        }
    }
    NSArray *savedType = [defaults arrayForKey:@"SFTeslaBandFilterType"];
    if ([savedType isKindOfClass:[NSArray class]] &&
        savedType.count == SF_TESLA_BAND_COUNT) {
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
            NSInteger type = [savedType[i] integerValue];
            if (i == 0 || i == SF_TESLA_BAND_COUNT - 1) {
                _teslaFilterType[i] = (int)MAX(0, MIN(2, type));
            }
        }
    }

    _customPresets = [NSMutableArray array];
    NSArray *savedCustom = [defaults arrayForKey:@"SFTeslaCustomPresets"];
    if ([savedCustom isKindOfClass:[NSArray class]]) {
        for (id item in savedCustom) {
            if ([item isKindOfClass:[NSDictionary class]] &&
                _customPresets.count < SF_TESLA_CUSTOM_MAX) {
                [_customPresets addObject:item];
            }
        }
    }

    // One-time rename of the legacy custom preset name.
    for (NSUInteger i = 0; i < _customPresets.count; i++) {
        NSString *name = _customPresets[i][@"name"];
        if (![name isKindOfClass:[NSString class]]) {
            continue;
        }
        if ([name isEqualToString:@"吊炸天音效"] || [name isEqualToString:@"炸吊天音效"]) {
            NSMutableDictionary *renamed = [_customPresets[i] mutableCopy];
            renamed[@"name"] = @"全频增强";
            _customPresets[i] = renamed;
        }
    }

    _presetImmersion = [NSMutableDictionary dictionary];
    NSDictionary *savedImmersion = [defaults dictionaryForKey:@"SFTeslaPresetImmersion"];
    if ([savedImmersion isKindOfClass:[NSDictionary class]]) {
        for (id key in savedImmersion) {
            id value = savedImmersion[key];
            if ([key isKindOfClass:[NSString class]] &&
                [value isKindOfClass:[NSNumber class]]) {
                _presetImmersion[key] = value;
            }
        }
    }
    if (!floatImmersion) {
        for (NSString *key in [_presetImmersion allKeys]) {
            float value = [_presetImmersion[key] floatValue];
            value = value <= 0.0f ? 0.0f : (value >= 2.0f ? 1.0f : 0.5f);
            _presetImmersion[key] = @(value);
        }
    }

    NSNumber *legacyImmersion = _presetImmersion[@"c吊炸天音效"] ?:
                                _presetImmersion[@"c炸吊天音效"];
    if (legacyImmersion) {
        [_presetImmersion removeObjectForKey:@"c吊炸天音效"];
        [_presetImmersion removeObjectForKey:@"c炸吊天音效"];
        _presetImmersion[@"c全频增强"] = legacyImmersion;
    }

    if (legacyLayout) {
        NSMutableDictionary *shifted = [NSMutableDictionary dictionary];
        for (NSString *key in _presetImmersion) {
            NSNumber *value = _presetImmersion[key];
            if (![key hasPrefix:@"b"]) {
                shifted[key] = value;
                continue;
            }
            NSInteger index = [[key substringFromIndex:1] integerValue];
            if (index == 1) {
                continue; // preset removed
            }
            if (index > 1) {
                index -= 1;
            }
            shifted[[NSString stringWithFormat:@"b%ld", (long)index]] = value;
        }
        _presetImmersion = shifted;
    }

    BOOL engine = [defaults integerForKey:@"SFTeslaEngineVersion"] > 0;
    if (engine) {
        _teslaPresetIndex = [defaults integerForKey:@"SFTeslaPresetIndex"];
        if (legacyLayout) {
            if (_teslaPresetIndex == 1) {
                _teslaPresetIndex = -1; // that preset no longer exists
            } else if (_teslaPresetIndex > 1) {
                _teslaPresetIndex -= 1;
            }
        }
        if (_teslaPresetIndex >= [self totalPresetCount]) {
            _teslaPresetIndex = -1;
        }
        _teslaPresetName = [defaults stringForKey:@"SFTeslaPresetName"] ?: @"自定义";
        // Re-derive the display name so renamed presets update for existing
        // installs even though the old name is still stored.
        if (_teslaPresetIndex >= 0 && _teslaPresetIndex < [self totalPresetCount]) {
            _teslaPresetName = [self presetNameAtIndex:_teslaPresetIndex];
        }
        _teslaReverbWet = [defaults floatForKey:@"SFTeslaReverbWet"];
        _teslaReverbDecay = [defaults objectForKey:@"SFTeslaReverbDecay"]
                                ? [defaults floatForKey:@"SFTeslaReverbDecay"] : 1.2f;
        _teslaEarlyReflection = [defaults floatForKey:@"SFTeslaEarlyReflection"];
        _teslaVirtualBass = [defaults floatForKey:@"SFTeslaVirtualBass"];
        _teslaHRTF = [defaults floatForKey:@"SFTeslaHRTF"];
        _teslaCompRatio = [defaults objectForKey:@"SFTeslaCompRatio"]
                              ? [defaults floatForKey:@"SFTeslaCompRatio"] : 1.0f;
        _teslaLimiterCeilingDb = [defaults objectForKey:@"SFTeslaLimiterCeilingDb"]
                                     ? [defaults floatForKey:@"SFTeslaLimiterCeilingDb"]
                                     : -0.5f;
        _teslaLimiterHard = [defaults boolForKey:@"SFTeslaLimiterHard"];
    } else {
        // The old 14-preset table was replaced: the stored index no longer
        // identifies a preset.  Keep the user's curve/space values and carry
        // the old immersion level over to the Tesla reverb wet amount.
        _teslaPresetIndex = -1;
        _teslaPresetName = @"自定义";
        float level = MIN(1.0f, MAX(0.0f, _teslaImmersion));
        _teslaReverbWet = level <= 0.0f ? 0.0f : (level < 0.75f ? 0.35f : 0.60f);
        _teslaReverbDecay = level >= 0.99f ? 2.8f : 1.2f;
    }
}

- (void)save {
    NSUserDefaults *defaults = [self persistentDefaults];
    [defaults setInteger:1 forKey:@"SFSchemaVersion"];
    [defaults setInteger:1 forKey:@"SFTeslaEngineVersion"];
    [defaults setInteger:1 forKey:@"SFPresetLayoutVersion"];
    [defaults setBool:_applyToPlayback forKey:@"SFApplyToPlayback"];
    [defaults setInteger:_diagnosticMode forKey:@"SFDiagnosticMode"];
    [defaults setBool:_hudEnabled forKey:@"SFHUDEnabled"];
    [defaults setInteger:_meterStyle forKey:@"SFMeterStyle"];
    [defaults setFloat:_hudOpacity forKey:@"SFHUDOpacity"];
    [defaults setFloat:_hudPositionX forKey:@"SFHUDPositionX"];
    [defaults setFloat:_hudPositionY forKey:@"SFHUDPositionY"];
    [defaults setObject:_customPresets ?: @[] forKey:@"SFTeslaCustomPresets"];
    [defaults setObject:_presetImmersion ?: @{} forKey:@"SFTeslaPresetImmersion"];
    [defaults setBool:_teslaEnabled forKey:@"SFTeslaEnabled"];
    [defaults setBool:_cabinEnabled forKey:@"SFCabinEnabled"];
    [defaults setBool:_advancedEQEnabled forKey:@"SFAdvancedEQEnabled"];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        [defaults setFloat:_teslaGains[i]
                    forKey:[NSString stringWithFormat:@"SFTeslaBand%lu", (unsigned long)i]];
    }
    [defaults setFloat:_teslaImmersion forKey:@"SFTeslaImmersion"];
    [defaults setBool:YES forKey:@"SFTeslaImmersionFloat"];
    [defaults setFloat:_teslaBalance forKey:@"SFTeslaBalance"];
    [defaults setFloat:_teslaFade forKey:@"SFTeslaFade"];
    [defaults setBool:_teslaPreGainManual forKey:@"SFTeslaPreGainManual"];
    [defaults setFloat:_teslaPreGainValue forKey:@"SFTeslaPreGainValue"];
    [defaults setInteger:_teslaPresetIndex forKey:@"SFTeslaPresetIndex"];
    [defaults setObject:_teslaPresetName ?: @"自定义" forKey:@"SFTeslaPresetName"];
    [defaults setFloat:_teslaSpatialWidth forKey:@"SFTeslaSpatialWidth"];
    [defaults setFloat:_teslaCrossfeed forKey:@"SFTeslaCrossfeed"];
    [defaults setFloat:_teslaHaasMs forKey:@"SFTeslaHaasMs"];
    [defaults setFloat:_teslaCompThresholdDb forKey:@"SFTeslaCompThresholdDb"];
    [defaults setFloat:_teslaCompAttackMs forKey:@"SFTeslaCompAttackMs"];
    [defaults setFloat:_teslaCompReleaseMs forKey:@"SFTeslaCompReleaseMs"];
    [defaults setFloat:_teslaCompMakeupDb forKey:@"SFTeslaCompMakeupDb"];
    [defaults setFloat:_teslaCompKneeDb forKey:@"SFTeslaCompKneeDb"];
    [defaults setFloat:_teslaReverbPreDelayMs forKey:@"SFTeslaReverbPreDelayMs"];
    [defaults setFloat:_teslaReverbDamping forKey:@"SFTeslaReverbDamping"];
    [defaults setFloat:_teslaReverbDiffusion forKey:@"SFTeslaReverbDiffusion"];
    [defaults setFloat:_teslaReverbWidth forKey:@"SFTeslaReverbWidth"];
    [defaults setFloat:_teslaGateThresholdDb forKey:@"SFTeslaGateThresholdDb"];
    [defaults setFloat:_teslaGateAttackMs forKey:@"SFTeslaGateAttackMs"];
    [defaults setFloat:_teslaGateReleaseMs forKey:@"SFTeslaGateReleaseMs"];
    [defaults setFloat:_teslaDeEsserAmount forKey:@"SFTeslaDeEsserAmount"];
    [defaults setBool:_teslaLoudnessEnabled forKey:@"SFTeslaLoudnessEnabled"];
    [defaults setFloat:_teslaLoudnessTargetLufs forKey:@"SFTeslaLoudnessTarget"];
    [defaults setBool:_teslaMultibandEnabled forKey:@"SFTeslaMultibandEnabled"];
    [defaults setFloat:_teslaLowThresholdDb forKey:@"SFTeslaLowThreshold"];
    [defaults setFloat:_teslaLowRatio forKey:@"SFTeslaLowRatio"];
    [defaults setFloat:_teslaMidThresholdDb forKey:@"SFTeslaMidThreshold"];
    [defaults setFloat:_teslaMidRatio forKey:@"SFTeslaMidRatio"];
    [defaults setFloat:_teslaHighThresholdDb forKey:@"SFTeslaHighThreshold"];
    [defaults setFloat:_teslaHighRatio forKey:@"SFTeslaHighRatio"];
    [defaults setBool:_teslaPhaseInvertL forKey:@"SFTeslaPhaseInvertL"];
    [defaults setBool:_teslaPhaseInvertR forKey:@"SFTeslaPhaseInvertR"];
    [defaults setFloat:_teslaDelayLMs forKey:@"SFTeslaDelayLMs"];
    [defaults setFloat:_teslaDelayRMs forKey:@"SFTeslaDelayRMs"];
    [defaults setFloat:_teslaMidSideBalance forKey:@"SFTeslaMidSideBalance"];
    [defaults setBool:_teslaStereoExpandEnabled forKey:@"SFTeslaStereoExpand"];
    [defaults setInteger:_advQuickPresetIndex forKey:@"SFAdvQuickPresetIndex"];
    [defaults setInteger:_advEQQuickPresetIndex forKey:@"SFAdvEQQuickPresetIndex"];
    NSMutableArray *qValues = [NSMutableArray arrayWithCapacity:SF_TESLA_BAND_COUNT];
    NSMutableArray *freqValues = [NSMutableArray arrayWithCapacity:SF_TESLA_BAND_COUNT];
    NSMutableArray *typeValues = [NSMutableArray arrayWithCapacity:SF_TESLA_BAND_COUNT];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        [qValues addObject:@(_teslaQ[i])];
        [freqValues addObject:@(_teslaFreqFactor[i])];
        [typeValues addObject:@(_teslaFilterType[i])];
    }
    [defaults setObject:qValues forKey:@"SFTeslaBandQ"];
    [defaults setObject:freqValues forKey:@"SFTeslaBandFreqFactor"];
    [defaults setObject:typeValues forKey:@"SFTeslaBandFilterType"];
    [defaults setFloat:_teslaReverbWet forKey:@"SFTeslaReverbWet"];
    [defaults setFloat:_teslaReverbDecay forKey:@"SFTeslaReverbDecay"];
    [defaults setFloat:_teslaEarlyReflection forKey:@"SFTeslaEarlyReflection"];
    [defaults setFloat:_teslaVirtualBass forKey:@"SFTeslaVirtualBass"];
    [defaults setFloat:_teslaHRTF forKey:@"SFTeslaHRTF"];
    [defaults setFloat:_teslaCompRatio forKey:@"SFTeslaCompRatio"];
    [defaults setFloat:_teslaLimiterCeilingDb forKey:@"SFTeslaLimiterCeilingDb"];
    [defaults setBool:_teslaLimiterHard forKey:@"SFTeslaLimiterHard"];
    [defaults synchronize];
}

- (void)resetToDefaults {
    [self resetLocalValues];
    [self save];
}

- (float)teslaGainAtIndex:(NSUInteger)index {
    return index < SF_TESLA_BAND_COUNT ? _teslaGains[index] : 0.0f;
}

- (void)setTeslaGain:(float)value atIndex:(NSUInteger)index {
    if (index < SF_TESLA_BAND_COUNT) {
        _teslaGains[index] = value;
    }
}

- (float)teslaQAtIndex:(NSUInteger)index {
    return index < SF_TESLA_BAND_COUNT ? _teslaQ[index] : 0.8f;
}

- (void)setTeslaQ:(float)q atIndex:(NSUInteger)index {
    if (index < SF_TESLA_BAND_COUNT) {
        _teslaQ[index] = MIN(8.0f, MAX(0.3f, q));
    }
}

- (float)teslaFrequencyFactorAtIndex:(NSUInteger)index {
    return index < SF_TESLA_BAND_COUNT ? _teslaFreqFactor[index] : 1.0f;
}

- (void)setTeslaFrequencyFactor:(float)factor atIndex:(NSUInteger)index {
    if (index < SF_TESLA_BAND_COUNT) {
        _teslaFreqFactor[index] = MIN(1.26f, MAX(0.794f, factor));
    }
}

- (NSInteger)teslaFilterTypeAtIndex:(NSUInteger)index {
    if (index >= SF_TESLA_BAND_COUNT) {
        return 0;
    }
    return _teslaFilterType[index];
}

- (void)setTeslaFilterType:(NSInteger)type atIndex:(NSUInteger)index {
    if (index >= SF_TESLA_BAND_COUNT) {
        return;
    }
    // Shelving only makes sense on the two outer bands.
    if (index != 0 && index != SF_TESLA_BAND_COUNT - 1) {
        _teslaFilterType[index] = 0;
        return;
    }
    _teslaFilterType[index] = (int)MAX(0, MIN(2, type));
}

#pragma mark - Quick advanced presets

+ (NSInteger)quickPresetCount {
    return (NSInteger)(sizeof(kSFQuickPresets) / sizeof(kSFQuickPresets[0]));
}

+ (NSString *)quickPresetNameAtIndex:(NSInteger)index {
    if (index < 0 || index >= [self quickPresetCount]) {
        return @"";
    }
    return [NSString stringWithUTF8String:kSFQuickPresets[index].name];
}

- (void)applyQuickPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= [[self class] quickPresetCount]) {
        return;
    }
    const SFQuickPresetSpec *p = &kSFQuickPresets[index];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        _teslaGains[i] = p->gains[i];
        _teslaQ[i] = 0.8f;
        _teslaFreqFactor[i] = 1.0f;
        _teslaFilterType[i] = 0;
    }
    _teslaSpatialWidth = p->width;
    _teslaCrossfeed = p->cross;
    _teslaHaasMs = p->haas;
    _teslaImmersion = p->immersion;
    _teslaEarlyReflection = p->early;
    _teslaVirtualBass = p->vb;
    _teslaHRTF = p->hrtf;
    _teslaCompThresholdDb = p->compTh;
    _teslaCompRatio = p->compRatio;
    _teslaCompAttackMs = p->compAtt;
    _teslaCompReleaseMs = p->compRel;
    _teslaCompMakeupDb = p->compMakeup;
    _teslaCompKneeDb = p->compKnee;
    _teslaReverbWet = p->revWet;
    _teslaReverbDecay = p->revDecay;
    _teslaReverbPreDelayMs = p->revPre;
    _teslaReverbDamping = p->revDamp;
    _teslaReverbDiffusion = p->revDiff;
    _teslaReverbWidth = p->revWidth;
    _teslaDeEsserAmount = p->deEsser;
    _teslaLoudnessEnabled = p->loudTarget < -0.5f;
    _teslaLoudnessTargetLufs = p->loudTarget < -0.5f ? p->loudTarget : -14.0f;
    _teslaMidSideBalance = p->msBalance;
    _teslaMultibandEnabled = NO;
    _teslaPhaseInvertL = NO;
    _teslaPhaseInvertR = NO;
    _teslaDelayLMs = 0.0f;
    _teslaDelayRMs = 0.0f;
    _teslaPreGainManual = NO;
    _teslaBalance = 0.0f;
    _teslaEnabled = YES;
    _teslaPresetIndex = -1;
    _teslaPresetName = [NSString stringWithUTF8String:p->name];
}

+ (NSInteger)eqQuickPresetCount {
    return (NSInteger)(sizeof(kSFEQQuickPresets) / sizeof(kSFEQQuickPresets[0]));
}

+ (NSString *)eqQuickPresetNameAtIndex:(NSInteger)index {
    if (index < 0 || index >= [self eqQuickPresetCount]) {
        return @"";
    }
    return [NSString stringWithUTF8String:kSFEQQuickPresets[index].name];
}

- (void)applyEQQuickPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= [[self class] eqQuickPresetCount]) {
        return;
    }
    const SFEQQuickPresetSpec *p = &kSFEQQuickPresets[index];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        _teslaGains[i] = p->gains[i];
        _teslaQ[i] = 0.8f;
        _teslaFreqFactor[i] = 1.0f;
        _teslaFilterType[i] = 0;
    }
    _teslaEnabled = YES;
    _teslaPresetIndex = -1;
    _teslaPresetName = @"自定义";
}

- (void)applyTeslaPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= SF_TESLA_PRESET_COUNT) {
        return;
    }
    const SFTeslaPresetSpec *spec = &kSFTeslaPresets[index];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        _teslaGains[i] = spec->gains[i];
    }
    _teslaSpatialWidth = spec->width;
    _teslaCrossfeed = spec->crossfeed;
    _teslaHaasMs = spec->haasMs;
    _teslaReverbWet = spec->reverbWet;
    _teslaReverbDecay = spec->reverbDecay;
    _teslaEarlyReflection = spec->early;
    _teslaVirtualBass = spec->virtualBass;
    _teslaHRTF = spec->hrtf;
    _teslaCompRatio = spec->compRatio;
    _teslaLimiterCeilingDb = spec->limiterCeilingDb;
    _teslaLimiterHard = spec->limiterHard != 0;
    _teslaImmersion = [self immersionForPresetIndex:index];
    _teslaPresetIndex = index;
    _teslaPresetName = kSFTeslaPresetNames[index];
    _teslaEnabled = YES;
    if (index == 3) {
        // AI调音 also carries the tuned advanced parameters.
        _teslaCompThresholdDb = -22.0f;
        _teslaCompRatio = 2.2f;
        _teslaCompAttackMs = 12.0f;
        _teslaCompReleaseMs = 180.0f;
        _teslaCompMakeupDb = 2.0f;
        _teslaCompKneeDb = 8.0f;
        _teslaReverbPreDelayMs = 12.0f;
        _teslaReverbDamping = 0.40f;
        _teslaReverbDiffusion = 0.55f;
        _teslaReverbWidth = 1.0f;
        _teslaDeEsserAmount = 0.10f;
        _teslaLoudnessEnabled = NO;
        _teslaMidSideBalance = 0.0f;
    }
}

#pragma mark - Derived values

- (BOOL)effectiveEQEnabled {
    if (!_teslaEnabled || !SFLicenseAllowsEffects()) {
        return NO;
    }
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        if (fabsf(_teslaGains[i]) > 0.01f) {
            return YES;
        }
    }
    if (fabsf([self teslaEffectivePreGainDb]) > 0.001f) {
        return YES;
    }
    return _teslaImmersion > 0 || _teslaReverbWet > 0.001f ||
           _teslaEarlyReflection > 0.001f ||
           _teslaVirtualBass > 0.001f || _teslaHRTF > 0.001f;
}

- (float)effectiveEQGlobalGain {
    if (!SFLicenseAllowsEffects()) {
        return 0.0f;
    }
    return _teslaEnabled ? [self teslaEffectivePreGainDb] : 0.0f;
}

- (float)teslaAutoPreGainDb {
    if (!_teslaEnabled) {
        return 0.0f;
    }
    float trim = 0.0f;
    float positive = 0.0f;
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        if (_teslaGains[i] > 0.0f) {
            positive += _teslaGains[i];
        }
    }
    if (positive > 0.0f) {
        trim += MIN(5.0f, positive * 0.35f);
    }
    float spatialTrim = _teslaSpatialWidth * 4.0f +
                        _teslaCrossfeed * 6.0f +
                        _teslaHaasMs * 0.10f;
    if (spatialTrim > 0.0f) {
        trim += MIN(8.0f, spatialTrim);
    }
    // Modules that add energy to the mix need a little more headroom too.
    trim += _teslaVirtualBass * 2.0f + _teslaHRTF * 2.0f +
            _teslaEarlyReflection * 1.0f;
    return -MIN(12.0f, trim);
}

- (float)teslaEffectivePreGainDb {
    if (!_teslaEnabled || !SFLicenseAllowsEffects()) {
        return 0.0f;
    }
    if (_teslaPreGainManual) {
        return MIN(0.0f, MAX(-12.0f, _teslaPreGainValue));
    }
    return [self teslaAutoPreGainDb];
}

- (float)effectiveEQGainAtIndex:(NSUInteger)band {
    float gain = 0.0f;
    if (_teslaEnabled && band < 8) {
        // Standard slots 125..16k <- Tesla bands 2..9.
        gain += [self teslaGainAtIndex:band + 2];
    }
    return MIN(24.0f, MAX(-24.0f, gain));
}

- (void)getTeslaEQBands:(float *)gains {
    if (!gains) return;
    BOOL allowed = SFLicenseAllowsEffects();
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        gains[i] = (allowed && _teslaEnabled) ? _teslaGains[i] : 0.0f;
    }
}

- (BOOL)getEffectiveReverbValues:(float *)values enabled:(BOOL *)enabled {
    if (enabled) *enabled = NO;
    if (!values || !_teslaEnabled || !SFLicenseAllowsEffects()) {
        return NO;
    }
    float immersion = MIN(1.0f, MAX(0.0f, _teslaImmersion));
    if (immersion <= 0.001f) {
        return NO;
    }
    // Continuous immersion: the wet floor grows with the slider so the whole
    // range is audible while louder-wet presets keep their headroom.
    float presetWet = MIN(1.0f, MAX(0.0f, _teslaReverbWet));
    float minWet = 0.55f * immersion;
    float unitWet = MAX(presetWet, minWet);
    float wet = unitWet * 100.0f;
    wet = MIN(100.0f, MAX(0.0f, wet));
    if (wet <= 0.0f) {
        return NO;
    }
    float decay = MIN(20.0f, MAX(0.1f, _teslaReverbDecay));
    float preDelaySec = MIN(0.080f, MAX(0.0f, _teslaReverbPreDelayMs)) * 0.001f;
    values[0] = wet;
    values[1] = 0.0f;
    values[2] = MAX(0.001f, preDelaySec);
    values[3] = MAX(0.05f, preDelaySec + 0.02f);
    values[4] = decay;
    values[5] = decay;
    if (enabled) *enabled = YES;
    return YES;
}

- (float)effectiveBalance {
    if (!SFLicenseAllowsEffects()) {
        return 0.0f;
    }
    return _teslaEnabled ? MIN(1.0f, MAX(-1.0f, _teslaBalance)) : 0.0f;
}

#pragma mark - Per-preset immersion

- (NSString *)immersionKeyForPresetIndex:(NSInteger)index {
    if (index < 0) {
        return nil;
    }
    if (index < SF_TESLA_PRESET_COUNT) {
        return [NSString stringWithFormat:@"b%ld", (long)index];
    }
    NSInteger customIndex = index - SF_TESLA_PRESET_COUNT;
    if (customIndex >= (NSInteger)_customPresets.count) {
        return nil;
    }
    return [NSString stringWithFormat:@"c%@",
            [self customPresetNameAtIndex:customIndex]];
}

- (float)defaultImmersionForPresetIndex:(NSInteger)index {
    if (index < 0) {
        return 0.0f;
    }
    if (index < SF_TESLA_PRESET_COUNT) {
        // Every built-in preset starts mid-way so the slider is effective for
        // all of them (dry presets get a baseline reverb).
        return 0.5f;
    }
    NSInteger customIndex = index - SF_TESLA_PRESET_COUNT;
    if (customIndex >= (NSInteger)_customPresets.count) {
        return 0.0f;
    }
    NSDictionary *dict = _customPresets[(NSUInteger)customIndex];
    return MIN(1.0f, MAX(0.0f, [dict[@"immersion"] floatValue]));
}

- (float)immersionForPresetIndex:(NSInteger)index {
    NSString *key = [self immersionKeyForPresetIndex:index];
    if (key) {
        NSNumber *stored = _presetImmersion[key];
        if (stored) {
            return MIN(1.0f, MAX(0.0f, stored.floatValue));
        }
    }
    return [self defaultImmersionForPresetIndex:index];
}

- (void)setImmersion:(float)level forPresetIndex:(NSInteger)index {
    NSString *key = [self immersionKeyForPresetIndex:index];
    if (!key) {
        return;
    }
    _presetImmersion[key] = @(MIN(1.0f, MAX(0.0f, level)));
}

#pragma mark - Custom presets

- (NSInteger)customPresetCount {
    return (NSInteger)_customPresets.count;
}

- (NSString *)customPresetNameAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_customPresets.count) {
        return @"";
    }
    NSString *name = _customPresets[(NSUInteger)index][@"name"];
    return [name isKindOfClass:[NSString class]] ? name : @"自定义";
}

- (NSInteger)totalPresetCount {
    return SF_TESLA_PRESET_COUNT + (NSInteger)_customPresets.count;
}

- (NSString *)presetNameAtIndex:(NSInteger)index {
    if (index < 0) {
        return @"自定义";
    }
    if (index < SF_TESLA_PRESET_COUNT) {
        return kSFTeslaPresetNames[index];
    }
    return [self customPresetNameAtIndex:index - SF_TESLA_PRESET_COUNT];
}

- (NSInteger)customPresetIndexForName:(NSString *)name {
    if (name.length == 0) {
        return -1;
    }
    for (NSUInteger i = 0; i < _customPresets.count; i++) {
        NSString *existing = _customPresets[i][@"name"];
        if ([existing isKindOfClass:[NSString class]] && [existing isEqualToString:name]) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (NSInteger)saveCustomPresetNamed:(NSString *)name overwrite:(BOOL)overwrite {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return -1;
    }
    NSInteger customIndex = [self customPresetIndexForName:trimmed];
    if (customIndex >= 0 && !overwrite) {
        return -1;
    }
    NSMutableArray *gains = [NSMutableArray arrayWithCapacity:SF_TESLA_BAND_COUNT];
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        [gains addObject:@(_teslaGains[i])];
    }
    NSDictionary *dict = @{
        @"name": trimmed,
        @"gains": gains,
        @"immersion": @(_teslaImmersion),
        @"width": @(_teslaSpatialWidth),
        @"cross": @(_teslaCrossfeed),
        @"haas": @(_teslaHaasMs),
        @"wet": @(_teslaReverbWet),
        @"decay": @(_teslaReverbDecay),
        @"early": @(_teslaEarlyReflection),
        @"vb": @(_teslaVirtualBass),
        @"hrtf": @(_teslaHRTF),
        @"comp": @(_teslaCompRatio),
        @"ceiling": @(_teslaLimiterCeilingDb),
        @"hard": @(_teslaLimiterHard),
        @"preManual": @(_teslaPreGainManual),
        @"preValue": @(_teslaPreGainValue),
        @"balance": @(_teslaBalance)
    };
    if (customIndex >= 0) {
        _customPresets[(NSUInteger)customIndex] = dict;
    } else {
        if (_customPresets.count >= SF_TESLA_CUSTOM_MAX) {
            return -1;
        }
        [_customPresets addObject:dict];
        customIndex = (NSInteger)_customPresets.count - 1;
    }
    NSInteger combined = SF_TESLA_PRESET_COUNT + customIndex;
    _teslaPresetIndex = combined;
    _teslaPresetName = trimmed;
    [self save];
    return combined;
}

- (BOOL)applyPresetAtIndex:(NSInteger)index {
    if (index < 0 || index >= [self totalPresetCount]) {
        return NO;
    }
    if (index < SF_TESLA_PRESET_COUNT) {
        [self applyTeslaPresetAtIndex:index];
        return YES;
    }
    NSDictionary *dict = _customPresets[(NSUInteger)(index - SF_TESLA_PRESET_COUNT)];
    NSArray *gains = dict[@"gains"];
    if ([gains isKindOfClass:[NSArray class]]) {
        for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT && i < gains.count; i++) {
            _teslaGains[i] = [gains[i] floatValue];
        }
    }
    _teslaImmersion = [self immersionForPresetIndex:index];
    _teslaSpatialWidth = [dict[@"width"] floatValue];
    _teslaCrossfeed = [dict[@"cross"] floatValue];
    _teslaHaasMs = [dict[@"haas"] floatValue];
    _teslaReverbWet = [dict[@"wet"] floatValue];
    _teslaReverbDecay = [dict[@"decay"] floatValue];
    _teslaEarlyReflection = [dict[@"early"] floatValue];
    _teslaVirtualBass = [dict[@"vb"] floatValue];
    _teslaHRTF = [dict[@"hrtf"] floatValue];
    _teslaCompRatio = [dict[@"comp"] floatValue];
    _teslaLimiterCeilingDb = [dict[@"ceiling"] floatValue];
    _teslaLimiterHard = [dict[@"hard"] boolValue];
    _teslaPreGainManual = [dict[@"preManual"] boolValue];
    _teslaPreGainValue = [dict[@"preValue"] floatValue];
    _teslaBalance = [dict[@"balance"] floatValue];
    _teslaPresetIndex = index;
    _teslaPresetName = [self customPresetNameAtIndex:index - SF_TESLA_PRESET_COUNT];
    _teslaEnabled = YES;
    return YES;
}

- (void)deleteCustomPresetAtCustomIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_customPresets.count) {
        return;
    }
    NSString *name = [self customPresetNameAtIndex:index];
    [_presetImmersion removeObjectForKey:[NSString stringWithFormat:@"c%@", name]];
    [_customPresets removeObjectAtIndex:(NSUInteger)index];
    NSInteger combined = SF_TESLA_PRESET_COUNT + index;
    if (_teslaPresetIndex == combined) {
        _teslaPresetIndex = -1;
        _teslaPresetName = @"自定义";
    } else if (_teslaPresetIndex > combined) {
        _teslaPresetIndex--;
    }
    [self save];
}

#pragma mark - Snapshot

- (NSDictionary *)snapshot {
    return @{
        @"applyToPlayback": @(_applyToPlayback),
        @"hudEnabled": @(_hudEnabled),
        @"meterStyle": @(_meterStyle),
        @"hudOpacity": @(_hudOpacity),
        @"hudPositionX": @(_hudPositionX),
        @"hudPositionY": @(_hudPositionY),
        @"teslaEnabled": @(_teslaEnabled),
        @"cabinEnabled": @(_cabinEnabled),
        @"advancedEQEnabled": @(_advancedEQEnabled),
        @"teslaGains": [NSData dataWithBytes:_teslaGains length:sizeof(_teslaGains)],
        @"teslaImmersion": @(_teslaImmersion),
        @"teslaBalance": @(_teslaBalance),
        @"teslaFade": @(_teslaFade),
        @"teslaPreGainManual": @(_teslaPreGainManual),
        @"teslaPreGainValue": @(_teslaPreGainValue),
        @"teslaPresetIndex": @(_teslaPresetIndex),
        @"teslaPresetName": _teslaPresetName ?: @"自定义",
        @"teslaSpatialWidth": @(_teslaSpatialWidth),
        @"teslaCrossfeed": @(_teslaCrossfeed),
        @"teslaHaasMs": @(_teslaHaasMs),
        @"teslaReverbWet": @(_teslaReverbWet),
        @"teslaReverbDecay": @(_teslaReverbDecay),
        @"teslaReverbPreDelayMs": @(_teslaReverbPreDelayMs),
        @"teslaReverbDamping": @(_teslaReverbDamping),
        @"teslaReverbDiffusion": @(_teslaReverbDiffusion),
        @"teslaReverbWidth": @(_teslaReverbWidth),
        @"teslaCompThresholdDb": @(_teslaCompThresholdDb),
        @"teslaCompAttackMs": @(_teslaCompAttackMs),
        @"teslaCompReleaseMs": @(_teslaCompReleaseMs),
        @"teslaCompMakeupDb": @(_teslaCompMakeupDb),
        @"teslaCompKneeDb": @(_teslaCompKneeDb),
        @"teslaGateThresholdDb": @(_teslaGateThresholdDb),
        @"teslaGateAttackMs": @(_teslaGateAttackMs),
        @"teslaGateReleaseMs": @(_teslaGateReleaseMs),
        @"teslaDeEsserAmount": @(_teslaDeEsserAmount),
        @"teslaLoudnessEnabled": @(_teslaLoudnessEnabled),
        @"teslaLoudnessTargetLufs": @(_teslaLoudnessTargetLufs),
        @"teslaMultibandEnabled": @(_teslaMultibandEnabled),
        @"teslaLowThresholdDb": @(_teslaLowThresholdDb),
        @"teslaLowRatio": @(_teslaLowRatio),
        @"teslaMidThresholdDb": @(_teslaMidThresholdDb),
        @"teslaMidRatio": @(_teslaMidRatio),
        @"teslaHighThresholdDb": @(_teslaHighThresholdDb),
        @"teslaHighRatio": @(_teslaHighRatio),
        @"teslaPhaseInvertL": @(_teslaPhaseInvertL),
        @"teslaPhaseInvertR": @(_teslaPhaseInvertR),
        @"teslaDelayLMs": @(_teslaDelayLMs),
        @"teslaDelayRMs": @(_teslaDelayRMs),
        @"teslaMidSideBalance": @(_teslaMidSideBalance),
        @"teslaStereoExpand": @(_teslaStereoExpandEnabled),
        @"advQuickPresetIndex": @(_advQuickPresetIndex),
        @"advEQQuickPresetIndex": @(_advEQQuickPresetIndex),
        @"teslaBandQ": [NSData dataWithBytes:_teslaQ length:sizeof(_teslaQ)],
        @"teslaBandFreqFactor": [NSData dataWithBytes:_teslaFreqFactor length:sizeof(_teslaFreqFactor)],
        @"teslaBandFilterType": [NSData dataWithBytes:_teslaFilterType length:sizeof(_teslaFilterType)],
        @"teslaEarlyReflection": @(_teslaEarlyReflection),
        @"teslaVirtualBass": @(_teslaVirtualBass),
        @"teslaHRTF": @(_teslaHRTF),
        @"teslaCompRatio": @(_teslaCompRatio),
        @"teslaLimiterCeilingDb": @(_teslaLimiterCeilingDb),
        @"teslaLimiterHard": @(_teslaLimiterHard),
        @"presetImmersion": [_presetImmersion copy] ?: @{},
    };
}

- (void)restoreSnapshot:(NSDictionary *)snapshot {    if (!snapshot) {
        return;
    }
    _applyToPlayback = [snapshot[@"applyToPlayback"] boolValue];
    _hudEnabled = [snapshot[@"hudEnabled"] boolValue];
    _meterStyle = [snapshot[@"meterStyle"] integerValue];
    _hudOpacity = [snapshot[@"hudOpacity"] floatValue];
    _hudPositionX = [snapshot[@"hudPositionX"] floatValue];
    _hudPositionY = [snapshot[@"hudPositionY"] floatValue];
    _teslaEnabled = [snapshot[@"teslaEnabled"] boolValue];
    _cabinEnabled = snapshot[@"cabinEnabled"] ? [snapshot[@"cabinEnabled"] boolValue] : YES;
    _advancedEQEnabled = snapshot[@"advancedEQEnabled"]
        ? [snapshot[@"advancedEQEnabled"] boolValue] : YES;
    [(NSData *)snapshot[@"teslaGains"] getBytes:_teslaGains length:sizeof(_teslaGains)];
    _teslaImmersion = MIN(1.0f, MAX(0.0f, [snapshot[@"teslaImmersion"] floatValue]));
    _teslaBalance = [snapshot[@"teslaBalance"] floatValue];
    _teslaFade = [snapshot[@"teslaFade"] floatValue];
    _teslaPreGainManual = [snapshot[@"teslaPreGainManual"] boolValue];
    _teslaPreGainValue = [snapshot[@"teslaPreGainValue"] floatValue];
    _teslaPresetIndex = [snapshot[@"teslaPresetIndex"] integerValue];
    _teslaPresetName = snapshot[@"teslaPresetName"] ?: @"自定义";
    _teslaSpatialWidth = [snapshot[@"teslaSpatialWidth"] floatValue];
    _teslaCrossfeed = [snapshot[@"teslaCrossfeed"] floatValue];
    _teslaHaasMs = [snapshot[@"teslaHaasMs"] floatValue];
    _teslaReverbWet = [snapshot[@"teslaReverbWet"] floatValue];
    _teslaReverbDecay = [snapshot[@"teslaReverbDecay"] floatValue];
    if (snapshot[@"teslaReverbPreDelayMs"]) {
        _teslaReverbPreDelayMs = [snapshot[@"teslaReverbPreDelayMs"] floatValue];
    }
    if (snapshot[@"teslaReverbDamping"]) {
        _teslaReverbDamping = [snapshot[@"teslaReverbDamping"] floatValue];
    }
    if (snapshot[@"teslaReverbDiffusion"]) {
        _teslaReverbDiffusion = [snapshot[@"teslaReverbDiffusion"] floatValue];
    }
    if (snapshot[@"teslaReverbWidth"]) {
        _teslaReverbWidth = [snapshot[@"teslaReverbWidth"] floatValue];
    }
    if (snapshot[@"teslaCompThresholdDb"]) {
        _teslaCompThresholdDb = [snapshot[@"teslaCompThresholdDb"] floatValue];
        _teslaCompAttackMs = [snapshot[@"teslaCompAttackMs"] floatValue];
        _teslaCompReleaseMs = [snapshot[@"teslaCompReleaseMs"] floatValue];
        _teslaCompMakeupDb = [snapshot[@"teslaCompMakeupDb"] floatValue];
        _teslaCompKneeDb = [snapshot[@"teslaCompKneeDb"] floatValue];
    }
    if (snapshot[@"teslaGateThresholdDb"]) {
        _teslaGateThresholdDb = [snapshot[@"teslaGateThresholdDb"] floatValue];
        _teslaGateAttackMs = [snapshot[@"teslaGateAttackMs"] floatValue];
        _teslaGateReleaseMs = [snapshot[@"teslaGateReleaseMs"] floatValue];
        _teslaDeEsserAmount = [snapshot[@"teslaDeEsserAmount"] floatValue];
        _teslaLoudnessEnabled = [snapshot[@"teslaLoudnessEnabled"] boolValue];
        _teslaLoudnessTargetLufs = [snapshot[@"teslaLoudnessTargetLufs"] floatValue];
        _teslaMultibandEnabled = [snapshot[@"teslaMultibandEnabled"] boolValue];
        _teslaLowThresholdDb = [snapshot[@"teslaLowThresholdDb"] floatValue];
        _teslaLowRatio = [snapshot[@"teslaLowRatio"] floatValue];
        _teslaMidThresholdDb = [snapshot[@"teslaMidThresholdDb"] floatValue];
        _teslaMidRatio = [snapshot[@"teslaMidRatio"] floatValue];
        _teslaHighThresholdDb = [snapshot[@"teslaHighThresholdDb"] floatValue];
        _teslaHighRatio = [snapshot[@"teslaHighRatio"] floatValue];
        _teslaPhaseInvertL = [snapshot[@"teslaPhaseInvertL"] boolValue];
        _teslaPhaseInvertR = [snapshot[@"teslaPhaseInvertR"] boolValue];
        _teslaDelayLMs = [snapshot[@"teslaDelayLMs"] floatValue];
        _teslaDelayRMs = [snapshot[@"teslaDelayRMs"] floatValue];
        _teslaMidSideBalance = [snapshot[@"teslaMidSideBalance"] floatValue];
        _teslaStereoExpandEnabled = [snapshot[@"teslaStereoExpand"] boolValue];
        _advQuickPresetIndex = snapshot[@"advQuickPresetIndex"]
            ? [snapshot[@"advQuickPresetIndex"] integerValue] : -1;
        _advEQQuickPresetIndex = snapshot[@"advEQQuickPresetIndex"]
            ? [snapshot[@"advEQQuickPresetIndex"] integerValue] : -1;
    }
    NSData *qData = snapshot[@"teslaBandQ"];
    if ([qData isKindOfClass:[NSData class]] &&
        qData.length == sizeof(_teslaQ)) {
        [qData getBytes:_teslaQ length:sizeof(_teslaQ)];
    }
    NSData *freqData = snapshot[@"teslaBandFreqFactor"];
    if ([freqData isKindOfClass:[NSData class]] &&
        freqData.length == sizeof(_teslaFreqFactor)) {
        [freqData getBytes:_teslaFreqFactor length:sizeof(_teslaFreqFactor)];
    }
    NSData *typeData = snapshot[@"teslaBandFilterType"];
    if ([typeData isKindOfClass:[NSData class]] &&
        typeData.length == sizeof(_teslaFilterType)) {
        [typeData getBytes:_teslaFilterType length:sizeof(_teslaFilterType)];
    }
    _teslaEarlyReflection = [snapshot[@"teslaEarlyReflection"] floatValue];
    _teslaVirtualBass = [snapshot[@"teslaVirtualBass"] floatValue];
    _teslaHRTF = [snapshot[@"teslaHRTF"] floatValue];
    _teslaCompRatio = [snapshot[@"teslaCompRatio"] floatValue];
    _teslaLimiterCeilingDb = [snapshot[@"teslaLimiterCeilingDb"] floatValue];
    _teslaLimiterHard = [snapshot[@"teslaLimiterHard"] boolValue];
    id immersion = snapshot[@"presetImmersion"];
    _presetImmersion = [immersion isKindOfClass:[NSDictionary class]]
        ? [immersion mutableCopy] : [NSMutableDictionary dictionary];
}

#pragma mark - Configuration export / import

static NSString *const kSFConfigPrefix = @"SFEQ1:";

- (NSString *)exportConfigurationString {
    NSUserDefaults *defaults = [self persistentDefaults];
    NSDictionary *all = [defaults dictionaryRepresentation];
    NSMutableDictionary *settings = [NSMutableDictionary dictionary];
    for (NSString *key in all) {
        if (![key isKindOfClass:[NSString class]] || ![key hasPrefix:@"SF"]) {
            continue;
        }
        id value = all[key];
        if ([NSJSONSerialization isValidJSONObject:@{key: value}]) {
            settings[key] = value;
        }
    }
    NSDictionary *payload = @{
        @"scheme": @"SFEQ",
        @"version": @1,
        @"exportedAt": @([[NSDate date] timeIntervalSince1970]),
        @"settings": settings
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload
                                                   options:0
                                                     error:NULL];
    if (!json) {
        return @"";
    }
    return [kSFConfigPrefix stringByAppendingString:
            [json base64EncodedStringWithOptions:0]];
}

- (BOOL)importConfigurationString:(NSString *)string {
    if (![string isKindOfClass:[NSString class]]) {
        return NO;
    }
    NSString *trimmed = [string stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length <= kSFConfigPrefix.length ||
        ![trimmed.uppercaseString hasPrefix:kSFConfigPrefix]) {
        return NO;
    }
    NSString *base64 = [trimmed substringFromIndex:kSFConfigPrefix.length];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:base64
                                                      options:
                     NSDataBase64DecodingIgnoreUnknownCharacters];
    if (!data || data.length == 0 || data.length > 512 * 1024) {
        return NO;
    }
    id object = [NSJSONSerialization JSONObjectWithData:data
                                                options:0
                                                  error:NULL];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    NSDictionary *payload = object;
    if (![payload[@"scheme"] isEqualToString:@"SFEQ"]) {
        return NO;
    }
    NSDictionary *settings = payload[@"settings"];
    if (![settings isKindOfClass:[NSDictionary class]] || settings.count == 0) {
        return NO;
    }

    NSUserDefaults *defaults = [self persistentDefaults];
    NSDictionary *existing = [defaults dictionaryRepresentation];
    for (NSString *key in existing) {
        if ([key isKindOfClass:[NSString class]] && [key hasPrefix:@"SF"] &&
            !settings[key]) {
            [defaults removeObjectForKey:key];
        }
    }
    for (NSString *key in settings) {
        if (![key isKindOfClass:[NSString class]] || ![key hasPrefix:@"SF"]) {
            continue;
        }
        id value = settings[key];
        if ([value isKindOfClass:[NSString class]] ||
            [value isKindOfClass:[NSNumber class]] ||
            [value isKindOfClass:[NSArray class]] ||
            [value isKindOfClass:[NSDictionary class]]) {
            [defaults setObject:value forKey:key];
        }
    }
    if ([defaults integerForKey:@"SFSchemaVersion"] == 0) {
        [defaults setInteger:1 forKey:@"SFSchemaVersion"];
    }
    [defaults synchronize];
    [self resetLocalValues];
    [self load];
    [self save];
    return YES;
}

@end
