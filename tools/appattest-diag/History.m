#import "History.h"
#import "HistoryPolicy.h"

static BOOL Matches(id value, NSString *pattern) {
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length] > 32) return NO;
    return [value rangeOfString:pattern options:NSRegularExpressionSearch].length == [value length];
}

static BOOL IsTimestamp(id value) {
    return Matches(value, @"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z");
}

static BOOL IsCode(id number) {
    if (![number isKindOfClass:NSNumber.class]) return NO;
    CFNumberRef n = (__bridge CFNumberRef)number;
    return CFGetTypeID(n) == CFNumberGetTypeID() && !CFNumberIsFloatType(n) &&
           [number longLongValue] >= INT32_MIN && [number longLongValue] <= INT32_MAX;
}

@implementation S9Run {
    NSDictionary *_archive;
    HistorySnapshot _snapshot;
}

// Recheck the entire projection when restoring disk data. Do not display or
// re-export a malformed cache or any additional fields from the source file.
- (instancetype)initWithArchive:(NSDictionary *)archive {
    if (!(self = [super init])) return nil;
    if (![archive isKindOfClass:NSDictionary.class] || archive.count != 3 ||
        !IsTimestamp(archive[@"started"]) || !Matches(archive[@"version"], @"[0-9]{1,3}\\.[0-9]{1,3}")) return nil;
    NSArray *rows = archive[@"rows"];
    if (![rows isKindOfClass:NSArray.class] || rows.count > HFields + HMaxEntries) return nil;
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        NSNumber *code = row[@"code"];
        if (row.count != (code ? 5u : 4u) || (code && !IsCode(code)) ||
            !IsTimestamp(row[@"timestamp"])) return nil;
        for (NSString *key in @[@"event", @"api", @"state"]) {
            if (!Matches(row[key], @"[a-z_]+")) return nil;
        }
        NSString *key = [NSString stringWithFormat:@"%@.%@", row[@"event"], row[@"api"]];
        if (!HistoryAdd(&_snapshot, key.UTF8String, [row[@"state"] UTF8String],
                        code != nil, code.intValue)) return nil;
    }
    if (!HistoryComplete(&_snapshot)) return nil;
    _archive = [archive copy];
    return self;
}

- (NSDictionary *)archive { return _archive; }

- (NSDictionary *)info {
    return @{@"started":_archive[@"started"], @"version":_archive[@"version"]};
}

- (NSData *)jsonLines {
    return [S9Report jsonLinesForArchive:_archive];
}

- (NSDictionary *)valueForField:(NSUInteger)index {
    if (index >= HFields) return nil;
    HistoryReading *value = &_snapshot.values[index];
    if (!*value->state) return nil;
    NSMutableDictionary *row = [@{@"state":@(value->state)} mutableCopy];
    if (value->hasCode) row[@"code"] = @(value->code);
    if (index == HDeviceLog || index == HCloudLog) {
        HistoryLog *log = &_snapshot.logs[index-HDeviceLog];
        NSMutableArray *codes = [NSMutableArray array];
        for (int i = 0; i < log->count; i++) [codes addObject:@(log->codes[i])];
        row[@"codes"] = codes;
        row[@"faults"] = @(log->faults);
    }
    return row;
}

- (NSArray<NSDictionary *> *)changesFrom:(S9Run *)before {
    NSMutableArray *rows = [NSMutableArray array];
    NSUInteger compared = 0;
    for (int i = 0; i < HFields; i++) {
        if (!*_snapshot.values[i].state && !*before->_snapshot.values[i].state) continue;
        compared++;
        if (HistoryEqual(&before->_snapshot, &_snapshot, i)) continue;
        [rows addObject:@{@"event":@"change", @"field":@(HistoryFields[i].key),
                          @"before":[before valueForField:i] ?: NSNull.null,
                          @"after":[self valueForField:i] ?: NSNull.null}];
    }
    [rows addObject:@{@"event":@"summary", @"schema":@"s9check-diff/1",
                      @"before":before.info, @"after":self.info, @"compared":@(compared),
                      @"changed":@(rows.count), @"unchanged":@(compared - rows.count)}];
    return rows;
}
@end

static BOOL MissingFile(NSError *error) {
    return [error.domain isEqualToString:NSCocoaErrorDomain] &&
           (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError);
}

static const NSUInteger MaxBytes = 256 * 1024;

@implementation S9History {
    NSURL *_file;
    __weak S9Report *_latest;
    BOOL _readFailed;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _runs = @[];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *dir = [fm URLForDirectory:NSCachesDirectory inDomain:NSUserDomainMask
                   appropriateForURL:nil create:YES error:nil];
    _file = [dir URLByAppendingPathComponent:@"S9Check-history-v1.json"];
    if (!_file) { _memoryOnly = YES; return self; }
    NSError *error = nil;
    NSDictionary *attr = [fm attributesOfItemAtPath:_file.path error:&error];
    if (!attr && MissingFile(error)) return self;
    _readFailed = _memoryOnly = YES;
    if (!attr || ![attr[NSFileType] isEqual:NSFileTypeRegular] || [attr fileSize] > MaxBytes) return self;
    NSData *data = [NSData dataWithContentsOfURL:_file];
    if (!data.length || data.length > MaxBytes) return self;
    NSArray *items = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![items isKindOfClass:NSArray.class] || items.count > HLimit) return self;
    NSMutableArray *loaded = [NSMutableArray array];
    for (NSDictionary *item in items) {
        S9Run *run = [[S9Run alloc] initWithArchive:item];
        if (!run) return self;
        [loaded addObject:run];
    }
    _runs = [loaded copy];
    _readFailed = _memoryOnly = NO;
    return self;
}

- (void)record:(S9Report *)report {
    S9Run *run = [[S9Run alloc] initWithArchive:report.archive];
    if (!run) { _memoryOnly = YES; return; }
    // Only a later P7 result from the exact same report replaces the first row.
    // Timestamps alone collide when two checks start within a second.
    HistoryTail tail = HistoryKeep(_runs.count, _latest == report);
    NSArray *older = [_runs subarrayWithRange:NSMakeRange(tail.start, tail.length)];
    _runs = [@[run] arrayByAddingObjectsFromArray:older];
    _latest = report;
    if (!_file || _readFailed) return;
    NSMutableArray *archives = [NSMutableArray array];
    for (S9Run *entry in _runs) [archives addObject:entry.archive];
    NSData *json = [NSJSONSerialization dataWithJSONObject:archives options:0 error:nil];
    _memoryOnly = !json.length || json.length > MaxBytes ||
                  ![json writeToURL:_file options:NSDataWritingAtomic error:nil];
}

- (BOOL)clear {
    if (_file) {
        NSError *error = nil;
        NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:_file.path error:&error];
        if (attr && ![attr[NSFileType] isEqual:NSFileTypeRegular]) return NO;
        if (!attr && !MissingFile(error)) return NO;
        if (attr && ![NSFileManager.defaultManager removeItemAtURL:_file error:&error] &&
            !MissingFile(error)) return NO;
    }
    _runs = @[];
    _latest = nil;
    _readFailed = NO;
    _memoryOnly = !_file;
    return YES;
}
@end
