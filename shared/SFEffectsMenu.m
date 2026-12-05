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
#import "SFMeterView.h"
#import "SFContactCard.h"
#import "SFLicense.h"
#import "SFHelp.h"
#import "SFSlider.h"

static NSString *SFMeterStyleName(NSInteger style) {    switch (style) {
        case 2: return @"霓虹脉冲";
        case 9: return @"幻彩细线";
        default: return @"经典电平条";
    }
}

@interface SFEffectsMenuView : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *card;
@property (nonatomic, copy) NSArray<NSString *> *titles;
@property (nonatomic, copy) void (^onSelect)(NSUInteger index);
@property (nonatomic, strong) NSMutableArray<UIButton *> *itemButtons;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, strong) UILabel *feedbackLabel;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UISwitch *> *rowSwitches;
@property (nonatomic, strong) UISlider *opacitySlider;
@property (nonatomic, strong) SFMeterView *meterView;
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles version:(NSString *)version;
- (void)showFeedback:(NSString *)text;
- (void)setApplyOn:(BOOL)on;
- (void)setHudOn:(BOOL)on;
- (void)setItemTitle:(NSString *)title atIndex:(NSUInteger)index;
- (void)showContactCard;
- (void)showActivation;
@end

static __weak SFEffectsMenuView *SFVisibleEffectsMenu;

