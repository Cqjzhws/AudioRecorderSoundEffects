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
#import "SFDownloadHostTracker.h"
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

__attribute__((constructor))
static void SFInjectInitialize(void) {
    SFLog(@"inject ctor build v4.28-1130 pid=%d", getpid());
    SFAwemePlusLoadPlugin();
    [SFDownloadHostTracker start];
    [SFAudioUnitProcessor start];
    [SFDouyinProcessor start];
    [SFGlobalGesture start];
}
