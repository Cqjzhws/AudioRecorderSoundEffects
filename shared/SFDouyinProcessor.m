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
#import "SFLog.h"

#define SFD_MAX_CHANNELS 8
#define SFD_MAX_FRAMES 8192
#define SFD_EQ_BANDS 10
#define SFD_COMB 4
#define SFD_ALLPASS 2
#define SFD_SAMPLE_RATE 44100.0f

// Tesla section: 32 Hz - 16 kHz, the same 10 bands as the iOS system EQ.
static const float kSFDTeslaBandFrequencies[SF_TESLA_BAND_COUNT] = {
    32.0f, 64.0f, 125.0f, 250.0f, 500.0f,
    1000.0f, 2000.0f, 4000.0f, 8000.0f, 16000.0f
};

typedef struct {
    float b0, b1, b2, a1, a2;
} SFDBiquad;

typedef struct {
    float x1, x2, y1, y2;
} SFDBiquadState;

typedef struct {
    int teslaEnabled;
    int teslaBandsActive;
    SFDBiquad teslaEq[10];
    float teslaEqQ[10];
    float teslaEqFreq[10];
    int teslaEqType[10];
    // Band gains are kept so the coefficients can be rebuilt for whatever
    // sample rate the host actually runs (44.1k vs 48k changes every centre
    // frequency if the biquads are baked at a fixed rate).
    float teslaEqGain[10];
    float preGain;
    int preGainActive;
    int reverbEnabled;
    float reverbWet, reverbGain;
    float reverbPreDelayMs;
    float reverbDamping;
    float reverbDiffusion;
    float reverbWidth;
    float combFeedback[SFD_MAX_CHANNELS][SFD_COMB];
    float balanceL, balanceR;
    int spatialEnabled;
    float spatialWidth, spatialCross, spatialHaasMs;

    // Tesla preset engine modules.
    int tbEnabled;
    float tbEarly, tbVirtualBass, tbHRTF;
    float tbCompRatio;
    float tbCompThreshold;
    float tbCompAttackMs;
    float tbCompReleaseMs;
    float tbCompMakeup;
    float tbCompKneeDb;
    float tbLimiterCeiling;
    int tbLimiterHard;

    // P1 dynamic processing.
    float gateThreshold;
    float gateAttackMs;
    float gateReleaseMs;
    int deEsserActive;
    float deEsserAmount;
    int loudnessActive;
    float loudnessTargetLufs;
    int mbActive;
    float mbLowTh, mbLowRatio;
    float mbMidTh, mbMidRatio;
    float mbHighTh, mbHighRatio;

    // Phase / alignment.
    int phaseInvertL, phaseInvertR;
    float delayLMs, delayRMs;
    float msBalance;

    int anyEffect;
    // Diagnostic: 1 = EQ + limiter only, 2 = limiter only (no EQ/pre-gain).
    int minimalMode;
    // Diagnostic capture: dump input / output blocks to /tmp for offline
    // analysis (turned on from the menu, capped to a few seconds).
    int capture;
    // Which diagnostic mode produced this capture (2 minimal, 3 limiter-only,
    // 4 full).  Used to keep one file pair per mode so they can be compared.
    int captureTag;
    // Immutable snapshot flags, written once on the main thread.
    int enabled;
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
    volatile int stallStrikes;
    volatile uint64_t stallFirstNs;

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

    // Latest detected buffer shape.
    volatile int detectedKind;
    volatile int detectedChannels;
    volatile int detectedFrames;
    volatile int detectedPlanar;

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
    // New-stream fade-in: ramps the processed signal up from silence so the
    // first block of a new video / live room is never passed through dry at
    // full loudness.
    float streamFade;
    // Set when the DSP memory has to be cleared mid-stream. The reset is
    // performed after a short fade-out so clearing filters / reverb buffers
    // cannot produce an audible pop.
    int softResetPending;
    // Last sample emitted per channel: every block starts by blending from it,
    // which removes the waveform step ("嗤") at a video switch.
    float lastOut[SFD_MAX_CHANNELS];
    // Set at a hand-off only: blend that one block from the previous sample.
    int handoffBlend;
    // Hand-off level ramp: when a loud stream (图文 BGM) takes over from an
    // audible stream, the waveform blend keeps the seam continuous but the
    // loudness still jumps from the old stream's level to the new stream's
    // full amplitude within one block — that loudness step is the remaining
    // 图文 "瞬间爆音". The new stream starts at the old stream's level and
    // ramps to full over ~60 ms.
    float handoffGain;
    float handoffGainStep;
    int handoffRampFrames;
    // RMS of the last emitted block, used to size the hand-off level ramp.
    float prevOutRms;
    // Onset tracking: an image/text post (图文) or any clip that starts with a
    // full-scale transient after silence has to be ramped in, otherwise the
    // very first sample is heard as a burst.
    float prevInRms;
    float quietFrames;

    // Per-effect long-term stability: wet is capped and can be trimmed further
    // when an effect's output/input energy keeps growing.
    float reverbWetScale;
    float reverbInRms, reverbOutRms, reverbExcess;
    int reverbGuardFired;
    volatile int effectGuardEvents;
    volatile int effectGuardReason;
    float silenceFrames;

    SFDBiquadState teslaEqState[SFD_MAX_CHANNELS][10];
    float tbVbLow[SFD_MAX_CHANNELS];
    float tbVbDcX[SFD_MAX_CHANNELS];
    float tbVbDcY[SFD_MAX_CHANNELS];
    float tbHrtfLp[SFD_MAX_CHANNELS];
    float tbCompEnv[SFD_MAX_CHANNELS];
    float tbCompGain[SFD_MAX_CHANNELS];
    float tbHrtfHist[SFD_MAX_CHANNELS][8];
    float tbHrtfDelay[SFD_MAX_CHANNELS][16];
    int tbHrtfPos;

    // Deinterleave / convert scratch for non-float32 buffers.  Preallocated so
    // the realtime callback never touches the allocator.
    float convertScratch[SFD_MAX_CHANNELS][SFD_MAX_FRAMES];

    // Very short Haas delay for the Tesla spatial presets.
    float *spatialBuffer[SFD_MAX_CHANNELS];
    UInt32 spatialCapacity;
    UInt32 spatialIndex;

    // Early-reflection taps for the Tesla presets.
    float *tbErBuffer[SFD_MAX_CHANNELS];
    UInt32 tbErCapacity;
    UInt32 tbErIndex;

    float *combBuffer[SFD_MAX_CHANNELS][SFD_COMB];
    UInt32 combLength[SFD_MAX_CHANNELS][SFD_COMB];
    UInt32 combIndex[SFD_MAX_CHANNELS][SFD_COMB];
    float combLP[SFD_MAX_CHANNELS][SFD_COMB];

    float *allpassBuffer[SFD_MAX_CHANNELS][SFD_ALLPASS];
    UInt32 allpassLength[SFD_MAX_CHANNELS][SFD_ALLPASS];
    UInt32 allpassIndex[SFD_MAX_CHANNELS][SFD_ALLPASS];

    // Wet pre-delay (up to 80 ms, shared write index across channels).
    float *reverbPreBuffer[SFD_MAX_CHANNELS];
    UInt32 reverbPreCapacity;
    UInt32 reverbPreIndex;

    // P1 dynamic processing state.
    float deEsserLp[SFD_MAX_CHANNELS];
    float deEsserEnv;
    float deEsserGain;
    float loudGain;
    float mbLpState[SFD_MAX_CHANNELS][4];
    float mbHpState[SFD_MAX_CHANNELS][4];
    float mbEnv[SFD_MAX_CHANNELS][3];
    float mbGain[SFD_MAX_CHANNELS][3];

    // Channel alignment delay (up to 5 ms).
    float *alignBuffer[SFD_MAX_CHANNELS];
    UInt32 alignCapacity;
    UInt32 alignIndex;

} SFDState;

static SFDState *gSFDState;
volatile uint64_t gSFAppliedFrames;
volatile int gSFDDuplicateSkips;

// Settings publish request: any realtime path can set this without ObjC or
// locks; the main-thread pump consumes it.
static volatile int gSFDApplyRequest;
void SFDRequestSettingsApply(void) {
    __atomic_store_n(&gSFDApplyRequest, 1, __ATOMIC_RELEASE);
}
BOOL SFDConsumeSettingsApplyRequest(void) {
    return __atomic_exchange_n(&gSFDApplyRequest, 0, __ATOMIC_ACQ_REL) != 0;
}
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
    uint64_t lastSignalNs; // last callback that actually carried audio
    int readOnly;
    // Dry passthrough fade (v5.66): counts this owner's consecutive audible
    // blocks that were skipped (non-owner).  Only ever written from this
    // owner's own callback thread, so no cross-thread races.
    int dryBlocks;
    uint64_t lastDryNs;
    // Last sample (per channel) of the most recent attenuated dry block —
    // used as the blend source when this stream later becomes owner, so the
    // processed output continues exactly where the dry passthrough left off.
    float lastDrySample[SFD_MAX_CHANNELS];
} SFDOwnerStat;
static SFDOwnerStat gSFDOwners[SFD_MAX_OWNERS];
static volatile const void *gSFDActiveOwner;
// The owner that was active immediately before the current one; used to tell
// the losing stream of a steal (fade its dry blocks OUT) from the entering
// stream (fade its dry blocks IN).
static volatile const void *gSFDPrevActiveOwner;
static volatile int gSFDOwnerChanges;
static volatile int gSFDOwnerSkips;
static volatile int gSFDSkippedAudible;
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

// UI level meter: audio thread stores RMS + timestamp atomically, the panel
// polls at ~25 Hz. No locks, no allocation, no ObjC in the publish path.
static volatile float gSFMeterInRms;
static volatile float gSFMeterOutRms;
static volatile uint64_t gSFMeterNs;

void SFMeterPublish(float inRms, float outRms) {
    if (!isfinite(inRms)) inRms = 0.0f;
    if (!isfinite(outRms)) outRms = 0.0f;
    __atomic_store((float *)&gSFMeterInRms, &inRms, __ATOMIC_RELAXED);
    __atomic_store((float *)&gSFMeterOutRms, &outRms, __ATOMIC_RELAXED);
    uint64_t now = SFDNowNs();
    __atomic_store(&gSFMeterNs, &now, __ATOMIC_RELEASE);
}

BOOL SFMeterRead(float *inRms, float *outRms) {
    uint64_t ns = 0;
    __atomic_load(&gSFMeterNs, &ns, __ATOMIC_ACQUIRE);
    uint64_t now = SFDNowNs();
    if (ns == 0 || now - ns > 450000000ull) {
        if (inRms) *inRms = 0.0f;
        if (outRms) *outRms = 0.0f;
        return NO;
    }
    float in = 0.0f;
    float out = 0.0f;
    __atomic_load((float *)&gSFMeterInRms, &in, __ATOMIC_RELAXED);
    __atomic_load((float *)&gSFMeterOutRms, &out, __ATOMIC_RELAXED);
    if (inRms) *inRms = in;
    if (outRms) *outRms = out;
    return YES;
}

// Self-check telemetry (audio thread writes atomics only).
static volatile uint64_t gSFDLastCallbackNs;
static volatile uint64_t gSFDTotalBlocks;
static volatile uint64_t gSFDProcessedBlocks;
static volatile float gSFDInPeak;
static volatile float gSFDOutPeak;
static volatile int gSFDSnapshotValid;
static volatile int gSFDSelfHealLevel;
static volatile uint64_t gSFDLastRepairNs;

