//
//  Inject.m
//  SoundEffectsInject
//
//  Substrate-free dylib: swizzles AVAudioEngine with the Objective-C runtime so
//  the file can be injected by any dylib loader (TrollFools, ESign, DYLD_INSERT_LIBRARIES)
//  without requiring CydiaSubstrate/ElleKit.
//

#import <UIKit/UIKit.h>
#import <unistd.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <string.h>
#import "SFEngineInjector.h"
#import "SFGlobalGesture.h"
#import "SFDouyinProcessor.h"
#import "SFAudioUnitProcessor.h"
#import "SFAwemePlusLoader.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFMeterHUD.h"
#import "SFLicense.h"
#import "SFLog.h"

@interface AVAudioEngine (SFInjection)
- (void)sf_connect:(AVAudioNode *)node1
                to:(AVAudioNode *)node2
            format:(AVAudioFormat *)format;
- (void)sf_connect:(AVAudioNode *)node1
                to:(AVAudioNode *)node2
           fromBus:(AVAudioNodeBus)bus1
             toBus:(AVAudioNodeBus)bus2
            format:(AVAudioFormat *)format;
@end

@implementation AVAudioEngine (SFInjection)

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(self, @selector(connect:to:format:));
        Method replacement = class_getInstanceMethod(self, @selector(sf_connect:to:format:));
        if (original && replacement) {
            method_exchangeImplementations(original, replacement);
        }

        SEL busSelector = @selector(connect:to:fromBus:toBus:format:);
        SEL sfBusSelector = @selector(sf_connect:to:fromBus:toBus:format:);
        Method originalBus = class_getInstanceMethod(self, busSelector);
        Method replacementBus = class_getInstanceMethod(self, sfBusSelector);
        if (originalBus && replacementBus) {
            method_exchangeImplementations(originalBus, replacementBus);
        }
    });
}

- (void)sf_connect:(AVAudioNode *)node1
                to:(AVAudioNode *)node2
            format:(AVAudioFormat *)format {
    if ([SFEngineInjector shouldInterceptFrom:node1 to:node2 inEngine:self]) {
        [SFEngineInjector connectFrom:node1 toMixer:node2 inEngine:self format:format];
        return;
    }
    // After the exchange this selector points at the original implementation.
    [self sf_connect:node1 to:node2 format:format];
}

- (void)sf_connect:(AVAudioNode *)node1
                to:(AVAudioNode *)node2
           fromBus:(AVAudioNodeBus)bus1
             toBus:(AVAudioNodeBus)bus2
            format:(AVAudioFormat *)format {
    if ([SFEngineInjector shouldInterceptFrom:node1 to:node2 inEngine:self]) {
        [SFEngineInjector connectFrom:node1 toMixer:node2 inEngine:self format:format];
        return;
    }
    [self sf_connect:node1 to:node2 fromBus:bus1 toBus:bus2 format:format];
}

@end

static volatile int gAwemePlusLoaded;

BOOL SFAwemePlusIsLoaded(void) {
    return gAwemePlusLoaded != 0;
}

NSString *SFAwemePlusStatusText(void) {
    return NSClassFromString(@"APMenu") ? @"已加载" : @"未加载";
}

static BOOL SFAwemePlusAlreadyLoaded(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "AwemePlus")) {
            return YES;
        }
    }
    return NO;
}

static void SFAwemePlusAddCandidate(NSMutableArray<NSString *> *paths,
                                    NSString *directory) {
    if (directory.length == 0) {
        return;
    }
    NSString *path = [directory stringByAppendingPathComponent:@"AwemePlus.dylib"];
    if (path) {
        [paths addObject:path];
    }
}

