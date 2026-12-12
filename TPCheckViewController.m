#import "TPCheckViewController.h"
#import "TPCheck.h"
#import "TPBackupManager.h"
#import "TPHelperClient.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPLog.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TPCheckViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) TPCheckResult *result;
@property (nonatomic, copy) NSArray<TPBackupItem *> *khoItems;
@property (nonatomic, assign) BOOL searchCancel;
@property (nonatomic, strong) TPBackupItem *currentItem;
@property (nonatomic, copy) NSString *currentDebPath;
// 0 = Giữ theo gói, 1 = Rootless, 2 = Roothide, 3 = Rootful.
@property (nonatomic, assign) NSInteger selectedTargetIndex;
@property (nonatomic, copy) NSDictionary *pendingMissing;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedSections; // file thiếu đang chờ chọn thay thế
- (void)pickFileTapped;
- (void)typePathTapped;
- (void)exportReportTapped;
- (void)deleteCheckedBackupTapped;
- (NSUInteger)detailCountForSection:(NSInteger)section;
- (NSArray<NSDictionary *> *)extraAndMismatched;
- (void)openPathForMissing:(NSDictionary *)missing;
- (void)searchMissing:(NSDictionary *)missing;
- (TPScheme)targetSchemeForSelection;
- (void)targetSelectionChanged:(UISegmentedControl *)sender;
- (void)saveCheckSession;
- (void)runCheckDebAtPath:(NSString *)path item:(TPBackupItem *)item resetUI:(BOOL)resetUI;
@end

@implementation TPCheckViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Kiểm tra .deb";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Kiểm tra .deb"
                                                        image:[UIImage systemImageNamed:@"checkmark.shield"]
                                                          tag:2];
        self.khoItems = @[];
        self.expandedSections = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *pick = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(pickFileTapped)];
    UIBarButtonItem *typePath = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"keyboard"]
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self action:@selector(typePathTapped)];
    UIBarButtonItem *help = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"questionmark.circle"]
                style:UIBarButtonItemStylePlain target:self action:@selector(helpTapped)];
    self.navigationItem.rightBarButtonItems = @[pick, typePath, help];
    // Khôi phục kết quả kiểm tra lần trước (sống qua respring/tắt app).
    NSString *savedPath = [[TPBackupManager backupRoot]
        stringByAppendingPathComponent:@"check-session.json"];
    NSData *data = [NSData dataWithContentsOfFile:savedPath];
    NSDictionary *saved = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *debPath = saved[@"debPath"];
    if (debPath.length > 0 &&
        [[NSFileManager defaultManager] fileExistsAtPath:debPath]) {
        TPBackupItem *match = nil;
        for (TPBackupItem *item in [TPBackupManager allItems]) {
            if ([item.packageID isEqualToString:saved[@"packageID"]]) { match = item; break; }
        }
        NSInteger savedTarget = [saved[@"targetIndex"] integerValue];
        self.selectedTargetIndex = (savedTarget >= 0 && savedTarget <= 3) ? savedTarget : 0;
        [self runCheckDebAtPath:debPath item:match resetUI:YES];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
    self.khoItems = [TPBackupManager allItems];
    [self.tableView reloadData];
}

- (void)checkItem:(TPBackupItem *)item {
    [self checkDebAtPath:item.debPath item:item];
}

- (TPScheme)targetSchemeForSelection {
    switch (self.selectedTargetIndex) {
        case 1: return TPSchemeRootless;
        case 2: return TPSchemeRoothide;
        case 3: return TPSchemeRootful;
        default: return TPSchemeUnknown; // Giữ theo gói
    }
}

- (void)saveCheckSession {
    NSDictionary *saved = @{ @"debPath": self.currentDebPath ?: @"",
                             @"packageID": self.currentItem.packageID ?: @"",
                             @"targetIndex": @(self.selectedTargetIndex) };
    NSData *data = [NSJSONSerialization dataWithJSONObject:saved options:0 error:nil];
    [data writeToFile:[[TPBackupManager backupRoot]
                       stringByAppendingPathComponent:@"check-session.json"] atomically:YES];
}

- (void)checkDebAtPath:(NSString *)path item:(TPBackupItem *)item {
    // File mới: dạng đích mặc định giữ theo chính gói.
    self.selectedTargetIndex = 0;
    [self runCheckDebAtPath:path item:item resetUI:YES];
}

