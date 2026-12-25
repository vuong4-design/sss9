// The support getters return BOOL, never NSError.
#import <DeviceCheck/DeviceCheck.h>
#import <UIKit/UIKit.h>
#import "AppLog.h"
#import "Probes.h"

static NSString *ReadSupport(BOOL appAttest) {
    @try {
        if (appAttest) {
            if (![DCAppAttestService respondsToSelector:@selector(sharedService)]) return @"missing";
            DCAppAttestService *service = [DCAppAttestService sharedService];
            if (![service respondsToSelector:@selector(isSupported)]) return @"missing";
            return [service isSupported] ? @"supported" : @"unsupported";
        }
        if (![DCDevice respondsToSelector:@selector(currentDevice)]) return @"missing";
        DCDevice *device = [DCDevice currentDevice];
        if (![device respondsToSelector:@selector(isSupported)]) return @"missing";
        return [device isSupported] ? @"supported" : @"unsupported";
    } @catch (__unused NSException *exception) {
        // Exception descriptions may contain user data.
        return @"exception";
    }
}

// Framework callbacks, timeouts and exceptions share a single result on the main queue.
static void Check(S9Probe probe, S9Reply result) {
    __block BOOL finished = NO;
    S9Reply finish = ^(NSString *state, NSNumber *code) {
        if (finished) return;
        finished = YES;
        result(state, code);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ finish(@"timeout", nil); });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            S9Reply deliver = ^(NSString *state, NSNumber *code) {
                dispatch_async(dispatch_get_main_queue(), ^{ finish(state, code); });
            };
            @try {
                probe(deliver);
            } @catch (__unused NSException *exception) {
                deliver(@"exception", nil);
            }
        }
    });
}

static UILabel *Label(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.textColor = color;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}

static UIStackView *Stack(NSArray<UIView *> *views, CGFloat spacing) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = spacing;
    return stack;
}

static UIView *Group(NSArray<UIView *> *rows) {
    UIStackView *card = Stack(rows, 14);
    card.layoutMarginsRelativeArrangement = YES;
    card.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 16;
    return card;
}

static NSString *LogDetail(NSString *status, NSUInteger count, NSArray<NSNumber *> *codes) {
    if ([status isEqualToString:@"unavailable"]) return @"Không đọc được nhật ký";
    if ([status isEqualToString:@"timeout"]) return @"Hết thời gian chờ";
    NSString *text = count ? [NSString stringWithFormat:@"%lu lỗi", (unsigned long)count] : @"Chưa thấy lỗi";
    if (codes.count) text = [text stringByAppendingFormat:@" · Mã %@", [codes componentsJoinedByString:@", "]];
    if ([status isEqualToString:@"partial"]) text = [text stringByAppendingString:@" (một phần)"];
    return text;
}

@interface CheckController : UIViewController
@property(nonatomic, strong) NSMutableDictionary<NSString *, UILabel *> *values;
@property(nonatomic, strong) UILabel *note;
@property(nonatomic, strong) NSDate *startTime;
@property(nonatomic, strong) UIButton *checkButton, *reportButton;
@property(nonatomic, strong) NSMutableArray<NSString *> *lines;
@property(nonatomic) NSUInteger pending;
@property(nonatomic) BOOL timedOut;
@end

