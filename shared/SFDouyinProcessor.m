//
//  SFDouyinProcessor.m
//  AudioRecorderSoundEffects
//

#import "SFDouyinProcessor.h"
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>
#import <stdlib.h>
#import <time.h>
#import <dlfcn.h>
#import <Block.h>
#import <mach/mach_time.h>
#import "SFEffectSettings.h"
#import "SFAudioUnitProcessor.h"
#import "SFMaxDSP.h"
#import "SFLog.h"

#define SFD_MAX_CHANNELS 8
#define SFD_MAX_FRAMES 8192
#define SFD_EQ_BANDS 10
#define SFD_COMB 4
#define SFD_ALLPASS 2
#define SFD_SAMPLE_RATE 44100.0f

typedef struct {
    float b0, b1, b2, a1, a2;
} SFDBiquad;

typedef struct {
    float x1, x2, y1, y2;
} SFDBiquadState;

typedef struct {
    int eqEnabled;
    int eqBandsActive; // at least one band has a non-zero gain
    int eqGainActive;  // global EQ gain differs from unity
    SFDBiquad eq[SFD_EQ_BANDS];
    float eqGain;
    int delayEnabled;
    float delayTime, delayWet, delayFeedback, delayLPAlpha;
    int reverbEnabled;
    float reverbWet, reverbGain;
    float combFeedback[SFD_MAX_CHANNELS][SFD_COMB];
    float balanceL, balanceR;
    int spatialEnabled;
    float spatialWidth, spatialCross, spatialHaasMs;
    int maxEnabled;
    SFMaxDSPParams maxParams;
    int maxLimiter;
    int anyEffect;
    // Immutable snapshot flags, written once on the main thread.
    int enabled;
    int bypass;
} SFDParams;

typedef struct {
    volatile int realtimeOn;
    volatile int permanent;
    volatile int grayActive;
    volatile int graySeenFrames;
    volatile int grayTargetFrames;
    volatile uint64_t grayStartNs;
    volatile int formatBad;
    volatile int path; // 0 none, 1 VEAudioUnit, 2 VEAudioQueueUnit
    volatile int reason;
    volatile int pathSkips;
    volatile int stateResets;

    float lastPeak;
    float limiterGain;
    float limiterAttackCoeff;
    float limiterReleaseCoeff;
    float dcR;
    float dcX1[SFD_MAX_CHANNELS];
    float dcY1[SFD_MAX_CHANNELS];
    float reportedSampleRate;
    UInt32 lastChannels;
    int lastPlanar;
    int lastKind;
    volatile int formatDirty;
    volatile int runtimeInitialized;

    // Latest detected buffer shape, published for the status line only.
    volatile int detectedKind;
    volatile int detectedChannels;
    volatile int detectedFrames;
    volatile int detectedPlanar;
    volatile int bypass;

    // Sliding RMS + automatic gain, a long-term guard against a signal that
    // keeps creeping up (hidden feedback somewhere upstream).
    volatile float inRms;
    volatile float outRms;
    volatile float autoGain;
    float autoExcessFrames;
    uint64_t lastCheckNs;
    volatile int selfCheckEvents;
    volatile int selfCheckReason;

    // Noise gate (about -70 dB) with a slow release.
    float gateGain;
    float gateAttackCoeff;
    float gateReleaseCoeff;

    // Duplicate-buffer guard: the same render must never be processed twice
    // when it shows up through both the wrapped block and AudioUnitRender.
    const void *lastBufferPtr;
    UInt32 lastBufferBytes;
    UInt32 lastBufferFrames;
    uint64_t lastBufferNs;
    uint64_t lastBufferSig;
    const void *lastOwner;
    uint64_t lastRenderKey;

    // Realtime performance governor (processing time vs block duration).
    volatile float perfRatioEma;
    volatile float perfLastMs;
    volatile int perfLevel; // 0 full, 1 light, 2 EQ only
    uint64_t perfLowSinceNs;
    volatile int perfEvents;

    // Transient detector: peak above 1.0 after the limiter.
    volatile int transientEvents;
    float transientPeak;
    uint64_t transientWindowStartNs;
    int transientWindowCount;
    int isolationStage; // 0 none, 1 reverb off, 2 +delay off, 3 +exciter off
    uint64_t isolationSinceNs;
    int isolationTransients;
    volatile int isolationEvents;

    // Snapshot switch: short dry->wet fade so a parameter change cannot pop.
    const void *snapshotSeen;
    uint32_t snapshotKey;
    float switchFade;

    // Per-effect long-term stability: wet is capped and can be trimmed further
    // when an effect's output/input energy keeps growing.
    float reverbWetScale;
    float delayWetScale;
    float maxWetScale;
    float reverbInRms, reverbOutRms, reverbExcess;
    float delayInRms, delayOutRms, delayExcess;
    float maxInRms, maxOutRms, maxExcess;
    int reverbGuardFired, delayGuardFired, maxGuardFired;
    volatile int effectGuardEvents;
    volatile int effectGuardReason;
    float silenceFrames;

    SFDBiquadState eqState[SFD_MAX_CHANNELS][SFD_EQ_BANDS];
    float exciterLP[SFD_MAX_CHANNELS];
    SFMaxDSPState maxState;

    // Deinterleave / convert scratch for non-float32 buffers.  Preallocated so
    // the realtime callback never touches the allocator.
    float convertScratch[SFD_MAX_CHANNELS][SFD_MAX_FRAMES];

    // Very short Haas delay for the Tesla spatial presets.
    float *spatialBuffer[SFD_MAX_CHANNELS];
    UInt32 spatialCapacity;
    UInt32 spatialIndex;

    float *delayBuffer[SFD_MAX_CHANNELS];
    UInt32 delayCapacity;
    UInt32 delayWrite;
    float delayLP[SFD_MAX_CHANNELS];

    float *combBuffer[SFD_MAX_CHANNELS][SFD_COMB];
    UInt32 combLength[SFD_MAX_CHANNELS][SFD_COMB];
    UInt32 combIndex[SFD_MAX_CHANNELS][SFD_COMB];
    float combLP[SFD_MAX_CHANNELS][SFD_COMB];

    float *allpassBuffer[SFD_MAX_CHANNELS][SFD_ALLPASS];
    UInt32 allpassLength[SFD_MAX_CHANNELS][SFD_ALLPASS];
    UInt32 allpassIndex[SFD_MAX_CHANNELS][SFD_ALLPASS];
} SFDState;

static SFDState *gSFDState;
volatile uint64_t gSFAppliedFrames;
volatile int gSFDDuplicateSkips;
static volatile int gSFDHasClasses;
static volatile int gSFDHooksInstalled;

// Immutable parameter snapshot: the main thread builds it completely, then
// flips this pointer.  The audio thread only ever reads the snapshot it got.
static SFDParams * volatile gSFDSnapshot;
#define SFD_MAX_RETIRED 16
typedef struct {
    SFDParams *params;
    uint64_t retiredNs;
} SFDRetiredSnapshot;
static SFDRetiredSnapshot gSFDRetired[SFD_MAX_RETIRED];
static volatile uint64_t gSFDSnapshotVersion;

// Which callback owner is actually playing is judged from callback frequency;
// other owners are passed through untouched.
#define SFD_MAX_OWNERS 4
typedef struct {
    const void *owner;
    uint64_t lastNs;
    uint64_t intervalNs;
    // Feedback detector: if the same buffer returns already containing our own
    // last output, that path is switched to read-only (no write-back).
    const void *lastWritePtr;
    uint64_t lastWriteSig;
    uint64_t lastWriteNs;
    int readOnly;
} SFDOwnerStat;
static SFDOwnerStat gSFDOwners[SFD_MAX_OWNERS];
static volatile const void *gSFDActiveOwner;
static volatile int gSFDOwnerChanges;
static volatile int gSFDPendingReset;

static IMP gVEAudioUnitSetUnitOrig;
static IMP gVEAudioUnitGetUnitOrig;
static IMP gVEAudioUnitSetNextOrig;
static IMP gVEAudioUnitGetNextOrig;
static IMP gVEAudioQueueSetUnitOrig;
static IMP gVEAudioQueueGetUnitOrig;
static IMP gVEAudioQueueSetNextOrig;
static IMP gVEAudioQueueGetNextOrig;
static IMP gVEAudioUnitInitOrig;
static IMP gVEAudioQueueInitOrig;
static volatile int gVEAudioUnitHooked;
static volatile int gVEAudioQueueHooked;

#define SFD_MAX_WRAPPERS 256
typedef struct {
    const void *original;
    const void *wrapper;
    int queueStyle;
    volatile int ready;
} SFDWrapperEntry;
static SFDWrapperEntry gSFDWrappers[SFD_MAX_WRAPPERS];
static volatile int gSFDWrapperCount;
static volatile int gSFDWrappedBlocks;
static volatile int gSFDMethodsWrapped;
static volatile int gSFDUnitClassFound;
static volatile int gSFDQueueClassFound;
static volatile uint64_t gSFDWrapperCalls;
static volatile int gSFDInProcess;
static volatile int gSFDInstanceCount;
static const char *(*gSFDBlockSignatureFn)(void *);

static Ivar gSFDUnitIvarUnit;
static Ivar gSFDUnitIvarNext;
static Ivar gSFDQueueIvarUnit;
static Ivar gSFDQueueIvarNext;
static volatile int gSFDUnitIvarsResolved;
static volatile int gSFDQueueIvarsResolved;

#define SFD_MAX_RENDER_ENTRIES 32
typedef struct {
    const void *instance;
    const void *originalUnit;
    AudioUnit unit;
    volatile int ready;
    volatile int installed;
    volatile int noUnitLogged;
    volatile int failureLogged;
} SFDRenderEntry;
static SFDRenderEntry gSFDRenderEntries[SFD_MAX_RENDER_ENTRIES];
static volatile int gSFDRenderCount;

#pragma mark - DSP helpers

static inline float SFDClamp(float value, float low, float high) {
    if (value < low) return low;
    if (value > high) return high;
    return value;
}

static inline uint64_t SFDNowNs(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static mach_timebase_info_data_t gSFDTimebase;
__attribute__((constructor)) static void SFDTimebaseInit(void) {
    mach_timebase_info(&gSFDTimebase);
}

static inline double SFDTicksToSeconds(uint64_t ticks) {
    if (gSFDTimebase.denom == 0) return (double)ticks / 1000000000.0;
    return (double)ticks * (double)gSFDTimebase.numer /
           (double)gSFDTimebase.denom / 1000000000.0;
}

#pragma mark - Snapshot (main thread publishes, realtime only reads)

static void SFDFlushRetiredSnapshots(void) {
    uint64_t now = SFDNowNs();
    for (int i = 0; i < SFD_MAX_RETIRED; i++) {
        SFDParams *params = gSFDRetired[i].params;
        if (params && now - gSFDRetired[i].retiredNs > 2000000000ull) {
            gSFDRetired[i].params = NULL;
            free(params);
        }
    }
}

static void SFDRetireSnapshot(SFDParams *params) {
    if (!params) return;
    for (int i = 0; i < SFD_MAX_RETIRED; i++) {
        if (gSFDRetired[i].params == NULL) {
            gSFDRetired[i].params = params;
            gSFDRetired[i].retiredNs = SFDNowNs();
            return;
        }
    }
    // No free slot: flush, then retry.  Anything still busy is simply leaked
    // (never freed while the audio thread might hold it).
    SFDFlushRetiredSnapshots();
    for (int i = 0; i < SFD_MAX_RETIRED; i++) {
        if (gSFDRetired[i].params == NULL) {
            gSFDRetired[i].params = params;
            gSFDRetired[i].retiredNs = SFDNowNs();
            return;
        }
    }
}

static SFDParams *SFDCurrentSnapshot(void) {
    return __atomic_load_n(&gSFDSnapshot, __ATOMIC_ACQUIRE);
}

#pragma mark - Owner selection (only the playing callback is processed)

static SFDOwnerStat *SFDOwnerSlot(const void *owner, BOOL create) {
    if (!owner) return NULL;
    int freeIndex = -1;
    for (int i = 0; i < SFD_MAX_OWNERS; i++) {
        if (gSFDOwners[i].owner == owner) return &gSFDOwners[i];
        if (!gSFDOwners[i].owner && freeIndex < 0) freeIndex = i;
    }
    if (!create) return NULL;
    if (freeIndex < 0) {
        freeIndex = 0;
        uint64_t oldest = gSFDOwners[0].lastNs;
        for (int i = 1; i < SFD_MAX_OWNERS; i++) {
            if (gSFDOwners[i].lastNs < oldest) {
                oldest = gSFDOwners[i].lastNs;
                freeIndex = i;
            }
        }
        gSFDOwners[freeIndex].owner = NULL;
    }
    const void *expected = NULL;
    if (!__atomic_compare_exchange_n(&gSFDOwners[freeIndex].owner, &expected,
                                     owner, false, __ATOMIC_ACQ_REL,
                                     __ATOMIC_ACQUIRE)) {
        return SFDOwnerSlot(owner, NO);
    }
    gSFDOwners[freeIndex].lastNs = 0;
    gSFDOwners[freeIndex].intervalNs = 0;
    return &gSFDOwners[freeIndex];
}

static BOOL SFDOwnerShouldProcess(const void *owner) {
    if (!owner) return YES;
    uint64_t now = SFDNowNs();
    SFDOwnerStat *mine = SFDOwnerSlot(owner, YES);
    if (!mine) return YES;
    uint64_t delta = mine->lastNs ? now - mine->lastNs : 0;
    if (delta > 0) {
        mine->intervalNs = mine->intervalNs ? (mine->intervalNs * 3 + delta) / 4
                                            : delta;
    }
    mine->lastNs = now;

    const void *active = (const void *)__atomic_load_n(&gSFDActiveOwner,
                                                       __ATOMIC_ACQUIRE);
    if (!active || active == owner) {
        if (active != owner) {
            __atomic_store_n(&gSFDActiveOwner, owner, __ATOMIC_RELEASE);
            __atomic_store_n(&gSFDPendingReset, 1, __ATOMIC_RELEASE);
            __atomic_add_fetch(&gSFDOwnerChanges, 1, __ATOMIC_RELAXED);
        }
        return YES;
    }
    SFDOwnerStat *activeSlot = SFDOwnerSlot(active, NO);
    BOOL stale = !activeSlot || now - activeSlot->lastNs > 200000000ull;
    BOOL faster = activeSlot && mine->intervalNs && activeSlot->intervalNs &&
                  mine->intervalNs * 2 < activeSlot->intervalNs;
    if (stale || faster) {
        __atomic_store_n(&gSFDActiveOwner, owner, __ATOMIC_RELEASE);
        __atomic_store_n(&gSFDPendingReset, 1, __ATOMIC_RELEASE);
        __atomic_add_fetch(&gSFDOwnerChanges, 1, __ATOMIC_RELAXED);
        return YES;
    }
    return NO;
}

// Frame-based gray trigger with a 1.2 s wall-clock backstop, so a missing or
// unexpected callback rate can never leave the gray phase stuck forever.
static void SFDEndGrayIfDue(SFDState *state) {
    if (!__atomic_load_n(&state->grayActive, __ATOMIC_ACQUIRE)) {
        return;
    }
    if (__atomic_load_n(&state->graySeenFrames, __ATOMIC_ACQUIRE) >=
        __atomic_load_n(&state->grayTargetFrames, __ATOMIC_ACQUIRE)) {
        __atomic_store_n(&state->grayActive, 0, __ATOMIC_RELEASE);
        return;
    }
    uint64_t start = __atomic_load_n(&state->grayStartNs, __ATOMIC_ACQUIRE);
    if (start != 0 && SFDNowNs() - start >= 1200000000ull) {
        __atomic_store_n(&state->grayActive, 0, __ATOMIC_RELEASE);
    }
}

static void SFDResetRuntimeState(SFDState *state) {
    if (!state) return;
    BOOL firstTime = __atomic_load_n(&state->runtimeInitialized, __ATOMIC_ACQUIRE) == 0;
    memset(state->eqState, 0, sizeof(state->eqState));
    memset(state->exciterLP, 0, sizeof(state->exciterLP));
    memset(state->delayLP, 0, sizeof(state->delayLP));
    memset(state->combLP, 0, sizeof(state->combLP));
    memset(state->combIndex, 0, sizeof(state->combIndex));
    memset(state->allpassIndex, 0, sizeof(state->allpassIndex));
    state->delayWrite = 0;
    memset(state->dcX1, 0, sizeof(state->dcX1));
    memset(state->dcY1, 0, sizeof(state->dcY1));
    memset(&state->maxState, 0, sizeof(state->maxState));
    SFMaxResetState(&state->maxState);
    if (!firstTime) {
        for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
            if (state->delayBuffer[c] && state->delayCapacity) {
                memset(state->delayBuffer[c], 0,
                       state->delayCapacity * sizeof(float));
            }
            for (int k = 0; k < SFD_COMB; k++) {
                if (state->combBuffer[c][k] && state->combLength[c][k]) {
                    memset(state->combBuffer[c][k], 0,
                           state->combLength[c][k] * sizeof(float));
                }
            }
            for (int a = 0; a < SFD_ALLPASS; a++) {
                if (state->allpassBuffer[c][a] && state->allpassLength[c][a]) {
                    memset(state->allpassBuffer[c][a], 0,
                           state->allpassLength[c][a] * sizeof(float));
                }
            }
            if (state->spatialBuffer[c] && state->spatialCapacity) {
                memset(state->spatialBuffer[c], 0,
                       state->spatialCapacity * sizeof(float));
            }
        }
    }
    state->spatialIndex = 0;
    state->lastPeak = 0.0f;
    state->limiterGain = 1.0f;
    state->autoGain = 1.0f;
    state->inRms = 0.0f;
    state->outRms = 0.0f;
    state->autoExcessFrames = 0.0f;
    state->gateGain = 1.0f;
    state->reverbWetScale = 1.0f;
    state->delayWetScale = 1.0f;
    state->maxWetScale = 1.0f;
    state->reverbInRms = 0.0f;
    state->reverbOutRms = 0.0f;
    state->reverbExcess = 0.0f;
    state->delayInRms = 0.0f;
    state->delayOutRms = 0.0f;
    state->delayExcess = 0.0f;
    state->maxInRms = 0.0f;
    state->maxOutRms = 0.0f;
    state->maxExcess = 0.0f;
    state->reverbGuardFired = 0;
    state->delayGuardFired = 0;
    state->maxGuardFired = 0;
    state->silenceFrames = 0.0f;
    state->lastOwner = NULL;
    state->lastRenderKey = 0;
    state->lastBufferNs = 0;
    state->snapshotSeen = NULL;
    state->switchFade = 1.0f;
    __atomic_store_n(&state->runtimeInitialized, 1, __ATOMIC_RELEASE);
    __atomic_add_fetch(&state->stateResets, 1, __ATOMIC_RELAXED);
}

