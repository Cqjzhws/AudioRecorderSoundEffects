//
//  SFEffectChain.m
//  AudioRecorderSoundEffects
//

#import "SFEffectChain.h"
#import "SFAudioQueueProcessor.h"
#import "SFAVPlayerProcessor.h"
#import "SFDouyinProcessor.h"
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>

// AUNBandEQ parameter ids.
enum {
    SFNBandEQGlobalGain = 0,
    SFNBandEQBypassBand = 1000,
    SFNBandEQFilterType = 2000,
    SFNBandEQFrequency  = 3000,
    SFNBandEQGain       = 4000,
    SFNBandEQBandwidth  = 5000
};

// Reverb2 parameter ids.
enum {
    SFReverb2DryWetMix = 0,
    SFReverb2Gain = 1,
    SFReverb2MinDelayTime = 2,
    SFReverb2MaxDelayTime = 3,
    SFReverb2DecayTimeAt0Hz = 4,
    SFReverb2DecayTimeAtNyquist = 5
};

@interface SFEffectChain ()
@property (nonatomic, readwrite) AVAudioUnitEQ *eqUnit;
@property (nonatomic, readwrite) AVAudioUnitEffect *reverbUnit;
@property (nonatomic, readwrite) AVAudioUnitReverb *reverbFallbackUnit;
@property (nonatomic, weak, readwrite) AVAudioEngine *attachedEngine;
@property (nonatomic, weak) AVAudioEngine *meterTapEngine;
@end

static NSHashTable *SFEffectChainInstances;

@implementation SFEffectChain

+ (void)applyAllSettings {
    for (SFEffectChain *chain in SFEffectChainInstances.allObjects) {
        [chain applySettings];
    }
    [SFAudioQueueProcessor applyCurrentSettings];
    [SFAVPlayerProcessor applyCurrentSettings];
    [SFDouyinProcessor applyCurrentSettings];
}

+ (instancetype)sharedChain {
    static SFEffectChain *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[SFEffectChain alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _sampleRate = 44100.0;
        [self buildUnits];
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SFEffectChainInstances = [NSHashTable weakObjectsHashTable];
        });
        [SFEffectChainInstances addObject:self];
    }
    return self;
}

- (void)buildUnits {
    self.eqUnit = [[AVAudioUnitEQ alloc] initWithNumberOfBands:10];
    AudioUnit eq = self.eqUnit.audioUnit;
    for (NSUInteger i = 0; i < 10; i++) {
        [self setParameter:SFNBandEQBypassBand + (AudioUnitParameterID)i on:eq value:0.0f];
        [self setParameter:SFNBandEQFilterType + (AudioUnitParameterID)i on:eq value:0.0f];
        [self setParameter:SFNBandEQFrequency + (AudioUnitParameterID)i on:eq
                     value:kSFEQBandFrequencies[i]];
        [self setParameter:SFNBandEQGain + (AudioUnitParameterID)i on:eq value:0.0f];
        [self setParameter:SFNBandEQBandwidth + (AudioUnitParameterID)i on:eq value:2.0f];
    }
    [self setParameter:SFNBandEQGlobalGain on:eq value:0.0f];

    AudioComponentDescription reverbDesc = {
        .componentType = kAudioUnitType_Effect,
        .componentSubType = 'rvb2',
        .componentManufacturer = 'appl',
        .componentFlags = 0,
        .componentFlagsMask = 0
    };
    @try {
        self.reverbUnit = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:reverbDesc];
    } @catch (__unused NSException *e) {
        self.reverbUnit = nil;
    }
    if (!self.reverbUnit) {
        self.reverbFallbackUnit = [[AVAudioUnitReverb alloc] init];
        [self.reverbFallbackUnit loadFactoryPreset:AVAudioUnitReverbPresetMediumHall];
        self.reverbFallbackUnit.wetDryMix = 0.0f;
    }
}

- (NSArray<AVAudioNode *> *)orderedNodes {
    NSMutableArray *nodes = [NSMutableArray arrayWithObject:self.eqUnit];
    if (self.reverbUnit) {
        [nodes addObject:self.reverbUnit];
    } else if (self.reverbFallbackUnit) {
        [nodes addObject:self.reverbFallbackUnit];
    }
    return nodes;
}

- (void)attachToEngine:(AVAudioEngine *)engine {
    if (!engine || self.attachedEngine == engine) {
        return;
    }
    for (AVAudioNode *node in [self orderedNodes]) {
        [engine attachNode:node];
    }
    self.attachedEngine = engine;
    [self installMeterTapIfNeeded:engine];
}