BOOL SFDReadTelemetry(SFDTelemetry *out) {
    if (!out) return NO;
    __atomic_load((uint64_t *)&gSFDLastCallbackNs, &out->lastCallbackNs, __ATOMIC_ACQUIRE);
    __atomic_load((uint64_t *)&gSFDTotalBlocks, &out->totalBlocks, __ATOMIC_RELAXED);
    __atomic_load((uint64_t *)&gSFDProcessedBlocks, &out->processedBlocks, __ATOMIC_RELAXED);
    __atomic_load((float *)&gSFDInPeak, &out->inPeak, __ATOMIC_RELAXED);
    __atomic_load((float *)&gSFDOutPeak, &out->outPeak, __ATOMIC_RELAXED);
    out->snapshotValid = __atomic_load_n(&gSFDSnapshotValid, __ATOMIC_RELAXED);
    SFDState *state = gSFDState;
    if (state) {
        out->pathId = __atomic_load_n(&state->path, __ATOMIC_RELAXED);
        out->realtimeOn = __atomic_load_n(&state->realtimeOn, __ATOMIC_RELAXED);
        out->permanent = __atomic_load_n(&state->permanent, __ATOMIC_RELAXED);
        out->reason = __atomic_load_n(&state->reason, __ATOMIC_RELAXED);
        out->formatBad = __atomic_load_n(&state->formatBad, __ATOMIC_RELAXED);
        out->pathSkips = __atomic_load_n(&state->pathSkips, __ATOMIC_RELAXED);
        out->stateResets = __atomic_load_n(&state->stateResets, __ATOMIC_RELAXED);
    }
    out->ownerSkips = __atomic_load_n(&gSFDOwnerSkips, __ATOMIC_RELAXED);
    out->skippedAudible = __atomic_load_n(&gSFDSkippedAudible, __ATOMIC_RELAXED);
    out->ownerChanges = __atomic_load_n(&gSFDOwnerChanges, __ATOMIC_RELAXED);
    return YES;
}

void SFDSelfHealRequest(int level) {
    if (level < 2) level = 2;
    if (level > 3) level = 3;
    __atomic_store_n(&gSFDSelfHealLevel, level, __ATOMIC_RELEASE);
}

void SFDMarkRepair(void) {
    uint64_t now = SFDNowNs();
    __atomic_store(&gSFDLastRepairNs, &now, __ATOMIC_RELEASE);
}

BOOL SFDMeterRepairActive(void) {
    uint64_t ns = 0;
    __atomic_load(&gSFDLastRepairNs, &ns, __ATOMIC_RELAXED);
    return ns != 0 && SFDNowNs() - ns < 3000000000ull;
}

static float SFDMeasurePeak(float **data, UInt32 frames, UInt32 channels, int planar) {
    float peak = 0.0f;
    for (UInt32 c = 0; c < channels; c++) {
        for (UInt32 i = 0; i < frames; i++) {
            float v = fabsf(planar ? data[c][i] : data[0][i * channels + c]);
            if (v > peak) peak = v;
        }
    }
    return peak;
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
    gSFDOwners[freeIndex].lastSignalNs = 0;
    return &gSFDOwners[freeIndex];
}

// `signalPeak` is the peak of the current callback's input.  A feed app keeps
// several units alive; the previous owner can keep ticking with silence while
// the new video's unit is the one actually playing.  Prefer the owner that is
// really carrying audio so the shared DSP state follows the audible stream.
static BOOL SFDOwnerShouldProcess(const void *owner, float signalPeak) {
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
    if (signalPeak > 1e-4f) {
        mine->lastSignalNs = now;
    }

    const void *active = (const void *)__atomic_load_n(&gSFDActiveOwner,
                                                       __ATOMIC_ACQUIRE);
    if (!active || active == owner) {
        if (active != owner) {
            __atomic_store_n(&gSFDActiveOwner, owner, __ATOMIC_RELEASE);
            __atomic_store_n(&gSFDPendingReset, 1, __ATOMIC_RELEASE);
            __atomic_add_fetch(&gSFDOwnerChanges, 1, __ATOMIC_RELAXED);
            SFDRequestSettingsApply();
            mine->dryBlocks = 0;
        }
        return YES;
    }
    // ROLLBACK (v5.65): restore the proven v5.60-1287 arbitration.  The later
    // experiments ("any audible stream steals" + steal lock) made things
    // dramatically worse: with two units ticking in parallel, every steal
    // re-armed the hand-off ramp (gain dropped to r and re-ramped) — heard as
    // frequent speaker pops, even on pause/play.  This rule is the last
    // on-device verified stable baseline.
    SFDOwnerStat *activeSlot = SFDOwnerSlot(active, NO);
    // The old unit often keeps ticking with silence for a while after a video
    // switch. Waiting 200/400 ms leaves the new video playing *unprocessed* for
    // that long, which is heard as a loud burst. React within a few blocks.
    BOOL stale = !activeSlot || now - activeSlot->lastNs > 60000000ull;
    BOOL faster = activeSlot && mine->intervalNs && activeSlot->intervalNs &&
                  mine->intervalNs * 2 < activeSlot->intervalNs;
    BOOL mineAudible = mine->lastSignalNs &&
                       now - mine->lastSignalNs < 80000000ull;
    BOOL activeAudible = activeSlot && activeSlot->lastSignalNs &&
                         now - activeSlot->lastSignalNs < 80000000ull;
    BOOL steal = stale || (mineAudible && !activeAudible) ||
                 (mineAudible && faster);
    if (steal) {
        __atomic_store_n(&gSFDPrevActiveOwner, active, __ATOMIC_RELEASE);
        __atomic_store_n(&gSFDActiveOwner, owner, __ATOMIC_RELEASE);
        __atomic_store_n(&gSFDPendingReset, 1, __ATOMIC_RELEASE);
        __atomic_add_fetch(&gSFDOwnerChanges, 1, __ATOMIC_RELAXED);
        SFDRequestSettingsApply();
        mine->dryBlocks = 0;
        return YES;
    }
    __atomic_add_fetch(&gSFDOwnerSkips, 1, __ATOMIC_RELAXED);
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
    // A new owner / format may be perfectly fine: allow the effect to retry
    // instead of staying disabled for the rest of the session.
    __atomic_store_n(&state->permanent, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&state->stallStrikes, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&state->stallFirstNs, 0, __ATOMIC_RELAXED);
    BOOL firstTime = __atomic_load_n(&state->runtimeInitialized, __ATOMIC_ACQUIRE) == 0;
    memset(state->teslaEqState, 0, sizeof(state->teslaEqState));
    memset(state->tbVbLow, 0, sizeof(state->tbVbLow));
    memset(state->tbVbDcX, 0, sizeof(state->tbVbDcX));
    memset(state->tbVbDcY, 0, sizeof(state->tbVbDcY));
    memset(state->tbHrtfLp, 0, sizeof(state->tbHrtfLp));
    memset(state->tbCompEnv, 0, sizeof(state->tbCompEnv));
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        state->tbCompGain[c] = 1.0f;
    }
    memset(state->tbHrtfHist, 0, sizeof(state->tbHrtfHist));
    memset(state->tbHrtfDelay, 0, sizeof(state->tbHrtfDelay));
    state->tbHrtfPos = 0;
    memset(state->combLP, 0, sizeof(state->combLP));
    memset(state->combIndex, 0, sizeof(state->combIndex));
    memset(state->allpassIndex, 0, sizeof(state->allpassIndex));
    memset(state->dcX1, 0, sizeof(state->dcX1));
    memset(state->dcY1, 0, sizeof(state->dcY1));
    if (!firstTime) {
        for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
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
            if (state->tbErBuffer[c] && state->tbErCapacity) {
                memset(state->tbErBuffer[c], 0,
                       state->tbErCapacity * sizeof(float));
            }
        }
    }
    state->spatialIndex = 0;
    state->tbErIndex = 0;
    state->lastPeak = 0.0f;
    state->limiterGain = 1.0f;
    state->autoGain = 1.0f;
    state->inRms = 0.0f;
    state->outRms = 0.0f;
    state->autoExcessFrames = 0.0f;
    state->gateGain = 1.0f;
    state->reverbWetScale = 1.0f;
    state->reverbInRms = 0.0f;
    state->reverbOutRms = 0.0f;
    state->reverbExcess = 0.0f;
    state->reverbGuardFired = 0;
    state->silenceFrames = 0.0f;
    state->lastOwner = NULL;
    state->lastRenderKey = 0;
    state->lastBufferNs = 0;
    state->snapshotSeen = NULL;
    state->switchFade = 0.0f; // always fade the (new) stream in after a reset
    state->streamFade = 0.0f;
    state->softResetPending = 0;
    memset(state->lastOut, 0, sizeof(state->lastOut));
    state->handoffBlend = 0;
    state->handoffGain = 1.0f;
    state->handoffGainStep = 0.0f;
    state->handoffRampFrames = 0;
    state->prevOutRms = 0.0f;
    state->prevInRms = 0.0f;
    state->quietFrames = 0.0f;
    __atomic_store_n(&state->runtimeInitialized, 1, __ATOMIC_RELEASE);
    __atomic_add_fetch(&state->stateResets, 1, __ATOMIC_RELAXED);
}

