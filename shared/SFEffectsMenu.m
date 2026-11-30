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
#import "SFAudioQueueProcessor.h"
#import "SFAwemePlusLoader.h"
#import "SFDownloadHostTracker.h"
#import "SFDouyinProcessor.h"
#import "SFMaxDSP.h"
#import <objc/message.h>

@interface SFEffectsMenu ()
+ (void)presentDownloadMenuWithFeedback:(void (^)(NSString *text))feedback;
+ (NSString *)bypassTitle:(BOOL)on;
+ (NSString *)effectToggleTitle:(NSString *)name enabled:(BOOL)enabled;
@end

static BOOL SFIsDownloadHost(id object) {
    if (!object) {
        return NO;
    }
    NSArray<NSString *> *names = @[@"AWEPlayInteractionViewController",
                                   @"AWEAwemePlayInteractionInteractor",
                                   @"AFDPureModePageTapController",
                                   @"AWETeenPureModePageTapController"];
    NSString *className = NSStringFromClass([object class]);
    if ([names containsObject:className]) {
        return YES;
    }
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (cls && [object isKindOfClass:cls]) {
            return YES;
        }
    }
    return NO;
}

static id SFFindDownloadHostIn(UIViewController *controller, NSMutableSet *visited) {
    if (!controller || [visited containsObject:controller]) {
        return nil;
    }
    [visited addObject:controller];
    if (SFIsDownloadHost(controller)) {
        return controller;
    }
    for (NSString *key in @[@"interactor", @"context", @"playerContext"]) {
        SEL selector = NSSelectorFromString(key);
        if ([controller respondsToSelector:selector]) {
            id value = nil;
            @try {
                value = [controller valueForKey:key];
            } @catch (__unused NSException *exception) {
                value = nil;
            }
            if (SFIsDownloadHost(value)) {
                return value;
            }
        }
    }
    if (controller.presentedViewController) {
        id found = SFFindDownloadHostIn(controller.presentedViewController, visited);
        if (found) return found;
    }
    for (UIViewController *child in controller.childViewControllers) {
        id found = SFFindDownloadHostIn(child, visited);
        if (found) return found;
    }
    if ([controller isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *child in ((UINavigationController *)controller).viewControllers) {
            id found = SFFindDownloadHostIn(child, visited);
            if (found) return found;
        }
    }
    if ([controller isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *child in ((UITabBarController *)controller).viewControllers) {
            id found = SFFindDownloadHostIn(child, visited);
            if (found) return found;
        }
    }
    if ([controller isKindOfClass:[UISplitViewController class]]) {
        for (UIViewController *child in ((UISplitViewController *)controller).viewControllers) {
            id found = SFFindDownloadHostIn(child, visited);
            if (found) return found;
        }
    }
    return nil;
}

static UIWindow *SFKeyWindow(void) {
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (window.isKeyWindow) {
            return window;
        }
    }
    return [UIApplication sharedApplication].windows.firstObject;
}

static UIViewController *SFTopVisibleController(void) {
    UIViewController *controller = SFKeyWindow().rootViewController;
    while (controller) {
        if (controller.presentedViewController) {
            controller = controller.presentedViewController;
            continue;
        }
        if ([controller isKindOfClass:[UINavigationController class]]) {
            UIViewController *top = ((UINavigationController *)controller).topViewController;
            if (top && top != controller) {
                controller = top;
                continue;
            }
        }
        if ([controller isKindOfClass:[UITabBarController class]]) {
            UIViewController *selected = ((UITabBarController *)controller).selectedViewController;
            if (selected && selected != controller) {
                controller = selected;
                continue;
            }
        }
        break;
    }
    return controller;
}

static NSString *gSFDownloadStatus;

static BOOL SFHostHasAwemeData(id host) {
    if (!host) {
        return NO;
    }
    NSArray<NSString *> *keys = @[@"awemeModel", @"model", @"currentAwemeModel",
                                  @"aweme", @"viewModel", @"dataSource",
                                  @"context", @"playerContext", @"interactor",
                                  @"_awemeModel"];
    for (NSString *key in keys) {
        @try {
            id value = [host valueForKey:key];
            if (value && value != [NSNull null]) {
                return YES;
            }
        } @catch (__unused NSException *exception) {
        }
    }
    return NO;
}

