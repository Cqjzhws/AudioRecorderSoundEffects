//
//  SFEffectPanel.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPanel.h"
#import "SFTheme.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFAuditionEngine.h"
#import "SFAudioQueueProcessor.h"

@interface SFEffectPanel ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) UIButton *auditionButton;
@property (nonatomic, strong) UISwitch *applySwitch;
@property (nonatomic, strong) UILabel *applyLabel;
@property (nonatomic, strong) UILabel *applyStatusLabel;
@property (nonatomic, strong) NSTimer *applyStatusTimer;
@property (nonatomic, strong) UIView *footerView;
@property (nonatomic, strong) UIView *footerSeparator;
@property (nonatomic, assign) CGFloat panelHeight;
@property (nonatomic, strong) NSDictionary *snapshot;
@end

@implementation SFEffectPanel

- (instancetype)initWithTitle:(NSString *)title panelHeight:(CGFloat)panelHeight {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _panelHeight = panelHeight;
        _snapshot = [[SFEffectSettings sharedSettings] snapshot];

        self.backgroundColor = [SFTheme panelBackground];
        self.layer.cornerRadius = 14.0;
        self.layer.masksToBounds = YES;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [SFTheme panelBorder].CGColor;

        _footerView = [[UIView alloc] initWithFrame:CGRectZero];
        _footerView.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
        [self addSubview:_footerView];

        _footerSeparator = [[UIView alloc] initWithFrame:CGRectZero];
        _footerSeparator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        [self addSubview:_footerSeparator];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = title;
        _titleLabel.textColor = [SFTheme titleColor];
        _titleLabel.font = [SFTheme titleFont];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_titleLabel];

        _cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_cancelButton setTitle:@"取消" forState:UIControlStateNormal];
        [_cancelButton setTitleColor:[UIColor colorWithWhite:0.65 alpha:1.0]
                            forState:UIControlStateNormal];
        _cancelButton.titleLabel.font = [SFTheme buttonFont];
        _cancelButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [_cancelButton addTarget:self action:@selector(cancelTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_cancelButton];

        _applyButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_applyButton setTitle:@"应用" forState:UIControlStateNormal];
        [_applyButton setTitleColor:[SFTheme accentColor] forState:UIControlStateNormal];
        _applyButton.titleLabel.font = [SFTheme buttonFont];
        _applyButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [_applyButton addTarget:self action:@selector(applyTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_applyButton];

        _auditionButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_auditionButton setTitle:@"试听" forState:UIControlStateNormal];
        [_auditionButton setTitleColor:[SFTheme accentColor] forState:UIControlStateNormal];
        _auditionButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
        [_auditionButton addTarget:self action:@selector(auditionTapped)
                  forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_auditionButton];

    }
    return self;
}

- (CGRect)contentRect {
    return CGRectMake(0, 30.0, self.bounds.size.width, self.bounds.size.height - 100.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.titleLabel.frame = CGRectMake(12, 9, self.bounds.size.width - 24, 18);
    CGFloat footerTop = self.bounds.size.height - 74.0;
    self.footerView.frame = CGRectMake(0, footerTop, self.bounds.size.width, 74.0);
    self.footerSeparator.frame = CGRectMake(0, footerTop, self.bounds.size.width, 0.5);
    CGFloat buttonY = self.bounds.size.height - 38.0;
    self.cancelButton.frame = CGRectMake(20, buttonY, 100, 32);
    self.applyButton.frame = CGRectMake(self.bounds.size.width - 120, buttonY, 100, 32);
    self.auditionButton.frame = CGRectMake((self.bounds.size.width - 96) / 2.0, buttonY, 96, 32);
    CGFloat switchY = self.bounds.size.height - 70.0;
    self.applyLabel.frame = CGRectMake(self.bounds.size.width - 186, switchY + 4, 82, 18);
    self.applySwitch.center = CGPointMake(self.bounds.size.width - 82, switchY + 15);
    self.applyStatusLabel.frame = CGRectMake(self.bounds.size.width - 62, switchY + 4, 54, 18);
    [self updateAuditionTitle];
    [self layoutContent];
}

- (void)layoutContent {
    // override
}

- (void)updateAuditionTitle {
    BOOL playing = [[SFAuditionEngine sharedEngine] isPlaying];
    [self.auditionButton setTitle:(playing ? @"暂停试听" : @"试听")
                         forState:UIControlStateNormal];
}

- (void)auditionTapped {
    [[SFAuditionEngine sharedEngine] togglePlayback];
    [self updateAuditionTitle];
}

- (void)applySwitchChanged:(UISwitch *)sender {
    [SFEffectSettings sharedSettings].applyToPlayback = sender.isOn;
    [SFEffectChain applyAllSettings];
    [self updateApplyStatus];
}

- (void)updateApplyStatus {
    NSString *status = [SFAudioQueueProcessor realtimeStatusText];
    self.applyStatusLabel.text = status;
    if ([status isEqualToString:@"已停用"]) {
        self.applyStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.4 alpha:1.0];
    } else if ([status isEqualToString:@"打开"]) {
        self.applyStatusLabel.textColor = [UIColor colorWithRed:0.35 green:0.85 blue:0.5 alpha:1.0];
    } else {
        self.applyStatusLabel.textColor = [SFTheme accentColor];
    }
}

- (void)dealloc {
    [self.applyStatusTimer invalidate];
}


- (NSDictionary *)initialSnapshot {
    return self.snapshot;
}

- (void)restoreInitialSettings {
    [[SFEffectSettings sharedSettings] restoreSnapshot:self.snapshot];
    [SFEffectChain applyAllSettings];
}

- (void)markEffectEdited:(SFEffectType)type {
    [[SFEffectSettings sharedSettings] setEnabled:YES forType:type];
    [SFEffectChain applyAllSettings];
}

- (void)cancelTapped {
    [self restoreInitialSettings];
    if (self.onCancel) {
        self.onCancel();
    }
}

- (void)applyTapped {
    // Panels have already pushed every edit into the units for live preview;
    // "Apply" simply keeps the edited state enabled.
    if (self.onApply) {
        self.onApply();
    }
}

@end
