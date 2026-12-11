#import "TPImportViewController.h"
#import "TPArchive.h"
#import "TPBackupManager.h"
#import "TPCheck.h"
#import "TPConvert.h"
#import "TPHelperClient.h"
#import <UserNotifications/UserNotifications.h>
#import "TPProgressHUD.h"
#import "TPRestoreManager.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPLog.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TPImportViewController () <UIDocumentPickerDelegate, UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<TPBackupItem *> *items;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedKeys;
@property (nonatomic, assign) TPScheme targetScheme;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *perFileTarget;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *convertedPaths;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *perFileWarnings;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *perFileCheckPercent;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *perFileCheckColor;
@property (nonatomic, strong) UISegmentedControl *modeControl;
@property (nonatomic, strong) UISwitch *saveConvertedSwitch;
@property (nonatomic, copy) NSString *sourceDescription;
@property (nonatomic, copy) NSArray<TPBackupItem *> *problemItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *doneNotes; // key -> ghi chú đã cài đủ
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *skippedNotes;
@property (nonatomic, strong) NSMutableSet<NSString *> *forcedKeys; // ép cài lại file đã xong
@property (nonatomic, assign) BOOL restoredFromDisk;
@property (nonatomic, assign) BOOL editMode; // chế độ chỉnh sửa: tick mục để xoá khỏi danh sách đã lưu
@property (nonatomic, strong) NSMutableSet<NSString *> *editSelectedKeys;
@property (nonatomic, assign) BOOL listExpanded; // danh sách dài: hiện 5 hàng đầu + hàng xổ xuống
@property (nonatomic, strong) UILabel *stickySummary;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, assign) NSInteger sortMode; // 0 lỗi trước, 1 tên A-Z, 2 dung lượng, 3 ngày backup // đã chọn nhưng thiếu phụ thuộc/xung đột
- (void)pickTapped;
- (void)typePathTapped;
- (void)restoreTapped;
- (NSString *)keyForItem:(TPBackupItem *)item;
@end

@implementation TPImportViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Import / Restore";
        self.items = @[];
        self.selectedKeys = [NSMutableSet set];
        self.sourceDescription = @"";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *pick = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(pickTapped)];
    UIBarButtonItem *typePath = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"keyboard"]
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self action:@selector(typePathTapped)];
    self.navigationItem.rightBarButtonItems = @[pick, typePath];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Chọn hết" style:UIBarButtonItemStylePlain
               target:self action:@selector(selectAllTapped)];
    UIBarButtonItem *help = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"questionmark.circle"]
                style:UIBarButtonItemStylePlain target:self action:@selector(helpTapped)];
    self.navigationItem.rightBarButtonItems = @[pick, typePath, help];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Tìm tên / package ID";
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    self.searchText = @"";
    self.sortMode = 0;
    // Dạng đích mặc định = dạng máy hiện tại; thẻ 2x2 ở đầu danh sách để đổi.
    self.targetScheme = [TPSchemeUtil deviceScheme];
    self.filterControl = [[UISegmentedControl alloc] initWithItems:@[@"Tất cả", @"Rootless", @"Roothide", @"Rootful"]];
    self.filterControl.selectedSegmentIndex = 0;
    [self.filterControl addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
    self.perFileTarget = [NSMutableDictionary dictionary];
    self.convertedPaths = [NSMutableDictionary dictionary];
    self.perFileWarnings = [NSMutableDictionary dictionary];
    self.perFileCheckPercent = [NSMutableDictionary dictionary];
    self.perFileCheckColor = [NSMutableDictionary dictionary];
    self.modeControl = [[UISegmentedControl alloc] initWithItems:@[@"Tweak + prefs", @"Chỉ tweak", @"Chỉ prefs"]];
    self.modeControl.selectedSegmentIndex = 0;
    self.saveConvertedSwitch = [[UISwitch alloc] init];
    self.saveConvertedSwitch.on = NO;
    [self.saveConvertedSwitch addTarget:self action:@selector(saveSessionChanged:)
                       forControlEvents:UIControlEventValueChanged];
    [self.modeControl addTarget:self action:@selector(saveSessionChanged:)
               forControlEvents:UIControlEventValueChanged];
    self.doneNotes = [NSMutableDictionary dictionary];
    self.skippedNotes = [NSMutableDictionary dictionary];
    self.forcedKeys = [NSMutableSet set];
    self.editSelectedKeys = [NSMutableSet set];
    [self loadSession];
}

#pragma mark - Lưu/khôi phục đợt restore (sống qua respring/tắt app/khởi động lại)

- (NSString *)sessionFilePath {
    return [[TPBackupManager backupRoot] stringByAppendingPathComponent:@"restore-session.json"];
}

- (NSDictionary *)serializeItem:(TPBackupItem *)item {
    return @{
        @"packageID": item.packageID ?: @"", @"displayName": item.displayName ?: @"",
        @"version": item.version ?: @"", @"author": item.author ?: @"",
        @"debPath": item.debPath ?: @"", @"scheme": @(item.scheme),
        @"dependsRaw": item.dependsRaw ?: @"", @"conflictsRaw": item.conflictsRaw ?: @"",
        @"originSourceName": item.originSourceName ?: @"",
        @"originSourceURL": item.originSourceURL ?: @"",
        @"scriptNames": item.scriptNames ?: @[],
        @"prefsBackups": item.prefsBackups ?: @[], @"dataBackups": item.dataBackups ?: @[],
        @"fileList": item.fileList ?: @[],
        @"sessionName": item.sessionName ?: @"", @"sessionRoot": item.sessionRoot ?: @"",
        @"checkPercent": @(item.checkPercent), @"checkColor": @(item.checkColor),
        @"convertWarnings": item.convertWarnings ?: @[],
        @"date": @([item.date timeIntervalSince1970]),
    };
}

- (TPBackupItem *)deserializeItem:(NSDictionary *)dict {
    TPBackupItem *item = [[TPBackupItem alloc] init];
    item.packageID = dict[@"packageID"] ?: @"";
    item.displayName = dict[@"displayName"] ?: item.packageID;
    item.version = dict[@"version"] ?: @"";
    item.author = dict[@"author"] ?: @"";
    item.debPath = dict[@"debPath"] ?: @"";
    item.scheme = (TPScheme)[dict[@"scheme"] integerValue];
    item.dependsRaw = dict[@"dependsRaw"] ?: @"";
    item.conflictsRaw = dict[@"conflictsRaw"] ?: @"";
    item.originSourceName = dict[@"originSourceName"] ?: @"";
    item.originSourceURL = dict[@"originSourceURL"] ?: @"";
    item.scriptNames = dict[@"scriptNames"] ?: @[];
    item.prefsBackups = dict[@"prefsBackups"] ?: @[];
    item.dataBackups = dict[@"dataBackups"] ?: @[];
    item.fileList = dict[@"fileList"] ?: @[];
    item.sessionName = dict[@"sessionName"] ?: @"";
    item.sessionRoot = dict[@"sessionRoot"] ?: @"";
    item.checkPercent = dict[@"checkPercent"] ? [dict[@"checkPercent"] integerValue] : -1;
    item.checkColor = dict[@"checkColor"] ? [dict[@"checkColor"] integerValue] : 1;
    item.convertWarnings = dict[@"convertWarnings"] ?: @[];
    item.date = [NSDate dateWithTimeIntervalSince1970:[dict[@"date"] doubleValue]];
    item.legacy = NO;
    item.integrityOK = YES;
    return item;
}

// Ghi bảng restore xuống đĩa ở MỌI thay đổi trạng thái.
- (void)saveSessionChanged:(id)sender { [self saveSession]; }

- (void)updateStickySummary {
    if (self.items.count == 0) {
        self.tableView.tableHeaderView = nil;
        self.stickySummary = nil;
        return;
    }
    if (!self.stickySummary) {
        self.stickySummary = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52)];
        self.stickySummary.numberOfLines = 0;
        self.stickySummary.textAlignment = NSTextAlignmentCenter;
        self.stickySummary.font = [UIFont boldSystemFontOfSize:13];
        self.stickySummary.textColor = [UIColor whiteColor];
        self.stickySummary.backgroundColor = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        self.tableView.tableHeaderView = self.stickySummary;
    }
    NSUInteger remaining = self.items.count - self.doneNotes.count;
    self.stickySummary.text = [NSString stringWithFormat:
        @"%@%lu tweak · đã chọn %lu · đã cài đủ %lu · còn lại %lu",
        self.restoredFromDisk ? @"Đợt restore đang dở — " : @"",
        (unsigned long)self.items.count, (unsigned long)self.selectedKeys.count,
        (unsigned long)self.doneNotes.count, (unsigned long)remaining];
}

- (void)saveSession {
    [self updateStickySummary];
    if (self.items.count == 0) return;
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    for (TPBackupItem *item in self.items) [items addObject:[self serializeItem:item]];
    NSDictionary *session = @{
        @"sourceDescription": self.sourceDescription ?: @"",
        @"targetScheme": @(self.targetScheme),
        @"mode": @(self.modeControl.selectedSegmentIndex),
        @"filter": @(self.filterControl.selectedSegmentIndex),
        @"saveConverted": @(self.saveConvertedSwitch.on),
        @"items": items,
        @"selectedKeys": [self.selectedKeys allObjects],
        @"perFileTarget": self.perFileTarget ?: @{},
        @"perFileWarnings": self.perFileWarnings ?: @{},
        @"doneNotes": self.doneNotes ?: @{},
        @"skippedNotes": self.skippedNotes ?: @{},
        @"savedAt": @([[NSDate date] timeIntervalSince1970]),
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:session options:0 error:nil];
    if (data) {
        [[NSFileManager defaultManager] createDirectoryAtPath:[TPBackupManager backupRoot]
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToFile:[self sessionFilePath] atomically:YES];
    }
}

