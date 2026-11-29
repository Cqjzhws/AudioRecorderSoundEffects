//
//  SFAuditionEngine.m
//  AudioRecorderSoundEffects
//

#import "SFAuditionEngine.h"
#import <AVFoundation/AVFoundation.h>
#import <string.h>
#import <math.h>
#import "SFAuditionAudio.h"
#import "SFEffectChain.h"

@interface SFAuditionEngine ()
@property (nonatomic, strong) AVAudioEngine *engine;
@property (nonatomic, strong) AVAudioPlayerNode *player;
@property (nonatomic, strong) SFEffectChain *chain;
@property (nonatomic, strong) AVAudioPCMBuffer *buffer;
@property (nonatomic, strong) AVAudioFormat *format;
@property (nonatomic, assign) BOOL prepared;
@property (nonatomic, assign) BOOL scheduled;
@property (nonatomic, readwrite) BOOL muted;
@property (nonatomic, readwrite) BOOL fadeInApplied;
@property (nonatomic, readwrite) BOOL fadeOutApplied;
@end

@implementation SFAuditionEngine

+ (instancetype)sharedEngine {
    static SFAuditionEngine *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[SFAuditionEngine alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                   sampleRate:44100
                                                     channels:2
                                                  interleaved:NO];
    }
    return self;
}

- (BOOL)prepare {
    if (self.prepared) {
        return YES;
    }

    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:nil];
    [session setActive:YES error:nil];

    self.engine = [[AVAudioEngine alloc] init];
    self.player = [[AVAudioPlayerNode alloc] init];
    [self.engine attachNode:self.player];

    self.buffer = [self loadTestBuffer];
    if (!self.buffer) {
        return NO;
    }

    self.chain = [[SFEffectChain alloc] init];

    @try {
        [self.chain connectSource:self.player
                          toMixer:self.engine.mainMixerNode
                           engine:self.engine
                           format:self.format];
    } @catch (__unused NSException *exception) {
        self.engine = nil;
        self.player = nil;
        self.chain = nil;
        self.buffer = nil;
        return NO;
    }

    [self.engine prepare];
    NSError *error = nil;
    if (![self.engine startAndReturnError:&error]) {
        self.engine = nil;
        self.player = nil;
        self.chain = nil;
        self.buffer = nil;
        return NO;
    }

    self.prepared = YES;
    return YES;
}

- (AVAudioPCMBuffer *)loadTestBuffer {
    NSData *data = [[NSData alloc] initWithBase64EncodedString:kSFAuditionAudioBase64
                                                       options:0];
    if (data.length > 0) {
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"SFAuditionTest.caf"];
        if ([data writeToFile:path atomically:YES]) {
            NSError *error = nil;
            AVAudioFile *file = [[AVAudioFile alloc] initForReading:[NSURL fileURLWithPath:path]
                                                             error:&error];
            if (file) {
                AVAudioPCMBuffer *converted = [self convertFile:file];
                if (converted && converted.frameLength > 0) {
                    return converted;
                }
            }
        }
    }
    return [self makeTestTone];
}

- (AVAudioPCMBuffer *)convertFile:(AVAudioFile *)file {
    AVAudioFrameCount frames = (AVAudioFrameCount)MIN(file.length, (AVAudioFramePosition)UINT32_MAX);
    if (frames == 0) {
        return nil;
    }
    AVAudioPCMBuffer *source = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                            frameCapacity:frames];
    NSError *readError = nil;
    if (![file readIntoBuffer:source error:&readError] || source.frameLength == 0) {
        return nil;
    }

    AVAudioFormat *sourceFormat = file.processingFormat;
    if (sourceFormat.sampleRate == self.format.sampleRate &&
        sourceFormat.channelCount == self.format.channelCount &&
        sourceFormat.commonFormat == AVAudioPCMFormatFloat32) {
        return source;
    }

    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:sourceFormat
                                                                  toFormat:self.format];
    double ratio = self.format.sampleRate / sourceFormat.sampleRate;
    AVAudioFrameCount capacity = (AVAudioFrameCount)(source.frameLength * ratio) + 64;
    AVAudioPCMBuffer *output = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.format
                                                            frameCapacity:capacity];
    __block BOOL provided = NO;
    NSError *convertError = nil;
    AVAudioConverterOutputStatus status =
        [converter convertToBuffer:output error:&convertError
                 withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets,
                                                               AVAudioConverterInputStatus *outStatus) {
            if (provided) {
                *outStatus = AVAudioConverterInputStatus_EndOfStream;
                return nil;
            }
            provided = YES;
            *outStatus = AVAudioConverterInputStatus_HaveData;
            return source;
        }];
    if (status == AVAudioConverterOutputStatus_Error) {
        return nil;
    }
    return output;
}

