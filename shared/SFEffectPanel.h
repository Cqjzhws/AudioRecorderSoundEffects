//
//  SFEffectPanel.h
//  AudioRecorderSoundEffects
//

#import <UIKit/UIKit.h>
#import "SFEffectSettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface SFEffectPanel : UIView

@property (nonatomic, copy, nullable) void (^onApply)(void);
@property (nonatomic, copy, nullable) void (^onCancel)(void);
// Programmatic close without restoring the snapshot (used by section switches).
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@property (nonatomic, readonly) CGFloat panelHeight;

- (instancetype)initWithTitle:(NSString *)title panelHeight:(CGFloat)panelHeight;

// Optional SF Symbol shown at the left of the panel title.
- (void)setTitleSymbol:(NSString *)symbolName color:(UIColor *)color;

// Fixed view pinned inside the title row (right side, before the close button).
// Stays visible while the content scrolls.
- (void)setHeaderAccessoryView:(nullable UIView *)view;

// Area available to subclasses (between the title and the bottom buttons).
- (CGRect)contentRect;

// Subclasses override to place their controls.
- (void)layoutContent;

// Snapshot of the settings taken when the panel was created.
- (NSDictionary *)initialSnapshot;
- (void)restoreInitialSettings;

@end

NS_ASSUME_NONNULL_END
