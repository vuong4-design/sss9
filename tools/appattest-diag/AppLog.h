#import <Foundation/Foundation.h>

// completion runs once on the main queue, with sanitized records only.
typedef void (^AppLogResult)(NSString *state, NSArray<NSString *> *records,
                             NSArray<NSNumber *> *codes);
void ReadAppLog(NSDate *since, AppLogResult completion);