- (void)runCheckDebAtPath:(NSString *)path item:(TPBackupItem *)item resetUI:(BOOL)resetUI {
    self.currentItem = item;
    self.currentDebPath = path;
    [self saveCheckSession];
    TPScheme targetScheme = [self targetSchemeForSelection];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        TPCheckResult *result = [TPCheck checkDebAtPath:path item:item
                                           targetScheme:targetScheme];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.result = result;
            if (resetUI) {
                [self.expandedSections removeAllObjects];
                [self.tableView reloadData];
                [self.tableView setContentOffset:CGPointZero animated:YES];
            } else {
                [self.tableView reloadData];
            }
        });
    });
}

- (void)targetSelectionChanged:(UISegmentedControl *)sender {
    self.selectedTargetIndex = sender.selectedSegmentIndex;
    TPLog(@"Kiem tra: doi dang dich sang %@",
          self.selectedTargetIndex == 0 ? @"Giu theo goi"
          : [TPSchemeUtil nameForScheme:[self targetSchemeForSelection]]);
    if (self.currentDebPath.length > 0) {
        [self runCheckDebAtPath:self.currentDebPath item:self.currentItem resetUI:NO];
    } else {
        [self saveCheckSession];
    }
}

- (void)helpTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Ý nghĩa màu và nhãn dạng máy"
                         message:@"● Xanh: an toàn + đầy đủ, sẵn sàng cài.\n"
                                 @"● Vàng: cài được nhưng có thiếu/cảnh báo nhẹ.\n"
                                 @"● Đỏ: nguy hiểm/thiếu file lõi/sai dạng — không nên cài, app sẽ dừng hỏi.\n\n"
                                 @"Nhãn xanh lá cuối hàng: Rootless / Roothide / Rootful là dạng máy của file. "
                                 @"File lệch dạng sẽ được convert từng file khi restore.\n\n"
                                 @"Bộ chọn 'Dạng máy đích để chấm': mặc định Giữ theo gói (không trừ điểm lệch dạng); "
                                 @"chọn Rootless/Roothide/Rootful để chấm như khi cài lên máy dạng đó."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đã hiểu" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)pickFileTapped {
    UTType *dataType = [UTType typeWithIdentifier:@"public.data"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[dataType]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (self.pendingMissing) {
        NSDictionary *missing = self.pendingMissing;
        self.pendingMissing = nil;
        [url startAccessingSecurityScopedResource];
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:url.lastPathComponent];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:tmp error:nil];
        [url stopAccessingSecurityScopedResource];
        [self offerSupplementFromPath:tmp forMissing:missing];
        return;
    }
    [url startAccessingSecurityScopedResource];
    // Chép vào thư mục tạm để đọc ổn định sau khi picker đóng.
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:url.lastPathComponent];
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:tmp error:nil];
    [url stopAccessingSecurityScopedResource];
    [self checkDebAtPath:tmp item:nil];
}

- (void)typePathTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Nhập đường dẫn file .deb"
                                                                   message:@"Dán đường dẫn đầy đủ, vd /var/mobile/Documents/TweakPacker/..."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"/var/mobile/.../file.deb";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Kiểm tra" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *path = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (path.length > 0) [self checkDebAtPath:path item:nil];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)exportReportTapped {
    if (!self.result) return;
    NSString *fileName = [NSString stringWithFormat:@"KiemTra-%@-%@.txt",
                          self.result.packageID, self.result.version];
    NSString *path = [[TPBackupManager backupRoot] stringByAppendingPathComponent:fileName];
    NSError *writeError = nil;
    if (![[self.result reportText] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Xuất báo cáo thất bại"
            message:[NSString stringWithFormat:@"Không ghi được %@\n%@", path, writeError.localizedDescription ?: @"lỗi không rõ"]
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        TPPresentDelayed(self, alert);
        return;
    }
    TPShareSingleFile(self, path);
}

- (NSArray<NSDictionary *> *)extraAndMismatched {
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    for (NSDictionary *e in self.result.extraFiles ?: @[]) {
        [rows addObject:@{ @"name": [NSString stringWithFormat:@"Thừa: %@", e[@"name"] ?: @"?"],
                           @"path": e[@"path"] ?: @"", @"type": e[@"type"] ?: @"",
                           @"detail": e[@"detail"] ?: @"" }];
    }
    for (NSDictionary *m in self.result.mismatchedFiles ?: @[]) {
        [rows addObject:@{ @"name": [NSString stringWithFormat:@"Lệch: %@", m[@"name"] ?: @"?"],
                           @"path": m[@"path"] ?: @"", @"type": m[@"type"] ?: @"",
                           @"detail": m[@"detail"] ?: @"" }];
    }
    return [rows copy];
}

