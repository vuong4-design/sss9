#import "Report.h"

// The legacy text format is also the serial console protocol.
static NSString *Marker(NSDictionary *row) {
    NSString *event = row[@"event"], *key = row[@"api"], *state = row[@"state"];
    NSString *suffix = row[@"code"] ? [NSString stringWithFormat:@" code=%@", row[@"code"]] : @"";
    BOOL device = [key isEqualToString:@"app_attest"] || [key isEqualToString:@"device_check"];
    NSString *source = device ? @"S9DC/1" : @"S9IC/1";
    NSString *body;
    if ([event isEqualToString:@"log_entry"]) {
        if (row[@"code"]) {
            body = [NSString stringWithFormat:@"%@ Code=%@", device ? @"DCErrorDomain" : @"CKErrorDomain", row[@"code"]];
        } else {
            body = device ? @"DeviceCheck fault" : @"CloudKit fault";
        }
    } else if ([event isEqualToString:@"log"]) {
        body = [@"log=" stringByAppendingString:state];
    } else if ([event isEqualToString:@"sync"]) {
        body = [NSString stringWithFormat:@"sync=%@ state=%@%@", key, state, suffix];
    } else {
        body = [NSString stringWithFormat:@"api=%@ state=%@%@", key, state, suffix];
    }
    return [NSString stringWithFormat:@"%@ %@ utc=%@", source, body, row[@"timestamp"]];
}

@implementation S9Report {
    NSISO8601DateFormatter *_utc;
    NSString *_started;
    NSMutableArray<NSDictionary *> *_rows;
}

- (instancetype)initWithStart:(NSDate *)date {
    if ((self = [super init])) {
        _utc = [NSISO8601DateFormatter new];
        _started = [_utc stringFromDate:date];
        _rows = [NSMutableArray array];
    }
    return self;
}

- (void)add:(NSString *)event api:(NSString *)api state:(NSString *)state code:(NSNumber *)code {
    // Replace the initial "not_run" marker when the user starts the test.
    if ([event isEqualToString:@"sync"] && [api isEqualToString:@"account"] &&
        [_rows.lastObject[@"state"] isEqualToString:@"not_run"]) [_rows removeLastObject];
    NSMutableDictionary *row = [@{@"event":event, @"api":api, @"state":state,
                                   @"timestamp":[_utc stringFromDate:[NSDate date]]} mutableCopy];
    if (code) row[@"code"] = code;
    [_rows addObject:row];
    NSLog(@"%@", Marker(row));
}

- (void)addLogRows:(NSArray<NSDictionary *> *)rows {
    // These are filtered app-local events. Do not write them back to the system log.
    [_rows addObjectsFromArray:rows];
}

- (NSString *)plainText {
    NSMutableArray *lines = [NSMutableArray array];
    for (NSDictionary *row in _rows) [lines addObject:Marker(row)];
    return [lines componentsJoinedByString:@"\n"];
}

- (NSDictionary *)archive {
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    return @{@"started":_started, @"version":version ?: @"unknown", @"rows":[_rows copy]};
}

- (NSData *)jsonLines {
    return [S9Report jsonLinesForArchive:self.archive];
}

+ (NSData *)jsonLinesForArchive:(NSDictionary *)archive {
    NSArray *rows = archive[@"rows"];
    NSMutableDictionary *counts = [@{@"probe":@0, @"log":@0, @"log_entry":@0, @"sync":@0} mutableCopy];
    NSMutableDictionary *states = [NSMutableDictionary dictionary];
    NSMutableDictionary *logs = [NSMutableDictionary dictionary];
    NSString *sync = @"not_run";
    for (NSDictionary *row in rows) {
        NSString *event = row[@"event"], *key = row[@"api"];
        counts[event] = @([counts[event] unsignedIntegerValue] + 1);
        if ([event isEqualToString:@"probe"]) states[key] = row[@"state"];
        if ([event isEqualToString:@"log"]) logs[key] = row[@"state"];
        if ([event isEqualToString:@"sync"] && [key isEqualToString:@"result"]) sync = row[@"state"];
    }
    NSString *exported = [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]];
    NSDictionary *summary = @{@"event":@"summary", @"schema":@"s9check/1", @"version":archive[@"version"],
                              @"started":archive[@"started"], @"exported":exported,
                              @"counts":counts, @"probes":states, @"logs":logs, @"sync":sync};
    return S9JSONLines([rows arrayByAddingObject:summary]);
}
@end

NSData *S9JSONLines(NSArray<NSDictionary *> *rows) {
    NSMutableData *data = [NSMutableData data];
    for (NSDictionary *row in rows) {
        NSData *line = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
        if (!line) return nil;
        [data appendData:line];
        [data appendBytes:"\n" length:1];
    }
    return data;
}
