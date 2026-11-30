//
//  SFAVPlayerProcessor.m
//  AudioRecorderSoundEffects
//

#import "SFAVPlayerProcessor.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>
#import <stdlib.h>
#import <mach/mach_time.h>
#import "SFEffectSettings.h"
#import "SFDouyinProcessor.h"
#import "SFMaxDSP.h"
#import "SFLog.h"

#define SF_AV_MAX_STATES 4
#define SF_AV_MAX_CHANNELS 8
#define SF_AV_MAX_FRAMES 32768
#define SF_AV_MAX_SR 96000.0f
#define SF_AV_EQ_BANDS 10
#define SF_AV_COMB 4
#define SF_AV_ALLPASS 2
#define SF_AV_TIMEOUT_US 50000ULL

typedef struct {
    float b0, b1, b2, a1, a2;
} SF_AVBiquad;

typedef struct {
    float x1, x2, y1, y2;
} SF_AVBiquadState;

typedef struct {
    int eqEnabled;
    SF_AVBiquad eq[SF_AV_EQ_BANDS];
    float eqGain;
    int delayEnabled;
    float delayTime, delayWet, delayFeedback, delayLPAlpha;
    int reverbEnabled;
    float reverbWet, reverbGain;
    float combFeedback[SF_AV_MAX_CHANNELS][SF_AV_COMB];
    float balanceL, balanceR;
    int maxEnabled;
    SFMaxDSPParams maxParams;
    int maxLimiter;
    int anyEffect;
} SF_AVParams;

typedef struct {
    int apply;
    int eqEnabled;
    float eqGains[SF_AV_EQ_BANDS];
    float eqGlobal;
    int reverbEnabled;
    float reverb[6];
    int delayEnabled;
    float delay[4];
    float balance;
    int maxEnabled;
    float maxSub, maxBass, maxPresence, maxAir, maxExciter, maxWidth;
    float maxThreshold, maxRatio, maxAttack, maxRelease, maxOutput;
    int maxCompressor;
    int maxLimiter;
} SF_AVConfig;

typedef struct {
    MTAudioProcessingTapRef tap;
    double sampleRate;
    UInt32 channels;
    UInt32 maxFrames;

    float *scratch;
    float **planes;
    SF_AVBiquadState eqState[SF_AV_MAX_CHANNELS][SF_AV_EQ_BANDS];

    SF_AVParams params[2];
    volatile int paramBank;

    float *delayBuffer[SF_AV_MAX_CHANNELS];
    UInt32 delayCapacity;
    UInt32 delayWrite;
    float delayLP[SF_AV_MAX_CHANNELS];
    float exciterLP[SF_AV_MAX_CHANNELS];
    SFMaxDSPState maxState;

    float *combBuffer[SF_AV_MAX_CHANNELS][SF_AV_COMB];
    UInt32 combLength[SF_AV_MAX_CHANNELS][SF_AV_COMB];
    UInt32 combIndex[SF_AV_MAX_CHANNELS][SF_AV_COMB];
    float combLP[SF_AV_MAX_CHANNELS][SF_AV_COMB];

    float *apBuffer[SF_AV_MAX_CHANNELS][SF_AV_ALLPASS];
    UInt32 apLength[SF_AV_MAX_CHANNELS][SF_AV_ALLPASS];
    UInt32 apIndex[SF_AV_MAX_CHANNELS][SF_AV_ALLPASS];

    volatile int prepared;
    volatile int formatOK;
    volatile int realtimeOn;
    volatile int lastRealtimeOn;
    volatile int permanent;
    volatile int grayFrames;
    volatile int reason;
    volatile uint64_t processed;
    volatile uint64_t bypassed;
} SF_AVState;

static SF_AVState *gAVStates[SF_AV_MAX_STATES];
static SF_AVConfig gAVConfig;
static mach_timebase_info_data_t gAVTimebase;

static IMP gOriginalSetAudioMix;
static IMP gOriginalReplaceCurrentItem;
static IMP gOriginalInitWithAsset;
static IMP gOriginalInitWithURL;
static IMP gOriginalInitWithAssetKeys;
static IMP gOriginalSetAsset;
static IMP gOriginalPlay;
static IMP gOriginalPlayImmediately;
static IMP gOriginalSetRate;

// Diagnostics used by +statusText / +noStateDiagnostic.
static volatile int gAVPlayerHookHits;
static volatile int gAVInstallAttempts;
static volatile int gAVLastInstallStatus; // 0 none, 1 installed, 2 no audio track, 3 tap failed

static const float SF_AVCombMs[SF_AV_MAX_CHANNELS][SF_AV_COMB] = {
    {29.7f, 37.1f, 41.1f, 43.7f},
    {32.2f, 39.6f, 44.0f, 46.9f},
    {29.7f, 37.1f, 41.1f, 43.7f},
    {32.2f, 39.6f, 44.0f, 46.9f},
    {29.7f, 37.1f, 41.1f, 43.7f},
    {32.2f, 39.6f, 44.0f, 46.9f},
    {29.7f, 37.1f, 41.1f, 43.7f},
    {32.2f, 39.6f, 44.0f, 46.9f}
};

static const float SF_AVAllpassMs[SF_AV_MAX_CHANNELS][SF_AV_ALLPASS] = {
    {5.0f, 1.7f}, {5.3f, 1.9f}, {5.0f, 1.7f}, {5.3f, 1.9f},
    {5.0f, 1.7f}, {5.3f, 1.9f}, {5.0f, 1.7f}, {5.3f, 1.9f}
};

