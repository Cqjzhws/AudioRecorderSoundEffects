//
//  SFLog.h
//  AudioRecorderSoundEffects
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

void SFLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
NSArray<NSString *> *SFLogFilePaths(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
