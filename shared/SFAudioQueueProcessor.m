//
//  SFAudioQueueProcessor.m
//  AudioRecorderSoundEffects
//
//  Realtime-safe AudioQueue takeover with a self-contained lightweight DSP:
//  biquad EQ -> Schroeder reverb -> ring-buffer delay.
//  No AudioUnit is touched on the realtime thread; coefficients are prepared on
//  the main thread. Default state is OFF; enabling runs a 1-second gray phase.
//

#import "SFAudioQueueProcessor.h"
#import <AudioToolbox/AudioToolbox.h>
#import <mach/mach_time.h>
#import <string.h>
#import <stdlib.h>
#import <math.h>
#import <dlfcn.h>
#import <signal.h>
#import <fcntl.h>
#import <unistd.h>
#import "SFEffectSettings.h"
#import "SFLog.h"
#import "SFAVPlayerProcessor.h"
#import "SFDouyinProcessor.h"
#import "SFAudioUnitProcessor.h"
#import "SFMaxDSP.h"
#include "fishhook/fishhook.h"

#define SF_AQ_MAX_STATES 2
#define SF_AQ_MAX_FRAMES 32768
#define SF_AQ_MAX_CHANNELS 8
#define SF_EQ_BANDS 10
#define SF_COMB_COUNT 4
#define SF_ALLPASS_COUNT 2

enum {
    SF_AQ_REASON_NONE = 0,
    SF_AQ_REASON_NO_STATE = 1,
    SF_AQ_REASON_UNSUPPORTED_FORMAT = 2,
    SF_AQ_REASON_FRAMES_TOO_LARGE = 3,
    SF_AQ_REASON_CONVERT_FAILED = 4,
    SF_AQ_REASON_PROCESS_FAILED = 5,
    SF_AQ_REASON_INACTIVE = 6,
    SF_AQ_REASON_GRAY_FAILED = 7,
    SF_AQ_REASON_PERMANENT_BYPASS = 8,
    SF_AQ_REASON_TIMEOUT = 9
};

enum {
    SF_STEP_IDLE = 0,
    SF_STEP_HOOK = 1,
    SF_STEP_READ = 2,
    SF_STEP_EQ = 3,
    SF_STEP_REVERB = 4,
    SF_STEP_DELAY = 5,
    SF_STEP_WRITE = 6,
    SF_STEP_ORIGINAL = 7,
    SF_STEP_DONE = 8
};

typedef struct {
    float b0, b1, b2, a1, a2;
} SFBiquadCoeff;

typedef struct {
    float x1, x2, y1, y2;
} SFBiquadState;

typedef struct {
    int eqEnabled;
    SFBiquadCoeff eq[SF_EQ_BANDS];
    float eqGain;
    int delayEnabled;
    float delayTime;
    float delayWet;
    float delayFeedback;
    float delayLPAlpha;
    int reverbEnabled;
    float reverbWet;
    float reverbGain;
    float combFeedback[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT];
    float balanceL;
    float balanceR;
    int maxEnabled;
    SFMaxDSPParams maxParams;
    int maxLimiter;
    int anyEffect;
} SFParams;

typedef struct SF_AQState {
    AudioQueueRef queue;
    AudioStreamBasicDescription asbd;
    UInt32 channels;
    UInt32 maxFrames;

    float *scratch;          // channels * maxFrames planar input
    float **planes;
    SFBiquadState eqState[SF_AQ_MAX_CHANNELS][SF_EQ_BANDS];

    SFParams params[2];
    volatile int paramBank;

    float *delayBuffer[SF_AQ_MAX_CHANNELS];
    UInt32 delayCapacity;
    UInt32 delayWrite;
    float delayLP[SF_AQ_MAX_CHANNELS];
    float exciterLP[SF_AQ_MAX_CHANNELS];
    SFMaxDSPState maxState;

    float *combBuffer[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT];
    UInt32 combLength[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT];
    UInt32 combIndex[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT];
    float combLP[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT];

    float *allpassBuffer[SF_AQ_MAX_CHANNELS][SF_ALLPASS_COUNT];
    UInt32 allpassLength[SF_AQ_MAX_CHANNELS][SF_ALLPASS_COUNT];
    UInt32 allpassIndex[SF_AQ_MAX_CHANNELS][SF_ALLPASS_COUNT];

    volatile int active;
    volatile int realtimeOn;
    volatile int permanentBypass;
    volatile int lastRealtimeOn;
    volatile int grayFramesRemaining;
    volatile int grayFailed;
    volatile int bypassReason;
    volatile uint64_t hits;
    volatile uint64_t processed;
    volatile uint64_t bypassed;
    volatile uint64_t totalMicros;
    volatile uint64_t maxMicros;
    volatile int64_t sampleTime;
} SF_AQState;

static SF_AQState *gStates[SF_AQ_MAX_STATES];
static volatile uint64_t gHookHits;
static volatile int gLastStep;
static mach_timebase_info_data_t gTimebase;
static int gCrashFD = -1;
static volatile int gHooksAvailable = 0;
static volatile int gStartSeen = 0;
static volatile int gBoundSymbols = 0;
static volatile int gLastFormatID = 0;
static volatile int gLastFormatBits = 0;
static volatile int gLastFormatChannels = 0;
static volatile int gLastFormatPlanar = 0;
static volatile int gLastFormatAttempted = 0;
static volatile int gLastFormatSupported = 0;
#define SF_AQ_TIMEOUT_US 50000ULL

static OSStatus (*gOriginalEnqueue)(AudioQueueRef, AudioQueueBufferRef, UInt32, const AudioStreamPacketDescription *);
static OSStatus (*gOriginalStart)(AudioQueueRef, AudioQueueTimelineRef);
static OSStatus (*gOriginalDispose)(AudioQueueRef, Boolean);
static OSStatus (*gOriginalSetProperty)(AudioQueueRef, AudioQueuePropertyID, const void *, UInt32);

