//
//  SFDownloadHostTracker.h
//  AudioRecorderSoundEffects
//
//  Records the latest live Douyin interaction objects so APMenu can be handed
//  an object that actually owns aweme data.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFDownloadHostTracker : NSObject

+ (void)start;

// Most recent instances, newest first, plus the latest any-class instance.
+ (NSArray *)candidateHosts;

@end

NS_ASSUME_NONNULL_END