static void SF_AVLoadConfig(void) {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    gAVConfig.apply = settings.applyToPlayback ? 1 : 0;
    gAVConfig.eqEnabled = [settings effectiveEQEnabled] ? 1 : 0;
    gAVConfig.eqGlobal = [settings effectiveEQGlobalGain];
    for (int i = 0; i < SF_AV_EQ_BANDS; i++) {
        gAVConfig.eqGains[i] = [settings effectiveEQGainAtIndex:(NSUInteger)i];
    }
    float reverbValues[6] = {0};
    BOOL reverbEnabled = NO;
    [settings getEffectiveReverbValues:reverbValues enabled:&reverbEnabled];
    gAVConfig.reverbEnabled = reverbEnabled ? 1 : 0;
    for (int i = 0; i < 6; i++) {
        gAVConfig.reverb[i] = reverbValues[i];
    }
    float delayValues[4] = {0};
    BOOL delayEnabled = NO;
    [settings getEffectiveDelayValues:delayValues enabled:&delayEnabled];
    gAVConfig.delayEnabled = delayEnabled ? 1 : 0;
    for (int i = 0; i < 4; i++) {
        gAVConfig.delay[i] = delayValues[i];
    }
    gAVConfig.balance = [settings effectiveBalance];
    gAVConfig.maxEnabled = settings.maxEnabled ? 1 : 0;
    gAVConfig.maxSub = settings.maxSub;
    gAVConfig.maxBass = settings.maxBass;
    gAVConfig.maxPresence = settings.maxPresence;
    gAVConfig.maxAir = settings.maxAir;
    gAVConfig.maxExciter = settings.maxExciter;
    gAVConfig.maxWidth = settings.maxWidth;
    gAVConfig.maxThreshold = settings.maxThreshold;
    gAVConfig.maxRatio = settings.maxRatio;
    gAVConfig.maxAttack = settings.maxAttack;
    gAVConfig.maxRelease = settings.maxRelease;
    gAVConfig.maxOutput = settings.maxOutput;
    gAVConfig.maxCompressor = settings.maxCompressor ? 1 : 0;
    gAVConfig.maxLimiter = (gAVConfig.maxEnabled && settings.maxLimiter) ? 1 : 0;
}

static float SF_AVClamp(float value, float low, float high) {
    if (value < low) return low;
    if (value > high) return high;
    return value;
}

static inline float SF_AVSoftLimit(float value) {
    const float threshold = 0.95f;
    float magnitude = fabsf(value);
    if (magnitude <= threshold) {
        return value;
    }
    float over = (magnitude - threshold) / (1.0f - threshold);
    float limited = threshold + (1.0f - threshold) * tanhf(over);
    return value < 0.0f ? -limited : limited;
}

static void SF_AVPeaking(float sampleRate, float frequency, float gainDB,
                         float q, SF_AVBiquad *coeff) {
    if (frequency <= 20.0f || frequency >= sampleRate * 0.49f || fabsf(gainDB) < 0.01f) {
        coeff->b0 = 1; coeff->b1 = 0; coeff->b2 = 0; coeff->a1 = 0; coeff->a2 = 0;
        return;
    }
    float A = powf(10.0f, gainDB / 40.0f);
    float w0 = 2.0f * (float)M_PI * frequency / sampleRate;
    float cosw = cosf(w0);
    float alpha = sinf(w0) / (2.0f * q);
    float a0 = 1.0f + alpha / A;
    coeff->b0 = (1.0f + alpha * A) / a0;
    coeff->b1 = (-2.0f * cosw) / a0;
    coeff->b2 = (1.0f - alpha * A) / a0;
    coeff->a1 = (-2.0f * cosw) / a0;
    coeff->a2 = (1.0f - alpha / A) / a0;
}

static void SF_AVComputeParams(SF_AVState *state, int bank) {
    SF_AVParams *p = &state->params[bank];
    memset(p, 0, sizeof(*p));
    p->eqEnabled = gAVConfig.eqEnabled;
    p->eqGain = gAVConfig.eqEnabled ? powf(10.0f, gAVConfig.eqGlobal / 20.0f) : 1.0f;
    for (int i = 0; i < SF_AV_EQ_BANDS; i++) {
        SF_AVPeaking((float)state->sampleRate, kSFEQBandFrequencies[i],
                     gAVConfig.eqEnabled ? gAVConfig.eqGains[i] : 0.0f,
                     0.667f, &p->eq[i]);
    }
    p->delayEnabled = gAVConfig.delayEnabled;
    p->delayWet = gAVConfig.delayEnabled ? SF_AVClamp(gAVConfig.delay[0] / 100.0f, 0, 1) : 0;
    p->delayTime = SF_AVClamp(gAVConfig.delay[1], 0, 2);
    p->delayFeedback = SF_AVClamp(gAVConfig.delay[2] / 100.0f, -0.95f, 0.95f);
    float cutoff = SF_AVClamp(gAVConfig.delay[3], 10.0f, (float)state->sampleRate * 0.49f);
    p->delayLPAlpha = SF_AVClamp(expf(-2.0f * (float)M_PI * cutoff / (float)state->sampleRate),
                                 0, 0.9999f);
    p->reverbEnabled = gAVConfig.reverbEnabled;
    p->reverbWet = gAVConfig.reverbEnabled ? SF_AVClamp(gAVConfig.reverb[0] / 100.0f, 0, 1) : 0;
    p->reverbGain = powf(10.0f, gAVConfig.reverb[1] / 20.0f);
    float decay = SF_AVClamp((gAVConfig.reverb[4] + gAVConfig.reverb[5]) * 0.5f, 0.05f, 20.0f);
    for (UInt32 c = 0; c < state->channels && c < SF_AV_MAX_CHANNELS; c++) {
        for (int k = 0; k < SF_AV_COMB; k++) {
            float seconds = (float)state->combLength[c][k] / (float)state->sampleRate;
            float feedback = powf(10.0f, -3.0f * seconds / decay);
            p->combFeedback[c][k] = SF_AVClamp(feedback, 0, 0.95f);
        }
    }
    p->anyEffect = (gAVConfig.eqEnabled || gAVConfig.reverbEnabled || gAVConfig.delayEnabled ||
                    fabsf(gAVConfig.balance) > 0.001f ||
                    gAVConfig.maxEnabled) && gAVConfig.apply;
    float balance = SF_AVClamp(gAVConfig.balance, -1.0f, 1.0f);
    p->balanceL = balance > 0.0f ? 1.0f - balance : 1.0f;
    p->balanceR = balance < 0.0f ? 1.0f + balance : 1.0f;
    p->maxEnabled = gAVConfig.maxEnabled;
    if (p->maxEnabled) {
        SFMaxDSPBuild(&p->maxParams, (float)state->sampleRate,
                      gAVConfig.maxSub, gAVConfig.maxBass, gAVConfig.maxPresence,
                      gAVConfig.maxAir, gAVConfig.maxExciter, gAVConfig.maxWidth,
                      gAVConfig.maxThreshold, gAVConfig.maxRatio, gAVConfig.maxAttack,
                      gAVConfig.maxRelease, gAVConfig.maxOutput,
                      gAVConfig.maxCompressor);
    } else {
        memset(&p->maxParams, 0, sizeof(p->maxParams));
    }
    p->maxLimiter = gAVConfig.maxLimiter;
    __atomic_store_n(&state->paramBank, bank, __ATOMIC_RELEASE);
}

