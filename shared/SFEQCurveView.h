//
//  SFEQCurveView.h
//  AudioRecorderSoundEffects
//
//  Smooth EQ curve drawn over the 10 vertical sliders.  Dragging the curve
//  itself shifts every band by the same amount ("one line adjusts all"), while
//  the individual sliders stay fully usable: touches on a band point or away
//  from the curve fall through to the slider underneath.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFEQCurveView : UIView

@property (nonatomic, assign) NSUInteger bandCount;
@property (nonatomic, assign) float minimumValue;   // default -12
@property (nonatomic, assign) float maximumValue;   // default +12
@property (nonatomic, assign) CGFloat columnWidth;  // slider width
@property (nonatomic, assign) CGFloat columnGap;    // gap between sliders
@property (nonatomic, assign) CGFloat plotTopInset;    // default 15
@property (nonatomic, assign) CGFloat plotBottomInset; // default 16

@property (nonatomic, copy, nullable) float (^valueAtIndex)(NSUInteger index);
@property (nonatomic, copy, nullable) void (^onValuesChanged)(NSArray<NSNumber *> *values);

- (void)reload;

@end

NS_ASSUME_NONNULL_END
