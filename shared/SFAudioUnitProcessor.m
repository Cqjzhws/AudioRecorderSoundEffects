//
//  SFAudioUnitProcessor.m
//  AudioRecorderSoundEffects
//

#import "SFAudioUnitProcessor.h"
#import <AudioToolbox/AudioToolbox.h>
#import <AudioUnit/AudioUnit.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <stdlib.h>
#import <stdint.h>
#import "fishhook/fishhook.h"
#import "SFDouyinProcessor.h"
#import "SFLog.h"

static OSStatus (*gOriginalSetProperty)(AudioUnit, AudioUnitPropertyID,
                                        AudioUnitScope, AudioUnitElement,
                                        const void *, UInt32);
static OSStatus (*gOriginalGetProperty)(AudioUnit, AudioUnitPropertyID,
                                        AudioUnitScope, AudioUnitElement,
                                        void *, UInt32 *);
static OSStatus (*gOriginalInitialize)(AudioUnit);
static OSStatus (*gOriginalRender)(AudioUnit, AudioUnitRenderActionFlags *,
                                   const AudioTimeStamp *, UInt32, UInt32,
                                   AudioBufferList *);

static volatile uint64_t gAURenderHits;
static volatile uint64_t gAURenderFallbackHits;
static volatile uint64_t gAUDuplicateSkips;
static volatile int gAURebindSucceeded;
static volatile int gAUReboundSymbols;
static volatile int gAUDouyinTarget;

#define AU_MAX_UNITS 64
typedef struct {
    AudioUnit unit;
    AURenderCallback proc;
    void *refCon;
    volatile int ready;
    volatile int dressed;
} AUUnit;
static AUUnit gAUUnits[AU_MAX_UNITS];
static volatile int gAUUnitCount;

