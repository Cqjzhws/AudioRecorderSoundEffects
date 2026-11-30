//
//  SFEffectChain.m
//  AudioRecorderSoundEffects
//

#import "SFEffectChain.h"
#import "SFAudioQueueProcessor.h"
#import "SFAVPlayerProcessor.h"
#import "SFDouyinProcessor.h"
#import <AudioToolbox/AudioToolbox.h>

// AUNBandEQ parameter ids (same values used by EQView / FreqSlider).
enum {
    SFNBandEQGlobalGain = 0,
    SFNBandEQBypassBand = 1000,
    SFNBandEQFilterType = 2000,
    SFNBandEQFrequency  = 3000,
    SFNBandEQGain       = 4000,
    SFNBandEQBandwidth  = 5000
};

// Reverb2 parameter ids (used directly as ReverbSlider valueIDs 0..5).
enum {
    SFReverb2DryWetMix = 0,
    SFReverb2Gain = 1,
    SFReverb2MinDelayTime = 2,
    SFReverb2MaxDelayTime = 3,
    SFReverb2DecayTimeAt0Hz = 4,
    SFReverb2DecayTimeAtNyquist = 5,
    SFReverb2RandomizeReflections = 6,
    SFReverb2FilterFrequency = 7,
    SFReverb2FilterBandwidth = 8,
    SFReverb2FilterGain = 9
};

// Delay parameter ids (DelaySlider valueIDs 0..3).
enum {
    SFDelayDryWetMix = 0,
    SFDelayDelayTime = 1,
    SFDelayFeedback = 2,
    SFDelayLowPassCutoff = 3
};

// NewTimePitch pitch parameter id.
enum { SFNewTimePitchPitch = 1 };

@interface SFEffectChain ()
@property (nonatomic, readwrite) AVAudioUnitEQ *eqUnit;
@property (nonatomic, readwrite) AVAudioUnitTimePitch *pitchUnit;
@property (nonatomic, readwrite) AVAudioUnitEffect *reverbUnit;
@property (nonatomic, readwrite) AVAudioUnitReverb *reverbFallbackUnit;
@property (nonatomic, readwrite) AVAudioUnitEffect *delayUnit;
@property (nonatomic, readwrite) AVAudioUnitDelay *delayFallbackUnit;
@property (nonatomic, weak, readwrite) AVAudioEngine *attachedEngine;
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
    // EQ: AUNBandEQ with the 10 bands and the initialization values used by
    // setupUnitWithType:subtype: in the original app.
    self.eqUnit = [[AVAudioUnitEQ alloc] initWithNumberOfBands:10];
    // Use AudioUnitSetParameter (as the original does) instead of the
    // AVAudioUnitEQ property setters: 32k/64k Hz are above Nyquist at 44.1 kHz
    // and some iOS versions throw from the properties for out-of-range values.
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

    // Pitch: NewTimePitch.
    self.pitchUnit = [[AVAudioUnitTimePitch alloc] init];
    self.pitchUnit.pitch = 0.0f;

    // Reverb2 / Delay are instantiated from their AudioComponent descriptions so
    // the exact Apple units used by AudioRecorder are used here as well.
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

    AudioComponentDescription delayDesc = {
        .componentType = kAudioUnitType_Effect,
        .componentSubType = 'dely',
        .componentManufacturer = 'appl',
        .componentFlags = 0,
        .componentFlagsMask = 0
    };
    @try {
        self.delayUnit = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:delayDesc];
    } @catch (__unused NSException *e) {
        self.delayUnit = nil;
    }
    if (!self.delayUnit) {
        self.delayFallbackUnit = [[AVAudioUnitDelay alloc] init];
        self.delayFallbackUnit.wetDryMix = 0.0f;
    }
}

- (NSArray<AVAudioNode *> *)orderedNodes {
    NSMutableArray *nodes = [NSMutableArray arrayWithObject:self.eqUnit];
    [nodes addObject:self.pitchUnit];
    if (self.reverbUnit) {
        [nodes addObject:self.reverbUnit];
    } else if (self.reverbFallbackUnit) {
        [nodes addObject:self.reverbFallbackUnit];
    }
    if (self.delayUnit) {
        [nodes addObject:self.delayUnit];
    } else if (self.delayFallbackUnit) {
        [nodes addObject:self.delayFallbackUnit];
    }
    return nodes;
}

- (AVAudioNode *)reverbNode {
    return self.reverbUnit ?: self.reverbFallbackUnit;
}

