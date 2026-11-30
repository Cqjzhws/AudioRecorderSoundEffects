//
//  SFEffectPanel.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPanel.h"
#import "SFTheme.h"
#import "SFEffectChain.h"
#import "SFEffectSettings.h"
#import "SFAudioQueueProcessor.h"

@interface SFEffectPanel ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *titleIconView;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) UISwitch *applySwitch;
@property (nonatomic, strong) UILabel *applyLabel;
@property (nonatomic, strong) UILabel *applyStatusLabel;
@property (nonatomic, strong) NSTimer *applyStatusTimer;
@property (nonatomic, strong) UIView *footerView;
@property (nonatomic, strong) UIView *footerSeparator;
@property (nonatomic, assign) CGFloat panelHeight;
@property (nonatomic, strong) NSDictionary *snapshot;
@property (nonatomic, strong) UIButton *enableButton;
@property (nonatomic, assign) SFEffectType enableType;
@property (nonatomic, assign) CGFloat contentTopInset;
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


    }
    return self;
}

- (CGRect)contentRect {
    CGFloat top = 30.0 + self.contentTopInset;
    return CGRectMake(0, top, self.bounds.size.width,
                      self.bounds.size.height - 100.0 - self.contentTopInset);
}

- (void)addEnableToggleForType:(SFEffectType)type {
    self.enableType = type;
    self.contentTopInset = 26.0;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    button.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    button.layer.cornerRadius = 6.0;
    button.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
    button.layer.borderColor = [SFTheme panelBorder].CGColor;
    [button addTarget:self action:@selector(enableToggleTapped)
     forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:button];
    self.enableButton = button;
    [self refreshEnableToggle];
}

- (void)refreshEnableToggle {
    if (!self.enableButton) return;
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    BOOL on = [settings isEnabledForType:self.enableType];
    NSString *title = [NSString stringWithFormat:@"启用 · %@", on ? @"开" : @"关"];
    [self.enableButton setTitle:title forState:UIControlStateNormal];
    [self.enableButton setTitleColor:(on ? [SFTheme accentColor]
                                        : [UIColor colorWithWhite:0.6 alpha:1.0])
                            forState:UIControlStateNormal];
    for (UIView *view in self.subviews) {
        NSString *name = NSStringFromClass([view class]);
        if ([name containsString:@"VerticalSlider"] ||
            [view isKindOfClass:[UISlider class]]) {
            view.alpha = on ? 1.0 : 0.45;
        }
    }
}

- (void)enableToggleTapped {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    BOOL on = ![settings isEnabledForType:self.enableType];
    [settings setEnabled:on forType:self.enableType];
    [settings save];
    // The toggle takes effect immediately, so refresh the panel's cancel
    // snapshot too: leaving via 取消 must not silently turn the effect back on.
    self.snapshot = [settings snapshot];
    [self refreshEnableToggle];
    [SFEffectChain applyAllSettings];
}

- (void)setTitleSymbol:(NSString *)symbolName color:(UIColor *)color {
    if (@available(iOS 13.0, *)) {
        UIImage *image = [UIImage systemImageNamed:symbolName];
        if (!image) {
            return;
        }
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:13.0
                                                            weight:UIImageSymbolWeightSemibold];
        self.titleIconView = [[UIImageView alloc] initWithImage:
                              [image imageWithConfiguration:configuration]];
        self.titleIconView.tintColor = color;
        self.titleIconView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:self.titleIconView];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.titleLabel.frame = CGRectMake(12, 9, self.bounds.size.width - 24, 18);
    self.titleIconView.frame = CGRectMake(16, 10, 16, 16);
    CGFloat footerTop = self.bounds.size.height - 74.0;
    self.footerView.frame = CGRectMake(0, footerTop, self.bounds.size.width, 74.0);
    self.footerSeparator.frame = CGRectMake(0, footerTop, self.bounds.size.width, 0.5);
    CGFloat buttonY = self.bounds.size.height - 38.0;
    self.cancelButton.frame = CGRectMake(20, buttonY, 100, 32);
    self.applyButton.frame = CGRectMake(self.bounds.size.width - 120, buttonY, 100, 32);
    CGFloat switchY = self.bounds.size.height - 70.0;
    self.applyLabel.frame = CGRectMake(12, switchY + 3, 64, 18);
    self.applySwitch.center = CGPointMake(100, switchY + 15);
    self.applyStatusLabel.frame = CGRectMake(132, switchY + 1,
                                             self.bounds.size.width - 144, 28);
    self.applyStatusLabel.numberOfLines = 2;
    self.applyStatusLabel.font = [UIFont systemFontOfSize:8.5 weight:UIFontWeightMedium];
    if (self.enableButton) {
        self.enableButton.frame = CGRectMake(14, 32, 118, 24);
    }
    [self layoutContent];
    [self refreshEnableToggle];
}

- (void)layoutContent {
    // override
}

- (void)applySwitchChanged:(UISwitch *)sender {
    [SFEffectSettings sharedSettings].applyToPlayback = sender.isOn;
    [[SFEffectSettings sharedSettings] save];
    [SFEffectChain applyAllSettings];
    [self updateApplyStatus];
}

- (void)updateApplyStatus {
    NSString *status = [SFAudioQueueProcessor realtimeStatusText];
    self.applyStatusLabel.text = status;
    if ([status hasPrefix:@"已停用"]) {
        self.applyStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.45 blue:0.4 alpha:1.0];
    } else if ([status hasPrefix:@"打开"]) {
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
    [[SFEffectSettings sharedSettings] save];
    [SFEffectChain applyAllSettings];
}

- (void)markEffectEdited:(SFEffectType)type {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    // Editing a slider must not silently re-enable an effect the user turned
    // off from its own toggle.
    if (type != SFEffectTypeReverb && type != SFEffectTypeDelay &&
        type != SFEffectTypePitch) {
        [settings setEnabled:YES forType:type];
    }
    [settings save];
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
