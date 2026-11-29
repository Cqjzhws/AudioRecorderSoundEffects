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
#import "SFEngineInjector.h"
#import "SFFloatingWindow.h"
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

static void SFInjectShowFloatingButton(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SFFloatingWindow sharedWindow] showFloatingButton];
    });
}

__attribute__((constructor))
static void SFInjectInitialize(void) {
    SFLog(@"inject ctor build v3.6-1130 pid=%d", getpid());
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(__unused NSNotification *note) {
            SFInjectShowFloatingButton();
        }];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SFInjectShowFloatingButton();
    });
}