static BOOL SFDStateHealthy(SFDState *state) {
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        if (!isfinite(state->delayLP[c]) || fabsf(state->delayLP[c]) > 8.0f) return NO;
        if (!isfinite(state->exciterLP[c]) || fabsf(state->exciterLP[c]) > 8.0f) return NO;
        if (!isfinite(state->dcX1[c]) || fabsf(state->dcX1[c]) > 8.0f) return NO;
        if (!isfinite(state->dcY1[c]) || fabsf(state->dcY1[c]) > 8.0f) return NO;
        for (int b = 0; b < SFD_EQ_BANDS; b++) {
            SFDBiquadState *bq = &state->eqState[c][b];
            if (!isfinite(bq->x1) || !isfinite(bq->x2) ||
                !isfinite(bq->y1) || !isfinite(bq->y2)) return NO;
            if (fabsf(bq->x1) > 8.0f || fabsf(bq->x2) > 8.0f ||
                fabsf(bq->y1) > 8.0f || fabsf(bq->y2) > 8.0f) return NO;
        }
        for (int k = 0; k < SFD_COMB; k++) {
            if (!isfinite(state->combLP[c][k]) || fabsf(state->combLP[c][k]) > 8.0f) {
                return NO;
            }
        }
    }
    if (!isfinite(state->maxState.gain) || state->maxState.gain <= 0.0f ||
        state->maxState.gain > 8.0f) return NO;
    if (!isfinite(state->maxState.envelope) || fabsf(state->maxState.envelope) > 8.0f) {
        return NO;
    }
    if (!isfinite(state->limiterGain) || state->limiterGain <= 0.0f ||
        state->limiterGain > 1.001f) return NO;
    if (!isfinite(state->autoGain) || state->autoGain <= 0.0f ||
        state->autoGain > 1.001f) return NO;
    if (!isfinite(state->gateGain) || state->gateGain < 0.0f ||
        state->gateGain > 1.001f) return NO;
    if (!isfinite(state->inRms) || state->inRms < 0.0f || state->inRms > 8.0f) {
        return NO;
    }
    if (!isfinite(state->outRms) || state->outRms < 0.0f || state->outRms > 8.0f) {
        return NO;
    }
    if (!isfinite(state->reverbWetScale) || state->reverbWetScale < 0.0f ||
        state->reverbWetScale > 1.001f) return NO;
    if (!isfinite(state->delayWetScale) || state->delayWetScale < 0.0f ||
        state->delayWetScale > 1.001f) return NO;
    if (!isfinite(state->maxWetScale) || state->maxWetScale < 0.0f ||
        state->maxWetScale > 1.001f) return NO;
    return YES;
}

static void SFDConfigureFormat(SFDState *state, float sampleRate,
                               UInt32 channels, int planar) {
    float sr = sampleRate;
    if (!(sr >= 8000.0f && sr <= 192000.0f)) {
        sr = state->reportedSampleRate;
    }
    if (!(sr >= 8000.0f && sr <= 192000.0f)) {
        sr = SFD_SAMPLE_RATE;
    }
    state->dcR = SFDClamp(1.0f - 2.0f * (float)M_PI * 20.0f / sr, 0.99f, 0.9999f);
    state->limiterAttackCoeff = SFDClamp(expf(-1.0f / (0.001f * sr)), 0.0f, 0.99999f);
    state->limiterReleaseCoeff = SFDClamp(expf(-1.0f / (0.200f * sr)), 0.0f, 0.99999f);
    state->gateAttackCoeff = SFDClamp(expf(-1.0f / (0.005f * sr)), 0.0f, 0.99999f);
    state->gateReleaseCoeff = SFDClamp(expf(-1.0f / (0.300f * sr)), 0.0f, 0.99999f);
    if (!(state->gateGain >= 0.0f && state->gateGain <= 1.0f)) {
        state->gateGain = 1.0f;
    }
    state->lastChannels = channels;
    state->lastPlanar = planar;
}

void SFDReportSampleRate(double sampleRate) {
    SFDState *state = gSFDState;
    if (!state || !isfinite(sampleRate)) return;
    if (sampleRate < 8000.0 || sampleRate > 192000.0) return;
    if (fabs(sampleRate - state->reportedSampleRate) > 1.0) {
        state->reportedSampleRate = (float)sampleRate;
        __atomic_store_n(&state->formatDirty, 1, __ATOMIC_RELEASE);
    }
}

static void SFDApplyContinuousLimiter(SFDState *state, float **data, UInt32 frames,
                                      UInt32 channels, int planar,
                                      const SFDParams *params) {
    if (!params->maxLimiter) {
        return;
    }
    float gain = state->limiterGain;
    if (!isfinite(gain) || gain <= 0.0f || gain > 1.0f) gain = 1.0f;
    float attack = state->limiterAttackCoeff;
    float release = state->limiterReleaseCoeff;
    if (!(attack > 0.0f && attack < 1.0f)) attack = 0.999f;
    if (!(release > 0.0f && release < 1.0f)) release = 0.9999f;
    const float threshold = 0.95f;
    float peakHold = state->lastPeak;
    for (UInt32 i = 0; i < frames; i++) {
        float peak = 0.0f;
        for (UInt32 c = 0; c < channels; c++) {
            float value = planar ? data[c][i] : data[0][i * channels + c];
            float magnitude = fabsf(value);
            if (magnitude > peak) peak = magnitude;
        }
        float target = peak > threshold ? threshold / peak : 1.0f;
        if (target < gain) {
            gain = attack * gain + (1.0f - attack) * target;
        } else {
            gain = release * gain + (1.0f - release) * target;
        }
        if (!isfinite(gain) || gain <= 0.0f) gain = 1.0f;
        if (gain > 1.0f) gain = 1.0f;
        float outputPeak = peak * gain;
        if (outputPeak > peakHold) {
            peakHold = outputPeak;
        } else {
            peakHold *= 0.99995f;
        }
        for (UInt32 c = 0; c < channels; c++) {
            float value = planar ? data[c][i] : data[0][i * channels + c];
            value = value * gain;
            if (value > 1.0f) value = 1.0f;
            if (value < -1.0f) value = -1.0f;
            if (planar) {
                data[c][i] = value;
            } else {
                data[0][i * channels + c] = value;
            }
        }
    }
    state->limiterGain = gain;
    state->lastPeak = peakHold;
}

static void SFDComputePeaking(float sampleRate, float frequency, float gainDB,
                              float q, SFDBiquad *coeff) {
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
    float a0 = 1.0f + alpha / A;
    coeff->b0 = (1.0f + alpha * A) / a0;
    coeff->b1 = (-2.0f * cosw) / a0;
    coeff->b2 = (1.0f - alpha * A) / a0;
    coeff->a1 = (-2.0f * cosw) / a0;
    coeff->a2 = (1.0f - alpha / A) / a0;
}

static inline float SFDBiquadStepRaw(SFDBiquadState *state,
                                     const SFDBiquad *coeff, float input) {
    float output = coeff->b0 * input + coeff->b1 * state->x1 +
                   coeff->b2 * state->x2 - coeff->a1 * state->y1 -
                   coeff->a2 * state->y2;
    state->x2 = state->x1;
    state->x1 = input;
    state->y2 = state->y1;
    state->y1 = output;
    return output;
}

static inline float SFDReverbStep(SFDState *state, UInt32 channel, float input,
                                  const SFDParams *params, float wet) {
    float sum = 0.0f;
    for (int k = 0; k < SFD_COMB; k++) {
        UInt32 index = state->combIndex[channel][k];
        float delayed = state->combBuffer[channel][k][index];
        state->combLP[channel][k] = delayed * 0.75f +
                                    state->combLP[channel][k] * 0.25f;
        // Feedback stays well inside the stable range and is always damped.
        float feedback = params->combFeedback[channel][k];
        if (!isfinite(feedback)) feedback = 0.0f;
        if (feedback > 0.92f) feedback = 0.92f;
        if (feedback < 0.0f) feedback = 0.0f;
        float feed = input;
        if (fabsf(feed) < 1e-7f) feed = 0.0f; // no DC/denormal feeding the loop
        state->combBuffer[channel][k][index] =
            feed + state->combLP[channel][k] * feedback;
        index++;
        if (index >= state->combLength[channel][k]) index = 0;
        state->combIndex[channel][k] = index;
        sum += delayed;
    }
    float value = sum * 0.25f;
    for (int a = 0; a < SFD_ALLPASS; a++) {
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
    return input * (1.0f - wet) + value * wet;
}

static void SFDProcessChannelEQ(SFDState *state, UInt32 channel, float *samples,
                                UInt32 frames, const SFDParams *params) {
    SFDBiquadState *biquads = state->eqState[channel];
    for (UInt32 i = 0; i < frames; i++) {
        float value = samples[i];
        for (int b = 0; b < SFD_EQ_BANDS; b++) {
            value = SFDBiquadStepRaw(&biquads[b], &params->eq[b], value);
        }
        samples[i] = value * params->eqGain;
    }
}

static void SFDProcessDelay(SFDState *state, float **data, UInt32 frames,
                            UInt32 channels, int planar, const SFDParams *params,
                            float wet) {
    UInt32 delaySamples = (UInt32)(params->delayTime * SFD_SAMPLE_RATE);
    if (delaySamples < 1) delaySamples = 1;
    if (delaySamples >= state->delayCapacity) delaySamples = state->delayCapacity - 1;
    float feedback = params->delayFeedback;
    if (!isfinite(feedback)) feedback = 0.0f;
    if (feedback > 0.85f) feedback = 0.85f;
    if (feedback < -0.85f) feedback = -0.85f;
    for (UInt32 i = 0; i < frames; i++) {
        UInt32 read = (state->delayWrite + state->delayCapacity - delaySamples) %
                      state->delayCapacity;
        for (UInt32 c = 0; c < channels; c++) {
            float input = planar ? data[c][i] : data[0][i * channels + c];
            float delayed = state->delayBuffer[c][read];
            state->delayLP[c] = delayed * (1.0f - params->delayLPAlpha) +
                                state->delayLP[c] * params->delayLPAlpha;
            float feed = fabsf(input) < 1e-7f ? 0.0f : input;
            state->delayBuffer[c][state->delayWrite] =
                feed + state->delayLP[c] * feedback;
            float output = input * (1.0f - wet) + delayed * wet;
            if (planar) {
                data[c][i] = output;
            } else {
                data[0][i * channels + c] = output;
            }
        }
        state->delayWrite++;
        if (state->delayWrite >= state->delayCapacity) state->delayWrite = 0;
    }
}

static void SFDProcessMax(SFDState *state, float **data, UInt32 frames,
                          UInt32 channels, int planar, const SFDParams *params) {
    if (!params->maxEnabled) {
        return;
    }
    SFMaxDSPProcess(&state->maxState, &params->maxParams, data, frames,
                    channels, planar);
}

// Noise gate: about -70 dBFS with a slow release.  Quiet passages that stay
// above the threshold are not chopped, only a rising noise floor is pulled down.
static void SFDProcessNoiseGate(SFDState *state, float **data, UInt32 frames,
                                UInt32 channels, int planar) {
    const float threshold = 0.00031622776f; // -70 dBFS
    float gate = state->gateGain;
    if (!(gate >= 0.0f && gate <= 1.0f)) gate = 1.0f;
    float attack = state->gateAttackCoeff;
    float release = state->gateReleaseCoeff;
    if (!(attack > 0.0f && attack < 1.0f)) attack = 0.9958f;
    if (!(release > 0.0f && release < 1.0f)) release = 0.99993f;
    for (UInt32 i = 0; i < frames; i++) {
        float peak = 0.0f;
        for (UInt32 c = 0; c < channels; c++) {
            float value = planar ? data[c][i] : data[0][i * channels + c];
            float magnitude = fabsf(value);
            if (magnitude > peak) peak = magnitude;
        }
        if (peak > threshold) {
            gate = attack * gate + (1.0f - attack);
        } else {
            gate = release * gate;
        }
        if (!(gate >= 0.0f && gate <= 1.0f)) gate = 1.0f;
        if (gate > 1.0f) gate = 1.0f;
        for (UInt32 c = 0; c < channels; c++) {
            if (planar) {
                data[c][i] *= gate;
            } else {
                data[0][i * channels + c] *= gate;
            }
        }
    }
    state->gateGain = gate;
}

// Long-term automatic gain: sliding output/input RMS, trimmed while the ratio
// stays above 1.5 so a hidden feedback loop cannot make the level creep up.
static void SFDUpdateAutoGain(SFDState *state, float inRms, float outRms,
                              UInt32 frames) {
    float sr = state->reportedSampleRate;
    if (!(sr >= 8000.0f && sr <= 192000.0f)) sr = SFD_SAMPLE_RATE;
    float coeff = expf(-(float)frames / (0.5f * sr));
    if (!(coeff > 0.0f && coeff < 1.0f)) coeff = 0.99f;
    state->inRms = coeff * state->inRms + (1.0f - coeff) * inRms;
    state->outRms = coeff * state->outRms + (1.0f - coeff) * outRms;
    float gain = state->autoGain;
    if (!(gain > 0.0f && gain <= 1.0f)) gain = 1.0f;
    float ratio = state->outRms / (state->inRms + 1e-9f);
    if (ratio > 1.5f && state->inRms > 1e-5f) {
        state->autoExcessFrames += (float)frames;
    } else {
        state->autoExcessFrames = 0.0f;
        if (ratio < 1.2f) {
            gain = fminf(1.0f, gain * 1.002f);
        }
    }
    if (state->autoExcessFrames > 2.0f * sr) {
        gain = fmaxf(0.25f, gain * 0.995f);
    }
    state->autoGain = gain;
}

static void SFDApplyAutoGain(SFDState *state, float **data, UInt32 frames,
                             UInt32 channels, int planar) {
    float gain = state->autoGain;
    if (!(gain > 0.0f && gain <= 1.0f)) gain = 1.0f;
    if (gain >= 0.9999f) return;
    for (UInt32 c = 0; c < channels; c++) {
        for (UInt32 i = 0; i < frames; i++) {
            if (planar) data[c][i] *= gain;
            else data[0][i * channels + c] *= gain;
        }
    }
}

static float SFDMeasureRms(float **data, UInt32 frames, UInt32 channels,
                           int planar) {
    if (frames == 0 || channels == 0) return 0.0f;
    float sum = 0.0f;
    for (UInt32 c = 0; c < channels; c++) {
        for (UInt32 i = 0; i < frames; i++) {
            float value = planar ? data[c][i] : data[0][i * channels + c];
            sum += value * value;
        }
    }
    float mean = sum / ((float)frames * (float)channels);
    return mean > 0.0f ? sqrtf(mean) : 0.0f;
}

static void SFDProcessBalanceLimit(SFDState *state, float **data, UInt32 frames,
                                   UInt32 channels, int planar, const SFDParams *params) {
    if (params->balanceL != 1.0f && channels >= 1) {
        for (UInt32 i = 0; i < frames; i++) {
            if (planar) {
                data[0][i] *= params->balanceL;
            } else {
                data[0][i * channels] *= params->balanceL;
            }
        }
    }
    if (params->balanceR != 1.0f && channels >= 2) {
        for (UInt32 i = 0; i < frames; i++) {
            if (planar) {
                data[1][i] *= params->balanceR;
            } else {
                data[0][i * channels + 1] *= params->balanceR;
            }
        }
    }
    // 20 Hz DC blocker at the end of the chain.
    float r = state->dcR;
    if (!(r > 0.9f && r < 1.0f)) r = 0.997f;
    for (UInt32 c = 0; c < channels; c++) {
        float x1 = state->dcX1[c];
        float y1 = state->dcY1[c];
        for (UInt32 i = 0; i < frames; i++) {
            float input = planar ? data[c][i] : data[0][i * channels + c];
            float output = input - x1 + r * y1;
            x1 = input;
            y1 = output;
            if (planar) {
                data[c][i] = y1;
            } else {
                data[0][i * channels + c] = y1;
            }
        }
        state->dcX1[c] = x1;
        state->dcY1[c] = y1;
    }
    SFDProcessNoiseGate(state, data, frames, channels, planar);
    SFDApplyAutoGain(state, data, frames, channels, planar);
    SFDApplyContinuousLimiter(state, data, frames, channels, planar, params);
}

static inline float SFDSampleRateForState(SFDState *state) {
    float sr = state->reportedSampleRate;
    if (!(sr >= 8000.0f && sr <= 192000.0f)) sr = SFD_SAMPLE_RATE;
    return sr;
}

// Only discrete on/off changes need the 5 ms de-click fade.  Continuous
// slider moves must not fade the output on every step.
static inline uint32_t SFDSwitchKey(const SFDParams *params) {
    if (!params) return 0;
    uint32_t key = 0;
    if (params->enabled) key |= 1u;
    if (params->bypass) key |= 2u;
    if (params->eqEnabled) key |= 4u;
    if (params->reverbEnabled) key |= 8u;
    if (params->delayEnabled) key |= 16u;
    if (params->maxEnabled) key |= 32u;
    if (params->maxLimiter) key |= 64u;
    return key;
}

// Reverb / delay wet is hard-capped at 0.6 and can be trimmed further by the
// per-effect energy guard.
static inline float SFDWetLimit(float wet, float scale) {
    if (!isfinite(wet) || wet <= 0.0f) return 0.0f;
    if (wet > 0.6f) wet = 0.6f;
    if (!isfinite(scale) || scale <= 0.0f) return 0.0f;
    if (scale > 1.0f) scale = 1.0f;
    return wet * scale;
}

// Drops any reverb/delay tail so digital silence cannot keep a loop alive.
static void SFDClearFeedbackBuffers(SFDState *state) {
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        if (state->delayBuffer[c] && state->delayCapacity) {
            memset(state->delayBuffer[c], 0,
                   state->delayCapacity * sizeof(float));
        }
        state->delayLP[c] = 0.0f;
        for (int k = 0; k < SFD_COMB; k++) {
            if (state->combBuffer[c][k] && state->combLength[c][k]) {
                memset(state->combBuffer[c][k], 0,
                       state->combLength[c][k] * sizeof(float));
            }
            state->combLP[c][k] = 0.0f;
            state->combIndex[c][k] = 0;
        }
        for (int a = 0; a < SFD_ALLPASS; a++) {
            if (state->allpassBuffer[c][a] && state->allpassLength[c][a]) {
                memset(state->allpassBuffer[c][a], 0,
                       state->allpassLength[c][a] * sizeof(float));
            }
            state->allpassIndex[c][a] = 0;
        }
    }
    state->delayWrite = 0;
    state->silenceFrames = 0.0f;
}

