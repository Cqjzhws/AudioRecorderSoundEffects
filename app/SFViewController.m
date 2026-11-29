//
//  SFViewController.m
//  SoundEffects
//
//  Standalone host for the AudioRecorder 6.0.3 effect chain.
//

#import "SFViewController.h"
#import <AVFoundation/AVFoundation.h>
#import <string.h>
#import <AudioToolbox/AudioToolbox.h>
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFEffectsMenu.h"
#import "SFTheme.h"

@interface SFViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) AVAudioEngine *engine;
@property (nonatomic, strong) AVAudioPlayerNode *player;
@property (nonatomic, strong) AVAudioPCMBuffer *buffer;
@property (nonatomic, strong) AVAudioFormat *workingFormat;
@property (nonatomic, assign) BOOL loop;
@property (nonatomic, assign) BOOL effectsConnected;

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *fileLabel;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *importButton;
@property (nonatomic, strong) UIButton *effectsButton;
@property (nonatomic, strong) UILabel *hintLabel;
@end

@implementation SFViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.workingFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                          sampleRate:44100
                                                            channels:2
                                                         interleaved:NO];
    [self configureAudioSession];
    [self buildEngine];
    [self buildInterface];
    [self loadBundledDemo];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat topInset = self.view.safeAreaInsets.top;
    CGFloat bottomInset = self.view.safeAreaInsets.bottom;

    self.titleLabel.frame = CGRectMake(24, topInset + 24, size.width - 48, 36);
    self.fileLabel.frame = CGRectMake(24, topInset + 62, size.width - 48, 20);

    CGFloat centerY = CGRectGetMidY(self.view.bounds) - 10;
    self.playButton.frame = CGRectMake((size.width - 84) / 2.0, centerY - 42, 84, 84);

    CGFloat buttonWidth = (size.width - 72) / 2.0;
    self.importButton.frame = CGRectMake(24, CGRectGetMaxY(self.playButton.frame) + 40,
                                         buttonWidth, 46);
    self.effectsButton.frame = CGRectMake(CGRectGetMaxX(self.importButton.frame) + 24,
                                          self.importButton.frame.origin.y, buttonWidth, 46);

    self.hintLabel.frame = CGRectMake(24, size.height - bottomInset - 30,
                                      size.width - 48, 18);
}

- (void)configureAudioSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:nil];
    [session setActive:YES error:nil];
}

- (void)buildEngine {
    self.engine = [[AVAudioEngine alloc] init];
    self.player = [[AVAudioPlayerNode alloc] init];
    [self.engine attachNode:self.player];
    [[SFEffectChain sharedChain] attachToEngine:self.engine];
}

- (void)buildInterface {
    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.titleLabel.text = @"音效";
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.font = [UIFont systemFontOfSize:28 weight:UIFontWeightSemibold];
    [self.view addSubview:self.titleLabel];

    self.fileLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.fileLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.fileLabel.font = [UIFont systemFontOfSize:12];
    self.fileLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.view addSubview:self.fileLabel];

    self.playButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.playButton.backgroundColor = [SFTheme accentColor];
    self.playButton.layer.cornerRadius = 42.0;
    [self.playButton setTitle:@"播放" forState:UIControlStateNormal];
    [self.playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [self.playButton addTarget:self action:@selector(togglePlayback)
              forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.playButton];

    self.importButton = [self makeButtonWithTitle:@"选择音频"
                                           action:@selector(chooseAudio)];
    [self.view addSubview:self.importButton];

    self.effectsButton = [self makeButtonWithTitle:@"音效"
                                           action:@selector(showEffects)];
    [self.view addSubview:self.effectsButton];

    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.hintLabel.text = @"音效参数完整移植自 AudioRecorder 6.0.3";
    self.hintLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    self.hintLabel.font = [UIFont systemFontOfSize:11];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.hintLabel];
}

- (UIButton *)makeButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    button.layer.cornerRadius = 10.0;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

#pragma mark - Loading

- (void)loadBundledDemo {
    NSBundle *bundle = [NSBundle mainBundle];
    NSURL *url = [bundle URLForResource:@"AR_Beep" withExtension:@"caf"];
    if (!url) {
        url = [bundle URLForResource:@"AR_Beep" withExtension:@"caf" subdirectory:@"Sounds"];
    }
    if (!url) {
        url = [bundle URLForResource:@"AR_Beep" withExtension:@"caf" subdirectory:@"Resources"];
    }
    if (!url) {
        url = [bundle URLForResource:@"AR_Beep" withExtension:@"caf" subdirectory:@"Resources/Sounds"];
    }
    if (url) {
        [self loadAudioURL:url];
    }
}

- (void)chooseAudio {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.audio"]
                                                               inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.firstObject) {
        [self loadAudioURL:urls.firstObject];
    }
}

- (void)loadAudioURL:(NSURL *)url {
    NSError *error = nil;
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:&error];
    if (!file) {
        [self showMessage:[NSString stringWithFormat:@"无法读取音频：%@", error.localizedDescription]];
        return;
    }

    AVAudioPCMBuffer *buffer = [self convertFile:file error:&error];
    if (!buffer) {
        [self showMessage:[NSString stringWithFormat:@"无法转换音频：%@", error.localizedDescription]];
        return;
    }

    [self.player stop];
    self.buffer = buffer;
    self.fileLabel.text = url.lastPathComponent;

    if (!self.effectsConnected) {
        @try {
            [[SFEffectChain sharedChain] connectSource:self.player
                                               toMixer:self.engine.mainMixerNode
                                                engine:self.engine
                                                format:self.workingFormat];
        } @catch (NSException *exception) {
            [self showMessage:[NSString stringWithFormat:@"音效链连接失败：%@",
                               exception.reason]];
            return;
        }
        [self.engine prepare];
        NSError *startError = nil;
        if (![self.engine startAndReturnError:&startError]) {
            [self showMessage:[NSString stringWithFormat:@"音频引擎启动失败：%@",
                               startError.localizedDescription]];
            return;
        }
        self.effectsConnected = YES;
    }

    [self scheduleBufferFromFrame:0];
    [self.player play];
    [self updatePlayButton];
}