static void SF_AVResetRuntime(SF_AVState *state) {
    memset(state->eqState, 0, sizeof(state->eqState));
    memset(state->delayLP, 0, sizeof(state->delayLP));
    memset(state->exciterLP, 0, sizeof(state->exciterLP));
    state->delayWrite = 0;
    for (UInt32 c = 0; c < SF_AV_MAX_CHANNELS; c++) {
        for (int k = 0; k < SF_AV_COMB; k++) {
            state->combIndex[c][k] = 0;
            state->combLP[c][k] = 0;
        }
        for (int a = 0; a < SF_AV_ALLPASS; a++) {
            state->apIndex[c][a] = 0;
        }
    }
}

static SF_AVState *SF_AVCreateState(void) {
    SF_AVState *state = calloc(1, sizeof(SF_AVState));
    if (!state) return NULL;
    state->sampleRate = SF_AV_MAX_SR;
    state->channels = SF_AV_MAX_CHANNELS;
    state->maxFrames = SF_AV_MAX_FRAMES;
    state->delayCapacity = (UInt32)(SF_AV_MAX_SR * 2.05f) + 4;
    size_t scratchCount = (size_t)state->maxFrames * SF_AV_MAX_CHANNELS;
    state->scratch = calloc(scratchCount, sizeof(float));
    state->planes = calloc(SF_AV_MAX_CHANNELS, sizeof(float *));
    if (!state->scratch || !state->planes) {
        free(state->scratch); free(state->planes); free(state);
        return NULL;
    }
    for (UInt32 c = 0; c < SF_AV_MAX_CHANNELS; c++) {
        state->planes[c] = state->scratch + (size_t)c * state->maxFrames;
        state->delayBuffer[c] = calloc(state->delayCapacity, sizeof(float));
        for (int k = 0; k < SF_AV_COMB; k++) {
            UInt32 len = (UInt32)(SF_AVCombMs[c][k] * SF_AV_MAX_SR / 1000.0f);
            state->combLength[c][k] = len < 1 ? 1 : len;
            state->combBuffer[c][k] = calloc(state->combLength[c][k], sizeof(float));
        }
        for (int a = 0; a < SF_AV_ALLPASS; a++) {
            UInt32 len = (UInt32)(SF_AVAllpassMs[c][a] * SF_AV_MAX_SR / 1000.0f);
            state->apLength[c][a] = len < 1 ? 1 : len;
            state->apBuffer[c][a] = calloc(state->apLength[c][a], sizeof(float));
        }
    }
    for (int i = 0; i < SF_AV_MAX_STATES; i++) {
        SF_AVState *expected = NULL;
        if (__atomic_compare_exchange_n(&gAVStates[i], &expected, state, false,
                                        __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
            return state;
        }
    }
    free(state);
    return NULL;
}

static void SF_AVDestroyState(SF_AVState *state) {
    if (!state) return;
    for (int i = 0; i < SF_AV_MAX_STATES; i++) {
        SF_AVState *expected = state;
        __atomic_compare_exchange_n(&gAVStates[i], &expected, NULL, false,
                                    __ATOMIC_RELEASE, __ATOMIC_ACQUIRE);
    }
    free(state->scratch);
    free(state->planes);
    for (UInt32 c = 0; c < SF_AV_MAX_CHANNELS; c++) {
        free(state->delayBuffer[c]);
        for (int k = 0; k < SF_AV_COMB; k++) free(state->combBuffer[c][k]);
        for (int a = 0; a < SF_AV_ALLPASS; a++) free(state->apBuffer[c][a]);
    }
    free(state);
}

static uint64_t SF_AVNowMicros(void) {
    uint64_t ticks = mach_absolute_time();
    if (gAVTimebase.denom == 0) return 0;
    return (uint64_t)((double)ticks * gAVTimebase.numer / gAVTimebase.denom / 1000.0);
}

static inline float SF_AVBiquadStep(SF_AVBiquadState *s, const SF_AVBiquad *c, float x) {
    float y = c->b0 * x + c->b1 * s->x1 + c->b2 * s->x2 - c->a1 * s->y1 - c->a2 * s->y2;
    s->x2 = s->x1; s->x1 = x; s->y2 = s->y1; s->y1 = y;
    return y;
}

static void SF_AVFail(SF_AVState *state, int reason) {
    __atomic_store_n(&state->permanent, 1, __ATOMIC_RELEASE);
    __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&state->grayFrames, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&state->reason, reason, __ATOMIC_RELEASE);
}