// Tracks one effect's output/input energy ratio; while it stays above 2.5 the
// effect's wet is trimmed (floor 0.25), and the first crossing is logged.
static void SFDGuardEffect(SFDState *state, int which, float inRms, float outRms,
                           UInt32 frames, float sr, float *scale,
                           float *inSmooth, float *outSmooth, float *excess,
                           int *fired) {
    float coeff = expf(-(float)frames / (0.5f * sr));
    if (!(coeff > 0.0f && coeff < 1.0f)) coeff = 0.99f;
    *inSmooth = coeff * (*inSmooth) + (1.0f - coeff) * inRms;
    *outSmooth = coeff * (*outSmooth) + (1.0f - coeff) * outRms;
    float ratio = *outSmooth / (*inSmooth + 1e-9f);
    float value = *scale;
    if (!(value > 0.0f && value <= 1.0f)) value = 1.0f;
    if (ratio > 2.5f && *inSmooth > 1e-5f) {
        *excess += (float)frames;
        if (*excess > 2.0f * sr) {
            value = fmaxf(0.25f, value * 0.98f);
            if (value < 0.999f && !*fired) {
                *fired = 1;
                state->effectGuardReason = which;
                __atomic_add_fetch(&state->effectGuardEvents, 1,
                                   __ATOMIC_RELAXED);
            }
        }
    } else {
        *excess = 0.0f;
        if (ratio < 1.2f) {
            value = fminf(1.0f, value * 1.002f);
        }
        if (value > 0.999f) {
            *fired = 0;
        }
    }
    *scale = value;
}

// Tesla immersive presets: Mid/Side widening + short cross-feed + optional
// Haas delay.  This is real spatial processing, not extra reverb wet.
static void SFDProcessSpatial(SFDState *state, float **data, UInt32 frames,
                              UInt32 channels, const SFDParams *params,
                              float sr) {
    if (channels < 2 || !state->spatialCapacity) return;
    UInt32 cap = state->spatialCapacity;
    UInt32 delay = (UInt32)(params->spatialHaasMs * 0.001f * sr);
    if (delay < 1) delay = 1;
    if (delay >= cap) delay = cap - 1;
    float width = SFDClamp(params->spatialWidth, 0.0f, 1.0f);
    float cross = SFDClamp(params->spatialCross, 0.0f, 0.35f);
    float sideGain = 1.0f + width * 1.4f;
    UInt32 write = state->spatialIndex;
    if (write >= cap) write = 0;
    UInt32 read = write + cap - delay;
    if (read >= cap) read -= cap;
    for (UInt32 i = 0; i < frames; i++) {
        float left = data[0][i];
        float right = data[1][i];
        float delayedL = state->spatialBuffer[0][read];
        float delayedR = state->spatialBuffer[1][read];
        float mid = (left + right) * 0.5f;
        float side = (left - right) * 0.5f * sideGain;
        data[0][i] = mid + side + cross * delayedR;
        data[1][i] = mid - side + cross * delayedL;
        state->spatialBuffer[0][write] = left;
        state->spatialBuffer[1][write] = right;
        read++;
        if (read >= cap) read = 0;
        write++;
        if (write >= cap) write = 0;
    }
    state->spatialIndex = write;
}

static void SFDDispatchDSP(SFDState *state, float **data, UInt32 frames,
                           UInt32 channels, int planar, const SFDParams *params,
                           float preRms, float *outRms) {
    float sr = SFDSampleRateForState(state);
    if (preRms < 1e-5f) {
        state->silenceFrames += (float)frames;
        if (state->silenceFrames > 3.0f * sr) {
            SFDClearFeedbackBuffers(state);
        }
    } else {
        state->silenceFrames = 0.0f;
    }

    if (params->eqEnabled) {
        if (params->eqBandsActive) {
            for (UInt32 c = 0; c < channels; c++) {
                if (planar) {
                    SFDProcessChannelEQ(state, c, data[c], frames, params);
                } else {
                    // Interleaved: process one channel with a strided scratch pass.
                    SFDBiquadState *biquads = state->eqState[c];
                    for (UInt32 i = 0; i < frames; i++) {
                        UInt32 index = i * channels + c;
                        float value = data[0][index];
                        for (int b = 0; b < SFD_EQ_BANDS; b++) {
                            value = SFDBiquadStepRaw(&biquads[b], &params->eq[b], value);
                        }
                        data[0][index] = value * params->eqGain;
                    }
                }
            }
        } else if (params->eqGainActive) {
            // All bands flat: a single gain multiply is the whole EQ.
            float gain = params->eqGain;
            for (UInt32 c = 0; c < channels; c++) {
                for (UInt32 i = 0; i < frames; i++) {
                    if (planar) data[c][i] *= gain;
                    else data[0][i * channels + c] *= gain;
                }
            }
        }
    }

    BOOL spatialOn = planar && params->spatialEnabled && channels >= 2;
    if (spatialOn) {
        SFDProcessSpatial(state, data, frames, channels, params, sr);
    }

    // Performance governor and automatic isolation both narrow the chain;
    // the stricter of the two wins.
    int level = state->perfLevel;
    int isolated = state->isolationStage;
    BOOL allowReverb = level < 1 && isolated < 1;
    BOOL allowDelay = level < 2 && isolated < 2;
    BOOL allowMax = level < 2;
    BOOL allowExciter = level < 1 && isolated < 3;
    SFDParams lightParams;
    const SFDParams *maxParams = params;
    if (!allowMax) {
        maxParams = NULL;
    } else if (!allowExciter && params->maxEnabled) {
        lightParams = *params;
        lightParams.maxParams.exciter = 0.0f;
        maxParams = &lightParams;
    }

    BOOL reverbActive = allowReverb && params->reverbEnabled &&
                        params->reverbWet > 0.0f;
    BOOL delayActive = allowDelay && params->delayEnabled &&
                       params->delayWet > 0.0f;
    BOOL maxActive = maxParams && maxParams->maxEnabled;

    // Reuse one RMS measurement as the next stage's input so the chain does
    // not re-scan the buffer for every effect.
    float running = preRms;
    if ((reverbActive || delayActive || maxActive) &&
        (params->eqEnabled || spatialOn)) {
        if (params->eqBandsActive || spatialOn) {
            running = SFDMeasureRms(data, frames, channels, planar);
        } else if (params->eqGainActive) {
            running *= fabsf(params->eqGain);
        }
    }

    if (reverbActive) {
        float wet = SFDWetLimit(params->reverbWet, state->reverbWetScale);
        if (wet > 0.0f) {
            for (UInt32 c = 0; c < channels; c++) {
                for (UInt32 i = 0; i < frames; i++) {
                    float input = planar ? data[c][i] : data[0][i * channels + c];
                    float output = SFDReverbStep(state, c, input, params, wet);
                    if (planar) {
                        data[c][i] = output;
                    } else {
                        data[0][i * channels + c] = output;
                    }
                }
            }
            float stageRms = SFDMeasureRms(data, frames, channels, planar);
            SFDGuardEffect(state, 1, running, stageRms, frames, sr,
                           &state->reverbWetScale, &state->reverbInRms,
                           &state->reverbOutRms, &state->reverbExcess,
                           &state->reverbGuardFired);
            running = stageRms;
        }
    }
    if (delayActive) {
        float wet = SFDWetLimit(params->delayWet, state->delayWetScale);
        if (wet > 0.0f) {
            SFDProcessDelay(state, data, frames, channels, planar, params, wet);
            float stageRms = SFDMeasureRms(data, frames, channels, planar);
            SFDGuardEffect(state, 2, running, stageRms, frames, sr,
                           &state->delayWetScale, &state->delayInRms,
                           &state->delayOutRms, &state->delayExcess,
                           &state->delayGuardFired);
            running = stageRms;
        }
    }
    if (maxActive) {
        SFDProcessMax(state, data, frames, channels, planar, maxParams);
        float scale = state->maxWetScale;
        if (isfinite(scale) && scale > 0.0f && scale < 0.9999f) {
            for (UInt32 c = 0; c < channels; c++) {
                for (UInt32 i = 0; i < frames; i++) {
                    if (planar) data[c][i] *= scale;
                    else data[0][i * channels + c] *= scale;
                }
            }
        }
        float stageRms = SFDMeasureRms(data, frames, channels, planar);
        SFDGuardEffect(state, 3, running, stageRms, frames, sr,
                       &state->maxWetScale, &state->maxInRms,
                       &state->maxOutRms, &state->maxExcess,
                       &state->maxGuardFired);
        running = stageRms;
    }

    SFDProcessBalanceLimit(state, data, frames, channels, planar, params);
    if (outRms) {
        *outRms = SFDMeasureRms(data, frames, channels, planar);
    }
}

#pragma mark - Buffer format detection
//
// Nothing guarantees that the AwemeCore block callbacks hand us Float32.  If
// Int16 (or planar/interleaved mismatch) is treated as Float32, every sample
// decodes to noise, which is exactly the "电流杂音" that was reported.  So we
// detect the real shape from the AudioBufferList before touching a single
// sample, and anything we cannot prove is passed through untouched.

enum {
    SFDFmtUnknown = 0,
    SFDFmtF32Interleaved,
    SFDFmtF32Planar,
    SFDFmtI16Interleaved,
    SFDFmtI16Planar,
    SFDFmtI32Interleaved,
    SFDFmtI32Planar,
    SFDFmtI24Interleaved,
    SFDFmtI24Planar,
    SFDFmtF64Interleaved,
    SFDFmtF64Planar
};

typedef struct {
    int kind;
    UInt32 channels;
    UInt32 frames;
    int planar;
    int bps;
} SFDFmtInfo;

typedef struct {
    const uint8_t *base[SFD_MAX_CHANNELS];
    UInt32 bytes[SFD_MAX_CHANNELS];
    UInt32 buffers;
    UInt32 channels;
    int planar;
} SFDRawLayout;

static int SFDFmtBytesPerSample(int kind) {
    switch (kind) {
        case SFDFmtF32Interleaved:
        case SFDFmtF32Planar:
        case SFDFmtI32Interleaved:
        case SFDFmtI32Planar:
            return 4;
        case SFDFmtI16Interleaved:
        case SFDFmtI16Planar:
            return 2;
        case SFDFmtI24Interleaved:
        case SFDFmtI24Planar:
            return 3;
        case SFDFmtF64Interleaved:
        case SFDFmtF64Planar:
            return 8;
    }
    return 0;
}

static const char *SFDFmtName(int kind) {
    switch (kind) {
        case SFDFmtF32Interleaved:
        case SFDFmtF32Planar:
            return "f32";
        case SFDFmtI16Interleaved:
        case SFDFmtI16Planar:
            return "i16";
        case SFDFmtI32Interleaved:
        case SFDFmtI32Planar:
            return "i32";
        case SFDFmtI24Interleaved:
        case SFDFmtI24Planar:
            return "i24";
        case SFDFmtF64Interleaved:
        case SFDFmtF64Planar:
            return "f64";
    }
    return "未知";
}

