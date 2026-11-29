//
//  SFTheme.m
//  AudioRecorderSoundEffects
//

#import "SFTheme.h"

@implementation SFTheme

+ (UIColor *)panelBackground {
    return [UIColor colorWithRed:0.25 green:0.25 blue:0.25 alpha:0.40];
}

+ (UIColor *)panelBorder {
    return [UIColor colorWithWhite:1.0 alpha:0.08];
}

+ (UIColor *)titleColor {
    return [UIColor grayColor];
}

+ (UIColor *)accentColor {
    // float constants read from EQView's apply button.
    return [UIColor colorWithRed:0.388235 green:0.666667 blue:0.917647 alpha:1.0];
}

+ (UIColor *)fieldBackground {
    return [UIColor colorWithWhite:0.0 alpha:0.55];
}

+ (UIColor *)sliderTrack {
    return [UIColor darkGrayColor];
}

+ (UIFont *)titleFont {
    return [UIFont systemFontOfSize:13.0];
}

+ (UIFont *)captionFont {
    return [UIFont systemFontOfSize:9.0];
}

+ (UIFont *)buttonFont {
    return [UIFont systemFontOfSize:15.0];
}

+ (UIImage *)roundThumbImage {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(16, 16)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0.5 alpha:1.0].CGColor);
            CGContextFillEllipseInRect(c, CGRectMake(4, 4, 8, 8));
        }];
    });
    return image;
}

@end
