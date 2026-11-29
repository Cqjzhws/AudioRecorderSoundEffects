//
//  SFEffectsMenu.m
//  AudioRecorderSoundEffects
//

#import "SFEffectsMenu.h"
#import "SFEffectPresenter.h"
#import "SFEffectSettings.h"
#import "SFEffectChain.h"
#import "SFOverlayManager.h"
#import "SFTheme.h"
#import "SFLog.h"
#import "SFAuditionEngine.h"
#import "SFAudioQueueProcessor.h"

@interface SFEffectsMenuView : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *card;
@property (nonatomic, copy) NSArray<NSString *> *titles;
@property (nonatomic, copy) void (^onSelect)(NSUInteger index);
@property (nonatomic, strong) NSMutableArray<UIButton *> *itemButtons;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *feedbackLabel;
@property (nonatomic, strong) UILabel *applyValueLabel;
@property (nonatomic, copy) NSString *(^statusProvider)(void);
@property (nonatomic, strong) NSTimer *statusTimer;
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles;
- (void)updateStatusText:(NSString *)text;
- (void)showFeedback:(NSString *)text;
- (void)setApplyOn:(BOOL)on;
- (void)startStatusTimer;
@end

static __weak SFEffectsMenuView *SFVisibleEffectsMenu;

@implementation SFEffectsMenuView

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _titles = [titles copy];
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backgroundTapped:)];
        tap.delegate = self;
        [self addGestureRecognizer:tap];

        _card = [[UIView alloc] initWithFrame:CGRectZero];
        _card.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
        _card.layer.cornerRadius = 14.0;
        _card.layer.masksToBounds = YES;
        _card.layer.borderWidth = 0.5;
        _card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
        [self addSubview:_card];

        UILabel *header = [[UILabel alloc] initWithFrame:CGRectZero];
        header.text = @"音效";
        header.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        header.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        header.textAlignment = NSTextAlignmentCenter;
        header.tag = 100;
        [_card addSubview:header];

        _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLabel.tag = 101;
        _statusLabel.numberOfLines = 3;
        _statusLabel.font = [UIFont systemFontOfSize:9.5];
        _statusLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
        _statusLabel.textAlignment = NSTextAlignmentLeft;
        [_card addSubview:_statusLabel];

        _feedbackLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _feedbackLabel.tag = 102;
        _feedbackLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
        _feedbackLabel.textColor = [SFTheme accentColor];
        _feedbackLabel.textAlignment = NSTextAlignmentRight;
        _feedbackLabel.alpha = 0.0;
        [_card addSubview:_feedbackLabel];

        _itemButtons = [NSMutableArray array];
        for (NSUInteger i = 0; i < _titles.count; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = (NSInteger)i;
            [button setTitle:_titles[i] forState:UIControlStateNormal];
            [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            button.titleLabel.font = [UIFont systemFontOfSize:16.0];
            [button addTarget:self
                       action:@selector(itemTapped:)
             forControlEvents:UIControlEventTouchUpInside];
            if (i == 0) {
                button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
                _applyValueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
                _applyValueLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
                _applyValueLabel.textColor = [SFTheme accentColor];
                _applyValueLabel.textAlignment = NSTextAlignmentRight;
                _applyValueLabel.userInteractionEnabled = NO;
                _applyValueLabel.text = @"关";
                [button addSubview:_applyValueLabel];
            }
            [_card addSubview:button];
            [_itemButtons addObject:button];
        }

        _cancelButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_cancelButton setTitle:@"取消" forState:UIControlStateNormal];
        [_cancelButton setTitleColor:[SFTheme accentColor] forState:UIControlStateNormal];
        _cancelButton.titleLabel.font = [UIFont systemFontOfSize:16.0];
        [_cancelButton addTarget:self
                          action:@selector(cancelTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:_cancelButton];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat headerHeight = 40.0;
    CGFloat statusHeight = 56.0;
    CGFloat itemHeight = 44.0;
    CGFloat cancelHeight = 44.0;
    CGFloat cardWidth = MIN(320.0, self.bounds.size.width - 44.0);
    CGFloat cardHeight = headerHeight + statusHeight + itemHeight * self.titles.count + cancelHeight;
    self.card.frame = CGRectMake((self.bounds.size.width - cardWidth) / 2.0,
                                 (self.bounds.size.height - cardHeight) / 2.0,
                                 cardWidth, cardHeight);

    UIView *header = [self.card viewWithTag:100];
    header.frame = CGRectMake(0, 0, cardWidth, headerHeight);
    self.statusLabel.frame = CGRectMake(14, headerHeight, cardWidth - 28, statusHeight - 16);
    self.feedbackLabel.frame = CGRectMake(cardWidth - 160, headerHeight + statusHeight - 18,
                                          146, 14);

    for (NSUInteger i = 0; i < self.itemButtons.count; i++) {
        UIButton *button = self.itemButtons[i];
        button.frame = CGRectMake(0, headerHeight + statusHeight + itemHeight * i,
                                  cardWidth, itemHeight);
    }
    if (self.itemButtons.count > 0 && self.applyValueLabel) {
        self.applyValueLabel.frame = CGRectMake(0, 0, cardWidth - 16, itemHeight);
    }
    self.cancelButton.frame = CGRectMake(0, headerHeight + statusHeight +
                                         itemHeight * self.titles.count,
                                         cardWidth, cancelHeight);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:self.card];
}