static BOOL SFDRawLayoutOf(AudioBufferList *ioData, SFDRawLayout *out) {
    if (!ioData || !out || ioData->mNumberBuffers == 0 ||
        ioData->mNumberBuffers > SFD_MAX_CHANNELS) {
        return NO;
    }
    UInt32 count = ioData->mNumberBuffers;
    if (count == 1) {
        UInt32 channels = ioData->mBuffers[0].mNumberChannels;
        if (channels < 1 || channels > SFD_MAX_CHANNELS) return NO;
        if (!ioData->mBuffers[0].mData ||
            ioData->mBuffers[0].mDataByteSize == 0) return NO;
        out->buffers = 1;
        out->channels = channels;
        out->planar = 0;
        out->base[0] = ioData->mBuffers[0].mData;
        out->bytes[0] = ioData->mBuffers[0].mDataByteSize;
        return YES;
    }
    // Separate buffers: each must be one mono channel, otherwise we cannot
    // reason about the layout and the caller passes the audio through.
    for (UInt32 c = 0; c < count; c++) {
        if (ioData->mBuffers[c].mNumberChannels != 1) return NO;
        if (!ioData->mBuffers[c].mData ||
            ioData->mBuffers[c].mDataByteSize == 0) return NO;
        out->base[c] = ioData->mBuffers[c].mData;
        out->bytes[c] = ioData->mBuffers[c].mDataByteSize;
    }
    out->buffers = count;
    out->channels = count;
    out->planar = 1;
    return YES;
}

// Integer PCM bit patterns decode to huge or denormal floats, so a few samples
// are enough to reject them.  Digital silence (all zero) is valid float too.
static BOOL SFDFloatPlausible(const uint8_t *base, UInt32 samples, int bps) {
    if (!base || samples == 0) return NO;
    UInt32 limit = samples < 96 ? samples : 96;
    int signal = 0;
    int nonzeroTiny = 0;
    for (UInt32 i = 0; i < limit; i++) {
        if (bps == 4) {
            float value;
            memcpy(&value, base + (size_t)i * 4, 4);
            if (!isfinite(value) || fabsf(value) > 64.0f) return NO;
            if (fabsf(value) >= 1e-6f) signal++;
            else if (value != 0.0f) nonzeroTiny++;
        } else {
            double value;
            memcpy(&value, base + (size_t)i * 8, 8);
            if (!isfinite(value) || fabs(value) > 64.0) return NO;
            if (fabs(value) >= 1e-6) signal++;
            else if (value != 0.0) nonzeroTiny++;
        }
    }
    if (signal > 0) return YES;
    return nonzeroTiny == 0;
}

static BOOL SFDReadIntSample(const uint8_t *base, UInt32 index, int bps,
                             int32_t *out) {
    switch (bps) {
        case 2: {
            int16_t value;
            memcpy(&value, base + (size_t)index * 2, 2);
            *out = value;
            return YES;
        }
        case 3: {
            const uint8_t *p = base + (size_t)index * 3;
            int32_t value = (int32_t)((uint32_t)p[0] | ((uint32_t)p[1] << 8) |
                                      ((uint32_t)p[2] << 16));
            if (value & 0x800000) value |= ~0xFFFFFF;
            *out = value;
            return YES;
        }
        case 4: {
            int32_t value;
            memcpy(&value, base + (size_t)index * 4, 4);
            *out = value;
            return YES;
        }
    }
    return NO;
}

static BOOL SFDIntPlausible(const uint8_t *base, UInt32 samples, int bps) {
    if (!base || samples == 0) return NO;
    UInt32 limit = samples < 96 ? samples : 96;
    int32_t threshold = bps == 2 ? 32 : (bps == 3 ? 8192 : 65536);
    int strong = 0;
    int nonzero = 0;
    for (UInt32 i = 0; i < limit; i++) {
        int32_t value = 0;
        if (!SFDReadIntSample(base, i, bps, &value)) return NO;
        if (value == 0) continue;
        nonzero++;
        if (value >= threshold || value <= -threshold) strong++;
    }
    if (nonzero == 0) return YES; // digital silence
    return strong * 2 >= nonzero;
}

static BOOL SFDClassifyBps(const SFDRawLayout *raw, UInt32 bps, UInt32 frames,
                           SFDFmtInfo *info) {
    if (!raw || !info || bps == 0 || frames == 0 || frames > SFD_MAX_FRAMES) {
        return NO;
    }
    UInt32 samples = raw->planar ? frames : frames * raw->channels;
    const uint8_t *base = raw->base[0];
    int kind = SFDFmtUnknown;
    if (bps == 4) {
        if (SFDFloatPlausible(base, samples, 4)) {
            kind = raw->planar ? SFDFmtF32Planar : SFDFmtF32Interleaved;
        } else if (SFDIntPlausible(base, samples, 4)) {
            kind = raw->planar ? SFDFmtI32Planar : SFDFmtI32Interleaved;
        }
    } else if (bps == 2) {
        if (SFDIntPlausible(base, samples, 2)) {
            kind = raw->planar ? SFDFmtI16Planar : SFDFmtI16Interleaved;
        }
    } else if (bps == 3) {
        if (SFDIntPlausible(base, samples, 3)) {
            kind = raw->planar ? SFDFmtI24Planar : SFDFmtI24Interleaved;
        }
    } else if (bps == 8) {
        if (SFDFloatPlausible(base, samples, 8)) {
            kind = raw->planar ? SFDFmtF64Planar : SFDFmtF64Interleaved;
        }
    }
    if (kind == SFDFmtUnknown) return NO;
    info->kind = kind;
    info->channels = raw->channels;
    info->frames = frames;
    info->planar = raw->planar;
    info->bps = (int)SFDFmtBytesPerSample(kind);
    return YES;
}

// Unit / render callbacks know inNumberFrames, so the per-sample byte size is
// exact.  This is the trustworthy path.
static BOOL SFDClassifyKnown(const SFDRawLayout *raw, UInt32 frames,
                             SFDFmtInfo *info) {
    if (!raw || frames == 0 || frames > SFD_MAX_FRAMES) return NO;
    UInt32 bps = 0;
    if (raw->planar) {
        for (UInt32 c = 0; c < raw->buffers; c++) {
            UInt32 candidate = raw->bytes[c] / frames;
            if (c == 0) bps = candidate;
            else if (candidate != bps) return NO;
        }
        if (bps == 0) return NO;
    } else {
        UInt32 bytesPerFrame = raw->bytes[0] / frames;
        if (bytesPerFrame == 0 || bytesPerFrame % raw->channels != 0) return NO;
        bps = bytesPerFrame / raw->channels;
        if (raw->bytes[0] < frames * bps * raw->channels) return NO;
    }
    return SFDClassifyBps(raw, bps, frames, info);
}

static BOOL SFDQueueFrames(const SFDRawLayout *raw, UInt32 bps,
                           UInt32 *outFrames) {
    UInt32 bytesPerFrame = bps * (raw->planar ? 1 : raw->channels);
    if (bytesPerFrame == 0 || raw->bytes[0] < bytesPerFrame) return NO;
    if (raw->bytes[0] % bytesPerFrame != 0) return NO;
    UInt32 frames = raw->bytes[0] / bytesPerFrame;
    if (frames == 0 || frames > SFD_MAX_FRAMES) return NO;
    for (UInt32 c = 1; c < raw->buffers; c++) {
        if (raw->bytes[c] != raw->bytes[0]) return NO;
    }
    *outFrames = frames;
    return YES;
}

static BOOL SFDClassifyQueue(const SFDRawLayout *raw, SFDFmtInfo *info) {
    UInt32 frames = 0;
    // Float first: integer bit patterns almost never pass the float test.
    if (SFDQueueFrames(raw, 4, &frames) &&
        SFDClassifyBps(raw, 4, frames, info) &&
        (info->kind == SFDFmtF32Interleaved || info->kind == SFDFmtF32Planar)) {
        return YES;
    }
    if (SFDQueueFrames(raw, 2, &frames) &&
        SFDClassifyBps(raw, 2, frames, info)) {
        return YES;
    }
    if (SFDQueueFrames(raw, 3, &frames) &&
        SFDClassifyBps(raw, 3, frames, info)) {
        return YES;
    }
    if (SFDQueueFrames(raw, 4, &frames) &&
        SFDClassifyBps(raw, 4, frames, info)) {
        return YES; // int32 fallback for the 4-byte case
    }
    if (SFDQueueFrames(raw, 8, &frames) &&
        SFDClassifyBps(raw, 8, frames, info)) {
        return YES;
    }
    return NO;
}

static BOOL SFDDetectFormatRaw(const SFDRawLayout *raw, UInt32 framesHint,
                               SFDFmtInfo *info) {
    if (!raw) return NO;
    if (framesHint > 0) {
        return SFDClassifyKnown(raw, framesHint, info);
    }
    return SFDClassifyQueue(raw, info);
}

static BOOL __attribute__((unused))
SFDDetectFormat(AudioBufferList *ioData, UInt32 framesHint,
                SFDFmtInfo *info) {
    SFDRawLayout raw;
    if (!SFDRawLayoutOf(ioData, &raw)) return NO;
    return SFDDetectFormatRaw(&raw, framesHint, info);
}

#pragma mark - Sample conversion (realtime safe, scratch is preallocated)

static inline float SFDLoadConverted(const uint8_t *base, UInt32 index,
                                     int kind) {
    switch (kind) {
        case SFDFmtF32Interleaved:
        case SFDFmtF32Planar: {
            float value;
            memcpy(&value, base + (size_t)index * 4, 4);
            return value;
        }
        case SFDFmtF64Interleaved:
        case SFDFmtF64Planar: {
            double value;
            memcpy(&value, base + (size_t)index * 8, 8);
            return (float)value;
        }
        case SFDFmtI16Interleaved:
        case SFDFmtI16Planar: {
            int16_t value;
            memcpy(&value, base + (size_t)index * 2, 2);
            return (float)value / 32768.0f;
        }
        case SFDFmtI24Interleaved:
        case SFDFmtI24Planar: {
            int32_t value = 0;
            SFDReadIntSample(base, index, 3, &value);
            return (float)value / 8388608.0f;
        }
        case SFDFmtI32Interleaved:
        case SFDFmtI32Planar: {
            int32_t value;
            memcpy(&value, base + (size_t)index * 4, 4);
            return (float)((double)value / 2147483648.0);
        }
    }
    return 0.0f;
}

static inline void SFDStoreConverted(uint8_t *base, UInt32 index, int kind,
                                     float value) {
    if (!isfinite(value)) value = 0.0f;
    if (value > 1.0f) value = 1.0f;
    if (value < -1.0f) value = -1.0f;
    switch (kind) {
        case SFDFmtF32Interleaved:
        case SFDFmtF32Planar: {
            memcpy(base + (size_t)index * 4, &value, 4);
            break;
        }
        case SFDFmtF64Interleaved:
        case SFDFmtF64Planar: {
            double out = (double)value;
            memcpy(base + (size_t)index * 8, &out, 8);
            break;
        }
        case SFDFmtI16Interleaved:
        case SFDFmtI16Planar: {
            int32_t quantized = (int32_t)lrintf(value * 32767.0f);
            if (quantized > 32767) quantized = 32767;
            if (quantized < -32768) quantized = -32768;
            int16_t out = (int16_t)quantized;
            memcpy(base + (size_t)index * 2, &out, 2);
            break;
        }
        case SFDFmtI24Interleaved:
        case SFDFmtI24Planar: {
            int32_t quantized = (int32_t)lrintf(value * 8388607.0f);
            if (quantized > 8388607) quantized = 8388607;
            if (quantized < -8388608) quantized = -8388608;
            uint8_t *p = base + (size_t)index * 3;
            p[0] = (uint8_t)(quantized & 0xFF);
            p[1] = (uint8_t)((quantized >> 8) & 0xFF);
            p[2] = (uint8_t)((quantized >> 16) & 0xFF);
            break;
        }
        case SFDFmtI32Interleaved:
        case SFDFmtI32Planar: {
            double scaled = (double)value * 2147483647.0;
            int64_t wide = llrint(scaled);
            if (wide > 2147483647LL) wide = 2147483647LL;
            if (wide < -2147483648LL) wide = -2147483648LL;
            int32_t out = (int32_t)wide;
            memcpy(base + (size_t)index * 4, &out, 4);
            break;
        }
    }
}

// Copies the buffer into per-channel float scratch.  All formats go through
// this path, so DSP never runs in place on the caller's memory.
static void SFDScratchLoad(const SFDRawLayout *raw, const SFDFmtInfo *info,
                           float *scratch[SFD_MAX_CHANNELS]) {
    UInt32 frames = info->frames;
    UInt32 channels = info->channels;
    int kind = info->kind;
    // Every used sample is written below; clearing first would just be an
    // extra full pass over the scratch buffer.
    if (info->planar) {
        for (UInt32 c = 0; c < channels; c++) {
            const uint8_t *src = raw->base[c];
            float *dst = scratch[c];
            for (UInt32 i = 0; i < frames; i++) {
                dst[i] = SFDLoadConverted(src, i, kind);
            }
        }
        return;
    }
    const uint8_t *src = raw->base[0];
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            scratch[c][i] = SFDLoadConverted(src, i * channels + c, kind);
        }
    }
}

static void SFDScratchStore(const SFDRawLayout *raw, const SFDFmtInfo *info,
                            float *scratch[SFD_MAX_CHANNELS], float fadeStart,
                            float fadeStep) {
    UInt32 frames = info->frames;
    UInt32 channels = info->channels;
    int kind = info->kind;
    if (fadeStart >= 1.0f) {
        if (info->planar) {
            for (UInt32 c = 0; c < channels; c++) {
                uint8_t *dst = (uint8_t *)raw->base[c];
                float *src = scratch[c];
                for (UInt32 i = 0; i < frames; i++) {
                    SFDStoreConverted(dst, i, kind, src[i]);
                }
            }
            return;
        }
        uint8_t *dst = (uint8_t *)raw->base[0];
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                SFDStoreConverted(dst, i * channels + c, kind, scratch[c][i]);
            }
        }
        return;
    }
    // Snapshot switch: blend from the incoming dry signal into the processed
    // signal over 5 ms so a parameter change cannot click.
    float fade = fadeStart;
    if (info->planar) {
        for (UInt32 c = 0; c < channels; c++) {
            uint8_t *dst = (uint8_t *)raw->base[c];
            float *src = scratch[c];
            float alpha = fade;
            for (UInt32 i = 0; i < frames; i++) {
                float dry = SFDLoadConverted((const uint8_t *)dst, i, kind);
                float a = alpha > 1.0f ? 1.0f : (alpha < 0.0f ? 0.0f : alpha);
                SFDStoreConverted(dst, i, kind, dry * (1.0f - a) + src[i] * a);
                alpha += fadeStep;
            }
        }
        return;
    }
    uint8_t *dst = (uint8_t *)raw->base[0];
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            UInt32 index = i * channels + c;
            float dry = SFDLoadConverted((const uint8_t *)dst, index, kind);
            float a = fade > 1.0f ? 1.0f : (fade < 0.0f ? 0.0f : fade);
            SFDStoreConverted(dst, index, kind, dry * (1.0f - a) +
                                                   scratch[c][i] * a);
            fade += fadeStep;
        }
    }
}

// Scans processed output, zeroing anything invalid and reporting the peak.
static BOOL SFDCleanOutput(float *data[SFD_MAX_CHANNELS], UInt32 frames,
                           UInt32 channels, int planar, float *outPeak) {
    BOOL repaired = NO;
    float peak = 0.0f;
    for (UInt32 c = 0; c < channels; c++) {
        for (UInt32 i = 0; i < frames; i++) {
            float value = planar ? data[c][i] : data[0][i * channels + c];
            if (!isfinite(value) || fabsf(value) > 4.0f) {
                repaired = YES;
                if (planar) data[c][i] = 0.0f;
                else data[0][i * channels + c] = 0.0f;
            } else {
                float magnitude = fabsf(value);
                if (magnitude > peak) peak = magnitude;
            }
        }
    }
    if (outPeak) *outPeak = peak;
    return repaired;
}

static BOOL SFDProcessingWanted(void) {
    SFDParams *snapshot = SFDCurrentSnapshot();
    SFDState *state = gSFDState;
    if (!snapshot || !snapshot->enabled || snapshot->bypass) return NO;
    if (!state) return NO;
    return __atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE) == 0;
}

// FNV-1a over the first bytes of the buffer: lets the duplicate guard tell a
// repeated render apart from a legitimately reused AudioQueue buffer (whose
// contents change every callback).
static uint64_t SFDBufferSignature(const void *data, UInt32 bytes) {
    if (!data || bytes == 0) return 0;
    const uint8_t *p = (const uint8_t *)data;
    UInt32 count = bytes < 16 ? bytes : 16;
    uint64_t hash = 1469598103934665603ull;
    for (UInt32 i = 0; i < count; i++) {
        hash ^= (uint64_t)p[i];
        hash *= 1099511628211ull;
    }
    return hash;
}