static BOOL SF_AVProcessPlanar(SF_AVState *state, float **planes, UInt32 frames) {
    int bank = __atomic_load_n(&state->paramBank, __ATOMIC_ACQUIRE);
    const SF_AVParams *p = &state->params[bank];
    int gray = __atomic_load_n(&state->grayFrames, __ATOMIC_ACQUIRE);
    BOOL validate = gray > 0;

    if (p->eqEnabled) {
        for (UInt32 c = 0; c < state->channels; c++) {
            SF_AVBiquadState *b = state->eqState[c];
            for (UInt32 i = 0; i < frames; i++) {
                float v = planes[c][i];
                for (int k = 0; k < SF_AV_EQ_BANDS; k++) v = SF_AVBiquadStep(&b[k], &p->eq[k], v);
                planes[c][i] = v * p->eqGain;
            }
        }
    }
    if (p->reverbEnabled && p->reverbWet > 0) {
        for (UInt32 c = 0; c < state->channels; c++) {
            for (UInt32 i = 0; i < frames; i++) {
                float input = planes[c][i];
                float sum = 0;
                for (int k = 0; k < SF_AV_COMB; k++) {
                    UInt32 idx = state->combIndex[c][k];
                    float delayed = state->combBuffer[c][k][idx];
                    state->combLP[c][k] = delayed * 0.75f + state->combLP[c][k] * 0.25f;
                    state->combBuffer[c][k][idx] = input + state->combLP[c][k] * p->combFeedback[c][k];
                    idx++; if (idx >= state->combLength[c][k]) idx = 0;
                    state->combIndex[c][k] = idx;
                    sum += delayed;
                }
                float value = sum * 0.25f;
                for (int a = 0; a < SF_AV_ALLPASS; a++) {
                    UInt32 idx = state->apIndex[c][a];
                    float buffered = state->apBuffer[c][a][idx];
                    float out = -value + buffered;
                    state->apBuffer[c][a][idx] = value + buffered * 0.5f;
                    idx++; if (idx >= state->apLength[c][a]) idx = 0;
                    state->apIndex[c][a] = idx;
                    value = out;
                }
                value *= p->reverbGain;
                planes[c][i] = input * (1.0f - p->reverbWet) + value * p->reverbWet;
            }
        }
    }
    if (p->delayEnabled && p->delayWet > 0) {
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < state->channels; c++) {
                UInt32 delaySamples = (UInt32)(p->delayTime * state->sampleRate);
                if (delaySamples < 1) delaySamples = 1;
                if (delaySamples >= state->delayCapacity) delaySamples = state->delayCapacity - 1;
                UInt32 read = (state->delayWrite + state->delayCapacity - delaySamples) %
                              state->delayCapacity;
                float delayed = state->delayBuffer[c][read];
                state->delayLP[c] = delayed * (1.0f - p->delayLPAlpha) +
                                    state->delayLP[c] * p->delayLPAlpha;
                state->delayBuffer[c][state->delayWrite] =
                    planes[c][i] + state->delayLP[c] * p->delayFeedback;
                planes[c][i] = planes[c][i] * (1.0f - p->delayWet) + delayed * p->delayWet;
            }
            state->delayWrite++;
            if (state->delayWrite >= state->delayCapacity) state->delayWrite = 0;
        }
    }

    if (p->maxEnabled) {
        SFMaxDSPProcess(&state->maxState, &p->maxParams, planes, frames,
                        state->channels, 1);
    }

    if (p->balanceL != 1.0f || p->balanceR != 1.0f) {
        UInt32 stereo = MIN(state->channels, (UInt32)2);
        for (UInt32 c = 0; c < stereo; c++) {
            float gain = (c == 0) ? p->balanceL : p->balanceR;
            for (UInt32 i = 0; i < frames; i++) {
                planes[c][i] *= gain;
            }
        }
    }

    if (p->maxEnabled && p->maxLimiter) {
        for (UInt32 c = 0; c < state->channels; c++) {
            for (UInt32 i = 0; i < frames; i++) {
                planes[c][i] = SF_AVSoftLimit(planes[c][i]);
            }
        }
    }

    if (validate) {
        for (UInt32 c = 0; c < state->channels; c++) {
            for (UInt32 i = 0; i < frames; i++) {
                float v = planes[c][i];
                if (!isfinite(v) || fabsf(v) > 4.0f) {
                    SF_AVFail(state, 7);
                    return NO;
                }
            }
        }
        int remaining = gray - (int)frames;
        __atomic_store_n(&state->grayFrames, remaining > 0 ? remaining : 0, __ATOMIC_RELEASE);
    }
    __atomic_add_fetch(&gSFAppliedFrames, frames, __ATOMIC_RELAXED);
    return YES;
}

// MARK: - Tap callbacks

static void SF_AVTapInit(MTAudioProcessingTapRef tap, void *clientInfo, void **tapStorageOut) {
    *tapStorageOut = clientInfo;
}

static void SF_AVTapFinalize(MTAudioProcessingTapRef tap) {
    SF_AVState *state = (SF_AVState *)MTAudioProcessingTapGetStorage(tap);
    SF_AVDestroyState(state);
}