static BOOL SFDStateHealthy(SFDState *state) {
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        if (!isfinite(state->dcX1[c]) || fabsf(state->dcX1[c]) > 8.0f) return NO;
        if (!isfinite(state->dcY1[c]) || fabsf(state->dcY1[c]) > 8.0f) return NO;
        for (int k = 0; k < SFD_COMB; k++) {
            if (!isfinite(state->combLP[c][k]) || fabsf(state->combLP[c][k]) > 8.0f) {
                return NO;
            }
        }
        for (int b = 0; b < 10; b++) {
            SFDBiquadState *bq = &state->teslaEqState[c][b];
            if (!isfinite(bq->x1) || !isfinite(bq->x2) ||
                !isfinite(bq->y1) || !isfinite(bq->y2)) return NO;
        }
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
    float gain = state->limiterGain;
    if (!isfinite(gain) || gain <= 0.0f || gain > 1.0f) gain = 1.0f;
    float attack = state->limiterAttackCoeff;
    if (params->tbLimiterHard) {
        float sr = state->reportedSampleRate;
        if (!(sr >= 8000.0f && sr <= 192000.0f)) sr = SFD_SAMPLE_RATE;
        attack = expf(-1.0f / (0.0002f * sr));
    }
    float release = state->limiterReleaseCoeff;
    if (!(attack > 0.0f && attack < 1.0f)) attack = 0.999f;
    if (!(release > 0.0f && release < 1.0f)) release = 0.9999f;
    float threshold = SFDClamp(params->tbLimiterCeiling, 0.05f, 0.99f);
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

// Filter types used by the per-band EQ.
enum { SFDEqPeaking = 0, SFDEqLowShelf = 1, SFDEqHighShelf = 2 };

static void SFDComputeBiquad(float sampleRate, int type, float frequency,
                             float gainDB, float q, SFDBiquad *coeff) {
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
    float sinw = sinf(w0);
    float a0 = 1.0f;
    if (type == SFDEqLowShelf || type == SFDEqHighShelf) {
        float qSafe = SFDClamp(q, 0.3f, 8.0f);
        float alpha = sinw * 0.5f *
                      sqrtf((A + 1.0f / A) * (1.0f / qSafe - 1.0f) + 2.0f);
        float twoSqrtAAlpha = 2.0f * sqrtf(A) * alpha;
        if (type == SFDEqLowShelf) {
            coeff->b0 = A * ((A + 1.0f) - (A - 1.0f) * cosw + twoSqrtAAlpha);
            coeff->b1 = 2.0f * A * ((A - 1.0f) - (A + 1.0f) * cosw);
            coeff->b2 = A * ((A + 1.0f) - (A - 1.0f) * cosw - twoSqrtAAlpha);
            a0 = (A + 1.0f) + (A - 1.0f) * cosw + twoSqrtAAlpha;
            coeff->a1 = -2.0f * ((A - 1.0f) + (A + 1.0f) * cosw);
            coeff->a2 = (A + 1.0f) + (A - 1.0f) * cosw - twoSqrtAAlpha;
        } else {
            coeff->b0 = A * ((A + 1.0f) + (A - 1.0f) * cosw + twoSqrtAAlpha);
            coeff->b1 = -2.0f * A * ((A - 1.0f) + (A + 1.0f) * cosw);
            coeff->b2 = A * ((A + 1.0f) + (A - 1.0f) * cosw - twoSqrtAAlpha);
            a0 = (A + 1.0f) - (A - 1.0f) * cosw + twoSqrtAAlpha;
            coeff->a1 = 2.0f * ((A - 1.0f) - (A + 1.0f) * cosw);
            coeff->a2 = (A + 1.0f) - (A - 1.0f) * cosw - twoSqrtAAlpha;
        }
    } else {
        float qSafe = SFDClamp(q, 0.3f, 8.0f);
        float alpha = sinw / (2.0f * qSafe);
        a0 = 1.0f + alpha / A;
        coeff->b0 = (1.0f + alpha * A) / a0;
        coeff->b1 = (-2.0f * cosw) / a0;
        coeff->b2 = (1.0f - alpha * A) / a0;
        coeff->a1 = (-2.0f * cosw) / a0;
        coeff->a2 = (1.0f - alpha / A) / a0;
        return;
    }
    if (fabsf(a0) < 1e-9f) {
        coeff->b0 = 1.0f;
        coeff->b1 = coeff->b2 = coeff->a1 = coeff->a2 = 0.0f;
        return;
    }
    coeff->b0 /= a0;
    coeff->b1 /= a0;
    coeff->b2 /= a0;
    coeff->a1 /= a0;
    coeff->a2 /= a0;
}

static inline float SFDBiquadStepRaw(SFDBiquadState *state,
                                     const SFDBiquad *coeff, float input) {    float output = coeff->b0 * input + coeff->b1 * state->x1 +
                   coeff->b2 * state->x2 - coeff->a1 * state->y1 -
                   coeff->a2 * state->y2;
    state->x2 = state->x1;
    state->x1 = input;
    state->y2 = state->y1;
    state->y1 = output;
    return output;
}

static inline float SFDReverbCore(SFDState *state, UInt32 channel, float input,
                                  const SFDParams *params, float damping,
                                  float diffusion) {
    float sum = 0.0f;
    float lpCoeff = SFDClamp(damping, 0.0f, 0.95f);
    for (int k = 0; k < SFD_COMB; k++) {
        UInt32 index = state->combIndex[channel][k];
        float delayed = state->combBuffer[channel][k][index];
        state->combLP[channel][k] = delayed * (1.0f - lpCoeff) +
                                    state->combLP[channel][k] * lpCoeff;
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
    // Diffusion drives the allpass coefficient (0.30 fully diffuse .. 0.70).
    float g = SFDClamp(0.30f + 0.40f * diffusion, 0.0f, 0.70f);
    for (int a = 0; a < SFD_ALLPASS; a++) {
        UInt32 index = state->allpassIndex[channel][a];
        float buffered = state->allpassBuffer[channel][a][index];
        float output = -value + buffered;
        state->allpassBuffer[channel][a][index] = value + buffered * g;
        index++;
        if (index >= state->allpassLength[channel][a]) index = 0;
        state->allpassIndex[channel][a] = index;
        value = output;
    }
    return value;
}

// Reverb stage with wet pre-delay, damping, diffusion and stereo width.
// Runs per frame so the pre-delay write pointer stays shared and the wet
// signal of both channels can be widened before the dry/wet mix.
static void SFDProcessReverb(SFDState *state, float **data, UInt32 frames,
                             UInt32 channels, int planar,
                             const SFDParams *params, float wet, float sr) {
    UInt32 cap = state->reverbPreCapacity;
    UInt32 preDelay = (UInt32)(SFDClamp(params->reverbPreDelayMs, 0.0f, 80.0f) *
                               0.001f * sr);
    if (cap > 0 && preDelay >= cap) preDelay = cap - 1;
    UInt32 write = state->reverbPreIndex;
    if (cap > 0 && write >= cap) write = 0;
    float wetMix = SFDClamp(wet, 0.0f, 1.0f);
    float width = SFDClamp(params->reverbWidth, 0.0f, 1.0f);
    for (UInt32 i = 0; i < frames; i++) {
        float dry[SFD_MAX_CHANNELS];
        float wetSig[SFD_MAX_CHANNELS];
        for (UInt32 c = 0; c < channels; c++) {
            float x = planar ? data[c][i] : data[0][i * channels + c];
            dry[c] = x;
            float delayed = x;
            if (cap > 0 && state->reverbPreBuffer[c]) {
                state->reverbPreBuffer[c][write] = x;
                UInt32 read = write + cap - preDelay;
                if (read >= cap) read -= cap;
                delayed = state->reverbPreBuffer[c][read];
            }
            wetSig[c] = SFDReverbCore(state, c, delayed, params,
                                      params->reverbDamping,
                                      params->reverbDiffusion) *
                        params->reverbGain;
        }
        if (channels >= 2 && width < 0.999f) {
            float mid = (wetSig[0] + wetSig[1]) * 0.5f;
            float side = (wetSig[0] - wetSig[1]) * 0.5f * width;
            wetSig[0] = mid + side;
            wetSig[1] = mid - side;
        }
        for (UInt32 c = 0; c < channels; c++) {
            float out = dry[c] * (1.0f - wetMix) + wetSig[c] * wetMix;
            if (planar) {
                data[c][i] = out;
            } else {
                data[0][i * channels + c] = out;
            }
        }
        if (cap > 0) {
            write++;
            if (write >= cap) write = 0;
        }
    }
    state->reverbPreIndex = write;
}

// Noise gate: about -70 dBFS with a slow release.  Quiet passages that stay
// above the threshold are not chopped, only a rising noise floor is pulled down.
static void SFDProcessNoiseGate(SFDState *state, float **data, UInt32 frames,
                                UInt32 channels, int planar,
                                const SFDParams *params, float sr) {
    float threshold = params->gateThreshold > 1e-6f ? params->gateThreshold
                                                    : 0.00031622776f;
    float attackMs = SFDClamp(params->gateAttackMs, 0.5f, 50.0f);
    float releaseMs = SFDClamp(params->gateReleaseMs, 20.0f, 1000.0f);
    float attack = expf(-1.0f / (attackMs * 0.001f * sr));
    float release = expf(-1.0f / (releaseMs * 0.001f * sr));
    float gate = state->gateGain;
    if (!(gate >= 0.0f && gate <= 1.0f)) gate = 1.0f;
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
                                   UInt32 channels, int planar,
                                   const SFDParams *params, float sr) {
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
    if (!params->minimalMode) {
        SFDProcessNoiseGate(state, data, frames, channels, planar, params, sr);
    }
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
    if (params->teslaEnabled) key |= 4u;
    if (params->reverbEnabled) key |= 8u;
    if (params->spatialEnabled) key |= 16u;
    if (params->tbEnabled) key |= 32u;
    if (params->tbLimiterHard) key |= 128u;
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

// Drops any reverb tail so digital silence cannot keep a loop alive.
static void SFDClearFeedbackBuffers(SFDState *state) {
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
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
        if (state->reverbPreBuffer[c] && state->reverbPreCapacity) {
            memset(state->reverbPreBuffer[c], 0,
                   state->reverbPreCapacity * sizeof(float));
        }
    }
    state->reverbPreIndex = 0;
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

// Tesla 10-band EQ at iOS system frequencies (32 Hz ... 16 kHz).
static void SFDProcessTeslaEQ(SFDState *state, float **data, UInt32 frames,
                              UInt32 channels, BOOL planar,
                              const SFDParams *params) {
    float sr = SFDSampleRateForState(state);
    // Rebuild at the real sample rate: a 48 kHz stream with 44.1 kHz
    // coefficients would put every band a semitone or two off.
    SFDBiquad coeffs[SF_TESLA_BAND_COUNT];
    for (int b = 0; b < SF_TESLA_BAND_COUNT; b++) {
        SFDComputeBiquad(sr, params->teslaEqType[b], params->teslaEqFreq[b],
                         params->teslaEqGain[b], params->teslaEqQ[b],
                         &coeffs[b]);
    }
    for (UInt32 c = 0; c < channels; c++) {
        SFDBiquadState *biquads = state->teslaEqState[c];
        if (planar) {
            for (UInt32 i = 0; i < frames; i++) {
                float value = data[c][i];
                for (int b = 0; b < SF_TESLA_BAND_COUNT; b++) {
                    value = SFDBiquadStepRaw(&biquads[b], &coeffs[b], value);
                }
                data[c][i] = value;
            }
        } else {
            for (UInt32 i = 0; i < frames; i++) {
                UInt32 index = i * channels + c;
                float value = data[0][index];
                for (int b = 0; b < SF_TESLA_BAND_COUNT; b++) {
                    value = SFDBiquadStepRaw(&biquads[b], &coeffs[b], value);
                }
                data[0][index] = value;
            }
        }
    }
}

// Tesla preset engine modules.  Everything here is preallocated: no malloc,
// no locks, no Objective-C on the audio thread.  The stage runs planar only
// (the host path always deinterleaves into scratch first).
static void SFDProcessTeslaModules(SFDState *state, float **data, UInt32 frames,
                                   UInt32 channels, int planar,
                                   const SFDParams *params, float sr,
                                   float inRms) {
    if (!planar || frames == 0) return;

    // 1. Virtual bass: low band + a squared harmonic, DC-blocked.
    if (params->tbVirtualBass > 0.001f) {
        float alpha = 1.0f - expf(-2.0f * (float)M_PI * 120.0f / sr);
        float amount = params->tbVirtualBass * 0.8f;
        for (UInt32 c = 0; c < channels; c++) {
            float low = state->tbVbLow[c];
            float x1 = state->tbVbDcX[c];
            float y1 = state->tbVbDcY[c];
            for (UInt32 i = 0; i < frames; i++) {
                float x = data[c][i];
                low += alpha * (x - low);
                float harm = low * fabsf(low) * 1.5f;
                float dc = harm - x1 + 0.995f * y1;
                x1 = harm;
                y1 = dc;
                data[c][i] = x + dc * amount;
            }
            state->tbVbLow[c] = low;
            state->tbVbDcX[c] = x1;
            state->tbVbDcY[c] = y1;
        }
    }

    // 2. HRTF / height layer: short 4-tap FIR + high-frequency cue and a small
    //    cross-ear shadow.  Simplified kernel, not a measured HRIR dataset.
    if (params->tbHRTF > 0.001f) {
        float amount = params->tbHRTF;
        float hpAlpha = 1.0f - expf(-2.0f * (float)M_PI * 6000.0f / sr);
        int pos = state->tbHrtfPos & 7;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                state->tbHrtfHist[c][pos] = data[c][i];
            }
            float out[SFD_MAX_CHANNELS] = {0};
            for (UInt32 c = 0; c < channels; c++) {
                int p1 = (pos + 7) & 7;
                int p2 = (pos + 6) & 7;
                int p3 = (pos + 5) & 7;
                float x = data[c][i];
                float lp = state->tbHrtfLp[c] + hpAlpha * (x - state->tbHrtfLp[c]);
                state->tbHrtfLp[c] = lp;
                float fir = 0.72f * state->tbHrtfHist[c][pos] +
                            0.20f * state->tbHrtfHist[c][p1] +
                            0.10f * state->tbHrtfHist[c][p2] -
                            0.05f * state->tbHrtfHist[c][p3];
                out[c] = x + amount * ((fir - x) + 0.25f * (x - lp));
            }
            if (channels >= 2) {
                int pd = (pos + 2) & 7; // about 6 samples of interaural delay
                out[0] -= amount * 0.08f * state->tbHrtfHist[1][pd];
                out[1] -= amount * 0.08f * state->tbHrtfHist[0][pd];
            }
            for (UInt32 c = 0; c < channels; c++) {
                data[c][i] = out[c];
            }
            pos = (pos + 1) & 7;
        }
        state->tbHrtfPos = pos;
    }

    // 3. Early reflections: four fixed taps scaled by the preset amount.
    if (params->tbEarly > 0.001f && state->tbErCapacity > 4) {
        UInt32 cap = state->tbErCapacity;
        UInt32 d1 = (UInt32)(0.0063f * sr);
        UInt32 d2 = (UInt32)(0.0117f * sr);
        UInt32 d3 = (UInt32)(0.0179f * sr);
        UInt32 d4 = (UInt32)(0.0241f * sr);
        d1 = d1 < 1 ? 1 : (d1 >= cap ? cap - 1 : d1);
        d2 = d2 < 1 ? 1 : (d2 >= cap ? cap - 1 : d2);
        d3 = d3 < 1 ? 1 : (d3 >= cap ? cap - 1 : d3);
        d4 = d4 < 1 ? 1 : (d4 >= cap ? cap - 1 : d4);
        float amount = params->tbEarly;
        UInt32 write = state->tbErIndex;
        if (write >= cap) write = 0;
        for (UInt32 i = 0; i < frames; i++) {
            UInt32 r1 = (write + cap - d1) % cap;
            UInt32 r2 = (write + cap - d2) % cap;
            UInt32 r3 = (write + cap - d3) % cap;
            UInt32 r4 = (write + cap - d4) % cap;
            for (UInt32 c = 0; c < channels; c++) {
                float x = data[c][i];
                float *buf = state->tbErBuffer[c];
                float e = 0.35f * buf[r1] + 0.25f * buf[r2] +
                          0.18f * buf[r3] + 0.12f * buf[r4];
                buf[write] = x;
                data[c][i] = x + e * amount;
            }
            write++;
            if (write >= cap) write = 0;
        }
        state->tbErIndex = write;
    }

    // 4. Compressor: threshold / ratio / attack / release / knee / makeup.
    BOOL compOn = params->tbCompRatio > 1.01f;
    if (compOn) {
        float ratio = params->tbCompRatio > 1.0f ? params->tbCompRatio : 1.0f;
        float threshold = params->tbCompThreshold > 1e-4f
            ? params->tbCompThreshold : 0.125f;
        float knee = SFDClamp(params->tbCompKneeDb, 0.0f, 24.0f);
        float attackMs = SFDClamp(params->tbCompAttackMs, 0.1f, 100.0f);
        float releaseMs = SFDClamp(params->tbCompReleaseMs, 5.0f, 2000.0f);
        float makeup = params->tbCompMakeup > 0.01f ? params->tbCompMakeup : 1.0f;
        float att = expf(-1.0f / (attackMs * 0.001f * sr));
        float rel = expf(-1.0f / (releaseMs * 0.001f * sr));
        float slope = 1.0f / ratio - 1.0f; // <= 0
        for (UInt32 c = 0; c < channels; c++) {
            float env = state->tbCompEnv[c];
            float compGain = state->tbCompGain[c];
            if (!(compGain > 0.0f && compGain <= 1.0f)) compGain = 1.0f;
            if (!(env >= 0.0f)) env = 0.0f;
            for (UInt32 i = 0; i < frames; i++) {
                float x = data[c][i];
                float mag = fabsf(x);
                env = mag > env ? mag : env * rel;
                float target = 1.0f;
                if (env > threshold) {
                    float overDb = 20.0f * log10f(env / threshold);
                    float grDb;
                    if (knee > 0.01f && overDb < knee * 0.5f) {
                        float t = overDb + knee * 0.5f;
                        grDb = (t * t / (2.0f * knee)) * slope;
                    } else {
                        grDb = overDb * slope;
                    }
                    target = powf(10.0f, grDb / 20.0f);
                }
                float coeff = target < compGain ? att : rel;
                compGain = coeff * compGain + (1.0f - coeff) * target;
                if (!(compGain > 0.0f && compGain <= 1.0f)) compGain = 1.0f;
                data[c][i] = x * compGain * makeup;
            }
            state->tbCompEnv[c] = env;
            state->tbCompGain[c] = compGain;
        }
    }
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

// --- P1 dynamic processing -------------------------------------------------

static void SFDComputeButterworth(float sr, float frequency, int highpass,
                                  SFDBiquad *coeff) {
    float f = SFDClamp(frequency, 20.0f, sr * 0.45f);
    float w0 = 2.0f * (float)M_PI * f / sr;
    float cosw = cosf(w0);
    float sinw = sinf(w0);
    float alpha = sinw / (2.0f * 0.70710678f);
    float a0 = 1.0f + alpha;
    if (!highpass) {
        coeff->b0 = (1.0f - cosw) * 0.5f / a0;
        coeff->b1 = (1.0f - cosw) / a0;
        coeff->b2 = coeff->b0;
    } else {
        coeff->b0 = (1.0f + cosw) * 0.5f / a0;
        coeff->b1 = -(1.0f + cosw) / a0;
        coeff->b2 = coeff->b0;
    }
    coeff->a1 = -2.0f * cosw / a0;
    coeff->a2 = (1.0f - alpha) / a0;
}

static inline float SFDBiquadStepBlock(float *s, const SFDBiquad *c, float x) {
    float y = c->b0 * x + c->b1 * s[0] + c->b2 * s[1] -
              c->a1 * s[2] - c->a2 * s[3];
    s[1] = s[0];
    s[0] = x;
    s[3] = s[2];
    s[2] = y;
    return y;
}

static inline float SFDBandGain(float magnitude, float threshold, float ratio,
                                float *env, float *gain,
                                float att, float rel) {
    *env = magnitude > *env ? magnitude : *env * rel;
    float target = 1.0f;
    if (*env > threshold && threshold > 1e-6f) {
        target = powf(*env / threshold, 1.0f / ratio - 1.0f);
    }
    float coeff = target < *gain ? att : rel;
    *gain = coeff * (*gain) + (1.0f - coeff) * target;
    if (!(*gain > 0.0f && *gain <= 1.0f)) {
        *gain = 1.0f;
    }
    return *gain;
}

// Three-band (low < 250 Hz, mid, high > 4 kHz) compressor.
static void SFDProcessMultiband(SFDState *state, float **data, UInt32 frames,
                                UInt32 channels, int planar,
                                const SFDParams *params, float sr) {
    if (!params->mbActive) {
        return;
    }
    SFDBiquad lp, hp;
    SFDComputeButterworth(sr, 250.0f, 0, &lp);
    SFDComputeButterworth(sr, 4000.0f, 1, &hp);
    float att = expf(-1.0f / (0.008f * sr));
    float rel = expf(-1.0f / (0.150f * sr));
    if (!(att > 0.0f && att < 1.0f)) att = 0.999f;
    if (!(rel > 0.0f && rel < 1.0f)) rel = 0.9998f;
    float thresholds[3] = {params->mbLowTh, params->mbMidTh, params->mbHighTh};
    float ratios[3] = {params->mbLowRatio, params->mbMidRatio,
                       params->mbHighRatio};
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            float x = planar ? data[c][i] : data[0][i * channels + c];
            float low = SFDBiquadStepBlock(state->mbLpState[c], &lp, x);
            float rest = x - low;
            float high = SFDBiquadStepBlock(state->mbHpState[c], &hp, rest);
            float mid = rest - high;
            float bands[3] = {low, mid, high};
            float out = 0.0f;
            for (int b = 0; b < 3; b++) {
                float g = SFDBandGain(fabsf(bands[b]), thresholds[b],
                                      ratios[b], &state->mbEnv[c][b],
                                      &state->mbGain[c][b], att, rel);
                out += bands[b] * g;
            }
            if (planar) {
                data[c][i] = out;
            } else {
                data[0][i * channels + c] = out;
            }
        }
    }
}

