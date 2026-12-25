#import <Foundation/Foundation.h>

@class OSLogEntryLog;
BOOL CloudLogEvent(OSLogEntryLog *entry, NSNumber **outCode);

// completion runs once on the main queue, with sanitized records only.
typedef void (^AppLogResult)(NSString *state, NSArray<NSDictionary *> *records,
                             NSArray<NSNumber *> *deviceCodes, NSArray<NSNumber *> *cloudCodes);
void ReadAppLog(NSDate *since, AppLogResult completion);