static void SF_AVTapPrepare(MTAudioProcessingTapRef tap, CMItemCount maxFrames,
                            const AudioStreamBasicDescription *format) {
    SF_AVState *state = (SF_AVState *)MTAudioProcessingTapGetStorage(tap);
    if (!state || !format) return;
    BOOL planarFloat = (format->mFormatID == kAudioFormatLinearPCM) &&
                       (format->mFormatFlags & kAudioFormatFlagIsFloat) &&
                       (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved) &&
                       format->mBitsPerChannel == 32 &&
                       format->mChannelsPerFrame >= 1 &&
                       format->mChannelsPerFrame <= SF_AV_MAX_CHANNELS &&
                       format->mSampleRate >= 8000.0 &&
                       format->mSampleRate <= SF_AV_MAX_SR;
    __atomic_store_n(&state->formatOK, planarFloat ? 1 : 0, __ATOMIC_RELEASE);
    if (!planarFloat) {
        __atomic_store_n(&state->reason, 2, __ATOMIC_RELEASE);
        __atomic_store_n(&state->prepared, 1, __ATOMIC_RELEASE);
        return;
    }
    state->sampleRate = format->mSampleRate;
    state->channels = format->mChannelsPerFrame;
    for (UInt32 c = 0; c < state->channels; c++) {
        for (int k = 0; k < SF_AV_COMB; k++) {
            UInt32 len = (UInt32)(SF_AVCombMs[c][k] * state->sampleRate / 1000.0f);
            if (len < 1) len = 1;
            if (len > state->combLength[c][k]) len = state->combLength[c][k];
            state->combLength[c][k] = len;
        }
        for (int a = 0; a < SF_AV_ALLPASS; a++) {
            UInt32 len = (UInt32)(SF_AVAllpassMs[c][a] * state->sampleRate / 1000.0f);
            if (len < 1) len = 1;
            if (len > state->apLength[c][a]) len = state->apLength[c][a];
            state->apLength[c][a] = len;
        }
    }
    SF_AVResetRuntime(state);
    SF_AVComputeParams(state, 0);
    BOOL on = gAVConfig.apply && state->params[0].anyEffect && !state->permanent;
    BOOL previous = state->lastRealtimeOn;
    __atomic_store_n(&state->realtimeOn, on ? 1 : 0, __ATOMIC_RELEASE);
    state->lastRealtimeOn = on;
    if (on && !previous) {
        __atomic_store_n(&state->grayFrames, (int)(state->sampleRate * 1.0), __ATOMIC_RELEASE);
    }
    __atomic_store_n(&state->prepared, 1, __ATOMIC_RELEASE);
}

static void SF_AVTapUnprepare(MTAudioProcessingTapRef tap) {
    SF_AVState *state = (SF_AVState *)MTAudioProcessingTapGetStorage(tap);
    if (state) __atomic_store_n(&state->prepared, 0, __ATOMIC_RELEASE);
}

static void SF_AVTapProcess(MTAudioProcessingTapRef tap, CMItemCount numberFrames,
                            MTAudioProcessingTapFlags flags, AudioBufferList *bufferListInOut,
                            CMItemCount *numberFramesOut, MTAudioProcessingTapFlags *flagsOut) {
    OSStatus status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut,
                                                         flagsOut, NULL, numberFramesOut);
    if (status != noErr) return;
    if (SFDouyinIsActive()) return;
    SF_AVState *state = (SF_AVState *)MTAudioProcessingTapGetStorage(tap);
    if (!state || !__atomic_load_n(&state->prepared, __ATOMIC_ACQUIRE) ||
        !__atomic_load_n(&state->formatOK, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE) ||
        !__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) {
        return;
    }
    UInt32 frames = (UInt32)(numberFramesOut ? *numberFramesOut : numberFrames);
    if (frames == 0 || frames > state->maxFrames) {
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }
    if (bufferListInOut->mNumberBuffers < state->channels) return;
    for (UInt32 c = 0; c < state->channels; c++) {
        if (!bufferListInOut->mBuffers[c].mData) return;
        memcpy(state->planes[c], bufferListInOut->mBuffers[c].mData, frames * sizeof(float));
    }
    uint64_t started = SF_AVNowMicros();
    if (!SF_AVProcessPlanar(state, state->planes, frames)) return;
    uint64_t elapsed = SF_AVNowMicros() - started;
    if (elapsed > SF_AV_TIMEOUT_US) {
        SF_AVFail(state, 9);
        return;
    }
    for (UInt32 c = 0; c < state->channels; c++) {
        memcpy(bufferListInOut->mBuffers[c].mData, state->planes[c], frames * sizeof(float));
    }
    __atomic_add_fetch(&state->processed, 1, __ATOMIC_RELAXED);
}

// MARK: - AVPlayerItem / AVPlayer hooks

@interface AVPlayerItem (SFHooks)
- (instancetype)sf_initWithAsset:(AVAsset *)asset;
- (instancetype)sf_initWithURL:(NSURL *)URL;
- (instancetype)sf_initWithAsset:(AVAsset *)asset
       automaticallyLoadedAssetKeys:(NSArray<NSString *> *)keys;
- (void)sf_setAsset:(AVAsset *)asset;
- (void)sf_setAudioMix:(AVAudioMix *)mix;
- (AVAudioMix *)sf_mixByMergingTap:(MTAudioProcessingTapRef)tap existing:(AVAudioMix *)existing;
@end

@interface AVPlayer (SFHooks)
- (void)sf_replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item;
- (void)sf_play;
- (void)sf_playImmediatelyAtRate:(float)rate;
- (void)sf_setRate:(float)rate;
@end

static const void *SFAVTapKey = &SFAVTapKey;