- (void)loadSession {
    NSData *data = [NSData dataWithContentsOfFile:[self sessionFilePath]];
    if (!data) return;
    NSDictionary *session = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![session isKindOfClass:[NSDictionary class]]) return;
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    for (NSDictionary *dict in session[@"items"] ?: @[]) {
        if ([dict isKindOfClass:[NSDictionary class]]) [items addObject:[self deserializeItem:dict]];
    }
    if (items.count == 0) return;
    self.items = [items copy];
    self.sourceDescription = session[@"sourceDescription"] ?: @"";
    self.targetScheme = (TPScheme)[session[@"targetScheme"] integerValue];
    self.modeControl.selectedSegmentIndex = [session[@"mode"] integerValue];
    self.filterControl.selectedSegmentIndex = [session[@"filter"] integerValue];
    self.saveConvertedSwitch.on = [session[@"saveConverted"] boolValue];
    self.selectedKeys = [NSMutableSet setWithArray:session[@"selectedKeys"] ?: @[]];
    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    for (NSString *key in session[@"perFileTarget"] ?: @{}) {
        targets[key] = @([session[@"perFileTarget"][key] integerValue]);
    }
    self.perFileTarget = targets;
    self.perFileWarnings = [NSMutableDictionary dictionaryWithDictionary:session[@"perFileWarnings"] ?: @{}];
    self.doneNotes = [NSMutableDictionary dictionaryWithDictionary:session[@"doneNotes"] ?: @{}];
    self.skippedNotes = [NSMutableDictionary dictionaryWithDictionary:session[@"skippedNotes"] ?: @{}];
    self.restoredFromDisk = YES;
    TPLog(@"Khoi phuc dot restore dang do: %lu tweak, %lu da cai du",
          (unsigned long)items.count, (unsigned long)self.doneNotes.count);
}

// Xoá mục khỏi DANH SÁCH ĐÃ LƯU của TweakPacker — chỉ xoá thủ công, không bao
// giờ tự xoá sau cài/respring. Không gỡ tweak khỏi máy, không xoá file backup gốc.
- (void)confirmDeleteKeys:(NSSet<NSString *> *)keys title:(NSString *)title {
    if (keys.count == 0) return;
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:title
                         message:[NSString stringWithFormat:
            @"Xoá %lu mục khỏi danh sách restore đã lưu của TweakPacker?\n\n"
            @"Việc này CHỈ xoá dòng trong danh sách của TweakPacker.\n"
            @"• KHÔNG gỡ tweak khỏi máy.\n"
            @"• KHÔNG xoá file backup/.zip gốc.",
            (unsigned long)keys.count]
                  preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá khỏi danh sách"
                                                style:UIAlertActionStyleDestructive
                                              handler:^(UIAlertAction *a) {
        NSMutableArray<TPBackupItem *> *remaining = [NSMutableArray array];
        for (TPBackupItem *item in self.items) {
            NSString *key = [self keyForItem:item];
            if ([keys containsObject:key]) {
                [self.selectedKeys removeObject:key];
                [self.doneNotes removeObjectForKey:key];
                [self.skippedNotes removeObjectForKey:key];
                [self.forcedKeys removeObject:key];
                [self.perFileTarget removeObjectForKey:key];
                [self.perFileWarnings removeObjectForKey:key];
            } else {
                [remaining addObject:item];
            }
        }
        self.items = [remaining copy];
        [self.editSelectedKeys removeAllObjects];
        if (self.items.count == 0) {
            [[NSFileManager defaultManager] removeItemAtPath:[self sessionFilePath] error:nil];
            self.restoredFromDisk = NO;
            self.tableView.tableHeaderView = nil;
            self.editMode = NO;
            [self.tableView reloadData];
        } else {
            { [self saveSession]; [self.tableView reloadData]; }
        }
        [TPBackupManager recordHistoryAction:@"Xoá mục khỏi danh sách restore" packageID:@""
                                          ok:YES
                                      detail:[NSString stringWithFormat:@"%lu mục (chỉ xoá khỏi danh sách, không gỡ tweak, không xoá backup gốc)",
                                              (unsigned long)keys.count]];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)endSessionTapped {
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:@"Kết thúc đợt này?"
                         message:@"Xoá bảng restore đã lưu (danh sách, lựa chọn, ghi chú). Các tweak đã cài không bị ảnh hưởng; lịch sử vẫn được giữ."
                  preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Kết thúc đợt" style:UIAlertActionStyleDestructive
                                              handler:^(UIAlertAction *a) {
        [[NSFileManager defaultManager] removeItemAtPath:[self sessionFilePath] error:nil];
        self.items = @[];
        [self.selectedKeys removeAllObjects];
        [self.doneNotes removeAllObjects];
        [self.skippedNotes removeAllObjects];
        [self.forcedKeys removeAllObjects];
        self.restoredFromDisk = NO;
        self.tableView.tableHeaderView = nil;
        [TPBackupManager recordHistoryAction:@"Kết thúc đợt restore" packageID:@""
                                          ok:YES detail:self.sourceDescription ?: @""];
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)helpTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Ý nghĩa màu và nhãn dạng máy"
                         message:@"● Xanh: an toàn + đầy đủ, sẵn sàng cài.\n"
                                 @"● Vàng: cài được nhưng có thiếu/cảnh báo nhẹ — đọc kỹ trước khi cài.\n"
                                 @"● Đỏ: nguy hiểm/thiếu file lõi/sai dạng — app sẽ dừng hỏi, không tự cài.\n\n"
                                 @"Nhãn xanh lá ở cuối hàng là dạng máy của file: Rootless (máy jailbreak không root, /var/jb), "
                                 @"Roothide (jbroot ẩn), Rootful (jailbreak truyền thống). "
                                 @"File lệch dạng máy sẽ được convert từng file khi restore; file đúng dạng giữ nguyên."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đã hiểu" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchText = searchController.searchBar.text ?: @"";
    { [self saveSession]; [self.tableView reloadData]; }
}

// Trùng package nhiều phiên bản: bản mới nhất tự tick, bản cũ bỏ tick + gắn nhãn.
- (NSDictionary<NSString *, NSString *> *)newestVersionByPackage {
    NSMutableDictionary<NSString *, NSString *> *newest = [NSMutableDictionary dictionary];
    for (TPBackupItem *item in self.items) {
        NSString *current = newest[item.packageID];
        if (!current || [item.version compare:current options:NSNumericSearch] == NSOrderedDescending) {
            newest[item.packageID] = item.version;
        }
    }
    return [newest copy];
}

- (BOOL)isOlderDuplicate:(TPBackupItem *)item {
    NSString *newest = [self newestVersionByPackage][item.packageID];
    return newest && ![newest isEqualToString:item.version];
}

- (void)applyDuplicateSelection {
    for (TPBackupItem *item in self.items) {
        if ([self isOlderDuplicate:item]) {
            [self.selectedKeys removeObject:[self keyForItem:item]];
        }
    }
}

- (void)selectAllTapped {
    BOOL allSelected = self.items.count > 0 && self.selectedKeys.count == self.items.count;
    [self.selectedKeys removeAllObjects];
    if (!allSelected) {
        for (TPBackupItem *item in self.items) {
            if (!self.doneNotes[[self keyForItem:item]]) {
                [self.selectedKeys addObject:[self keyForItem:item]];
            }
        }
    }
    { [self saveSession]; [self.tableView reloadData]; }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
    [self updateStickySummary];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self saveSession];
}

- (NSString *)keyForItem:(TPBackupItem *)item {
    return [NSString stringWithFormat:@"%@|%@|%@", item.packageID, item.version, item.debPath];
}

- (void)pickTapped {
    UTType *dataType = [UTType typeWithIdentifier:@"public.data"];
    UTType *folderType = [UTType typeWithIdentifier:@"public.folder"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[dataType, folderType]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    [url startAccessingSecurityScopedResource];
    BOOL isDir = NO;
    [[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDir];
    NSString *target = url.path;
    if (!isDir) {
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:url.lastPathComponent];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:tmp error:nil];
        target = tmp;
    }
    [url stopAccessingSecurityScopedResource];
    [self importPath:target];
}

- (void)typePathTapped {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Nhập đường dẫn import"
                         message:@"File .deb, thư mục backup, hoặc file .zip/.tar.gz"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"/var/mobile/...";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Mở" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *path = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (path.length > 0) [self importPath:path];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importPaths:(NSArray<NSString *> *)paths {
    if (paths.count == 1) { [self importPath:paths.firstObject]; return; }
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang đọc các mục đã tick…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<TPBackupItem *> *merged = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        NSMutableArray<NSString *> *errors = [NSMutableArray array];
        for (NSString *path in paths) {
            NSString *errorMessage = nil;
            NSArray<TPBackupItem *> *items = [self scanImportPath:path error:&errorMessage];
            if (items.count == 0 && errorMessage.length > 0) {
                [errors addObject:[NSString stringWithFormat:@"%@: %@",
                                   path.lastPathComponent, errorMessage]];
            }
            for (TPBackupItem *item in items) {
                NSString *key = item.debPath ?: item.packageID;
                if (key.length > 0 && [seen containsObject:key]) continue;
                if (key.length > 0) [seen addObject:key];
                [merged addObject:item];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            if (merged.count == 0) {
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:@"Không thấy tweak nào để restore"
                    message:errors.count > 0 ? [errors componentsJoinedByString:@"\n"]
                        : @"Các mục đã tick không chứa .deb hoặc manifest hợp lệ."
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                return;
            }
            self.items = [merged copy];
            self.sourceDescription = [NSString stringWithFormat:@"Kho restore (%lu mục)",
                                      (unsigned long)paths.count];
            [self.selectedKeys removeAllObjects];
            [self.doneNotes removeAllObjects];
            [self.skippedNotes removeAllObjects];
            [self.forcedKeys removeAllObjects];
            self.restoredFromDisk = NO;
            self.tableView.tableHeaderView = nil;
            [self resetPerFileState];
            for (TPBackupItem *item in merged) [self.selectedKeys addObject:[self keyForItem:item]];
            [self applyDuplicateSelection];
            { [self saveSession]; [self.tableView reloadData]; }
            if (errors.count > 0) {
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:@"Một số mục không đọc được"
                    message:[errors componentsJoinedByString:@"\n"]
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        });
    });
}

- (void)importPath:(NSString *)path {
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang đọc file import…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *errorMessage = nil;
        NSArray<TPBackupItem *> *items = [self scanImportPath:path error:&errorMessage];
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            if (items.count == 0) {
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:@"Không thấy tweak nào để restore"
                                     message:errorMessage ?: @"File/thư mục không chứa .deb hoặc manifest hợp lệ."
                              preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                return;
            }
            self.items = items;
            self.sourceDescription = path.lastPathComponent;
            [self.selectedKeys removeAllObjects];
            [self.doneNotes removeAllObjects];
            [self.skippedNotes removeAllObjects];
            [self.forcedKeys removeAllObjects];
            self.restoredFromDisk = NO;
            self.tableView.tableHeaderView = nil;
            [self resetPerFileState];
            for (TPBackupItem *item in items) {
                [self.selectedKeys addObject:[self keyForItem:item]];
            }
            [self applyDuplicateSelection];
            { [self saveSession]; [self.tableView reloadData]; }
        });
    });
}