@implementation SFEffectsMenuView

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles version:(NSString *)version {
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
        header.text = @"最强音效调试";
        header.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        header.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        header.textAlignment = NSTextAlignmentCenter;
        header.tag = 100;
        [_card addSubview:header];

        UILabel *versionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        versionLabel.text = [NSString stringWithFormat:@"%@ · 隔壁老王作品", version];
        versionLabel.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
        versionLabel.font = [UIFont systemFontOfSize:9.0];
        versionLabel.textAlignment = NSTextAlignmentCenter;
        versionLabel.tag = 103;
        [_card addSubview:versionLabel];

        _meterView = [[SFMeterView alloc] init];
        [_card addSubview:_meterView];

        _feedbackLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _feedbackLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
        _feedbackLabel.textColor = [SFTheme accentColor];
        _feedbackLabel.textAlignment = NSTextAlignmentRight;
        _feedbackLabel.alpha = 0.0;
        [_card addSubview:_feedbackLabel];

        UIButton *cardClose = [UIButton buttonWithType:UIButtonTypeSystem];
        cardClose.tag = 104;
        [cardClose setTitle:@"✕" forState:UIControlStateNormal];
        [cardClose setTitleColor:[UIColor colorWithWhite:0.62 alpha:1.0]
                        forState:UIControlStateNormal];
        cardClose.titleLabel.font =
            [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [cardClose addTarget:self
                      action:@selector(cancelTapped)
            forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:cardClose];

        _itemButtons = [NSMutableArray array];
        _rowSwitches = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < _titles.count; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = (NSInteger)i;
            [button setTitle:_titles[i] forState:UIControlStateNormal];
            [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            button.titleLabel.font = [UIFont systemFontOfSize:16.0];
            [button addTarget:self
                       action:@selector(itemTapped:)
             forControlEvents:UIControlEventTouchUpInside];
            NSString *symbol = [self symbolForTitle:_titles[i]];
            if (symbol) {
                UIImage *icon = [self iconForSymbol:symbol];
                if (icon) {
                    [button setImage:icon forState:UIControlStateNormal];
                    button.tintColor = [self colorForTitle:_titles[i]];
                    button.imageView.contentMode = UIViewContentModeScaleAspectFit;
                    button.titleEdgeInsets = UIEdgeInsetsMake(0, 8, 0, -8);
                }
            }
            button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
            if (i == 0 || [_titles[i] hasPrefix:@"悬浮动态条"]) {
                // Capsule toggle, no on/off text.
                UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
                toggle.onTintColor = [SFTheme accentColor];
                toggle.transform = CGAffineTransformMakeScale(0.82f, 0.82f);
                toggle.tag = (NSInteger)i;
                [toggle addTarget:self
                           action:@selector(rowSwitchChanged:)
                 forControlEvents:UIControlEventValueChanged];
                [button addSubview:toggle];
                _rowSwitches[@(i)] = toggle;
            }
            if ([_titles[i] hasPrefix:@"电平透明度"]) {
                UISlider *slider = [[SFSlider alloc] initWithFrame:CGRectZero];
                slider.minimumValue = 0.2f;
                slider.maximumValue = 1.0f;
                slider.value = [SFEffectSettings sharedSettings].hudOpacity;
                [slider addTarget:self
                           action:@selector(opacityChanged:)
                 forControlEvents:UIControlEventValueChanged];
                [button addSubview:slider];
                self.opacitySlider = slider;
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

- (NSString *)symbolForTitle:(NSString *)title {
    if ([title hasPrefix:@"应用到播放"]) return @"play.circle.fill";
    if ([title hasPrefix:@"悬浮动态条"]) return @"waveform.path.ecg";
    if ([title hasPrefix:@"座舱声场调校"]) return @"car.fill";
    if ([title hasPrefix:@"高级调音"]) return @"slider.horizontal.3";
    if ([title hasPrefix:@"电平样式"]) return @"waveform.path.ecg";
    if ([title hasPrefix:@"电平透明度"]) return @"circle.lefthalf.fill";
    if ([title hasPrefix:@"恢复默认"]) return @"arrow.counterclockwise";
    if ([title hasPrefix:@"联系我"]) return @"person.crop.circle.fill";
    if ([title hasPrefix:@"激活"]) return @"key.fill";
    if ([title hasPrefix:@"使用教程"]) return @"questionmark.circle.fill";
    return nil;
}

- (UIColor *)colorForTitle:(NSString *)title {
    if ([title hasPrefix:@"应用到播放"]) return [UIColor systemGreenColor];
    if ([title hasPrefix:@"悬浮动态条"]) return [UIColor systemTealColor];
    if ([title hasPrefix:@"座舱声场调校"]) return [UIColor systemRedColor];
    if ([title hasPrefix:@"高级调音"]) return [UIColor systemPurpleColor];
    if ([title hasPrefix:@"电平样式"]) return [UIColor systemPinkColor];
    if ([title hasPrefix:@"电平透明度"]) return [UIColor systemGrayColor];
    if ([title hasPrefix:@"恢复默认"]) return [UIColor systemGrayColor];
    if ([title hasPrefix:@"联系我"]) return [UIColor systemBlueColor];
    if ([title hasPrefix:@"激活"]) return [UIColor systemYellowColor];
    if ([title hasPrefix:@"使用教程"]) return [UIColor systemTealColor];
    return [UIColor colorWithWhite:0.7 alpha:1.0];
}

- (UIImage *)iconForSymbol:(NSString *)symbol {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:15.0
                                                            weight:UIImageSymbolWeightSemibold];
        return [UIImage systemImageNamed:symbol withConfiguration:configuration];
    }
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat headerHeight = 56.0;
    CGFloat meterHeight = 34.0;
    CGFloat cancelHeight = 44.0;
    CGFloat cardWidth = MIN(320.0, self.bounds.size.width - 44.0);
    CGFloat maxCardHeight = self.bounds.size.height - 40.0;
    CGFloat availableItems = maxCardHeight - headerHeight - meterHeight - cancelHeight;
    CGFloat itemHeight = MIN(48.0, MAX(38.0,
        availableItems / MAX(1.0, (CGFloat)self.titles.count)));
    CGFloat cardHeight = headerHeight + meterHeight +
                         itemHeight * self.titles.count + cancelHeight;
    self.card.frame = CGRectMake((self.bounds.size.width - cardWidth) / 2.0,
                                 (self.bounds.size.height - cardHeight) / 2.0,
                                 cardWidth, cardHeight);

    UIView *header = [self.card viewWithTag:100];
    header.frame = CGRectMake(0, 4, cardWidth, 20);
    UIView *versionLabel = [self.card viewWithTag:103];
    versionLabel.frame = CGRectMake(0, 24, cardWidth, 14);
    self.meterView.frame = CGRectMake(10.0, headerHeight,
                                      cardWidth - 20.0, meterHeight - 6.0);
    self.feedbackLabel.frame = CGRectMake(cardWidth - 160, headerHeight - 20, 146, 14);
    UIView *cardClose = [self.card viewWithTag:104];
    cardClose.frame = CGRectMake(cardWidth - 40.0, 4.0, 32.0, 24.0);

    for (NSUInteger i = 0; i < self.itemButtons.count; i++) {
        UIButton *button = self.itemButtons[i];
        button.frame = CGRectMake(0, headerHeight + meterHeight + itemHeight * i,
                                  cardWidth, itemHeight);
    }
    [self.rowSwitches enumerateKeysAndObjectsUsingBlock:
        ^(NSNumber *row, UISwitch *toggle, BOOL *stop) {
            (void)stop;
            if (row.integerValue < (NSInteger)self.itemButtons.count) {
                toggle.center = CGPointMake(cardWidth - 37.0, itemHeight * 0.5f);
            }
        }];
    if (self.opacitySlider) {
        for (NSUInteger i = 0; i < self.titles.count; i++) {
            if (![self.titles[i] hasPrefix:@"电平透明度"]) {
                continue;
            }
            UIButton *row = self.itemButtons[i];
            CGFloat sliderX = cardWidth * 0.40f;
            self.opacitySlider.frame = CGRectMake(sliderX,
                (itemHeight - 30.0) * 0.5f,
                cardWidth - sliderX - 16.0, 30.0);
            row.titleLabel.alpha = 0.9f;
            break;
        }
    }
    self.cancelButton.frame = CGRectMake(0, headerHeight + meterHeight +
                                         itemHeight * self.titles.count,
                                         cardWidth, cancelHeight);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    UIView *contact = [self viewWithTag:900];
    if (contact && [touch.view isDescendantOfView:contact]) {
        return NO; // the contact card handles its own taps
    }
    return ![touch.view isDescendantOfView:self.card];
}

- (void)showContactCard {
    if ([self viewWithTag:900]) {
        return;
    }
    UIImage *image = SFContactCardImage();
    if (!image) {
        return;
    }
    UIView *overlay = [[UIView alloc] initWithFrame:self.bounds];
    overlay.tag = 900;
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                               UIViewAutoresizingFlexibleHeight;
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(contactOverlayTapped:)];
    tap.cancelsTouchesInView = NO;
    [overlay addGestureRecognizer:tap];
    [self addSubview:overlay];

    CGFloat maxWidth = MIN(self.bounds.size.width - 48.0, 320.0);
    CGFloat titleHeight = 34.0;
    CGFloat infoHeight = 92.0;
    CGFloat imageHeight = maxWidth * image.size.height / MAX(1.0, image.size.width);
    CGFloat maxImageHeight = self.bounds.size.height - 40.0 - titleHeight - infoHeight;
    if (imageHeight > maxImageHeight) {
        imageHeight = MAX(100.0, maxImageHeight);
    }
    CGFloat cardWidth = maxWidth;
    CGFloat cardHeight = titleHeight + imageHeight + infoHeight;
    UIView *card = [[UIView alloc] initWithFrame:
        CGRectMake((self.bounds.size.width - cardWidth) * 0.5f,
                   (self.bounds.size.height - cardHeight) * 0.5f,
                   cardWidth, cardHeight)];
    card.tag = 901;
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 14.0;
    card.layer.masksToBounds = YES;
    [overlay addSubview:card];

    UIButton *contactClose = [UIButton buttonWithType:UIButtonTypeSystem];
    contactClose.frame = CGRectMake(cardWidth - 38.0, 4.0, 32.0, 30.0);
    [contactClose setTitle:@"✕" forState:UIControlStateNormal];
    [contactClose setTitleColor:[UIColor colorWithWhite:0.45 alpha:1.0]
                       forState:UIControlStateNormal];
    contactClose.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [contactClose addTarget:self
                     action:@selector(dismissContactCard)
           forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:contactClose];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cardWidth, titleHeight)];
    title.text = @"联系我 · 微信扫码";
    title.textColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    title.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UIImageView *imageView = [[UIImageView alloc] initWithFrame:
        CGRectMake(0, titleHeight, cardWidth, imageHeight)];
    imageView.image = image;
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.backgroundColor = [UIColor whiteColor];
    [card addSubview:imageView];

    CGFloat infoTop = titleHeight + imageHeight;
    UILabel *deviceLabel = [[UILabel alloc] initWithFrame:
        CGRectMake(16.0, infoTop + 6.0, cardWidth - 32.0, 16.0)];
    deviceLabel.text = [NSString stringWithFormat:@"设备码：%@", SFLicenseDeviceCode()];
    deviceLabel.textColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    deviceLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0
                                                       weight:UIFontWeightMedium];
    deviceLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:deviceLabel];

    UILabel *stateLabel = [[UILabel alloc] initWithFrame:
        CGRectMake(16.0, infoTop + 24.0, cardWidth - 32.0, 16.0)];
    stateLabel.tag = 902;
    stateLabel.text = [NSString stringWithFormat:@"状态：%@", SFLicenseStatusText()];
    stateLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
    stateLabel.font = [UIFont systemFontOfSize:10.0];
    stateLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:stateLabel];

    UIButton *activateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    activateButton.frame = CGRectMake(16.0, infoTop + 46.0, cardWidth - 32.0, 36.0);
    [activateButton setTitle:@"输入激活码激活" forState:UIControlStateNormal];
    [activateButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    activateButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    activateButton.backgroundColor = [UIColor systemBlueColor];
    activateButton.layer.cornerRadius = 8.0;
    [activateButton addTarget:self
                       action:@selector(contactActivateTapped)
             forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:activateButton];

    overlay.alpha = 0.0;
    card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.16 animations:^{
        overlay.alpha = 1.0;
        card.transform = CGAffineTransformIdentity;
    }];
}