static void SFAwemePlusLoadPlugin(void) {
    if (SFAwemePlusAlreadyLoaded()) {
        __atomic_store_n(&gAwemePlusLoaded, 1, __ATOMIC_RELEASE);
        SFLog(@"AwemePlus already loaded");
        return;
    }

    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    Dl_info info;
    if (dladdr((void *)&SFAwemePlusLoadPlugin, &info) && info.dli_fname) {
        NSString *selfPath = [NSString stringWithUTF8String:info.dli_fname];
        SFAwemePlusAddCandidate(paths, [selfPath stringByDeletingLastPathComponent]);
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *appsRoot = @"/var/containers/Bundle/Application";
    NSArray<NSString *> *containers = [fileManager contentsOfDirectoryAtPath:appsRoot
                                                                       error:NULL];
    for (NSString *container in containers) {
        NSString *appDir = [[appsRoot stringByAppendingPathComponent:container]
                            stringByAppendingPathComponent:@"抖音.app"];
        SFAwemePlusAddCandidate(paths, appDir);
        SFAwemePlusAddCandidate(paths, [appDir stringByAppendingPathComponent:@"Frameworks"]);
    }

    NSArray<NSString *> *jbDirectories = @[
        @"/var/jb/usr/lib/TrollFools",
        @"/var/jb/Library/TrollFools",
        @"/var/jb/usr/lib",
        @"/var/jb/Library/Inject",
        @"/var/jb/Library/MobileSubstrate/DynamicLibraries"
    ];
    for (NSString *directory in jbDirectories) {
        SFAwemePlusAddCandidate(paths, directory);
    }

    NSString *bundlePath = [NSBundle mainBundle].bundlePath;
    SFAwemePlusAddCandidate(paths, bundlePath);
    SFAwemePlusAddCandidate(paths, [bundlePath stringByAppendingPathComponent:@"Frameworks"]);

    for (NSString *path in paths) {
        if (![fileManager fileExistsAtPath:path]) {
            continue;
        }
        void *handle = dlopen(path.fileSystemRepresentation,
                              RTLD_NOW | RTLD_NOLOAD | RTLD_GLOBAL);
        if (handle) {
            __atomic_store_n(&gAwemePlusLoaded, 1, __ATOMIC_RELEASE);
            SFLog(@"AwemePlus active at %@", path);
            return;
        }
        handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            __atomic_store_n(&gAwemePlusLoaded, 1, __ATOMIC_RELEASE);
            SFLog(@"AwemePlus loaded from %@", path);
            return;
        }
        const char *error = dlerror();
        SFLog(@"AwemePlus dlopen failed at %@: %s", path,
              error ?: "unknown error");
    }
    SFLog(@"AwemePlus not found (%lu candidates)", (unsigned long)paths.count);
}

static NSTimer *gSFSettingsPump;

// Self-check state (main thread only).
static uint64_t sSelfLastProcessed;
static int sSelfBadChecks;
static int sSelfLevel;
static int sSelfEqualStreak;

static uint64_t SFSelfNowNs(void) {
    return (uint64_t)([NSDate timeIntervalSinceReferenceDate] * 1000000000.0);
}

// Runs every 0.5 s even with the panel closed.  Escalates one level at a time
// and only after two consecutive bad checks, so a single hiccup cannot cause
// repeated republishing or hook reinstalls.
static void SFSelfCheckTick(void) {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    if (!settings.applyToPlayback || !settings.teslaEnabled ||
        ![settings effectiveEQEnabled]) {
        sSelfBadChecks = 0;
        sSelfLevel = 0;
        sSelfEqualStreak = 0;
        return;
    }
    SFDTelemetry t;
    if (!SFDReadTelemetry(&t)) {
        return;
    }
    uint64_t now = SFSelfNowNs();
    if (t.lastCallbackNs == 0 || now - t.lastCallbackNs > 1000000000ull) {
        // No audio callbacks at all: nothing to repair.
        sSelfBadChecks = 0;
        sSelfLevel = 0;
        sSelfEqualStreak = 0;
        sSelfLastProcessed = t.processedBlocks;
        return;
    }
    BOOL grew = t.processedBlocks > sSelfLastProcessed;
    sSelfLastProcessed = t.processedBlocks;
    BOOL flat = t.inPeak > 0.01f &&
                fabsf(t.outPeak - t.inPeak) <= fmaxf(0.005f, t.inPeak * 0.02f);
    sSelfEqualStreak = flat ? sSelfEqualStreak + 1 : 0;
    BOOL bad = (t.snapshotValid == 0) || !grew || (sSelfEqualStreak >= 2);
    if (!bad) {
        sSelfBadChecks = 0;
        sSelfLevel = 0;
        return;
    }
    sSelfBadChecks++;
    if (sSelfBadChecks < 2 || sSelfLevel >= 3) {
        return;
    }
    sSelfLevel++;
    if (sSelfLevel == 1) {
        [SFEffectChain applyAllSettings];
    } else if (sSelfLevel == 2) {
        [SFEffectChain applyAllSettings];
        SFDSelfHealRequest(2);
    } else {
        [SFEffectChain applyAllSettings];
        SFDSelfHealRequest(3);
        SFDForceReinstallHooks();
    }
    SFDMarkRepair();
    SFLog(@"self-check repair level=%d inPeak=%.3f outPeak=%.3f blocks=%llu processed=%llu snapshot=%d",
          sSelfLevel, t.inPeak, t.outPeak,
          (unsigned long long)t.totalBlocks,
          (unsigned long long)t.processedBlocks, t.snapshotValid);
}