// Sibilance control: split off the 5.5 kHz+ band and duck it when it spikes.
static void SFDProcessDeEsser(SFDState *state, float **data, UInt32 frames,
                              UInt32 channels, int planar,
                              const SFDParams *params, float sr) {
    if (!params->deEsserActive) {
        return;
    }
    float amount = SFDClamp(params->deEsserAmount, 0.0f, 1.0f);
    float a = 1.0f - expf(-2.0f * (float)M_PI * 5500.0f / sr);
    float att = expf(-1.0f / (0.002f * sr));
    float rel = expf(-1.0f / (0.060f * sr));
    if (!(att > 0.0f && att < 1.0f)) att = 0.99f;
    if (!(rel > 0.0f && rel < 1.0f)) rel = 0.9997f;
    float env = state->deEsserEnv;
    float gain = state->deEsserGain;
    if (!(gain > 0.0f && gain <= 1.0f)) gain = 1.0f;
    const float threshold = 0.02f; // about -34 dBFS of sibilance
    float highBuf[SFD_MAX_CHANNELS];
    for (UInt32 i = 0; i < frames; i++) {
        float peak = 0.0f;
        for (UInt32 c = 0; c < channels; c++) {
            float x = planar ? data[c][i] : data[0][i * channels + c];
            float low = state->deEsserLp[c] + a * (x - state->deEsserLp[c]);
            state->deEsserLp[c] = low;
            highBuf[c] = x - low;
            float m = fabsf(highBuf[c]);
            if (m > peak) peak = m;
        }
        env = peak > env ? peak : env * rel;
        float target = 1.0f;
        if (env > threshold) target = threshold / env;
        float coeff = target < gain ? att : rel;
        gain = coeff * gain + (1.0f - coeff) * target;
        if (!(gain > 0.0f && gain <= 1.0f)) gain = 1.0f;
        float applied = 1.0f - amount * (1.0f - gain);
        for (UInt32 c = 0; c < channels; c++) {
            float out = state->deEsserLp[c] + highBuf[c] * applied;
            if (planar) {
                data[c][i] = out;
            } else {
                data[0][i * channels + c] = out;
            }
        }
    }
    state->deEsserEnv = env;
    state->deEsserGain = gain;
}

// Loudness target: slow RMS-based gain so short clips land near the chosen LUFS.
static void SFDProcessLoudness(SFDState *state, float **data, UInt32 frames,
                               UInt32 channels, int planar,
                               const SFDParams *params, float sr) {
    if (!params->loudnessActive) {
        return;
    }
    double sum = 0.0;
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            float x = planar ? data[c][i] : data[0][i * channels + c];
            sum += (double)x * x;
        }
    }
    double count = (double)frames * (double)channels;
    float rms = count > 0.0 ? (float)sqrt(sum / count) : 0.0f;
    if (rms < 1e-4f) {
        return; // never lift the noise floor
    }
    float lufs = -0.691f + 20.0f * log10f(rms);
    float gainDb = SFDClamp(params->loudnessTargetLufs - lufs, -12.0f, 12.0f);
    float desired = powf(10.0f, gainDb / 20.0f);
    float att = expf(-(float)frames / (0.25f * sr));
    float rel = expf(-(float)frames / (1.0f * sr));
    if (!(att > 0.0f && att < 1.0f)) att = 0.95f;
    if (!(rel > 0.0f && rel < 1.0f)) rel = 0.99f;
    float gain = state->loudGain;
    if (!(gain > 0.0f && gain <= 8.0f)) gain = 1.0f;
    float coeff = desired < gain ? att : rel;
    gain = coeff * gain + (1.0f - coeff) * desired;
    state->loudGain = gain;
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            if (planar) {
                data[c][i] *= gain;
            } else {
                data[0][i * channels + c] *= gain;
            }
        }
    }
}

