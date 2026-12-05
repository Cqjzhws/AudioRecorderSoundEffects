//
//  SFEffectPanel.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPanel.h"
#import <QuartzCore/QuartzCore.h>
#import "SFTheme.h"
#import "SFEffectChain.h"

@interface SFEffectPanel ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *titleIconView;
@property (nonatomic, strong) UIView *headerAccessory;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) CAGradientLayer *sheenLayer;
@property (nonatomic, strong) CAGradientLayer *headerGlowLayer;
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
        self.layer.cornerRadius = 16.0;
        self.layer.masksToBounds = YES;
        self.layer.borderWidth = 0.6;
        self.layer.borderColor = [SFTheme panelBorder].CGColor;

        // Soft top sheen so the flat dark panel reads as a lit surface.
        _sheenLayer = [CAGradientLayer layer];
        _sheenLayer.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.055].CGColor,
                               (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
        _sheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _sheenLayer.endPoint = CGPointMake(0.5, 0.42);
        [self.layer insertSublayer:_sheenLayer atIndex:0];

        // Accent hairline under the title, fading out to the right.
        _headerGlowLayer = [CAGradientLayer layer];
        _headerGlowLayer.colors =
            @[(id)[[SFTheme accentColor] colorWithAlphaComponent:0.55].CGColor,
              (id)[[SFTheme accentColor] colorWithAlphaComponent:0.0].CGColor];
        _headerGlowLayer.startPoint = CGPointMake(0.0, 0.5);
        _headerGlowLayer.endPoint = CGPointMake(1.0, 0.5);
        [self.layer insertSublayer:_headerGlowLayer atIndex:1];

        _footerView = [[UIView alloc] initWithFrame:CGRectZero];
        _footerView.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1.0];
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
        [_cancelButton setTitleColor:[UIColor colorWithWhite:0.68 alpha:1.0]
                            forState:UIControlStateNormal];
        _cancelButton.titleLabel.font =
            [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        _cancelButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [_cancelButton addTarget:self action:@selector(cancelTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_cancelButton];

        _applyButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_applyButton setTitle:@"应用" forState:UIControlStateNormal];
        [_applyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _applyButton.titleLabel.font =
            [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _applyButton.backgroundColor = [SFTheme accentColor];
        _applyButton.layer.cornerRadius = 15.0;
        _applyButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        [_applyButton addTarget:self action:@selector(applyTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_applyButton];

        _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_closeButton setTitle:@"✕" forState:UIControlStateNormal];
        [_closeButton setTitleColor:[UIColor colorWithWhite:0.72 alpha:1.0]
                           forState:UIControlStateNormal];
        _closeButton.titleLabel.font =
            [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
        _closeButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
        _closeButton.layer.cornerRadius = 13.0;
        [_closeButton addTarget:self action:@selector(cancelTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_closeButton];
    }
    return self;
}

- (CGRect)contentRect {
    CGFloat top = 30.0;
    return CGRectMake(0, top, self.bounds.size.width,
                      self.bounds.size.height - 100.0);
}

- (void)setHeaderAccessoryView:(UIView *)view {
    [self.headerAccessory removeFromSuperview];
    self.headerAccessory = view;
    if (view) {
        [self addSubview:view];
        [self setNeedsLayout];
    }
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
    if (self.headerAccessory) {
        // Title row split into fixed zones so nothing overlaps:
        // [icon][title] .... [accessory] [close]
        self.titleLabel.textAlignment = NSTextAlignmentLeft;
        CGFloat titleX = self.titleIconView ? 38.0 : 16.0;
        CGFloat titleWidth =
            MIN(140.0, [self.titleLabel sizeThatFits:CGSizeMake(240.0, 18.0)].width);
        self.titleLabel.frame = CGRectMake(titleX, 9.0, titleWidth, 18.0);
        self.titleIconView.frame = CGRectMake(16, 10, 16, 16);
        self.sheenLayer.frame = CGRectMake(0, 0, self.bounds.size.width,
                                           MIN(150.0, self.bounds.size.height * 0.5));
        self.headerGlowLayer.frame = CGRectMake(0, 34.0, self.bounds.size.width, 0.7);
        self.closeButton.frame = CGRectMake(self.bounds.size.width - 38.0, 4.0,
                                            26.0, 26.0);
        CGFloat accessoryX = titleX + titleWidth + 12.0;
        CGFloat accessoryRight = self.bounds.size.width - 38.0 - 10.0;
        CGFloat accessoryWidth = MAX(70.0, accessoryRight - accessoryX);
        self.headerAccessory.frame = CGRectMake(accessoryX, 8.0,
                                                accessoryWidth, 20.0);
    } else {
        self.titleLabel.textAlignment = NSTextAlignmentCenter;
        self.titleLabel.frame = CGRectMake(12, 9, self.bounds.size.width - 24, 18);
        self.titleIconView.frame = CGRectMake(16, 10, 16, 16);
        self.sheenLayer.frame = CGRectMake(0, 0, self.bounds.size.width,
                                           MIN(150.0, self.bounds.size.height * 0.5));
        self.headerGlowLayer.frame = CGRectMake(0, 34.0, self.bounds.size.width, 0.7);
        self.closeButton.frame = CGRectMake(self.bounds.size.width - 38.0, 4.0,
                                            26.0, 26.0);
    }
    CGFloat footerTop = self.bounds.size.height - 74.0;
    self.footerView.frame = CGRectMake(0, footerTop, self.bounds.size.width, 74.0);
    self.footerSeparator.frame = CGRectMake(0, footerTop, self.bounds.size.width, 0.5);
    CGFloat buttonY = self.bounds.size.height - 40.0;
    self.cancelButton.frame = CGRectMake(20, buttonY, 100, 30);
    self.applyButton.frame = CGRectMake(self.bounds.size.width - 108, buttonY,
                                        88, 30);
    [self layoutContent];
}

- (void)layoutContent {
    // override
}

- (NSDictionary *)initialSnapshot {
    return self.snapshot;
}

- (void)restoreInitialSettings {
    [[SFEffectSettings sharedSettings] restoreSnapshot:self.snapshot];
    [[SFEffectSettings sharedSettings] save];
    [SFEffectChain applyAllSettings];
}

- (void)cancelTapped {
    [self restoreInitialSettings];
    if (self.onCancel) {
        self.onCancel();
    }
}

- (void)applyTapped {
    if (self.onApply) {
        self.onApply();
    }
}

@end