- (void)backgroundTapped:(__unused UITapGestureRecognizer *)recognizer {
    [SFOverlayManager close];
}

- (void)itemTapped:(UIButton *)sender {
    NSUInteger index = (NSUInteger)sender.tag;
    if (self.onSelect) {
        self.onSelect(index);
    } else {
        [SFOverlayManager close];
    }
}

- (void)cancelTapped {
    [SFOverlayManager close];
}

- (void)updateStatusText:(NSString *)text {
    self.statusLabel.text = text;
}

- (void)setApplyOn:(BOOL)on {
    self.applyValueLabel.text = on ? @"开" : @"关";
}

- (void)startStatusTimer {
    [self.statusTimer invalidate];
    self.statusTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                        target:self
                                                      selector:@selector(refreshStatus)
                                                      userInfo:nil
                                                       repeats:YES];
}

- (void)refreshStatus {
    if (self.statusProvider) {
        self.statusLabel.text = self.statusProvider();
    }
}

- (void)removeFromSuperview {
    [self.statusTimer invalidate];
    self.statusTimer = nil;
    [super removeFromSuperview];
}

- (void)dealloc {
    [self.statusTimer invalidate];
}

- (void)showFeedback:(NSString *)text {
    self.feedbackLabel.text = text;
    self.feedbackLabel.alpha = 1.0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(hideFeedback)
                                               object:nil];
    [self performSelector:@selector(hideFeedback) withObject:nil afterDelay:1.4];
}

- (void)hideFeedback {
    [UIView animateWithDuration:0.2 animations:^{
        self.feedbackLabel.alpha = 0.0;
    }];
}

@end

@implementation SFEffectsMenu

+ (NSString *)statusText {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    SFAuditionEngine *audition = [SFAuditionEngine sharedEngine];
    return [NSString stringWithFormat:@"应用到播放：%@    试听：%@\n静音：%@   淡入：%@   淡出：%@\n当前预设：%@",
            [SFAudioQueueProcessor realtimeStatusText],
            audition.isPlaying ? @"播放中" : @"停止",
            audition.muted ? @"开" : @"关",
            audition.fadeInApplied ? @"已应用" : @"未应用",
            audition.fadeOutApplied ? @"已应用" : @"未应用",
            settings.eqPresetName ?: @"Flat"];
}

