//
//  SFAudioUnitProcessor.h
//  AudioRecorderSoundEffects
//
//  System-level AudioUnit takeover: fishhook rebinds AudioUnitSetProperty /
//  GetProperty / Initialize / Render, wraps any render callback installed via
//  kAudioUnitProperty_SetRenderCallback, and falls back to processing the
//  output of AudioUnitRender for units that were not wrapped.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFAudioUnitProcessor : NSObject

+ (void)start;

// Total AudioUnit callback + AudioUnitRender fallback hits.
+ (uint64_t)hitCount;
+ (uint64_t)duplicateSkipCount;

// Non-nil only while this path is actually processing audio.
+ (nullable NSString *)activeStatusText;

// Non-nil when the AwemeCore target has no AudioUnit hits or classes.
+ (nullable NSString *)idleStatusText;
+ (BOOL)isDouyinTarget;

@end

NS_ASSUME_NONNULL_END
