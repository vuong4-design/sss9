#import <Security/Security.h>
#import "Probes.h"
#import "ProbePolicy.h"

static int32_t Perform(void *context, KeyStep step, bool *matches) {
    NSDictionary *test = (__bridge NSDictionary *)context;
    @try {
        switch (step) {
            case CreateItem:
                return SecItemAdd((__bridge CFDictionaryRef)test[@"add"], NULL);
            case ReadItem: {
                CFTypeRef value = NULL;
                OSStatus result = SecItemCopyMatching((__bridge CFDictionaryRef)test[@"read"], &value);
                id data = CFBridgingRelease(value);
                *matches = result == errSecSuccess && [data isEqual:test[@"sample"]];
                return result;
            }
            case DeleteItem:
                return SecItemDelete((__bridge CFDictionaryRef)test[@"identity"]);
            case VerifyAbsence:
                return SecItemCopyMatching((__bridge CFDictionaryRef)test[@"identity"], NULL);
        }
    } @catch (__unused NSException *exception) {
        // Convert exceptional reads into failures so the cleanup step still runs.
        return INT32_MIN;  // An exception has no OSStatus.
    }
    return errSecParam;
}

void CheckLocalKeychain(S9Reply reply) {
    // No access group, shared credential, account name or synchronizable item.
    // Never delete on errSecDuplicateItem. The identity is unique to this run.
    NSDictionary *identity = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"org.hakios.tools.s9check.local-test",
        (__bridge id)kSecAttrAccount: NSUUID.UUID.UUIDString,
        (__bridge id)kSecAttrSynchronizable: @NO
    };
    NSData *sample = [NSUUID.UUID.UUIDString dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary *add = [identity mutableCopy];
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    add[(__bridge id)kSecValueData] = sample;
    NSMutableDictionary *read = [identity mutableCopy];
    read[(__bridge id)kSecReturnData] = @YES;
    read[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    __attribute__((objc_precise_lifetime)) NSDictionary *test =
        @{@"identity": identity, @"add": add, @"read": read, @"sample": sample};
    KeyResult result = RunKeyTest((__bridge void *)test, Perform, errSecItemNotFound);
    reply([NSString stringWithUTF8String:result.state], result.code && result.code != INT32_MIN ? @(result.code) : nil);
}