- (AVAudioNode *)delayNode {
    return self.delayUnit ?: self.delayFallbackUnit;
}

- (void)attachToEngine:(AVAudioEngine *)engine {
    if (!engine || self.attachedEngine == engine) {
        return;
    }
    for (AVAudioNode *node in [self orderedNodes]) {
        [engine attachNode:node];
    }
    self.attachedEngine = engine;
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
        firstFormat = nil; // let the engine negotiate between effect nodes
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

    // EQ (section-aware: standard 10-band, Tesla 5-band groups, iPhone curves)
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

    // Pitch (always the standard setting)
    self.pitchUnit.pitch = s.pitchEnabled ? s.pitchCents : 0.0f;

    // Reverb2 (section-aware: Tesla immersion / iPhone 平衡音)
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

    // Delay (always the standard setting except in the iPhone section)
    float delayValues[4] = {0};
    BOOL delayEnabled = NO;
    [s getEffectiveDelayValues:delayValues enabled:&delayEnabled];
    if (self.delayUnit) {
        AudioUnit unit = self.delayUnit.audioUnit;
        if (delayEnabled) {
            [self setParameter:SFDelayDryWetMix on:unit value:delayValues[0]];
            [self setParameter:SFDelayDelayTime on:unit value:delayValues[1]];
            [self setParameter:SFDelayFeedback on:unit value:delayValues[2]];
            [self setParameter:SFDelayLowPassCutoff on:unit value:delayValues[3]];
        } else {
            [self setParameter:SFDelayDryWetMix on:unit value:0.0f];
        }
    } else if (self.delayFallbackUnit) {
        self.delayFallbackUnit.wetDryMix = delayEnabled ? delayValues[0] : 0.0f;
    }
}

#pragma mark - Reverb presets

- (NSArray<NSString *> *)reverbPresetNames {
    NSMutableArray *names = [NSMutableArray array];
    if (!self.reverbUnit) {
        return names;
    }
    CFArrayRef presets = NULL;
    UInt32 size = sizeof(presets);
    OSStatus status = AudioUnitGetProperty(self.reverbUnit.audioUnit,
                                           kAudioUnitProperty_FactoryPresets,
                                           kAudioUnitScope_Global, 0,
                                           &presets, &size);
    if (status != noErr || presets == NULL) {
        return names;
    }
    CFIndex count = CFArrayGetCount(presets);
    for (CFIndex i = 0; i < count; i++) {
        const AUPreset *preset = (const AUPreset *)CFArrayGetValueAtIndex(presets, i);
        if (preset && preset->presetName) {
            [names addObject:(__bridge_transfer NSString *)CFStringCreateCopy(
                                 NULL, preset->presetName)];
        }
    }
    if (presets) {
        CFRelease(presets);
    }
    return names;
}

- (void)applyReverbPresetAtIndex:(NSInteger)index {
    if (!self.reverbUnit || index < 0) {
        return;
    }
    CFArrayRef presets = NULL;
    UInt32 size = sizeof(presets);
    OSStatus status = AudioUnitGetProperty(self.reverbUnit.audioUnit,
                                           kAudioUnitProperty_FactoryPresets,
                                           kAudioUnitScope_Global, 0,
                                           &presets, &size);
    if (status != noErr || presets == NULL) {
        return;
    }
    if (index < CFArrayGetCount(presets)) {
        const AUPreset *preset = (const AUPreset *)CFArrayGetValueAtIndex(presets, index);
        if (preset) {
            // The original uses kAudioUnitProperty_PresentPreset (0x24) here.
            AudioUnitSetProperty(self.reverbUnit.audioUnit,
                                 kAudioUnitProperty_PresentPreset,
                                 kAudioUnitScope_Global, 0,
                                 preset, sizeof(AUPreset));
        }
    }
    CFRelease(presets);
    [self reloadReverbValuesFromUnit];
}

- (void)reloadReverbValuesFromUnit {
    if (!self.reverbUnit) {
        return;
    }
    SFEffectSettings *s = [SFEffectSettings sharedSettings];
    AudioUnit unit = self.reverbUnit.audioUnit;
    for (AudioUnitParameterID pid = 0; pid < 6; pid++) {
        AudioUnitParameterValue value = 0;
        OSStatus status = AudioUnitGetParameter(unit, pid, kAudioUnitScope_Global, 0, &value);
        if (status == noErr) {
            [s setReverbValue:value atIndex:pid];
        }
    }
}

- (float)delayLowCutMaximum {
    return (float)(self.sampleRate / 2.0);
}

@end