- (AVAudioPCMBuffer *)convertFile:(AVAudioFile *)file error:(NSError **)error {
    AVAudioFrameCount frames = (AVAudioFrameCount)MIN(file.length, (AVAudioFramePosition)UINT32_MAX);
    if (frames == 0) {
        return nil;
    }
    AVAudioPCMBuffer *source = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                            frameCapacity:frames];
    if (![file readIntoBuffer:source error:error]) {
        return nil;
    }
    if (source.frameLength == 0) {
        return nil;
    }

    AVAudioFormat *sourceFormat = file.processingFormat;
    if (sourceFormat.sampleRate == self.workingFormat.sampleRate &&
        sourceFormat.channelCount == self.workingFormat.channelCount &&
        sourceFormat.commonFormat == AVAudioPCMFormatFloat32) {
        return source;
    }

    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:sourceFormat
                                                                  toFormat:self.workingFormat];
    double ratio = self.workingFormat.sampleRate / sourceFormat.sampleRate;
    AVAudioFrameCount capacity = (AVAudioFrameCount)(source.frameLength * ratio) + 64;
    AVAudioPCMBuffer *output = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.workingFormat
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
        if (error) {
            *error = convertError;
        }
        return nil;
    }
    return output;
}

- (void)scheduleBufferFromFrame:(AVAudioFramePosition)frame {
    if (!self.buffer) {
        return;
    }
    [self.player stop];

    AVAudioPCMBuffer *buffer = self.buffer;
    AVAudioFramePosition start = MAX(0, MIN(frame, (AVAudioFramePosition)buffer.frameLength));
    AVAudioFrameCount remaining = (AVAudioFrameCount)(buffer.frameLength - start);

    if (start == 0) {
        [self schedule:buffer];
        return;
    }

    AVAudioPCMBuffer *tail = [[AVAudioPCMBuffer alloc] initWithPCMFormat:buffer.format
                                                          frameCapacity:remaining];
    tail.frameLength = remaining;
    UInt32 channels = buffer.format.channelCount;
    UInt32 bytesPerFrame = sizeof(float);
    for (UInt32 ch = 0; ch < channels; ch++) {
        memcpy(tail.floatChannelData[ch],
               buffer.floatChannelData[ch] + start,
               remaining * bytesPerFrame);
    }
    [self schedule:tail];
}

- (void)schedule:(AVAudioPCMBuffer *)buffer {
    __weak typeof(self) weakSelf = self;
    [self.player scheduleBuffer:buffer
              completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || !self.loop) {
                [self updatePlayButton];
                return;
            }
            if (self.player.isPlaying) {
                [self schedule:self.buffer];
            }
        });
    }];
}

- (void)togglePlayback {
    if (!self.buffer) {
        return;
    }
    if (self.player.isPlaying) {
        [self.player pause];
    } else {
        if (self.player.lastRenderTime == nil) {
            [self scheduleBufferFromFrame:0];
        }
        [self.player play];
    }
    [self updatePlayButton];
}

- (void)updatePlayButton {
    NSString *title = self.player.isPlaying ? @"暂停" : @"播放";
    [self.playButton setTitle:title forState:UIControlStateNormal];
}

#pragma mark - Effects

- (void)showEffects {
    __weak typeof(self) weakSelf = self;
    [SFEffectsMenu presentFromViewController:self
                           bufferEditHandler:^(SFBufferEdit edit) {
        [weakSelf applyBufferEdit:edit];
    }];
}

- (void)applyBufferEdit:(SFBufferEdit)edit {
    if (!self.buffer) {
        return;
    }
    BOOL wasPlaying = self.player.isPlaying;
    [self.player stop];

    UInt32 channels = self.buffer.format.channelCount;
    AVAudioFrameCount frames = self.buffer.frameLength;
    float * const *data = self.buffer.floatChannelData;
    AVAudioFrameCount fadeFrames = (AVAudioFrameCount)MIN((double)frames,
                                                         self.buffer.format.sampleRate);

    switch (edit) {
        case SFBufferEditFadeIn: {
            for (UInt32 ch = 0; ch < channels; ch++) {
                for (AVAudioFrameCount i = 0; i < fadeFrames; i++) {
                    data[ch][i] *= (float)i / (float)MAX(1, fadeFrames - 1);
                }
            }
            break;
        }
        case SFBufferEditFadeOut: {
            for (UInt32 ch = 0; ch < channels; ch++) {
                for (AVAudioFrameCount i = 0; i < fadeFrames; i++) {
                    AVAudioFrameCount index = frames - fadeFrames + i;
                    data[ch][index] *= 1.0f - (float)i / (float)MAX(1, fadeFrames - 1);
                }
            }
            break;
        }
        case SFBufferEditMute: {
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
            extended.frameLength = frames + silence;
            for (UInt32 ch = 0; ch < channels; ch++) {
                memcpy(extended.floatChannelData[ch], data[ch], frames * sizeof(float));
                memset(extended.floatChannelData[ch] + frames, 0, silence * sizeof(float));
            }
            self.buffer = extended;
            break;
        }
    }

    [self scheduleBufferFromFrame:0];
    if (wasPlaying) {
        [self.player play];
    }
    [self updatePlayButton];
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"音效"
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