// Hosts that run their audio through AVAudioEngine have no other meter source:
// tap the main mixer (post-effect) and publish it for the HUD / panel meter.
- (void)installMeterTapIfNeeded:(AVAudioEngine *)engine {
    if (!engine || self.meterTapEngine == engine) {
        return;
    }
    AVAudioEngine *previous = self.meterTapEngine;
    if (previous) {
        @try {
            [previous.mainMixerNode removeTapOnBus:0];
        } @catch (__unused NSException *e) {
        }
    }
    self.meterTapEngine = engine;
    @try {
        [engine.mainMixerNode installTapOnBus:0
                                   bufferSize:1024
                                       format:nil
                                        block:^(AVAudioPCMBuffer *buffer,
                                                AVAudioTime *when) {
            if (!buffer || buffer.frameLength == 0 || !buffer.floatChannelData) {
                return;
            }
            if (buffer.format.commonFormat != AVAudioPCMFormatFloat32) {
                return;
            }
            AVAudioChannelCount channels = buffer.format.channelCount;
            float * const *data = buffer.floatChannelData;
            double sum = 0.0;
            for (AVAudioChannelCount c = 0; c < channels; c++) {
                const float *p = data[c];
                if (!p) continue;
                for (AVAudioFrameCount i = 0; i < buffer.frameLength; i++) {
                    float v = p[i];
                    sum += (double)v * v;
                }
            }
            double count = (double)buffer.frameLength * (double)channels;
            float rms = count > 0.0 ? (float)sqrt(sum / count) : 0.0f;
            SFMeterPublish(rms, rms);
        }];
    } @catch (__unused NSException *e) {
    }
}

- (void)connectSource:(AVAudioNode *)source
              toMixer:(AVAudioNode *)mixer
               engine:(AVAudioEngine *)engine
               format:(AVAudioFormat *)format {
    [self attachToEngine:engine];

    NSArray<AVAudioNode *> *nodes = [self orderedNodes];
    AVAudioNode *previous = source;
    AVAudioFormat *firstFormat = format;
    for (AVAudioNode *node in nodes) {
        [engine connect:previous to:node format:firstFormat];
        previous = node;
        firstFormat = nil;
    }
    [engine connect:previous to:mixer format:nil];

    if (format) {
        self.sampleRate = format.sampleRate;
    }
    [self applySettings];
}

#pragma mark - Parameter application

- (AudioUnit)unitForNode:(AVAudioNode *)node {
    if ([node isKindOfClass:[AVAudioUnit class]]) {
        return ((AVAudioUnit *)node).audioUnit;
    }
    return NULL;
}

- (void)setParameter:(AudioUnitParameterID)pid
                 on:(AudioUnit)unit
              value:(AudioUnitParameterValue)value {
    if (!unit) {
        return;
    }
    AudioUnitSetParameter(unit, pid, kAudioUnitScope_Global, 0, value, 0);
}

- (void)applySettings {
    SFEffectSettings *s = [SFEffectSettings sharedSettings];

    BOOL eqEnabled = [s effectiveEQEnabled];
    AudioUnit eq = self.eqUnit.audioUnit;
    for (NSUInteger i = 0; i < 10; i++) {
        [self setParameter:SFNBandEQBypassBand + (AudioUnitParameterID)i on:eq value:0.0f];
        [self setParameter:SFNBandEQFilterType + (AudioUnitParameterID)i on:eq value:0.0f];
        [self setParameter:SFNBandEQFrequency + (AudioUnitParameterID)i on:eq
                     value:kSFEQBandFrequencies[i]];
        [self setParameter:SFNBandEQGain + (AudioUnitParameterID)i on:eq
                     value:eqEnabled ? [s effectiveEQGainAtIndex:i] : 0.0f];
        [self setParameter:SFNBandEQBandwidth + (AudioUnitParameterID)i on:eq value:2.0f];
    }
    [self setParameter:SFNBandEQGlobalGain on:eq
                 value:eqEnabled ? [s effectiveEQGlobalGain] : 0.0f];

    float reverbValues[6] = {0};
    BOOL reverbEnabled = NO;
    [s getEffectiveReverbValues:reverbValues enabled:&reverbEnabled];
    if (self.reverbUnit) {
        AudioUnit unit = self.reverbUnit.audioUnit;
        if (reverbEnabled) {
            [self setParameter:SFReverb2DryWetMix on:unit value:reverbValues[0]];
            [self setParameter:SFReverb2Gain on:unit value:reverbValues[1]];
            [self setParameter:SFReverb2MinDelayTime on:unit value:reverbValues[2]];
            [self setParameter:SFReverb2MaxDelayTime on:unit value:reverbValues[3]];
            [self setParameter:SFReverb2DecayTimeAt0Hz on:unit value:reverbValues[4]];
            [self setParameter:SFReverb2DecayTimeAtNyquist on:unit value:reverbValues[5]];
        } else {
            [self setParameter:SFReverb2DryWetMix on:unit value:0.0f];
        }
    } else if (self.reverbFallbackUnit) {
        self.reverbFallbackUnit.wetDryMix = reverbEnabled ? reverbValues[0] : 0.0f;
    }
}

@end
