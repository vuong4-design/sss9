#import <CloudKit/CloudKit.h>
#import "Probes.h"
#import "SyncPolicy.h"

static NSString *const ProbeType = @"S9CheckProbe";
static const int StepSeconds = 12;

static NSNumber *ErrorCode(NSError *error) {
    return [error.domain isEqualToString:CKErrorDomain] ? @(error.code) : nil;
}

// A run has no input for a record ID, database or payload. It can reference
// only its own freshly generated item in the app's default private database.
@interface S9SyncSession : NSObject {
    SyncRun _run;
}
@property(nonatomic, copy) S9SyncUpdate update;
@property(nonatomic, strong) CKDatabase *database;
@property(nonatomic, strong) CKRecordID *identifier;
@property(nonatomic, copy) NSString *sample;
- (void)start;
@end

@implementation S9SyncSession
- (void)start {
    _run = (SyncRun){.step = SyncAccount};
    [self issue:SyncAccount];
}

// All state transitions and UI notifications run on the main queue.
- (void)finish:(SyncStep)step reply:(SyncReply)reply code:(NSNumber *)code {
    if (!AdvanceSync(&_run, step, reply)) {
        if (step == SyncSave && reply == SyncOK && _run.lateSave) {
            // A confirmed write came back after timeout. Clean up without
            // changing the already delivered, conservative timeout report.
            _run.lateSave = false;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                @try {
                    [self.database deleteRecordWithID:self.identifier
                      completionHandler:^(__unused CKRecordID *item, __unused NSError *error) {}];
                } @catch (__unused NSException *exception) {}
            });
        }
        return;
    }
    self.update([NSString stringWithUTF8String:SyncStepName(step)],
                [NSString stringWithUTF8String:SyncReplyName(reply)], code);
    if (_run.step == SyncEnd) {
        self.update(@"result", [NSString stringWithUTF8String:_run.outcome], nil);
        self.update = nil;
    } else {
        [self issue:_run.step];
    }
}

- (void)issue:(SyncStep)step {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + StepSeconds;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, StepSeconds * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ [self finish:step reply:SyncTimeout code:nil]; });
    void (^done)(SyncReply, NSNumber *) = ^(SyncReply reply, NSNumber *code) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish:step reply:reply code:code]; });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            @try {
                if (NSProcessInfo.processInfo.systemUptime >= deadline) {
                    done(SyncTimeout, nil);
                    return;
                }
                switch (step) {
                    case SyncAccount: {
                        // Repeat the P4 entitlement/configuration and account checks
                        // immediately before use, even if the screen still says available.
                        CheckCloudAccount(^(NSString *state, NSNumber *code) {
                            done([state isEqualToString:@"available"] ? SyncOK : SyncBlocked, code);
                        });
                        break;
                    }
                    case SyncSave: {
                        self.database = [CKContainer defaultContainer].privateCloudDatabase;
                        self.identifier = [[CKRecordID alloc] initWithRecordName:NSUUID.UUID.UUIDString];
                        self.sample = NSUUID.UUID.UUIDString;
                        if (!self.database || !self.identifier || !self.sample ||
                            ![self.database respondsToSelector:@selector(saveRecord:completionHandler:)] ||
                            ![self.database respondsToSelector:@selector(fetchRecordWithID:completionHandler:)] ||
                            ![self.database respondsToSelector:@selector(deleteRecordWithID:completionHandler:)]) {
                            done(SyncError, nil);
                            return;
                        }
                        CKRecord *probe = [[CKRecord alloc] initWithRecordType:ProbeType recordID:self.identifier];
                        probe[@"sample"] = self.sample;
                        if (!probe) { done(SyncError, nil); return; }
                        if (NSProcessInfo.processInfo.systemUptime >= deadline) {
                            done(SyncTimeout, nil);
                            return;
                        }
                        [self.database saveRecord:probe completionHandler:^(CKRecord *saved, NSError *error) {
                            BOOL created = !error && [saved.recordID isEqual:self.identifier] &&
                                           [saved.recordType isEqualToString:ProbeType];
                            done(created ? SyncOK : SyncError, ErrorCode(error));
                        }];
                        break;
                    }
                    case SyncFetch:
                    case SyncVerify: {
                        [self.database fetchRecordWithID:self.identifier
                          completionHandler:^(CKRecord *record, NSError *error) {
                            NSNumber *code = ErrorCode(error);
                            if (step == SyncVerify) {
                                BOOL absent = !record && code.integerValue == CKErrorUnknownItem;
                                done(absent ? SyncAbsent : SyncError, absent ? nil : code);
                            } else if (error || !record) {
                                done(SyncError, code);
                            } else {
                                BOOL same = [record.recordID isEqual:self.identifier] &&
                                            [record.recordType isEqualToString:ProbeType] &&
                                            [self.sample isEqual:record[@"sample"]];
                                done(same ? SyncOK : SyncDifferent, nil);
                            }
                        }];
                        break;
                    }
                    case SyncDelete: {
                        [self.database deleteRecordWithID:self.identifier
                          completionHandler:^(CKRecordID *deleted, NSError *error) {
                            BOOL matched = !error && [deleted isEqual:self.identifier];
                            done(matched ? SyncOK : SyncError, ErrorCode(error));
                        }];
                        break;
                    }
                    case SyncEnd: break;
                }
            } @catch (__unused NSException *exception) {
                done(SyncError, nil);
            }
        }
    });
}
@end

void StartCloudSync(S9SyncUpdate update) {
    S9SyncSession *session = [S9SyncSession new];
    session.update = update;
    [session start];
}