static const char *SFReasonName(int reason) {
    switch (reason) {
        case SF_AQ_REASON_UNSUPPORTED_FORMAT: return "unsupported-format";
        case SF_AQ_REASON_FRAMES_TOO_LARGE: return "frames-too-large";
        case SF_AQ_REASON_CONVERT_FAILED: return "convert-failed";
        case SF_AQ_REASON_PROCESS_FAILED: return "audiounit-failed";
        case SF_AQ_REASON_INACTIVE: return "inactive";
        case SF_AQ_REASON_GRAY_FAILED: return "gray-validation-failed";
        case SF_AQ_REASON_PERMANENT_BYPASS: return "permanent-bypass";
        case SF_AQ_REASON_TIMEOUT: return "callback-timeout";
        case SF_AQ_REASON_NO_STATE: return "no-state";
        default: return "none";
    }
}

static uint64_t SFNowMicros(void) {
    uint64_t ticks = mach_absolute_time();
    if (gTimebase.denom == 0) {
        return 0;
    }
    return (uint64_t)((double)ticks * (double)gTimebase.numer /
                      (double)gTimebase.denom / 1000.0);
}

static BOOL SFIsSupportedFormat(AudioStreamBasicDescription asbd) {
    if (asbd.mFormatID != kAudioFormatLinearPCM) return NO;
    if (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) return NO;
    if (asbd.mSampleRate < 8000.0 || asbd.mSampleRate > 192000.0) return NO;
    if (asbd.mChannelsPerFrame < 1 || asbd.mChannelsPerFrame > SF_AQ_MAX_CHANNELS) return NO;
    if (asbd.mFramesPerPacket != 1) return NO;
    if (asbd.mBitsPerChannel == 0) return NO;
    BOOL planar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    UInt32 expected = planar
        ? (asbd.mBitsPerChannel / 8)
        : asbd.mChannelsPerFrame * (asbd.mBitsPerChannel / 8);
    if (asbd.mBytesPerFrame != expected) return NO;
    if (asbd.mFormatFlags & kAudioFormatFlagIsFloat) {
        return asbd.mBitsPerChannel == 32 || asbd.mBitsPerChannel == 64;
    }
    if (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) {
        return asbd.mBitsPerChannel == 16 || asbd.mBitsPerChannel == 24 ||
               asbd.mBitsPerChannel == 32;
    }
    return NO;
}

static void SFLogFormat(AudioStreamBasicDescription asbd, const char *tag) {
    char fourcc[5] = {
        (char)((asbd.mFormatID >> 24) & 0xff),
        (char)((asbd.mFormatID >> 16) & 0xff),
        (char)((asbd.mFormatID >> 8) & 0xff),
        (char)(asbd.mFormatID & 0xff),
        0
    };
    SFLog(@"AQ %s format id=%s sr=%.0f bits=%u ch=%u flags=0x%x bpf=%u supported=%d",
          tag, fourcc, asbd.mSampleRate, (unsigned)asbd.mBitsPerChannel,
          (unsigned)asbd.mChannelsPerFrame, (unsigned)asbd.mFormatFlags,
          (unsigned)asbd.mBytesPerFrame, SFIsSupportedFormat(asbd));
}

static SF_AQState *SFStateForQueue(AudioQueueRef queue) {
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (state && state->queue == queue) {
            return state;
        }
    }
    return NULL;
}

static void SFPublishState(SF_AQState *state) {
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *expected = NULL;
        if (__atomic_compare_exchange_n(&gStates[i], &expected, state, false,
                                        __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
            return;
        }
    }
    SFLog(@"AQ state table full; playback bypass");
}

static void SFRetireStateForQueue(AudioQueueRef queue) {
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (state && state->queue == queue) {
            __atomic_store_n(&state->active, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&state->bypassReason, SF_AQ_REASON_INACTIVE, __ATOMIC_RELEASE);
            __atomic_store_n(&gStates[i], NULL, __ATOMIC_RELEASE);
        }
    }
}

static float SFClamp(float value, float low, float high) {
    if (value < low) return low;
    if (value > high) return high;
    return value;
}

// End-of-chain soft limiter: transparent below -0.45 dBFS, smooth knee above,
// hard ceiling at 1.0. Only applied once, after every other stage.
static inline float SFSoftLimit(float value) {
    const float threshold = 0.95f;
    float magnitude = fabsf(value);
    if (magnitude <= threshold) {
        return value;
    }
    float over = (magnitude - threshold) / (1.0f - threshold);
    float limited = threshold + (1.0f - threshold) * tanhf(over);
    return value < 0.0f ? -limited : limited;
}

static void SFComputePeaking(float sampleRate, float frequency, float gainDB,
                             float q, SFBiquadCoeff *coeff) {
    if (frequency <= 20.0f || frequency >= sampleRate * 0.49f ||
        fabsf(gainDB) < 0.01f) {
        coeff->b0 = 1.0f;
        coeff->b1 = 0.0f;
        coeff->b2 = 0.0f;
        coeff->a1 = 0.0f;
        coeff->a2 = 0.0f;
        return;
    }
    float A = powf(10.0f, gainDB / 40.0f);
    float w0 = 2.0f * (float)M_PI * frequency / sampleRate;
    float cosw = cosf(w0);
    float alpha = sinf(w0) / (2.0f * q);
    float b0 = 1.0f + alpha * A;
    float b1 = -2.0f * cosw;
    float b2 = 1.0f - alpha * A;
    float a0 = 1.0f + alpha / A;
    float a1 = -2.0f * cosw;
    float a2 = 1.0f - alpha / A;
    coeff->b0 = b0 / a0;
    coeff->b1 = b1 / a0;
    coeff->b2 = b2 / a0;
    coeff->a1 = a1 / a0;
    coeff->a2 = a2 / a0;
}