@implementation AVPlayerItem (SFHooks)
- (instancetype)sf_initWithAsset:(AVAsset *)asset {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    id item = [self sf_initWithAsset:asset];
    if (item) {
        [SFAVPlayerProcessor ensureTapForItem:item attempts:50];
    }
    return item;
}

- (instancetype)sf_initWithURL:(NSURL *)URL {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    id item = [self sf_initWithURL:URL];
    if (item) {
        [SFAVPlayerProcessor ensureTapForItem:item attempts:50];
    }
    return item;
}

- (instancetype)sf_initWithAsset:(AVAsset *)asset
       automaticallyLoadedAssetKeys:(NSArray<NSString *> *)keys {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    id item = [self sf_initWithAsset:asset automaticallyLoadedAssetKeys:keys];
    if (item) {
        [SFAVPlayerProcessor ensureTapForItem:item attempts:50];
    }
    return item;
}

- (void)sf_setAsset:(AVAsset *)asset {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    ((void (*)(id, SEL, AVAsset *))gOriginalSetAsset)(self, @selector(setAsset:), asset);
    [SFAVPlayerProcessor ensureTapForItem:self attempts:50];
}

- (void)sf_setAudioMix:(AVAudioMix *)mix {
    MTAudioProcessingTapRef tap = (__bridge MTAudioProcessingTapRef)objc_getAssociatedObject(self, SFAVTapKey);
    if (tap) {
        mix = [self sf_mixByMergingTap:tap existing:mix];
    }
    ((void (*)(id, SEL, AVAudioMix *))gOriginalSetAudioMix)(self, @selector(setAudioMix:), mix);
}

- (AVAudioMix *)sf_mixByMergingTap:(MTAudioProcessingTapRef)tap existing:(AVAudioMix *)existing {
    AVMutableAudioMix *mix = nil;
    if ([existing isKindOfClass:[AVMutableAudioMix class]]) {
        mix = [existing mutableCopy];
    } else if (existing) {
        mix = [AVMutableAudioMix audioMix];
        mix.inputParameters = existing.inputParameters;
    } else {
        mix = [AVMutableAudioMix audioMix];
    }
    NSMutableArray<AVMutableAudioMixInputParameters *> *parameters =
        [NSMutableArray arrayWithArray:mix.inputParameters ?: @[]];
    NSMutableSet<NSNumber *> *trackIDs = [NSMutableSet set];
    for (AVMutableAudioMixInputParameters *p in parameters) {
        if (p.trackID) [trackIDs addObject:@(p.trackID)];
    }
    for (AVAssetTrack *track in [self.asset tracksWithMediaType:AVMediaTypeAudio]) {
        BOOL attached = NO;
        for (AVMutableAudioMixInputParameters *p in parameters) {
            if (p.trackID == track.trackID) {
                if ([p isKindOfClass:[AVMutableAudioMixInputParameters class]]) {
                    p.audioTapProcessor = tap;
                } else {
                    NSUInteger index = [parameters indexOfObject:p];
                    AVMutableAudioMixInputParameters *replacement =
                        [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
                    replacement.audioTapProcessor = tap;
                    [parameters replaceObjectAtIndex:index withObject:replacement];
                }
                attached = YES;
                break;
            }
        }
        if (!attached) {
            AVMutableAudioMixInputParameters *p =
                [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
            p.audioTapProcessor = tap;
            [parameters addObject:p];
        }
        [trackIDs addObject:@(track.trackID)];
    }
    mix.inputParameters = parameters;
    return mix;
}
@end

@implementation AVPlayer (SFHooks)
- (void)sf_replaceCurrentItemWithPlayerItem:(AVPlayerItem *)item {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    ((void (*)(id, SEL, AVPlayerItem *))gOriginalReplaceCurrentItem)(self,
        @selector(replaceCurrentItemWithPlayerItem:), item);
    if (item) {
        [SFAVPlayerProcessor ensureTapForItem:item attempts:50];
    }
}

- (void)sf_play {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    ((void (*)(id, SEL))gOriginalPlay)(self, @selector(play));
    [SFAVPlayerProcessor kickEnsureForPlayer:self];
}

- (void)sf_playImmediatelyAtRate:(float)rate {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    ((void (*)(id, SEL, float))gOriginalPlayImmediately)(self,
        @selector(playImmediatelyAtRate:), rate);
    [SFAVPlayerProcessor kickEnsureForPlayer:self];
}

- (void)sf_setRate:(float)rate {
    __atomic_add_fetch(&gAVPlayerHookHits, 1, __ATOMIC_RELAXED);
    ((void (*)(id, SEL, float))gOriginalSetRate)(self, @selector(setRate:), rate);
    if (rate > 0.0f) {
        [SFAVPlayerProcessor kickEnsureForPlayer:self];
    }
}
@end

@implementation SFAVPlayerProcessor

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mach_timebase_info(&gAVTimebase);
        SF_AVLoadConfig();
        Method initAsset = class_getInstanceMethod([AVPlayerItem class], @selector(initWithAsset:));
        Method sfInitAsset = class_getInstanceMethod([AVPlayerItem class], @selector(sf_initWithAsset:));
        if (initAsset && sfInitAsset) {
            gOriginalInitWithAsset = method_getImplementation(initAsset);
            method_exchangeImplementations(initAsset, sfInitAsset);
        }
        Method setMix = class_getInstanceMethod([AVPlayerItem class], @selector(setAudioMix:));
        Method sfSetMix = class_getInstanceMethod([AVPlayerItem class], @selector(sf_setAudioMix:));
        if (setMix && sfSetMix) {
            gOriginalSetAudioMix = method_getImplementation(setMix);
            method_exchangeImplementations(setMix, sfSetMix);
        }
        Method replace = class_getInstanceMethod([AVPlayer class],
                                                 @selector(replaceCurrentItemWithPlayerItem:));
        Method sfReplace = class_getInstanceMethod([AVPlayer class],
                                                   @selector(sf_replaceCurrentItemWithPlayerItem:));
        if (replace && sfReplace) {
            gOriginalReplaceCurrentItem = method_getImplementation(replace);
            method_exchangeImplementations(replace, sfReplace);
        }

        Method initURL = class_getInstanceMethod([AVPlayerItem class],
                                                 @selector(initWithURL:));
        Method sfInitURL = class_getInstanceMethod([AVPlayerItem class],
                                                   @selector(sf_initWithURL:));
        if (initURL && sfInitURL) {
            gOriginalInitWithURL = method_getImplementation(initURL);
            method_exchangeImplementations(initURL, sfInitURL);
        }

        Method initKeys = class_getInstanceMethod(
            [AVPlayerItem class], @selector(initWithAsset:automaticallyLoadedAssetKeys:));
        Method sfInitKeys = class_getInstanceMethod(
            [AVPlayerItem class], @selector(sf_initWithAsset:automaticallyLoadedAssetKeys:));
        if (initKeys && sfInitKeys) {
            gOriginalInitWithAssetKeys = method_getImplementation(initKeys);
            method_exchangeImplementations(initKeys, sfInitKeys);
        }

        Method setAsset = class_getInstanceMethod([AVPlayerItem class], @selector(setAsset:));
        Method sfSetAsset = class_getInstanceMethod([AVPlayerItem class], @selector(sf_setAsset:));
        if (setAsset && sfSetAsset) {
            gOriginalSetAsset = method_getImplementation(setAsset);
            method_exchangeImplementations(setAsset, sfSetAsset);
        }

        Method play = class_getInstanceMethod([AVPlayer class], @selector(play));
        Method sfPlay = class_getInstanceMethod([AVPlayer class], @selector(sf_play));
        if (play && sfPlay) {
            gOriginalPlay = method_getImplementation(play);
            method_exchangeImplementations(play, sfPlay);
        }

        Method playNow = class_getInstanceMethod([AVPlayer class],
                                                 @selector(playImmediatelyAtRate:));
        Method sfPlayNow = class_getInstanceMethod([AVPlayer class],
                                                   @selector(sf_playImmediatelyAtRate:));
        if (playNow && sfPlayNow) {
            gOriginalPlayImmediately = method_getImplementation(playNow);
            method_exchangeImplementations(playNow, sfPlayNow);
        }

        Method setRate = class_getInstanceMethod([AVPlayer class], @selector(setRate:));
        Method sfSetRate = class_getInstanceMethod([AVPlayer class], @selector(sf_setRate:));
        if (setRate && sfSetRate) {
            gOriginalSetRate = method_getImplementation(setRate);
            method_exchangeImplementations(setRate, sfSetRate);
        }

        SFLog(@"AVPlayer tap hooks installed initAsset=%p initURL=%p initKeys=%p "
              @"setAsset=%p setMix=%p replace=%p play=%p playNow=%p setRate=%p",
              gOriginalInitWithAsset, gOriginalInitWithURL, gOriginalInitWithAssetKeys,
              gOriginalSetAsset, gOriginalSetAudioMix, gOriginalReplaceCurrentItem,
              gOriginalPlay, gOriginalPlayImmediately, gOriginalSetRate);
    });
}

