//
//  SFAudioQueueProcessor.m
//  AudioRecorderSoundEffects
//
//  Realtime-safe AudioQueue takeover. Everything on the enqueue path is C:
//  preallocated state, no locks, no allocation, no file I/O.
//

#import "SFAudioQueueProcessor.h"
#import <AudioToolbox/AudioToolbox.h>
#import <AudioUnit/AudioUnit.h>
#import <mach/mach_time.h>
#import <string.h>
#import <stdlib.h>
#import <math.h>
#import "SFEffectSettings.h"
#import "SFLog.h"
#include "fishhook/fishhook.h"
#include <dlfcn.h>

#define SF_AQ_MAX_STATES 4
#define SF_AQ_MAX_FRAMES 32768
#define SF_AQ_MAX_CHANNELS 2

enum {
    SF_AQ_REASON_NONE = 0,
    SF_AQ_REASON_NO_STATE = 1,
    SF_AQ_REASON_UNSUPPORTED_FORMAT = 2,
    SF_AQ_REASON_FRAMES_TOO_LARGE = 3,
    SF_AQ_REASON_CONVERT_FAILED = 4,
    SF_AQ_REASON_PROCESS_FAILED = 5,
    SF_AQ_REASON_INACTIVE = 6
};

enum {
    SF_AQ_MASK_EQ = 1,
    SF_AQ_MASK_REVERB = 2,
    SF_AQ_MASK_DELAY = 4
};

typedef struct SF_AQState {
    AudioQueueRef queue;
    AudioStreamBasicDescription asbd;
    AudioUnit eq;
    AudioUnit reverb;
    AudioUnit delay;
    UInt32 channels;
    UInt32 maxFrames;
    AudioBufferList *processABL;
    float *scratch;
    float **planes;
    volatile int active;
    volatile int enabledMask;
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
static mach_timebase_info_data_t gTimebase;

static OSStatus (*gOriginalEnqueue)(AudioQueueRef, AudioQueueBufferRef, UInt32, const AudioStreamPacketDescription *);
static OSStatus (*gOriginalStart)(AudioQueueRef, AudioQueueTimelineRef);
static OSStatus (*gOriginalDispose)(AudioQueueRef, Boolean);
static OSStatus (*gOriginalSetProperty)(AudioQueueRef, AudioQueuePropertyID, const void *, UInt32);

// MARK: - Helpers

static const char *SFReasonName(int reason) {
    switch (reason) {
        case SF_AQ_REASON_UNSUPPORTED_FORMAT: return "unsupported-format";
        case SF_AQ_REASON_FRAMES_TOO_LARGE: return "frames-too-large";
        case SF_AQ_REASON_CONVERT_FAILED: return "convert-failed";
        case SF_AQ_REASON_PROCESS_FAILED: return "audiounit-failed";
        case SF_AQ_REASON_INACTIVE: return "inactive";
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
    if (asbd.mFormatID != kAudioFormatLinearPCM) {
        return NO;
    }
    if (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) {
        return NO;
    }
    if (asbd.mSampleRate < 8000.0 || asbd.mSampleRate > 192000.0) {
        return NO;
    }
    if (asbd.mChannelsPerFrame < 1 || asbd.mChannelsPerFrame > SF_AQ_MAX_CHANNELS) {
        return NO;
    }
    if (asbd.mFramesPerPacket != 1) {
        return NO;
    }
    if (asbd.mBytesPerFrame == 0) {
        return NO;
    }
    UInt32 expectedBytesPerFrame =
        asbd.mChannelsPerFrame * (asbd.mBitsPerChannel / 8);
    if (asbd.mBytesPerFrame != expectedBytesPerFrame) {
        return NO;
    }
    // AudioQueue planar output is unusual; avoid guessing its memory layout.
    if (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) {
        return NO;
    }
    if (asbd.mFormatFlags & kAudioFormatFlagIsFloat) {
        return asbd.mBitsPerChannel == 32 && (asbd.mFormatFlags & kAudioFormatFlagIsPacked) != 0;
    }
    if (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) {
        return (asbd.mBitsPerChannel == 16 || asbd.mBitsPerChannel == 32) &&
               (asbd.mFormatFlags & kAudioFormatFlagIsPacked) != 0;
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
            __atomic_store_n(&state->bypassReason, SF_AQ_REASON_INACTIVE, __ATOMIC_RELEASE);
            __atomic_store_n(&gStates[i], NULL, __ATOMIC_RELEASE);
        }
    }
}

static AudioUnit SFCreateUnit(OSType subtype,
                              AudioStreamBasicDescription canonical,
                              UInt32 maxFrames) {
    AudioComponentDescription desc = {
        .componentType = kAudioUnitType_Effect,
        .componentSubType = subtype,
        .componentManufacturer = 'appl',
        .componentFlags = 0,
        .componentFlagsMask = 0
    };
    AudioComponent component = AudioComponentFindNext(NULL, &desc);
    if (!component) {
        return NULL;
    }
    AudioUnit unit = NULL;
    if (AudioComponentInstanceNew(component, &unit) != noErr) {
        return NULL;
    }
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                         kAudioUnitScope_Input, 0, &canonical, sizeof(canonical));
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                         kAudioUnitScope_Output, 0, &canonical, sizeof(canonical));
    AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                         kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));
    return unit;
}

