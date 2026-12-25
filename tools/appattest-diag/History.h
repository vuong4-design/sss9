#import <Foundation/Foundation.h>
#import "Report.h"

@interface S9Run : NSObject
@property(nonatomic, readonly) NSDictionary *info;
- (NSDictionary *)valueForField:(NSUInteger)index;
- (NSArray<NSDictionary *> *)changesFrom:(S9Run *)before;
- (NSData *)jsonLines;
@end

// The app owns one instance on the main queue. Newest first, bounded to HLimit.
@interface S9History : NSObject
@property(nonatomic, readonly) NSArray<S9Run *> *runs;
@property(nonatomic, readonly) BOOL memoryOnly;
- (void)record:(S9Report *)report;
- (BOOL)clear;
@end