- (NSUInteger)detailCountForSection:(NSInteger)section {
    if (!self.result) return self.khoItems.count;
    switch (section) {
        case 1: return self.result.checklist.count;
        case 2: return self.result.missingFiles.count;
        case 3: return [self extraAndMismatched].count;
        case 4: return self.result.warnings.count;
        default: return 0;
    }
}

- (void)deleteCheckedBackupTapped {
    if (!self.result) return;
    NSString *name = [NSString stringWithFormat:@"%@ %@",
                      self.result.displayName ?: @"", self.result.version ?: @""];
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:@"Xoá bản backup này?"
        message:[NSString stringWithFormat:
                 @"Xoá bản backup %@?\n\nChỉ xoá file backup trong kho, "
                 @"không gỡ tweak khỏi máy. Xoá xong không khôi phục được.", name]
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSString *errorMessage = nil;
        BOOL ok = NO;
        if (weakSelf.currentItem) {
            ok = [TPBackupManager deleteItem:weakSelf.currentItem error:&errorMessage];
        } else if (weakSelf.result.debPath.length > 0) {
            ok = [TPBackupManager deleteBackupPaths:@[weakSelf.result.debPath]
                                               error:&errorMessage] >= 0;
        }
        if (ok) {
            weakSelf.result = nil;
            weakSelf.currentItem = nil;
            weakSelf.currentDebPath = nil;
            weakSelf.selectedTargetIndex = 0;
            [weakSelf.expandedSections removeAllObjects];
            [[NSFileManager defaultManager] removeItemAtPath:
                [[TPBackupManager backupRoot]
                 stringByAppendingPathComponent:@"check-session.json"] error:nil];
            weakSelf.khoItems = [TPBackupManager allItems];
            [weakSelf.tableView reloadData];
        } else {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Xoá chưa xong"
                message:errorMessage ?: @"File không nằm trong kho backup nên không xoá tại đây được."
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)openPathForMissing:(NSDictionary *)missing {
    NSString *path = missing[@"path"] ?: @"";
    // Mở thư mục cha gần nhất còn tồn tại.
    NSString *target = path.stringByDeletingLastPathComponent;
    NSFileManager *fm = [NSFileManager defaultManager];
    while (target.length > 1 && ![fm fileExistsAtPath:target]) {
        target = target.stringByDeletingLastPathComponent;
    }
    [TPOpenFolder presentFromViewController:self path:target anchorView:nil];
}

- (void)searchMissing:(NSDictionary *)missing {
    NSString *fileName = missing[@"name"] ?: @"";
    if (fileName.length == 0) return;
    self.searchCancel = NO;
    UIAlertController *searching = [UIAlertController
        alertControllerWithTitle:@"Đang tìm trên máy…"
                         message:[NSString stringWithFormat:@"Rà toàn bộ máy tìm %@", fileName]
                  preferredStyle:UIAlertControllerStyleAlert];
    [searching addAction:[UIAlertAction actionWithTitle:@"Dừng tìm" style:UIAlertActionStyleCancel
                                                 handler:^(UIAlertAction *action) {
        self.searchCancel = YES;
    }]];
    [self presentViewController:searching animated:YES completion:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block BOOL cancel = NO;
        // Cầu nối cờ huỷ: kiểm tra định kỳ qua block phụ.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
            while (!cancel) {
                if (self.searchCancel) cancel = YES;
                [NSThread sleepForTimeInterval:0.1];
            }
        });
        NSArray<NSString *> *found = [TPHelperClient searchDeviceForFileName:fileName
                                                                  maxResults:50
                                                                  cancelFlag:&cancel];
        cancel = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            [searching dismissViewControllerAnimated:YES completion:^{
                [self showSearchResults:found forMissing:missing];
            }];
        });
    });
}

