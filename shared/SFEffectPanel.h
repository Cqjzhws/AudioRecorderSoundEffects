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
@property (nonatomic, readonly) CGFloat panelHeight;

- (instancetype)initWithTitle:(NSString *)title panelHeight:(CGFloat)panelHeight;

// Area available to subclasses (between the title and the bottom buttons).
- (CGRect)contentRect;

// Subclasses override to place their controls.
- (void)layoutContent;

// Subclasses call these when a control changes so the AudioUnit hears it live,
// just like the original panels do.
- (void)markEffectEdited:(SFEffectType)type;

// Snapshot of the settings taken when the panel was created.
- (NSDictionary *)initialSnapshot;
- (void)restoreInitialSettings;

@end

NS_ASSUME_NONNULL_END
