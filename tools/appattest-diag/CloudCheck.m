#import <CloudKit/CloudKit.h>
#import "Probes.h"
#import "ProbePolicy.h"

_Static_assert(CKAccountStatusAvailable == 1 && CKAccountStatusRestricted == 2 &&
               CKAccountStatusNoAccount == 3 && CKAccountStatusTemporarilyUnavailable == 4,
               "Review the account status mapping when changing SDKs");

static BOOL AccountAPI(void) {
    return [CKContainer respondsToSelector:@selector(defaultContainer)] &&
           [CKContainer instancesRespondToSelector:@selector(accountStatusWithCompletionHandler:)];
}

void CheckCloudKit(S9Reply reply) {
    // Weak linking covers images where CloudKit is not installed.
    if (![CKContainer class]) reply(@"missing", nil);
    else reply(AccountAPI() ? @"present" : @"incomplete", nil);
}

void CheckDriveSignal(S9Reply reply) {
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files respondsToSelector:@selector(ubiquityIdentityToken)]) {
        reply(@"missing", nil);
        return;
    }
    // Only a presence bit. Never serialize, compare, print or persist the token.
    // A nil result is ambiguous and must not be mapped to CKAccountStatusNoAccount.
    reply(files.ubiquityIdentityToken != nil ? @"detected" : @"indeterminate", nil);
}

void CheckCloudAccount(S9Reply reply) {
    if (!AccountAPI()) {
        reply(@"missing", nil);
        return;
    }
    // defaultContainer requires a provisioned CloudKit target. The standalone
    // HakiOS build has no Apple container, so do not instantiate one there.
    // A provisioned Xcode target can opt in. This flag grants no permissions.
    if (![[NSBundle.mainBundle objectForInfoDictionaryKey:@"S9CloudKitProvisioned"] boolValue]) {
        reply(@"not_configured", nil);
        return;
    }
    CKContainer *container = [CKContainer defaultContainer];
    if (!container) {
        reply(@"indeterminate", nil);
        return;
    }
    [container accountStatusWithCompletionHandler:^(CKAccountStatus status, NSError *error) {
        NSNumber *code = [error.domain isEqualToString:CKErrorDomain] ? @(error.code) : nil;
        reply([NSString stringWithUTF8String:AccountState((int)status, error != nil)], code);
    }];
}
