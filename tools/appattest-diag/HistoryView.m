#import "HistoryView.h"
#import "HistoryPolicy.h"

static NSString *Title(int field) {
    return @[@"App Attest", @"DeviceCheck", @"CloudKit", @"Tài khoản CloudKit",
             @"Tín hiệu iCloud Drive", @"Keychain cục bộ", @"Nhật ký DeviceCheck",
             @"Nhật ký CloudKit", @"Kết quả đồng bộ", @"P7 · Tài khoản", @"P7 · Ghi",
             @"P7 · Đọc", @"P7 · Xóa", @"P7 · Xác nhận xóa"][field];
}

static NSString *Stamp(S9Run *run) {
    NSString *stamp = [run.info[@"started"] stringByReplacingOccurrencesOfString:@"T" withString:@" "];
    return [stamp stringByReplacingOccurrencesOfString:@"Z" withString:@" UTC"];
}

static NSString *Reading(NSDictionary *v) {
    if (!v) return @"Chưa chạy bước này";
    NSMutableString *s = [v[@"state"] mutableCopy];
    if (v[@"code"]) [s appendFormat:@" · Mã %@", v[@"code"]];
    if ([v[@"faults"] intValue]) [s appendFormat:@" · %@ lỗi không có mã", v[@"faults"]];
    if ([v[@"codes"] count]) [s appendFormat:@" · Mã %@", [v[@"codes"] componentsJoinedByString:@", "]];
    return s;
}

static UITableViewCell *Entry(UITableView *table, NSString *title, NSString *value) {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"entry"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"entry"];
    UIListContentConfiguration *content = [cell defaultContentConfiguration];
    content.text = title;
    content.textProperties.numberOfLines = 0;
    content.secondaryText = value;
    content.secondaryTextProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    return cell;
}

@interface S9Detail : UITableViewController
@property(nonatomic, strong) S9Run *before, *after;
@property(nonatomic, copy) S9Export exportReport;
@property(nonatomic, copy) NSArray<NSDictionary *> *diff;
@property(nonatomic, copy) NSArray<NSNumber *> *fields;
@end

@implementation S9Detail
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.before ? @"So sánh" : @"Kết quả";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xuất JSONL"
        style:UIBarButtonItemStylePlain target:self action:@selector(exportData)];
    self.tableView.allowsSelection = NO;
    NSMutableArray *fields = [NSMutableArray array];
    if (self.before) self.diff = [self.after changesFrom:self.before];
    for (int i = 0; i < HFields; i++) {
        NSDictionary *now = [self.after valueForField:i], *old = [self.before valueForField:i];
        if (self.before ? (now != old && ![now isEqual:old]) : now != nil) [fields addObject:@(i)];
    }
    self.fields = fields;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
}

- (NSInteger)tableView:(__unused UITableView *)table numberOfRowsInSection:(__unused NSInteger)section {
    return self.fields.count;
}

- (NSString *)tableView:(__unused UITableView *)table titleForHeaderInSection:(__unused NSInteger)section {
    if (!self.before) return [NSString stringWithFormat:@"%@ · v%@", Stamp(self.after), self.after.info[@"version"]];
    return [NSString stringWithFormat:@"Trước  %@\nSau     %@\n%@ / %@ mục thay đổi",
            Stamp(self.before), Stamp(self.after), self.diff.lastObject[@"changed"], self.diff.lastObject[@"compared"]];
}

- (NSString *)tableView:(__unused UITableView *)table titleForFooterInSection:(__unused NSInteger)section {
    if (!self.before) return @"Các trạng thái dùng cùng tên với báo cáo JSONL.";
    return self.fields.count ? @"Chỉ hiển thị mục thay đổi. Mỗi mã lỗi lặp lại được tính riêng."
                             : @"Hai lần kiểm tra có cùng trạng thái và mã lỗi.";
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    int i = self.fields[index.row].intValue;
    NSString *now = Reading([self.after valueForField:i]);
    NSString *value = self.before ? [NSString stringWithFormat:@"Trước   %@\nSau      %@",
                                     Reading([self.before valueForField:i]), now] : now;
    return Entry(table, Title(i), value);
}