static void SFApplySettingsToState(SF_AQState *state) {
    if (!state) {
        return;
    }
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    BOOL realtimeEnabled = settings.applyToPlayback;
    int mask = 0;

    if (state->eq) {
        for (NSUInteger i = 0; i < 10; i++) {
            float gain = (realtimeEnabled && settings.eqEnabled)
                ? [settings eqGainAtIndex:i] : 0.0f;
            AudioUnitSetParameter(state->eq, 4000 + (AudioUnitParameterID)i,
                                  kAudioUnitScope_Global, 0, gain, 0);
        }
        AudioUnitSetParameter(state->eq, 0, kAudioUnitScope_Global, 0,
                              (realtimeEnabled && settings.eqEnabled)
                                  ? settings.eqGlobalGain : 0.0f, 0);
        if (realtimeEnabled && settings.eqEnabled) {
            mask |= SF_AQ_MASK_EQ;
        }
    }

    if (state->reverb) {
        for (NSUInteger i = 0; i < 6; i++) {
            AudioUnitSetParameter(state->reverb, (AudioUnitParameterID)i,
                                  kAudioUnitScope_Global, 0,
                                  [settings reverbValueAtIndex:i], 0);
        }
        if (!(realtimeEnabled && settings.reverbEnabled)) {
            AudioUnitSetParameter(state->reverb, 0, kAudioUnitScope_Global, 0, 0.0f, 0);
        } else {
            mask |= SF_AQ_MASK_REVERB;
        }
    }

    if (state->delay) {
        for (NSUInteger i = 0; i < 4; i++) {
            AudioUnitSetParameter(state->delay, (AudioUnitParameterID)i,
                                  kAudioUnitScope_Global, 0,
                                  [settings delayValueAtIndex:i], 0);
        }
        if (!(realtimeEnabled && settings.delayEnabled)) {
            AudioUnitSetParameter(state->delay, 0, kAudioUnitScope_Global, 0, 0.0f, 0);
        } else {
            mask |= SF_AQ_MASK_DELAY;
        }
    }

    __atomic_store_n(&state->enabledMask, mask, __ATOMIC_RELEASE);
}

static BOOL SFReadBufferToFloat(SF_AQState *state, AudioQueueBufferRef buffer, UInt32 frames) {
    const AudioStreamBasicDescription asbd = state->asbd;
    const UInt32 channels = state->channels;
    const void *data = buffer->mAudioData;
    if (!data || channels == 0) {
        return NO;
    }

    if ((asbd.mFormatFlags & kAudioFormatFlagIsFloat) && asbd.mBitsPerChannel == 32) {
        const float *src = (const float *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                state->planes[c][i] = src[i * channels + c];
            }
        }
        return YES;
    }
    if ((asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) && asbd.mBitsPerChannel == 16) {
        const int16_t *src = (const int16_t *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                state->planes[c][i] = (float)src[i * channels + c] / 32768.0f;
            }
        }
        return YES;
    }
    if ((asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) && asbd.mBitsPerChannel == 32) {
        const int32_t *src = (const int32_t *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                state->planes[c][i] = (float)((double)src[i * channels + c] / 2147483648.0);
            }
        }
        return YES;
    }
    return NO;
}

