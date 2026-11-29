//
//  SFEffectsMenu.m
//  AudioRecorderSoundEffects
//

#import "SFEffectsMenu.h"
#import "SFEffectPresenter.h"
#import "SFEffectSettings.h"
#import "SFUIKitUtil.h"

@implementation SFEffectsMenu

+ (void)presentFromViewController:(UIViewController *)viewController
               bufferEditHandler:(SFBufferEditHandler)bufferEditHandler {
    UIViewController *presenter = viewController ?: SFCurrentTopViewController();
    if (!presenter) {
        return;
    }

    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"音效"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];

    __weak UIViewController *weakPresenter = presenter;
    void (^addEffect)(NSString *, SFEffectType) = ^(NSString *title, SFEffectType type) {
        [sheet addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            [SFEffectPresenter presentEffect:type fromViewController:weakPresenter];
        }]];
    };

    if (bufferEditHandler) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"淡入"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            bufferEditHandler(SFBufferEditFadeIn);
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"淡出"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            bufferEditHandler(SFBufferEditFadeOut);
        }]];
    }

    addEffect(@"参数均衡器", SFEffectTypeEQ);

    if (bufferEditHandler) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"静音"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(__unused UIAlertAction *action) {
            bufferEditHandler(SFBufferEditMute);
        }]];
    }

    addEffect(@"混响", SFEffectTypeReverb);
    addEffect(@"延迟", SFEffectTypeDelay);
    addEffect(@"变调", SFEffectTypePitch);

    if (bufferEditHandler) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"插入静音"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            bufferEditHandler(SFBufferEditInsertSilence);
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = presenter.view;
        sheet.popoverPresentationController.sourceRect =
            CGRectMake(CGRectGetMidX(presenter.view.bounds),
                       CGRectGetMidY(presenter.view.bounds), 1, 1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

@end
