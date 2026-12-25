#import <Foundation/Foundation.h>

// A result contains a fixed status label and at most one numeric error code.
typedef void (^S9Reply)(NSString *state, NSNumber *code);
typedef void (^S9Probe)(S9Reply reply);
void CheckCloudKit(S9Reply reply);
void CheckCloudAccount(S9Reply reply);
void CheckDriveSignal(S9Reply reply);
void CheckLocalKeychain(S9Reply reply);