@implementation CheckController
- (UIView *)row:(NSString *)title key:(NSString *)key {
    UILabel *name = Label(title, UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
    UILabel *value = Label(@"", UIFontTextStyleHeadline, UIColor.labelColor);
    self.values[key] = value;
    return Stack(@[name, value], 3);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.values = [NSMutableDictionary dictionary];
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    self.note = Label(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);

    UIButtonConfiguration *primary = [UIButtonConfiguration filledButtonConfiguration];
    primary.title = @"Kiểm tra lại";
    primary.buttonSize = UIButtonConfigurationSizeLarge;
    self.checkButton = [UIButton buttonWithConfiguration:primary primaryAction:nil];
    [self.checkButton addTarget:self action:@selector(runChecks) forControlEvents:UIControlEventTouchUpInside];
    self.reportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.reportButton addTarget:self action:@selector(putReportOnPasteboard) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *actions = Stack(@[self.note, self.checkButton, self.reportButton], 6);
    actions.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:actions];

    UIStackView *content = Stack(@[
        Label(@"HAKIOS   /   1.1", UIFontTextStyleCaption1, UIColor.systemTealColor),
        Label(@"S9 Check", UIFontTextStyleLargeTitle, UIColor.labelColor),
        Group(@[
            [self row:@"CloudKit" key:@"cloudkit"],
            [self row:@"Tài khoản CloudKit" key:@"cloud_account"],
            [self row:@"Tín hiệu iCloud Drive" key:@"drive"],
            [self row:@"Nhật ký iCloud của ứng dụng" key:@"cloud_log"]
        ]),
        Group(@[
            [self row:@"Keychain cục bộ" key:@"local_keychain"],
            Label(@"Chỉ dùng một mục thử riêng, không đồng bộ lên iCloud.",
                  UIFontTextStyleFootnote, UIColor.secondaryLabelColor)
        ]),
        Group(@[
            [self row:@"App Attest" key:@"app_attest"],
            [self row:@"DeviceCheck" key:@"device_check"],
            [self row:@"Nhật ký DeviceCheck của ứng dụng" key:@"device_log"]
        ]),
        Label(@"Kết quả phản ánh các API trên máy. Việc chứng thực và đồng bộ dữ liệu chưa được kiểm tra.",
              UIFontTextStyleFootnote, UIColor.secondaryLabelColor)
    ], 14);
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *guide = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:actions.topAnchor constant:-10],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [actions.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [actions.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [actions.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-6],
        [content.topAnchor constraintEqualToAnchor:guide.topAnchor constant:16],
        [content.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-20],
        [content.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
        [self.reportButton.heightAnchor constraintGreaterThanOrEqualToConstant:44]
    ]];
    [self runChecks];
}

- (void)runChecks {
    if (self.pending) return;
    self.checkButton.enabled = self.reportButton.enabled = NO;
    [self.reportButton setTitle:@"Sao chép kết quả" forState:UIControlStateNormal];
    self.timedOut = NO;
    self.lines = [NSMutableArray array];
    self.startTime = [NSDate date];
    self.note.text = @"Đang kiểm tra các dịch vụ…";
    for (UILabel *label in self.values.allValues) {
        label.text = @"Đang kiểm tra…";
        label.textColor = UIColor.secondaryLabelColor;
    }
    NSDictionary<NSString *, S9Probe> *probes = @{
        @"app_attest": ^(S9Reply done) { done(ReadSupport(YES), nil); },
        @"device_check": ^(S9Reply done) { done(ReadSupport(NO), nil); },
        @"cloudkit": ^(S9Reply done) { CheckCloudKit(done); },
        @"cloud_account": ^(S9Reply done) { CheckCloudAccount(done); },
        @"drive": ^(S9Reply done) { CheckDriveSignal(done); },
        @"local_keychain": ^(S9Reply done) { CheckLocalKeychain(done); }
    };
    self.pending = probes.count;
    for (NSString *key in probes) {
        Check(probes[key], ^(NSString *state, NSNumber *code) {
            [self record:key state:state code:code];
        });
    }
}

- (void)emit:(NSString *)event {
    NSString *utc = [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]];
    NSString *line = [event stringByAppendingFormat:@" utc=%@", utc];
    [self.lines addObject:line];
    NSLog(@"%@", line);
}