// Periodic (main-thread) diagnostics: tells us whether the Douyin DSP path is
// processing or being skipped, and why, without logging from the audio thread.
static void SFDLogDiagnostics(void) {
    static int tick;
    static uint64_t lastBlocks;
    tick++;
    if (tick % 10 != 0) {
        return;
    }
    SFDTelemetry t;
    if (!SFDReadTelemetry(&t)) {
        return;
    }
    if (t.totalBlocks == lastBlocks) {
        return;
    }
    lastBlocks = t.totalBlocks;
    SFLog(@"dsp diag path=%d on=%d perm=%d reason=%d fmtBad=%d blocks=%llu processed=%llu pathSkips=%d ownerSkips=%d skipAud=%d ownerChanges=%d resets=%d",
          t.pathId, t.realtimeOn, t.permanent, t.reason, t.formatBad,
          (unsigned long long)t.totalBlocks, (unsigned long long)t.processedBlocks,
          t.pathSkips, t.ownerSkips, t.skippedAudible, t.ownerChanges, t.stateResets);
}

// Publishes the saved settings at mount time and keeps serving late requests
// from the audio paths (first callback, owner change) without requiring the
// Tesla panel to be opened first.
static void SFStartSettingsPump(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [SFEffectChain applyAllSettings];
            gSFSettingsPump = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                              repeats:YES
                                                                block:^(__unused NSTimer *timer) {
                if (SFDConsumeSettingsApplyRequest()) {
                    [SFEffectChain applyAllSettings];
                }
                SFSelfCheckTick();
                SFDLogDiagnostics();
                SFLicenseRefresh();
            }];
            [[NSNotificationCenter defaultCenter]
                addObserverForName:UIApplicationDidBecomeActiveNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(__unused NSNotification *note) {
                [SFEffectChain applyAllSettings];
            }];
            // Second pass after the host has finished its own launch work.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [SFEffectChain applyAllSettings];
            });
        });
    });
}

// Each subsystem starts in isolation: a failure inside one of them must never
// take the whole tweak (menu + HUD) down with it.
static void SFStartSafely(NSString *name, void (^block)(void)) {
    @try {
        block();
    } @catch (NSException *exception) {
        SFLog(@"start %@ failed: %@ %@", name, exception.name, exception.reason);
    }
}

__attribute__((constructor))
static void SFInjectInitialize(void) {
    SFLog(@"inject ctor build v5.68-1295 mixfade pid=%d", getpid());
    SFStartSafely(@"license", ^{ SFLicenseRefresh(); });
    SFStartSafely(@"awemeplus", ^{ SFAwemePlusLoadPlugin(); });
    SFStartSafely(@"audiounit", ^{ [SFAudioUnitProcessor start]; });
    SFStartSafely(@"douyin", ^{ [SFDouyinProcessor start]; });
    SFStartSafely(@"gesture", ^{ [SFGlobalGesture start]; });
    SFStartSafely(@"settings", ^{ SFStartSettingsPump(); });
    SFStartSafely(@"hud", ^{ [SFMeterHUD start]; });
}