static AUUnit *SFAUUnitForUnit(AudioUnit unit, BOOL create) {
    if (!unit) return NULL;
    int count = __atomic_load_n(&gAUUnitCount, __ATOMIC_ACQUIRE);
    if (count > AU_MAX_UNITS) count = AU_MAX_UNITS;
    for (int i = 0; i < count; i++) {
        if (__atomic_load_n(&gAUUnits[i].ready, __ATOMIC_ACQUIRE) &&
            gAUUnits[i].unit == unit) {
            return &gAUUnits[i];
        }
    }
    if (!create) {
        return NULL;
    }
    int slot = __atomic_load_n(&gAUUnitCount, __ATOMIC_ACQUIRE);
    while (slot < AU_MAX_UNITS) {
        if (__atomic_compare_exchange_n(&gAUUnitCount, &slot, slot + 1, false,
                                        __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            break;
        }
    }
    if (slot >= AU_MAX_UNITS) {
        return NULL;
    }
    gAUUnits[slot].unit = unit;
    gAUUnits[slot].proc = NULL;
    gAUUnits[slot].refCon = NULL;
    gAUUnits[slot].dressed = 0;
    __atomic_store_n(&gAUUnits[slot].ready, 1, __ATOMIC_RELEASE);
    return &gAUUnits[slot];
}

static BOOL SFAUUnitIsDressed(AudioUnit unit) {
    AUUnit *entry = SFAUUnitForUnit(unit, NO);
    return entry && __atomic_load_n(&entry->dressed, __ATOMIC_ACQUIRE);
}

static OSStatus SFAURenderWrapper(void *inRefCon,
                                  AudioUnitRenderActionFlags *ioActionFlags,
                                  const AudioTimeStamp *inTimeStamp,
                                  UInt32 inBusNumber,
                                  UInt32 inNumberFrames,
                                  AudioBufferList *ioData) {
    AUUnit *entry = (AUUnit *)inRefCon;
    if (!entry || !entry->proc) {
        return noErr;
    }
    OSStatus status = entry->proc(entry->refCon, ioActionFlags, inTimeStamp,
                                  inBusNumber, inNumberFrames, ioData);
    if (status == noErr && ioData) {
        __atomic_add_fetch(&gAURenderHits, 1, __ATOMIC_RELAXED);
        uint64_t renderKey = 0;
        if (inTimeStamp) {
            if (inTimeStamp->mFlags & kAudioTimeStampSampleTimeValid) {
                renderKey = (uint64_t)inTimeStamp->mSampleTime;
            } else if (inTimeStamp->mFlags & kAudioTimeStampHostTimeValid) {
                renderKey = inTimeStamp->mHostTime;
            }
        }
        SFDDSPProcessExternal(ioData, inNumberFrames, 3,
                              entry->unit ? (void *)entry->unit : (void *)entry,
                              renderKey);
    }
    return status;
}

static OSStatus SFAUSetProperty(AudioUnit unit, AudioUnitPropertyID propertyID,
                                AudioUnitScope scope, AudioUnitElement element,
                                const void *data, UInt32 dataSize) {
    if (propertyID == kAudioUnitProperty_SetRenderCallback && data &&
        dataSize >= sizeof(AURenderCallbackStruct) && gOriginalSetProperty) {
        AURenderCallbackStruct incoming;
        memcpy(&incoming, data, sizeof(incoming));
        if (incoming.inputProc && incoming.inputProc != SFAURenderWrapper) {
            AUUnit *entry = SFAUUnitForUnit(unit, YES);
            if (entry) {
                entry->proc = incoming.inputProc;
                entry->refCon = incoming.inputProcRefCon;
                __atomic_store_n(&entry->dressed, 0, __ATOMIC_RELEASE);
                AURenderCallbackStruct wrapped = {
                    .inputProc = SFAURenderWrapper,
                    .inputProcRefCon = entry
                };
                OSStatus status = gOriginalSetProperty(unit, propertyID, scope,
                                                       element, &wrapped,
                                                       sizeof(wrapped));
                if (status == noErr) {
                    __atomic_store_n(&entry->dressed, 1, __ATOMIC_RELEASE);
                    SFLog(@"AU render callback wrapped unit=%p", unit);
                }
                return status;
            }
        }
    }
    return gOriginalSetProperty ? gOriginalSetProperty(unit, propertyID, scope,
                                                       element, data, dataSize)
                                : noErr;
}

static OSStatus SFAUGetProperty(AudioUnit unit, AudioUnitPropertyID propertyID,
                                AudioUnitScope scope, AudioUnitElement element,
                                void *data, UInt32 *dataSize) {
    if (propertyID == kAudioUnitProperty_SetRenderCallback && data && dataSize &&
        *dataSize >= sizeof(AURenderCallbackStruct)) {
        AUUnit *entry = SFAUUnitForUnit(unit, NO);
        if (entry && entry->proc &&
            __atomic_load_n(&entry->dressed, __ATOMIC_ACQUIRE)) {
            AURenderCallbackStruct original = {
                .inputProc = entry->proc,
                .inputProcRefCon = entry->refCon
            };
            memcpy(data, &original, sizeof(original));
            *dataSize = sizeof(original);
            return noErr;
        }
    }
    return gOriginalGetProperty ? gOriginalGetProperty(unit, propertyID, scope,
                                                       element, data, dataSize)
                                : noErr;
}

static OSStatus SFAUInitialize(AudioUnit unit) {
    return gOriginalInitialize ? gOriginalInitialize(unit) : noErr;
}

static OSStatus SFAURender(AudioUnit unit, AudioUnitRenderActionFlags *ioActionFlags,
                           const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber,
                           UInt32 inNumberFrames, AudioBufferList *ioData) {
    if (!gOriginalRender) {
        return noErr;
    }
    OSStatus status = gOriginalRender(unit, ioActionFlags, inTimeStamp,
                                      inOutputBusNumber, inNumberFrames, ioData);
    if (status == noErr && ioData && inNumberFrames > 0 && unit) {
        if (SFAUUnitIsDressed(unit)) {
            __atomic_add_fetch(&gAUDuplicateSkips, 1, __ATOMIC_RELAXED);
        } else {
            __atomic_add_fetch(&gAURenderFallbackHits, 1, __ATOMIC_RELAXED);
            uint64_t renderKey = 0;
            if (inTimeStamp) {
                if (inTimeStamp->mFlags & kAudioTimeStampSampleTimeValid) {
                    renderKey = (uint64_t)inTimeStamp->mSampleTime;
                } else if (inTimeStamp->mFlags & kAudioTimeStampHostTimeValid) {
                    renderKey = inTimeStamp->mHostTime;
                }
            }
            SFDDSPProcessExternal(ioData, inNumberFrames, 4, (void *)unit,
                                  renderKey);
        }
    }
    return status;
}

static void SFAUImageAdded(const struct mach_header *header, intptr_t slide) {
    const char *name = NULL;
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        if ((const struct mach_header *)_dyld_get_image_header(i) == header) {
            name = _dyld_get_image_name(i);
            break;
        }
    }
    (void)slide;
    if (!name) {
        return;
    }
    if (strstr(name, "AwemeCore") || strstr(name, "Aweme")) {
        if (!__atomic_load_n(&gAUDouyinTarget, __ATOMIC_ACQUIRE)) {
            __atomic_store_n(&gAUDouyinTarget, 1, __ATOMIC_RELEASE);
            SFLog(@"AU target image=%s", name);
        }
    }
}

