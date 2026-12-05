//
//  SFLicense.h
//  AudioRecorderSoundEffects
//
//  Offline trial + device-bound activation code.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// NO once the trial has ended without activation: all effects are neutralised.
BOOL SFLicenseAllowsEffects(void);
BOOL SFLicenseIsActivated(void);
BOOL SFLicenseIsExpired(void);
// -1 = trial over, 0 = activated / unlimited.
NSInteger SFLicenseTrialDaysLeft(void);

// "ABCD-EFGH": show it to the user; feed it to the keygen to make a code.
NSString *SFLicenseDeviceCode(void);
// "ABCDE-FGHIJ".  Returns YES and persists on success.
BOOL SFLicenseActivateWithCode(NSString *code);
NSString *SFLicenseStatusText(void);
// Re-reads defaults into the atomics used by the realtime paths.  Call from the
// main thread at launch, periodically, and after activation.
void SFLicenseRefresh(void);

NS_ASSUME_NONNULL_END
