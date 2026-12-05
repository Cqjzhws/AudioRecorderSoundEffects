//
//  SFHelp.m
//  AudioRecorderSoundEffects
//

#import "SFHelp.h"
#import <UIKit/UIKit.h>

static NSString *SFHelpText(void) {
    return @"① 长按屏幕任意位置 0.6 秒，打开「最强音效」菜单。\n\n"
           @"② 点「应用到播放」，切到「开」，音效才会作用于当前播放器。\n\n"
           @"③ 点「座舱声场调校」进入预设、十段均衡器与声场调节。\n\n"
           @"④ 顶部悬浮条：左半输入、右半输出，右侧显示当前预设名。"
           @"拖动可移动，双击可收起/展开。\n\n"
           @"⑤ 试用期结束后，点悬浮条或菜单里的「联系我」，"
           @"用设备码换取激活码。";
}

void SFShowTutorial(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = nil;
        for (UIWindow *candidate in UIApplication.sharedApplication.windows) {
            if (candidate.isKeyWindow) {
                window = candidate;
                break;
            }
        }
        if (!window) {
            window = UIApplication.sharedApplication.keyWindow;
        }
        UIViewController *controller = window.rootViewController;
        while (controller.presentedViewController) {
            controller = controller.presentedViewController;
        }
        if (!controller) {
            return;
        }
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"使用教程"
                                                message:SFHelpText()
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [controller presentViewController:alert animated:YES completion:nil];
    });
}