// Quét đường dẫn import thành danh sách item (giải nén zip/tar vào thư mục tạm).
- (NSArray<TPBackupItem *> *)scanImportPath:(NSString *)path error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Không thấy đường dẫn: %@", path];
        return @[];
    }
    NSString *lower = path.lowercaseString;
    if (isDir) {
        // Thư mục có thể là 1 đợt backup (manifest ngay trong) hoặc kho nhiều đợt.
        NSArray<TPBackupItem *> *items = [TPBackupManager itemsInDirectory:path.stringByDeletingLastPathComponent];
        NSMutableArray<TPBackupItem *> *filtered = [NSMutableArray array];
        for (TPBackupItem *item in items) {
            if ([item.sessionDirectory isEqualToString:path] ||
                [item.sessionName isEqualToString:path.lastPathComponent]) {
                [filtered addObject:item];
            }
        }
        if (filtered.count > 0) return [filtered copy];
        return [TPBackupManager itemsInDirectory:path];
    }
    if ([lower hasSuffix:@".zip"] || [lower hasSuffix:@".tar.gz"] ||
        [lower hasSuffix:@".tgz"] || [lower hasSuffix:@".tar"]) {
        NSString *dest = [[[TPBackupManager backupRoot] stringByAppendingPathComponent:@"import-session-files"]
                          stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSString *extractError = nil;
        BOOL ok = NO;
        if ([lower hasSuffix:@".zip"]) {
            ok = [TPArchive unzipAtPath:path toDirectory:dest password:nil error:&extractError];
            if (!ok) {
                // Có thể zip đặt mật khẩu: hỏi người dùng ở luồng chính.
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self promptZipPasswordForPath:path];
                });
                if (errorMessage) *errorMessage = extractError;
                return @[];
            }
        } else {
            ok = [TPArchive untarAtPath:path toDirectory:dest error:&extractError];
        }
        if (!ok) {
            if (errorMessage) *errorMessage = extractError ?: @"Giải nén thất bại.";
            return @[];
        }
        NSArray<TPBackupItem *> *items = [TPBackupManager itemsInDirectory:dest];
        if (items.count == 0) {
            // Zip chứa thẳng .deb không manifest: quét đệ quy file .deb.
            items = [self scanDebFilesRecursively:dest];
        }
        return items;
    }
    if ([lower hasSuffix:@".deb"]) {
        return [self scanDebFilesRecursively:path.stringByDeletingLastPathComponent
                                onlyFile:path.lastPathComponent];
    }
    if (errorMessage) *errorMessage = @"Định dạng chưa hỗ trợ. Nhận: .deb, thư mục, .zip, .tar.gz.";
    return @[];
}

- (void)promptZipPasswordForPath:(NSString *)path {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Zip có mật khẩu?"
                         message:@"Nhập mật khẩu của file zip để mở."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"Mật khẩu zip";
        textField.secureTextEntry = YES;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Mở" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *password = alert.textFields.firstObject.text ?: @"";
        NSString *dest = [[[TPBackupManager backupRoot] stringByAppendingPathComponent:@"import-session-files"]
                          stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSString *extractError = nil;
        if ([TPArchive unzipAtPath:path toDirectory:dest password:password error:&extractError]) {
            NSArray<TPBackupItem *> *items = [TPBackupManager itemsInDirectory:dest];
            if (items.count == 0) items = [self scanDebFilesRecursively:dest];
            self.items = items;
            self.sourceDescription = path.lastPathComponent;
            [self.selectedKeys removeAllObjects];
            [self.doneNotes removeAllObjects];
            [self.skippedNotes removeAllObjects];
            [self.forcedKeys removeAllObjects];
            self.restoredFromDisk = NO;
            self.tableView.tableHeaderView = nil;
            [self resetPerFileState];
            for (TPBackupItem *item in items) [self.selectedKeys addObject:[self keyForItem:item]];
            [self applyDuplicateSelection];
            { [self saveSession]; [self.tableView reloadData]; }
        } else {
            UIAlertController *fail = [UIAlertController
                alertControllerWithTitle:@"Không mở được zip"
                                 message:extractError ?: @"Sai mật khẩu hoặc file hỏng."
                          preferredStyle:UIAlertControllerStyleAlert];
            [fail addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:fail animated:YES completion:nil];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSArray<TPBackupItem *> *)scanDebFilesRecursively:(NSString *)directory {
    return [self scanDebFilesRecursively:directory onlyFile:nil];
}

- (NSArray<TPBackupItem *> *)scanDebFilesRecursively:(NSString *)directory onlyFile:(NSString *)onlyFile {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:directory];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject]) != nil) {
        if (![relative.lowercaseString hasSuffix:@".deb"]) continue;
        if (onlyFile && ![relative.lastPathComponent isEqualToString:onlyFile]) continue;
        NSString *full = [directory stringByAppendingPathComponent:relative];
        // Dùng lại đường legacy của kho: đặt tạm vào itemsInDirectory theo thư mục cha.
        NSArray<TPBackupItem *> *found = [TPBackupManager itemsInDirectory:full.stringByDeletingLastPathComponent];
        for (TPBackupItem *item in found) {
            if ([item.debPath isEqualToString:full]) {
                BOOL duplicate = NO;
                for (TPBackupItem *existing in items) {
                    if ([existing.debPath isEqualToString:item.debPath]) duplicate = YES;
                }
                if (!duplicate) [items addObject:item];
            }
        }
        if (onlyFile) break;
    }
    return [items copy];
}

#pragma mark - Restore

- (TPScheme)selectedConvertScheme {
    return self.targetScheme;
}

- (void)resetPerFileState {
    [self.perFileTarget removeAllObjects];
    [self.convertedPaths removeAllObjects];
    [self.perFileWarnings removeAllObjects];
    [self.perFileCheckPercent removeAllObjects];
    [self.perFileCheckColor removeAllObjects];
}

- (void)filterChanged {
    { [self saveSession]; [self.tableView reloadData]; }
}

- (NSArray<TPBackupItem *> *)visibleItems {
    TPScheme filter = TPSchemeUnknown;
    switch (self.filterControl.selectedSegmentIndex) {
        case 1: filter = TPSchemeRootless; break;
        case 2: filter = TPSchemeRoothide; break;
        case 3: filter = TPSchemeRootful; break;
        default: break;
    }
    NSMutableArray<TPBackupItem *> *visible = [NSMutableArray array];
    NSString *query = [self.searchText.lowercaseString
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    for (TPBackupItem *item in self.items) {
        if (filter != TPSchemeUnknown && item.scheme != filter) continue;
        if (query.length > 0 &&
            ![item.displayName.lowercaseString containsString:query] &&
            ![item.packageID.lowercaseString containsString:query]) continue;
        [visible addObject:item];
    }
    [visible sortUsingComparator:^NSComparisonResult(TPBackupItem *a, TPBackupItem *b) {
        switch (self.sortMode) {
            case 1:
                return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
            case 2:
                if (a.debSize != b.debSize) return a.debSize > b.debSize ? NSOrderedAscending : NSOrderedDescending;
                return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
            case 3:
                return [b.date compare:a.date];
            default: { // lỗi trước: đỏ > vàng > xanh, rồi tên
                NSNumber *ca = self.perFileCheckColor[[self keyForItem:a]];
                NSNumber *cb = self.perFileCheckColor[[self keyForItem:b]];
                NSInteger colorA = ca ? ca.integerValue : a.checkColor;
                NSInteger colorB = cb ? cb.integerValue : b.checkColor;
                if (colorA != colorB) return colorA > colorB ? NSOrderedAscending : NSOrderedDescending;
                return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
            }
        }
    }];
    return [visible copy];
}

// Dạng đích riêng của 1 file: ưu tiên lựa chọn riêng, mặc định dạng đích chung.
- (TPScheme)targetSchemeForItem:(TPBackupItem *)item {
    NSNumber *override = self.perFileTarget[[self keyForItem:item]];
    if (override) return (TPScheme)override.integerValue;
    return self.targetScheme;
}

- (BOOL)itemNeedsConvert:(TPBackupItem *)item {
    // Dạng nguồn chưa rõ: KHÔNG tự đoán/convert; hỏi từng file khi restore.
    if (item.scheme == TPSchemeUnknown &&
        !self.perFileTarget[[self keyForItem:item]]) return NO;
    TPScheme target = [self targetSchemeForItem:item];
    return target != TPSchemeUnknown && item.scheme != target;
}

// Convert thử 1 file ngay để xem trước cảnh báo + màu kiểm tra; gốc không bị sửa.
- (void)previewConvertItem:(TPBackupItem *)item toScheme:(TPScheme)scheme completion:(void (^)(void))completion {
    NSString *key = [self keyForItem:item];
    self.perFileTarget[key] = @(scheme);
    if (scheme == TPSchemeUnknown || item.scheme == scheme) {
        [self.convertedPaths removeObjectForKey:key];
        [self.perFileWarnings removeObjectForKey:key];
        [self.perFileCheckPercent removeObjectForKey:key];
        [self.perFileCheckColor removeObjectForKey:key];
        if (completion) completion();
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *converted = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@_%@-%@.deb", item.packageID, item.version,
             [TPSchemeUtil nameForScheme:scheme].lowercaseString]];
        NSArray<NSString *> *warnings = nil;
        NSString *convertError = nil;
        BOOL ok = [TPConvert convertDebAtPath:item.debPath toScheme:scheme
                                       toPath:converted warnings:&warnings error:&convertError];
        TPCheckResult *check = ok ? [TPCheck checkDebAtPath:converted item:item] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                self.convertedPaths[key] = converted;
                self.perFileWarnings[key] = warnings ?: @[];
                if (check) {
                    self.perFileCheckPercent[key] = @(check.percent);
                    self.perFileCheckColor[key] = @(check.color);
                }
            } else {
                self.perFileWarnings[key] = @[convertError ?: @"Convert thất bại"];
                self.perFileCheckColor[key] = @(2);
                self.perFileCheckPercent[key] = @0;
            }
            { [self saveSession]; [self.tableView reloadData]; }
            if (completion) completion();
        });
    });
}

- (void)convertAllMismatched {
    NSMutableArray<TPBackupItem *> *mismatched = [NSMutableArray array];
    for (TPBackupItem *item in self.items) {
        if ([self itemNeedsConvert:item]) [mismatched addObject:item];
    }
    if (mismatched.count == 0) return;
    __block NSUInteger remaining = mismatched.count;
    for (TPBackupItem *item in mismatched) {
        [self previewConvertItem:item toScheme:self.targetScheme completion:^{
            remaining--;
            if (remaining == 0) { [self saveSession]; [self.tableView reloadData]; }
        }];
    }
}

