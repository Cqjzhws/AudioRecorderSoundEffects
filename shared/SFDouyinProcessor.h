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

// Set when the audio path notices it has no parameter snapshot yet (first
// callback) or when the playback owner changes.  A main-thread pump consumes
// it and publishes the current settings.
void SFDRequestSettingsApply(void);
BOOL SFDConsumeSettingsApplyRequest(void);

// Level meter: the audio thread publishes pre/post RMS atomically; UI polls.
void SFMeterPublish(float inRms, float outRms);
BOOL SFMeterRead(float * _Nullable inRms, float * _Nullable outRms);

typedef struct {
    uint64_t lastCallbackNs;
    uint64_t totalBlocks;
    uint64_t processedBlocks;
    float inPeak;
    float outPeak;
    int snapshotValid;
    int pathId;
    int realtimeOn;
    int permanent;
    int reason;
    int formatBad;
    int pathSkips;
    int ownerSkips;
    int skippedAudible;
    int stateResets;
    int ownerChanges;
} SFDTelemetry;

BOOL SFDReadTelemetry(SFDTelemetry * _Nullable out);
// level 2: reset owner/path/dedupe; level 3: also rebuild runtime state.
void SFDSelfHealRequest(int level);
BOOL SFDMeterRepairActive(void);
void SFDMarkRepair(void);
void SFDForceReinstallHooks(void);

@interface SFDouyinProcessor : NSObject

// Starts the background retry that swizzles the AwemeCore setters once the
// classes appear.  Safe to call from any thread.
+ (void)start;

+ (void)applyCurrentSettings;

// YES while this path owns the audio and effects are actually running.
+ (BOOL)isActive;

@end

NS_ASSUME_NONNULL_END