// The same render can arrive twice: through the wrapped block and through the
// AudioUnitRender fallback.  Keyed by owner + render sequence (or buffer
// signature when no timestamp exists), within an 8 ms window.
static BOOL SFDBufferIsDuplicate(SFDState *state, const void *owner,
                                 const SFDRawLayout *raw, UInt32 frames,
                                 uint64_t renderKey) {
    if (!state || !raw || !raw->base[0]) return NO;
    const void *ptr = raw->base[0];
    UInt32 bytes = raw->bytes[0];
    uint64_t sig = SFDBufferSignature(ptr, bytes);
    uint64_t now = SFDNowNs();
    BOOL duplicate = NO;
    if (state->lastOwner == owner && state->lastBufferFrames == frames &&
        state->lastBufferNs != 0 && now - state->lastBufferNs < 8000000ull) {
        if (renderKey != 0) {
            duplicate = state->lastRenderKey == renderKey;
        } else if (state->lastBufferPtr == ptr) {
            duplicate = state->lastBufferSig == sig;
        }
    }
    if (!duplicate) {
        state->lastOwner = owner;
        state->lastRenderKey = renderKey;
        state->lastBufferPtr = ptr;
        state->lastBufferBytes = bytes;
        state->lastBufferFrames = frames;
        state->lastBufferSig = sig;
        state->lastBufferNs = now;
    }
    return duplicate;
}

// Every 5 s: verify the DSP state and the input/output RMS ratio.  Anything
// suspicious resets the chain and releases the automatic gain.
static void SFDPeriodicSelfCheck(SFDState *state) {
    uint64_t now = SFDNowNs();
    uint64_t last = state->lastCheckNs;
    if (last == 0) {
        state->lastCheckNs = now;
        return;
    }
    if (now - last < 5000000000ull) {
        return;
    }
    state->lastCheckNs = now;
    BOOL healthy = SFDStateHealthy(state);
    float ratio = state->outRms / (state->inRms + 1e-9f);
    BOOL ratioBad = state->inRms > 1e-5f && ratio > 3.0f;
    if (!healthy || ratioBad) {
        int reason = healthy ? 2 : 1;
        SFDResetRuntimeState(state);
        state->autoGain = 1.0f;
        state->selfCheckReason = reason;
        __atomic_add_fetch(&state->selfCheckEvents, 1, __ATOMIC_RELAXED);
    }
}

// Transient counter + automatic isolation.  A transient is a block that still
// exceeds full scale after the limiter.  Too many inside 60 s disables the
// memory-bearing effects one at a time (reverb -> delay -> exciter), observing
// 10 s per step before going further or recovering.
static void SFDNoteTransient(SFDState *state, float peak) {
    if (!(peak > 1.0f)) return;
    __atomic_add_fetch(&state->transientEvents, 1, __ATOMIC_RELAXED);
    if (peak > state->transientPeak) state->transientPeak = peak;
    uint64_t now = SFDNowNs();
    if (state->transientWindowStartNs == 0 ||
        now - state->transientWindowStartNs > 60000000000ull) {
        state->transientWindowStartNs = now;
        state->transientWindowCount = 0;
    }
    state->transientWindowCount++;
    state->isolationTransients++;
    if (state->transientWindowCount >= 6 && state->isolationStage < 3 &&
        (state->isolationSinceNs == 0 ||
         now - state->isolationSinceNs > 10000000000ull)) {
        state->isolationStage++;
        state->isolationSinceNs = now;
        state->isolationTransients = 0;
        state->transientWindowCount = 0;
        __atomic_add_fetch(&state->isolationEvents, 1, __ATOMIC_RELAXED);
    }
}

static void SFDIsolationTick(SFDState *state) {
    if (state->isolationStage <= 0) return;
    uint64_t now = SFDNowNs();
    if (state->isolationSinceNs == 0) {
        state->isolationSinceNs = now;
        return;
    }
    if (now - state->isolationSinceNs < 10000000000ull) return;
    if (state->isolationTransients == 0) {
        state->isolationStage--;
        state->isolationSinceNs = now;
        __atomic_add_fetch(&state->isolationEvents, 1, __ATOMIC_RELAXED);
    } else {
        state->isolationTransients = 0;
        state->isolationSinceNs = now;
    }
}

static BOOL SFDBufferFinite(float *data[SFD_MAX_CHANNELS], UInt32 frames,
                            UInt32 channels) {
    for (UInt32 c = 0; c < channels; c++) {
        for (UInt32 i = 0; i < frames; i++) {
            float value = data[c][i];
            if (!isfinite(value) || fabsf(value) > 8.0f) return NO;
        }
    }
    return YES;
}

typedef enum {
    SFDProcessOK = 0,
    SFDProcessRepaired = 1,
    SFDProcessAborted = 2
} SFDProcessResult;

// Everything is processed on scratch, then written back.  Source and target
// memory are never the same, so no in-place read/write can self-oscillate.
static SFDProcessResult SFDProcessDetected(SFDState *state,
                                           const SFDRawLayout *raw,
                                           const SFDFmtInfo *info,
                                           const SFDParams *params,
                                           uint64_t *outTicks,
                                           float *outPeak) {
    UInt32 frames = info->frames;
    UInt32 channels = info->channels;
    float *scratch[SFD_MAX_CHANNELS] = {0};
    for (UInt32 c = 0; c < channels; c++) {
        scratch[c] = state->convertScratch[c];
    }
    SFDScratchLoad(raw, info, scratch);
    if (!SFDBufferFinite(scratch, frames, channels)) {
        return SFDProcessAborted; // never touch the host buffer
    }
    if (state->snapshotSeen != (const void *)params) {
        uint32_t key = SFDSwitchKey(params);
        if (state->snapshotKey != key) {
            state->snapshotKey = key;
            state->switchFade = 0.0f; // 5 ms dry->wet fade on on/off changes
        }
        state->snapshotSeen = (const void *)params;
    }

    uint64_t started = mach_absolute_time();
    float inRms = SFDMeasureRms(scratch, frames, channels, 1);
    float outRms = 0.0f;
    SFDDispatchDSP(state, scratch, frames, channels, 1, params, inRms, &outRms);
    SFDUpdateAutoGain(state, inRms, outRms, frames);
    float peak = 0.0f;
    BOOL repaired = SFDCleanOutput(scratch, frames, channels, 1, &peak);

    float fadeStart = state->switchFade;
    float fadeStep = 0.0f;
    if (fadeStart < 1.0f) {
        float sr = SFDSampleRateForState(state);
        fadeStep = (float)frames / (0.005f * sr);
        if (!(fadeStep > 0.0f)) fadeStep = 1.0f;
    }
    SFDScratchStore(raw, info, scratch, fadeStart, fadeStep);
    if (fadeStart < 1.0f) {
        float next = fadeStart + fadeStep * (float)frames;
        state->switchFade = next > 1.0f ? 1.0f : next;
    }

    *outTicks = mach_absolute_time() - started;
    *outPeak = peak;
    return repaired ? SFDProcessRepaired : SFDProcessOK;
}

static void SFDProcessBufferInternal(AudioBufferList *ioData, UInt32 framesIn,
                                     int pathId, const void *owner,
                                     uint64_t renderKey, SFDParams *snapshot) {
    SFDState *state = gSFDState;
    if (!state || !ioData || !snapshot || framesIn > SFD_MAX_FRAMES) {
        return;
    }
    if (!snapshot->enabled || snapshot->bypass) {
        return;
    }
    // Only the queue fill block uses 0 as "frame count unknown"; the unit and
    // render callbacks always report inNumberFrames.
    if (framesIn == 0 && pathId != 2) {
        return;
    }
    // The gray phase ends on whichever comes first: enough callback frames or
    // the 1.2 s wall-clock backstop.  Frames accumulate even when the buffer is
    // rejected below, so an unsupported format cannot freeze the phase.
    BOOL grayAtStart = __atomic_load_n(&state->grayActive, __ATOMIC_ACQUIRE) != 0;
    if (grayAtStart && framesIn > 0) {
        __atomic_add_fetch(&state->graySeenFrames, (int)framesIn, __ATOMIC_RELAXED);
    }

    if (__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE)) {
        if (grayAtStart) {
            SFDEndGrayIfDue(state);
        }
        return;
    }
    // Only the callback owner that is actually playing gets processed.
    if (!SFDOwnerShouldProcess(owner)) {
        return;
    }
    if (__atomic_exchange_n(&gSFDPendingReset, 0, __ATOMIC_ACQ_REL)) {
        SFDResetRuntimeState(state);
        // A new owner may use a different path id; without clearing the old
        // one the CAS below would reject that path forever.
        __atomic_store_n(&state->path, 0, __ATOMIC_RELEASE);
    }
    // Very small blocks are cheaper to pass through than to process.  Keep
    // this after the owner bookkeeping so tiny-block owners still count as
    // active instead of being treated as stale.
    if (framesIn > 0 && framesIn < 32) {
        return;
    }
    int expected = 0;
    if (!__atomic_compare_exchange_n(&state->path, &expected, pathId, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        if (expected != pathId) {
            __atomic_add_fetch(&state->pathSkips, 1, __ATOMIC_RELAXED);
            return; // the other Douyin path already owns the audio
        }
    }

    SFDRawLayout raw;
    if (!SFDRawLayoutOf(ioData, &raw)) {
        __atomic_store_n(&state->formatBad, 1, __ATOMIC_RELEASE);
        state->detectedKind = SFDFmtUnknown;
        if (grayAtStart) {
            SFDEndGrayIfDue(state);
        }
        return;
    }
    SFDFmtInfo info;
    if (!SFDDetectFormatRaw(&raw, framesIn, &info)) {
        __atomic_store_n(&state->formatBad, 1, __ATOMIC_RELEASE);
        state->detectedKind = SFDFmtUnknown;
        if (grayAtStart) {
            SFDEndGrayIfDue(state);
        }
        return;
    }
    if (info.frames < 32) {
        return; // too short to be worth the fixed cost
    }
    __atomic_store_n(&state->formatBad, 0, __ATOMIC_RELEASE);
    state->detectedKind = info.kind;
    state->detectedChannels = info.channels;
    state->detectedFrames = info.frames;
    state->detectedPlanar = info.planar;

    if (SFDBufferIsDuplicate(state, owner, &raw, info.frames, renderKey)) {
        __atomic_add_fetch(&gSFDDuplicateSkips, 1, __ATOMIC_RELAXED);
        if (grayAtStart) {
            SFDEndGrayIfDue(state);
        }
        return;
    }

    SFDPeriodicSelfCheck(state);
    SFDIsolationTick(state);

    // If this owner hands back a buffer that already contains our own last
    // output, it is feeding the tail back in.  Latch that path to read-only.
    SFDOwnerStat *slot = owner ? SFDOwnerSlot(owner, YES) : NULL;
    uint64_t now = SFDNowNs();
    uint64_t inputSig = SFDBufferSignature(raw.base[0], raw.bytes[0]);
    if (slot) {
        if (slot->lastWritePtr == raw.base[0] && inputSig != 0 &&
            slot->lastWriteSig == inputSig &&
            now - slot->lastWriteNs < 3000000000ull) {
            slot->readOnly = 1;
        } else if (slot->lastWriteNs && now - slot->lastWriteNs > 3000000000ull) {
            slot->readOnly = 0;
        }
        if (slot->readOnly) {
            return; // full passthrough, no write-back
        }
    }

    if (__atomic_load_n(&state->formatDirty, __ATOMIC_ACQUIRE) ||
        info.channels != state->lastChannels || info.planar != state->lastPlanar ||
        info.kind != state->lastKind) {
        __atomic_store_n(&state->formatDirty, 0, __ATOMIC_RELEASE);
        SFDConfigureFormat(state, state->reportedSampleRate, info.channels,
                           info.planar);
        state->lastKind = info.kind;
        SFDResetRuntimeState(state);
    }
    if (!SFDStateHealthy(state)) {
        SFDResetRuntimeState(state);
    }

    uint64_t ticks = 0;
    float peak = 0.0f;
    SFDProcessResult result = SFDProcessDetected(state, &raw, &info, snapshot,
                                                 &ticks, &peak);
    if (result == SFDProcessAborted) {
        SFDResetRuntimeState(state);
        return;
    }
    __atomic_add_fetch(&gSFAppliedFrames, info.frames, __ATOMIC_RELAXED);

    double seconds = SFDTicksToSeconds(ticks);
    state->perfLastMs = (float)(seconds * 1000.0);
    float sr = SFDSampleRateForState(state);
    double blockSeconds = (double)info.frames / (double)sr;
    float ratio = blockSeconds > 0.0 ? (float)(seconds / blockSeconds) : 0.0f;
    state->perfRatioEma = 0.9f * state->perfRatioEma + 0.1f * ratio;
    if (state->perfRatioEma > 0.40f && state->perfLevel < 2) {
        state->perfLevel++;
        state->perfLowSinceNs = 0;
        __atomic_add_fetch(&state->perfEvents, 1, __ATOMIC_RELAXED);
    } else if (state->perfRatioEma < 0.25f) {
        if (state->perfLowSinceNs == 0) {
            state->perfLowSinceNs = now;
        } else if (now - state->perfLowSinceNs > 3000000000ull &&
                   state->perfLevel > 0) {
            state->perfLevel--;
            state->perfLowSinceNs = now;
            __atomic_add_fetch(&state->perfEvents, 1, __ATOMIC_RELAXED);
        }
    } else {
        state->perfLowSinceNs = 0;
    }

    if (seconds > 0.05) {
        __atomic_store_n(&state->permanent, 1, __ATOMIC_RELEASE);
        __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&state->reason, 2, __ATOMIC_RELEASE);
        return;
    }

    SFDNoteTransient(state, peak);
    if (slot && peak > 1e-4f) {
        slot->lastWritePtr = raw.base[0];
        slot->lastWriteSig = SFDBufferSignature(raw.base[0], raw.bytes[0]);
        slot->lastWriteNs = SFDNowNs();
    }

    if (result == SFDProcessRepaired) {
        if (grayAtStart) {
            __atomic_store_n(&state->permanent, 1, __ATOMIC_RELEASE);
            __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
            __atomic_store_n(&state->reason, 1, __ATOMIC_RELEASE);
            return;
        }
        SFDResetRuntimeState(state);
    }

    if (grayAtStart) {
        SFDEndGrayIfDue(state);
    }
}

static void SFDProcessBuffer(AudioBufferList *ioData, UInt32 frames, int pathId,
                             const void *owner, uint64_t renderKey) {
    if (!SFDProcessingWanted()) {
        return;
    }
    SFDParams *snapshot = SFDCurrentSnapshot();
    if (!snapshot) {
        return;
    }
    if (__atomic_exchange_n(&gSFDInProcess, 1, __ATOMIC_ACQ_REL)) {
        __atomic_add_fetch(&gSFDDuplicateSkips, 1, __ATOMIC_RELAXED);
        return; // reentrant or duplicated callback path
    }
    SFDProcessBufferInternal(ioData, frames, pathId, owner, renderKey, snapshot);
    __atomic_store_n(&gSFDInProcess, 0, __ATOMIC_RELEASE);
}

static void SFDProcessQueueBuffer(AudioBufferList *ioData, const void *owner) {
    if (!ioData || ioData->mNumberBuffers == 0) {
        return;
    }
    // The fill block does not carry a frame count; detection derives it from
    // the byte sizes once the sample width is known.
    SFDProcessBuffer(ioData, 0, 2, owner, 0);
}

#pragma mark - Hook implementations

@interface SFDouyinProcessor ()
+ (void)trackInstance:(id)instance;
+ (void)patchInstance:(id)instance;
+ (NSString *)formatText;
+ (NSString *)performanceText;
@end

typedef BOOL (^SFDUnitBlock)(AudioBufferList *ioData, UInt32 inNumberFrames, CMTime time);
typedef void (^SFDQueueBlock)(BOOL (^fill)(AudioBufferList *));

