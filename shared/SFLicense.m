//
//  SFLicense.m
//  AudioRecorderSoundEffects
//

#import "SFLicense.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonHMAC.h>
#import <string.h>

// Trial length in days.  Change here (rebuild) if you want another period.
static const NSInteger kSFTrialDays = 7;

// Keep this in sync with tools/gen_license.py.  It is embedded in the dylib,
// so treat it as obfuscation, not strong DRM.
static NSString *const kSFSecret = @"SF-LICENSE-2026-laoWang-9f3a7c1e5b2d4f60";
static NSString *const kSFAlphabet = @"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

static NSUserDefaults *SFLicenseDefaults(void) {
    static NSUserDefaults *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *bundle = [NSBundle mainBundle].bundleIdentifier ?: @"unknown";
        NSString *suite = [@"com.trae.soundeffects.license."
                           stringByAppendingString:bundle];
        defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    });
    return defaults;
}

static NSData *SFLicenseHMAC(NSString *message) {
    const char *key = kSFSecret.UTF8String;
    const char *msg = message.UTF8String;
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key, strlen(key), msg, strlen(msg), out);
    return [NSData dataWithBytes:out length:sizeof(out)];
}

static NSString *SFLicenseBase32(NSData *data, NSUInteger count) {
    const uint8_t *bytes = data.bytes;
    NSMutableString *text = [NSMutableString string];
    uint32_t buffer = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < data.length && text.length < count; i++) {
        buffer = (buffer << 8) | bytes[i];
        bits += 8;
        while (bits >= 5 && text.length < count) {
            bits -= 5;
            unichar ch = [kSFAlphabet characterAtIndex:(buffer >> bits) & 31];
            [text appendFormat:@"%C", ch];
        }
    }
    if (bits > 0 && text.length < count) {
        unichar ch = [kSFAlphabet characterAtIndex:(buffer << (5 - bits)) & 31];
        [text appendFormat:@"%C", ch];
    }
    return text;
}

static NSString *SFLicenseSeed(void) {
    NSString *uuid = [UIDevice currentDevice].identifierForVendor.UUIDString;
    NSUserDefaults *defaults = SFLicenseDefaults();
    if (uuid.length == 0) {
        uuid = [defaults stringForKey:@"SFLicenseSeed"];
        if (uuid.length == 0) {
            uuid = [NSUUID UUID].UUIDString;
            [defaults setObject:uuid forKey:@"SFLicenseSeed"];
        }
    }
    return uuid;
}

static NSString *SFLicenseMachineRaw(void) {
    NSString *seed = [@"machine|" stringByAppendingString:SFLicenseSeed()];
    return SFLicenseBase32(SFLicenseHMAC(seed), 8);
}

static NSString *SFLicenseExpectedCode(void) {
    NSString *message = [@"activate|" stringByAppendingString:SFLicenseMachineRaw()];
    return SFLicenseBase32(SFLicenseHMAC(message), 10);
}

static NSTimeInterval SFLicenseFirstRun(void) {
    NSUserDefaults *defaults = SFLicenseDefaults();
    double value = [defaults doubleForKey:@"SFLicenseFirstRun"];
    if (value <= 0.0) {
        value = [NSDate date].timeIntervalSince1970;
        [defaults setDouble:value forKey:@"SFLicenseFirstRun"];
        [defaults synchronize];
    }
    return value;
}

// Cached for the realtime audio paths: never touch NSUserDefaults off the
// main thread.
static volatile int gSFLicenseAllowed = 1;
static volatile int gSFLicenseActivated = 0;

void SFLicenseRefresh(void) {
    NSUserDefaults *defaults = SFLicenseDefaults();
    BOOL activated = [defaults boolForKey:@"SFLicenseActivated"];
    double first = [defaults doubleForKey:@"SFLicenseFirstRun"];
    if (first <= 0.0) {
        first = [NSDate date].timeIntervalSince1970;
        [defaults setDouble:first forKey:@"SFLicenseFirstRun"];
        [defaults synchronize];
    }
    BOOL expired = NO;
    if (!activated && first > 0.0) {
        double deadline = first + (double)kSFTrialDays * 86400.0;
        expired = [NSDate date].timeIntervalSince1970 > deadline;
    }
    __atomic_store_n(&gSFLicenseActivated, activated ? 1 : 0, __ATOMIC_RELEASE);
    __atomic_store_n(&gSFLicenseAllowed, expired ? 0 : 1, __ATOMIC_RELEASE);
}

BOOL SFLicenseIsActivated(void) {
    return __atomic_load_n(&gSFLicenseActivated, __ATOMIC_ACQUIRE) != 0;
}

NSInteger SFLicenseTrialDaysLeft(void) {
    if ([SFLicenseDefaults() boolForKey:@"SFLicenseActivated"]) {
        return 0;
    }
    double deadline = SFLicenseFirstRun() + (double)kSFTrialDays * 86400.0;
    double left = deadline - [NSDate date].timeIntervalSince1970;
    if (left <= 0.0) {
        return -1;
    }
    return (NSInteger)ceil(left / 86400.0);
}

BOOL SFLicenseIsExpired(void) {
    return !SFLicenseAllowsEffects();
}

BOOL SFLicenseAllowsEffects(void) {
    return __atomic_load_n(&gSFLicenseAllowed, __ATOMIC_ACQUIRE) != 0;
}

NSString *SFLicenseDeviceCode(void) {
    NSString *raw = SFLicenseMachineRaw();
    return [NSString stringWithFormat:@"%@-%@",
            [raw substringToIndex:4], [raw substringFromIndex:4]];
}

BOOL SFLicenseActivateWithCode(NSString *code) {
    NSString *normalized = [[code uppercaseString]
        stringByReplacingOccurrencesOfString:@"-" withString:@""];
    normalized = [normalized stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (normalized.length != 10) {
        return NO;
    }
    if (![normalized isEqualToString:SFLicenseExpectedCode()]) {
        return NO;
    }
    NSUserDefaults *defaults = SFLicenseDefaults();
    [defaults setBool:YES forKey:@"SFLicenseActivated"];
    [defaults setObject:normalized forKey:@"SFLicenseCode"];
    [defaults synchronize];
    SFLicenseRefresh();
    return YES;
}

NSString *SFLicenseStatusText(void) {
    if (SFLicenseIsActivated()) {
        return @"已激活";
    }
    NSInteger days = SFLicenseTrialDaysLeft();
    if (days < 0) {
        return @"试用已结束";
    }
    return [NSString stringWithFormat:@"试用剩 %ld 天", (long)days];
}