static void SFApplySettingsToState(SF_AQState *state) {
    if (!state) return;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    BOOL requested = settings.applyToPlayback;
    BOOL eqEnabled = [settings effectiveEQEnabled];
    float reverbValues[6] = {0};
    float delayValues[4] = {0};
    BOOL reverbEnabled = NO;
    BOOL delayEnabled = NO;
    [settings getEffectiveReverbValues:reverbValues enabled:&reverbEnabled];
    [settings getEffectiveDelayValues:delayValues enabled:&delayEnabled];

    int bank = 1 - __atomic_load_n(&state->paramBank, __ATOMIC_ACQUIRE);
    SFParams *p = &state->params[bank];
    memset(p, 0, sizeof(*p));

    p->eqEnabled = eqEnabled;
    p->eqGain = eqEnabled ? powf(10.0f, [settings effectiveEQGlobalGain] / 20.0f) : 1.0f;
    for (NSUInteger i = 0; i < SF_EQ_BANDS; i++) {
        // Bandwidth 2.0 octaves in AUNBandEQ maps to Q = 2/3.
        SFComputePeaking((float)state->asbd.mSampleRate,
                         kSFEQBandFrequencies[i],
                         eqEnabled ? [settings effectiveEQGainAtIndex:i] : 0.0f,
                         0.667f, &p->eq[i]);
    }

    p->delayEnabled = delayEnabled;
    p->delayWet = delayEnabled ? SFClamp(delayValues[0] / 100.0f, 0.0f, 1.0f) : 0.0f;
    p->delayTime = SFClamp(delayValues[1], 0.0f, 2.0f);
    p->delayFeedback = SFClamp(delayValues[2] / 100.0f, -0.95f, 0.95f);
    float cutoff = delayValues[3];
    cutoff = SFClamp(cutoff, 10.0f, (float)state->asbd.mSampleRate * 0.49f);
    p->delayLPAlpha = expf(-2.0f * (float)M_PI * cutoff / (float)state->asbd.mSampleRate);
    p->delayLPAlpha = SFClamp(p->delayLPAlpha, 0.0f, 0.9999f);

    p->reverbEnabled = reverbEnabled;
    p->reverbWet = reverbEnabled ? SFClamp(reverbValues[0] / 100.0f, 0.0f, 1.0f) : 0.0f;
    p->reverbGain = powf(10.0f, reverbValues[1] / 20.0f);
    float decay0 = reverbValues[4];
    float decayNyq = reverbValues[5];
    float decay = SFClamp((decay0 + decayNyq) * 0.5f, 0.05f, 20.0f);
    for (UInt32 c = 0; c < state->channels; c++) {
        for (int k = 0; k < SF_COMB_COUNT; k++) {
            float lenSeconds = (float)state->combLength[c][k] / (float)state->asbd.mSampleRate;
            float feedback = powf(10.0f, -3.0f * lenSeconds / decay);
            p->combFeedback[c][k] = SFClamp(feedback, 0.0f, 0.95f);
        }
    }

    float balance = [settings effectiveBalance];
    p->balanceL = balance > 0.0f ? 1.0f - balance : 1.0f;
    p->balanceR = balance < 0.0f ? 1.0f + balance : 1.0f;

    p->maxEnabled = settings.maxEnabled ? 1 : 0;
    if (p->maxEnabled) {
        SFMaxDSPBuild(&p->maxParams, (float)state->asbd.mSampleRate,
                      settings.maxSub, settings.maxBass, settings.maxPresence,
                      settings.maxAir, settings.maxExciter, settings.maxWidth,
                      settings.maxThreshold, settings.maxRatio, settings.maxAttack,
                      settings.maxRelease, settings.maxOutput,
                      settings.maxCompressor ? 1 : 0);
    } else {
        memset(&p->maxParams, 0, sizeof(p->maxParams));
    }
    p->maxLimiter = (p->maxEnabled && settings.maxLimiter) ? 1 : 0;

    p->anyEffect = (eqEnabled || reverbEnabled || delayEnabled ||
                    fabsf(balance) > 0.001f || p->maxEnabled) && requested;

    __atomic_store_n(&state->paramBank, bank, __ATOMIC_RELEASE);

    BOOL previous = state->lastRealtimeOn;
    BOOL on = requested && p->anyEffect && !state->permanentBypass;
    __atomic_store_n(&state->realtimeOn, on ? 1 : 0, __ATOMIC_RELEASE);
    state->lastRealtimeOn = on;

    if (on && !previous) {
        __atomic_store_n(&state->grayFramesRemaining,
                         (int)(state->asbd.mSampleRate * 1.0), __ATOMIC_RELEASE);
        SFLog(@"AQ realtime enabled: 1s gray phase (sr=%.0f ch=%u eq=%d rvb=%d dly=%d)",
              state->asbd.mSampleRate, (unsigned)state->channels,
              eqEnabled, reverbEnabled, delayEnabled);
    } else if (!on) {
        __atomic_store_n(&state->grayFramesRemaining, 0, __ATOMIC_RELEASE);
        if (previous) {
            SFLog(@"AQ realtime disabled/requested=0 anyEffect=%d permanent=%d",
                  p->anyEffect, state->permanentBypass);
        }
    }
}