static BOOL SFDIsOurWrapper(const void *block) {
    if (!block) return NO;
    int count = __atomic_load_n(&gSFDWrapperCount, __ATOMIC_ACQUIRE);
    if (count > SFD_MAX_WRAPPERS) count = SFD_MAX_WRAPPERS;
    for (int i = 0; i < count; i++) {
        if (__atomic_load_n(&gSFDWrappers[i].ready, __ATOMIC_ACQUIRE) &&
            gSFDWrappers[i].wrapper == block) {
            return YES;
        }
    }
    return NO;
}

static const void *SFDFindWrapper(const void *block, int queueStyle) {
    if (!block) return NULL;
    int count = __atomic_load_n(&gSFDWrapperCount, __ATOMIC_ACQUIRE);
    if (count > SFD_MAX_WRAPPERS) count = SFD_MAX_WRAPPERS;
    for (int i = 0; i < count; i++) {
        if (__atomic_load_n(&gSFDWrappers[i].ready, __ATOMIC_ACQUIRE) &&
            gSFDWrappers[i].original == block &&
            gSFDWrappers[i].queueStyle == queueStyle) {
            return gSFDWrappers[i].wrapper;
        }
    }
    return NULL;
}

static int SFDRegisterWrapper(const void *original, const void *wrapper, int queueStyle) {
    int slot = __atomic_load_n(&gSFDWrapperCount, __ATOMIC_ACQUIRE);
    while (slot < SFD_MAX_WRAPPERS) {
        if (__atomic_compare_exchange_n(&gSFDWrapperCount, &slot, slot + 1, false,
                                        __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            break;
        }
    }
    if (slot >= SFD_MAX_WRAPPERS) {
        return -1;
    }
    gSFDWrappers[slot].original = original;
    gSFDWrappers[slot].wrapper = wrapper;
    gSFDWrappers[slot].queueStyle = queueStyle;
    __atomic_store_n(&gSFDWrappers[slot].ready, 1, __ATOMIC_RELEASE);
    __atomic_add_fetch(&gSFDWrappedBlocks, 1, __ATOMIC_RELAXED);
    return slot;
}

static SFDUnitBlock SFDWrapUnitBlock(SFDUnitBlock block) {
    if (!block) return nil;
    const void *existing = SFDFindWrapper((__bridge const void *)block, 0);
    if (existing) {
        return (__bridge SFDUnitBlock)existing;
    }
    const void *originalCopy = Block_copy((__bridge const void *)block);
    SFDUnitBlock original = (__bridge SFDUnitBlock)originalCopy;
    SFDUnitBlock wrapper = ^BOOL(AudioBufferList *ioData, UInt32 inNumberFrames,
                                 CMTime time) {
        __atomic_add_fetch(&gSFDWrapperCalls, 1, __ATOMIC_RELAXED);
        if (time.timescale >= 8000 && time.timescale <= 192000) {
            SFDReportSampleRate((double)time.timescale);
        }
        BOOL ok = original(ioData, inNumberFrames, time);
        if (ok) {
            uint64_t renderKey = time.timescale != 0 ? (uint64_t)time.value : 0;
            SFDProcessBuffer(ioData, inNumberFrames, 1, originalCopy, renderKey);
        }
        return ok;
    };
    const void *heapWrapper = Block_copy((__bridge const void *)wrapper);
    if (SFDRegisterWrapper(originalCopy, heapWrapper, 0) < 0) {
        return nil; // registry full: caller falls back to the raw block
    }
    return (__bridge SFDUnitBlock)heapWrapper;
}

static SFDQueueBlock SFDWrapQueueBlock(SFDQueueBlock block) {
    if (!block) return nil;
    const void *existing = SFDFindWrapper((__bridge const void *)block, 1);
    if (existing) {
        return (__bridge SFDQueueBlock)existing;
    }
    const void *originalCopy = Block_copy((__bridge const void *)block);
    SFDQueueBlock original = (__bridge SFDQueueBlock)originalCopy;
    SFDQueueBlock wrapper = ^(BOOL (^fill)(AudioBufferList *)) {
        __atomic_add_fetch(&gSFDWrapperCalls, 1, __ATOMIC_RELAXED);
        if (!fill) {
            original(nil);
            return;
        }
        BOOL (^wrappedFill)(AudioBufferList *) = ^BOOL(AudioBufferList *ioData) {
            BOOL ok = fill(ioData);
            if (ok) {
                SFDProcessQueueBuffer(ioData, originalCopy);
            }
            return ok;
        };
        original(wrappedFill);
    };
    const void *heapWrapper = Block_copy((__bridge const void *)wrapper);
    if (SFDRegisterWrapper(originalCopy, heapWrapper, 1) < 0) {
        return nil;
    }
    return (__bridge SFDQueueBlock)heapWrapper;
}

static const char *SFDBlockSignature(id block) {
    if (!block || !gSFDBlockSignatureFn) {
        return NULL;
    }
    return gSFDBlockSignatureFn((__bridge void *)block);
}

// Class fallback decides when the private block signature is unavailable.
// CMTime identifies the AudioUnit-style block; the queue-style block has a
// nested fill block and no CMTime.
static int SFDBlockStyle(id block, int fallbackQueue) {
    const char *signature = SFDBlockSignature(block);
    if (signature) {
        if (strstr(signature, "CMTime")) {
            return 0;
        }
        if (strstr(signature, "AudioBufferList")) {
            return 1;
        }
    }
    return fallbackQueue;
}

static id SFDPrepareBlockGeneric(id block, int fallbackQueue) {
    if (!block) {
        return nil;
    }
    const void *raw = (__bridge const void *)block;
    if (SFDIsOurWrapper(raw)) {
        return block;
    }
    int style = SFDBlockStyle(block, fallbackQueue);
    if (style == 0) {
        SFDUnitBlock typed = (__bridge SFDUnitBlock)raw;
        SFDUnitBlock wrapped = SFDWrapUnitBlock(typed);
        if (!wrapped) {
            return block;
        }
        const void *wrappedRaw = (__bridge const void *)wrapped;
        return (__bridge id)wrappedRaw;
    }
    SFDQueueBlock typed = (__bridge SFDQueueBlock)raw;
    SFDQueueBlock wrapped = SFDWrapQueueBlock(typed);
    if (!wrapped) {
        return block;
    }
    const void *wrappedRaw = (__bridge const void *)wrapped;
    return (__bridge id)wrappedRaw;
}

static void SFVEAudioUnitSetUnitBlock(id self, SEL _cmd, id block) {
    if (!gVEAudioUnitSetUnitOrig) return;
    id prepared = SFDPrepareBlockGeneric(block, 0);
    ((void (*)(id, SEL, id))gVEAudioUnitSetUnitOrig)(self, _cmd, prepared);
}

static id SFVEAudioUnitGetUnitBlock(id self, SEL _cmd) {
    if (!gVEAudioUnitGetUnitOrig) return nil;
    id block = ((id (*)(id, SEL))gVEAudioUnitGetUnitOrig)(self, _cmd);
    return SFDPrepareBlockGeneric(block, 0);
}

static void SFVEAudioUnitSetNextBlock(id self, SEL _cmd, id block) {
    if (!gVEAudioUnitSetNextOrig) return;
    id prepared = SFDPrepareBlockGeneric(block, 0);
    ((void (*)(id, SEL, id))gVEAudioUnitSetNextOrig)(self, _cmd, prepared);
}

static id SFVEAudioUnitGetNextBlock(id self, SEL _cmd) {
    if (!gVEAudioUnitGetNextOrig) return nil;
    id block = ((id (*)(id, SEL))gVEAudioUnitGetNextOrig)(self, _cmd);
    return SFDPrepareBlockGeneric(block, 0);
}

static void SFVEAudioQueueSetUnitBlock(id self, SEL _cmd, id block) {
    if (!gVEAudioQueueSetUnitOrig) return;
    id prepared = SFDPrepareBlockGeneric(block, 1);
    ((void (*)(id, SEL, id))gVEAudioQueueSetUnitOrig)(self, _cmd, prepared);
}

static id SFVEAudioQueueGetUnitBlock(id self, SEL _cmd) {
    if (!gVEAudioQueueGetUnitOrig) return nil;
    id block = ((id (*)(id, SEL))gVEAudioQueueGetUnitOrig)(self, _cmd);
    return SFDPrepareBlockGeneric(block, 1);
}

static void SFVEAudioQueueSetNextBlock(id self, SEL _cmd, id block) {
    if (!gVEAudioQueueSetNextOrig) return;
    id prepared = SFDPrepareBlockGeneric(block, 1);
    ((void (*)(id, SEL, id))gVEAudioQueueSetNextOrig)(self, _cmd, prepared);
}

static id SFVEAudioQueueGetNextBlock(id self, SEL _cmd) {
    if (!gVEAudioQueueGetNextOrig) return nil;
    id block = ((id (*)(id, SEL))gVEAudioQueueGetNextOrig)(self, _cmd);
    return SFDPrepareBlockGeneric(block, 1);
}

static id SFVEAudioUnitInit(id self, SEL _cmd) {
    if (!gVEAudioUnitInitOrig) return nil;
    id result = ((id (*)(id, SEL))gVEAudioUnitInitOrig)(self, _cmd);
    [SFDouyinProcessor trackInstance:result];
    [SFDouyinProcessor patchInstance:result];
    return result;
}

static id SFVEAudioQueueInit(id self, SEL _cmd) {
    if (!gVEAudioQueueInitOrig) return nil;
    id result = ((id (*)(id, SEL))gVEAudioQueueInitOrig)(self, _cmd);
    [SFDouyinProcessor trackInstance:result];
    [SFDouyinProcessor patchInstance:result];
    return result;
}

#pragma mark - Instance ivar patching

static Ivar SFDFindIvarByOffset(Class cls, ptrdiff_t offset) {
    for (Class current = cls; current; current = class_getSuperclass(current)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(current, &count);
        Ivar found = NULL;
        for (unsigned int i = 0; i < count; i++) {
            if (ivar_getOffset(ivars[i]) != offset) {
                continue;
            }
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (type && strstr(type, "@?")) {
                found = ivars[i];
                break;
            }
        }
        free(ivars);
        if (found) {
            return found;
        }
    }
    return NULL;
}

static Ivar SFDResolveIvar(Class cls, const char *name, ptrdiff_t fallbackOffset) {
    Ivar ivar = class_getInstanceVariable(cls, name);
    if (ivar) {
        return ivar;
    }
    return SFDFindIvarByOffset(cls, fallbackOffset);
}

static void SFDResolveBlockIvars(void) {
    Class unitClass = objc_getClass("VEAudioUnit");
    if (unitClass && !gSFDUnitIvarsResolved) {
        gSFDUnitIvarUnit = SFDResolveIvar(unitClass, "getUnitNextBufferBlock", 0x40);
        gSFDUnitIvarNext = SFDResolveIvar(unitClass, "getNextBufferBlock", 0x28);
        gSFDUnitIvarsResolved = 1;
        SFLog(@"Douyin VEAudioUnit ivars unit=%p/%td next=%p/%td",
              gSFDUnitIvarUnit, gSFDUnitIvarUnit ? ivar_getOffset(gSFDUnitIvarUnit) : -1,
              gSFDUnitIvarNext, gSFDUnitIvarNext ? ivar_getOffset(gSFDUnitIvarNext) : -1);
    }
    Class queueClass = objc_getClass("VEAudioQueueUnit");
    if (queueClass && !gSFDQueueIvarsResolved) {
        gSFDQueueIvarUnit = SFDResolveIvar(queueClass, "getUnitNextBufferBlock", 0x40);
        gSFDQueueIvarNext = SFDResolveIvar(queueClass, "getNextBufferBlock", 0x28);
        gSFDQueueIvarsResolved = 1;
        SFLog(@"Douyin VEAudioQueueUnit ivars unit=%p/%td next=%p/%td",
              gSFDQueueIvarUnit, gSFDQueueIvarUnit ? ivar_getOffset(gSFDQueueIvarUnit) : -1,
              gSFDQueueIvarNext, gSFDQueueIvarNext ? ivar_getOffset(gSFDQueueIvarNext) : -1);
    }
}

static BOOL SFDPatchIvarBlock(id instance, Ivar ivar, int queueStyle) {
    if (!instance || !ivar) {
        return NO;
    }
    const char *type = ivar_getTypeEncoding(ivar);
    if (!type || !strstr(type, "@?")) {
        return NO;
    }
    id current = object_getIvar(instance, ivar);
    if (!current) {
        return NO;
    }
    id prepared = SFDPrepareBlockGeneric(current, queueStyle);
    if (prepared && prepared != current) {
        object_setIvar(instance, ivar, prepared);
        return YES;
    }
    return NO;
}

#pragma mark - Render callback fallback

static SFDRenderEntry *SFDRenderEntryForRaw(const void *key, BOOL create) {
    if (!key) return NULL;
    int count = __atomic_load_n(&gSFDRenderCount, __ATOMIC_ACQUIRE);
    if (count > SFD_MAX_RENDER_ENTRIES) count = SFD_MAX_RENDER_ENTRIES;
    for (int i = 0; i < count; i++) {
        if (__atomic_load_n(&gSFDRenderEntries[i].ready, __ATOMIC_ACQUIRE) &&
            gSFDRenderEntries[i].instance == key) {
            return &gSFDRenderEntries[i];
        }
    }
    if (!create) {
        return NULL;
    }
    int slot = __atomic_load_n(&gSFDRenderCount, __ATOMIC_ACQUIRE);
    while (slot < SFD_MAX_RENDER_ENTRIES) {
        if (__atomic_compare_exchange_n(&gSFDRenderCount, &slot, slot + 1, false,
                                        __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            break;
        }
    }
    if (slot >= SFD_MAX_RENDER_ENTRIES) {
        return NULL;
    }
    gSFDRenderEntries[slot].instance = key;
    gSFDRenderEntries[slot].originalUnit = NULL;
    gSFDRenderEntries[slot].unit = NULL;
    gSFDRenderEntries[slot].installed = 0;
    __atomic_store_n(&gSFDRenderEntries[slot].ready, 1, __ATOMIC_RELEASE);
    return &gSFDRenderEntries[slot];
}

static const void *SFDFindOriginalForBlock(const void *block, int style) {
    if (!block) return NULL;
    int count = __atomic_load_n(&gSFDWrapperCount, __ATOMIC_ACQUIRE);
    if (count > SFD_MAX_WRAPPERS) count = SFD_MAX_WRAPPERS;
    for (int i = 0; i < count; i++) {
        if (__atomic_load_n(&gSFDWrappers[i].ready, __ATOMIC_ACQUIRE) &&
            gSFDWrappers[i].wrapper == block &&
            gSFDWrappers[i].queueStyle == style) {
            return gSFDWrappers[i].original;
        }
    }
    return NULL;
}

static AudioUnit SFDFindAudioUnitIvar(id instance, Ivar *outIvar) {
    if (!instance) return NULL;
    for (Class current = object_getClass(instance); current;
         current = class_getSuperclass(current)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(current, &count);
        AudioUnit unit = NULL;
        Ivar found = NULL;
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type) continue;
            if (!strstr(type, "OpaqueAudioComponentInstance") &&
                !strstr(type, "ComponentInstanceRecord")) {
                continue;
            }
            ptrdiff_t offset = ivar_getOffset(ivars[i]);
            uint8_t *base = (__bridge void *)instance;
            AudioUnit candidate = *(AudioUnit *)(base + offset);
            if (candidate) {
                unit = candidate;
                found = ivars[i];
                break;
            }
        }
        free(ivars);
        if (unit) {
            if (outIvar) *outIvar = found;
            return unit;
        }
    }
    return NULL;
}

static OSStatus SFDDouyinRenderCallback(__unused void *inRefCon,
                                         __unused AudioUnitRenderActionFlags *ioActionFlags,
                                         __unused const AudioTimeStamp *inTimeStamp,
                                         __unused UInt32 inBusNumber,
                                         UInt32 inNumberFrames,
                                         AudioBufferList *ioData) {
    SFDRenderEntry *entry = SFDRenderEntryForRaw(inRefCon, NO);
    if (!entry || !__atomic_load_n(&entry->installed, __ATOMIC_ACQUIRE)) {
        return noErr;
    }
    SFDUnitBlock original = (__bridge SFDUnitBlock)entry->originalUnit;
    if (!original) {
        return noErr;
    }
    __atomic_add_fetch(&gSFDWrapperCalls, 1, __ATOMIC_RELAXED);
    BOOL ok = original(ioData, inNumberFrames, kCMTimeInvalid);
    if (ok) {
        SFDProcessBuffer(ioData, inNumberFrames, 1,
                         entry->unit ? (void *)entry->unit : (void *)entry, 0);
    }
    return noErr;
}

