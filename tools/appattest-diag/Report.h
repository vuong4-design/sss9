#import <Foundation/Foundation.h>

// One local run. Only bounded labels, numeric error codes and UTC timestamps
// pass through this interface. Data from CloudKit records never enters it.
@interface S9Report : NSObject
- (instancetype)initWithStart:(NSDate *)date;
- (void)add:(NSString *)event api:(NSString *)api state:(NSString *)state code:(NSNumber *)code;
- (void)addLogRows:(NSArray<NSDictionary *> *)rows;
- (NSString *)plainText;
- (NSData *)jsonLines;
- (NSDictionary *)archive;
+ (NSData *)jsonLinesForArchive:(NSDictionary *)archive;
@end

NSData *S9JSONLines(NSArray<NSDictionary *> *rows);