static float SFReadSample(const uint8_t *pointer, UInt32 bits, BOOL isFloat) {
    if (isFloat) {
        if (bits == 32) {
            float value = 0;
            memcpy(&value, pointer, sizeof(value));
            return value;
        }
        if (bits == 64) {
            double value = 0;
            memcpy(&value, pointer, sizeof(value));
            return (float)value;
        }
        return 0.0f;
    }
    if (bits == 16) {
        int16_t value = 0;
        memcpy(&value, pointer, sizeof(value));
        return (float)value / 32768.0f;
    }
    if (bits == 24) {
        uint32_t value = (uint32_t)pointer[0] |
                         ((uint32_t)pointer[1] << 8) |
                         ((uint32_t)pointer[2] << 16);
        if (value & 0x800000u) value |= 0xFF000000u;
        return (float)((int32_t)value) / 8388608.0f;
    }
    if (bits == 32) {
        int32_t value = 0;
        memcpy(&value, pointer, sizeof(value));
        return (float)((double)value / 2147483648.0);
    }
    return 0.0f;
}

static void SFWriteSample(uint8_t *pointer, float value, UInt32 bits, BOOL isFloat) {
    if (isFloat) {
        if (bits == 32) {
            memcpy(pointer, &value, sizeof(value));
        } else if (bits == 64) {
            double wide = (double)value;
            memcpy(pointer, &wide, sizeof(wide));
        }
        return;
    }
    value = SFClamp(value, -1.0f, 1.0f);
    if (bits == 16) {
        int16_t sample = (int16_t)(value * 32767.0f);
        memcpy(pointer, &sample, sizeof(sample));
    } else if (bits == 24) {
        int32_t sample = (int32_t)(value * 8388607.0f);
        pointer[0] = (uint8_t)(sample & 0xff);
        pointer[1] = (uint8_t)((sample >> 8) & 0xff);
        pointer[2] = (uint8_t)((sample >> 16) & 0xff);
    } else if (bits == 32) {
        int32_t sample = (int32_t)((double)value * 2147483647.0);
        memcpy(pointer, &sample, sizeof(sample));
    }
}

static BOOL SFReadBufferToFloat(SF_AQState *state, AudioQueueBufferRef buffer, UInt32 frames) {
    const AudioStreamBasicDescription asbd = state->asbd;
    const UInt32 channels = state->channels;
    const uint8_t *base = (const uint8_t *)buffer->mAudioData;
    if (!base || channels == 0) return NO;

    BOOL planar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    BOOL isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    UInt32 bytes = asbd.mBitsPerChannel / 8;
    if (bytes == 0) return NO;

    for (UInt32 c = 0; c < channels; c++) {
        float *destination = state->planes[c];
        for (UInt32 i = 0; i < frames; i++) {
            size_t offset = planar
                ? ((size_t)c * frames + i) * bytes
                : ((size_t)i * channels + c) * bytes;
            destination[i] = SFReadSample(base + offset, asbd.mBitsPerChannel, isFloat);
        }
    }
    return YES;
}

static BOOL SFWriteFloatToBuffer(SF_AQState *state, AudioQueueBufferRef buffer, UInt32 frames) {
    const AudioStreamBasicDescription asbd = state->asbd;
    const UInt32 channels = state->channels;
    uint8_t *base = (uint8_t *)buffer->mAudioData;
    if (!base || channels == 0) return NO;

    BOOL planar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    BOOL isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    UInt32 bytes = asbd.mBitsPerChannel / 8;
    if (bytes == 0) return NO;

    for (UInt32 c = 0; c < channels; c++) {
        const float *source = state->planes[c];
        for (UInt32 i = 0; i < frames; i++) {
            size_t offset = planar
                ? ((size_t)c * frames + i) * bytes
                : ((size_t)i * channels + c) * bytes;
            SFWriteSample(base + offset, source[i], asbd.mBitsPerChannel, isFloat);
        }
    }
    return YES;
}

static inline float SFBiquadProcess(SFBiquadState *state, const SFBiquadCoeff *coeff, float x) {
    float y = coeff->b0 * x + coeff->b1 * state->x1 + coeff->b2 * state->x2
            - coeff->a1 * state->y1 - coeff->a2 * state->y2;
    state->x2 = state->x1;
    state->x1 = x;
    state->y2 = state->y1;
    state->y1 = y;
    return y;
}

static inline float SFReverbProcess(SF_AQState *state, UInt32 channel, float input,
                                    const SFParams *params) {
    float combSum = 0.0f;
    for (int k = 0; k < SF_COMB_COUNT; k++) {
        UInt32 index = state->combIndex[channel][k];
        float delayed = state->combBuffer[channel][k][index];
        state->combLP[channel][k] = delayed * 0.75f + state->combLP[channel][k] * 0.25f;
        state->combBuffer[channel][k][index] =
            input + state->combLP[channel][k] * params->combFeedback[channel][k];
        index++;
        if (index >= state->combLength[channel][k]) index = 0;
        state->combIndex[channel][k] = index;
        combSum += delayed;
    }
    float value = combSum * 0.25f;
    for (int a = 0; a < SF_ALLPASS_COUNT; a++) {
        UInt32 index = state->allpassIndex[channel][a];
        float buffered = state->allpassBuffer[channel][a][index];
        float output = -value + buffered;
        state->allpassBuffer[channel][a][index] = value + buffered * 0.5f;
        index++;
        if (index >= state->allpassLength[channel][a]) index = 0;
        state->allpassIndex[channel][a] = index;
        value = output;
    }
    value *= params->reverbGain;
    return input * (1.0f - params->reverbWet) + value * params->reverbWet;
}

static inline float SFDelayProcess(SF_AQState *state, UInt32 channel, float input,
                                   const SFParams *params) {
    if (!params->delayEnabled || params->delayWet <= 0.0f || state->delayCapacity < 2) {
        return input;
    }
    UInt32 delaySamples = (UInt32)(params->delayTime * state->asbd.mSampleRate);
    if (delaySamples < 1) delaySamples = 1;
    if (delaySamples >= state->delayCapacity) delaySamples = state->delayCapacity - 1;
    UInt32 readIndex = (state->delayWrite + state->delayCapacity - delaySamples) %
                       state->delayCapacity;
    float delayed = state->delayBuffer[channel][readIndex];
    state->delayLP[channel] = delayed * (1.0f - params->delayLPAlpha) +
                              state->delayLP[channel] * params->delayLPAlpha;
    state->delayBuffer[channel][state->delayWrite] =
        input + state->delayLP[channel] * params->delayFeedback;
    return input * (1.0f - params->delayWet) + delayed * params->delayWet;
}

