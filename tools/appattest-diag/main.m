// The support getters return BOOL, never NSError.
#import <DeviceCheck/DeviceCheck.h>
#import <UIKit/UIKit.h>
#import "AppLog.h"
#import "Probes.h"
#import "Report.h"
#import "HistoryView.h"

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

@interface CheckController : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic, strong) NSMutableDictionary<NSString *, UILabel *> *values;
@property(nonatomic, strong) UILabel *note;
@property(nonatomic, strong) NSDate *startTime;
@property(nonatomic, strong) UIButton *checkButton, *reportButton, *exportButton, *syncButton, *historyButton, *attestButton;
@property(nonatomic, strong) S9History *history;
@property(nonatomic, strong) S9Report *report;
@property(nonatomic, strong) NSURL *temporaryExport;
@property(nonatomic, copy) NSString *accountState;
@property(nonatomic) BOOL busy;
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
    [self.reportButton setTitle:@"Sao chép" forState:UIControlStateNormal];
    self.exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.exportButton setTitle:@"Xuất JSONL" forState:UIControlStateNormal];
    [self.exportButton addTarget:self action:@selector(exportReport) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *tools = Stack(@[self.reportButton, self.exportButton], 8);
    tools.axis = UILayoutConstraintAxisHorizontal;
    tools.distribution = UIStackViewDistributionFillEqually;
    UIStackView *actions = Stack(@[self.note, self.checkButton, tools], 6);
    actions.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:actions];

    UIButtonConfiguration *sync = [UIButtonConfiguration tintedButtonConfiguration];
    sync.title = @"Thử đồng bộ CloudKit";
    sync.buttonSize = UIButtonConfigurationSizeLarge;
    self.syncButton = [UIButton buttonWithConfiguration:sync primaryAction:nil];
    self.syncButton.hidden = YES;
    [self.syncButton addTarget:self action:@selector(confirmSync) forControlEvents:UIControlEventTouchUpInside];
    self.history = [S9History new];
    UIButtonConfiguration *history = [UIButtonConfiguration tintedButtonConfiguration];
    history.title = @"Lịch sử và so sánh";
    history.buttonSize = UIButtonConfigurationSizeLarge;
    self.historyButton = [UIButton buttonWithConfiguration:history primaryAction:nil];
    [self.historyButton addTarget:self action:@selector(showHistory) forControlEvents:UIControlEventTouchUpInside];
    UIButtonConfiguration *attest = [UIButtonConfiguration tintedButtonConfiguration];
    attest.title = @"Thử tạo khoá App Attest";
    self.attestButton = [UIButton buttonWithConfiguration:attest primaryAction:nil];
    [self.attestButton addTarget:self action:@selector(confirmAttest) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *content = Stack(@[
        Label(@"HAKIOS   /   1.4", UIFontTextStyleCaption1, UIColor.systemTealColor),
        Label(@"S9 Check", UIFontTextStyleLargeTitle, UIColor.labelColor),
        self.historyButton,
        Group(@[
            [self row:@"CloudKit" key:@"cloudkit"],
            [self row:@"Tài khoản CloudKit" key:@"cloud_account"],
            [self row:@"Tín hiệu iCloud Drive" key:@"drive"],
            [self row:@"Nhật ký iCloud của ứng dụng" key:@"cloud_log"],
            [self row:@"Đồng bộ với CloudKit" key:@"sync"],
            self.syncButton
        ]),
        Group(@[
            [self row:@"Keychain cục bộ" key:@"local_keychain"],
            Label(@"Chỉ dùng một mục thử riêng, không đồng bộ lên iCloud.",
                  UIFontTextStyleFootnote, UIColor.secondaryLabelColor)
        ]),
        Group(@[
            [self row:@"App Attest" key:@"app_attest"],
            [self row:@"DeviceCheck" key:@"device_check"],
            [self row:@"Nhật ký DeviceCheck của ứng dụng" key:@"device_log"],
            [self row:@"App Attest tạo khoá" key:@"attest_probe"],
            self.attestButton
        ]),
        Label(@"Phép thử CloudKit chỉ kiểm tra một lần ghi và đọc lại trên cùng máy. Kết quả không xác nhận đồng bộ giữa hai thiết bị.",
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
        [tools.heightAnchor constraintGreaterThanOrEqualToConstant:44]
    ]];
    [self runChecks];
}

- (void)runChecks {
    if (self.busy) return;
    [self setRunning:YES];
    self.timedOut = NO;
    self.accountState = nil;
    self.startTime = [NSDate date];
    self.report = [[S9Report alloc] initWithStart:self.startTime];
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

- (void)setRunning:(BOOL)running {
    self.busy = running;
    self.checkButton.enabled = !running && !self.timedOut;
    self.reportButton.enabled = self.exportButton.enabled = self.historyButton.enabled = !running;
    if (running) {
        self.syncButton.enabled = NO;
        self.syncButton.hidden = YES;
        self.attestButton.enabled = NO;
    } else {
        self.attestButton.enabled = YES;
    }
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
    if (code) text = [text stringByAppendingFormat:@" · %@ %@", keychain ? @"OSStatus" : [key isEqualToString:@"attest_probe"] ? @"DCError" : @"CKError", code];
    value.text = text;
    BOOL warning = timeout || code || [state isEqualToString:@"exception"] ||
                   [state isEqualToString:@"error"] || (keychain && ![state isEqualToString:@"passed"]);
    value.textColor = warning ? UIColor.systemOrangeColor : UIColor.labelColor;
    if ([key isEqualToString:@"cloud_account"]) self.accountState = state;
    [self.report add:@"probe" api:key state:state code:code];
    self.pending -= 1;
    if (self.pending == 0) [self readErrors];
}

- (void)readErrors {
    self.note.text = @"Đang đọc nhật ký của S9 Check…";
    ReadAppLog(self.startTime, ^(NSString *status, NSArray<NSDictionary *> *events,
                                 NSArray<NSNumber *> *deviceCodes, NSArray<NSNumber *> *cloudCodes) {
        [self.report add:@"log" api:@"device_check" state:status code:nil];
        [self.report add:@"log" api:@"cloudkit" state:status code:nil];
        [self.report addLogRows:events];
        NSUInteger cloudCount = 0;
        for (NSDictionary *event in events) if ([event[@"api"] isEqualToString:@"cloudkit"]) cloudCount++;
        self.values[@"cloud_log"].text = LogDetail(status, cloudCount, cloudCodes);
        self.values[@"device_log"].text = LogDetail(status, events.count - cloudCount, deviceCodes);
        self.timedOut |= [status isEqualToString:@"timeout"];
        [self setRunning:NO];
        BOOL ready = [self.accountState isEqualToString:@"available"];
        self.syncButton.enabled = ready;
        self.syncButton.hidden = !ready;
        NSString *gate = ready ? @"not_run" : @"account_unavailable";
        if ([self.accountState isEqualToString:@"not_configured"]) gate = @"not_configured";
        if ([self.accountState isEqualToString:@"missing"]) gate = @"missing";
        self.values[@"sync"].text = ready ? @"Sẵn sàng, chưa chạy" :
            [gate isEqualToString:@"not_configured"] ? @"Bỏ qua vì chưa có container được cấp quyền" :
                                                       @"Bỏ qua vì chưa xác nhận được tài khoản";
        [self.report add:@"sync" api:@"result" state:gate code:nil];
        [self.history record:self.report];
        self.note.text = self.timedOut ? @"Đã hết thời gian chờ. Mở lại ứng dụng để thử lại."
                                       : self.history.memoryOnly ? @"Chưa lưu được lịch sử. Hãy xuất JSONL trước khi đóng."
                                       : @"Đã lưu vào lịch sử trên máy.";
    });
}

- (void)confirmSync {
    if (self.busy || !self.syncButton.enabled) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Thử đồng bộ CloudKit?"
        message:@"S9 Check sẽ ghi một chuỗi ngẫu nhiên vào vùng riêng của ứng dụng, đọc lại, xóa và kiểm tra việc xóa. Nếu mất mạng hoặc đóng ứng dụng, mục thử có thể còn lại."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Chạy thử" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) { [self runSync]; }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)runSync {
    if (self.busy || !self.syncButton.enabled) return;
    [self setRunning:YES];
    self.note.text = @"Giữ ứng dụng mở cho đến khi kiểm tra xong.";
    UILabel *value = self.values[@"sync"];
    value.text = @"Đang kiểm tra lại tài khoản…";
    NSDictionary *next = @{@"account":@"Đang ghi mục thử…", @"save":@"Đang đọc lại…",
                           @"fetch":@"Đang dọn mục thử…", @"delete":@"Đang xác nhận xóa…"};
    NSDictionary *results = @{
        @"passed":@"Đã ghi, đọc khớp và xác nhận xóa",
        @"blocked":@"Tài khoản hoặc quyền truy cập chưa sẵn sàng",
        @"account_timeout":@"Hết thời gian kiểm tra tài khoản",
        @"save_failed":@"Không xác nhận được lần ghi",
        @"save_unconfirmed":@"Quá hạn ghi, mục thử có thể còn lại",
        @"mismatch":@"Dữ liệu không khớp, đã xóa mục thử",
        @"fetch_failed":@"Lỗi đọc lại, đã xóa mục thử",
        @"fetch_timeout":@"Quá hạn đọc, đã xóa mục thử",
        @"delete_unconfirmed":@"Không nhận xác nhận xóa, mục thử không còn",
        @"cleanup_unconfirmed":@"Chưa xác nhận được việc xóa mục thử"
    };
    StartCloudSync(^(NSString *stage, NSString *state, NSNumber *code) {
        [self.report add:@"sync" api:stage state:state code:code];
        if (![stage isEqualToString:@"result"]) {
            value.text = next[stage] ?: @"Đang tổng hợp…";
            return;
        }
        value.text = results[state] ?: @"Chưa xác định";
        value.textColor = [state isEqualToString:@"passed"] ? UIColor.labelColor : UIColor.systemOrangeColor;
        self.syncButton.hidden = YES;
        [self setRunning:NO];
        [self.history record:self.report];
        self.note.text = self.history.memoryOnly ? @"Chưa lưu được lịch sử. Hãy xuất JSONL trước khi đóng."
                                                 : @"Đã cập nhật kết quả CloudKit trong lịch sử.";
    });
}

- (void)confirmAttest {
    if (self.busy) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Thử tạo khoá App Attest?"
        message:@"S9 Check sẽ gọi generateKey, và nếu tạo được khoá thì attestKey (liên lạc với Apple App Attest CA) và generateAssertion bằng dữ liệu ngẫu nhiên. Thao tác này không gửi dữ liệu cá nhân; khoá tạo ra có thể còn lại trên máy. Trên Galaxy S9 không có Secure Enclave nên bước đầu nhiều khả năng báo lỗi — đó là kết quả cần ghi nhận." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Chạy thử" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) { [self runAttest]; }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)runAttest {
    if (self.busy) return;
    [self setRunning:YES];
    self.note.text = @"Giữ ứng dụng mở cho đến khi kiểm tra xong.";
    UILabel *value = self.values[@"attest_probe"];
    value.text = @"Đang tạo khoá…";
    NSDictionary *next = @{@"generate":@"Đang tạo khoá…", @"attest":@"Đang chứng thực khoá…",
                           @"assert":@"Đang ký assertion…", @"result":@"Đang tổng hợp…"};
    NSDictionary *results = @{@"passed":@"Tạo khoá, chứng thực và ký đều thành công"};
    __block NSString *failure = nil;
    StartAttestProbe(^(NSString *stage, NSString *state, NSNumber *code) {
        [self.report add:@"attest" api:stage state:state code:code];
        if (![stage isEqualToString:@"result"]) {
            value.text = next[stage] ?: @"Đang tổng hợp…";
            if (![state isEqualToString:@"ok"]) failure = stage;
            return;
        }
        value.text = results[state] ?: [NSString stringWithFormat:@"Dừng ở bước %@", failure ?: @"không xác định"];
        value.textColor = [state isEqualToString:@"passed"] ? UIColor.labelColor : UIColor.systemOrangeColor;
        [self setRunning:NO];
        [self.history record:self.report];
        self.note.text = self.history.memoryOnly ? @"Chưa lưu được lịch sử. Hãy xuất JSONL trước khi đóng."
                                                  : @"Đã cập nhật kết quả App Attest trong lịch sử.";
    });
}

- (void)copyText:(NSString *)text {
    if (!text.length) { self.note.text = @"Không tạo được nội dung báo cáo."; return; }
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":text}]
                                    options:@{UIPasteboardOptionLocalOnly:@YES}];
    self.note.text = @"Đã sao chép vào bộ nhớ tạm trên máy.";
}

- (void)putReportOnPasteboard {
    [self copyText:self.report.plainText];
}

- (void)showHistory {
    if (self.busy) return;
    __weak CheckController *owner = self;
    S9ShowHistory(self, self.history, ^(NSData *data, NSString *name) {
        [owner exportData:data name:name];
    });
}

- (void)exportReport {
    if (self.busy) return;
    NSString *name = [NSString stringWithFormat:@"S9Check-%lld.jsonl", (long long)self.startTime.timeIntervalSince1970];
    [self exportData:self.report.jsonLines name:name];
}

- (void)exportData:(NSData *)data name:(NSString *)name {
    if (!data.length) { self.note.text = @"Lỗi tạo JSONL."; return; }
    UIAlertController *options = [UIAlertController alertControllerWithTitle:@"Xuất báo cáo JSONL"
        message:name
        preferredStyle:UIAlertControllerStyleActionSheet];
    [options addAction:[UIAlertAction actionWithTitle:@"Lưu tệp…" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) { [self saveReport:data name:name]; }]];
    [options addAction:[UIAlertAction actionWithTitle:@"Sao chép JSONL" style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *action) {
            [self copyText:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]];
        }]];
    [options addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    options.popoverPresentationController.sourceView = self.exportButton;
    options.popoverPresentationController.sourceRect = self.exportButton.bounds;
    [self presentViewController:options animated:YES completion:nil];
}

- (void)clearExport {
    if (self.temporaryExport) {
        [NSFileManager.defaultManager removeItemAtURL:self.temporaryExport error:nil];
        self.temporaryExport = nil;
    }
}

- (void)saveReport:(NSData *)data name:(NSString *)name {
    [self clearExport];
    NSURL *file = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:name];
    if (![data writeToURL:file options:NSDataWritingAtomic error:nil]) {
        self.note.text = @"Không ghi được tệp. Hãy chọn Sao chép JSONL.";
        return;
    }
    self.temporaryExport = file;
    @try {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
                                                 initForExportingURLs:@[file] asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } @catch (__unused NSException *exception) {
        [self clearExport];
        self.note.text = @"Không mở được trình chọn tệp. Hãy chọn Sao chép JSONL.";
    }
}

- (void)documentPicker:(__unused UIDocumentPickerViewController *)controller
       didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self clearExport];
    self.note.text = urls.count ? @"Đã xuất báo cáo JSONL." : @"Không có tệp được lưu.";
}

- (void)documentPickerWasCancelled:(__unused UIDocumentPickerViewController *)controller {
    [self clearExport];
    self.note.text = @"Đã hủy xuất tệp.";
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