// Phase invert, per-channel alignment delay and Mid/Side balance.
static void SFDProcessAlignment(SFDState *state, float **data, UInt32 frames,
                                UInt32 channels, int planar,
                                const SFDParams *params, float sr) {
    BOOL invert = params->phaseInvertL || params->phaseInvertR;
    BOOL delayed = params->delayLMs > 0.001f || params->delayRMs > 0.001f;
    BOOL ms = channels >= 2 && fabsf(params->msBalance) > 0.001f;
    if (!invert && !delayed && !ms) {
        return;
    }
    UInt32 cap = state->alignCapacity;
    UInt32 write = state->alignIndex;
    if (cap > 0 && write >= cap) write = 0;
    UInt32 dL = (UInt32)(SFDClamp(params->delayLMs, 0.0f, 5.0f) * 0.001f * sr);
    UInt32 dR = (UInt32)(SFDClamp(params->delayRMs, 0.0f, 5.0f) * 0.001f * sr);
    if (cap > 0) {
        if (dL >= cap) dL = cap - 1;
        if (dR >= cap) dR = cap - 1;
    }
    float balance = SFDClamp(params->msBalance, -1.0f, 1.0f);
    float midGain = balance < 0.0f ? 1.0f + balance : 1.0f;
    float sideGain = balance > 0.0f ? 1.0f + balance : 1.0f;
    float ch[SFD_MAX_CHANNELS];
    for (UInt32 i = 0; i < frames; i++) {
        for (UInt32 c = 0; c < channels; c++) {
            float x = planar ? data[c][i] : data[0][i * channels + c];
            if (c == 0 && params->phaseInvertL) x = -x;
            if (c == 1 && params->phaseInvertR) x = -x;
            if (delayed && cap > 0 && state->alignBuffer[c]) {
                state->alignBuffer[c][write] = x;
                UInt32 delay = (c == 0) ? dL : dR;
                UInt32 read = write + cap - delay;
                if (read >= cap) read -= cap;
                x = state->alignBuffer[c][read];
            }
            ch[c] = x;
        }
        if (channels >= 2 && (midGain != 1.0f || sideGain != 1.0f)) {
            float mid = (ch[0] + ch[1]) * 0.5f * midGain;
            float side = (ch[0] - ch[1]) * 0.5f * sideGain;
            ch[0] = mid + side;
            ch[1] = mid - side;
        }
        for (UInt32 c = 0; c < channels; c++) {
            if (planar) {
                data[c][i] = ch[c];
            } else {
                data[0][i * channels + c] = ch[c];
            }
        }
        if (delayed && cap > 0) {
            write++;
            if (write >= cap) write = 0;
        }
    }
    state->alignIndex = write;
}

// Denormals in reverb / filter tails make ARM CPUs fall off a cliff (no
// implicit flush), which shows up as occasional crackle. Flush-to-zero is
// inaudible (denormals are far below -100 dBFS) and removes that cost.
static inline void SFDEnableFlushToZero(void) {
#if defined(__aarch64__)
    uint64_t fpcr = 0;
    __asm__ __volatile__("mrs %0, fpcr" : "=r"(fpcr));
    if (!(fpcr & (1ull << 24))) {
        fpcr |= (1ull << 24);
        __asm__ __volatile__("msr fpcr, %0" : : "r"(fpcr));
    }
#endif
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

    BOOL minimal = params->minimalMode != 0;
    BOOL eqAllowed = params->minimalMode < 2;

    // Phase / alignment / M-S balancing runs before the tone stage.
    if (eqAllowed) {
        SFDProcessAlignment(state, data, frames, channels, planar, params, sr);
    }

    // Tesla headroom trim (automatic or user-set).
    if (params->preGainActive && eqAllowed) {
        float gain = params->preGain;
        for (UInt32 c = 0; c < channels; c++) {
            for (UInt32 i = 0; i < frames; i++) {
                if (planar) data[c][i] *= gain;
                else data[0][i * channels + c] *= gain;
            }
        }
    }

    BOOL teslaOn = params->teslaEnabled && params->teslaBandsActive && eqAllowed;
    if (teslaOn) {
        SFDProcessTeslaEQ(state, data, frames, channels, planar, params);
    }
    if (params->tbEnabled && !minimal) {
        SFDProcessTeslaModules(state, data, frames, channels, planar,
                               params, sr, preRms);
    }
    if (!minimal) {
        SFDProcessMultiband(state, data, frames, channels, planar, params, sr);
        SFDProcessDeEsser(state, data, frames, channels, planar, params, sr);
    }
    BOOL spatialOn = planar && params->spatialEnabled && channels >= 2 && !minimal;
    if (spatialOn) {
        SFDProcessSpatial(state, data, frames, channels, params, sr);
    }

    BOOL reverbActive = params->reverbEnabled && params->reverbWet > 0.0f &&
                        !minimal;
    float running = preRms;
    if (reverbActive) {
        float wet = SFDWetLimit(params->reverbWet, state->reverbWetScale);
        if (wet > 0.0f) {
            SFDProcessReverb(state, data, frames, channels, planar, params,
                             wet, sr);
            float stageRms = SFDMeasureRms(data, frames, channels, planar);
            SFDGuardEffect(state, 1, running, stageRms, frames, sr,
                           &state->reverbWetScale, &state->reverbInRms,
                           &state->reverbOutRms, &state->reverbExcess,
                           &state->reverbGuardFired);
            running = stageRms;
        }
    }

    if (!minimal) {
        SFDProcessLoudness(state, data, frames, channels, planar, params, sr);
    }

    SFDProcessBalanceLimit(state, data, frames, channels, planar, params, sr);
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

static const char *SFDFmtName(int kind) __attribute__((unused));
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

// Sample size of each detected format, used to validate buffer lengths.
static UInt32 SFDBytesPerSample(int kind) {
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
        default:
            return 4;
    }
}

// In-place attenuation of a raw (host) buffer by a fixed factor.  Used for the
// dry passthrough of a non-owner stream: a new stream's first audible blocks
// would otherwise slam in at full amplitude next to the owner's output — the
// 图文 switch "呲".  This only writes to THIS callback's own buffer (the owner
// processes other buffers), so it cannot corrupt the owner's DSP state and
// needs no locks.  Unsupported kinds are left dry rather than risk corruption.
static void SFDRawScale(const SFDRawLayout *raw, const SFDFmtInfo *info,
                        float factor, float lastSample[SFD_MAX_CHANNELS]) {
    if (!raw || !info || !(factor > 0.0f) || factor >= 0.999f) return;
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        lastSample[c] = 0.0f;
    }
    UInt32 ch = raw->channels ? raw->channels : 1;
    switch (info->kind) {
        case SFDFmtF32Interleaved:
        case SFDFmtF32Planar: {
            for (UInt32 b = 0; b < raw->buffers; b++) {
                float *p = (float *)(void *)raw->base[b];
                UInt32 n = raw->bytes[b] / 4;
                if (!n) continue;
                if (raw->planar && b < SFD_MAX_CHANNELS) {
                    lastSample[b] = p[n - 1];
                } else if (b == 0 && ch <= SFD_MAX_CHANNELS && n >= ch) {
                    for (UInt32 c = 0; c < ch; c++) {
                        lastSample[c] = p[n - ch + c];
                    }
                }
                for (UInt32 i = 0; i < n; i++) {
                    p[i] *= factor;
                }
            }
            return;
        }
        case SFDFmtI32Interleaved:
        case SFDFmtI32Planar: {
            for (UInt32 b = 0; b < raw->buffers; b++) {
                int32_t *p = (int32_t *)(void *)raw->base[b];
                UInt32 n = raw->bytes[b] / 4;
                if (!n) continue;
                if (raw->planar && b < SFD_MAX_CHANNELS) {
                    lastSample[b] = (float)p[n - 1] / 2147483648.0f;
                } else if (b == 0 && ch <= SFD_MAX_CHANNELS && n >= ch) {
                    for (UInt32 c = 0; c < ch; c++) {
                        lastSample[c] = (float)p[n - ch + c] / 2147483648.0f;
                    }
                }
                for (UInt32 i = 0; i < n; i++) {
                    double v = (double)p[i] * factor;
                    if (v > 2147483647.0) v = 2147483647.0;
                    if (v < -2147483648.0) v = -2147483648.0;
                    p[i] = (int32_t)v;
                }
            }
            return;
        }
        case SFDFmtI16Interleaved:
        case SFDFmtI16Planar: {
            for (UInt32 b = 0; b < raw->buffers; b++) {
                int16_t *p = (int16_t *)(void *)raw->base[b];
                UInt32 n = raw->bytes[b] / 2;
                if (!n) continue;
                if (raw->planar && b < SFD_MAX_CHANNELS) {
                    lastSample[b] = (float)p[n - 1] / 32768.0f;
                } else if (b == 0 && ch <= SFD_MAX_CHANNELS && n >= ch) {
                    for (UInt32 c = 0; c < ch; c++) {
                        lastSample[c] = (float)p[n - ch + c] / 32768.0f;
                    }
                }
                for (UInt32 i = 0; i < n; i++) {
                    double v = (double)p[i] * factor;
                    if (v > 32767.0) v = 32767.0;
                    if (v < -32768.0) v = -32768.0;
                    p[i] = (int16_t)v;
                }
            }
            return;
        }
        default:
            return; // i24 / f64: pass through untouched
    }
}