- (void)showPerFileConvertSelector:(TPBackupItem *)item {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Convert riêng: %@", item.displayName]
                         message:[NSString stringWithFormat:@"Dạng nguồn: %@ · dạng đích chung: %@",
                                  [TPSchemeUtil nameForScheme:item.scheme],
                                  [TPSchemeUtil nameForScheme:self.targetScheme]]
                  preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *schemes = @[@(TPSchemeRootless), @(TPSchemeRoothide), @(TPSchemeRootful), @(TPSchemeUnknown)];
    for (NSNumber *schemeNumber in schemes) {
        TPScheme scheme = (TPScheme)schemeNumber.integerValue;
        NSString *title = scheme == TPSchemeUnknown ? @"Giữ nguyên" : [TPSchemeUtil nameForScheme:scheme];
        if (scheme == [self targetSchemeForItem:item]) title = [title stringByAppendingString:@" ✓"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [self previewConvertItem:item toScheme:scheme completion:nil];
        }]];
    }
    NSString *key = [self keyForItem:item];
    BOOL selected = [self.selectedKeys containsObject:key];
    [sheet addAction:[UIAlertAction actionWithTitle:selected ? @"Bỏ chọn restore" : @"Chọn restore"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        if (selected) [self.selectedKeys removeObject:key];
        else [self.selectedKeys addObject:key];
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)selectionActionsTapped {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"Đã chọn %lu/%lu tweak",
                                  (unsigned long)self.selectedKeys.count,
                                  (unsigned long)self.items.count]
                         message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Chọn tất cả" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        for (TPBackupItem *item in self.items) {
            if (!self.doneNotes[[self keyForItem:item]]) {
                [self.selectedKeys addObject:[self keyForItem:item]];
            }
        }
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Bỏ chọn tất cả" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self.selectedKeys removeAllObjects];
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    for (NSNumber *n in @[@(TPSchemeRootless), @(TPSchemeRoothide), @(TPSchemeRootful)]) {
        TPScheme scheme = (TPScheme)n.integerValue;
        [sheet addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"Chỉ chọn file %@",
                             [TPSchemeUtil nameForScheme:scheme]]
                      style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self.selectedKeys removeAllObjects];
            for (TPBackupItem *item in self.items) {
                if (item.scheme == scheme) [self.selectedKeys addObject:[self keyForItem:item]];
            }
            { [self saveSession]; [self.tableView reloadData]; }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Chỉ chọn file xanh (an toàn)" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self.selectedKeys removeAllObjects];
        for (TPBackupItem *item in self.items) {
            NSNumber *color = self.perFileCheckColor[[self keyForItem:item]];
            NSInteger c = color ? color.integerValue : item.checkColor;
            if (c == 0) [self.selectedKeys addObject:[self keyForItem:item]];
        }
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    NSArray<NSString *> *sortTitles = @[@"Sắp xếp: lỗi/đỏ trước", @"Sắp xếp: tên A-Z",
                                        @"Sắp xếp: dung lượng lớn trước", @"Sắp xếp: ngày backup mới trước"];
    for (NSInteger mode = 0; mode < (NSInteger)sortTitles.count; mode++) {
        NSString *title = mode == self.sortMode
            ? [sortTitles[(NSUInteger)mode] stringByAppendingString:@" ✓"]
            : sortTitles[(NSUInteger)mode];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            self.sortMode = mode;
            { [self saveSession]; [self.tableView reloadData]; }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

// Hàng vấn đề (thiếu phụ thuộc / xung đột): nút mở Sileo, thêm nguồn, sao chép mã, gỡ gói xung đột.
- (void)showProblemActionsForItem:(TPBackupItem *)item {
    NSArray<NSDictionary<NSString *, NSString *> *> *missing =
        [TPRestoreManager missingDependencyDetailsForItem:item];
    NSArray<NSDictionary<NSString *, NSString *> *> *conflicts =
        [TPRestoreManager conflictingInstalledForItem:item];
    NSMutableString *message = [NSMutableString string];
    for (NSDictionary *dep in missing) {
        [message appendFormat:@"Thiếu phụ thuộc: %@ (%@)%@\n", dep[@"name"], dep[@"packageID"],
         [dep[@"sourceURL"] length] > 0
             ? [NSString stringWithFormat:@" — nguồn %@ (%@)", dep[@"sourceName"], dep[@"sourceURL"]]
             : @" — chưa biết nguồn trên máy này"];
    }
    for (NSDictionary *conflict in conflicts) {
        [message appendFormat:@"Xung đột với gói đang cài: %@ (%@)\n",
         conflict[@"name"], conflict[@"packageID"]];
    }
    if (item.originSourceURL.length > 0) {
        [message appendFormat:@"Nguồn gốc của tweak lúc backup: %@ (%@)",
         item.originSourceName, item.originSourceURL];
    }
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:item.displayName message:[message copy]
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *dep in missing) {
        NSString *depID = dep[@"packageID"];
        [sheet addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"Mở trong Sileo: %@", dep[@"name"]]
                      style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"sileo://package/%@", depID]];
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        }]];
        if ([dep[@"sourceURL"] length] > 0) {
            NSString *sourceURL = dep[@"sourceURL"];
            [sheet addAction:[UIAlertAction
                actionWithTitle:[NSString stringWithFormat:@"Thêm nguồn %@", dep[@"sourceName"]]
                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"sileo://source/%@", sourceURL]];
                [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL ok) {
                    if (!ok) [UIPasteboard generalPasteboard].string = sourceURL;
                }];
            }]];
        }
        [sheet addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"Sao chép mã gói %@", depID]
                      style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = depID;
        }]];
    }
    for (NSDictionary *conflict in conflicts) {
        NSString *conflictID = conflict[@"packageID"];
        [sheet addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"Gỡ gói xung đột: %@", conflict[@"name"]]
                      style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            UIAlertController *confirm = [UIAlertController
                alertControllerWithTitle:@"Gỡ gói xung đột?"
                                 message:[NSString stringWithFormat:
                                          @"Gỡ %@ (%@) khỏi máy bằng dpkg qua helper root? Việc này không hoàn tác tự động được.",
                                          conflict[@"name"], conflictID]
                          preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Gỡ gói" style:UIAlertActionStyleDestructive
                                                      handler:^(UIAlertAction *b) {
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSString *output = nil;
                    BOOL ok = [TPHelperClient removePackageWithID:conflictID output:&output];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        UIAlertController *done = [UIAlertController
                            alertControllerWithTitle:ok ? @"Đã gỡ gói xung đột" : @"Gỡ thất bại"
                                             message:ok ? conflictID
                                                 : (output.length > 0 ? output
                                                    : @"Helper chưa sẵn sàng hoặc dpkg báo lỗi.")
                                      preferredStyle:UIAlertControllerStyleAlert];
                        [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        [self presentViewController:done animated:YES completion:nil];
                        { [self saveSession]; [self.tableView reloadData]; }
                    });
                });
            }]];
            [self presentViewController:confirm animated:YES completion:nil];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Bỏ qua tweak này (bỏ chọn)" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self.selectedKeys removeObject:[self keyForItem:item]];
        { [self saveSession]; [self.tableView reloadData]; }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)recheckAllTapped {
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang kiểm tra lại toàn bộ…"];
    NSArray<TPBackupItem *> *items = [self.items copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSUInteger green = 0, yellow = 0, red = 0;
        for (TPBackupItem *item in items) {
            if (self.doneNotes[[self keyForItem:item]]) continue;
            TPCheckResult *check = [TPCheck checkDebAtPath:item.debPath item:item];
            item.checkPercent = check.percent;
            item.checkColor = check.color;
            if (check.color == TPCheckColorGreen) green++;
            else if (check.color == TPCheckColorRed) red++;
            else yellow++;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            { [self saveSession]; [self.tableView reloadData]; }
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Kiểm tra lại xong"
                                 message:[NSString stringWithFormat:
                                          @"● Xanh %lu · ● Vàng %lu · ● Đỏ %lu\nMàu đã cập nhật ngay trên bảng đã lưu. Thiếu phụ thuộc/xung đột cũng đã rà lại.",
                                          (unsigned long)green, (unsigned long)yellow, (unsigned long)red]
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)restoreTapped {
    NSMutableArray<TPBackupItem *> *targets = [NSMutableArray array];
    for (TPBackupItem *item in self.items) {
        NSString *key = [self keyForItem:item];
        if (![self.selectedKeys containsObject:key]) continue;
        if (self.doneNotes[key] && ![self.forcedKeys containsObject:key]) continue;
        [targets addObject:item];
    }
    if (targets.count == 0) return;
    // Kiểm tra trước theo nhóm: sẵn sàng / thiếu phụ thuộc / xung đột / đỏ.
    NSMutableArray<NSString *> *ready = [NSMutableArray array];
    NSMutableArray<NSString *> *depGroup = [NSMutableArray array];
    NSMutableArray<NSString *> *conflictGroup = [NSMutableArray array];
    NSMutableArray<NSString *> *redGroup = [NSMutableArray array];
    for (TPBackupItem *item in targets) {
        NSArray<NSDictionary<NSString *, NSString *> *> *missing =
            self.modeControl.selectedSegmentIndex == 2
                ? @[] : [TPRestoreManager missingDependencyDetailsForItem:item];
        NSArray<NSDictionary<NSString *, NSString *> *> *conflicts =
            self.modeControl.selectedSegmentIndex == 2
                ? @[] : [TPRestoreManager conflictingInstalledForItem:item];
        NSNumber *colorNum = self.perFileCheckColor[[self keyForItem:item]];
        NSInteger color = colorNum ? colorNum.integerValue : item.checkColor;
        if (missing.count > 0) {
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (NSDictionary *dep in missing) {
                [names addObject:[NSString stringWithFormat:@"%@ (%@)%@", dep[@"name"], dep[@"packageID"],
                    [dep[@"sourceURL"] length] > 0
                        ? [NSString stringWithFormat:@" — nguồn %@", dep[@"sourceName"]]
                        : @" — chưa biết nguồn"]];
            }
            [depGroup addObject:[NSString stringWithFormat:@"%@: thiếu %@",
                                 item.displayName, [names componentsJoinedByString:@", "]]];
        } else if (conflicts.count > 0) {
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (NSDictionary *c in conflicts) {
                [names addObject:[NSString stringWithFormat:@"%@ (%@)", c[@"name"], c[@"packageID"]]];
            }
            [conflictGroup addObject:[NSString stringWithFormat:@"%@: xung đột %@",
                                      item.displayName, [names componentsJoinedByString:@", "]]];
        } else if (color == 2) {
            [redGroup addObject:item.displayName];
        } else {
            [ready addObject:item.displayName];
        }
    }
    NSMutableString *message = [NSMutableString stringWithFormat:
        @"Restore %lu tweak từ %@?\nConvert: %@ · Chế độ: %@",
        (unsigned long)targets.count, self.sourceDescription,
        [TPSchemeUtil nameForScheme:self.targetScheme],
        [self.modeControl titleForSegmentAtIndex:(NSUInteger)self.modeControl.selectedSegmentIndex]];
    if (ready.count > 0) {
        [message appendFormat:@"\n\n✓ Sẵn sàng (%lu): %@", (unsigned long)ready.count,
         [ready componentsJoinedByString:@", "]];
    }
    if (depGroup.count > 0) {
        [message appendFormat:@"\n\n⚠ Thiếu phụ thuộc — sẽ BỎ QUA, các tweak khác vẫn restore (%lu):\n%@",
         (unsigned long)depGroup.count, [depGroup componentsJoinedByString:@"\n"]];
    }
    if (conflictGroup.count > 0) {
        [message appendFormat:@"\n\n⚠ Xung đột — sẽ BỎ QUA, các tweak khác vẫn restore (%lu):\n%@",
         (unsigned long)conflictGroup.count, [conflictGroup componentsJoinedByString:@"\n"]];
    }
    if (redGroup.count > 0) {
        [message appendFormat:@"\n\n🔴 Đỏ — sẽ dừng hỏi từng file (%lu): %@",
         (unsigned long)redGroup.count, [redGroup componentsJoinedByString:@", "]];
    }
    for (TPBackupItem *item in targets) {
        for (NSString *warning in [TPRestoreManager warningsForItem:item]) {
            [message appendFormat:@"\n• %@: %@", item.displayName, warning];
        }
    }
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Xác nhận restore"
                                                                     message:[message copy]
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault
                                              handler:^(UIAlertAction *action) {
        [self runRestoreWithTargets:[targets copy]];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (TPBackupItem *)copyOfItem:(TPBackupItem *)item debPath:(NSString *)debPath
                       scheme:(TPScheme)scheme warnings:(NSArray<NSString *> *)warnings {
    TPBackupItem *copy = [[TPBackupItem alloc] init];
    copy.sessionName = item.sessionName;
    copy.sessionRoot = item.sessionRoot;
    copy.date = item.date;
    copy.packageID = item.packageID;
    copy.displayName = item.displayName;
    copy.version = item.version;
    copy.author = item.author;
    copy.debPath = debPath;
    copy.prefsBackups = item.prefsBackups;
    copy.dataBackups = item.dataBackups;
    copy.fileList = item.fileList;
    copy.dependsRaw = item.dependsRaw;
    copy.conflictsRaw = item.conflictsRaw;
    copy.originSourceName = item.originSourceName;
    copy.originSourceURL = item.originSourceURL;
    copy.scriptNames = item.scriptNames;
    copy.scheme = scheme;
    copy.convertWarnings = warnings ?: @[];
    return copy;
}

// Pipeline từng file: convert (tự động nếu lệch dạng) -> kiểm tra -> dừng hỏi nếu
// đỏ/cảnh báo hoặc dạng chưa rõ -> snapshot prefs hiện tại + cài + script ->
// restore prefs -> báo cáo từng file. File gốc/zip gốc không bị sửa.
- (void)runRestoreWithTargets:(NSArray<TPBackupItem *> *)targets {
    [UIApplication sharedApplication].idleTimerDisabled = YES; // giữ màn hình sáng khi restore dài
    [[UNUserNotificationCenter currentNotificationCenter]
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError *error) {}];
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
    [self processTargets:targets index:0 done:[NSMutableArray array]
                 skipped:[NSMutableArray array] approved:[NSMutableSet set]
                     hud:hud mode:self.modeControl.selectedSegmentIndex
           saveConverted:self.saveConvertedSwitch.on failure:nil];
}

- (void)processTargets:(NSArray<TPBackupItem *> *)targets index:(NSUInteger)index
                  done:(NSMutableArray<NSString *> *)done
               skipped:(NSMutableArray<NSString *> *)skipped
              approved:(NSMutableSet<NSString *> *)approved
                   hud:(TPProgressHUD *)hud mode:(NSInteger)mode
         saveConverted:(BOOL)saveConverted failure:(NSString *)failure {
    if (failure || index >= targets.count) {
        [self finishRestoreWithTargets:targets done:done skipped:skipped
                               failure:failure hud:hud];
        return;
    }
    TPBackupItem *item = targets[index];
    NSString *key = [self keyForItem:item];
    [hud updateWithStep:[NSString stringWithFormat:@"%@ (%lu/%lu)", item.displayName,
                         (unsigned long)(index + 1), (unsigned long)targets.count]
               fraction:(float)index / (float)MAX(targets.count, 1)];

    // Thiếu phụ thuộc / xung đột: bỏ qua riêng tweak này kèm ghi chú, các tweak
    // khác vẫn tiếp tục. Chỉ lỗi cài đặt nghiêm trọng mới dừng cả đợt.
    if (mode != 2) {
        NSArray<NSDictionary<NSString *, NSString *> *> *missing =
            [TPRestoreManager missingDependencyDetailsForItem:item];
        NSArray<NSDictionary<NSString *, NSString *> *> *conflicts =
            [TPRestoreManager conflictingInstalledForItem:item];
        if (missing.count > 0 || conflicts.count > 0) {
            NSMutableArray<NSString *> *notes = [NSMutableArray array];
            for (NSDictionary *dep in missing) {
                [notes addObject:[NSString stringWithFormat:@"thiếu phụ thuộc %@ (%@)%@",
                    dep[@"name"], dep[@"packageID"],
                    [dep[@"sourceURL"] length] > 0
                        ? [NSString stringWithFormat:@" — nguồn %@ %@", dep[@"sourceName"], dep[@"sourceURL"]]
                        : @" — chưa biết nguồn"]];
            }
            for (NSDictionary *c in conflicts) {
                [notes addObject:[NSString stringWithFormat:@"xung đột với %@ (%@)",
                                  c[@"name"], c[@"packageID"]]];
            }
            NSString *skipNote = [NSString stringWithFormat:@"%@ — %@",
                                  item.displayName, [notes componentsJoinedByString:@"; "]];
            [skipped addObject:skipNote];
            self.skippedNotes[key] = skipNote;
            [self saveSession];
            [self processTargets:targets index:index + 1 done:done skipped:skipped
                        approved:approved hud:hud mode:mode
                   saveConverted:saveConverted failure:nil];
            return;
        }
    }

    // Dạng chưa rõ + chưa có lựa chọn riêng: hỏi, mặc định bỏ qua, không đoán.
    if (item.scheme == TPSchemeUnknown && !self.perFileTarget[key]) {
        [hud dismiss];
        UIAlertController *ask = [UIAlertController
            alertControllerWithTitle:[NSString stringWithFormat:@"Chưa rõ dạng: %@", item.displayName]
                             message:@"App không nhận diện được dạng root của file này nên không tự đoán. Chọn cách xử lý cho riêng file này:"
                      preferredStyle:UIAlertControllerStyleAlert];
        [ask addAction:[UIAlertAction actionWithTitle:@"Bỏ qua file này (mặc định)"
                                                style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            [skipped addObject:[NSString stringWithFormat:@"%@ (chưa rõ dạng)", item.displayName]];
            TPProgressHUD *h = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
            [self processTargets:targets index:index + 1 done:done skipped:skipped
                        approved:approved hud:h mode:mode saveConverted:saveConverted failure:nil];
        }]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Giữ nguyên, cài như vậy"
                                                style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.perFileTarget[key] = @(TPSchemeUnknown);
            TPProgressHUD *h = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
            [self processTargets:targets index:index done:done skipped:skipped
                        approved:approved hud:h mode:mode saveConverted:saveConverted failure:nil];
        }]];
        for (NSNumber *n in @[@(TPSchemeRootless), @(TPSchemeRoothide), @(TPSchemeRootful)]) {
            TPScheme scheme = (TPScheme)n.integerValue;
            [ask addAction:[UIAlertAction
                actionWithTitle:[NSString stringWithFormat:@"Convert sang %@", [TPSchemeUtil nameForScheme:scheme]]
                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                self.perFileTarget[key] = @(scheme);
                TPProgressHUD *h = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
                [self processTargets:targets index:index done:done skipped:skipped
                            approved:approved hud:h mode:mode saveConverted:saveConverted failure:nil];
            }]];
        }
        [ask addAction:[UIAlertAction actionWithTitle:@"Dừng tất cả"
                                                style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self finishRestoreWithTargets:targets done:done skipped:skipped
                                   failure:@"Người dùng dừng tại file chưa rõ dạng." hud:nil];
        }]];
        [self presentViewController:ask animated:YES completion:nil];
        return;
    }

    TPScheme itemTarget = [self targetSchemeForItem:item];
    NSString *previewPath = self.convertedPaths[key];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        TPBackupItem *workItem = item;
        NSString *convertFailure = nil;
        BOOL converted = NO;
        if (itemTarget != TPSchemeUnknown && item.scheme != itemTarget) {
            NSString *convertedPath = previewPath;
            NSArray<NSString *> *warnings = self.perFileWarnings[key];
            if (convertedPath.length == 0) {
                convertedPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"%@_%@-%@.deb", item.packageID, item.version,
                     [TPSchemeUtil nameForScheme:itemTarget].lowercaseString]];
                NSString *convertError = nil;
                if (![TPConvert convertDebAtPath:item.debPath toScheme:itemTarget
                                          toPath:convertedPath warnings:&warnings error:&convertError]) {
                    convertFailure = [NSString stringWithFormat:@"%@: convert thất bại — %@",
                                      item.displayName, convertError ?: @"lỗi không rõ"];
                }
            }
            if (!convertFailure) {
                workItem = [self copyOfItem:item debPath:convertedPath
                                     scheme:itemTarget warnings:warnings];
                converted = YES;
                if (saveConverted) {
                    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
                    fmt.dateFormat = @"yyyyMMdd-HHmmss";
                    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
                    NSString *dir = [[TPBackupManager backupRoot] stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"Converted-%@", [fmt stringFromDate:[NSDate date]]]];
                    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                              withIntermediateDirectories:YES attributes:nil error:nil];
                    NSString *dest = [dir stringByAppendingPathComponent:convertedPath.lastPathComponent];
                    [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
                    [[NSFileManager defaultManager] copyItemAtPath:convertedPath toPath:dest error:nil];
                }
            }
        }
        // Kiểm tra lại sau convert (hoặc file giữ nguyên) trước khi cài.
        TPCheckResult *check = convertFailure ? nil
            : [TPCheck checkDebAtPath:workItem.debPath item:item];
        NSMutableArray<NSString *> *allWarnings = [NSMutableArray array];
        [allWarnings addObjectsFromArray:workItem.convertWarnings ?: @[]];
        if (check) [allWarnings addObjectsFromArray:check.warnings ?: @[]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (convertFailure) {
                [self processTargets:targets index:index done:done skipped:skipped
                            approved:approved hud:hud mode:mode
                       saveConverted:saveConverted failure:convertFailure];
                return;
            }
            NSString *firmwareWarning = [TPRestoreManager firmwareWarningForItem:item];
            BOOL dangerous = [TPRestoreManager isDangerousSystemPackageID:item.packageID];
            if (firmwareWarning) [allWarnings addObject:firmwareWarning];
            if (dangerous) {
                [allWarnings insertObject:@"⛔ ĐÂY LÀ GÓI HỆ THỐNG NGUY HIỂM (dpkg/ElleKit/Substrate/PreferenceLoader...). Cài sai có thể làm mất jailbreak. Chỉ tiếp tục nếu bạn chắc chắn."
                                  atIndex:0];
            }
            BOOL needsAsk = dangerous || firmwareWarning ||
                (check && (check.color == TPCheckColorRed || allWarnings.count > 0));
            if (needsAsk && ![approved containsObject:key]) {
                [hud dismiss];
                NSMutableString *msg = [NSMutableString stringWithFormat:
                    @"Kiểm tra: %@ (%ld%%)%@", [check colorName], (long)check.percent,
                    converted ? @" sau convert" : @""];
                for (NSString *w in allWarnings) [msg appendFormat:@"\n⚠ %@", w];
                UIAlertController *ask = [UIAlertController
                    alertControllerWithTitle:[TPRestoreManager isDangerousSystemPackageID:item.packageID]
                        ? [NSString stringWithFormat:@"⛔ Xác nhận gói hệ thống: %@", item.displayName]
                        : [NSString stringWithFormat:@"Cảnh báo: %@", item.displayName]
                                     message:[msg copy] preferredStyle:UIAlertControllerStyleAlert];
                [ask addAction:[UIAlertAction actionWithTitle:@"Tiếp tục cài file này"
                                                        style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    [approved addObject:key];
                    TPProgressHUD *h = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
                    [self processTargets:targets index:index done:done skipped:skipped
                                approved:approved hud:h mode:mode saveConverted:saveConverted failure:nil];
                }]];
                [ask addAction:[UIAlertAction actionWithTitle:@"Bỏ qua file này"
                                                        style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
                    [skipped addObject:[NSString stringWithFormat:@"%@ (cảnh báo)", item.displayName]];
                    TPProgressHUD *h = [TPProgressHUD showInView:self.view title:@"Đang restore…"];
                    [self processTargets:targets index:index + 1 done:done skipped:skipped
                                approved:approved hud:h mode:mode saveConverted:saveConverted failure:nil];
                }]];
                [ask addAction:[UIAlertAction actionWithTitle:@"Dừng tất cả"
                                                        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                    [self finishRestoreWithTargets:targets done:done skipped:skipped
                                           failure:@"Người dùng dừng tại file có cảnh báo." hud:nil];
                }]];
                [self presentViewController:ask animated:YES completion:nil];
                return;
            }
            // Cài: snapshot prefs hiện tại -> preinst -> chép file -> prefs -> postinst/uicache
            // (thứ tự này nằm trong TPRestoreManager).
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *errorMessage = nil;
                BOOL ok = NO;
                if (mode == 2) ok = [TPRestoreManager restorePrefsOnly:workItem error:&errorMessage];
                else if (mode == 1) ok = [TPRestoreManager restoreTweakOnly:workItem progress:nil error:&errorMessage];
                else ok = [TPRestoreManager restoreInApp:workItem progress:nil error:&errorMessage];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!ok) {
                        [self processTargets:targets index:index done:done skipped:skipped
                                    approved:approved hud:hud mode:mode saveConverted:saveConverted
                                     failure:[NSString stringWithFormat:@"%@: %@",
                                              item.displayName, errorMessage ?: @"lỗi không rõ"]];
                        return;
                    }
                    NSString *doneEntry = [NSString stringWithFormat:@"%@ %@%@%@",
                                     item.displayName, item.version,
                                     converted ? [NSString stringWithFormat:@" (đã convert %@)",
                                                  [TPSchemeUtil nameForScheme:itemTarget]] : @"",
                                     [approved containsObject:key]
                                         ? @" — ⚠ có cảnh báo, đã xác nhận" : @""];
                    [done addObject:doneEntry];
                    self.doneNotes[key] = doneEntry;
                    [self.skippedNotes removeObjectForKey:key];
                    [self.selectedKeys removeObject:key];
                    [self.forcedKeys removeObject:key];
                    [self saveSession];
                    [self processTargets:targets index:index + 1 done:done skipped:skipped
                                approved:approved hud:hud mode:mode
                           saveConverted:saveConverted failure:nil];
                });
            });
        });
    });
}

