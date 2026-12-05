//
//  SFEffectPresenter.m
//  AudioRecorderSoundEffects
//

#import "SFEffectPresenter.h"
#import "SFEffectPanel.h"
#import "SFTeslaPanel.h"
#import "SFAdvancedPanel.h"
#import "SFEffectsMenu.h"
#import "SFEffectChain.h"
#import "SFOverlayManager.h"
#import "SFLog.h"

// Closing a sub-panel should return to the main menu instead of leaving the
// plugin entirely.  The overlay close animation takes 0.14 s, so wait a bit
// before re-presenting.
static void SFReturnToMainMenu(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [SFEffectsMenu presentFromViewController:nil bufferEditHandler:nil];
    });
}

@implementation SFEffectPresenter

+ (void)presentTeslaSection {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentTeslaSection];
        });
        return;
    }
    [self showPanel:[[SFTeslaPanel alloc] init]];
}

+ (void)presentAdvancedSection {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentAdvancedSection];
        });
        return;
    }
    [self showPanel:[[SFAdvancedPanel alloc] init]];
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
        SFReturnToMainMenu();
    };
    panel.onDismiss = ^{
        [SFOverlayManager close];
        SFReturnToMainMenu();
    };
    if (!panel.onApply) {
        panel.onApply = ^{
            SFEffectSettings *settings = [SFEffectSettings sharedSettings];
            [settings save];
            [SFEffectChain applyAllSettings];
            [SFOverlayManager close];
            SFReturnToMainMenu();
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

@end