static void SFCommitPermanentBypass(SF_AQState *state, int reason) {
    __atomic_store_n(&state->permanentBypass, 1, __ATOMIC_RELEASE);
    __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&state->grayFramesRemaining, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&state->bypassReason, reason, __ATOMIC_RELEASE);
}

static void SFProcessBuffer(SF_AQState *state, AudioQueueBufferRef buffer) {
    if (!state) return;
    __atomic_add_fetch(&state->hits, 1, __ATOMIC_RELAXED);
    __atomic_store_n(&gLastStep, SF_STEP_HOOK, __ATOMIC_RELAXED);

    if (!__atomic_load_n(&state->active, __ATOMIC_ACQUIRE)) return;
    if (!__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) return;
    if (__atomic_load_n(&state->permanentBypass, __ATOMIC_ACQUIRE)) return;
    if (!buffer || !buffer->mAudioData || buffer->mAudioDataByteSize == 0) return;

    UInt32 bytesPerFrame = state->asbd.mBytesPerFrame;
    if (bytesPerFrame == 0) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_UNSUPPORTED_FORMAT, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }
    UInt32 frames = buffer->mAudioDataByteSize / bytesPerFrame;
    if (frames == 0) return;
    if (frames > state->maxFrames) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_FRAMES_TOO_LARGE, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }

    uint64_t started = SFNowMicros();
    __atomic_store_n(&gLastStep, SF_STEP_READ, __ATOMIC_RELAXED);
    if (!SFReadBufferToFloat(state, buffer, frames)) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_CONVERT_FAILED, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        SFCommitPermanentBypass(state, SF_AQ_REASON_CONVERT_FAILED);
        return;
    }

    int bank = __atomic_load_n(&state->paramBank, __ATOMIC_ACQUIRE);
    const SFParams *params = &state->params[bank];
    int gray = __atomic_load_n(&state->grayFramesRemaining, __ATOMIC_ACQUIRE);
    BOOL validate = gray > 0;

    __atomic_store_n(&gLastStep, SF_STEP_EQ, __ATOMIC_RELAXED);
    if (params->eqEnabled) {
        for (UInt32 c = 0; c < state->channels; c++) {
            float *samples = state->planes[c];
            SFBiquadState *biquads = state->eqState[c];
            for (UInt32 i = 0; i < frames; i++) {
                float value = samples[i];
                for (int b = 0; b < SF_EQ_BANDS; b++) {
                    value = SFBiquadProcess(&biquads[b], &params->eq[b], value);
                }
                samples[i] = value * params->eqGain;
            }
        }
    }

    __atomic_store_n(&gLastStep, SF_STEP_REVERB, __ATOMIC_RELAXED);
    if (params->reverbEnabled && params->reverbWet > 0.0f) {
        for (UInt32 c = 0; c < state->channels; c++) {
            float *samples = state->planes[c];
            for (UInt32 i = 0; i < frames; i++) {
                samples[i] = SFReverbProcess(state, c, samples[i], params);
            }
        }
    }

    __atomic_store_n(&gLastStep, SF_STEP_DELAY, __ATOMIC_RELAXED);
    if (params->delayEnabled && params->delayWet > 0.0f) {
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < state->channels; c++) {
                state->planes[c][i] = SFDelayProcess(state, c, state->planes[c][i], params);
            }
            state->delayWrite++;
            if (state->delayWrite >= state->delayCapacity) state->delayWrite = 0;
        }
    }

    if (params->maxEnabled) {
        SFMaxDSPProcess(&state->maxState, &params->maxParams, state->planes,
                        frames, state->channels, 1);
    }

    if (params->balanceL != 1.0f || params->balanceR != 1.0f) {
        UInt32 stereo = MIN(state->channels, (UInt32)2);
        for (UInt32 c = 0; c < stereo; c++) {
            float gain = (c == 0) ? params->balanceL : params->balanceR;
            float *samples = state->planes[c];
            for (UInt32 i = 0; i < frames; i++) {
                samples[i] *= gain;
            }
        }
    }

    if (params->maxEnabled && params->maxLimiter) {
        for (UInt32 c = 0; c < state->channels; c++) {
            float *samples = state->planes[c];
            for (UInt32 i = 0; i < frames; i++) {
                samples[i] = SFSoftLimit(samples[i]);
            }
        }
    }

    if (validate) {
        for (UInt32 c = 0; c < state->channels; c++) {
            float *samples = state->planes[c];
            for (UInt32 i = 0; i < frames; i++) {
                float v = samples[i];
                if (!isfinite(v) || fabsf(v) > 4.0f) {
                    SFCommitPermanentBypass(state, SF_AQ_REASON_GRAY_FAILED);
                    return;
                }
            }
        }
        int remaining = gray - (int)frames;
        __atomic_store_n(&state->grayFramesRemaining, remaining > 0 ? remaining : 0,
                         __ATOMIC_RELEASE);
    }
    __atomic_add_fetch(&gSFAppliedFrames, frames, __ATOMIC_RELAXED);

    __atomic_store_n(&gLastStep, SF_STEP_WRITE, __ATOMIC_RELAXED);
    if (!SFWriteFloatToBuffer(state, buffer, frames)) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_CONVERT_FAILED, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        SFCommitPermanentBypass(state, SF_AQ_REASON_CONVERT_FAILED);
        return;
    }

    state->sampleTime += frames;
    uint64_t elapsed = SFNowMicros() - started;
    if (elapsed > SF_AQ_TIMEOUT_US) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_TIMEOUT, __ATOMIC_RELEASE);
        __atomic_store_n(&state->processed, 0, __ATOMIC_RELAXED);
        SFCommitPermanentBypass(state, SF_AQ_REASON_TIMEOUT);
        return;
    }
    __atomic_add_fetch(&state->processed, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&state->totalMicros, elapsed, __ATOMIC_RELAXED);
    uint64_t previousMax = __atomic_load_n(&state->maxMicros, __ATOMIC_RELAXED);
    if (elapsed > previousMax) {
        __atomic_store_n(&state->maxMicros, elapsed, __ATOMIC_RELAXED);
    }
    __atomic_store_n(&state->bypassReason, SF_AQ_REASON_NONE, __ATOMIC_RELEASE);
    __atomic_store_n(&gLastStep, SF_STEP_DONE, __ATOMIC_RELAXED);
}