+ (void)kickEnsureForPlayer:(AVPlayer *)player {
    if (!player) return;
    AVPlayerItem *item = player.currentItem;
    if (item) {
        [self ensureTapForItem:item attempts:50];
        return;
    }
    [self kickEnsureForPlayer:player attempts:12];
}

+ (void)kickEnsureForPlayer:(AVPlayer *)player attempts:(NSInteger)attempts {
    if (!player || attempts <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        AVPlayerItem *item = player.currentItem;
        if (item) {
            [self ensureTapForItem:item attempts:50];
        } else {
            [self kickEnsureForPlayer:player attempts:attempts - 1];
        }
    });
}

+ (void)ensureTapForItem:(AVPlayerItem *)item attempts:(NSInteger)attempts {
    __atomic_add_fetch(&gAVInstallAttempts, 1, __ATOMIC_RELAXED);
    if (!item) return;
    if (objc_getAssociatedObject(item, SFAVTapKey)) {
        __atomic_store_n(&gAVLastInstallStatus, 1, __ATOMIC_RELEASE);
        return;
    }
    NSArray<AVAssetTrack *> *tracks = nil;
    @try {
        tracks = [item.asset tracksWithMediaType:AVMediaTypeAudio];
    } @catch (__unused NSException *e) {
        tracks = nil;
    }
    if (tracks.count == 0) {
        NSMutableArray<AVAssetTrack *> *fromItems = [NSMutableArray array];
        for (AVPlayerItemTrack *itemTrack in item.tracks) {
            AVAssetTrack *assetTrack = itemTrack.assetTrack;
            if (assetTrack && [assetTrack.mediaType isEqualToString:AVMediaTypeAudio]) {
                [fromItems addObject:assetTrack];
            }
        }
        if (fromItems.count) tracks = fromItems;
    }
    if (tracks.count == 0) {
        __atomic_store_n(&gAVLastInstallStatus, 2, __ATOMIC_RELEASE);
        if (attempts > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self ensureTapForItem:item attempts:attempts - 1];
            });
        }
        return;
    }
    SF_AVState *state = SF_AVCreateState();
    if (!state) {
        __atomic_store_n(&gAVLastInstallStatus, 3, __ATOMIC_RELEASE);
        return;
    }
    MTAudioProcessingTapCallbacks callbacks = {
        .version = kMTAudioProcessingTapCallbacksVersion_0,
        .clientInfo = state,
        .init = SF_AVTapInit,
        .finalize = SF_AVTapFinalize,
        .prepare = SF_AVTapPrepare,
        .unprepare = SF_AVTapUnprepare,
        .process = SF_AVTapProcess
    };
    MTAudioProcessingTapRef tap = NULL;
    OSStatus status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                 kMTAudioProcessingTapCreationFlag_PostEffects,
                                                 &tap);
    if (status != noErr || !tap) {
        SFLog(@"AVPlayer tap create failed status=%d", (int)status);
        __atomic_store_n(&gAVLastInstallStatus, 3, __ATOMIC_RELEASE);
        SF_AVDestroyState(state);
        return;
    }
    state->tap = tap;
    objc_setAssociatedObject(item, SFAVTapKey, (__bridge id)tap,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    AVAudioMix *mix = [item sf_mixByMergingTap:tap existing:item.audioMix];
    if (gOriginalSetAudioMix) {
        ((void (*)(id, SEL, AVAudioMix *))gOriginalSetAudioMix)(item,
            @selector(setAudioMix:), mix);
    }
    __atomic_store_n(&gAVLastInstallStatus, 1, __ATOMIC_RELEASE);
    SFLog(@"AVPlayer tap installed tracks=%lu", (unsigned long)tracks.count);
}

