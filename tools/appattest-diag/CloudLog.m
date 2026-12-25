#import "AppLog.h"
#import <OSLog/OSLog.h>

// Only the numeric CloudKit code or a fixed fault label can leave this function.
// A generic account, NSURLError or Keychain error is not a CKError.
NSString *CloudLogEvent(OSLogEntryLog *entry, NSMutableOrderedSet<NSNumber *> *codes) {
    static NSRegularExpression *domain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *pattern = @"\\bCKErrorDomain\\b[\"']?(?:\\s*[,;:])?\\s*"
                             "(?:error\\s+|[\"']?code[\"']?\\s*[:=]\\s*[\"']?)(-?[0-9]{1,9})\\b";
        domain = [NSRegularExpression regularExpressionWithPattern:pattern
                  options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSString *text = entry.composedMessage;
    NSTextCheckingResult *match = [domain firstMatchInString:text options:0
                                   range:NSMakeRange(0, MIN(text.length, 8192))];
    if (match) {
        NSNumber *code = @([[text substringWithRange:[match rangeAtIndex:1]] integerValue]);
        [codes addObject:code];
        return [NSString stringWithFormat:@"CKErrorDomain Code=%@", code];
    }
    if (entry.level < OSLogEntryLogLevelError) return nil;
    NSString *subsystem = entry.subsystem.lowercaseString;
    if ([entry.sender isEqualToString:@"CloudKit"] ||
        [subsystem isEqualToString:@"com.apple.cloudkit"] || [subsystem hasPrefix:@"com.apple.cloudkit."] ||
        [subsystem isEqualToString:@"com.apple.icloud"] || [subsystem hasPrefix:@"com.apple.icloud."]) {
        return @"CloudKit fault";
    }
    return nil;
}
