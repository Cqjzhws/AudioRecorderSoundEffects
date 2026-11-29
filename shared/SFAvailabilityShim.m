//
//  SFAvailabilityShim.c
//  AudioRecorderSoundEffects
//
//  Debian's clang has no Darwin compiler-rt, so the availability check helper
//  normally supplied by libclang_rt.ios.a is missing at link time. Provide the
//  same entry point, implemented with Foundation.
//

#include <Foundation/Foundation.h>

// Platform code used by clang for iOS.
#define SF_PLATFORM_IOS 2u

__attribute__((weak))
int __isPlatformVersionAtLeast(unsigned int platform,
                               unsigned int major,
                               unsigned int minor,
                               unsigned int subminor) {
    if (platform != SF_PLATFORM_IOS) {
        return 1;
    }
    NSOperatingSystemVersion version =
        [[NSProcessInfo processInfo] operatingSystemVersion];
    if ((unsigned int)version.majorVersion != major) {
        return (unsigned int)version.majorVersion > major;
    }
    if ((unsigned int)version.minorVersion != minor) {
        return (unsigned int)version.minorVersion > minor;
    }
    return (unsigned int)version.patchVersion >= subminor;
}
