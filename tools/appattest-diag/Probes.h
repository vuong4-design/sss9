#import <Foundation/Foundation.h>

// A result contains a fixed status label and at most one numeric error code.
typedef void (^S9Reply)(NSString *state, NSNumber *code);
typedef void (^S9Probe)(S9Reply reply);
void CheckCloudKit(S9Reply reply);
void CheckCloudAccount(S9Reply reply);
void CheckDriveSignal(S9Reply reply);
void CheckLocalKeychain(S9Reply reply);

// P7 starts only on explicit user action, after the account preflight.
typedef void (^S9SyncUpdate)(NSString *stage, NSString *state, NSNumber *code);
void StartCloudSync(S9SyncUpdate update);

// P11 likewise: explicit action only; stages generate/attest/assert/result.
void StartAttestProbe(S9SyncUpdate update);