- (void)dismissContactCard {
    [[self viewWithTag:900] removeFromSuperview];
}

- (void)contactOverlayTapped:(UITapGestureRecognizer *)recognizer {
    UIView *overlay = [self viewWithTag:900];
    UIView *card = [overlay viewWithTag:901];
    CGPoint point = [recognizer locationInView:overlay];
    if (card && CGRectContainsPoint(card.frame, point)) {
        return; // taps inside the card (e.g. 激活 button) are handled there
    }
    [self dismissContactCard];
}

- (void)contactActivateTapped {
    [self showActivation];
}

- (UIViewController *)sfTopViewController {
    UIWindow *window = UIApplication.sharedApplication.keyWindow;
    if (!window || window.hidden) {
        for (UIWindow *candidate in UIApplication.sharedApplication.windows) {
            if (candidate.isKeyWindow) {
                window = candidate;
                break;
            }
        }
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController) {
        controller = controller.presentedViewController;
    }
    return controller;
}

- (void)showActivation {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"激活"
                                            message:[NSString stringWithFormat:
                @"设备码：%@\n%@\n\n把设备码发给作者换取激活码。",
                SFLicenseDeviceCode(), SFLicenseStatusText()]
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"激活码（XXXXX-XXXXX）";
        textField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"激活"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSString *code = alert.textFields.firstObject.text ?: @"";
        NSString *trimmed = [code stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *normalized = [[trimmed uppercaseString]
            stringByReplacingOccurrencesOfString:@"-" withString:@""];
        if (SFLicenseActivateWithCode(code)) {
            UILabel *state = (UILabel *)[strongSelf viewWithTag:902];
            if (state) {
                state.text = [NSString stringWithFormat:@"状态：%@",
                              SFLicenseStatusText()];
            }
            [strongSelf showFeedback:@"已激活"];
            [SFEffectChain applyAllSettings];
            [strongSelf sfPresentResultTitle:@"激活成功"
                                     message:@"已激活，感谢支持。"];
        } else {
            NSString *reason = normalized.length != 10
                ? @"激活码应为 10 位，格式如 XXXXX-XXXXX。"
                : @"激活码与当前设备不匹配，请确认完整复制。";
            [strongSelf sfPresentResultTitle:@"激活码无效" message:reason];
        }
    }]];
    UIViewController *host = [self sfTopViewController];
    if (host) {
        [host presentViewController:alert animated:YES completion:nil];
    }
}