- (void)finishRestoreWithTargets:(NSArray<TPBackupItem *> *)targets
                            done:(NSArray<NSString *> *)done
                         skipped:(NSArray<NSString *> *)skipped
                         failure:(NSString *)failure hud:(TPProgressHUD *)hud {
    [hud dismiss];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    {
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = @"TweakPacker restore xong";
        content.body = [NSString stringWithFormat:@"Đã xong %lu, bỏ qua %lu%@",
                        (unsigned long)done.count, (unsigned long)skipped.count,
                        failure ? @", có lỗi — mở app xem báo cáo" : @""];
        content.sound = [UNNotificationSound defaultSound];
        UNNotificationRequest *request = [UNNotificationRequest
            requestWithIdentifier:@"tweakpacker-restore-done" content:content trigger:nil];
        [[UNUserNotificationCenter currentNotificationCenter]
            addNotificationRequest:request withCompletionHandler:nil];
    }
    NSMutableString *message = [NSMutableString string];
    // Báo cáo dài: hiện 5 dòng đầu mỗi nhóm + nút xem tất cả.
    NSMutableString *fullMessage = [NSMutableString string];
    if (done.count > 0) {
        NSArray<NSString *> *shown = done.count > 5 ? [done subarrayWithRange:NSMakeRange(0, 5)] : done;
        [message appendFormat:@"Đã restore xong %lu tweak:\n%@", (unsigned long)done.count,
         [shown componentsJoinedByString:@"\n"]];
        if (done.count > 5) {
            [message appendFormat:@"\n… còn %lu tweak nữa ở dưới — bấm Xem tất cả",
             (unsigned long)(done.count - 5)];
        }
        [fullMessage appendFormat:@"Đã restore xong %lu tweak:\n%@",
         (unsigned long)done.count, [done componentsJoinedByString:@"\n"]];
    }
    if (skipped.count > 0) {
        NSArray<NSString *> *shown = skipped.count > 5 ? [skipped subarrayWithRange:NSMakeRange(0, 5)] : skipped;
        [message appendFormat:@"%@Bỏ qua %lu file:\n%@", message.length > 0 ? @"\n\n" : @"",
         (unsigned long)skipped.count, [shown componentsJoinedByString:@"\n"]];
        if (skipped.count > 5) {
            [message appendFormat:@"\n… còn %lu file nữa ở dưới — bấm Xem tất cả",
             (unsigned long)(skipped.count - 5)];
        }
        [fullMessage appendFormat:@"%@Bỏ qua %lu file:\n%@", fullMessage.length > 0 ? @"\n\n" : @"",
         (unsigned long)skipped.count, [skipped componentsJoinedByString:@"\n"]];
    }
    if (failure) {
        [message appendFormat:@"%@Dừng tại: %@\nCác tweak còn lại chưa restore.",
         message.length > 0 ? @"\n\n" : @"", failure];
    }
    if (message.length == 0) [message appendString:@"Không restore được tweak nào."];
    [TPBackupManager recordHistoryAction:@"Import restore" packageID:@""
                                      ok:failure == nil
                                  detail:[NSString stringWithFormat:@"%lu xong, %lu bỏ qua%@",
                                          (unsigned long)done.count, (unsigned long)skipped.count,
                                          failure ? [NSString stringWithFormat:@", dừng: %@", failure] : @""]];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Kết quả restore"
                                                                   message:[message copy]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    if (done.count > 0) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Respring ngay" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            [TPRestoreManager attemptRespring];
        }]];
    }
    if (done.count > 5 || skipped.count > 5) {
        NSString *full = [fullMessage copy];
        [alert addAction:[UIAlertAction actionWithTitle:@"Xem tất cả" style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            UIAlertController *all = [UIAlertController alertControllerWithTitle:@"Báo cáo đầy đủ"
                                                                         message:full
                                                                  preferredStyle:UIAlertControllerStyleAlert];
            [all addAction:[UIAlertAction actionWithTitle:@"Sao chép báo cáo" style:UIAlertActionStyleDefault
                                                  handler:^(UIAlertAction *b) {
                [UIPasteboard generalPasteboard].string = full;
            }]];
            [all addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:all animated:YES completion:nil];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Gửi log" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        NSString *logPath = TPLogFilePath();
        if ([[NSFileManager defaultManager] fileExistsAtPath:logPath]) {
            [files addObject:[NSURL fileURLWithPath:logPath]];
        }
        NSString *helperLog = @"/var/mobile/Documents/TweakPacker-helper.log";
        if ([[NSFileManager defaultManager] fileExistsAtPath:helperLog]) {
            [files addObject:[NSURL fileURLWithPath:helperLog]];
        }
        if (files.count == 0) return;
        UIActivityViewController *share = [[UIActivityViewController alloc]
            initWithActivityItems:files applicationActivities:nil];
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                    self.view.bounds.size.height / 2.0, 1, 1);
        [self presentViewController:share animated:YES completion:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Bảng

// Sections: 0 lọc dạng nguồn · 1 thẻ convert 2x2 + chế độ · 2 danh sách file
//           3 tóm tắt/cảnh báo · 4 nút convert hàng loạt + restore
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.items.count > 0 ? 5 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.items.count == 0) return 1;
    switch (section) {
        case 0: return 1;
        case 1: return 4; // thẻ 2x2 (2 hàng) + chế độ restore + lưu bản convert
        case 2: {
            NSUInteger visible = [self visibleItems].count;
            if (visible <= 5) return (NSInteger)MAX(visible, 1);
            return self.listExpanded ? (NSInteger)visible + 1 : 6; // 5 hàng + hàng xổ xuống
        }
        case 3: {
            NSMutableArray<TPBackupItem *> *problems = [NSMutableArray array];
            for (TPBackupItem *item in self.items) {
                if (![self.selectedKeys containsObject:[self keyForItem:item]]) continue;
                if ([TPRestoreManager missingDependenciesForItem:item].count > 0 ||
                    [TPRestoreManager conflictingInstalledForItem:item].count > 0) {
                    [problems addObject:item];
                }
            }
            self.problemItems = [problems copy];
            return 2 + (NSInteger)problems.count; // tóm tắt + cảnh báo + hàng vấn đề
        }
        default: return self.editMode ? 4 : 6; // thường: convert/chọn/restore/chỉnh sửa/kết thúc; chỉnh sửa: chọn hết/xoá/xoá đã cài đủ/thoát
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.items.count == 0) return @"Import";
    switch (section) {
        case 0: return @"Lọc theo dạng nguồn";
        case 1: return [NSString stringWithFormat:@"Convert về dạng máy (máy hiện tại: %@)",
                        [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]]];
        case 2: return [NSString stringWithFormat:@"Danh sách từ %@ (%lu tweak, đã chọn %lu, còn lại %lu) — chạm file lệch dạng để chọn convert riêng",
                        self.sourceDescription, (unsigned long)[self visibleItems].count,
                        (unsigned long)self.selectedKeys.count,
                        (unsigned long)(self.items.count - self.doneNotes.count)];
        case 3: return @"Tóm tắt";
        default: return nil;
    }
}

