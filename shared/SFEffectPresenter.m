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
#import "SFEffectChain.h"
#import "SFUIKitUtil.h"

@implementation SFEffectPresenter

+ (void)presentEffect:(SFEffectType)type
   fromViewController:(UIViewController *)viewController {
    UIViewController *presenter = viewController ?: SFCurrentTopViewController();
    UIWindow *window = presenter.view.window ?: SFCurrentKeyWindow();
    if (!presenter || !window) {
        return;
    }

    SFEffectPanel *panel = [self panelForType:type];
    if (!panel) {
        return;
    }

    UIView *dimmingView = [[UIView alloc] initWithFrame:window.bounds];
    dimmingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dimmingView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    [window addSubview:dimmingView];

    CGFloat width = MIN(CGRectGetWidth(window.bounds) - 28.0, 430.0);
    CGFloat height = panel.panelHeight;
    panel.frame = CGRectMake((CGRectGetWidth(window.bounds) - width) / 2.0,
                             (CGRectGetHeight(window.bounds) - height) / 2.0,
                             width, height);
    panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                             UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin |
                             UIViewAutoresizingFlexibleBottomMargin;
    [window addSubview:panel];

    __weak UIView *weakDimming = dimmingView;
    __weak UIView *weakPanel = panel;
    void (^dismiss)(void) = ^{
        [UIView animateWithDuration:0.18 animations:^{
            weakDimming.alpha = 0.0;
            weakPanel.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            [weakDimming removeFromSuperview];
            [weakPanel removeFromSuperview];
        }];
    };

    panel.onCancel = ^{
        dismiss();
    };
    panel.onApply = ^{
        SFEffectSettings *settings = [SFEffectSettings sharedSettings];
        [settings setEnabled:YES forType:type];
        [[SFEffectChain sharedChain] applySettings];
        dismiss();
    };

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dimmingTapped:)];
    [dimmingView addGestureRecognizer:tap];

    dimmingView.alpha = 0.0;
    panel.alpha = 0.0;
    panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
    [UIView animateWithDuration:0.18 animations:^{
        dimmingView.alpha = 1.0;
        panel.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
    }];
}

+ (void)dimmingTapped:(UITapGestureRecognizer *)gesture {
    UIView *dimmingView = gesture.view;
    for (UIView *sibling in dimmingView.superview.subviews) {
        if ([sibling isKindOfClass:[SFEffectPanel class]] && sibling.alpha > 0.0) {
            SFEffectPanel *panel = (SFEffectPanel *)sibling;
            [panel restoreInitialSettings];
            [UIView animateWithDuration:0.18 animations:^{
                dimmingView.alpha = 0.0;
                panel.alpha = 0.0;
            } completion:^(__unused BOOL finished) {
                [dimmingView removeFromSuperview];
                [panel removeFromSuperview];
            }];
            return;
        }
    }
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
