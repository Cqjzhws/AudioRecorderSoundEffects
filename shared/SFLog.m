//
//  SFLog.m
//  AudioRecorderSoundEffects
//

#import "SFLog.h"
#import <pthread.h>
#import <unistd.h>

static NSString *SFLogTimestamp(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });
    return [formatter stringFromDate:[NSDate date]];
}

NSArray<NSString *> *SFLogFilePaths(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    [paths addObject:@"/tmp/SoundEffects.log"];
    [paths addObject:[NSTemporaryDirectory() stringByAppendingPathComponent:@"SoundEffects.log"]];
    NSArray *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (documents.firstObject) {
        [paths addObject:[documents.firstObject stringByAppendingPathComponent:@"SoundEffects.log"]];
    }
    return paths;
}

void SFLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    char threadName[64] = {0};
    pthread_getname_np(pthread_self(), threadName, sizeof(threadName));
    NSString *line = [NSString stringWithFormat:@"[%@][pid %d][%s] %@\n",
                      SFLogTimestamp(), getpid(), threadName[0] ? threadName : "?",
                      message ?: @""];

    static NSObject *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [[NSObject alloc] init];
    });
    @synchronized (lock) {
        for (NSString *path in SFLogFilePaths()) {
            const char *cPath = path.fileSystemRepresentation;
            FILE *file = fopen(cPath, "a");
            if (!file) {
                continue;
            }
            fputs(line.UTF8String, file);
            fclose(file);
        }
    }
}