static void SFFindPresentedControllers(UIViewController *controller,
                                       NSMutableSet *visited, id *latest) {
    if (!controller || [visited containsObject:controller]) {
        return;
    }
    [visited addObject:controller];
    UIViewController *presented = controller.presentedViewController;
    if (presented) {
        *latest = presented;
        SFFindPresentedControllers(presented, visited, latest);
    }
    for (UIViewController *child in controller.childViewControllers) {
        SFFindPresentedControllers(child, visited, latest);
    }
    if ([controller isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *child in ((UINavigationController *)controller).viewControllers) {
            SFFindPresentedControllers(child, visited, latest);
        }
    }
    if ([controller isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *child in ((UITabBarController *)controller).viewControllers) {
            SFFindPresentedControllers(child, visited, latest);
        }
    }
}

static id SFCurrentPresentedModal(void) {
    id latest = nil;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        NSMutableSet *visited = [NSMutableSet set];
        SFFindPresentedControllers(window.rootViewController, visited, &latest);
    }
    return latest;
}

static NSString *SFFindVideoURL(id host) {
    NSMutableArray *objects = [NSMutableArray array];
    if (host) [objects addObject:host];
    for (NSString *key in @[@"awemeModel", @"model", @"currentAwemeModel", @"aweme"]) {
        @try {
            id value = [host valueForKey:key];
            if (value) [objects addObject:value];
        } @catch (__unused NSException *exception) {
        }
    }
    for (id object in objects) {
        for (NSString *key in @[@"videoURL", @"playURL", @"url"]) {
            @try {
                id value = [object valueForKey:key];
                if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
                    return value;
                }
                if ([value isKindOfClass:[NSURL class]]) {
                    return [(NSURL *)value absoluteString];
                }
            } @catch (__unused NSException *exception) {
            }
        }
        @try {
            id video = [object valueForKey:@"video"];
            id playAddr = [video valueForKey:@"playAddr"];
            id urls = [playAddr valueForKey:@"urlList"];
            if ([urls isKindOfClass:[NSArray class]] && [urls count] > 0) {
                id first = [urls firstObject];
                if ([first isKindOfClass:[NSString class]]) return first;
                if ([first isKindOfClass:[NSURL class]]) {
                    return [(NSURL *)first absoluteString];
                }
            }
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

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
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles version:(NSString *)version;
- (void)updateStatusText:(NSString *)text;
- (void)showFeedback:(NSString *)text;
- (void)setApplyOn:(BOOL)on;
- (void)startStatusTimer;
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
        header.text = @"音效";
        header.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        header.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        header.textAlignment = NSTextAlignmentCenter;
        header.tag = 100;
        [_card addSubview:header];

        UILabel *versionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        versionLabel.text = version;
        versionLabel.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
        versionLabel.font = [UIFont systemFontOfSize:9.0];
        versionLabel.textAlignment = NSTextAlignmentCenter;
        versionLabel.tag = 103;
        [_card addSubview:versionLabel];

        _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLabel.tag = 101;
        _statusLabel.numberOfLines = 6;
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
            if (i == 0) {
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

- (NSString *)symbolForTitle:(NSString *)title {
    if ([title hasPrefix:@"应用到播放"]) return @"play.circle.fill";
    if ([title hasPrefix:@"处理旁路"]) return @"arrow.triangle.branch";
    if ([title hasPrefix:@"参数均衡器"]) return @"slider.horizontal.3";
    if ([title hasPrefix:@"特斯拉专区"]) return @"car.fill";
    if ([title hasPrefix:@"iPhone 专区"]) return @"iphone";
    if ([title hasPrefix:@"最强音效"]) return @"bolt.fill";
    if ([title hasPrefix:@"一键全关专区"]) return @"power";
    if ([title hasPrefix:@"下载插件"]) return @"arrow.down.circle.fill";
    if ([title hasPrefix:@"混响"]) return @"waveform";
    if ([title hasPrefix:@"延迟"]) return @"clock.arrow.circlepath";
    if ([title hasPrefix:@"变调"]) return @"tuningfork";
    if ([title hasPrefix:@"恢复默认设置"]) return @"arrow.counterclockwise";
    if ([title hasPrefix:@"淡入"]) return @"speaker.wave.2.fill";
    if ([title hasPrefix:@"淡出"]) return @"speaker.slash.fill";
    if ([title hasPrefix:@"插入静音"]) return @"waveform.path";
    if ([title hasPrefix:@"静音"]) return @"speaker.slash.fill";
    return nil;
}

- (UIColor *)colorForTitle:(NSString *)title {
    if ([title hasPrefix:@"应用到播放"]) return [UIColor systemGreenColor];
    if ([title hasPrefix:@"处理旁路"]) return [UIColor systemYellowColor];
    if ([title hasPrefix:@"参数均衡器"]) return [UIColor systemBlueColor];
    if ([title hasPrefix:@"特斯拉专区"]) return [UIColor systemRedColor];
    if ([title hasPrefix:@"iPhone 专区"]) return [UIColor systemBlueColor];
    if ([title hasPrefix:@"最强音效"]) return [UIColor systemOrangeColor];
    if ([title hasPrefix:@"一键全关专区"]) return [UIColor systemRedColor];
    if ([title hasPrefix:@"下载插件"]) return [UIColor systemGreenColor];
    if ([title hasPrefix:@"混响"]) return [UIColor systemTealColor];
    if ([title hasPrefix:@"延迟"]) return [UIColor systemPurpleColor];
    if ([title hasPrefix:@"变调"]) return [UIColor systemGreenColor];
    if ([title hasPrefix:@"恢复默认设置"]) return [UIColor systemGrayColor];
    if ([title hasPrefix:@"淡入"]) return [UIColor systemBlueColor];
    if ([title hasPrefix:@"淡出"]) return [UIColor systemGrayColor];
    if ([title hasPrefix:@"静音"]) return [UIColor systemRedColor];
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
    CGFloat statusHeight = 92.0;
    CGFloat cancelHeight = 44.0;
    CGFloat cardWidth = MIN(320.0, self.bounds.size.width - 44.0);
    CGFloat maxCardHeight = self.bounds.size.height - 40.0;
    CGFloat availableItems = maxCardHeight - headerHeight - statusHeight - cancelHeight;
    CGFloat itemHeight = MIN(44.0, MAX(30.0,
        availableItems / MAX(1.0, (CGFloat)self.titles.count)));
    CGFloat cardHeight = headerHeight + statusHeight +
                         itemHeight * self.titles.count + cancelHeight;
    self.card.frame = CGRectMake((self.bounds.size.width - cardWidth) / 2.0,
                                 (self.bounds.size.height - cardHeight) / 2.0,
                                 cardWidth, cardHeight);

    UIView *header = [self.card viewWithTag:100];
    header.frame = CGRectMake(0, 4, cardWidth, 20);
    UIView *versionLabel = [self.card viewWithTag:103];
    versionLabel.frame = CGRectMake(0, 24, cardWidth, 14);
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

+ (void)presentDownloadMenuWithFeedback:(void (^)(NSString *text))feedback {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentDownloadMenuWithFeedback:feedback];
        });
        return;
    }

    NSMutableArray *candidates =
        [NSMutableArray arrayWithArray:[SFDownloadHostTracker candidateHosts]];
    UIViewController *root = SFKeyWindow().rootViewController;
    if (root) {
        id found = SFFindDownloadHostIn(root, [NSMutableSet set]);
        if (found && ![candidates containsObject:found]) {
            [candidates addObject:found];
        }
    }
    UIViewController *top = SFTopVisibleController();
    if (top && ![candidates containsObject:top]) {
        [candidates addObject:top];
    }
    id host = nil;
    BOOL hasData = NO;
    for (id candidate in candidates) {
        if (SFHostHasAwemeData(candidate)) {
            host = candidate;
            hasData = YES;
            break;
        }
    }
    if (!host && candidates.count > 0) {
        host = candidates.firstObject;
    }
    if (!host) {
        gSFDownloadStatus = @"下载：未找到宿主对象";
        if (feedback) feedback(gSFDownloadStatus);
        return;
    }

    Class menuClass = NSClassFromString(@"APMenu");
    SEL selector = NSSelectorFromString(@"presentFor:");
    if (menuClass && [menuClass respondsToSelector:selector]) {
        id before = SFCurrentPresentedModal();
        gSFDownloadStatus = @"下载：正在打开…";
        ((void (*)(id, SEL, id))objc_msgSend)((id)menuClass, selector, host);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            id after = SFCurrentPresentedModal();
            if (after && after != before) {
                gSFDownloadStatus = @"下载：已打开";
                if (feedback) feedback(@"已打开抖音增强菜单");
            } else if (!hasData) {
                gSFDownloadStatus = @"下载：宿主无视频数据";
                if (feedback) feedback(gSFDownloadStatus);
            } else {
                gSFDownloadStatus = @"下载：插件无响应";
                if (feedback) feedback(gSFDownloadStatus);
            }
        });
        return;
    }

    // APMenu is unavailable; only try the downloader when a real URL is known.
    Class downloader = NSClassFromString(@"APDownloader");
    SEL sharedSelector = NSSelectorFromString(@"shared");
    SEL startSelector = NSSelectorFromString(@"startVideo:desc:");
    if (downloader && [downloader respondsToSelector:sharedSelector]) {
        id shared = ((id (*)(id, SEL))objc_msgSend)((id)downloader, sharedSelector);
        if (shared && [shared respondsToSelector:startSelector]) {
            NSString *url = SFFindVideoURL(host);
            if (url.length > 0) {
                ((void (*)(id, SEL, id, id))objc_msgSend)(shared, startSelector, url, @"");
                gSFDownloadStatus = @"下载：已调用下载器";
                if (feedback) feedback(gSFDownloadStatus);
                return;
            }
            gSFDownloadStatus = @"下载：未取到视频地址";
            if (feedback) feedback(gSFDownloadStatus);
            return;
        }
    }
    gSFDownloadStatus = @"下载：插件未加载";
    if (feedback) feedback(gSFDownloadStatus);
}

