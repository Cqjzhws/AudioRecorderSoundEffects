//
//  Tweak.xm
//  AudioRecorderSoundEffects
//
//  Injects the ported AudioRecorder 6.0.3 effect chain into any app that plays
//  audio through AVAudioEngine, and adds a floating "音效" button that opens the
//  same panels as the standalone app.
//

#import <UIKit/UIKit.h>
#import <unistd.h>
#import <AVFoundation/AVFoundation.h>
#import "SFEngineInjector.h"
#import "SFFloatingWindow.h"
#import "SFLog.h"

static void SFShowFloatingButton(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SFFloatingWindow sharedWindow] showFloatingButton];
    });
}

%hook AVAudioEngine

- (void)connect:(AVAudioNode *)node1
             to:(AVAudioNode *)node2
         format:(AVAudioFormat *)format {
    if ([SFEngineInjector shouldInterceptFrom:node1 to:node2 inEngine:self]) {
        [SFEngineInjector connectFrom:node1 toMixer:node2 inEngine:self format:format];
        return;
    }
    %orig;
}

- (void)connect:(AVAudioNode *)node1
             to:(AVAudioNode *)node2
        fromBus:(AVAudioNodeBus)bus1
          toBus:(AVAudioNodeBus)bus2
         format:(AVAudioFormat *)format {
    if ([SFEngineInjector shouldInterceptFrom:node1 to:node2 inEngine:self]) {
        [SFEngineInjector connectFrom:node1 toMixer:node2 inEngine:self format:format];
        return;
    }
    %orig;
}

%end

%ctor {
    SFLog(@"tweak ctor build v4.17-1130 pid=%d", getpid());
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(__unused NSNotification *note) {
        SFShowFloatingButton();
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SFShowFloatingButton();
    });
}
