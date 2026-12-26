// P11: a gated, chained App Attest attempt (generateKey -> attestKey ->
// generateAssertion). It exists to locate the first failing step on a
// device with no Secure Enclave, where the support getters alone say
// nothing. The key identifier and every attestation/assertion byte stay
// in memory: reports carry only the stage, a fixed state label and, for
// DeviceCheck-domain errors, the numeric DCError code.
#import <DeviceCheck/DeviceCheck.h>
#import <Security/Security.h>
#import "Probes.h"

static const int AttestStepSeconds = 12;

static NSNumber *DCCode(NSError *error) {
    return error && [error.domain isEqualToString:DCErrorDomain] ? @(error.code) : nil;
}

static NSData *RandomHash(void) {
    NSMutableData *hash = [NSMutableData dataWithLength:32];
    if (SecRandomCopyBytes(kSecRandomDefault, hash.length, hash.mutableBytes) != errSecSuccess) {
        return nil;
    }
    return hash;
}

typedef NS_ENUM(NSInteger, AttestStage) { AttestGenerate, AttestAttest, AttestAssert, AttestEnd };

@interface S9AttestSession : NSObject
@property(nonatomic, copy) S9SyncUpdate update;
@property(nonatomic, copy) NSString *keyId;
@property(nonatomic) AttestStage step;
@property(nonatomic) BOOL answered;
- (void)start;
@end

@implementation S9AttestSession

- (void)start {
    self.step = AttestGenerate;
    [self issue:AttestGenerate];
}

- (void)finish:(AttestStage)stage state:(NSString *)state code:(NSNumber *)code {
    if (self.answered || stage != self.step) return;
    self.answered = YES;
    NSString *name = stage == AttestGenerate ? @"generate" : stage == AttestAttest ? @"attest" : @"assert";
    self.update(name, state, code);
    if (![state isEqualToString:@"ok"]) {
        self.update(@"result", @"error", nil);
        self.update = nil;
        return;
    }
    self.step = (AttestStage)(stage + 1);
    if (self.step == AttestEnd) {
        self.update(@"result", @"passed", nil);
        self.update = nil;
        return;
    }
    [self issue:self.step];
}

- (void)issue:(AttestStage)stage {
    self.answered = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, AttestStepSeconds * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ [self finish:stage state:@"timeout" code:nil]; });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            void (^done)(NSString *, NSNumber *, NSString *) = ^(NSString *state, NSNumber *code, NSString *keyId) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (keyId) self.keyId = keyId;
                    [self finish:stage state:state code:code];
                });
            };
            @try {
                if (![DCAppAttestService respondsToSelector:@selector(sharedService)] ||
                    ![DCAppAttestService.sharedService respondsToSelector:@selector(generateKeyWithCompletionHandler:)]) {
                    done(@"missing", nil, nil);
                    return;
                }
                DCAppAttestService *service = DCAppAttestService.sharedService;
                if (stage == AttestGenerate) {
                    if (!service.isSupported) {
                        done(@"unsupported", nil, nil);
                        return;
                    }
                    [service generateKeyWithCompletionHandler:^(NSString *keyId, NSError *error) {
                        done(error || !keyId.length ? @"error" : @"ok", DCCode(error),
                             error ? nil : keyId);
                    }];
                } else if (stage == AttestAttest) {
                    NSData *hash = RandomHash();
                    if (!hash || !self.keyId) {
                        done(@"exception", nil, nil);
                        return;
                    }
                    [service attestKey:self.keyId clientDataHash:hash
                     completionHandler:^(NSData *attestation, NSError *error) {
                         done(error || !attestation.length ? @"error" : @"ok", DCCode(error), nil);
                     }];
                } else {
                    NSData *hash = RandomHash();
                    if (!hash || !self.keyId) {
                        done(@"exception", nil, nil);
                        return;
                    }
                    [service generateAssertion:self.keyId clientDataHash:hash
                             completionHandler:^(NSData *assertion, NSError *error) {
                                 done(error || !assertion.length ? @"error" : @"ok", DCCode(error), nil);
                             }];
                }
            } @catch (__unused NSException *exception) {
                done(@"exception", nil, nil);
            }
        }
    });
}
@end

void StartAttestProbe(S9SyncUpdate update) {
    S9AttestSession *session = [S9AttestSession new];
    session.update = update;
    [session start];
}