+ (NSString *)sectionTitle:(NSString *)name enabled:(BOOL)enabled {
    return [NSString stringWithFormat:@"%@ · %@", name, enabled ? @"开" : @"关"];
}

+ (NSString *)bypassTitle:(BOOL)on {
    return [NSString stringWithFormat:@"处理旁路 · %@", on ? @"开" : @"关"];
}

+ (NSString *)effectToggleTitle:(NSString *)name enabled:(BOOL)enabled {
    return [NSString stringWithFormat:@"%@ · %@", name, enabled ? @"开" : @"关"];
}

+ (NSString *)statusText {
    SFEffectSettings *settings = [SFEffectSettings sharedSettings];
    static uint64_t lastFrames = 0;
    uint64_t frames = __atomic_load_n(&gSFAppliedFrames, __ATOMIC_ACQUIRE);
    BOOL active = frames > lastFrames;
    lastFrames = frames;

    NSInteger count = [settings enabledSectionCount];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *state = active ? @"生效" : @"待音频";
    if (settings.teslaEnabled) {
        [parts addObject:[NSString stringWithFormat:@"特斯拉=%@", state]];
    }
    if (settings.phoneEnabled) {
        [parts addObject:[NSString stringWithFormat:@"iPhone=%@", state]];
    }
    if (settings.maxEnabled) {
        [parts addObject:[NSString stringWithFormat:@"最强音效=%@", state]];
    }
    NSString *sections = count == 0
        ? @"专区 0/3：未开启"
        : [NSString stringWithFormat:@"专区 %ld/3 %@", (long)count,
                                     [parts componentsJoinedByString:@" "]];
    NSString *downloadLine = gSFDownloadStatus.length > 0
        ? gSFDownloadStatus
        : [NSString stringWithFormat:@"下载插件：%@", SFAwemePlusStatusText()];
    return [NSString stringWithFormat:@"应用到播放：%@\n%@\n%@\n%@\n%@",
            [SFAudioQueueProcessor realtimeStatusText], sections, downloadLine,
            [SFDouyinProcessor performanceText],
            [SFDouyinProcessor diagnosticsText]];
}

