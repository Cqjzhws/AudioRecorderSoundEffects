//
//  SFDouyinProcessor.h
//  AudioRecorderSoundEffects
//
//  AwemeCore (Douyin) takeover: wraps the block-based PCM providers used by
//  VEAudioUnit (AudioUnit render callback) and VEAudioQueueUnit (AudioQueue
//  output thread).  Both wrappers share one preallocated C DSP state.
//

#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

// Runs the shared preallocated DSP on an AudioBufferList. pathId identifies the
// capture path (1/2 Douyin blocks, 3 AudioUnit callback, 4 AudioUnitRender).
void SFDDSPProcessExternal(AudioBufferList *ioData, UInt32 frames, int pathId,
                           void *owner, uint64_t renderKey);
void SFDReportSampleRate(double sampleRate);

// Pure C check usable from realtime callbacks (no ObjC message send).
BOOL SFDouyinIsActive(void);

@interface SFDouyinProcessor : NSObject

// Starts the background retry that swizzles the AwemeCore setters once the
// classes appear.  Safe to call from any thread.
+ (void)start;

+ (void)applyCurrentSettings;

// YES while this path owns the audio and effects are actually running.
+ (BOOL)isActive;

// nil when AwemeCore was never seen (other hosts are unaffected).
+ (nullable NSString *)statusText;

// Current peak / limiter gain / duplicate-skip counters for the status line.
+ (NSString *)diagnosticsText;

// Processing time, degrade mode, transient count and auto-isolation stage.
+ (NSString *)performanceText;

@end

NS_ASSUME_NONNULL_END