- (AVAudioPCMBuffer *)makeTestTone {
    AVAudioFrameCount frames = (AVAudioFrameCount)(self.format.sampleRate * 2.0);
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.format
                                                            frameCapacity:frames];
    if (!buffer) {
        return nil;
    }
    buffer.frameLength = frames;
    UInt32 channels = self.format.channelCount;
    double sampleRate = self.format.sampleRate;
    for (UInt32 ch = 0; ch < channels; ch++) {
        float *samples = buffer.floatChannelData[ch];
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            // 440 Hz test tone with slow amplitude modulation, only used if the
            // embedded CAF cannot be decoded.
            double modulation = 0.65 + 0.35 * sin(2.0 * M_PI * 2.0 * i / sampleRate);
            samples[i] = (float)(0.22 * modulation * sin(2.0 * M_PI * 440.0 * i / sampleRate));
        }
    }
    return buffer;
}

- (void)play {
    if (![self prepare]) {
        return;
    }
    if (!self.scheduled) {
        [self scheduleLoop];
    }
    [self.player play];
}

- (void)pause {
    if (self.player) {
        [self.player pause];
    }
}

- (void)togglePlayback {
    if (self.isPlaying) {
        [self pause];
    } else {
        [self play];
    }
}

- (BOOL)isPlaying {
    return self.player.isPlaying;
}

- (void)scheduleLoop {
    [self.player stop];
    self.scheduled = NO;
    if (!self.buffer) {
        return;
    }
    [self.player scheduleBuffer:self.buffer
                         atTime:nil
                        options:AVAudioPlayerNodeBufferLoops
              completionHandler:nil];
    self.scheduled = YES;
}

- (void)applyBufferEdit:(SFBufferEdit)edit {
    if (![self prepare] || !self.buffer) {
        return;
    }

    [self.player stop];
    self.scheduled = NO;

    UInt32 channels = self.buffer.format.channelCount;
    AVAudioFrameCount frames = self.buffer.frameLength;
    float * const *data = self.buffer.floatChannelData;
    AVAudioFrameCount fadeFrames = (AVAudioFrameCount)MIN((double)frames,
                                                         self.buffer.format.sampleRate);

    switch (edit) {
        case SFBufferEditFadeIn: {
            self.fadeInApplied = YES;
            for (UInt32 ch = 0; ch < channels; ch++) {
                for (AVAudioFrameCount i = 0; i < fadeFrames; i++) {
                    data[ch][i] *= (float)i / (float)MAX(1, fadeFrames - 1);
                }
            }
            break;
        }
        case SFBufferEditFadeOut: {
            self.fadeOutApplied = YES;
            for (UInt32 ch = 0; ch < channels; ch++) {
                for (AVAudioFrameCount i = 0; i < fadeFrames; i++) {
                    AVAudioFrameCount index = frames - fadeFrames + i;
                    data[ch][index] *= 1.0f - (float)i / (float)MAX(1, fadeFrames - 1);
                }
            }
            break;
        }
        case SFBufferEditMute: {
            self.muted = YES;
            for (UInt32 ch = 0; ch < channels; ch++) {
                memset(data[ch], 0, frames * sizeof(float));
            }
            break;
        }
        case SFBufferEditInsertSilence: {
            AVAudioFrameCount silence = (AVAudioFrameCount)self.buffer.format.sampleRate;
            AVAudioPCMBuffer *extended =
                [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.buffer.format
                                              frameCapacity:frames + silence];
            if (!extended) {
                break;
            }
            extended.frameLength = frames + silence;
            for (UInt32 ch = 0; ch < channels; ch++) {
                memcpy(extended.floatChannelData[ch], data[ch], frames * sizeof(float));
                memset(extended.floatChannelData[ch] + frames, 0, silence * sizeof(float));
            }
            self.buffer = extended;
            break;
        }
    }

    [self scheduleLoop];
    [self.player play];
}

- (void)resetAuditionBuffer {
    BOOL wasPlaying = self.player.isPlaying;
    [self.player stop];
    self.scheduled = NO;
    self.muted = NO;
    self.fadeInApplied = NO;
    self.fadeOutApplied = NO;
    AVAudioPCMBuffer *buffer = [self loadTestBuffer];
    if (buffer) {
        self.buffer = buffer;
    }
    [self scheduleLoop];
    if (wasPlaying) {
        [self.player play];
    }
}

@end