static void SFDisposeUnpublishedState(SF_AQState *state) {
    if (!state) return;
    free(state->scratch);
    free(state->planes);
    for (UInt32 c = 0; c < SF_AQ_MAX_CHANNELS; c++) {
        free(state->delayBuffer[c]);
        for (int k = 0; k < SF_COMB_COUNT; k++) {
            free(state->combBuffer[c][k]);
        }
        for (int a = 0; a < SF_ALLPASS_COUNT; a++) {
            free(state->allpassBuffer[c][a]);
        }
    }
    free(state);
}

static UInt32 SFDelayLength(float milliseconds, float sampleRate) {
    UInt32 length = (UInt32)(milliseconds * sampleRate / 1000.0f);
    return length < 1 ? 1 : length;
}

static SF_AQState *SFPrepareState(AudioQueueRef queue) {
    if (!queue) return NULL;

    AudioStreamBasicDescription asbd = {0};
    UInt32 size = sizeof(asbd);
    OSStatus queryStatus = AudioQueueGetProperty(queue,
                                                 kAudioQueueProperty_StreamDescription,
                                                 &asbd, &size);
    if (queryStatus != noErr) {
        SFLog(@"AQ format query failed status=%d", (int)queryStatus);
        return NULL;
    }
    SFLogFormat(asbd, "start");
    gLastFormatAttempted = 1;
    gLastFormatID = (int)asbd.mFormatID;
    gLastFormatBits = (int)asbd.mBitsPerChannel;
    gLastFormatChannels = (int)asbd.mChannelsPerFrame;
    gLastFormatPlanar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? 1 : 0;
    gLastFormatSupported = SFIsSupportedFormat(asbd) ? 1 : 0;
    if (!gLastFormatSupported) {
        SFLog(@"AQ unsupported format -> enqueue passthrough");
        return NULL;
    }

    SF_AQState *existing = SFStateForQueue(queue);
    if (existing && memcmp(&existing->asbd, &asbd, sizeof(asbd)) == 0 &&
        __atomic_load_n(&existing->active, __ATOMIC_ACQUIRE)) {
        SFApplySettingsToState(existing);
        return existing;
    }
    if (existing) {
        SFRetireStateForQueue(queue);
    }

    SF_AQState *state = calloc(1, sizeof(SF_AQState));
    if (!state) return NULL;
    state->queue = queue;
    state->asbd = asbd;
    state->channels = asbd.mChannelsPerFrame;
    state->maxFrames = SF_AQ_MAX_FRAMES;
    state->sampleTime = 0;
    state->delayCapacity = (UInt32)(asbd.mSampleRate * 2.05f) + 4;

    size_t scratchCount = (size_t)state->maxFrames * state->channels;
    state->scratch = calloc(scratchCount, sizeof(float));
    state->planes = calloc(state->channels, sizeof(float *));
    if (!state->scratch || !state->planes) {
        SFDisposeUnpublishedState(state);
        return NULL;
    }
    for (UInt32 c = 0; c < state->channels; c++) {
        state->planes[c] = state->scratch + (size_t)c * state->maxFrames;
        state->delayBuffer[c] = calloc(state->delayCapacity, sizeof(float));
    }

    static const float combMs[SF_AQ_MAX_CHANNELS][SF_COMB_COUNT] = {
        {29.7f, 37.1f, 41.1f, 43.7f},
        {32.2f, 39.6f, 44.0f, 46.9f}
    };
    static const float allpassMs[SF_AQ_MAX_CHANNELS][SF_ALLPASS_COUNT] = {
        {5.0f, 1.7f},
        {5.3f, 1.9f}
    };
    for (UInt32 c = 0; c < state->channels; c++) {
        for (int k = 0; k < SF_COMB_COUNT; k++) {
            UInt32 length = SFDelayLength(combMs[c][k], asbd.mSampleRate);
            state->combLength[c][k] = length;
            state->combBuffer[c][k] = calloc(length, sizeof(float));
        }
        for (int a = 0; a < SF_ALLPASS_COUNT; a++) {
            UInt32 length = SFDelayLength(allpassMs[c][a], asbd.mSampleRate);
            state->allpassLength[c][a] = length;
            state->allpassBuffer[c][a] = calloc(length, sizeof(float));
        }
    }

    BOOL allocationFailed = NO;
    for (UInt32 c = 0; c < state->channels; c++) {
        if (!state->delayBuffer[c]) allocationFailed = YES;
        for (int k = 0; k < SF_COMB_COUNT; k++) {
            if (!state->combBuffer[c][k]) allocationFailed = YES;
        }
        for (int a = 0; a < SF_ALLPASS_COUNT; a++) {
            if (!state->allpassBuffer[c][a]) allocationFailed = YES;
        }
    }
    if (allocationFailed) {
        SFLog(@"AQ DSP allocation failed");
        SFDisposeUnpublishedState(state);
        return NULL;
    }

    state->paramBank = 0;
    SFApplySettingsToState(state);
    __atomic_store_n(&state->active, 1, __ATOMIC_RELEASE);
    SFPublishState(state);
    SFLog(@"AQ DSP state ready sr=%.0f bits=%u ch=%u maxFrames=%u delayCap=%u",
          asbd.mSampleRate, (unsigned)asbd.mBitsPerChannel,
          (unsigned)state->channels, (unsigned)state->maxFrames,
          (unsigned)state->delayCapacity);
    return state;
}