- (void)showSearchResults:(NSArray<NSString *> *)found forMissing:(NSDictionary *)missing {
    if (found.count == 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Không tìm thấy"
                             message:[NSString stringWithFormat:@"Đã rà toàn bộ máy, không thấy %@ ở đâu khác. Helper: %@",
                                      missing[@"name"], [TPHelperClient helperStatusText]]
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Tìm thấy %lu bản", (unsigned long)found.count]
                         message:@"Chọn bản để bổ sung vào thư mục backup / mở đường dẫn"
                  preferredStyle:UIAlertControllerStyleActionSheet];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in found) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        NSString *detail = [NSString stringWithFormat:@"%@ · %@",
                            TPSizeString([attrs[NSFileSize] unsignedLongLongValue]),
                            TPDateTimeString(attrs[NSFileModificationDate])];
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@\n%@", path, detail]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self offerSupplementFromPath:path forMissing:missing];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)pickReplacementForMissing:(NSDictionary *)missing {
    self.pendingMissing = missing;
    UTType *dataType = [UTType typeWithIdentifier:@"public.data"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[dataType]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)typeReplacementPathForMissing:(NSDictionary *)missing {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Nhập đường dẫn file thay thế"
                         message:[NSString stringWithFormat:@"Đường dẫn file %@ bạn đã lưu (Filza/Files):",
                                  missing[@"name"]]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"/var/mobile/...";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Bổ sung" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSString *path = [alert.textFields.firstObject.text
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (path.length > 0) [self offerSupplementFromPath:path forMissing:missing];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)offerSupplementFromPath:(NSString *)foundPath forMissing:(NSDictionary *)missing {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Bổ sung file này?"
                         message:[NSString stringWithFormat:@"Chép %@ về thư mục chứa bản backup đang kiểm tra.\n%@", missing[@"name"], foundPath]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Mở đường dẫn" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [TPOpenFolder presentFromViewController:self
                                           path:foundPath.stringByDeletingLastPathComponent
                                     anchorView:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Bổ sung vào bản backup" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSString *destDir = self.result.debPath.stringByDeletingLastPathComponent;
        NSString *dest = [destDir stringByAppendingPathComponent:missing[@"name"]];
        NSError *error = nil;
        [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
        BOOL ok = [[NSFileManager defaultManager] copyItemAtPath:foundPath toPath:dest error:&error];
        if (!ok) {
            ok = [TPHelperClient copyFileAtPath:foundPath toPath:dest mode:0644 uid:501 gid:501 error:nil];
        }
        TPLog(@"Bo sung file thieu %@ tu %@ -> %@ (%@)", missing[@"name"], foundPath, dest, ok ? @"OK" : @"LOI");
        UIAlertController *done = [UIAlertController
            alertControllerWithTitle:ok ? @"Đã bổ sung" : @"Bổ sung thất bại"
                             message:ok ? dest : (error.localizedDescription ?: @"Không chép được file.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:ok ? @"Kiểm tra lại" : @"OK"
                                                  style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (ok) [self runCheckDebAtPath:self.result.debPath item:self.currentItem resetUI:NO];
        }]];
        [self presentViewController:done animated:YES completion:nil];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Bảng

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.result ? 6 : 1;
}

// 1.2.6: chi tiet thu gon mac dinh — 1 tweak khong keo dai ca man hinh.
// Moi muc chi tiet chi 1 hang tom tat, bam moi xo xuong xem tung dong.
- (NSInteger)collapsedRowCount:(NSUInteger)count section:(NSInteger)section {
    if (count == 0) return 1;
    return [self.expandedSections containsObject:@(section)] ? (NSInteger)count + 1 : 1;
}

- (BOOL)isExpandFooterRow:(NSIndexPath *)indexPath count:(NSUInteger)count {
    if (!self.result) {
        if (count <= 5) return NO;
        BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
        return indexPath.row == (expanded ? (NSInteger)count : 5);
    }
    if (indexPath.section < 1 || indexPath.section > 4 || count == 0) return NO;
    BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
    return expanded ? indexPath.row == (NSInteger)count : indexPath.row == 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.result) {
        NSUInteger count = self.khoItems.count;
        if (count <= 5) return (NSInteger)count;
        return [self.expandedSections containsObject:@(0)] ? (NSInteger)count + 1 : 6;
    }
    switch (section) {
        case 0: return 2; // kết quả + chọn dạng máy đích
        case 1: return [self collapsedRowCount:self.result.checklist.count section:1];
        case 2: return [self collapsedRowCount:self.result.missingFiles.count section:2];
        case 3: return [self collapsedRowCount:[self extraAndMismatched].count section:3];
        case 4: return [self collapsedRowCount:self.result.warnings.count section:4];
        default: return 2;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.result) return [NSString stringWithFormat:
        @"Chọn file .deb trong kho backup (%lu bản), hoặc nút thư mục ở góc phải",
        (unsigned long)self.khoItems.count];
    switch (section) {
        case 0: return @"Kết quả";
        case 1: return [NSString stringWithFormat:@"Checklist (%lu mục)",
                        (unsigned long)self.result.checklist.count];
        case 2: return [NSString stringWithFormat:@"File thiếu (%lu)",
                        (unsigned long)self.result.missingFiles.count];
        case 3: return [NSString stringWithFormat:@"File thừa / lệch (%lu)",
                        (unsigned long)[self extraAndMismatched].count];
        case 4: return [NSString stringWithFormat:@"Cảnh báo (%lu)",
                        (unsigned long)self.result.warnings.count];
        default: return @"Thao tác";
    }
}