- (void)exportData {
    NSData *data = self.before ? S9JSONLines(self.diff) : self.after.jsonLines;
    NSString *stamp = [self.after.info[@"started"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    NSString *prefix = self.before ? @"S9Check-diff" : @"S9Check";
    NSString *name = [NSString stringWithFormat:@"%@-%@.jsonl", prefix, stamp];
    S9Export callback = self.exportReport;
    [self dismissViewControllerAnimated:YES completion:^{ callback(data, name); }];
}
@end

@interface S9HistoryList : UITableViewController
@property(nonatomic, strong) S9History *history;
@property(nonatomic, strong) NSMutableIndexSet *chosen;
@property(nonatomic, strong) UIBarButtonItem *open;
@property(nonatomic, copy) S9Export exportReport;
@end

@implementation S9HistoryList
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lịch sử";
    self.chosen = [NSMutableIndexSet indexSet];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xóa hết"
        style:UIBarButtonItemStylePlain target:self action:@selector(confirmClear)];
    self.navigationItem.leftBarButtonItem.tintColor = UIColor.systemRedColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong"
        style:UIBarButtonItemStyleDone target:self action:@selector(closeList)];
    self.open = [[UIBarButtonItem alloc] initWithTitle:@"Xem kết quả"
        style:UIBarButtonItemStyleDone target:self action:@selector(openSelection)];
    self.toolbarItems = @[[UIBarButtonItem flexibleSpaceItem], self.open, [UIBarButtonItem flexibleSpaceItem]];
    [self refresh];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:NO animated:animated];
}

- (void)closeList { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)refresh {
    self.open.enabled = self.chosen.count > 0;
    self.open.title = self.chosen.count == 2 ? @"So sánh hai lần" : @"Xem kết quả";
    self.navigationItem.leftBarButtonItem.enabled = self.history.runs.count || self.history.memoryOnly;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(__unused UITableView *)table numberOfRowsInSection:(__unused NSInteger)section {
    return self.history.runs.count;
}

- (NSString *)tableView:(__unused UITableView *)table titleForHeaderInSection:(__unused NSInteger)section {
    return self.history.runs.count ? @"Chọn một lần để xem hoặc hai lần để so sánh. Lần mới nhất ở trên."
                                   : @"Chưa có lần kiểm tra nào được lưu.";
}

- (NSString *)tableView:(__unused UITableView *)table titleForFooterInSection:(__unused NSInteger)section {
    if (self.history.memoryOnly) return @"Không đọc hoặc lưu được tệp. Hãy xuất JSONL trước khi đóng. Xóa hết sẽ đặt lại lịch sử.";
    return [NSString stringWithFormat:@"Giữ tối đa %d lần trong bộ nhớ đệm trên máy. Hệ thống có thể dọn bộ nhớ này.", HLimit];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    S9Run *run = self.history.runs[index.row];
    NSString *title = [NSString stringWithFormat:@"%lu · %@", (unsigned long)(self.history.runs.count-index.row), Stamp(run)];
    NSString *detail = [NSString stringWithFormat:@"v%@ · Keychain %@\nCloudKit P7 %@",
                        run.info[@"version"], Reading([run valueForField:HKeychain]), Reading([run valueForField:HResult])];
    UITableViewCell *cell = Entry(table, title, detail);
    BOOL chosen = [self.chosen containsIndex:index.row];
    cell.accessoryType = chosen ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.userInteractionEnabled = chosen || self.chosen.count < 2;
    cell.contentView.alpha = cell.userInteractionEnabled ? 1.0 : 0.45;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:NO];
    if ([self.chosen containsIndex:index.row]) [self.chosen removeIndex:index.row];
    else if (self.chosen.count < 2) [self.chosen addIndex:index.row];
    [self refresh];
}

- (void)openSelection {
    if (!self.chosen.count) return;
    S9Detail *screen = [[S9Detail alloc] initWithStyle:UITableViewStyleInsetGrouped];
    screen.after = self.history.runs[self.chosen.firstIndex];
    if (self.chosen.count == 2) screen.before = self.history.runs[self.chosen.lastIndex];
    screen.exportReport = self.exportReport;
    [self.navigationController pushViewController:screen animated:YES];
}

- (void)confirmClear {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Xóa toàn bộ lịch sử?"
        message:@"Chỉ xóa lịch sử trên máy. Kết quả đang mở và các tệp đã xuất vẫn được giữ."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Xóa hết" style:UIAlertActionStyleDestructive
        handler:^(__unused UIAlertAction *action) {
            if ([self.history clear]) {
                [self.chosen removeAllIndexes];
                [self refresh];
            } else {
                self.navigationItem.prompt = @"Không xóa được tệp lịch sử.";
            }
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

void S9ShowHistory(UIViewController *presenter, S9History *history, S9Export exportReport) {
    S9HistoryList *list = [[S9HistoryList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    list.history = history;
    list.exportReport = exportReport;
    [presenter presentViewController:[[UINavigationController alloc] initWithRootViewController:list]
                             animated:YES completion:nil];
}
