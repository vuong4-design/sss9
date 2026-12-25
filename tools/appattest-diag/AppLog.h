#import <Foundation/Foundation.h>

@class OSLogEntryLog;
NSString *CloudLogEvent(OSLogEntryLog *entry, NSMutableOrderedSet<NSNumber *> *codes);

// completion runs once on the main queue, with sanitized records only.
typedef void (^AppLogResult)(NSString *state, NSArray<NSString *> *records,
                             NSArray<NSNumber *> *deviceCodes, NSArray<NSNumber *> *cloudCodes);
void ReadAppLog(NSDate *since, AppLogResult completion);