- (UIColor *)colorForResult {
    switch (self.result.color) {
        case TPCheckColorGreen: return [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        case TPCheckColorYellow: return [UIColor systemOrangeColor];
        default: return [UIColor systemRedColor];
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"CheckCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    for (UIView *subview in [cell.contentView.subviews copy]) {
        if (subview.tag == 777 || subview.tag == 778) [subview removeFromSuperview];
    }
    NSUInteger sectionCount = [self detailCountForSection:indexPath.section];
    if ([self isExpandFooterRow:indexPath count:sectionCount]) {
        BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
        cell.textLabel.text = expanded
            ? @"Thu gọn danh sách ▲"
            : (self.result
               ? [NSString stringWithFormat:@"%lu mục — bấm để xổ xuống xem ▼",
                  (unsigned long)sectionCount]
               : [NSString stringWithFormat:@"Còn %lu mục nữa ở dưới — bấm để xổ xuống xem ▼",
                  (unsigned long)(sectionCount - 5)]);
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.detailTextLabel.text = nil;
        return cell;
    }
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.textColor = [UIColor labelColor];
    if (!self.result) {
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.khoItems.count) {
            cell.textLabel.text = @"Kho backup trống — backup tweak trước rồi quay lại kiểm tra.";
            cell.detailTextLabel.text = nil;
            return cell;
        }
        TPBackupItem *item = self.khoItems[(NSUInteger)indexPath.row];
        cell.textLabel.text = item.displayName;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@",
                                     item.version, item.sessionName,
                                     item.hasPrefs ? @"có prefs" : @"thiếu prefs"];
        cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme trailingSymbol:@"›"];
        return cell;
    }
    if (indexPath.section == 0 && indexPath.row == 1) {
        cell.textLabel.text = @"Dạng máy đích để chấm:";
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISegmentedControl *selector = [[UISegmentedControl alloc]
            initWithItems:@[@"Giữ theo gói", @"Rootless", @"Roothide", @"Rootful"]];
        selector.tag = 778;
        selector.selectedSegmentIndex = self.selectedTargetIndex;
        [selector setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12] }
                                forState:UIControlStateNormal];
        [selector addTarget:self action:@selector(targetSelectionChanged:)
           forControlEvents:UIControlEventValueChanged];
        selector.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:selector];
        [NSLayoutConstraint activateConstraints:@[
            [selector.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [selector.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [selector.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
            [selector.heightAnchor constraintEqualToConstant:32],
        ]];
        return cell;
    }
    if (indexPath.section == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.textLabel.text = [NSString stringWithFormat:@"%@ %@ — %ld%%",
                               self.result.displayName, self.result.version, (long)self.result.percent];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:17];
        NSString *targetLabel = self.selectedTargetIndex == 0
            ? [NSString stringWithFormat:@"Giữ theo gói (%@)",
               [TPSchemeUtil nameForScheme:self.result.targetScheme]]
            : [TPSchemeUtil nameForScheme:self.result.targetScheme];
        cell.detailTextLabel.text = [NSString stringWithFormat:
            @"%@\nDạng đích chấm theo: %@\nThiếu %lu · thừa %lu · lệch %lu · cảnh báo %lu\n%@",
            [self.result colorName], targetLabel,
            (unsigned long)self.result.missingFiles.count,
            (unsigned long)self.result.extraFiles.count,
            (unsigned long)self.result.mismatchedFiles.count,
            (unsigned long)self.result.warnings.count,
            self.result.debPath.lastPathComponent];
        cell.accessoryView = [TPSchemeUtil badgeViewForScheme:self.result.scheme];
        UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        bar.tag = 777;
        bar.progress = (float)self.result.percent / 100.0f;
        bar.progressTintColor = [self colorForResult];
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:bar];
        [NSLayoutConstraint activateConstraints:@[
            [bar.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [bar.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [bar.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
            [bar.heightAnchor constraintEqualToConstant:8],
        ]];
        return cell;
    }
    if (indexPath.section == 1) {
        NSDictionary *row = self.result.checklist[(NSUInteger)indexPath.row];
        BOOL ok = [row[@"ok"] boolValue];
        cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", ok ? @"✓" : @"⚠", row[@"title"]];
        cell.textLabel.textColor = ok ? [UIColor labelColor] : [UIColor systemOrangeColor];
        cell.detailTextLabel.text = row[@"detail"];
        return cell;
    }
    if (indexPath.section == 2) {
        if (self.result.missingFiles.count == 0) {
            cell.textLabel.text = @"Không thiếu file nào";
            cell.detailTextLabel.text = nil;
            return cell;
        }
        NSDictionary *missing = self.result.missingFiles[(NSUInteger)indexPath.row];
        cell.textLabel.text = missing[@"name"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", missing[@"type"], missing[@"path"]];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.section == 3) {
        NSArray<NSDictionary *> *rows = [self extraAndMismatched];
        if (rows.count == 0) {
            cell.textLabel.text = @"Không thừa/lệch file nào";
            cell.detailTextLabel.text = nil;
            return cell;
        }
        NSDictionary *row = rows[(NSUInteger)indexPath.row];
        cell.textLabel.text = row[@"name"];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@%@",
                                     row[@"type"], row[@"path"],
                                     [row[@"detail"] length] > 0
                                         ? [NSString stringWithFormat:@"\n%@", row[@"detail"]] : @""];
        return cell;
    }
    if (indexPath.section == 4) {
        if (self.result.warnings.count == 0) {
            cell.textLabel.text = @"Không có cảnh báo";
            cell.detailTextLabel.text = nil;
            return cell;
        }
        cell.textLabel.text = self.result.warnings[(NSUInteger)indexPath.row];
        cell.textLabel.font = [UIFont systemFontOfSize:13];
        cell.detailTextLabel.text = nil;
        return cell;
    }
    if (indexPath.row == 0) {
        cell.textLabel.text = @"Xuất báo cáo kiểm tra…";
        cell.textLabel.textColor = [UIColor systemBlueColor];
    } else {
        cell.textLabel.text = @"Xoá bản backup này";
        cell.textLabel.textColor = [UIColor systemRedColor];
    }
    cell.detailTextLabel.text = nil;
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.result && indexPath.section == 0) return indexPath.row == 0 ? 112 : 78;
    return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSUInteger sectionCount = [self detailCountForSection:indexPath.section];
    if ([self isExpandFooterRow:indexPath count:sectionCount]) {
        if ([self.expandedSections containsObject:@(indexPath.section)]) {
            [self.expandedSections removeObject:@(indexPath.section)];
        } else {
            [self.expandedSections addObject:@(indexPath.section)];
        }
        [tableView reloadData];
        return;
    }
    if (!self.result) {
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.khoItems.count) return;
        TPBackupItem *item = self.khoItems[(NSUInteger)indexPath.row];
        if (item.archivePath.length > 0) {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Bản backup dạng zip"
                                 message:@"Mở qua tab Kho backup → Import để giải nén rồi kiểm tra từng tweak."
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        [self checkItem:item];
        return;
    }
    if (indexPath.section == 2 && indexPath.row < (NSInteger)self.result.missingFiles.count) {
        NSDictionary *missing = self.result.missingFiles[(NSUInteger)indexPath.row];
        UIAlertController *sheet = [UIAlertController
            alertControllerWithTitle:missing[@"name"]
                             message:missing[@"path"]
                      preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Mở đường dẫn" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self openPathForMissing:missing];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Tìm tự động toàn máy" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self searchMissing:missing];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Tự chọn file thay thế (Files)" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self pickReplacementForMissing:missing];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Nhập đường dẫn file thay thế" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self typeReplacementPathForMissing:missing];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    if (indexPath.section == 5) {
        if (indexPath.row == 0) [self exportReportTapped];
        else [self deleteCheckedBackupTapped];
    }
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.result) return nil;
    if (indexPath.section != 0 && indexPath.section != 5) return nil;
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Xoá" handler:^(UIContextualAction *action, UIView *sourceView,
                               void (^completion)(BOOL)) {
        [self deleteCheckedBackupTapped];
        completion(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

@end