// MARK: - Hooks

static OSStatus SFEnqueueHook(AudioQueueRef queue,
                              AudioQueueBufferRef buffer,
                              UInt32 packetCount,
                              const AudioStreamPacketDescription *descriptions) {
    __atomic_add_fetch(&gHookHits, 1, __ATOMIC_RELAXED);
    if (gHooksAvailable && !SFDouyinIsActive()) {
        SF_AQState *state = SFStateForQueue(queue);
        if (state) SFProcessBuffer(state, buffer);
    }
    if (gOriginalEnqueue) return gOriginalEnqueue(queue, buffer, packetCount, descriptions);
    return noErr;
}

static OSStatus SFStartHook(AudioQueueRef queue, AudioQueueTimelineRef timeline) {
    if (!gHooksAvailable) return gOriginalStart ? gOriginalStart(queue, timeline) : noErr;
    __atomic_store_n(&gStartSeen, 1, __ATOMIC_RELEASE);
    @try {
        SFPrepareState(queue);
    } @catch (NSException *exception) {
        SFLog(@"AQ prepare exception: %@", exception.reason);
    }
    OSStatus status = gOriginalStart ? gOriginalStart(queue, timeline) : noErr;
    if (!SFStateForQueue(queue)) {
        @try {
            SFPrepareState(queue);
        } @catch (NSException *exception) {
            SFLog(@"AQ prepare retry exception: %@", exception.reason);
        }
    }
    return status;
}

static OSStatus SFDisposeHook(AudioQueueRef queue, Boolean immediate) {
    if (gHooksAvailable) SFRetireStateForQueue(queue);
    if (gOriginalDispose) return gOriginalDispose(queue, immediate);
    return noErr;
}

static OSStatus SFSetPropertyHook(AudioQueueRef queue,
                                  AudioQueuePropertyID propertyID,
                                  const void *data,
                                  UInt32 dataSize) {
    OSStatus status = gOriginalSetProperty
        ? gOriginalSetProperty(queue, propertyID, data, dataSize) : noErr;
    if (gHooksAvailable && propertyID == kAudioQueueProperty_StreamDescription) {
        @try {
            SFPrepareState(queue);
        } @catch (NSException *exception) {
            SFLog(@"AQ prepare exception: %@", exception.reason);
        }
    }
    return status;
}

// MARK: - Crash logging

static void SFCrashWrite(const char *prefix, int value) {
    if (gCrashFD < 0) return;
    char buffer[96];
    int length = 0;
    while (prefix[length] && length < 60) {
        buffer[length] = prefix[length];
        length++;
    }
    char digits[12];
    int count = 0;
    int v = value;
    if (v == 0) {
        digits[count++] = '0';
    } else {
        if (v < 0) { buffer[length++] = '-'; v = -v; }
        while (v > 0 && count < 11) {
            digits[count++] = (char)('0' + (v % 10));
            v /= 10;
        }
    }
    for (int i = count - 1; i >= 0; i--) {
        buffer[length++] = digits[i];
    }
    buffer[length++] = '\n';
    write(gCrashFD, buffer, (size_t)length);
}

static void SFSignalHandler(int signalNumber) {
    int step = __atomic_load_n(&gLastStep, __ATOMIC_RELAXED);
    SFCrashWrite("CRASH signal=", signalNumber);
    SFCrashWrite("CRASH lastStep=", step);
    signal(signalNumber, SIG_DFL);
    raise(signalNumber);
}

static void SFExceptionHandler(NSException *exception) {
    int step = __atomic_load_n(&gLastStep, __ATOMIC_RELAXED);
    SFLog(@"CRASH exception=%@ lastStep=%d", exception.reason, step);
}

// MARK: - Public class

@implementation SFAudioQueueProcessor

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mach_timebase_info(&gTimebase);
        gCrashFD = open("/tmp/SoundEffects-crash.log",
                        O_CREAT | O_WRONLY | O_APPEND, 0644);
        signal(SIGSEGV, SFSignalHandler);
        signal(SIGBUS, SFSignalHandler);
        signal(SIGABRT, SFSignalHandler);
        signal(SIGILL, SFSignalHandler);
        signal(SIGFPE, SFSignalHandler);
        NSSetUncaughtExceptionHandler(&SFExceptionHandler);

        // Only patch jetAudio's own Mach-O symbol pointers (__la_symbol_ptr /
        // __got). Never touch AudioToolbox __TEXT / code pages and never use
        // MSHookFunction or Substrate inline hooks.
        struct rebinding bindings[] = {
            {"AudioQueueEnqueueBuffer", (void *)SFEnqueueHook, (void **)&gOriginalEnqueue},
            {"AudioQueueStart", (void *)SFStartHook, (void **)&gOriginalStart},
            {"AudioQueueDispose", (void *)SFDisposeHook, (void **)&gOriginalDispose},
            {"AudioQueueSetProperty", (void *)SFSetPropertyHook, (void **)&gOriginalSetProperty}
        };
        rebind_symbols(bindings, sizeof(bindings) / sizeof(bindings[0]));
        int bound = 0;
        if (gOriginalEnqueue) bound++;
        if (gOriginalStart) bound++;
        if (gOriginalDispose) bound++;
        if (gOriginalSetProperty) bound++;
        gBoundSymbols = bound;
        gHooksAvailable = (gOriginalEnqueue && gOriginalStart);
        SFLog(@"AQ fishhook bound %d/4 symbols (enq=%p start=%p dis=%p set=%p) takeover=%s",
              bound, gOriginalEnqueue, gOriginalStart, gOriginalDispose,
              gOriginalSetProperty, gHooksAvailable ? "enabled" : "abandoned");
        [self startStatsTimer];
    });
}