static BOOL SFWriteFloatToBuffer(SF_AQState *state, AudioQueueBufferRef buffer, UInt32 frames) {
    const AudioStreamBasicDescription asbd = state->asbd;
    const UInt32 channels = state->channels;
    void *data = buffer->mAudioData;
    if (!data || channels == 0) {
        return NO;
    }

    if ((asbd.mFormatFlags & kAudioFormatFlagIsFloat) && asbd.mBitsPerChannel == 32) {
        float *dst = (float *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                dst[i * channels + c] = state->planes[c][i];
            }
        }
        return YES;
    }
    if ((asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) && asbd.mBitsPerChannel == 16) {
        int16_t *dst = (int16_t *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                float v = state->planes[c][i];
                v = MAX(-1.0f, MIN(1.0f, v));
                dst[i * channels + c] = (int16_t)(v * 32767.0f);
            }
        }
        return YES;
    }
    if ((asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) && asbd.mBitsPerChannel == 32) {
        int32_t *dst = (int32_t *)data;
        for (UInt32 i = 0; i < frames; i++) {
            for (UInt32 c = 0; c < channels; c++) {
                float v = state->planes[c][i];
                v = MAX(-1.0f, MIN(1.0f, v));
                dst[i * channels + c] = (int32_t)((double)v * 2147483647.0);
            }
        }
        return YES;
    }
    return NO;
}

static void SFProcessBuffer(SF_AQState *state, AudioQueueBufferRef buffer) {
    if (!state) {
        return;
    }
    __atomic_add_fetch(&state->hits, 1, __ATOMIC_RELAXED);

    if (!__atomic_load_n(&state->active, __ATOMIC_ACQUIRE)) {
        return;
    }

    int mask = __atomic_load_n(&state->enabledMask, __ATOMIC_ACQUIRE);
    if (mask == 0 || !buffer || !buffer->mAudioData || buffer->mAudioDataByteSize == 0) {
        return;
    }

    UInt32 bytesPerFrame = state->asbd.mBytesPerFrame;
    if (bytesPerFrame == 0) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_UNSUPPORTED_FORMAT, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }
    UInt32 frames = buffer->mAudioDataByteSize / bytesPerFrame;
    if (frames == 0) {
        return;
    }
    if (frames > state->maxFrames) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_FRAMES_TOO_LARGE, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }

    uint64_t started = SFNowMicros();
    if (!SFReadBufferToFloat(state, buffer, frames)) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_CONVERT_FAILED, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        return;
    }

    for (UInt32 c = 0; c < state->channels; c++) {
        state->processABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
    }

    AudioTimeStamp timestamp = {0};
    timestamp.mFlags = kAudioTimeStampSampleTimeValid;
    timestamp.mSampleTime = state->sampleTime;

    OSStatus status = noErr;
    if ((mask & SF_AQ_MASK_EQ) && state->eq) {
        AudioUnitRenderActionFlags actionFlags = 0;
        for (UInt32 c = 0; c < state->channels; c++) {
            state->processABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
        }
        status = AudioUnitProcess(state->eq, &actionFlags, &timestamp, frames,
                                  state->processABL);
    }
    if (status == noErr && (mask & SF_AQ_MASK_REVERB) && state->reverb) {
        AudioUnitRenderActionFlags actionFlags = 0;
        for (UInt32 c = 0; c < state->channels; c++) {
            state->processABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
        }
        status = AudioUnitProcess(state->reverb, &actionFlags, &timestamp, frames,
                                  state->processABL);
    }
    if (status == noErr && (mask & SF_AQ_MASK_DELAY) && state->delay) {
        AudioUnitRenderActionFlags actionFlags = 0;
        for (UInt32 c = 0; c < state->channels; c++) {
            state->processABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
        }
        status = AudioUnitProcess(state->delay, &actionFlags, &timestamp, frames,
                                  state->processABL);
    }

    if (status != noErr) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_PROCESS_FAILED, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        // Immediate downgrade: never retry a failing realtime graph.
        __atomic_store_n(&state->active, 0, __ATOMIC_RELEASE);
        return;
    }

    if (!SFWriteFloatToBuffer(state, buffer, frames)) {
        __atomic_store_n(&state->bypassReason, SF_AQ_REASON_CONVERT_FAILED, __ATOMIC_RELEASE);
        __atomic_add_fetch(&state->bypassed, 1, __ATOMIC_RELAXED);
        __atomic_store_n(&state->active, 0, __ATOMIC_RELEASE);
        return;
    }

    state->sampleTime += frames;
    uint64_t elapsed = SFNowMicros() - started;
    __atomic_add_fetch(&state->processed, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&state->totalMicros, elapsed, __ATOMIC_RELAXED);
    uint64_t previousMax = __atomic_load_n(&state->maxMicros, __ATOMIC_RELAXED);
    if (elapsed > previousMax) {
        __atomic_store_n(&state->maxMicros, elapsed, __ATOMIC_RELAXED);
    }
    __atomic_store_n(&state->bypassReason, SF_AQ_REASON_NONE, __ATOMIC_RELEASE);
}