static void SFDEnsureRenderCallback(id instance) {
    // Disabled: SFAudioUnitProcessor now wraps kAudioUnitProperty_SetRenderCallback
    // at the system level. Installing a second callback here would process the
    // same audio twice, which caused progressive distortion.
    return;
    if (!instance) return;
    Ivar audioUnitIvar = NULL;
    AudioUnit unit = SFDFindAudioUnitIvar(instance, &audioUnitIvar);
    SFDRenderEntry *entry = SFDRenderEntryForRaw((__bridge const void *)instance, YES);
    if (!entry) return;
    if (!unit) {
        if (!entry->noUnitLogged) {
            entry->noUnitLogged = 1;
            SFLog(@"Douyin AudioUnit ivar not found for instance=%p", entry->instance);
        }
        return;
    }
    if (entry->installed && entry->unit == unit) {
        return;
    }
    if (!entry->originalUnit) {
        id block = gSFDUnitIvarUnit ? object_getIvar(instance, gSFDUnitIvarUnit) : nil;
        if (!block && gSFDUnitIvarNext) {
            block = object_getIvar(instance, gSFDUnitIvarNext);
        }
        if (block) {
            const void *raw = (__bridge const void *)block;
            const void *original = SFDFindOriginalForBlock(raw, 0);
            if (!original) {
                original = Block_copy(raw);
            }
            entry->originalUnit = original;
        }
    }
    if (!entry->originalUnit) {
        return;
    }
    __atomic_store_n(&entry->installed, 0, __ATOMIC_RELEASE);
    AURenderCallbackStruct callback = {
        .inputProc = SFDDouyinRenderCallback,
        .inputProcRefCon = (__bridge void *)instance
    };
    OSStatus status = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback,
                                           kAudioUnitScope_Input, 0,
                                           &callback, sizeof(callback));
    if (status != noErr) {
        status = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Output, 0,
                                      &callback, sizeof(callback));
    }
    if (status == noErr) {
        entry->unit = unit;
        entry->failureLogged = 0;
        __atomic_store_n(&entry->installed, 1, __ATOMIC_RELEASE);
        SFLog(@"Douyin render callback installed unit=%p ivar=%p", unit, audioUnitIvar);
    } else {
        if (!entry->failureLogged) {
            entry->failureLogged = 1;
            SFLog(@"Douyin render callback failed unit=%p status=%d", unit, (int)status);
        }
    }
}

static BOOL SFDInstallBlockMethod(Class cls, const char *name, IMP imp, IMP *original) {
    SEL sel = sel_registerName(name);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) {
        return NO;
    }
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding || !strstr(encoding, "@?")) {
        SFLog(@"Douyin skip -[%s %s] enc=%s", class_getName(cls), name,
              encoding ?: "?");
        return NO;
    }
    if (*original) {
        return YES;
    }
    *original = method_getImplementation(method);
    class_replaceMethod(cls, method_getName(method), imp, encoding);
    __atomic_add_fetch(&gSFDMethodsWrapped, 1, __ATOMIC_RELAXED);
    SFLog(@"Douyin hooked -[%s %s] enc=%s", class_getName(cls), name, encoding);
    return YES;
}

static BOOL SFDInstallInitHook(Class cls, IMP imp, IMP *original) {
    SEL sel = sel_registerName("init");
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || *original) {
        return method != NULL;
    }
    *original = method_getImplementation(method);
    class_replaceMethod(cls, sel, imp, method_getTypeEncoding(method));
    SFLog(@"Douyin hooked -[%s init]", class_getName(cls));
    return YES;
}

static NSHashTable *gSFDInstances;
static NSTimer *gSFDNudgeTimer;
static int gSFDNudgeTicks;

@interface SFDouyinProcessor ()
+ (void)installAttempt:(NSInteger)attempt;
+ (void)allocateStateIfNeeded;
+ (void)nudgeInstances;
+ (void)nudgeInstance:(id)instance;
+ (void)nudgeTimerFired;
+ (void)startNudgeTimer;
@end

BOOL SFDouyinIsActive(void) {
    SFDState *state = gSFDState;
    if (!state) {
        return NO;
    }
    return __atomic_load_n(&state->path, __ATOMIC_ACQUIRE) != 0 &&
           __atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE) != 0 &&
           !__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE);
}

void SFDDSPProcessExternal(AudioBufferList *ioData, UInt32 frames, int pathId,
                           void *owner, uint64_t renderKey) {
    SFDProcessBuffer(ioData, frames, pathId, owner, renderKey);
}

@implementation SFDouyinProcessor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self installAttempt:0];
        });
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        [self applyCurrentSettings];
    });
}

+ (void)trackInstance:(id)instance {
    if (!instance) {
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gSFDInstances = [NSHashTable weakObjectsHashTable];
    });
    @synchronized(gSFDInstances) {
        [gSFDInstances addObject:instance];
        __atomic_store_n(&gSFDInstanceCount, (int)gSFDInstances.count,
                         __ATOMIC_RELEASE);
    }
}

+ (void)startNudgeTimer {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gSFDNudgeTimer) {
            return;
        }
        gSFDNudgeTicks = 0;
        gSFDNudgeTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                          target:self
                                                        selector:@selector(nudgeTimerFired)
                                                        userInfo:nil
                                                         repeats:YES];
    });
}

+ (void)nudgeTimerFired {
    [self nudgeInstances];
    gSFDNudgeTicks++;
    if (gSFDNudgeTicks >= 120) {
        [gSFDNudgeTimer invalidate];
        gSFDNudgeTimer = nil;
    }
}

+ (void)patchInstance:(id)instance {
    if (!instance) {
        return;
    }
    SFDResolveBlockIvars();
    Class unitClass = objc_getClass("VEAudioUnit");
    Class queueClass = objc_getClass("VEAudioQueueUnit");
    if (unitClass && [instance isKindOfClass:unitClass]) {
        SFDPatchIvarBlock(instance, gSFDUnitIvarUnit, 0);
        SFDPatchIvarBlock(instance, gSFDUnitIvarNext, 0);
    }
    if (queueClass && [instance isKindOfClass:queueClass]) {
        SFDPatchIvarBlock(instance, gSFDQueueIvarUnit, 1);
        SFDPatchIvarBlock(instance, gSFDQueueIvarNext, 1);
    }
    SFDEnsureRenderCallback(instance);
}

+ (void)nudgeInstances {
    NSArray *instances = nil;
    @synchronized(gSFDInstances) {
        instances = gSFDInstances.allObjects;
    }
    for (id instance in instances) {
        [self nudgeInstance:instance];
    }
}

+ (void)nudgeInstance:(id)instance {
    [self patchInstance:instance];
    // Re-read the stored block through the original getter and push it back
    // through the original setter: this wraps blocks that were installed
    // before the dylib loaded.
    if (gVEAudioUnitGetUnitOrig && gVEAudioUnitSetUnitOrig) {
        SEL getSel = sel_registerName("getUnitNextBufferBlock");
        SEL setSel = sel_registerName("setGetUnitNextBufferBlock:");
        SFDUnitBlock block =
            ((SFDUnitBlock (*)(id, SEL))gVEAudioUnitGetUnitOrig)(instance, getSel);
        if (block) {
            SFVEAudioUnitSetUnitBlock(instance, setSel, block);
        }
    }
    if (gVEAudioUnitGetNextOrig && gVEAudioUnitSetNextOrig) {
        SEL getSel = sel_registerName("getNextBufferBlock");
        SEL setSel = sel_registerName("setGetNextBufferBlock:");
        SFDUnitBlock block =
            ((SFDUnitBlock (*)(id, SEL))gVEAudioUnitGetNextOrig)(instance, getSel);
        if (block) {
            SFVEAudioUnitSetNextBlock(instance, setSel, block);
        }
    }
    if (gVEAudioQueueGetUnitOrig && gVEAudioQueueSetUnitOrig) {
        SEL getSel = sel_registerName("getUnitNextBufferBlock");
        SEL setSel = sel_registerName("setGetUnitNextBufferBlock:");
        SFDQueueBlock block =
            ((SFDQueueBlock (*)(id, SEL))gVEAudioQueueGetUnitOrig)(instance, getSel);
        if (block) {
            SFVEAudioQueueSetUnitBlock(instance, setSel, block);
        }
    }
    if (gVEAudioQueueGetNextOrig && gVEAudioQueueSetNextOrig) {
        SEL getSel = sel_registerName("getNextBufferBlock");
        SEL setSel = sel_registerName("setGetNextBufferBlock:");
        SFDQueueBlock block =
            ((SFDQueueBlock (*)(id, SEL))gVEAudioQueueGetNextOrig)(instance, getSel);
        if (block) {
            SFVEAudioQueueSetNextBlock(instance, setSel, block);
        }
    }
}

+ (void)installAttempt:(NSInteger)attempt {
    BOOL wasKnown = __atomic_load_n(&gSFDHasClasses, __ATOMIC_ACQUIRE) != 0;
    int before = __atomic_load_n(&gSFDMethodsWrapped, __ATOMIC_ACQUIRE);

    if (!gSFDBlockSignatureFn) {
        void *signatureSymbol = dlsym(RTLD_DEFAULT, "_Block_signature");
        if (signatureSymbol) {
            memcpy(&gSFDBlockSignatureFn, &signatureSymbol, sizeof(signatureSymbol));
            SFLog(@"Douyin _Block_signature=%p", signatureSymbol);
        }
    }

    Class unitClass = objc_getClass("VEAudioUnit");
    if (unitClass) {
        __atomic_store_n(&gSFDHasClasses, 1, __ATOMIC_RELAXED);
        __atomic_store_n(&gSFDUnitClassFound, 1, __ATOMIC_RELAXED);
        BOOL any = NO;
        any |= SFDInstallBlockMethod(unitClass, "setGetUnitNextBufferBlock:",
                                     (IMP)SFVEAudioUnitSetUnitBlock,
                                     &gVEAudioUnitSetUnitOrig);
        any |= SFDInstallBlockMethod(unitClass, "getUnitNextBufferBlock",
                                     (IMP)SFVEAudioUnitGetUnitBlock,
                                     &gVEAudioUnitGetUnitOrig);
        any |= SFDInstallBlockMethod(unitClass, "setGetNextBufferBlock:",
                                     (IMP)SFVEAudioUnitSetNextBlock,
                                     &gVEAudioUnitSetNextOrig);
        any |= SFDInstallBlockMethod(unitClass, "getNextBufferBlock",
                                     (IMP)SFVEAudioUnitGetNextBlock,
                                     &gVEAudioUnitGetNextOrig);
        any |= SFDInstallInitHook(unitClass, (IMP)SFVEAudioUnitInit,
                                  &gVEAudioUnitInitOrig);
        if (any) {
            __atomic_store_n(&gVEAudioUnitHooked, 1, __ATOMIC_RELEASE);
        }
    }

    Class queueClass = objc_getClass("VEAudioQueueUnit");
    if (queueClass) {
        __atomic_store_n(&gSFDHasClasses, 1, __ATOMIC_RELAXED);
        __atomic_store_n(&gSFDQueueClassFound, 1, __ATOMIC_RELAXED);
        BOOL any = NO;
        any |= SFDInstallBlockMethod(queueClass, "setGetUnitNextBufferBlock:",
                                     (IMP)SFVEAudioQueueSetUnitBlock,
                                     &gVEAudioQueueSetUnitOrig);
        any |= SFDInstallBlockMethod(queueClass, "getUnitNextBufferBlock",
                                     (IMP)SFVEAudioQueueGetUnitBlock,
                                     &gVEAudioQueueGetUnitOrig);
        any |= SFDInstallBlockMethod(queueClass, "setGetNextBufferBlock:",
                                     (IMP)SFVEAudioQueueSetNextBlock,
                                     &gVEAudioQueueSetNextOrig);
        any |= SFDInstallBlockMethod(queueClass, "getNextBufferBlock",
                                     (IMP)SFVEAudioQueueGetNextBlock,
                                     &gVEAudioQueueGetNextOrig);
        any |= SFDInstallInitHook(queueClass, (IMP)SFVEAudioQueueInit,
                                  &gVEAudioQueueInitOrig);
        if (any) {
            __atomic_store_n(&gVEAudioQueueHooked, 1, __ATOMIC_RELEASE);
        }
    }

    __atomic_store_n(&gSFDHooksInstalled,
                     (gVEAudioUnitHooked && gVEAudioQueueHooked) ? 1 : 0,
                     __ATOMIC_RELEASE);

    int after = __atomic_load_n(&gSFDMethodsWrapped, __ATOMIC_ACQUIRE);
    if (after != before) {
        SFLog(@"Douyin block methods wrapped=%d", after);
    }

    BOOL nowKnown = __atomic_load_n(&gSFDHasClasses, __ATOMIC_ACQUIRE) != 0;
    if (!wasKnown && nowKnown) {
        const char *symbols[] = {"p_setupMixerUnit", "p_setupOutputUnit",
                                 "createAudioBufferQueue"};
        for (NSUInteger i = 0; i < sizeof(symbols) / sizeof(symbols[0]); i++) {
            void *address = dlsym(RTLD_DEFAULT, symbols[i]);
            SFLog(@"Douyin setup symbol %s=%p", symbols[i], address);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyCurrentSettings];
            [self startNudgeTimer];
        });
    }

    BOOL done = gVEAudioUnitHooked && gVEAudioQueueHooked;
    if (done || attempt >= 300) {
        SFLog(@"Douyin hook retry finished (unit=%d queue=%d methods=%d)",
              gVEAudioUnitHooked, gVEAudioQueueHooked,
              __atomic_load_n(&gSFDMethodsWrapped, __ATOMIC_ACQUIRE));
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [self installAttempt:attempt + 1];
    });
}

+ (void)allocateStateIfNeeded {
    if (gSFDState) {
        return;
    }
    SFDState *state = calloc(1, sizeof(SFDState));
    if (!state) {
        return;
    }
    state->delayCapacity = (UInt32)(SFD_SAMPLE_RATE * 2.0f);
    // 12 ms at 192 kHz covers the Haas range for every supported rate.
    state->spatialCapacity = 2400;
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        state->spatialBuffer[c] = calloc(state->spatialCapacity, sizeof(float));
    }
    static const float combMs[SFD_MAX_CHANNELS][SFD_COMB] = {
        {29.7f, 37.1f, 41.1f, 43.7f}, {32.2f, 39.6f, 44.0f, 46.9f},
        {29.7f, 37.1f, 41.1f, 43.7f}, {32.2f, 39.6f, 44.0f, 46.9f},
        {29.7f, 37.1f, 41.1f, 43.7f}, {32.2f, 39.6f, 44.0f, 46.9f},
        {29.7f, 37.1f, 41.1f, 43.7f}, {32.2f, 39.6f, 44.0f, 46.9f}
    };
    static const float allpassMs[SFD_MAX_CHANNELS][SFD_ALLPASS] = {
        {5.0f, 1.7f}, {5.3f, 1.9f}, {5.0f, 1.7f}, {5.3f, 1.9f},
        {5.0f, 1.7f}, {5.3f, 1.9f}, {5.0f, 1.7f}, {5.3f, 1.9f}
    };
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        state->delayBuffer[c] = calloc(state->delayCapacity, sizeof(float));
        for (int k = 0; k < SFD_COMB; k++) {
            UInt32 length = (UInt32)(combMs[c][k] * SFD_SAMPLE_RATE / 1000.0f);
            if (length < 1) length = 1;
            state->combLength[c][k] = length;
            state->combBuffer[c][k] = calloc(length, sizeof(float));
        }
        for (int a = 0; a < SFD_ALLPASS; a++) {
            UInt32 length = (UInt32)(allpassMs[c][a] * SFD_SAMPLE_RATE / 1000.0f);
            if (length < 1) length = 1;
            state->allpassLength[c][a] = length;
            state->allpassBuffer[c][a] = calloc(length, sizeof(float));
        }
    }
    gSFDState = state;
}