+ (NSString *)realtimeStatusText {
    if (![SFEffectSettings sharedSettings].applyToPlayback) {
        return @"已关闭";
    }
    NSString *auOpen = [SFAudioUnitProcessor activeStatusText];
    if (auOpen.length > 0) {
        return auOpen;
    }
    NSString *douyinStatus = [SFDouyinProcessor statusText];
    if (douyinStatus.length > 0) {
        return douyinStatus;
    }
    if ([SFAudioUnitProcessor isDouyinTarget]) {
        NSString *auIdle = [SFAudioUnitProcessor idleStatusText];
        if (auIdle.length > 0) {
            return auIdle;
        }
    }
    NSString *avStatus = [SFAVPlayerProcessor statusText];
    if (avStatus.length > 0 && ![avStatus isEqualToString:@"已关闭"]) {
        return avStatus;
    }
    if (!gOriginalEnqueue || !gOriginalStart) {
        return [NSString stringWithFormat:@"直通：符号 %d/4", gBoundSymbols];
    }
    if (!__atomic_load_n(&gStartSeen, __ATOMIC_ACQUIRE)) {
        // No AudioQueue has ever started: report which AVPlayer step is missing
        // instead of parking on the AudioQueue reason.
        NSString *diagnostic = [SFAVPlayerProcessor noStateDiagnostic];
        if (diagnostic.length > 0) {
            return diagnostic;
        }
        return @"直通：未捕获 AVPlayer";
    }
    BOOL anyState = NO;
    BOOL anyOn = NO;
    BOOL anyGray = NO;
    int permanentReason = 0;
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (!state) continue;
        anyState = YES;
        if (__atomic_load_n(&state->permanentBypass, __ATOMIC_ACQUIRE)) {
            permanentReason = __atomic_load_n(&state->bypassReason, __ATOMIC_RELAXED);
        }
        if (__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) anyOn = YES;
        if (__atomic_load_n(&state->grayFramesRemaining, __ATOMIC_ACQUIRE) > 0) anyGray = YES;
    }
    if (permanentReason) {
        if (permanentReason == SF_AQ_REASON_TIMEOUT) return @"已停用：回调超时";
        if (permanentReason == SF_AQ_REASON_GRAY_FAILED) return @"已停用：自检失败";
        return @"已停用：处理失败";
    }
    if (anyGray) return @"直通：灰度自检中";
    if (anyOn && anyState) return @"打开";
    if (anyState && !anyOn) return @"直通：无已启用效果";
    if (gLastFormatAttempted && !gLastFormatSupported) {
        NSString *detail = @"格式不支持";
        if (gLastFormatID != kAudioFormatLinearPCM) {
            detail = @"直通：非 PCM";
        } else {
            detail = [NSString stringWithFormat:@"直通：格式不支持（%@%dbit/%dch）",
                      gLastFormatPlanar ? @"planar " : @"", gLastFormatBits, gLastFormatChannels];
        }
        return detail;
    }
    NSString *auIdle = [SFAudioUnitProcessor idleStatusText];
    if (auIdle.length > 0) {
        return auIdle;
    }
    return @"直通：等待 AudioQueueStart";
}

static NSTimer *gStatsTimer;
static int gLastLoggedStep = -1;

+ (void)startStatsTimer {
    dispatch_async(dispatch_get_main_queue(), ^{
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            gStatsTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                           target:[SFAudioQueueProcessor class]
                                                         selector:@selector(logStats)
                                                         userInfo:nil
                                                          repeats:YES];
        });
    });
}

+ (void)applyCurrentSettings {
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (state) SFApplySettingsToState(state);
    }
}

+ (void)logStats {
    int step = __atomic_load_n(&gLastStep, __ATOMIC_RELAXED);
    if (step != gLastLoggedStep) {
        gLastLoggedStep = step;
        SFLog(@"AQ step=%d", step);
    }
    uint64_t hits = __atomic_load_n(&gHookHits, __ATOMIC_RELAXED);
    BOOL anyState = NO;
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (!state) continue;
        anyState = YES;
        uint64_t processed = __atomic_load_n(&state->processed, __ATOMIC_RELAXED);
        uint64_t bypassed = __atomic_load_n(&state->bypassed, __ATOMIC_RELAXED);
        uint64_t total = __atomic_load_n(&state->totalMicros, __ATOMIC_RELAXED);
        uint64_t maximum = __atomic_load_n(&state->maxMicros, __ATOMIC_RELAXED);
        int on = __atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE);
        int permanent = __atomic_load_n(&state->permanentBypass, __ATOMIC_ACQUIRE);
        int gray = __atomic_load_n(&state->grayFramesRemaining, __ATOMIC_ACQUIRE);
        int reason = __atomic_load_n(&state->bypassReason, __ATOMIC_RELAXED);
        double average = processed ? (double)total / (double)processed : 0.0;
        SFLog(@"AQ stats hits=%llu processed=%llu bypassed=%llu on=%d permanent=%d gray=%d avgUs=%.1f maxUs=%llu reason=%s",
              hits, processed, bypassed, on, permanent, gray, average,
              maximum, SFReasonName(reason));
    }
    if (!anyState && hits > 0) {
        SFLog(@"AQ stats hits=%llu states=0 (format unsupported or no AudioQueueStart yet)", hits);
    }
}

@end
