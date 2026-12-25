// Read-only compatibility check. Both getters return BOOL, never NSError.
#import <DeviceCheck/DeviceCheck.h>
#import <UIKit/UIKit.h>
#import "AppLog.h"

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

static void Check(BOOL appAttest, void (^result)(NSString *)) {
    // Only the main queue reads or writes finished. Ignore late replies.
    __block BOOL finished = NO;
    void (^finish)(NSString *) = ^(NSString *state) {
        if (finished) return;
        finished = YES;
        result(state);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ finish(@"timeout"); });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *state = ReadSupport(appAttest);
            dispatch_async(dispatch_get_main_queue(), ^{ finish(state); });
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

static UIView *Card(NSString *title, UILabel *value) {
    UIStackView *card = Stack(@[Label(title, UIFontTextStyleHeadline, UIColor.labelColor), value], 8);
    card.layoutMarginsRelativeArrangement = YES;
    card.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 18, 16, 18);
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 16;
    return card;
}

@interface CheckController : UIViewController
@property(nonatomic, strong) UILabel *attest, *device, *logStatus, *note;
@property(nonatomic, strong) NSDate *startTime;
@property(nonatomic, strong) UIButton *checkButton, *reportButton;
@property(nonatomic, strong) NSMutableArray<NSString *> *lines;
@property(nonatomic) BOOL timedOut;
@end

@implementation CheckController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    self.attest = Label(@"", UIFontTextStyleTitle2, UIColor.labelColor);
    self.device = Label(@"", UIFontTextStyleTitle2, UIColor.labelColor);
    self.logStatus = Label(@"", UIFontTextStyleBody, UIColor.labelColor);
    self.note = Label(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);

    UIButtonConfiguration *primary = [UIButtonConfiguration filledButtonConfiguration];
    primary.title = @"Kiểm tra lại";
    primary.buttonSize = UIButtonConfigurationSizeLarge;
    self.checkButton = [UIButton buttonWithConfiguration:primary primaryAction:nil];
    [self.checkButton addTarget:self action:@selector(runChecks) forControlEvents:UIControlEventTouchUpInside];
    self.reportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.reportButton setTitle:@"Sao chép kết quả" forState:UIControlStateNormal];
    [self.reportButton addTarget:self action:@selector(putReportOnPasteboard) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *content = Stack(@[
        Label(@"S9  /  HakiOS", UIFontTextStyleHeadline, UIColor.systemTealColor),
        Label(@"Kiểm tra hỗ trợ", UIFontTextStyleLargeTitle, UIColor.labelColor),
        Card(@"App Attest", self.attest), Card(@"DeviceCheck", self.device),
        Card(@"Lỗi DeviceCheck trong ứng dụng", self.logStatus),
        Label(@"Đây là trạng thái API do hệ thống báo. Kết quả này không xác nhận thiết bị đã được Apple chứng thực.",
              UIFontTextStyleBody, UIColor.secondaryLabelColor),
        self.checkButton, self.reportButton, self.note
    ], 16);
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *guide = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:guide.topAnchor constant:28],
        [content.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-24],
        [content.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-20],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
        [self.reportButton.heightAnchor constraintGreaterThanOrEqualToConstant:44]
    ]];
    [self runChecks];
}

- (void)runChecks {
    self.checkButton.enabled = self.reportButton.enabled = NO;
    [self.reportButton setTitle:@"Sao chép kết quả" forState:UIControlStateNormal];
    self.timedOut = NO;
    self.lines = [NSMutableArray array];
    self.startTime = [NSDate date];
    self.logStatus.text = @"Đang chờ kết quả…";
    self.note.text = @"Chỉ đọc trạng thái, không tạo khóa hoặc token.";
    for (UILabel *label in @[self.attest, self.device]) {
        label.text = @"Đang kiểm tra…";
        label.textColor = UIColor.secondaryLabelColor;
    }
    Check(YES, ^(NSString *state) { [self record:state appAttest:YES]; });
    Check(NO,  ^(NSString *state) { [self record:state appAttest:NO]; });
}

- (void)record:(NSString *)state appAttest:(BOOL)attest {
    NSDictionary *names = @{@"supported": @"Có hỗ trợ", @"unsupported": @"Không hỗ trợ",
                            @"missing": @"Thiếu API", @"exception": @"Lỗi khi gọi API",
                            @"timeout": @"Quá 6 giây chờ"};
    UILabel *label = attest ? self.attest : self.device;
    label.text = names[state];
    label.textColor = [state isEqualToString:@"supported"] ? UIColor.systemGreenColor :
                      [state isEqualToString:@"unsupported"] ? UIColor.labelColor : UIColor.systemOrangeColor;
    self.timedOut |= [state isEqualToString:@"timeout"];
    NSString *time = [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]];
    NSString *line = [NSString stringWithFormat:@"S9DC/1 api=%@ state=%@ utc=%@",
                      attest ? @"app_attest" : @"device_check", state, time];
    NSLog(@"%@", line);
    [self.lines addObject:line];
    if (self.lines.count != 2) return;
    self.logStatus.text = @"Đang đọc nhật ký…";
    ReadAppLog(self.startTime, ^(NSString *status, NSArray<NSString *> *events, NSArray<NSNumber *> *codes) {
        NSString *marker = [NSString stringWithFormat:@"S9DC/1 log=%@", status];
        NSLog(@"%@", marker);
        [self.lines addObject:marker];
        [self.lines addObjectsFromArray:events];
        NSString *detail = events.count ? [NSString stringWithFormat:@"%lu sự kiện lỗi",
                                          (unsigned long)events.count] : @"Chưa thấy lỗi trong lần kiểm tra";
        if (codes.count) detail = [detail stringByAppendingFormat:@" · Mã %@", [codes componentsJoinedByString:@", "]];
        if ([status isEqualToString:@"unavailable"]) detail = @"Không đọc được nhật ký";
        if ([status isEqualToString:@"partial"]) detail = [detail stringByAppendingString:@" (dữ liệu một phần)"];
        if ([status isEqualToString:@"timeout"]) {
            detail = @"Hết thời gian chờ nhật ký";
            self.timedOut = YES;
        }
        self.logStatus.text = detail;
        self.reportButton.enabled = YES;
        // Don't accumulate blocked framework calls if a getter never returned.
        self.checkButton.enabled = !self.timedOut;
        if (self.timedOut) self.note.text = @"Đóng rồi mở lại ứng dụng để thử lại sau khi hết thời gian chờ.";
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