static BOOL SFDRawLayoutOf(AudioBufferList *ioData, SFDRawLayout *out) {    if (!ioData || !out || ioData->mNumberBuffers == 0 ||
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

// Stream start: write the processed signal with a 0 -> 1 gain ramp instead of
// blending from the dry input. The dry signal is the loud, unprocessed one, so
// starting from it is exactly what produced the loud burst on video switches.
static void SFDScratchStoreFadeIn(const SFDRawLayout *raw, const SFDFmtInfo *info,
                                  float *scratch[SFD_MAX_CHANNELS],
                                  float gainStart, float gainStep) {
    UInt32 frames = info->frames;
    UInt32 channels = info->channels;
    int kind = info->kind;
    if (info->planar) {
        for (UInt32 c = 0; c < channels; c++) {
            uint8_t *dst = (uint8_t *)raw->base[c];
            float *src = scratch[c];
            float gain = gainStart;
            for (UInt32 i = 0; i < frames; i++) {
                float a = gain > 1.0f ? 1.0f : (gain < 0.0f ? 0.0f : gain);
                SFDStoreConverted(dst, i, kind, src[i] * a);
                gain += gainStep;
            }
        }
        return;
    }
    uint8_t *dst = (uint8_t *)raw->base[0];
    float gain = gainStart;
    for (UInt32 i = 0; i < frames; i++) {
        float a = gain > 1.0f ? 1.0f : (gain < 0.0f ? 0.0f : gain);
        for (UInt32 c = 0; c < channels; c++) {
            SFDStoreConverted(dst, i * channels + c, kind, scratch[c][i] * a);
        }
        gain += gainStep;
    }
}

// De-click helper: writes the processed signal scaled by a 1 -> 0 ramp, so a
// state reset can happen right after this block without a step in the output.
static void SFDScratchStoreFadeOut(const SFDRawLayout *raw, const SFDFmtInfo *info,
                                   float *scratch[SFD_MAX_CHANNELS],
                                   float gainStart, float gainStep) {
    UInt32 frames = info->frames;
    UInt32 channels = info->channels;
    int kind = info->kind;
    if (info->planar) {
        for (UInt32 c = 0; c < channels; c++) {
            uint8_t *dst = (uint8_t *)raw->base[c];
            float *src = scratch[c];
            float gain = gainStart;
            for (UInt32 i = 0; i < frames; i++) {
                float a = gain > 1.0f ? 1.0f : (gain < 0.0f ? 0.0f : gain);
                SFDStoreConverted(dst, i, kind, src[i] * a);
                gain -= gainStep;
            }
        }
        return;
    }
    uint8_t *dst = (uint8_t *)raw->base[0];
    float gain = gainStart;
    for (UInt32 i = 0; i < frames; i++) {
        float a = gain > 1.0f ? 1.0f : (gain < 0.0f ? 0.0f : gain);
        for (UInt32 c = 0; c < channels; c++) {
            SFDStoreConverted(dst, i * channels + c, kind, scratch[c][i] * a);
        }
        gain -= gainStep;
    }
}

// Block-boundary smoother. The first samples of a block are blended from the
// last sample of the previous block, so a switch that hands over mid-waveform
// (dry -> processed, new owner, new format) cannot leave a step. For normal
// continuous audio the correction is a fraction of a sample, i.e. inaudible.
// Block-boundary hand-off blend. When a stream switch happens (video ->
// 图文 / 动图, or a new owner takes over) the first samples of the new block
// are unrelated to the last emitted sample; without this blend the waveform
// step is heard as the "呲" at the switch moment. Linear ramp from lastOut
// over ~3 ms: keeps the waveform continuous, no level dip, no swell.
static void
SFDBlendBlockBoundary(SFDState *state, float **data, UInt32 frames,
                                  UInt32 channels, float sr) {
    if (frames < 8) {
        return;
    }
    // v5.67: spread the hand-off step over a gentler ~10 ms slope.  The
    // video -> 图文 switch arrives full-scale and unrelated to the old
    // stream's tail (runtime log shows a step up to 0.47); a 3 ms ramp is
    // itself heard as the "呲".  A longer, shallower slope removes the
    // transient without touching ownership, fade or gain — it cannot
    // produce a level pop even if the arbitration flips.
    UInt32 guard = (UInt32)(0.010f * sr); // ~10 ms
    if (guard < 16) guard = 16;
    if (guard > frames * 3 / 4) guard = frames * 3 / 4;
    float step = 1.0f / (float)guard;
    for (UInt32 c = 0; c < channels; c++) {
        float prev = state->lastOut[c];
        float first = data[c][0];
        if (!isfinite(prev) || !isfinite(first)) {
            continue;
        }
        if (fabsf(first - prev) < 0.06f) {
            continue; // continuous waveform: nothing to smooth
        }
        float t = 0.0f;
        for (UInt32 i = 0; i < guard; i++) {
            data[c][i] = prev + (data[c][i] - prev) * t;
            t += step;
        }
    }
}

// Block-internal step repair. A short post (single image with sound) is often
// cut and the next clip started *inside* one buffer, so the jump never lands on
// a block boundary and the boundary blend cannot see it. That jump is the "呲".
// A real step keeps its new level, while loud high-frequency audio swings back
// around zero, so both a huge one-sample jump and a DC-level shift are required.
static void __attribute__((unused))
SFDRepairSteps(float *data[SFD_MAX_CHANNELS], UInt32 frames,
                           UInt32 channels, float sr) {
    if (frames < 64) {
        return;
    }
    UInt32 half = (UInt32)(0.0012f * sr); // ~1.2 ms each side
    if (half < 24) half = 24;
    if (half > frames / 4) half = frames / 4;
    int repaired = 0;
    float maxDelta = 0.0f;
    UInt32 maxIndex = 0;
    for (UInt32 c = 0; c < channels && repaired < 4; c++) {
        float *x = data[c];
        for (UInt32 i = 16; i < frames; i++) {
            float delta = fabsf(x[i] - x[i - 1]);
            if (delta > maxDelta) {
                maxDelta = delta;
                maxIndex = i;
            }
        }
    }
    for (UInt32 c = 0; c < channels && repaired < 4; c++) {
        float *x = data[c];
        // Lone spike: one abnormally loud sample with quiet neighbours. This is
        // what a one-sample garbage write at a clip boundary looks like, and it
        // is heard as a short high-frequency "呲".
        for (UInt32 i = 1; i + 1 < frames; i++) {
            float value = x[i];
            float magnitude = fabsf(value);
            if (magnitude < 0.6f) {
                continue;
            }
            float neighbours = MAX(fabsf(x[i - 1]), fabsf(x[i + 1]));
            if (neighbours > magnitude * 0.15f) {
                continue; // part of the waveform, not an isolated spike
            }
            x[i] = 0.5f * (x[i - 1] + x[i + 1]);
            repaired++;
        }
        for (UInt32 i = 12; i + 12 < frames; i++) {
            float step = x[i] - x[i - 1];
            if (fabsf(step) < 0.6f) {
                continue;
            }
            float before = 0.0f;
            float after = 0.0f;
            for (UInt32 k = 1; k <= 8; k++) {
                before += x[i - k];
                after += x[i - 1 + k];
            }
            before *= 0.125f;
            after *= 0.125f;
            if (fabsf(after - before) < 0.2f) {
                continue; // oscillation, not a step
            }
            UInt32 span = half * 2;
            if (i + span > frames) {
                span = frames - i;
            }
            if (span < 8) {
                continue;
            }
            float increment = 1.0f / (float)span;
            float t = 0.0f;
            for (UInt32 k = 0; k < span; k++) {
                x[i + k] = before + (x[i + k] - before) * t;
                t += increment;
            }
            repaired++;
            i += span;
        }
    }
    // Diagnostics: one throttled line whenever something discontinuous showed
    // up, so the exact magnitude/position can be read from the log.
    if (repaired > 0 || maxDelta > 0.30f) {
        static uint64_t lastNs;
        uint64_t now = SFDNowNs();
        if (now - lastNs > 300000000ull) {
            lastNs = now;
            float peak = 0.0f;
            for (UInt32 c = 0; c < channels; c++) {
                for (UInt32 i = 0; i < frames; i += 8) {
                    float magnitude = fabsf(data[c][i]);
                    if (magnitude > peak) peak = magnitude;
                }
            }
            SFLog(@"dsp click fixed=%d max=%.2f at=%u/%u peak=%.2f vals=%.2f,%.2f,%.2f,%.2f,%.2f",
                  repaired, maxDelta, (unsigned)maxIndex, (unsigned)frames,
                  peak,
                  maxIndex >= 2 ? data[0][maxIndex - 2] : 0.0f,
                  maxIndex >= 1 ? data[0][maxIndex - 1] : 0.0f,
                  data[0][maxIndex],
                  maxIndex + 1 < frames ? data[0][maxIndex + 1] : 0.0f,
                  maxIndex + 2 < frames ? data[0][maxIndex + 2] : 0.0f);
        }
    }
}

// Short posts (image / animated image) usually end with digital silence: the
// host stops the clip mid-waveform and pads the rest of the block with zeros.
// That hard cut is the "呲". Music never contains exact digital zeros, so the
// edge can be found reliably and faded instead of being cut.
static void __attribute__((unused))
SFDRepairDigitalEdges(float *data[SFD_MAX_CHANNELS], UInt32 frames,
                                  UInt32 channels, float sr) {
    if (frames < 32) {
        return;
    }
    UInt32 span = (UInt32)(0.003f * sr); // 3 ms
    if (span < 32) span = 32;
    const float zeroLevel = 1e-4f;
    for (UInt32 c = 0; c < channels; c++) {
        float *x = data[c];
        // Trailing digital silence after real audio.
        UInt32 trailing = 0;
        while (trailing < frames && fabsf(x[frames - 1 - trailing]) < zeroLevel) {
            trailing++;
        }
        if (trailing > 0 && trailing < frames) {
            UInt32 cut = frames - trailing;
            UInt32 fade = MIN(span, cut);
            if (fade >= 8) {
                float step = 1.0f / (float)fade;
                float gain = 1.0f;
                for (UInt32 k = 0; k < fade; k++) {
                    x[cut - fade + k] *= gain;
                    gain -= step;
                }
            }
        }
        // Leading digital silence before real audio.
        UInt32 leading = 0;
        while (leading < frames && fabsf(x[leading]) < zeroLevel) {
            leading++;
        }
        if (leading > 0 && leading < frames) {
            UInt32 fade = MIN(span, frames - leading);
            if (fade >= 8) {
                float step = 1.0f / (float)fade;
                float gain = 0.0f;
                for (UInt32 k = 0; k < fade; k++) {
                    x[leading + k] *= gain;
                    gain += step;
                }
            }
        }
    }
}

// Diagnostic capture: appends the first channel as float32 to a file so the
// exact waveform can be inspected offline. Not realtime-safe by design - it is
// only used while the user is reproducing a problem.
static void SFDCaptureWrite(int slot, int tag, float *data[SFD_MAX_CHANNELS],
                            UInt32 frames, UInt32 channels) {
    static size_t written[4];
    static BOOL opened[4];
    static int capTag = -1;
    if (tag <= 0 || slot < 0 || slot > 3) {
        return;
    }
    if (tag != capTag) {
        // A new diagnostic mode: start a fresh set of files.
        capTag = tag;
        written[0] = written[1] = written[2] = written[3] = 0;
        opened[0] = opened[1] = opened[2] = opened[3] = NO;
    }
    const size_t limit = 48000 * 8 * sizeof(float); // 8 s max
    if (written[slot] >= limit || channels == 0 || !data[0]) {
        return;
    }
    // A sandboxed app cannot use the real /tmp: the path is redirected into the
    // app container, so write where the user can actually find the file.
    NSString *name = [NSString stringWithFormat:@"sfk_%@_m%d.raw",
                      slot == 0 ? @"in"
                                : (slot == 1 ? @"out"
                                             : (slot == 2 ? @"final" : @"skip")),
                      tag];
    NSString *tmpPath =
        [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    const char *path = tmpPath.fileSystemRepresentation;
    FILE *file = fopen(path, opened[slot] ? "ab" : "wb");
    if (!file) {
        static BOOL loggedFailure;
        if (!loggedFailure) {
            loggedFailure = YES;
            SFLog(@"capture FAILED path=%@ errno=%d", tmpPath, errno);
        }
        return;
    }
    if (!opened[slot]) {
        opened[slot] = YES;
        SFLog(@"capture -> %@", tmpPath);
    }
    UInt32 count = frames;
    if (written[slot] + (size_t)count * sizeof(float) > limit) {
        count = (UInt32)((limit - written[slot]) / sizeof(float));
    }
    fwrite(data[0], sizeof(float), count, file);
    fclose(file);
    written[slot] += (size_t)count * sizeof(float);
    if (written[slot] >= limit) {
        SFLog(@"capture done %@", tmpPath);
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
    if (!snapshot || !snapshot->enabled) return NO;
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
        // Reset after a fade-out instead of mid-block: clearing the filter and
        // reverb memory while audio flows is heard as a pop.
        state->softResetPending = 1;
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
    if (params->capture) {
        SFDCaptureWrite(0, params->captureTag, scratch, frames, channels);
    }
    float inRms = SFDMeasureRms(scratch, frames, channels, 1);
    float inPeak = SFDMeasurePeak(scratch, frames, channels, 1);
    __atomic_store((float *)&gSFDInPeak, &inPeak, __ATOMIC_RELAXED);
    float outRms = 0.0f;
    SFDDispatchDSP(state, scratch, frames, channels, 1, params, inRms, &outRms);
    SFDUpdateAutoGain(state, inRms, outRms, frames);
    SFMeterPublish(inRms, outRms);
    state->prevOutRms = outRms;
    float peak = 0.0f;
    BOOL repaired = SFDCleanOutput(scratch, frames, channels, 1, &peak);
    __atomic_store((float *)&gSFDOutPeak, &peak, __ATOMIC_RELAXED);
    __atomic_add_fetch((uint64_t *)&gSFDProcessedBlocks, 1, __ATOMIC_RELAXED);

    float sr = SFDSampleRateForState(state);
    BOOL softReset = state->softResetPending != 0;
    if (params->capture) {
        SFDCaptureWrite(1, params->captureTag, scratch, frames, channels);
    }
    // NOTE: the heuristic "repair" passes (SFDRepairDigitalEdges /
    // SFDRepairSteps) used to rewrite transients and silence edges here.  They
    // run *after* the diagnostic capture, so they were invisible to the raw
    // data analysis, and they alter the waveform based on guesses.  The raw DSP
    // output was already clean, so they are disabled: any harshness they add is
    // a regression, not a repair.
    (void)sr;
    // Loud onset straight out of silence: start the fade-in at zero so the
    // first transient cannot slam the ears (common on image/text posts).
    BOOL inputSilent = inRms < 3e-5f;
    if (!inputSilent && state->prevInRms < 1e-4f &&
        state->quietFrames > 0.05f * sr && inRms > 1e-3f) {
        // Blend from the last emitted sample instead of fading from zero: the
        // waveform stays continuous, so there is no burst *and* no audible
        // swell at the start of an image/text post.
        state->handoffBlend = 1;
    }
    if (inputSilent && state->prevInRms > 1e-3f) {
        // Audio stops mid-waveform when a post ends: without a ramp the step
        // down to zero is the tiny "哒" heard at the end.
        state->handoffBlend = 1;
    }
    state->quietFrames = inputSilent
        ? state->quietFrames + (float)frames : 0.0f;
    state->prevInRms = inRms;
    // ROLLBACK (v5.65): the hand-off level ramp (v5.63) is removed.  With the
    // arbitration re-armed on every steal it dropped the gain of an already
    // audible waveform by up to 75% in one sample — itself a click — and
    // frequent steals turned it into continuous pops.  The v5.60 baseline
    // never had this.
    // Consume a pending hand-off blend BEFORE the fade / write-back stage:
    // connect the first samples of this block to the last emitted sample so a
    // stream switch (video -> 图文 / 动图, new owner) has no waveform step.
    if (state->handoffBlend) {
        state->handoffBlend = 0;
        float blendStep = 0.0f;
        for (UInt32 c = 0; c < channels; c++) {
            float prev = state->lastOut[c];
            if (isfinite(prev) && isfinite(scratch[c][0])) {
                float d = fabsf(scratch[c][0] - prev);
                if (d > blendStep) blendStep = d;
            }
        }
        SFDBlendBlockBoundary(state, scratch, frames, channels, sr);
        static uint64_t lastBlendLogNs;
        uint64_t blendNow = SFDNowNs();
        if (blendStep > 0.06f && blendNow - lastBlendLogNs > 1000000000ull) {
            lastBlendLogNs = blendNow;
            SFLog(@"dsp handoff blend step=%.2f frames=%u ch=%u",
                  blendStep, (unsigned)frames, (unsigned)channels);
        }
    }
    if (softReset && state->streamFade >= 1.0f) {
        state->softResetPending = 0;
        // Ramp down across this block, then clear the DSP memory. The next
        // block fades back in from silence, so no step ever reaches the ears.
        float step = 1.0f / (0.008f * sr); // 8 ms fade-out
        if (!(step > 0.0f)) step = 1.0f;
        SFDScratchStoreFadeOut(raw, info, scratch, 1.0f, step);
        SFDResetRuntimeState(state); // switchFade / streamFade restart at 0
    } else if (softReset) {
        // Already near silence (stream fade-in in progress): reset and restart
        // the fade-in from the current point.
        state->softResetPending = 0;
        SFDResetRuntimeState(state);
        float step = 1.0f / (0.040f * sr);
        if (!(step > 0.0f)) step = 1.0f;
        SFDScratchStoreFadeIn(raw, info, scratch, 0.0f, step);
        float next = step * (float)frames;
        state->streamFade = next > 1.0f ? 1.0f : next;
        state->switchFade = 1.0f;
    } else if (state->streamFade < 1.0f) {
        // 40 ms fade-in from silence on a fresh stream (new video / live room).
        float step = 1.0f / (0.040f * sr); // per-sample increment
        if (!(step > 0.0f)) step = 1.0f;
        SFDScratchStoreFadeIn(raw, info, scratch, state->streamFade, step);
        float next = state->streamFade + step * (float)frames;
        state->streamFade = next > 1.0f ? 1.0f : next;
        // The stream fade already covers the transition; a dry->wet crossfade
        // afterwards would briefly replay the loud unprocessed signal.
        state->switchFade = 1.0f;
    } else {
        float fadeStart = state->switchFade;
        float fadeStep = 0.0f;
        if (fadeStart < 1.0f) {
            // Per-sample increment: the previous frames/(time*sr) value finished
            // the "fade" within a couple of samples, so the first block stayed
            // dry (loud) and then dropped to the processed level.
            fadeStep = 1.0f / (0.005f * sr); // 5 ms dry->wet on parameter changes
            if (!(fadeStep > 0.0f)) fadeStep = 1.0f;
        }
        SFDScratchStore(raw, info, scratch, fadeStart, fadeStep);
        if (fadeStart < 1.0f) {
            float next = fadeStart + fadeStep * (float)frames;
            state->switchFade = next > 1.0f ? 1.0f : next;
        }
    }

    if (params->capture) {
        // Dump the buffer as it was actually written back to the host, i.e.
        // after the fade / reset / store stage.  This is the audio that is
        // really played, so an artifact introduced after the DSP (or by the
        // write-back itself) shows up here instead of being invisible.
        SFDScratchLoad(raw, info, scratch);
        SFDCaptureWrite(2, params->captureTag, scratch, frames, channels);
    }

    // Remember the exact sample that left the chain for the next block blend.
    for (UInt32 c = 0; c < channels; c++) {
        const uint8_t *base = (const uint8_t *)raw->base[info->planar ? c : 0];
        UInt32 index = info->planar ? (frames - 1)
                                    : (frames - 1) * channels + c;
        float last = SFDLoadConverted(base, index, info->kind);
        state->lastOut[c] = isfinite(last) ? last : 0.0f;
    }

    *outTicks = mach_absolute_time() - started;
    *outPeak = peak;
    return repaired ? SFDProcessRepaired : SFDProcessOK;
}

static void SFDProcessBufferInternal(AudioBufferList *ioData, UInt32 framesIn,
                                     int pathId, const void *owner,
                                     uint64_t renderKey, SFDParams *snapshot) {
    SFDState *state = gSFDState;
    if (!state || !ioData || framesIn > SFD_MAX_FRAMES) {
        return;
    }
    SFDEnableFlushToZero();
    uint64_t cbNow = SFDNowNs();
    __atomic_store((uint64_t *)&gSFDLastCallbackNs, &cbNow, __ATOMIC_RELEASE);
    __atomic_add_fetch((uint64_t *)&gSFDTotalBlocks, 1, __ATOMIC_RELAXED);
    __atomic_store_n(&gSFDSnapshotValid, snapshot != NULL ? 1 : 0, __ATOMIC_RELAXED);

    int heal = __atomic_exchange_n(&gSFDSelfHealLevel, 0, __ATOMIC_ACQ_REL);
    if (heal >= 2) {
        // Runs on the audio thread: only plain memory writes to our own state.
        __atomic_store_n(&gSFDActiveOwner, NULL, __ATOMIC_RELEASE);
        memset(gSFDOwners, 0, sizeof(gSFDOwners));
        state->lastOwner = NULL;
        state->lastRenderKey = 0;
        state->lastBufferPtr = NULL;
        state->lastBufferNs = 0;
        __atomic_store_n(&state->path, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&gSFDPendingReset, 1, __ATOMIC_RELEASE);
        if (heal >= 3) {
            state->softResetPending = 1;
        }
    }
    if (!snapshot) {
        return;
    }
    if (!snapshot->enabled) {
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
    // Decode the buffer format first: owner selection needs to know whether
    // this callback is really carrying audio (a preloaded unit can keep ticking
    // with silence while the new video is the audible one).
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
    // Never write a buffer that is shorter than the frame count we were told:
    // an overlong frame count used to write past the end, corrupting whatever
    // followed and producing intermittent crackle.
    UInt32 bps = SFDBytesPerSample(info.kind);
    UInt32 need = info.frames * bps;
    if (!info.planar) {
        need *= info.channels;
    }
    for (UInt32 c = 0; c < (info.planar ? info.channels : 1); c++) {
        if (raw.bytes[c] < need) {
            __atomic_store_n(&state->formatBad, 1, __ATOMIC_RELEASE);
            static int logged;
            if (!logged) {
                logged = 1;
                SFLog(@"dsp short buffer bytes=%u need=%u fmt=%d ch=%u",
                      (unsigned)raw.bytes[c], (unsigned)need, info.kind,
                      (unsigned)info.channels);
            }
            return; // pass through untouched
        }
    }
    float *probe[SFD_MAX_CHANNELS] = {0};
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        probe[c] = state->convertScratch[c];
    }
    SFDScratchLoad(&raw, &info, probe);
    float signalPeak = SFDMeasurePeak(probe, info.frames, info.channels, 1);

    // Only the callback owner that is actually playing drives the shared DSP.
    if (!SFDOwnerShouldProcess(owner, signalPeak)) {
        // Track how many of these skipped blocks still carry audible audio:
        // those are passed through dry and are the suspected source of the
        // video -> 图文 "harsh" edge.  Also dump them so the dry content can
        // be inspected directly.
        if (signalPeak > 0.02f) {
            __atomic_add_fetch(&gSFDSkippedAudible, 1, __ATOMIC_RELAXED);
            // v5.67: no dry passthrough attenuation.  The v5.66 fade never
            // fired on the 图文 switch that matters (log: dry=0) and only
            // modulated clean video switches — pure downside, removed.
            if (snapshot->capture) {
                SFDCaptureWrite(3, snapshot->captureTag, probe, info.frames,
                                info.channels);
            }
        }
        return;
    }
    if (__atomic_exchange_n(&gSFDPendingReset, 0, __ATOMIC_ACQ_REL)) {
        BOOL continuous = signalPeak > 0.02f && state->streamFade >= 1.0f;
        state->softResetPending = continuous ? 0 : 1;
        // v5.68 — THE REAL FIX.  The two playback units (VEAudioUnit fmt=1
        // and the 图文 AudioQueue fmt=5) MIX inside the system mixer; they
        // are NOT two segments of one channel.  The old boundary blend
        // matched the entering stream's first samples to state->lastOut —
        // the OLD stream's tail sample, a random waveform point.  In the
        // mixer model that fabricates a DC-offset slope on the new stream's
        // opening (lastOut can be 0.4 while the BGM truly starts near zero),
        // and the runtime log proves it: step=0.47 (v5.66), 0.55 (v5.67) —
        // the blend IS the "呲".  The entering stream must simply fade in
        // from silence: the old unit's dry tail decays on its own while the
        // new stream ramps up, so the MIX rises smoothly with no fabricated
        // offset and no level pop (a pure multiplicative ramp can never
        // click).  Same-stream onset/stop blends (SFDProcessBuffer 2932/2937)
        // are kept — those ARE genuine one-channel continuations.
        state->handoffBlend = 0;
        if (continuous) {
            state->streamFade = 0.0f; // ~40 ms fade-in via the existing branch
        }
        SFLog(@"dsp switch fmt=%d ch=%u peak=%.3f cont=%d",
              (int)info.kind, (unsigned)info.channels, signalPeak,
              continuous ? 1 : 0);
        // A new owner may use a different path id; without clearing the old
        // one the CAS below would reject that path forever.
        __atomic_store_n(&state->path, 0, __ATOMIC_RELEASE);
        state->switchFade = 1.0f;
    }
    int expected = 0;
    if (!__atomic_compare_exchange_n(&state->path, &expected, pathId, false,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        if (expected != pathId) {
            __atomic_add_fetch(&state->pathSkips, 1, __ATOMIC_RELAXED);
            return; // the other Douyin path already owns the audio
        }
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
        state->softResetPending = 1;
        state->handoffBlend = 1;
    }
    if (!SFDStateHealthy(state)) {
        state->softResetPending = 1;
    }

    uint64_t ticks = 0;
    float peak = 0.0f;
    SFDProcessResult result = SFDProcessDetected(state, &raw, &info, snapshot,
                                                 &ticks, &peak);
    if (result == SFDProcessAborted) {
        state->softResetPending = 1;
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
        // One slow block (layout/CPU spike while scrolling) must not disable
        // the effect forever; require three consecutive stalls instead.
        uint64_t nowNs = SFDNowNs();
        uint64_t first = __atomic_load_n(&state->stallFirstNs, __ATOMIC_RELAXED);
        if (first == 0 || nowNs - first > 10000000000ull) {
            __atomic_store_n(&state->stallFirstNs, nowNs, __ATOMIC_RELAXED);
            __atomic_store_n(&state->stallStrikes, 1, __ATOMIC_RELAXED);
        } else {
            int strikes = __atomic_add_fetch(&state->stallStrikes, 1,
                                             __ATOMIC_RELAXED);
            if (strikes >= 3) {
                __atomic_store_n(&state->permanent, 1, __ATOMIC_RELEASE);
                __atomic_store_n(&state->realtimeOn, 0, __ATOMIC_RELEASE);
                __atomic_store_n(&state->reason, 2, __ATOMIC_RELEASE);
            }
        }
        return;
    }
    __atomic_store_n(&state->stallStrikes, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&state->stallFirstNs, 0, __ATOMIC_RELAXED);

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
        state->softResetPending = 1;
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
    if (__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE)) {
        return NO;
    }
    // A callback in the last 300 ms is proof the unit path is carrying audio
    // even before `realtimeOn` flips. Without this the AudioQueue / AVPlayer
    // fallbacks processed the same buffers a second time (EQ, reverb and the
    // limiter applied twice), which is heard as a harsh, buzzy edge.
    uint64_t last = __atomic_load_n(&gSFDLastCallbackNs, __ATOMIC_ACQUIRE);
    if (last != 0 && SFDNowNs() - last < 300000000ull) {
        return YES;
    }
    return __atomic_load_n(&state->path, __ATOMIC_ACQUIRE) != 0 &&
           __atomic_load_n(&state->realtimeOn, __ATOMIC_ACQUIRE) != 0;
}

void SFDDSPProcessExternal(AudioBufferList *ioData, UInt32 frames, int pathId,
                           void *owner, uint64_t renderKey) {
    if (!SFDCurrentSnapshot()) {
        // First callback reached the DSP before the main-thread publish:
        // ask the settings pump to push the saved parameters.
        SFDRequestSettingsApply();
    }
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
    // 12 ms at 192 kHz covers the Haas range for every supported rate.
    state->spatialCapacity = 2400;
    // 24.1 ms at 192 kHz covers every early-reflection tap.
    state->tbErCapacity = 4800;
    // 80 ms at 192 kHz covers the full wet pre-delay range.
    state->reverbPreCapacity = 15360;
    // 5 ms at 192 kHz covers the channel alignment range.
    state->alignCapacity = 960;
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        state->spatialBuffer[c] = calloc(state->spatialCapacity, sizeof(float));
        state->tbErBuffer[c] = calloc(state->tbErCapacity, sizeof(float));
        state->reverbPreBuffer[c] = calloc(state->reverbPreCapacity, sizeof(float));
        state->alignBuffer[c] = calloc(state->alignCapacity, sizeof(float));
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

    // Headroom trim (auto or user) precedes the EQ boost.
    float preGainDb = [settings effectiveEQGlobalGain];
    params.preGain = powf(10.0f, preGainDb / 20.0f);
    params.preGainActive = fabsf(params.preGain - 1.0f) > 1e-4f ? 1 : 0;

    // Tesla 10-band EQ: 32 Hz - 16 kHz, per-band Q / frequency trim / type.
    float teslaGains[SF_TESLA_BAND_COUNT] = {0};
    [settings getTeslaEQBands:teslaGains];
    BOOL teslaBandsActive = NO;
    for (NSUInteger i = 0; i < SF_TESLA_BAND_COUNT; i++) {
        if (fabsf(teslaGains[i]) >= 0.01f) {
            teslaBandsActive = YES;
        }
        float q = SFDClamp([settings teslaQAtIndex:i], 0.3f, 8.0f);
        float freq = kSFDTeslaBandFrequencies[i] *
                     SFDClamp([settings teslaFrequencyFactorAtIndex:i], 0.794f, 1.26f);
        int type = (int)[settings teslaFilterTypeAtIndex:i];
        if (type < SFDEqPeaking || type > SFDEqHighShelf) {
            type = SFDEqPeaking;
        }
        SFDComputeBiquad(SFD_SAMPLE_RATE, type, freq, teslaGains[i], q,
                         &params.teslaEq[i]);
        params.teslaEqGain[i] = teslaGains[i];
        params.teslaEqQ[i] = q;
        params.teslaEqFreq[i] = freq;
        params.teslaEqType[i] = type;
    }
    params.teslaBandsActive = teslaBandsActive ? 1 : 0;
    params.teslaEnabled = settings.teslaEnabled ? 1 : 0;
    BOOL cabinOn = YES;

    // Preset engine modules.
    params.tbEarly = SFDClamp(settings.teslaEarlyReflection, 0.0f, 1.0f);
    params.tbVirtualBass = SFDClamp(settings.teslaVirtualBass, 0.0f, 1.0f);
    params.tbHRTF = SFDClamp(settings.teslaHRTF, 0.0f, 1.0f);
    params.tbCompRatio = SFDClamp(settings.teslaCompRatio, 1.0f, 8.0f);
    params.tbCompThreshold =
        powf(10.0f, SFDClamp(settings.teslaCompThresholdDb, -40.0f, 0.0f) / 20.0f);
    params.tbCompAttackMs = SFDClamp(settings.teslaCompAttackMs, 0.1f, 100.0f);
    params.tbCompReleaseMs = SFDClamp(settings.teslaCompReleaseMs, 5.0f, 2000.0f);
    params.tbCompMakeup =
        powf(10.0f, SFDClamp(settings.teslaCompMakeupDb, 0.0f, 18.0f) / 20.0f);
    params.tbCompKneeDb = SFDClamp(settings.teslaCompKneeDb, 0.0f, 24.0f);

    // P1 dynamic processing.
    params.gateThreshold =
        powf(10.0f, SFDClamp(settings.teslaGateThresholdDb, -80.0f, -20.0f) / 20.0f);
    params.gateAttackMs = SFDClamp(settings.teslaGateAttackMs, 0.5f, 50.0f);
    params.gateReleaseMs = SFDClamp(settings.teslaGateReleaseMs, 20.0f, 1000.0f);
    params.deEsserAmount = SFDClamp(settings.teslaDeEsserAmount, 0.0f, 1.0f);
    params.deEsserActive =
        (settings.teslaEnabled && cabinOn && params.deEsserAmount > 0.01f) ? 1 : 0;
    params.loudnessActive =
        (settings.teslaEnabled && cabinOn && settings.teslaLoudnessEnabled) ? 1 : 0;
    params.loudnessTargetLufs =
        SFDClamp(settings.teslaLoudnessTargetLufs, -30.0f, -9.0f);
    params.mbActive =
        (settings.teslaEnabled && cabinOn && settings.teslaMultibandEnabled) ? 1 : 0;
    params.mbLowTh =
        powf(10.0f, SFDClamp(settings.teslaLowThresholdDb, -40.0f, 0.0f) / 20.0f);
    params.mbLowRatio = SFDClamp(settings.teslaLowRatio, 1.0f, 8.0f);
    params.mbMidTh =
        powf(10.0f, SFDClamp(settings.teslaMidThresholdDb, -40.0f, 0.0f) / 20.0f);
    params.mbMidRatio = SFDClamp(settings.teslaMidRatio, 1.0f, 8.0f);
    params.mbHighTh =
        powf(10.0f, SFDClamp(settings.teslaHighThresholdDb, -40.0f, 0.0f) / 20.0f);
    params.mbHighRatio = SFDClamp(settings.teslaHighRatio, 1.0f, 8.0f);
    params.phaseInvertL =
        (settings.teslaEnabled && cabinOn && settings.teslaPhaseInvertL) ? 1 : 0;
    params.phaseInvertR =
        (settings.teslaEnabled && cabinOn && settings.teslaPhaseInvertR) ? 1 : 0;
    params.delayLMs = cabinOn ? SFDClamp(settings.teslaDelayLMs, 0.0f, 5.0f) : 0.0f;
    params.delayRMs = cabinOn ? SFDClamp(settings.teslaDelayRMs, 0.0f, 5.0f) : 0.0f;
    params.msBalance = cabinOn
        ? SFDClamp(settings.teslaMidSideBalance, -1.0f, 1.0f) : 0.0f;
    params.tbLimiterHard = settings.teslaLimiterHard ? 1 : 0;
    params.tbLimiterCeiling =
        powf(10.0f, SFDClamp(settings.teslaLimiterCeilingDb, -20.0f, 0.0f) / 20.0f);
    BOOL tbAny = params.tbEarly > 0.001f || params.tbVirtualBass > 0.001f ||
                 params.tbHRTF > 0.001f || params.tbCompRatio > 1.01f;
    params.tbEnabled = (settings.teslaEnabled && cabinOn && tbAny) ? 1 : 0;

    float reverbValues[6] = {0};
    BOOL reverbEnabled = NO;
    [settings getEffectiveReverbValues:reverbValues enabled:&reverbEnabled];
    params.reverbEnabled = reverbEnabled ? 1 : 0;
    params.reverbWet = reverbEnabled
        ? SFDClamp(reverbValues[0] / 100.0f, 0.0f, 1.0f) : 0.0f;
    params.reverbGain = powf(10.0f, reverbValues[1] / 20.0f);
    params.reverbPreDelayMs = SFDClamp(settings.teslaReverbPreDelayMs, 0.0f, 80.0f);
    params.reverbDamping = SFDClamp(settings.teslaReverbDamping, 0.0f, 1.0f);
    params.reverbDiffusion = SFDClamp(settings.teslaReverbDiffusion, 0.0f, 1.0f);
    params.reverbWidth = SFDClamp(settings.teslaReverbWidth, 0.0f, 1.0f);
    float decay = SFDClamp((reverbValues[4] + reverbValues[5]) * 0.5f, 0.05f, 20.0f);
    for (UInt32 c = 0; c < SFD_MAX_CHANNELS; c++) {
        for (int k = 0; k < SFD_COMB; k++) {
            float seconds = (float)state->combLength[c][k] / SFD_SAMPLE_RATE;
            float feedback = powf(10.0f, -3.0f * seconds / decay);
            params.combFeedback[c][k] = SFDClamp(feedback, 0.0f, 0.95f);
        }
    }

    float balance = [settings effectiveBalance];
    params.balanceL = balance > 0.0f ? 1.0f - balance : 1.0f;
    params.balanceR = balance < 0.0f ? 1.0f + balance : 1.0f;

    float expand = settings.teslaStereoExpandEnabled ? 0.35f : 0.0f;
    params.spatialWidth = SFDClamp(settings.teslaSpatialWidth + expand,
                                   0.0f, 1.0f);
    params.spatialCross = SFDClamp(settings.teslaCrossfeed, 0.0f, 0.35f);
    params.spatialHaasMs = SFDClamp(settings.teslaHaasMs, 0.0f, 12.0f);
    params.spatialEnabled = (settings.teslaEnabled && cabinOn &&
        (params.spatialWidth > 0.001f || params.spatialCross > 0.001f ||
         params.spatialHaasMs > 0.01f)) ? 1 : 0;

    BOOL alignmentActive = params.phaseInvertL || params.phaseInvertR ||
        params.delayLMs > 0.001f || params.delayRMs > 0.001f ||
        fabsf(params.msBalance) > 0.001f;
    params.anyEffect = (settings.teslaEnabled &&
        (params.teslaBandsActive || params.preGainActive || params.tbEnabled ||
         reverbEnabled || params.spatialEnabled ||
         fabsf(balance) > 0.001f || params.mbActive || params.deEsserActive ||
         params.loudnessActive || alignmentActive)) ? 1 : 0;
    params.enabled = (settings.applyToPlayback && settings.diagnosticMode != 1 &&
                      params.anyEffect &&
                      !__atomic_load_n(&state->permanent, __ATOMIC_ACQUIRE)) ? 1 : 0;
    params.minimalMode = (settings.diagnosticMode == 2) ? 1
                       : (settings.diagnosticMode == 3) ? 2 : 0;
    // Capture in every processed diagnostic mode so 精简 / 仅限幅 / 完整 can be
    // compared on the same passage.
    params.captureTag = (settings.diagnosticMode >= 2 && settings.diagnosticMode <= 4)
        ? (int)settings.diagnosticMode : 0;
    params.capture = params.captureTag ? 1 : 0;
    static NSInteger loggedMode = -1;
    static int loggedCabin = -1, loggedAdv = -1, loggedAny = -1;
    if (loggedMode != settings.diagnosticMode ||
        loggedCabin != settings.cabinEnabled ||
        loggedAdv != settings.advancedEQEnabled ||
        loggedAny != params.anyEffect) {
        loggedMode = settings.diagnosticMode;
        loggedCabin = settings.cabinEnabled;
        loggedAdv = settings.advancedEQEnabled;
        loggedAny = params.anyEffect;
        SFLog(@"settings mode=%ld cabin=%d adv=%d anyEffect=%d enabled=%d",
              (long)settings.diagnosticMode, settings.cabinEnabled,
              settings.advancedEQEnabled, params.anyEffect, params.enabled);
    }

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
}

+ (BOOL)isActive {
    return SFDouyinIsActive();
}

@end

void SFDForceReinstallHooks(void) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [SFDouyinProcessor installAttempt:0];
    });
}