static void SFDisposeUnpublishedState(SF_AQState *state) {
    if (!state) {
        return;
    }
    if (state->eq) {
        AudioComponentInstanceDispose(state->eq);
    }
    if (state->reverb) {
        AudioComponentInstanceDispose(state->reverb);
    }
    if (state->delay) {
        AudioComponentInstanceDispose(state->delay);
    }
    free(state->scratch);
    free(state->planes);
    free(state->processABL);
    free(state);
}

static SF_AQState *SFPrepareState(AudioQueueRef queue) {
    if (!queue) {
        return NULL;
    }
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

    if (!SFIsSupportedFormat(asbd)) {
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
    if (!state) {
        return NULL;
    }
    state->queue = queue;
    state->asbd = asbd;
    state->channels = asbd.mChannelsPerFrame;
    state->maxFrames = SF_AQ_MAX_FRAMES;
    state->sampleTime = 0;
    state->scratch = calloc((size_t)state->maxFrames * state->channels, sizeof(float));
    state->planes = calloc(state->channels, sizeof(float *));
    state->processABL = calloc(1, sizeof(AudioBufferList) +
                                  (state->channels - 1) * sizeof(AudioBuffer));
    if (!state->scratch || !state->planes || !state->processABL) {
        SFDisposeUnpublishedState(state);
        return NULL;
    }
    for (UInt32 c = 0; c < state->channels; c++) {
        state->planes[c] = state->scratch + (size_t)c * state->maxFrames;
        state->processABL->mBuffers[c].mNumberChannels = 1;
        state->processABL->mBuffers[c].mData = state->planes[c];
        state->processABL->mBuffers[c].mDataByteSize = state->maxFrames * sizeof(float);
    }
    state->processABL->mNumberBuffers = state->channels;

    AudioStreamBasicDescription canonical = {0};
    canonical.mSampleRate = asbd.mSampleRate;
    canonical.mFormatID = kAudioFormatLinearPCM;
    canonical.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked |
                             kAudioFormatFlagIsNonInterleaved;
    canonical.mBytesPerPacket = sizeof(float);
    canonical.mFramesPerPacket = 1;
    canonical.mBytesPerFrame = sizeof(float);
    canonical.mChannelsPerFrame = state->channels;
    canonical.mBitsPerChannel = 32;

    state->eq = SFCreateUnit('nbeq', canonical, state->maxFrames);
    state->reverb = SFCreateUnit('rvb2', canonical, state->maxFrames);
    state->delay = SFCreateUnit('dely', canonical, state->maxFrames);

    if (!state->eq || !state->reverb || !state->delay) {
        SFLog(@"AQ AudioUnit creation failed eq=%p rvb=%p dly=%p",
              state->eq, state->reverb, state->delay);
        SFDisposeUnpublishedState(state);
        return NULL;
    }

    UInt32 bandCount = 10;
    AudioUnitSetProperty(state->eq, 2200, kAudioUnitScope_Global, 0,
                         &bandCount, sizeof(bandCount));

    OSStatus status = AudioUnitInitialize(state->eq);
    if (status == noErr) {
        status = AudioUnitInitialize(state->reverb);
    }
    if (status == noErr) {
        status = AudioUnitInitialize(state->delay);
    }
    if (status != noErr) {
        SFLog(@"AQ AudioUnitInitialize failed status=%d", (int)status);
        SFDisposeUnpublishedState(state);
        return NULL;
    }

    for (UInt32 i = 0; i < 10; i++) {
        AudioUnitSetParameter(state->eq, 1000 + i, kAudioUnitScope_Global, 0, 0.0f, 0);
        AudioUnitSetParameter(state->eq, 2000 + i, kAudioUnitScope_Global, 0, 0.0f, 0);
        AudioUnitSetParameter(state->eq, 3000 + i, kAudioUnitScope_Global, 0,
                              kSFEQBandFrequencies[i], 0);
        AudioUnitSetParameter(state->eq, 4000 + i, kAudioUnitScope_Global, 0, 0.0f, 0);
        AudioUnitSetParameter(state->eq, 5000 + i, kAudioUnitScope_Global, 0, 2.0f, 0);
    }

    SFApplySettingsToState(state);
    __atomic_store_n(&state->active, 1, __ATOMIC_RELEASE);
    SFPublishState(state);
    SFLog(@"AQ state ready sr=%.0f bits=%u ch=%u maxFrames=%u",
          asbd.mSampleRate, (unsigned)asbd.mBitsPerChannel,
          (unsigned)state->channels, (unsigned)state->maxFrames);
    return state;
}

// MARK: - Hooks

static OSStatus SFEnqueueHook(AudioQueueRef queue,
                              AudioQueueBufferRef buffer,
                              UInt32 packetCount,
                              const AudioStreamPacketDescription *descriptions) {
    __atomic_add_fetch(&gHookHits, 1, __ATOMIC_RELAXED);
    SF_AQState *state = SFStateForQueue(queue);
    if (state) {
        SFProcessBuffer(state, buffer);
    }
    if (gOriginalEnqueue) {
        return gOriginalEnqueue(queue, buffer, packetCount, descriptions);
    }
    return noErr;
}

static OSStatus SFStartHook(AudioQueueRef queue, AudioQueueTimelineRef timeline) {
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
    SFRetireStateForQueue(queue);
    if (gOriginalDispose) {
        return gOriginalDispose(queue, immediate);
    }
    return noErr;
}

static OSStatus SFSetPropertyHook(AudioQueueRef queue,
                                  AudioQueuePropertyID propertyID,
                                  const void *data,
                                  UInt32 dataSize) {
    OSStatus status = gOriginalSetProperty
        ? gOriginalSetProperty(queue, propertyID, data, dataSize) : noErr;
    if (propertyID == kAudioQueueProperty_StreamDescription) {
        SFPrepareState(queue);
    }
    return status;
}

// MARK: - Public class

@implementation SFAudioQueueProcessor

typedef void (*SFMSHookFunctionType)(void *symbol, void *replace, void **result);

static void *SFLoadMSHookFunction(void) {
    void *symbol = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (symbol) {
        return symbol;
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSString *frameworkPath = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:@"CydiaSubstrate.framework/CydiaSubstrate"];
    if (frameworkPath) {
        [paths addObject:frameworkPath];
    }
    [paths addObject:@"/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"];
    [paths addObject:@"/usr/lib/libsubstrate.dylib"];
    [paths addObject:@"/var/jb/usr/lib/libsubstrate.dylib"];
    [paths addObject:@"/usr/lib/libhooker.dylib"];
    for (NSString *path in paths) {
        void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (!handle) {
            continue;
        }
        symbol = dlsym(handle, "MSHookFunction");
        if (symbol) {
            SFLog(@"AQ using MSHookFunction from %@", path);
            return symbol;
        }
    }
    SFLog(@"AQ MSHookFunction not found");
    return NULL;
}

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mach_timebase_info(&gTimebase);

        SFMSHookFunctionType msHook = (SFMSHookFunctionType)SFLoadMSHookFunction();
        void *audioToolbox = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox",
                                    RTLD_LAZY);
        void *enqueue = dlsym(RTLD_DEFAULT, "AudioQueueEnqueueBuffer");
        void *start = dlsym(RTLD_DEFAULT, "AudioQueueStart");
        void *dispose = dlsym(RTLD_DEFAULT, "AudioQueueDispose");
        void *setProperty = dlsym(RTLD_DEFAULT, "AudioQueueSetProperty");
        if (!enqueue && audioToolbox) {
            enqueue = dlsym(audioToolbox, "AudioQueueEnqueueBuffer");
        }
        if (!start && audioToolbox) {
            start = dlsym(audioToolbox, "AudioQueueStart");
        }
        if (!dispose && audioToolbox) {
            dispose = dlsym(audioToolbox, "AudioQueueDispose");
        }
        if (!setProperty && audioToolbox) {
            setProperty = dlsym(audioToolbox, "AudioQueueSetProperty");
        }

        if (msHook && enqueue && start && dispose && setProperty) {
            msHook(enqueue, (void *)SFEnqueueHook, (void **)&gOriginalEnqueue);
            msHook(start, (void *)SFStartHook, (void **)&gOriginalStart);
            msHook(dispose, (void *)SFDisposeHook, (void **)&gOriginalDispose);
            msHook(setProperty, (void *)SFSetPropertyHook, (void **)&gOriginalSetProperty);
            SFLog(@"AQ hooks installed via MSHookFunction enqueue=%p start=%p dispose=%p setprop=%p",
                  gOriginalEnqueue, gOriginalStart, gOriginalDispose, gOriginalSetProperty);
        } else {
            struct rebinding bindings[] = {
                {"AudioQueueEnqueueBuffer", (void *)SFEnqueueHook, (void **)&gOriginalEnqueue},
                {"AudioQueueStart", (void *)SFStartHook, (void **)&gOriginalStart},
                {"AudioQueueDispose", (void *)SFDisposeHook, (void **)&gOriginalDispose},
                {"AudioQueueSetProperty", (void *)SFSetPropertyHook, (void **)&gOriginalSetProperty}
            };
            rebind_symbols(bindings, sizeof(bindings) / sizeof(bindings[0]));
            SFLog(@"AQ hooks installed via fishhook enqueue=%p start=%p dispose=%p setprop=%p",
                  gOriginalEnqueue, gOriginalStart, gOriginalDispose, gOriginalSetProperty);
        }
        [self startStatsTimer];
    });
}