+ (void)presentFromViewController:(__unused UIViewController *)viewController
               bufferEditHandler:(SFBufferEditHandler)bufferEditHandler {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentFromViewController:nil bufferEditHandler:bufferEditHandler];
        });
        return;
    }

    SFLog(@"effects menu build v3.7-1130 open");
    __block SFEffectsMenuView *menu = nil;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<void (^)(void)> *actions = [NSMutableArray array];

    [titles addObject:@"应用到播放"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        settings.applyToPlayback = !settings.applyToPlayback;
        [SFEffectChain applyAllSettings];
        BOOL on = settings.applyToPlayback;
        [menu setApplyOn:on];
        [menu showFeedback:(on ? @"应用到播放：开" : @"应用到播放：关")];
        [menu updateStatusText:[self statusText]];
    }];

    [titles addObject:@"试听（播放/暂停）"];
    [actions addObject:^{
        [[SFAuditionEngine sharedEngine] togglePlayback];
        [menu showFeedback:([[SFAuditionEngine sharedEngine] isPlaying] ? @"试听：播放" : @"试听：暂停")];
        [menu updateStatusText:[self statusText]];
    }];
    [titles addObject:@"重置试听"];
    [actions addObject:^{
        [[SFAuditionEngine sharedEngine] resetAuditionBuffer];
        [menu showFeedback:@"试听已重置"];
        [menu updateStatusText:[self statusText]];
    }];

    if (bufferEditHandler) {
        [titles addObject:@"淡入"];
        [actions addObject:^{
            bufferEditHandler(SFBufferEditFadeIn);
            [menu showFeedback:@"已应用：淡入"];
            [menu updateStatusText:[self statusText]];
        }];
        [titles addObject:@"淡出"];
        [actions addObject:^{
            bufferEditHandler(SFBufferEditFadeOut);
            [menu showFeedback:@"已应用：淡出"];
            [menu updateStatusText:[self statusText]];
        }];
    }

    [titles addObject:@"参数均衡器"];
    [actions addObject:^{
        [SFEffectPresenter presentEffect:SFEffectTypeEQ fromViewController:nil];
    }];

    if (bufferEditHandler) {
        [titles addObject:@"静音"];
        [actions addObject:^{
            bufferEditHandler(SFBufferEditMute);
            [menu showFeedback:@"已应用：静音"];
            [menu updateStatusText:[self statusText]];
        }];
    }

    [titles addObject:@"混响"];
    [actions addObject:^{
        [SFEffectPresenter presentEffect:SFEffectTypeReverb fromViewController:nil];
    }];
    [titles addObject:@"延迟"];
    [actions addObject:^{
        [SFEffectPresenter presentEffect:SFEffectTypeDelay fromViewController:nil];
    }];
    [titles addObject:@"变调"];
    [actions addObject:^{
        [SFEffectPresenter presentEffect:SFEffectTypePitch fromViewController:nil];
    }];

    if (bufferEditHandler) {
        [titles addObject:@"插入静音"];
        [actions addObject:^{
            bufferEditHandler(SFBufferEditInsertSilence);
            [menu showFeedback:@"已应用：插入静音"];
            [menu updateStatusText:[self statusText]];
        }];
    }

    menu = [[SFEffectsMenuView alloc] initWithTitles:titles];
    SFVisibleEffectsMenu = menu;
    [menu setApplyOn:[SFEffectSettings sharedSettings].applyToPlayback];
    menu.statusProvider = ^NSString *{
        return [SFEffectsMenu statusText];
    };
    [menu updateStatusText:[self statusText]];
    [menu startStatusTimer];
    SFLog(@"effects menu item count=%lu first=%@ all=%@", (unsigned long)titles.count,
          titles.firstObject, titles);
    menu.onSelect = ^(NSUInteger index) {
        if (index < actions.count) {
            actions[index]();
        } else {
            [SFOverlayManager close];
        }
    };
    [SFOverlayManager showContentView:menu];
    SFLog(@"effects menu attached titles=%@ status=%@", titles, [self statusText]);
}

+ (void)toggleWithBufferEditHandler:(SFBufferEditHandler)bufferEditHandler {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self toggleWithBufferEditHandler:bufferEditHandler];
        });
        return;
    }
    if ([SFOverlayManager isOpen]) {
        SFVisibleEffectsMenu = nil;
        [SFOverlayManager close];
        return;
    }
    [self presentFromViewController:nil bufferEditHandler:bufferEditHandler];
}

+ (BOOL)isMenuOpen {
    return SFVisibleEffectsMenu != nil;
}

@end
