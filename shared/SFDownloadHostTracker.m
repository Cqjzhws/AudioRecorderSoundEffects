//
//  SFDownloadHostTracker.m
//  AudioRecorderSoundEffects
//

#import "SFDownloadHostTracker.h"
#import <objc/runtime.h>
#import <UIKit/UIKit.h>
#include <string.h>
#import "SFLog.h"

static NSString *const kSFHostClassNames[4] = {
    @"AWEPlayInteractionViewController",
    @"AWEAwemePlayInteractionInteractor",
    @"AFDPureModePageTapController",
    @"AWETeenPureModePageTapController"
};

static __weak id gSFHost0;
static __weak id gSFHost1;
static __weak id gSFHost2;
static __weak id gSFHost3;
static __weak id gSFLatestHost;

typedef struct {
    Class cls;
    SEL sel;
    IMP original;
} SFHostHookEntry;
static SFHostHookEntry gSFHostHooks[128];
static int gSFHostHookCount;

@interface SFDownloadHostTracker ()
+ (void)recordInstance:(id)instance;
+ (void)installAttempt:(NSInteger)attempt;
@end

static IMP SFHostFindOriginal(Class cls, SEL sel) {
    for (Class current = cls; current; current = class_getSuperclass(current)) {
        for (int i = 0; i < gSFHostHookCount; i++) {
            if (gSFHostHooks[i].cls == current &&
                sel_isEqual(gSFHostHooks[i].sel, sel)) {
                return gSFHostHooks[i].original;
            }
        }
    }
    return NULL;
}

static void SFHostAddHook(Class cls, SEL sel, IMP replacement) {
    if (!cls || !sel) return;
    for (int i = 0; i < gSFHostHookCount; i++) {
        if (gSFHostHooks[i].cls == cls && sel_isEqual(gSFHostHooks[i].sel, sel)) {
            return;
        }
    }
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || gSFHostHookCount >= 128) {
        return;
    }
    gSFHostHooks[gSFHostHookCount].cls = cls;
    gSFHostHooks[gSFHostHookCount].sel = sel;
    gSFHostHooks[gSFHostHookCount].original = method_getImplementation(method);
    gSFHostHookCount++;
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(method));
}

static void SFHostViewDidAppear(id self, SEL _cmd, BOOL animated) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    if (original) {
        ((void (*)(id, SEL, BOOL))original)(self, _cmd, animated);
    }
    [SFDownloadHostTracker recordInstance:self];
}

static void SFHostViewDidLoad(id self, SEL _cmd) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    if (original) {
        ((void (*)(id, SEL))original)(self, _cmd);
    }
    [SFDownloadHostTracker recordInstance:self];
}

static id SFHostInit(id self, SEL _cmd) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    id result = original ? ((id (*)(id, SEL))original)(self, _cmd) : self;
    [SFDownloadHostTracker recordInstance:result];
    return result;
}

static id SFHostInitWithFrame(id self, SEL _cmd, CGRect frame) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    id result = original ? ((id (*)(id, SEL, CGRect))original)(self, _cmd, frame) : self;
    [SFDownloadHostTracker recordInstance:result];
    return result;
}

static id SFHostInitWithNibName(id self, SEL _cmd, NSString *name, NSBundle *bundle) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    id result = original
        ? ((id (*)(id, SEL, NSString *, NSBundle *))original)(self, _cmd, name, bundle)
        : self;
    [SFDownloadHostTracker recordInstance:result];
    return result;
}

static id SFHostInitWithObject(id self, SEL _cmd, id object) {
    IMP original = SFHostFindOriginal(object_getClass(self), _cmd);
    id result = original ? ((id (*)(id, SEL, id))original)(self, _cmd, object) : self;
    [SFDownloadHostTracker recordInstance:result];
    return result;
}

@implementation SFDownloadHostTracker

+ (void)recordInstance:(id)instance {
    if (!instance) {
        return;
    }
    int index = -1;
    for (int i = 0; i < 4; i++) {
        Class cls = NSClassFromString(kSFHostClassNames[i]);
        if (cls && [instance isKindOfClass:cls]) {
            index = i;
            break;
        }
    }
    @synchronized(self) {
        switch (index) {
            case 0: gSFHost0 = instance; break;
            case 1: gSFHost1 = instance; break;
            case 2: gSFHost2 = instance; break;
            case 3: gSFHost3 = instance; break;
            default: break;
        }
        gSFLatestHost = instance;
    }
}

+ (NSArray *)candidateHosts {
    NSMutableArray *hosts = [NSMutableArray array];
    @synchronized(self) {
        if (gSFLatestHost) [hosts addObject:gSFLatestHost];
        if (gSFHost0 && ![hosts containsObject:gSFHost0]) [hosts addObject:gSFHost0];
        if (gSFHost1 && ![hosts containsObject:gSFHost1]) [hosts addObject:gSFHost1];
        if (gSFHost2 && ![hosts containsObject:gSFHost2]) [hosts addObject:gSFHost2];
        if (gSFHost3 && ![hosts containsObject:gSFHost3]) [hosts addObject:gSFHost3];
    }
    return hosts;
}

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self installAttempt:0];
        });
    });
}

+ (void)installAttempt:(NSInteger)attempt {
    BOOL allFound = YES;
    for (int i = 0; i < 4; i++) {
        Class cls = objc_getClass(kSFHostClassNames[i].UTF8String);
        if (!cls) {
            allFound = NO;
            continue;
        }
        SFHostAddHook(cls, sel_registerName("viewDidAppear:"), (IMP)SFHostViewDidAppear);
        SFHostAddHook(cls, sel_registerName("viewDidLoad"), (IMP)SFHostViewDidLoad);
        SFHostAddHook(cls, sel_registerName("init"), (IMP)SFHostInit);
        SFHostAddHook(cls, sel_registerName("initWithFrame:"), (IMP)SFHostInitWithFrame);
        SFHostAddHook(cls, sel_registerName("initWithNibName:bundle:"),
                      (IMP)SFHostInitWithNibName);

        // One-object initializers (initWithX:) are safe to hook because the
        // argument is a single retainable pointer.
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(cls, &methodCount);
        for (unsigned int i = 0; i < methodCount; i++) {
            SEL sel = method_getName(methods[i]);
            const char *name = sel_getName(sel);
            if (!name || strncmp(name, "initWith", 8) != 0) {
                continue;
            }
            if (method_getNumberOfArguments(methods[i]) != 3) {
                continue;
            }
            char type[16] = {0};
            method_getArgumentType(methods[i], 2, type, sizeof(type));
            if (type[0] != '@') {
                continue;
            }
            SFHostAddHook(cls, sel, (IMP)SFHostInitWithObject);
        }
        free(methods);
    }
    if (allFound || attempt >= 120) {
        SFLog(@"Download host tracker finished (allFound=%d attempts=%ld)",
              allFound, (long)attempt);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [self installAttempt:attempt + 1];
    });
}

@end