static NSTimer *gStatsTimer;

+ (void)startStatsTimer {
    dispatch_async(dispatch_get_main_queue(), ^{
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            gStatsTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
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
        if (state) {
            SFApplySettingsToState(state);
        }
    }
}

+ (void)logStats {
    uint64_t hits = __atomic_load_n(&gHookHits, __ATOMIC_RELAXED);
    BOOL anyState = NO;
    for (int i = 0; i < SF_AQ_MAX_STATES; i++) {
        SF_AQState *state = __atomic_load_n(&gStates[i], __ATOMIC_ACQUIRE);
        if (!state) {
            continue;
        }
        anyState = YES;
        uint64_t processed = __atomic_load_n(&state->processed, __ATOMIC_RELAXED);
        uint64_t bypassed = __atomic_load_n(&state->bypassed, __ATOMIC_RELAXED);
        uint64_t total = __atomic_load_n(&state->totalMicros, __ATOMIC_RELAXED);
        uint64_t maximum = __atomic_load_n(&state->maxMicros, __ATOMIC_RELAXED);
        int mask = __atomic_load_n(&state->enabledMask, __ATOMIC_ACQUIRE);
        int reason = __atomic_load_n(&state->bypassReason, __ATOMIC_RELAXED);
        int active = __atomic_load_n(&state->active, __ATOMIC_ACQUIRE);
        double average = processed ? (double)total / (double)processed : 0.0;
        SFLog(@"AQ stats hits=%llu processed=%llu bypassed=%llu mask=%d active=%d avgUs=%.1f maxUs=%llu reason=%s",
              hits, processed, bypassed, mask, active, average,
              maximum, SFReasonName(reason));
    }
    if (!anyState && hits > 0) {
        SFLog(@"AQ stats hits=%llu states=0 (format unsupported or no AudioQueueStart yet)", hits);
    }
}

@end
