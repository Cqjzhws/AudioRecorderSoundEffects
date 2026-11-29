//
//  SFEngineInjector.m
//  AudioRecorderSoundEffects
//

#import "SFEngineInjector.h"
#import "SFEffectChain.h"

static BOOL SFInjectorEnabled = YES;
static BOOL SFInjectorConnecting = NO;
static NSHashTable *SFInjectedEngines;

@implementation SFEngineInjector

+ (BOOL)isEnabled {
    return SFInjectorEnabled;
}

+ (void)setEnabled:(BOOL)enabled {
    SFInjectorEnabled = enabled;
}

+ (BOOL)shouldInterceptFrom:(AVAudioNode *)source
                         to:(AVAudioNode *)destination
                   inEngine:(AVAudioEngine *)engine {
    if (!SFInjectorEnabled || SFInjectorConnecting) {
        return NO;
    }
    if (![engine isKindOfClass:[AVAudioEngine class]] || !source || !destination) {
        return NO;
    }
    if (destination != engine.mainMixerNode) {
        return NO;
    }
    // Never intercept the chain's own wiring.
    SFEffectChain *chain = [SFEffectChain sharedChain];
    if ([chain.orderedNodes containsObject:source]) {
        return NO;
    }
    if (chain.attachedEngine && chain.attachedEngine != engine) {
        return NO;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SFInjectedEngines = [NSHashTable weakObjectsHashTable];
    });
    if ([SFInjectedEngines containsObject:engine]) {
        return NO;
    }
    return YES;
}

+ (void)connectFrom:(AVAudioNode *)source
            toMixer:(AVAudioNode *)mixer
           inEngine:(AVAudioEngine *)engine
             format:(AVAudioFormat *)format {
    if (SFInjectorConnecting) {
        [engine connect:source to:mixer format:format];
        return;
    }

    SFInjectorConnecting = YES;
    BOOL inserted = NO;
    @try {
        [[SFEffectChain sharedChain] connectSource:source
                                          toMixer:mixer
                                           engine:engine
                                           format:format];
        inserted = YES;
    } @catch (__unused NSException *exception) {
        // Fall back to the host app's original wiring if the chain cannot be
        // inserted with the requested format.
        [[SFEffectChain sharedChain] applySettings];
        [engine connect:source to:mixer format:format];
    } @finally {
        SFInjectorConnecting = NO;
    }
    if (inserted) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SFInjectedEngines = [NSHashTable weakObjectsHashTable];
        });
        [SFInjectedEngines addObject:engine];
    }
}

@end