- (void)sfPresentResultTitle:(NSString *)title message:(NSString *)message {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        UIViewController *host = [strongSelf sfTopViewController];
        if (!host) {
            return;
        }
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:title
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [host presentViewController:alert animated:YES completion:nil];
    });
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

- (void)setApplyOn:(BOOL)on {
    [self.rowSwitches[@0] setOn:on animated:NO];
}

- (void)setHudOn:(BOOL)on {
    [self.rowSwitches[@1] setOn:on animated:NO];
}

- (void)rowSwitchChanged:(UISwitch *)sender {
    if (self.onSelect) {
        self.onSelect((NSUInteger)sender.tag);
    }
}

- (void)setItemTitle:(NSString *)title atIndex:(NSUInteger)index {
    if (index < self.itemButtons.count) {
        [self.itemButtons[index] setTitle:title forState:UIControlStateNormal];
    }
}

- (void)opacityChanged:(UISlider *)sender {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    settings.hudOpacity = MIN(1.0f, MAX(0.2f, sender.value));
    [settings save];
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
+ (void)presentFromViewController:(__unused UIViewController *)viewController
               bufferEditHandler:(__unused SFBufferEditHandler)bufferEditHandler {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentFromViewController:nil bufferEditHandler:nil];
        });
        return;
    }

    SFLog(@"effects menu build v5.58-1285 open");
    __block SFEffectsMenuView *menu = nil;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<void (^)(void)> *actions = [NSMutableArray array];

    [titles addObject:@"应用到播放"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        settings.applyToPlayback = !settings.applyToPlayback;
        [settings save];
        [SFEffectChain applyAllSettings];
        BOOL on = settings.applyToPlayback;
        [menu setApplyOn:on];
        [menu showFeedback:(on ? @"应用到播放：开" : @"应用到播放：关")];
    }];

    [titles addObject:@"悬浮动态条"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        settings.hudEnabled = !settings.hudEnabled;
        [settings save];
        BOOL on = settings.hudEnabled;
        [menu setHudOn:on];
        [menu showFeedback:(on ? @"悬浮动态条：开" : @"悬浮动态条：关")];
    }];

    [titles addObject:@"座舱声场调校"];
    [actions addObject:^{
        [SFEffectPresenter presentTeslaSection];
    }];

    [titles addObject:@"高级调音"];
    [actions addObject:^{
        [SFEffectPresenter presentAdvancedSection];
    }];

    [titles addObject:@"恢复默认"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings resetToDefaults];
        [SFEffectChain applyAllSettings];
        [menu setApplyOn:NO];
        [menu showFeedback:@"已恢复默认"];
    }];

    [titles addObject:@"联系我"];
    [actions addObject:^{
        [menu showContactCard];
    }];

    [titles addObject:@"使用教程"];
    [actions addObject:^{
        SFShowTutorial();
    }];

    NSUInteger meterIndex = titles.count;
    NSInteger meterStyle = [SFEffectSettings sharedSettings].meterStyle;
    [titles addObject:[NSString stringWithFormat:@"电平样式 · %@",
                       SFMeterStyleName(meterStyle)]];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        NSInteger current = settings.meterStyle;
        NSInteger next = (current == 1) ? 2 : (current == 2 ? 9 : 1);
        settings.meterStyle = next;
        [settings save];
        NSString *name = SFMeterStyleName(next);
        [menu setItemTitle:[NSString stringWithFormat:@"电平样式 · %@", name]
                   atIndex:meterIndex];
        [menu showFeedback:[NSString stringWithFormat:@"电平样式：%@", name]];
    }];

    [titles addObject:@"电平透明度"];
    [actions addObject:^{
        // The inline slider handles this row; tapping the label does nothing.
    }];

    menu = [[SFEffectsMenuView alloc] initWithTitles:titles version:@"v5.58-1285"];
    SFVisibleEffectsMenu = menu;
    [menu setApplyOn:[SFEffectSettings sharedSettings].applyToPlayback];
    [menu setHudOn:[SFEffectSettings sharedSettings].hudEnabled];
    SFLog(@"effects menu item count=%lu all=%@", (unsigned long)titles.count, titles);
    menu.onSelect = ^(NSUInteger index) {
        if (index < actions.count) {
            actions[index]();
        } else {
            [SFOverlayManager close];
        }
    };
    [SFOverlayManager showContentView:menu];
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