static struct rebinding gAUBindings[] = {
    {"AudioUnitSetProperty", (void *)SFAUSetProperty, (void **)&gOriginalSetProperty},
    {"AudioUnitGetProperty", (void *)SFAUGetProperty, (void **)&gOriginalGetProperty},
    {"AudioUnitInitialize", (void *)SFAUInitialize, (void **)&gOriginalInitialize},
    {"AudioUnitRender", (void *)SFAURender, (void **)&gOriginalRender},
};

@implementation SFAudioUnitProcessor

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int result = rebind_symbols(gAUBindings,
                                    sizeof(gAUBindings) / sizeof(gAUBindings[0]));
        int bound = 0;
        if (gOriginalSetProperty) bound++;
        if (gOriginalGetProperty) bound++;
        if (gOriginalInitialize) bound++;
        if (gOriginalRender) bound++;
        __atomic_store_n(&gAUReboundSymbols, bound, __ATOMIC_RELEASE);
        if (result == 0 && bound > 0) {
            __atomic_store_n(&gAURebindSucceeded, 1, __ATOMIC_RELEASE);
        }
        SFLog(@"AU fishhook result=%d bound=%d/4 set=%p get=%p init=%p render=%p",
              result, bound, gOriginalSetProperty, gOriginalGetProperty,
              gOriginalInitialize, gOriginalRender);
        _dyld_register_func_for_add_image(SFAUImageAdded);
        dispatch_async(dispatch_get_main_queue(), ^{
            [SFDouyinProcessor applyCurrentSettings];
        });
    });
}

+ (uint64_t)hitCount {
    return __atomic_load_n(&gAURenderHits, __ATOMIC_ACQUIRE) +
           __atomic_load_n(&gAURenderFallbackHits, __ATOMIC_ACQUIRE);
}

+ (uint64_t)duplicateSkipCount {
    return __atomic_load_n(&gAUDuplicateSkips, __ATOMIC_ACQUIRE);
}

+ (nullable NSString *)activeStatusText {
    uint64_t hits = [self hitCount];
    if (hits == 0) {
        return nil;
    }
    return [NSString stringWithFormat:@"打开：AudioUnit 回调接管 回调=%llu",
            (unsigned long long)hits];
}

+ (nullable NSString *)idleStatusText {
    if ([self hitCount] > 0) {
        return nil;
    }
    if (__atomic_load_n(&gAUDouyinTarget, __ATOMIC_ACQUIRE)) {
        return @"直通：抖音类未创建（已改走 AudioUnit 回调）";
    }
    if (__atomic_load_n(&gAURebindSucceeded, __ATOMIC_ACQUIRE)) {
        return @"直通：AudioUnit 未命中";
    }
    return nil;
}

+ (BOOL)isDouyinTarget {
    return __atomic_load_n(&gAUDouyinTarget, __ATOMIC_ACQUIRE) != 0;
}

@end
