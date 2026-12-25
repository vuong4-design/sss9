#import "AppLog.h"
#import <OSLog/OSLog.h>

// An iOS app can read only its own log store, not devicecheckd's.
static NSString *Scan(NSDate *since, NSMutableArray *records, NSMutableOrderedSet *codes,
                      NSMutableOrderedSet *cloudCodes) {
    OSLogStore *store = [OSLogStore storeWithScope:OSLogStoreCurrentProcessIdentifier error:nil];
    if (!store) return @"unavailable";
    OSLogEnumerator *entries = [store entriesEnumeratorWithOptions:0
                              position:[store positionWithDate:since] predicate:nil error:nil];
    if (!entries) return @"unavailable";

    NSString *pattern = @"\\b(?:DCErrorDomain|com\\.apple\\.devicecheck\\.error|DeviceCheck\\.DCError)"
                         "\\b[\"']?(?:\\s*[,;:])?\\s*(?:error\\s+|[\"']?code[\"']?\\s*[:=]\\s*[\"']?)(-?[0-9]{1,9})\\b";
    NSRegularExpression *domain = [NSRegularExpression regularExpressionWithPattern:pattern
                                   options:NSRegularExpressionCaseInsensitive error:nil];
    if (!domain) return @"unavailable";
    NSISO8601DateFormatter *utc = [NSISO8601DateFormatter new];
    NSUInteger examined = 0;
    for (OSLogEntry *entry in entries) {
        @autoreleasepool {
            if (++examined > 2048 || records.count >= 32) return @"partial";
            if ([entry.date compare:since] == NSOrderedAscending ||
                ![entry isKindOfClass:OSLogEntryLog.class]) continue;
            OSLogEntryLog *log = (OSLogEntryLog *)entry;
            NSString *message = log.composedMessage;
            if (!message || [message containsString:@"S9DC/1"] || [message containsString:@"S9IC/1"]) continue;
            NSTextCheckingResult *match = [domain firstMatchInString:message options:0
                                           range:NSMakeRange(0, MIN(message.length, 8192))];
            NSString *api = @"device_check";
            NSNumber *code = nil;
            if (match) {
                code = @([[message substringWithRange:[match rangeAtIndex:1]] integerValue]);
                [codes addObject:code];
            } else if (!(log.level >= OSLogEntryLogLevelError &&
                         ([log.subsystem.lowercaseString hasPrefix:@"com.apple.devicecheck"] ||
                          [log.sender isEqualToString:@"DeviceCheck"]))) {
                if (!CloudLogEvent(log, &code)) continue;
                api = @"cloudkit";
                if (code) [cloudCodes addObject:code];
            }
            NSMutableDictionary *row = [@{@"event":@"log_entry", @"api":api,
                                           @"state":code ? @"error" : @"fault",
                                           @"timestamp":[utc stringFromDate:log.date]} mutableCopy];
            if (code) row[@"code"] = code;
            [records addObject:row];
        }
    }
    return @"ok";
}

void ReadAppLog(NSDate *since, AppLogResult completion) {
    __block BOOL done = NO;
    AppLogResult finish = ^(NSString *state, NSArray *records, NSArray *codes, NSArray *cloudCodes) {
        if (done) return;
        done = YES;
        completion(state, records, codes, cloudCodes);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ finish(@"timeout", @[], @[], @[]); });
    // Allow the system logger to flush without blocking the UI.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 750 * NSEC_PER_MSEC),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSMutableArray *records = [NSMutableArray array];
            NSMutableOrderedSet *codes = [NSMutableOrderedSet orderedSet];
            NSMutableOrderedSet *cloudCodes = [NSMutableOrderedSet orderedSet];
            NSString *state;
            @try {
                state = Scan(since, records, codes, cloudCodes);
            } @catch (__unused NSException *exception) {
                state = records.count ? @"partial" : @"unavailable";
            }
            dispatch_async(dispatch_get_main_queue(), ^{ finish(state, records, codes.array, cloudCodes.array); });
        }
    });
}