+ (void)applyCurrentSettings {
    SF_AVLoadConfig();
    for (int i = 0; i < SF_AV_MAX_STATES; i++) {
        SF_AVState *state = __atomic_load_n(&gAVStates[i], __ATOMIC_ACQUIRE);
        if (!state || !state->prepared || !state->formatOK) continue;
        int bank = 1 - state->paramBank;
        SF_AVComputeParams(state, bank);
        BOOL on = gAVConfig.apply && state->params[bank].anyEffect && !state->permanent;
        BOOL previous = state->lastRealtimeOn;
        __atomic_store_n(&state->realtimeOn, on ? 1 : 0, __ATOMIC_RELEASE);
        state->lastRealtimeOn = on;
        if (on && !previous) {
            __atomic_store_n(&state->grayFrames, (int)(state->sampleRate * 1.0), __ATOMIC_RELEASE);
        } else if (!on) {
            __atomic_store_n(&state->grayFrames, 0, __ATOMIC_RELEASE);
        }
    }
}

+ (NSString *)statusText {
    if (![SFEffectSettings sharedSettings].applyToPlayback) return @"已关闭";
    BOOL any = NO;
    BOOL anyOn = NO;
    BOOL anyPrepared = NO;
    BOOL anyPermanent = NO;
    BOOL anyProcessed = NO;
    BOOL anyBypassed = NO;
    BOOL anyBadFormat = NO;
    int reason = 0;
    for (int i = 0; i < SF_AV_MAX_STATES; i++) {
        SF_AVState *state = __atomic_load_n(&gAVStates[i], __ATOMIC_ACQUIRE);
        if (!state) continue;
        any = YES;
        if (state->prepared) anyPrepared = YES;
        if (state->realtimeOn) anyOn = YES;
        if (state->permanent) { anyPermanent = YES; reason = state->reason; }
        if (__atomic_load_n(&state->processed, __ATOMIC_RELAXED) > 0) anyProcessed = YES;
        if (__atomic_load_n(&state->bypassed, __ATOMIC_RELAXED) > 0) anyBypassed = YES;
        if (state->prepared && !state->formatOK) anyBadFormat = YES;
    }
    if (!any) return nil;
    if (anyPermanent) {
        if (reason == 9) return @"已停用：AVPlayer 回调超时";
        if (reason == 7) return @"已停用：AVPlayer 自检失败";
        return @"已停用：AVPlayer 处理失败";
    }
    for (int i = 0; i < SF_AV_MAX_STATES; i++) {
        SF_AVState *state = __atomic_load_n(&gAVStates[i], __ATOMIC_ACQUIRE);
        if (state && __atomic_load_n(&state->grayFrames, __ATOMIC_ACQUIRE) > 0) {
            return @"直通：AVPlayer 灰度自检中";
        }
    }
    if (anyOn) return @"打开：AVPlayer tap 已装";
    if (anyBadFormat) return @"直通：AVPlayer 格式不支持";
    BOOL configAny = gAVConfig.eqEnabled || gAVConfig.reverbEnabled ||
                     gAVConfig.delayEnabled || gAVConfig.maxEnabled ||
                     fabsf(gAVConfig.balance) > 0.001f;
    if (anyPrepared && !anyProcessed && !anyBypassed) {
        return configAny ? @"直通：AVPlayer tap 无回调"
                         : @"直通：AVPlayer 无已启用效果";
    }
    if (!anyPrepared) return @"直通：AVPlayer 等待音频";
    return @"直通：AVPlayer 无已启用效果";
}

+ (BOOL)isAVPlayerInvolved {
    return __atomic_load_n(&gAVPlayerHookHits, __ATOMIC_ACQUIRE) > 0;
}

+ (nullable NSString *)noStateDiagnostic {
    int attempts = __atomic_load_n(&gAVInstallAttempts, __ATOMIC_ACQUIRE);
    if (attempts == 0) {
        return [self isAVPlayerInvolved] ? @"直通：AVPlayer 未捕获条目" : nil;
    }
    int status = __atomic_load_n(&gAVLastInstallStatus, __ATOMIC_ACQUIRE);
    if (status == 2) return @"直通：AVPlayer 无音频轨";
    if (status == 3) return @"直通：AVPlayer tap 安装失败";
    if (status == 1) return @"直通：AVPlayer 等待音频";
    return @"直通：AVPlayer 未捕获条目";
}

@end
