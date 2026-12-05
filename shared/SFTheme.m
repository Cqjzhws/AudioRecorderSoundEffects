//
//  SFTheme.m
//  AudioRecorderSoundEffects
//

#import "SFTheme.h"

@implementation SFTheme

+ (UIColor *)panelBackground {
    return [UIColor colorWithWhite:0.105 alpha:1.0];
}

+ (UIColor *)panelBorder {
    return [UIColor colorWithWhite:1.0 alpha:0.14];
}

+ (UIColor *)titleColor {
    return [UIColor colorWithWhite:0.94 alpha:1.0];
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
    return [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
}

+ (UIFont *)captionFont {
    return [UIFont systemFontOfSize:9.0];
}

+ (UIFont *)buttonFont {
    return [UIFont systemFontOfSize:15.0];
}

+ (void)stylePresetButton:(UIButton *)button selected:(BOOL)selected {
    UIColor *accent = [self accentColor];
    button.layer.cornerRadius = 8.0;
    button.layer.borderWidth = 0.5;
    button.titleLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
    button.titleLabel.numberOfLines = 2;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    if (selected) {
        button.backgroundColor = [accent colorWithAlphaComponent:0.20];
        button.layer.borderColor = [accent colorWithAlphaComponent:0.85].CGColor;
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else {
        button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
        button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
        [button setTitleColor:[UIColor colorWithWhite:0.86 alpha:1.0]
                     forState:UIControlStateNormal];
    }
}

+ (void)styleSecondaryButton:(UIButton *)button {
    button.layer.cornerRadius = 8.0;
    button.layer.borderWidth = 0.5;
    button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
    button.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    [button setTitleColor:[self accentColor] forState:UIControlStateNormal];
}

+ (UIImage *)roundThumbImage {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(18, 18)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGRect dot = CGRectMake(3, 3, 12, 12);
            CGContextSetFillColorWithColor(c,
                [UIColor colorWithWhite:0.0 alpha:0.45].CGColor);
            CGContextFillEllipseInRect(c, dot);
            CGContextSetStrokeColorWithColor(c,
                [UIColor colorWithWhite:0.95 alpha:0.40].CGColor);
            CGContextSetLineWidth(c, 1.0);
            CGContextStrokeEllipseInRect(c, CGRectInset(dot, 0.5, 0.5));
        }];
    });
    return image;
}

@end