+ (void)presentFromViewController:(__unused UIViewController *)viewController
               bufferEditHandler:(SFBufferEditHandler)bufferEditHandler {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentFromViewController:nil bufferEditHandler:bufferEditHandler];
        });
        return;
    }

    SFLog(@"effects menu build v4.21-1130 open");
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
        [menu updateStatusText:[self statusText]];
    }];

    SFEffectSettings *bypassSettings = [SFEffectSettings sharedSettings];
    [titles addObject:[self bypassTitle:bypassSettings.processingBypass]];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        settings.processingBypass = !settings.processingBypass;
        [settings save];
        [SFEffectChain applyAllSettings];
        [menu showFeedback:(settings.processingBypass
                             ? @"处理旁路：开（只接管不处理）"
                             : @"处理旁路：关")];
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

    SFEffectSettings *menuSettings = [SFEffectSettings sharedSettings];
    [titles addObject:[self sectionTitle:@"特斯拉专区" enabled:menuSettings.teslaEnabled]];
    [actions addObject:^{
        [SFEffectPresenter presentTeslaSection];
    }];
    [titles addObject:[self sectionTitle:@"iPhone 专区" enabled:menuSettings.phoneEnabled]];
    [actions addObject:^{
        [SFEffectPresenter presentPhoneSection];
    }];
    [titles addObject:[self sectionTitle:@"最强音效" enabled:menuSettings.maxEnabled]];
    [actions addObject:^{
        [SFEffectPresenter presentMaxSection];
    }];
    [titles addObject:@"一键全关专区"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings disableAllSections];
        [settings save];
        [SFEffectChain applyAllSettings];
        [menu setApplyOn:settings.applyToPlayback];
        [menu showFeedback:@"已关闭全部专区"];
        [menu updateStatusText:[self statusText]];
    }];
    BOOL downloadReady = NSClassFromString(@"APMenu") != nil;
    [titles addObject:(downloadReady ? @"下载插件已加载" : @"下载插件未加载")];
    [actions addObject:^{
        [SFEffectsMenu presentDownloadMenuWithFeedback:^(NSString *text) {
            [menu showFeedback:text];
            [menu updateStatusText:[self statusText]];
        }];
    }];

    if (bufferEditHandler) {
        [titles addObject:@"静音"];
        [actions addObject:^{
            bufferEditHandler(SFBufferEditMute);
            [menu showFeedback:@"已应用：静音"];
            [menu updateStatusText:[self statusText]];
        }];
    }

    SFEffectSettings *toggleSettings = [SFEffectSettings sharedSettings];
    [titles addObject:[self effectToggleTitle:@"混响" enabled:toggleSettings.reverbEnabled]];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        BOOL on = !settings.reverbEnabled;
        settings.reverbEnabled = on;
        [settings save];
        [SFEffectChain applyAllSettings];
        [menu showFeedback:(on ? @"混响：开" : @"混响：关")];
        [menu updateStatusText:[self statusText]];
    }];
    [titles addObject:[self effectToggleTitle:@"延迟" enabled:toggleSettings.delayEnabled]];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        BOOL on = !settings.delayEnabled;
        settings.delayEnabled = on;
        [settings save];
        [SFEffectChain applyAllSettings];
        [menu showFeedback:(on ? @"延迟：开" : @"延迟：关")];
        [menu updateStatusText:[self statusText]];
    }];
    [titles addObject:[self effectToggleTitle:@"变调" enabled:toggleSettings.pitchEnabled]];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        BOOL on = !settings.pitchEnabled;
        settings.pitchEnabled = on;
        [settings save];
        [SFEffectChain applyAllSettings];
        [menu showFeedback:(on ? @"变调：开" : @"变调：关")];
        [menu updateStatusText:[self statusText]];
    }];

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

    [titles addObject:@"恢复默认设置"];
    [actions addObject:^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings resetToDefaults];
        [SFEffectChain applyAllSettings];
        [menu setApplyOn:NO];
        [menu showFeedback:@"已恢复默认设置"];
        [menu updateStatusText:[self statusText]];
    }];

    menu = [[SFEffectsMenuView alloc] initWithTitles:titles version:@"v4.21-1130"];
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