+ (void)applyCurrentSettings {
    [self allocateStateIfNeeded];
    SFDState *state = gSFDState;
    if (!state) {
        return;
    }
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];

    SFDParams params;
    memset(&params, 0, sizeof(params));
    BOOL eqEnabled = [settings effectiveEQEnabled];
    params.eqGain = eqEnabled ? powf(10.0f, [settings effectiveEQGlobalGain] / 20.0f) : 1.0f;
    BOOL eqBandsActive = NO;
    for (NSUInteger i = 0; i < SFD_EQ_BANDS; i++) {
        float gainDb = eqEnabled ? [settings effectiveEQGainAtIndex:i] : 0.0f;
        if (fabsf(gainDb) >= 0.01f) {
            eqBandsActive = YES;
        }
        SFDComputePeaking(SFD_SAMPLE_RATE, kSFEQBandFrequencies[i], gainDb,
                          0.667f, &params.eq[i]);
    }
    params.eqBandsActive = eqBandsActive ? 1 : 0;
    params.eqGainActive = fabsf(params.eqGain - 1.0f) > 1e-4f ? 1 : 0;
    // A flat EQ with unity gain is a no-op; skipping it saves ten biquads per
    // sample without changing the sound at all.
    params.eqEnabled = (params.eqBandsActive || params.eqGainActive) ? 1 : 0;

    float reverbValues[6] = {0};
    BOOL reverbEnabled = NO;
    [settings getEffectiveReverbValues:reverbValues enabled:&reverbEnabled];
    params.reverbEnabled = reverbEnabled ? 1 : 0;
    params.reverbWet = reverbEnabled
        ? SFDClamp(reverbValues[0] / 100.0f, 0.0f, 1.0f) : 0.0f;
    params.reverbGain = powf(10.0f, reverbValues[1] / 20.0f);
    float decay = SFDClamp((reverbValues[4] + reverbValues[5]) * 0.5f, 0.05f, 20.0f);
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        for (int k = 0; k < SFD_COMB; k++) {
            float seconds = (float)state->combLength[c][k] / SFD_SAMPLE_RATE;
            float feedback = powf(10.0f, -3.0f * seconds / decay);
            params.combFeedback[c][k] = SFDClamp(feedback, 0.0f, 0.95f);
        }
    }

    float delayValues[4] = {0};
    BOOL delayEnabled = NO;
    [settings getEffectiveDelayValues:delayValues enabled:&delayEnabled];
    params.delayEnabled = delayEnabled ? 1 : 0;
    params.delayWet = delayEnabled
        ? SFDClamp(delayValues[0] / 100.0f, 0.0f, 1.0f) : 0.0f;
    params.delayTime = SFDClamp(delayValues[1], 0.0f, 2.0f);
    params.delayFeedback = SFDClamp(delayValues[2] / 100.0f, -0.95f, 0.95f);
    float cutoff = SFDClamp(delayValues[3], 10.0f, SFD_SAMPLE_RATE * 0.49f);
    params.delayLPAlpha = SFDClamp(
        expf(-2.0f * (float)M_PI * cutoff / SFD_SAMPLE_RATE), 0.0f, 0.9999f);

    float balance = [settings effectiveBalance];
    params.balanceL = balance > 0.0f ? 1.0f - balance : 1.0f;
    params.balanceR = balance < 0.0f ? 1.0f + balance : 1.0f;

    params.spatialWidth = SFDClamp(settings.teslaSpatialWidth, 0.0f, 1.0f);
    params.spatialCross = SFDClamp(settings.teslaCrossfeed, 0.0f, 0.35f);
    params.spatialHaasMs = SFDClamp(settings.teslaHaasMs, 0.0f, 12.0f);
    params.spatialEnabled = (settings.teslaEnabled &&
        (params.spatialWidth > 0.001f || params.spatialCross > 0.001f ||
         params.spatialHaasMs > 0.01f)) ? 1 : 0;

    params.maxEnabled = settings.maxEnabled ? 1 : 0;
    if (params.maxEnabled) {
        SFMaxDSPBuild(&params.maxParams, SFD_SAMPLE_RATE,
                      settings.maxSub, settings.maxBass, settings.maxPresence,
                      settings.maxAir, settings.maxExciter, settings.maxWidth,
                      settings.maxThreshold, settings.maxRatio, settings.maxAttack,
                      settings.maxRelease, settings.maxOutput,
                      settings.maxCompressor ? 1 : 0);
    } else {
        memset(&params.maxParams, 0, sizeof(params.maxParams));
    }
    // The end-of-chain limiter is independent of the 最强音效 section so that
    // "EQ + limiter only" is a real minimal chain for long-run comparison.
    params.maxLimiter = settings.maxLimiter ? 1 : 0;
    // Use the *effective* EQ flag: a flat EQ with unity gain is a no-op and
    // must not keep the whole realtime chain awake.
    params.anyEffect = (params.eqEnabled || reverbEnabled || delayEnabled ||
                        fabsf(balance) > 0.001f || params.maxEnabled ||
                        params.spatialEnabled) ? 1 : 0;
    params.enabled = (settings.applyToPlayback && params.anyEffect &&
                      !__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE)) ? 1 : 0;
    params.bypass = settings.processingBypass ? 1 : 0;

    // Publish a fully built immutable snapshot; the audio thread only ever
    // reads the pointer it loaded.  The previous one is freed later.  If the
    // values did not actually change (e.g. a slider set to the same value),
    // keep the existing snapshot instead of churning the allocator.
    SFDParams *current = SFDCurrentSnapshot();
    if (current && memcmp(current, &params, sizeof(SFDParams)) == 0) {
        // identical parameters: nothing to publish
    } else {
        SFDParams *snapshot = malloc(sizeof(SFDParams));
        if (snapshot) {
            *snapshot = params;
            SFDParams *old = __atomic_exchange_n(&gSFDSnapshot, snapshot,
                                                 __ATOMIC_ACQ_REL);
            __atomic_add_fetch(&gSFDSnapshotVersion, 1, __ATOMIC_RELAXED);
            if (old) {
                SFDRetireSnapshot(old);
            }
            SFDFlushRetiredSnapshots();
        }
    }

    BOOL on = params.enabled != 0;
    BOOL previous = __atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE) != 0;
    __atomic_store_n(&state->bypass, params.bypass, __ATOMIC_RELEASE);
    __atomic_store_n(&state->realtimeOn, on ? 1 : 0, __ATOMIC_RELEASE);
    if (on && !previous) {
        // ~1 s worth of frames at 48 kHz (ASBD is not exposed by these setters),
        // with a 1.2 s wall-clock backstop enforced in SFDEndGrayIfDue.
        __atomic_store_n(&state->grayTargetFrames, 48000, __ATOMIC_RELEASE);
        __atomic_store_n(&state->graySeenFrames, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&state->grayStartNs, SFDNowNs(), __ATOMIC_RELEASE);
        __atomic_store_n(&state->grayActive, 1, __ATOMIC_RELEASE);
    } else if (!on) {
        __atomic_store_n(&state->grayActive, 0, __ATOMIC_RELEASE);
    }
    // The bypass skips every callback, so keep the gray label from sticking.
    if (__atomic_load_n(&state->bypass, __ATOMIC_ACQUIRE)) {
        __atomic_store_n(&state->grayActive, 0, __ATOMIC_RELEASE);
    }
}

+ (BOOL)isActive {
    return SFDouyinIsActive();
}

static NSString *SFDDiagSuffix(void) {
    int found = (gSFDUnitClassFound || gSFDQueueClassFound) ? 1 : 0;
    int methods = __atomic_load_n(&gSFDMethodsWrapped, __ATOMIC_ACQUIRE);
    int instances = __atomic_load_n(&gSFDInstanceCount, __ATOMIC_ACQUIRE);
    uint64_t calls = __atomic_load_n(&gSFDWrapperCalls, __ATOMIC_ACQUIRE);
    return [NSString stringWithFormat:@" 类=%@ 方法=%d 实例=%d 回调=%llu AU=命中%llu",
            found ? @"有" : @"无", methods, instances,
            (unsigned long long)calls,
            (unsigned long long)[SFAudioUnitProcessor hitCount]];
}

+ (NSString *)formatText {
    SFDState *state = gSFDState;
    if (!state) {
        return @"未知(已直通)";
    }
    if (__atomic_load_n(&state->bypass, __ATOMIC_ACQUIRE)) {
        return @"旁路(未处理)";
    }
    if (!__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) {
        return @"未知(已直通)";
    }
    int kind = state->detectedKind;
    if (kind == SFDFmtUnknown) {
        return @"未知(已直通)";
    }
    NSString *name = [NSString stringWithUTF8String:SFDFmtName(kind)] ?: @"?";
    return [NSString stringWithFormat:@"%@ %uch %@ %u帧", name,
            (unsigned)state->detectedChannels,
            state->detectedPlanar ? @"分离" : @"交错",
            (unsigned)state->detectedFrames];
}

+ (NSString *)performanceText {
    SFDState *state = gSFDState;
    if (!state) {
        return @"耗时=0.00ms(0%) 模式=完整 瞬态=0 自动隔离=无";
    }
    float ms = state->perfLastMs;
    if (!isfinite(ms) || ms < 0.0f) ms = 0.0f;
    float pct = state->perfRatioEma * 100.0f;
    if (!isfinite(pct) || pct < 0.0f) pct = 0.0f;
    NSString *mode = @"完整";
    if (state->perfLevel == 1) mode = @"轻量";
    else if (state->perfLevel >= 2) mode = @"EQ";
    int transients = __atomic_load_n(&state->transientEvents, __ATOMIC_ACQUIRE);
    NSString *isolation = @"无";
    if (state->isolationStage == 1) isolation = @"混响";
    else if (state->isolationStage == 2) isolation = @"延迟";
    else if (state->isolationStage >= 3) isolation = @"谐波";
    return [NSString stringWithFormat:
            @"耗时=%.2fms(%.0f%%) 模式=%@ 瞬态=%d 自动隔离=%@",
            ms, pct, mode, transients, isolation];
}

+ (NSString *)diagnosticsText {
    SFDState *state = gSFDState;
    if (!state) {
        return @"格式=未知(已直通) 峰值=0.00 限幅=1.00x 重复=0";
    }
    int duplicates = __atomic_load_n(&state->pathSkips, __ATOMIC_ACQUIRE) +
                     __atomic_load_n(&gSFDDuplicateSkips, __ATOMIC_ACQUIRE) +
                     (int)[SFAudioUnitProcessor duplicateSkipCount];
    float peak = state->lastPeak;
    float gain = state->limiterGain;
    float inRms = state->inRms;
    float outRms = state->outRms;
    float autoGain = state->autoGain;
    if (!isfinite(peak)) peak = 0.0f;
    if (!isfinite(gain) || gain <= 0.0f) gain = 1.0f;
    if (!isfinite(inRms) || inRms < 0.0f) inRms = 0.0f;
    if (!isfinite(outRms) || outRms < 0.0f) outRms = 0.0f;
    if (!isfinite(autoGain) || autoGain <= 0.0f || autoGain > 1.0f) autoGain = 1.0f;
    NSString *prefix = __atomic_load_n(&state->bypass, __ATOMIC_ACQUIRE)
        ? @"旁路=开 " : @"";
    return [NSString stringWithFormat:
            @"%@格式=%@ 入=%.3f 出=%.3f 自动增益=%.2f 峰值=%.2f 限幅=%.2fx 重复=%d",
            prefix, [self formatText], inRms, outRms, autoGain, peak, gain,
            duplicates];
}

+ (nullable NSString *)statusText {
    if (!__atomic_load_n(&gSFDHasClasses, __ATOMIC_ACQUIRE)) {
        return nil;
    }
    NSString *diag = SFDDiagSuffix();
    int methods = __atomic_load_n(&gSFDMethodsWrapped, __ATOMIC_ACQUIRE);
    int wrapped = __atomic_load_n(&gSFDWrappedBlocks, __ATOMIC_ACQUIRE);
    SFDState *state = gSFDState;
    if (!state) {
        if (methods == 0 && wrapped == 0) {
            return [@"直通：抖音未找到块设置方法" stringByAppendingString:diag];
        }
        if (wrapped > 0) {
            return [@"直通：抖音块已包装但无回调" stringByAppendingString:diag];
        }
        return [@"直通：抖音" stringByAppendingString:diag];
    }
    if (__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE)) {
        return [@"已停用：抖音回调异常" stringByAppendingString:diag];
    }
    static int lastLoggedEvents = 0;
    int events = __atomic_load_n(&state->selfCheckEvents, __ATOMIC_ACQUIRE);
    if (events != lastLoggedEvents) {
        lastLoggedEvents = events;
        float ratio = state->outRms / (state->inRms + 1e-9f);
        SFLog(@"Douyin self-check reset #%d reason=%d ratio=%.2f",
              events, state->selfCheckReason, (double)ratio);
    }
    static int lastGuardEvents = 0;
    int guardEvents = __atomic_load_n(&state->effectGuardEvents, __ATOMIC_ACQUIRE);
    if (guardEvents != lastGuardEvents) {
        lastGuardEvents = guardEvents;
        SFLog(@"Douyin effect guard #%d effect=%d reverb=%.2f delay=%.2f max=%.2f",
              guardEvents, state->effectGuardReason,
              (double)state->reverbWetScale, (double)state->delayWetScale,
              (double)state->maxWetScale);
    }
    static int lastPerfEvents = 0;
    int perfEvents = __atomic_load_n(&state->perfEvents, __ATOMIC_ACQUIRE);
    if (perfEvents != lastPerfEvents) {
        lastPerfEvents = perfEvents;
        SFLog(@"Douyin perf governor #%d level=%d time=%.2fms(%.0f%%)",
              perfEvents, state->perfLevel, (double)state->perfLastMs,
              (double)(state->perfRatioEma * 100.0f));
    }
    static int lastIsolationEvents = 0;
    int isolationEvents = __atomic_load_n(&state->isolationEvents, __ATOMIC_ACQUIRE);
    if (isolationEvents != lastIsolationEvents) {
        lastIsolationEvents = isolationEvents;
        SFLog(@"Douyin isolation #%d stage=%d transients=%d autoGain=%.2f",
              isolationEvents, state->isolationStage,
              __atomic_load_n(&state->transientEvents, __ATOMIC_ACQUIRE),
              (double)state->autoGain);
    }
    if (__atomic_load_n(&state->bypass, __ATOMIC_ACQUIRE)) {
        return [@"直通：处理旁路已开" stringByAppendingString:diag];
    }
    SFDEndGrayIfDue(state);
    if (__atomic_load_n(&state->grayActive, __ATOMIC_ACQUIRE)) {
        uint64_t start = __atomic_load_n(&state->grayStartNs, __ATOMIC_ACQUIRE);
        double elapsed = start != 0
            ? (double)(SFDNowNs() - start) / 1000000000.0 : 0.0;
        double progress = elapsed;
        if (progress < 0.0) progress = 0.0;
        if (progress > 1.0) progress = 1.0;
        return [[NSString stringWithFormat:@"直通：抖音灰度自检中 %.1f/1.0s", progress]
                stringByAppendingString:diag];
    }
    int path = __atomic_load_n(&state->path, __ATOMIC_ACQUIRE);
    if (path == 0) {
        uint64_t calls = __atomic_load_n(&gSFDWrapperCalls, __ATOMIC_ACQUIRE);
        if (calls > 0 &&
            !__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) {
            return [@"直通：抖音（未启用效果）" stringByAppendingString:diag];
        }
        if (methods == 0 && wrapped == 0) {
            return [@"直通：抖音未找到块设置方法" stringByAppendingString:diag];
        }
        if (wrapped > 0) {
            return [@"直通：抖音块已包装但无回调" stringByAppendingString:diag];
        }
        return [@"直通：抖音" stringByAppendingString:diag];
    }
    if (path >= 3) {
        // AudioUnit callback / render fallback: reported by SFAudioUnitProcessor.
        return nil;
    }
    if (__atomic_load_n(&state->formatBad, __ATOMIC_ACQUIRE)) {
        return [@"直通：抖音格式不支持" stringByAppendingString:diag];
    }
    if (!__atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE)) {
        return [@"直通：抖音播放器（无已启用效果）" stringByAppendingString:diag];
    }
    NSString *base = path == 1 ? @"打开：抖音播放器接管（AudioUnit）"
                               : @"打开：抖音播放器接管（AudioQueue）";
    return [base stringByAppendingString:diag];
}

@end