- (UIButton *)schemeCardButton:(TPScheme)scheme title:(NSString *)title {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    BOOL active = self.targetScheme == scheme;
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    button.layer.cornerRadius = 12;
    button.layer.borderWidth = 1.5;
    if (active) {
        button.backgroundColor = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.layer.borderColor = button.backgroundColor.CGColor;
    } else {
        button.backgroundColor = [UIColor secondarySystemBackgroundColor];
        [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        button.layer.borderColor = [UIColor separatorColor].CGColor;
    }
    button.tag = 1000 + scheme;
    [button addTarget:self action:@selector(targetSchemeCardTapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)targetSchemeCardTapped:(UIButton *)sender {
    self.targetScheme = (TPScheme)(sender.tag - 1000);
    // Đổi dạng đích chung: xoá bản convert xem trước cũ, giữ lựa chọn riêng từng file.
    [self.convertedPaths removeAllObjects];
    [self.perFileCheckPercent removeAllObjects];
    [self.perFileCheckColor removeAllObjects];
    { [self saveSession]; [self.tableView reloadData]; }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"ImportCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    for (UIView *subview in [cell.contentView.subviews copy]) {
        if (subview.tag >= 888) [subview removeFromSuperview];
    }
    if (self.items.count == 0) {
        cell.textLabel.text = @"Chọn file .deb, thư mục backup hoặc file .zip/.tar.gz";
        cell.detailTextLabel.text = @"Nút thư mục ở góc phải, hoặc nhập đường dẫn bằng nút bàn phím. App hiện danh sách xem trước, không cài ngay.";
        return cell;
    }
    if (indexPath.section == 0) {
        self.filterControl.tag = 888;
        self.filterControl.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:self.filterControl];
        [NSLayoutConstraint activateConstraints:@[
            [self.filterControl.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [self.filterControl.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [self.filterControl.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [self.filterControl.heightAnchor constraintEqualToConstant:34],
        ]];
        cell.textLabel.text = nil;
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.section == 1) {
        cell.textLabel.text = nil;
        cell.detailTextLabel.text = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 3) {
            cell.textLabel.text = @"Lưu bản convert vào kho backup";
            cell.detailTextLabel.text = @"Mặc định tắt: bản convert chỉ là file tạm, file gốc không bị sửa.";
            self.saveConvertedSwitch.tag = 888;
            cell.accessoryView = self.saveConvertedSwitch;
            return cell;
        }
        if (indexPath.row == 2) {
            self.modeControl.tag = 888;
            self.modeControl.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:self.modeControl];
            [NSLayoutConstraint activateConstraints:@[
                [self.modeControl.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
                [self.modeControl.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
                [self.modeControl.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
                [self.modeControl.heightAnchor constraintEqualToConstant:34],
            ]];
            return cell;
        }
        // Thẻ convert lớn 2x2: hàng 0 = Giữ nguyên + Rootless, hàng 1 = Roothide + Rootful.
        NSArray<NSNumber *> *rowSchemes = indexPath.row == 0
            ? @[@(TPSchemeUnknown), @(TPSchemeRootless)]
            : @[@(TPSchemeRoothide), @(TPSchemeRootful)];
        UIStackView *stack = [[UIStackView alloc] init];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.spacing = 10;
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.tag = 889;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        for (NSNumber *schemeNumber in rowSchemes) {
            TPScheme scheme = (TPScheme)schemeNumber.integerValue;
            NSString *title = scheme == TPSchemeUnknown ? @"Giữ nguyên" : [TPSchemeUtil nameForScheme:scheme];
            if (scheme == [TPSchemeUtil deviceScheme]) {
                title = [title stringByAppendingString:@" (máy này)"];
            }
            [stack addArrangedSubview:[self schemeCardButton:scheme title:title]];
        }
        [cell.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:6],
            [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-6],
            [stack.heightAnchor constraintEqualToConstant:52],
        ]];
        return cell;
    }
    if (indexPath.section == 2) {
        NSArray<TPBackupItem *> *visible = [self visibleItems];
        if (visible.count == 0) {
            cell.textLabel.text = @"Không có file nào thuộc dạng đang lọc";
            cell.detailTextLabel.text = nil;
            return cell;
        }
        if (visible.count > 5 &&
            indexPath.row == (self.listExpanded ? (NSInteger)visible.count : 5)) {
            cell.textLabel.text = self.listExpanded
                ? @"Thu gọn danh sách ▲"
                : [NSString stringWithFormat:@"Còn %lu tweak nữa ở dưới — bấm để xổ xuống xem ▼",
                   (unsigned long)(visible.count - 5)];
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.detailTextLabel.text = nil;
            return cell;
        }
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)visible.count) return cell;
        TPBackupItem *item = visible[(NSUInteger)indexPath.row];
        NSString *key = [self keyForItem:item];
        BOOL selected = [self.selectedKeys containsObject:key];
        BOOL needsConvert = [self itemNeedsConvert:item];
        TPScheme itemTarget = [self targetSchemeForItem:item];
        NSNumber *previewPercent = self.perFileCheckPercent[key];
        NSNumber *previewColor = self.perFileCheckColor[key];
        NSInteger color = previewColor ? previewColor.integerValue : item.checkColor;
        NSString *colorMark = color == 0 ? @"● Xanh" : (color == 2 ? @"● Đỏ" : @"● Vàng");
        cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", item.displayName, item.version];
        NSMutableString *detail = [NSMutableString string];
        if ([self isOlderDuplicate:item]) {
            [detail appendFormat:@"Bản cũ hơn (đã có bản %@ mới hơn trong cùng đợt — mặc định không tick)\n",
             [self newestVersionByPackage][item.packageID]];
        }
        if ([TPRestoreManager isDangerousSystemPackageID:item.packageID]) {
            [detail appendString:@"⛔ GÓI HỆ THỐNG NGUY HIỂM — sẽ hỏi xác nhận riêng trước khi cài/convert\n"];
        }
        NSString *firmwareWarning = [TPRestoreManager firmwareWarningForItem:item];
        if (firmwareWarning) {
            [detail appendFormat:@"🟡 %@\n", firmwareWarning];
        }
        if (self.doneNotes[key]) {
            [detail appendString:@"✓ Đã cài đủ — đã khoá, không cài lại (chạm để ép cài lại)\n"];
        } else if (self.skippedNotes[key]) {
            [detail appendFormat:@"⏭ Đã bỏ qua lần trước: %@\n", self.skippedNotes[key]];
        }
        if (item.scheme == TPSchemeUnknown && !self.perFileTarget[key]) {
            [detail appendString:@"Chưa rõ dạng — sẽ hỏi khi restore (mặc định bỏ qua)"];
        } else if (!needsConvert) {
            [detail appendString:@"Đúng dạng — giữ nguyên"];
        } else {
            [detail appendFormat:@"Chưa đúng dạng — sẽ convert sang %@ (chạm để đổi riêng)",
             [TPSchemeUtil nameForScheme:itemTarget]];
        }
        [detail appendFormat:@"\n%@ · %@ · %@", colorMark,
         item.hasPrefs ? @"có prefs" : @"thiếu prefs",
         item.scriptNames.count > 0 ? @"có script" : @"không script"];
        if (previewPercent) {
            [detail appendFormat:@" · sau convert %ld%%", (long)previewPercent.integerValue];
        } else if (item.checkPercent >= 0) {
            [detail appendFormat:@" · kiểm tra %ld%%", (long)item.checkPercent];
        }
        NSArray<NSString *> *warnings = self.perFileWarnings[key];
        if (warnings.count > 0) {
            [detail appendFormat:@"\n⚠ %@", [warnings componentsJoinedByString:@"\n⚠ "]];
        }
        cell.detailTextLabel.text = [detail copy];
        cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme
                                                 trailingSymbol:self.editMode
                                                     ? ([self.editSelectedKeys containsObject:key] ? @"☑ Xoá" : @"☐")
                                                     : (self.doneNotes[key] ? @"✓ Đã cài đủ"
                                                        : (selected ? @"✓" : @"○"))];
        return cell;
    }
    if (indexPath.section == 3 && indexPath.row < 2) {
        NSUInteger matchCount = 0, convertCount = 0, warningCount = 0;
        NSUInteger nRootless = 0, nRoothide = 0, nRootful = 0, nUnknown = 0;
        for (TPBackupItem *item in self.items) {
            if ([self itemNeedsConvert:item]) convertCount++;
            else if (item.scheme != TPSchemeUnknown) matchCount++;
            switch (item.scheme) {
                case TPSchemeRootless: nRootless++; break;
                case TPSchemeRoothide: nRoothide++; break;
                case TPSchemeRootful: nRootful++; break;
                default: nUnknown++; break;
            }
            warningCount += self.perFileWarnings[[self keyForItem:item]].count;
        }
        if (indexPath.row == 0) {
            cell.textLabel.text = [NSString stringWithFormat:
                @"Tổng %lu file: %lu Rootless · %lu Roothide · %lu Rootful%@",
                (unsigned long)self.items.count, (unsigned long)nRootless,
                (unsigned long)nRoothide, (unsigned long)nRootful,
                nUnknown > 0 ? [NSString stringWithFormat:@" · %lu chưa rõ dạng", (unsigned long)nUnknown] : @""];
            cell.detailTextLabel.text = [NSString stringWithFormat:
                @"%lu file đúng dạng — giữ nguyên · %lu file tự convert sang %@ khi restore. File gốc không bị sửa; bản convert là file tạm riêng.",
                (unsigned long)matchCount, (unsigned long)convertCount,
                [TPSchemeUtil nameForScheme:self.targetScheme]];
        } else {
            cell.textLabel.text = warningCount > 0
                ? [NSString stringWithFormat:@"⚠ %lu cảnh báo convert — xem từng file ở danh sách trên",
                   (unsigned long)warningCount]
                : @"Không có cảnh báo convert";
            cell.textLabel.textColor = warningCount > 0 ? [UIColor systemOrangeColor] : [UIColor labelColor];
            cell.detailTextLabel.text = warningCount > 0
                ? @"Thiếu lát arm64e hoặc đường dẫn cứng trong binary thì convert không sửa được phần ruột."
                : nil;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.section == 3 && indexPath.row >= 2) {
        TPBackupItem *item = self.problemItems[(NSUInteger)(indexPath.row - 2)];
        NSArray<NSDictionary<NSString *, NSString *> *> *missing =
            [TPRestoreManager missingDependencyDetailsForItem:item];
        NSArray<NSDictionary<NSString *, NSString *> *> *conflicts =
            [TPRestoreManager conflictingInstalledForItem:item];
        NSMutableArray<NSString *> *notes = [NSMutableArray array];
        for (NSDictionary *dep in missing) {
            [notes addObject:[NSString stringWithFormat:@"thiếu %@ (%@)%@", dep[@"name"], dep[@"packageID"],
                [dep[@"sourceURL"] length] > 0
                    ? [NSString stringWithFormat:@" — nguồn %@", dep[@"sourceName"]]
                    : @" — chưa biết nguồn"]];
        }
        for (NSDictionary *c in conflicts) {
            [notes addObject:[NSString stringWithFormat:@"xung đột %@ (%@)", c[@"name"], c[@"packageID"]]];
        }
        cell.textLabel.text = [NSString stringWithFormat:@"⚠ %@", item.displayName];
        cell.textLabel.textColor = [UIColor systemOrangeColor];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\nChạm để mở trong Sileo / thêm nguồn / gỡ gói xung đột",
                                     [notes componentsJoinedByString:@"\n"]];
        cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme trailingSymbol:@"›"];
        return cell;
    }
    if (indexPath.row == 0 && !self.editMode) {
        NSUInteger mismatched = 0;
        for (TPBackupItem *item in self.items) {
            if ([self itemNeedsConvert:item]) mismatched++;
        }
        cell.textLabel.text = [NSString stringWithFormat:@"Convert tất cả file chưa đúng dạng (%lu)",
                               (unsigned long)mismatched];
        cell.textLabel.textColor = mismatched > 0 ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    } else if (self.editMode) {
        if (indexPath.row == 0) {
            cell.textLabel.text = [NSString stringWithFormat:@"Chọn tất cả để xoá (đang tick %lu/%lu)",
                                   (unsigned long)self.editSelectedKeys.count,
                                   (unsigned long)self.items.count];
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else if (indexPath.row == 1) {
            cell.textLabel.text = [NSString stringWithFormat:@"Xoá khỏi danh sách (%lu mục đã tick)",
                                   (unsigned long)self.editSelectedKeys.count];
            cell.textLabel.textColor = self.editSelectedKeys.count > 0
                ? [UIColor systemRedColor] : [UIColor secondaryLabelColor];
        } else if (indexPath.row == 2) {
            cell.textLabel.text = [NSString stringWithFormat:@"Xoá các mục đã cài đủ (%lu)",
                                   (unsigned long)self.doneNotes.count];
            cell.textLabel.textColor = self.doneNotes.count > 0
                ? [UIColor systemRedColor] : [UIColor secondaryLabelColor];
        } else {
            cell.textLabel.text = @"Thoát chỉnh sửa";
            cell.textLabel.textColor = [UIColor systemBlueColor];
        }
        cell.detailTextLabel.text = indexPath.row == 1 || indexPath.row == 2
            ? @"Chỉ xoá khỏi danh sách của TweakPacker — không gỡ tweak khỏi máy, không xoá file backup gốc."
            : nil;
    } else if (indexPath.row == 1) {
        cell.textLabel.text = [NSString stringWithFormat:
            @"Chọn tất cả / Bỏ chọn tất cả / theo dạng / chỉ file xanh (đã chọn %lu/%lu)",
            (unsigned long)self.selectedKeys.count, (unsigned long)self.items.count];
        cell.textLabel.textColor = [UIColor systemBlueColor];
    } else if (indexPath.row == 2) {
        cell.textLabel.text = [NSString stringWithFormat:@"Restore %lu tweak đã chọn",
                               (unsigned long)self.selectedKeys.count];
        cell.textLabel.textColor = [UIColor systemBlueColor];
    } else if (indexPath.row == 3) {
        cell.textLabel.text = @"Kiểm tra lại toàn bộ (sau khi thêm nguồn/cài phụ thuộc)";
        cell.textLabel.textColor = [UIColor systemBlueColor];
    } else if (indexPath.row == 4) {
        cell.textLabel.text = @"Chỉnh sửa danh sách (tick mục để xoá)";
        cell.textLabel.textColor = [UIColor systemBlueColor];
    } else {
        cell.textLabel.text = @"Kết thúc đợt này (xoá bảng đã lưu)";
        cell.textLabel.textColor = [UIColor systemRedColor];
    }
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    if (!self.editMode) cell.detailTextLabel.text = nil;
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.items.count > 0 && indexPath.section == 1 && indexPath.row < 2) return 64;
    return UITableViewAutomaticDimension;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.items.count == 0 || indexPath.section != 2) return nil;
    NSArray<TPBackupItem *> *visible = [self visibleItems];
    if (indexPath.row >= (NSInteger)visible.count) return nil;
    if (visible.count > 5 && !self.listExpanded && indexPath.row >= 5) return nil;
    TPBackupItem *item = visible[(NSUInteger)indexPath.row];
    UIContextualAction *convert = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleNormal
                            title:@"Convert riêng"
                          handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        [self showPerFileConvertSelector:item];
        completion(YES);
    }];
    convert.backgroundColor = [UIColor systemGreenColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[convert]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.items.count == 0) {
        [self pickTapped];
        return;
    }
    if (indexPath.section == 2) {
        NSArray<TPBackupItem *> *visible = [self visibleItems];
        if (visible.count > 5 &&
            indexPath.row == (self.listExpanded ? (NSInteger)visible.count : 5)) {
            self.listExpanded = !self.listExpanded;
            { [self saveSession]; [self.tableView reloadData]; }
            return;
        }
        if (indexPath.row >= (NSInteger)visible.count) return;
        TPBackupItem *item = visible[(NSUInteger)indexPath.row];
        NSString *tapKey = [self keyForItem:item];
        if (self.editMode) {
            if ([self.editSelectedKeys containsObject:tapKey]) {
                [self.editSelectedKeys removeObject:tapKey];
            } else {
                [self.editSelectedKeys addObject:tapKey];
            }
            { [self saveSession]; [self.tableView reloadData]; }
            return;
        }
        if (self.doneNotes[tapKey]) {
            UIAlertController *sheet = [UIAlertController
                alertControllerWithTitle:[NSString stringWithFormat:@"%@ — Đã cài đủ", item.displayName]
                                 message:self.doneNotes[tapKey]
                          preferredStyle:UIAlertControllerStyleActionSheet];
            [sheet addAction:[UIAlertAction actionWithTitle:@"Ép cài lại tweak này"
                                                      style:UIAlertActionStyleDestructive
                                                    handler:^(UIAlertAction *a) {
                [self.forcedKeys addObject:tapKey];
                [self.selectedKeys addObject:tapKey];
                { [self saveSession]; [self.tableView reloadData]; }
            }]];
            [sheet addAction:[UIAlertAction actionWithTitle:@"Giữ nguyên, không cài lại"
                                                      style:UIAlertActionStyleCancel handler:nil]];
            sheet.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
            [self presentViewController:sheet animated:YES completion:nil];
            return;
        }
        if ([self itemNeedsConvert:item]) {
            [self showPerFileConvertSelector:item];
        } else {
            NSString *key = [self keyForItem:item];
            if ([self.selectedKeys containsObject:key]) {
                [self.selectedKeys removeObject:key];
            } else {
                [self.selectedKeys addObject:key];
            }
            [tableView reloadData];
        }
        return;
    }
    if (indexPath.section == 3 && indexPath.row >= 2) {
        if (indexPath.row - 2 < (NSInteger)self.problemItems.count) {
            [self showProblemActionsForItem:self.problemItems[(NSUInteger)(indexPath.row - 2)]];
        }
        return;
    }
    if (indexPath.section == 4 && self.editMode) {
        if (indexPath.row == 0) {
            BOOL all = self.editSelectedKeys.count == self.items.count;
            [self.editSelectedKeys removeAllObjects];
            if (!all) {
                for (TPBackupItem *item in self.items) {
                    [self.editSelectedKeys addObject:[self keyForItem:item]];
                }
            }
            { [self saveSession]; [self.tableView reloadData]; }
        } else if (indexPath.row == 1) {
            [self confirmDeleteKeys:[self.editSelectedKeys copy]
                              title:@"Xoá khỏi danh sách?"];
        } else if (indexPath.row == 2) {
            [self confirmDeleteKeys:[NSSet setWithArray:self.doneNotes.allKeys]
                              title:@"Xoá các mục đã cài đủ?"];
        } else {
            self.editMode = NO;
            [self.editSelectedKeys removeAllObjects];
            { [self saveSession]; [self.tableView reloadData]; }
        }
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 0) {
        [self convertAllMismatched];
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 1) {
        [self selectionActionsTapped];
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 2) {
        [self restoreTapped];
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 3) {
        [self recheckAllTapped];
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 4) {
        self.editMode = YES;
        [self.editSelectedKeys removeAllObjects];
        { [self saveSession]; [self.tableView reloadData]; }
        return;
    }
    if (indexPath.section == 4 && indexPath.row == 5) {
        [self endSessionTapped];
    }
}

@end