- (void)record:(NSString *)key state:(NSString *)state code:(NSNumber *)code {
    NSDictionary *names = @{
        @"supported": @"Có hỗ trợ", @"unsupported": @"Không hỗ trợ", @"present": @"Có API",
        @"missing": @"Thiếu API", @"incomplete": @"Thiếu phương thức cần thiết",
        @"exception": @"Lỗi khi gọi API", @"timeout": @"Quá 6 giây chờ",
        @"available": @"Tài khoản khả dụng cho ứng dụng", @"restricted": @"Bị giới hạn",
        @"no_account": @"Chưa đăng nhập", @"temporarily_unavailable": @"Tạm thời chưa sẵn sàng",
        @"not_configured": @"Bản này chưa được cấp quyền CloudKit",
        @"detected": @"Có tín hiệu iCloud Drive", @"indeterminate": @"Chưa xác định",
        @"error": @"Không xác định được trạng thái", @"passed": @"Ghi, đọc và xóa thành công",
        @"add_failed": @"Không ghi được mục thử", @"read_failed": @"Không đọc được, đã xóa mục thử",
        @"mismatch": @"Dữ liệu không khớp, đã xóa mục thử", @"cleanup_failed": @"Lỗi xóa mục thử",
        @"cleanup_unconfirmed": @"Chưa xác nhận được việc xóa"
    };
    BOOL keychain = [key isEqualToString:@"local_keychain"];
    BOOL timeout = [state isEqualToString:@"timeout"];
    self.timedOut |= timeout;
    UILabel *value = self.values[key];
    NSString *text = names[state] ?: @"Chưa xác định";
    if (keychain && timeout) text = @"Quá hạn, chưa xác nhận xóa mục thử";
    if (code) text = [text stringByAppendingFormat:@" · %@ %@", keychain ? @"OSStatus" : @"CKError", code];
    value.text = text;
    BOOL warning = timeout || code || [state isEqualToString:@"exception"] ||
                   [state isEqualToString:@"error"] || (keychain && ![state isEqualToString:@"passed"]);
    value.textColor = warning ? UIColor.systemOrangeColor : UIColor.labelColor;
    BOOL device = [key isEqualToString:@"app_attest"] || [key isEqualToString:@"device_check"];
    NSString *suffix = code ? [NSString stringWithFormat:@" code=%@", code] : @"";
    [self emit:[NSString stringWithFormat:@"%@ api=%@ state=%@%@", device ? @"S9DC/1" : @"S9IC/1", key, state, suffix]];
    self.pending -= 1;
    if (self.pending == 0) [self readErrors];
}

- (void)readErrors {
    self.note.text = @"Đang đọc nhật ký của S9 Check…";
    ReadAppLog(self.startTime, ^(NSString *status, NSArray<NSString *> *events,
                                 NSArray<NSNumber *> *deviceCodes, NSArray<NSNumber *> *cloudCodes) {
        [self emit:[@"S9DC/1 log=" stringByAppendingString:status]];
        [self emit:[@"S9IC/1 log=" stringByAppendingString:status]];
        [self.lines addObjectsFromArray:events];
        NSUInteger cloudCount = 0;
        for (NSString *event in events) if ([event hasPrefix:@"S9IC/1 "]) cloudCount++;
        self.values[@"cloud_log"].text = LogDetail(status, cloudCount, cloudCodes);
        self.values[@"device_log"].text = LogDetail(status, events.count - cloudCount, deviceCodes);
        self.timedOut |= [status isEqualToString:@"timeout"];
        self.reportButton.enabled = YES;
        self.checkButton.enabled = !self.timedOut;
        self.note.text = self.timedOut ? @"Đã hết thời gian chờ. Mở lại ứng dụng để thử lại."
                                       : @"Báo cáo chỉ gồm trạng thái, mã lỗi và thời gian.";
    });
}

- (void)putReportOnPasteboard {
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":
        [self.lines componentsJoinedByString:@"\n"]}] options:@{UIPasteboardOptionLocalOnly: @YES}];
    [self.reportButton setTitle:@"Đã sao chép kết quả" forState:UIControlStateNormal];
}
@end

@interface S9Delegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation S9Delegate
- (BOOL)application:(__unused UIApplication *)app didFinishLaunchingWithOptions:(__unused NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [CheckController new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(S9Delegate.class)); }
}
