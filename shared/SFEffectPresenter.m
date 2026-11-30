//
//  SFEffectPresenter.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPresenter.h"
#import "SFEffectPanel.h"
#import "SFEQPanel.h"
#import "SFPitchPanel.h"
#import "SFReverbPanel.h"
#import "SFDelayPanel.h"
#import "SFTeslaPanel.h"
#import "SFPhonePanel.h"
#import "SFMaxPanel.h"
#import "SFEffectChain.h"
#import "SFOverlayManager.h"
#import "SFLog.h"

@implementation SFEffectPresenter

+ (void)presentEffect:(SFEffectType)type
   fromViewController:(__unused UIViewController *)viewController {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentEffect:type fromViewController:nil];
        });
        return;
    }

    SFLog(@"present panel type=%ld", (long)type);

    SFEffectPanel *panel = [self panelForType:type];
    if (!panel) {
        return;
    }
    panel.onApply = ^{
        // Keep the current enable state: "应用" must not force a disabled
        // effect back on.
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings save];
        [SFEffectChain applyAllSettings];
        [SFOverlayManager close];
    };
    [self showPanel:panel];
}

+ (void)presentTeslaSection {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentTeslaSection];
        });
        return;
    }
    [self showPanel:[[SFTeslaPanel alloc] init]];
}

+ (void)presentPhoneSection {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentPhoneSection];
        });
        return;
    }
    [self showPanel:[[SFPhonePanel alloc] init]];
}

+ (void)presentMaxSection {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentMaxSection];
        });
        return;
    }
    [self showPanel:[[SFMaxPanel alloc] init]];
}

+ (void)showPanel:(SFEffectPanel *)panel {
    UIView *host = [SFOverlayManager hostView];
    if (!host) {
        SFLog(@"present panel: no host view");
        return;
    }

    UIView *overlay = [[UIView alloc] initWithFrame:host.bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    CGFloat width = MIN(CGRectGetWidth(host.bounds) - 28.0, 430.0);
    UIEdgeInsets safe = host.safeAreaInsets;
    CGFloat availableHeight = CGRectGetHeight(host.bounds) - safe.top - safe.bottom - 24.0;
    CGFloat height = MIN(panel.panelHeight, MAX(240.0, availableHeight));
    panel.frame = CGRectMake((CGRectGetWidth(host.bounds) - width) / 2.0,
                             safe.top + (CGRectGetHeight(host.bounds) - safe.top - safe.bottom - height) / 2.0,
                             width, height);
    panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                             UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin |
                             UIViewAutoresizingFlexibleBottomMargin;
    [overlay addSubview:panel];

    panel.onCancel = ^{
        [SFOverlayManager close];
    };
    panel.onDismiss = ^{
        [SFOverlayManager close];
    };
    if (!panel.onApply) {
        panel.onApply = ^{
            SFEffectSettings *settings = [SFEffectSettings sharedSettings];
            [settings save];
            [SFEffectChain applyAllSettings];
            [SFOverlayManager close];
        };
    }

    [SFOverlayManager showContentView:overlay];
    SFLog(@"panel overlay host=%@ frame=%@", NSStringFromClass(host.class),
          NSStringFromCGRect(overlay.frame));

    panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
    [UIView animateWithDuration:0.16 animations:^{
        panel.transform = CGAffineTransformIdentity;
    }];
}

+ (SFEffectPanel *)panelForType:(SFEffectType)type {
    switch (type) {
        case SFEffectTypeEQ: return [[SFEQPanel alloc] init];
        case SFEffectTypePitch: return [[SFPitchPanel alloc] init];
        case SFEffectTypeReverb: return [[SFReverbPanel alloc] init];
        case SFEffectTypeDelay: return [[SFDelayPanel alloc] init];
    }
    return nil;
}

@end
