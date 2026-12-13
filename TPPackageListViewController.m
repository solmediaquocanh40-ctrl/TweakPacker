#import "TPPackageListViewController.h"
#import "TPDpkg.h"
#import "TPHelperClient.h"
#import "TPDebBuilder.h"
#import "TPBackupManager.h"
#import "TPDetailViewController.h"
#import "TPProgressHUD.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPLog.h"
#import "TPBackupOptionsViewController.h"
#import "TPScheme.h"
#import <UserNotifications/UserNotifications.h>

@interface TPPackageListViewController ()

@property (nonatomic, strong) NSArray<TPPackage *> *allPackages;
@property (nonatomic, strong) NSArray<TPPackage *> *visiblePackages;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedIDs;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UISegmentedControl *scopeControl;
@property (nonatomic, strong) UIBarButtonItem *exportItem;
@property (nonatomic, strong) UIBarButtonItem *selectItem;
@property (nonatomic, strong) UIBarButtonItem *optionsItem;
@property (nonatomic, strong) UIBarButtonItem *countItem;
@property (nonatomic, strong) UIBarButtonItem *clearItem;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *iconInFlight;
@property (nonatomic, strong) NSMutableSet<NSString *> *iconMissed; // chỉ trong phiên, không lưu đĩa
@property (nonatomic, assign) NSUInteger iconHits;
@property (nonatomic, assign) NSUInteger iconMisses;
@property (nonatomic, assign) BOOL showAll;
@property (nonatomic, assign) NSInteger sortMode; // 0 = theo tên, 1 = theo dung lượng

- (void)rebuildVisible;
- (void)updateSelectionUI;
- (void)clearSelection;
- (void)toggleSelectVisible;
- (void)showBackupResultWithItems:(NSArray<TPBackupItem *> *)items failures:(NSArray<NSString *> *)failures sessionName:(NSString *)sessionName sessionPath:(NSString *)sessionPath packages:(NSArray<TPPackage *> *)packages;
- (void)backupSelected;
- (void)backupAllTweaks;
- (void)exportReport;
- (void)runBackupWithPackages:(NSArray<TPPackage *> *)targets;
- (void)runBackupWithPackages:(NSArray<TPPackage *> *)targets options:(TPBackupOptions *)options;
- (void)scopeChanged:(UISegmentedControl *)sender;
- (void)showOptionsSheet;
- (void)loadIconForPackage:(TPPackage *)package cell:(UITableViewCell *)cell indexPath:(NSIndexPath *)indexPath;
- (void)showDetailForPackage:(TPPackage *)package;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;

@end


// 1.2.8: duyet ung vien prefs chung CA DOT backup — khong tick tay tung
// tweak khi backup ca tram tweak. Xac nhan tat ca / bo qua tat ca / tick
// tung file; xac nhan duoc luu, lan backup sau tu kem theo.
@interface TPBatchCandidatesViewController : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *rows; // {package, candidate}
- (instancetype)initWithRows:(NSArray<NSDictionary *> *)rows;
@end
@implementation TPBatchCandidatesViewController
- (instancetype)initWithRows:(NSArray<NSDictionary *> *)rows {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) { self.rows = rows; self.title = @"Ứng viên prefs cả đợt"; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    Class swiftGlassClass = NSClassFromString(@"TPSwiftGlassView");
    if (swiftGlassClass) {
        UIView *header = [[swiftGlassClass alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 92)];
        header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.tableView.tableHeaderView = header;
    }
    self.tableView.estimatedRowHeight = 72;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(doneTapped)];
}
- (void)doneTapped { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)confirmAll {
    for (NSDictionary *row in self.rows)
        [TPDpkg setPrefsCandidate:row[@"candidate"][@"source"] confirmed:YES forPackage:row[@"package"]];
    [self.tableView reloadData];
}
- (void)skipAll {
    for (NSDictionary *row in self.rows)
        [TPDpkg setPrefsCandidate:row[@"candidate"][@"source"] confirmed:NO forPackage:row[@"package"]];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : (NSInteger)self.rows.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Duyệt một lần cho cả đợt"
        : [NSString stringWithFormat:@"%lu file mơ hồ — tick file đúng của tweak, xác nhận lưu cho lần backup sau",
           (unsigned long)self.rows.count];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BatchCand"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                             reuseIdentifier:@"BatchCand"];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    if (indexPath.section == 0) {
        cell.textLabel.text = indexPath.row == 0 ? @"Xác nhận tất cả" : @"Bỏ qua tất cả";
        cell.textLabel.textColor = indexPath.row == 0 ? [UIColor systemBlueColor] : [UIColor systemRedColor];
        cell.detailTextLabel.text = indexPath.row == 0
            ? @"Kèm mọi file dưới đây từ lần backup sau" : @"Không kèm file nào dưới đây";
        return cell;
    }
    NSDictionary *row = self.rows[(NSUInteger)indexPath.row];
    TPPackage *package = row[@"package"];
    NSDictionary *candidate = row[@"candidate"];
    BOOL confirmed = [TPDpkg isPrefsCandidateConfirmed:candidate[@"source"] forPackage:package];
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@ — %@",
                           confirmed ? @"☑" : @"☐", package.displayName,
                           candidate[@"label"] ?: [candidate[@"source"] lastPathComponent]];
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@",
                                 candidate[@"source"] ?: @"", candidate[@"reason"] ?: @""];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) [self confirmAll]; else [self skipAll];
        return;
    }
    NSDictionary *row = self.rows[(NSUInteger)indexPath.row];
    NSString *path = row[@"candidate"][@"source"];
    BOOL confirmed = [TPDpkg isPrefsCandidateConfirmed:path forPackage:row[@"package"]];
    [TPDpkg setPrefsCandidate:path confirmed:!confirmed forPackage:row[@"package"]];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}
@end

// Danh sach tung tweak cua dot backup: bam vao mo trang chi tiet tweak do
// (xem file thieu/thua/ung vien prefs cua rieng tweak).
@interface TPBatchItemsViewController : UITableViewController
@property (nonatomic, copy) NSArray<TPBackupItem *> *items;
@property (nonatomic, copy) NSArray<TPPackage *> *packages;
- (instancetype)initWithItems:(NSArray<TPBackupItem *> *)items packages:(NSArray<TPPackage *> *)packages;
@end
@implementation TPBatchItemsViewController
- (instancetype)initWithItems:(NSArray<TPBackupItem *> *)items packages:(NSArray<TPPackage *> *)packages {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) { self.items = items; self.packages = packages; self.title = @"Từng tweak trong đợt"; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.estimatedRowHeight = 72;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(doneTapped)];
}
- (void)doneTapped { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.items.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BatchItem"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                             reuseIdentifier:@"BatchItem"];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    TPBackupItem *item = self.items[(NSUInteger)indexPath.row];
    NSString *colorMark = item.checkColor == 0 ? @"● Xanh" : (item.checkColor == 2 ? @"● Đỏ" : @"● Vàng");
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@ — %ld%% (%@)",
                           item.displayName, item.version, (long)item.checkPercent, colorMark];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\nBấm để xem chi tiết / file thiếu của tweak này ›",
                                 item.integrityNote ?: @""];
    cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme trailingSymbol:@"›"];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    TPBackupItem *item = self.items[(NSUInteger)indexPath.row];
    for (TPPackage *package in self.packages) {
        if ([package.packageID isEqualToString:item.packageID]) {
            TPDetailViewController *vc = [[TPDetailViewController alloc] initWithPackage:package];
            [self.navigationController pushViewController:vc animated:YES];
            return;
        }
    }
}
@end

@implementation TPPackageListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.title = @"TweakPacker"; // chỉ thanh điều hướng, nhãn tab giữ "Đã cài"
    self.tableView.rowHeight = 64; // hàng đều nhau, icon không phình hàng
    self.tableView.estimatedRowHeight = 64;
    self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Đã cài" image:[UIImage systemImageNamed:@"list.bullet"] tag:0];
    self.allPackages = @[];
    self.visiblePackages = @[];
    self.selectedIDs = [NSMutableSet set];
    self.showAll = NO;
    self.sortMode = 0;
    self.iconCache = [[NSCache alloc] init];
    self.iconInFlight = [NSMutableSet set];
    self.iconMissed = [NSMutableSet set];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [TPDpkg purgeLegacyIconCacheOnce];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TPLog(@"Icon: tai duoc %lu, khong co icon %lu (placeholder khong luu cache)",
              (unsigned long)self.iconHits, (unsigned long)self.iconMisses);
    });

    self.scopeControl = [[UISegmentedControl alloc] initWithItems:@[@"Tweak", @"Tất cả"]];
    self.scopeControl.selectedSegmentIndex = 0;
    [self.scopeControl addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.scopeControl;

    self.selectItem = [[UIBarButtonItem alloc] initWithTitle:@"Chọn hết" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelectVisible)];
    self.optionsItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] style:UIBarButtonItemStylePlain target:self action:@selector(showOptionsSheet)];
    self.navigationItem.leftBarButtonItems = @[self.selectItem, self.optionsItem];

    self.exportItem = [[UIBarButtonItem alloc] initWithTitle:@"Backup" style:UIBarButtonItemStyleDone target:self action:@selector(backupSelected)];
    self.navigationItem.rightBarButtonItem = self.exportItem;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm tên / package / tác giả";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    // Thanh dưới cùng: luôn hiện rõ "Đã chọn: n" để không bao giờ mơ hồ trạng thái chọn.
    UILabel *countLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 150, 30)];
    countLabel.font = [UIFont systemFontOfSize:13];
    countLabel.textColor = [UIColor secondaryLabelColor];
    countLabel.textAlignment = NSTextAlignmentCenter;
    self.countItem = [[UIBarButtonItem alloc] initWithCustomView:countLabel];
    self.clearItem = [[UIBarButtonItem alloc] initWithTitle:@"Bỏ chọn" style:UIBarButtonItemStylePlain target:self action:@selector(clearSelection)];
    UIBarButtonItem *flex1 = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *flex2 = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbarItems = @[flex1, self.countItem, flex2, self.clearItem];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    [self.tableView addGestureRecognizer:longPress];

    [self rebuildVisible];
    [self updateSelectionUI];
    TPLog(@"TweakPacker mo len. Dang may: %@, jbroot: '%@', dpkg status: %@, helper: %@",
          [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]],
          [TPDpkg jbPrefix],
          [[TPDpkg jbPrefix] stringByAppendingString:@"/Library/dpkg/status"],
          [TPHelperClient helperPath] ?: @"(chua thay)");

    NSDate *launchStart = [NSDate date];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<TPPackage *> *packages = [TPDpkg installedPackages];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allPackages = packages;
            [self rebuildVisible];
            TPLog(@"Mo app: danh sach hien sau %.0f ms (%lu goi)",
                  -[launchStart timeIntervalSinceNow] * 1000.0, (unsigned long)packages.count);
        });
        // Dung lượng tính lười ở nền, điền dần, không chặn danh sách.
        NSUInteger done = 0;
        for (TPPackage *pkg in packages) {
            [TPDpkg computeSizeForPackage:pkg];
            done++;
            if (done % 40 == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
        TPLog(@"Mo app: tinh dung luong nen xong %lu goi", (unsigned long)packages.count);
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    self.navigationController.toolbarHidden = NO;
    [TPTheme applyToTableView:self.tableView];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.navigationController.toolbarHidden = YES;
}

- (void)clearSelection {
    [self.selectedIDs removeAllObjects];
    [self.tableView reloadData];
    [self updateSelectionUI];
}

#pragma mark - Bảng tuỳ chọn (nút 3 chấm)

- (void)showOptionsSheet {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Tuỳ chọn" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSString *sortNameTitle = self.sortMode == 0 ? @"Sắp xếp theo tên ✓" : @"Sắp xếp theo tên";
    NSString *sortSizeTitle = self.sortMode == 1 ? @"Sắp xếp theo dung lượng ✓" : @"Sắp xếp theo dung lượng";
    [sheet addAction:[UIAlertAction actionWithTitle:sortNameTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        self.sortMode = 0;
        [self rebuildVisible];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:sortSizeTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        self.sortMode = 1;
        [self rebuildVisible];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Backup tất cả tweak" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self backupAllTweaks];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Xuất báo cáo tổng hợp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self exportReport];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.optionsItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Lọc danh sách

- (void)rebuildVisible {
    NSString *query = self.searchController.searchBar.text.lowercaseString ?: @"";
    NSMutableArray<TPPackage *> *visible = [NSMutableArray array];
    for (TPPackage *pkg in self.allPackages) {
        if (!self.showAll && !pkg.isTweak) continue;
        if (query.length > 0) {
            BOOL match = [pkg.displayName.lowercaseString containsString:query] ||
                         [pkg.packageID.lowercaseString containsString:query] ||
                         [pkg.author.lowercaseString containsString:query];
            if (!match) continue;
        }
        [visible addObject:pkg];
    }
    if (self.sortMode == 1) {
        [visible sortUsingComparator:^NSComparisonResult(TPPackage *a, TPPackage *b) {
            if (a.totalSize != b.totalSize) return a.totalSize > b.totalSize ? NSOrderedAscending : NSOrderedDescending;
            return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        }];
    } else {
        [visible sortUsingComparator:^NSComparisonResult(TPPackage *a, TPPackage *b) {
            return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        }];
    }
    self.visiblePackages = [visible copy];
    [self.tableView reloadData];
    if (self.visiblePackages.count == 0) {
        [TPTheme setEmptyMessage:self.allPackages.count == 0 ? @"Đang đọc danh sách gói…" : @"Không có gói nào khớp" forTableView:self.tableView];
    } else {
        [TPTheme setEmptyMessage:nil forTableView:self.tableView];
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self rebuildVisible];
}

- (void)scopeChanged:(UISegmentedControl *)sender {
    self.showAll = (sender.selectedSegmentIndex == 1);
    [self rebuildVisible];
}

#pragma mark - Chọn gói

- (void)updateSelectionUI {
    NSUInteger n = self.selectedIDs.count;
    self.exportItem.title = n > 0 ? [NSString stringWithFormat:@"Backup (%lu)", (unsigned long)n] : @"Backup";
    self.exportItem.enabled = n > 0;
    UILabel *label = (UILabel *)self.countItem.customView;
    label.text = [NSString stringWithFormat:@"Đã chọn: %lu", (unsigned long)n];
    self.clearItem.enabled = n > 0;
}

- (void)toggleSelectVisible {
    BOOL allSelected = self.visiblePackages.count > 0;
    for (TPPackage *pkg in self.visiblePackages) {
        if (![self.selectedIDs containsObject:pkg.packageID]) {
            allSelected = NO;
            break;
        }
    }
    for (TPPackage *pkg in self.visiblePackages) {
        if (allSelected) {
            [self.selectedIDs removeObject:pkg.packageID];
        } else {
            [self.selectedIDs addObject:pkg.packageID];
        }
    }
    [self.tableView reloadData];
    [self updateSelectionUI];
}

#pragma mark - Bảng

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.visiblePackages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"PackageCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.visiblePackages.count) return cell;
    TPPackage *pkg = self.visiblePackages[(NSUInteger)indexPath.row];
    cell.textLabel.text = pkg.displayName;
    NSString *authorPart = pkg.author.length > 0 ? [NSString stringWithFormat:@"  •  %@", pkg.author] : @"";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@  •  %@%@", pkg.packageID, pkg.version, TPSizeString(pkg.totalSize), authorPart];
    [self loadIconForPackage:pkg cell:cell indexPath:indexPath];
    cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
    cell.imageView.clipsToBounds = YES;
    cell.imageView.layer.cornerRadius = 10;
    BOOL selected = [self.selectedIDs containsObject:pkg.packageID];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:[TPSchemeUtil deviceScheme]
                                             trailingSymbol:selected ? @"✓" : nil];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.visiblePackages.count) return;
    TPPackage *pkg = self.visiblePackages[(NSUInteger)indexPath.row];
    if ([self.selectedIDs containsObject:pkg.packageID]) {
        [self.selectedIDs removeObject:pkg.packageID];
    } else {
        [self.selectedIDs addObject:pkg.packageID];
    }
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    [self updateSelectionUI];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    TPPackage *pkg = self.visiblePackages[(NSUInteger)indexPath.row];
    UIContextualAction *detail = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Chi tiết" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        [self showDetailForPackage:pkg];
        completion(YES);
    }];
    detail.backgroundColor = [UIColor systemBlueColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[detail]];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [gesture locationInView:self.tableView];
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:point];
    if (!indexPath) return;
    [self showDetailForPackage:self.visiblePackages[(NSUInteger)indexPath.row]];
}

- (void)showDetailForPackage:(TPPackage *)package {
    TPDetailViewController *vc = [[TPDetailViewController alloc] initWithPackage:package];
    [self.navigationController pushViewController:vc animated:YES];
}


// Mọi icon một cỡ cố định 44pt bo góc đều; icon gốc to/nhỏ khác nhau
// (kể cả icon cache cũ kích cỡ lớn) đều vẽ lại đúng 44x44.
static UIImage *TPNormalizedIcon(UIImage *raw) {
    if (!raw || raw.size.width <= 0 || raw.size.height <= 0) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0.0);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:10] addClip];
    [raw drawInRect:CGRectMake(0, 0, 44, 44)];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
// Tweak không có icon: placeholder hiện 2 chữ cái đầu tên tweak
// (vd AIM Pro -> AI, AddToFolder -> AD), nền gradient ngọc lục bảo,
// cùng cỡ 44 bo góc như icon thật.
static NSString *TPInitialsForName(NSString *name) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in [name componentsSeparatedByCharactersInSet:
             [[NSCharacterSet alphanumericCharacterSet] invertedSet]]) {
        if (word.length > 0) [words addObject:word];
    }
    if (words.count == 0) return @"TP";
    NSString *first = words[0];
    NSString *initials;
    if (first.length >= 2) {
        initials = [first substringToIndex:2];
    } else if (words.count > 1) {
        initials = [first stringByAppendingString:[words[1] substringToIndex:1]];
    } else {
        initials = first;
    }
    return [initials uppercaseString];
}
static UIImage *TPPlaceholderIcon(NSString *name) {
    NSString *initials = TPInitialsForName(name);
    static NSMutableDictionary<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    UIImage *cached = cache[initials];
    if (cached) return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:10] addClip];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = @[(id)[UIColor colorWithRed:0.10 green:0.72 blue:0.50 alpha:1.0].CGColor,
                        (id)[UIColor colorWithRed:0.02 green:0.38 blue:0.30 alpha:1.0].CGColor];
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 0), CGPointMake(44, 44), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    NSDictionary *attrs = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:17],
                            NSForegroundColorAttributeName: [UIColor whiteColor]};
    CGSize textSize = [initials sizeWithAttributes:attrs];
    [initials drawAtPoint:CGPointMake((44 - textSize.width) / 2.0,
                                      (44 - textSize.height) / 2.0)
           withAttributes:attrs];
    UIImage *placeholder = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (placeholder) cache[initials] = placeholder;
    return placeholder;
}

// Icon thật tải ở nền; placeholder chỉ hiện tạm, KHÔNG BAO GIỜ lưu vào cache nhớ/đĩa
// (bản cũ lưu cứng placeholder nên icon thật không bao giờ được thử lại).
- (void)loadIconForPackage:(TPPackage *)package cell:(UITableViewCell *)cell indexPath:(NSIndexPath *)indexPath {
    NSString *pid = package.packageID ?: @"";
    UIImage *cached = [self.iconCache objectForKey:pid];
    if (cached) {
        cell.imageView.image = cached;
        return;
    }
    cell.imageView.image = TPPlaceholderIcon(package.displayName ?: package.packageID);
    if ([self.iconMissed containsObject:pid] || [self.iconInFlight containsObject:pid]) return;
    [self.iconInFlight addObject:pid];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *image = nil;
        NSString *iconCachePath = [[TPDpkg iconCacheDirectory]
            stringByAppendingPathComponent:[pid stringByAppendingPathExtension:@"png"]];
        UIImage *diskCached = [UIImage imageWithContentsOfFile:iconCachePath];
        if (diskCached && diskCached.size.width > 0) {
            image = TPNormalizedIcon(diskCached);
        } else {
            @try {
                NSString *iconPath = [TPDpkg iconPathForPackage:package];
                UIImage *raw = iconPath ? [UIImage imageWithContentsOfFile:iconPath] : nil;
                image = TPNormalizedIcon(raw);
            } @catch (NSException *exception) {
                TPLog(@"Loi tai icon cua %@: %@", pid, exception.reason);
                image = nil;
            }
            if (image) {
                [[NSFileManager defaultManager] createDirectoryAtPath:[TPDpkg iconCacheDirectory]
                                          withIntermediateDirectories:YES attributes:nil error:nil];
                [UIImagePNGRepresentation(image) writeToFile:iconCachePath atomically:YES];
                [TPDpkg pruneStartupCacheIfNeeded];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.iconInFlight removeObject:pid];
            if (image) {
                self.iconHits++;
                [self.iconCache setObject:image forKey:pid];
                // Chỉ điền nếu hàng đó vẫn đang hiện đúng gói này (chống tái sử dụng cell).
                if (indexPath.row >= 0 && indexPath.row < (NSInteger)self.visiblePackages.count &&
                    [self.visiblePackages[(NSUInteger)indexPath.row].packageID isEqualToString:pid]) {
                    UITableViewCell *visibleCell = [self.tableView cellForRowAtIndexPath:indexPath];
                    if (visibleCell) {
                        visibleCell.imageView.image = image;
                        [visibleCell setNeedsLayout];
                    }
                }
            } else {
                self.iconMisses++;
                [self.iconMissed addObject:pid]; // phiên này thôi, lần mở sau thử lại
            }
        });
    });
}

#pragma mark - Backup

- (void)backupSelected {
    NSMutableArray<TPPackage *> *targets = [NSMutableArray array];
    for (TPPackage *pkg in self.allPackages) {
        if ([self.selectedIDs containsObject:pkg.packageID]) [targets addObject:pkg];
    }
    if (targets.count == 0) return;
    [self runBackupWithPackages:[targets copy]];
}

- (void)backupAllTweaks {
    NSMutableArray<TPPackage *> *targets = [NSMutableArray array];
    for (TPPackage *pkg in self.allPackages) {
        if (pkg.isTweak) [targets addObject:pkg];
    }
    if (targets.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Chưa có tweak nào" message:@"Danh sách chưa đọc xong hoặc máy chưa cài tweak nào." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Backup tất cả tweak" message:[NSString stringWithFormat:@"Sẽ backup toàn bộ %lu tweak vào một đợt mới trong kho. Tiếp tục?", (unsigned long)targets.count] preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Backup" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self runBackupWithPackages:[targets copy]];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)runBackupWithPackages:(NSArray<TPPackage *> *)targets {
    unsigned long long totalSize = 0;
    for (TPPackage *pkg in targets) totalSize += pkg.totalSize;
    TPBackupOptionsViewController *optionsVC =
        [[TPBackupOptionsViewController alloc] initWithPackageCount:targets.count
                                                          totalSize:totalSize
                                                         completion:^(TPBackupOptions *options) {
        if (!options) return;
        [self runBackupWithPackages:targets options:options];
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:optionsVC];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)runBackupWithPackages:(NSArray<TPPackage *> *)targets options:(TPBackupOptions *)options {
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [[UNUserNotificationCenter currentNotificationCenter]
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError *error) {}];
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang backup…"];
    [hud updateWithStep:@"Đang chuẩn bị…" fraction:0.0f];
    __block BOOL cancelled = NO;
    hud.onCancel = ^{ cancelled = YES; };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *session = [TPBackupManager createSessionDirectoryWithName:options.sessionName
                                                                      inRoot:options.saveRoot];
        NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
        NSMutableArray<NSString *> *failures = [NSMutableArray array];
        NSUInteger index = 0;
        for (TPPackage *pkg in targets) {
            if (cancelled) {
                [failures addObject:@"Đã huỷ giữa chừng theo yêu cầu — các tweak chưa tới lượt không được backup."];
                break;
            }
            NSUInteger current = index;
            NSString *errorMessage = nil;
            TPBackupItem *item = [TPBackupManager backupPackage:pkg intoSession:session options:options progress:^(NSString *step, float fraction) {
                float overall = ((float)current + fraction) / (float)targets.count;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [hud updateWithStep:[NSString stringWithFormat:@"%@ (%lu/%lu)\n%@", pkg.displayName, (unsigned long)(current + 1), (unsigned long)targets.count, step] fraction:overall];
                });
            } error:&errorMessage];
            if (item) {
                [items addObject:item];
            } else {
                [failures addObject:[NSString stringWithFormat:@"%@: %@", pkg.packageID, errorMessage ?: @"lỗi không rõ"]];
            }
            index++;
        }
        NSString *zipPath = nil;
        if (options.zipFormat && items.count > 0 && !cancelled) {
            NSString *zipError = nil;
            zipPath = [TPBackupManager zipSessionAtPath:session password:options.zipPassword error:&zipError];
            if (!zipPath) {
                [failures addObject:[NSString stringWithFormat:@"Nén zip thất bại: %@ (bản thư mục vẫn còn nguyên)",
                                     zipError ?: @"lỗi không rõ"]];
            } else {
                // Đã có zip trọn đợt thì bỏ thư mục tạm để kho không hiện trùng.
                [[NSFileManager defaultManager] removeItemAtPath:session error:nil];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            TPVaultRememberDirectory(options.saveRoot);
            [self showBackupResultWithItems:[items copy] failures:[failures copy]
                                sessionName:zipPath ? zipPath.lastPathComponent : session.lastPathComponent
                                sessionPath:zipPath ?: session packages:targets];
        });
    });
}

- (void)showBackupResultWithItems:(NSArray<TPBackupItem *> *)items failures:(NSArray<NSString *> *)failures sessionName:(NSString *)sessionName sessionPath:(NSString *)sessionPath packages:(NSArray<TPPackage *> *)packages {
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    {
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = @"TweakPacker backup xong";
        content.body = [NSString stringWithFormat:@"Đã backup %lu tweak%@",
                        (unsigned long)items.count,
                        failures.count > 0 ? [NSString stringWithFormat:@", %lu lỗi", (unsigned long)failures.count] : @""];
        content.sound = [UNNotificationSound defaultSound];
        [[UNUserNotificationCenter currentNotificationCenter]
            addNotificationRequest:[UNNotificationRequest requestWithIdentifier:@"tweakpacker-backup-done"
                                                                          content:content trigger:nil]
             withCompletionHandler:nil];
    }
    NSMutableString *message = [NSMutableString string];
    if (items.count > 0) {
        [message appendFormat:@"Đã backup %lu tweak vào đợt %@.\n", (unsigned long)items.count, sessionName];
        for (TPBackupItem *item in items) {
            NSString *colorMark = item.checkColor == 0 ? @"● Xanh" : (item.checkColor == 2 ? @"● Đỏ" : @"● Vàng");
            [message appendFormat:@"\n%@ %@ — %@ · kiểm tra %ld%% (%@)",
             item.integrityOK ? @"✓" : @"⚠", item.displayName, item.integrityNote,
             (long)item.checkPercent, colorMark];
            for (NSDictionary *prefs in item.prefsBackups) {
                [message appendFormat:@"\n   prefs: %@", prefs[@"source"] ?: @""];
            }
            for (NSString *warning in item.convertWarnings ?: @[]) {
                [message appendFormat:@"\n   ⚠ convert: %@", warning];
            }
        }
    }
    if (failures.count > 0) {
        [message appendFormat:@"%@Thất bại %lu gói:\n%@", items.count > 0 ? @"\n" : @"", (unsigned long)failures.count, [failures componentsJoinedByString:@"\n"]];
    }
    if (message.length == 0) [message appendString:@"Không backup được gói nào."];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Kết quả backup" message:[message copy] preferredStyle:UIAlertControllerStyleAlert];
    if (items.count > 0) {
        UIAlertAction *share = [UIAlertAction actionWithTitle:@"Chia sẻ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            BOOL isDirectory = NO;
            BOOL exists = sessionPath.length > 0 &&
                [[NSFileManager defaultManager] fileExistsAtPath:sessionPath isDirectory:&isDirectory];
            if (exists && !isDirectory) { TPShareSingleFile(self, sessionPath); return; }
            if (!exists) { TPShareSingleFile(self, sessionPath); return; }
            // Dot thu muc: nen thanh mot file zip roi chia se dung file do
            // (thu muc goc giu nguyen), khong chia se nhieu URL le.
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *zipError = nil;
                NSString *shareZip = [TPBackupManager zipSessionAtPath:sessionPath password:nil error:&zipError];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (shareZip) TPShareSingleFile(self, shareZip);
                    else {
                        UIAlertController *fail = [UIAlertController alertControllerWithTitle:@"Không chia sẻ được"
                            message:[NSString stringWithFormat:@"Nén thư mục backup %@ thất bại: %@", sessionPath, zipError ?: @"lỗi không rõ"]
                            preferredStyle:UIAlertControllerStyleAlert];
                        [fail addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        TPPresentDelayed(self, fail);
                    }
                });
            });
        }];
        [alert addAction:share];
        alert.preferredAction = share;
        [alert addAction:[UIAlertAction actionWithTitle:@"Mở thư mục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSString *sessionDir = sessionPath;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [TPOpenFolder presentFromViewController:self path:sessionDir anchorView:nil];
            });
        }]];
    }
    if (items.count > 0) {
        NSMutableArray<NSDictionary *> *candidateRows = [NSMutableArray array];
        for (TPBackupItem *item in items) {
            TPPackage *match = nil;
            for (TPPackage *package in packages) {
                if ([package.packageID isEqualToString:item.packageID]) { match = package; break; }
            }
            if (!match) continue;
            for (NSDictionary *candidate in item.prefsCandidates ?: @[]) {
                [candidateRows addObject:@{ @"package": match, @"candidate": candidate }];
            }
        }
        if (candidateRows.count > 0) {
            [alert addAction:[UIAlertAction
                actionWithTitle:[NSString stringWithFormat:@"Duyệt ứng viên prefs cả đợt (%lu)",
                                 (unsigned long)candidateRows.count]
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                TPBatchCandidatesViewController *vc =
                    [[TPBatchCandidatesViewController alloc] initWithRows:[candidateRows copy]];
                UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [self presentViewController:nav animated:YES completion:nil];
                });
            }]];
        }
        [alert addAction:[UIAlertAction actionWithTitle:@"Xem từng tweak / file thiếu"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            TPBatchItemsViewController *vc =
                [[TPBatchItemsViewController alloc] initWithItems:items packages:packages];
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self presentViewController:nav animated:YES completion:nil];
            });
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Báo cáo tổng hợp

- (void)exportReport {
    NSMutableString *text = [NSMutableString string];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"HH:mm dd/MM/yyyy";
    [text appendFormat:@"TweakPacker — Danh sách gói đã cài\nXuất lúc: %@\nTổng: %lu gói\n\n", [formatter stringFromDate:[NSDate date]], (unsigned long)self.allPackages.count];
    for (TPPackage *pkg in self.allPackages) {
        [text appendFormat:@"• %@ (%@) — %@%@\n", pkg.displayName, pkg.packageID, pkg.version, pkg.author.length > 0 ? [NSString stringWithFormat:@" — %@", pkg.author] : @""];
    }
    NSDateFormatter *fileFormatter = [[NSDateFormatter alloc] init];
    fileFormatter.dateFormat = @"yyyyMMdd-HHmmss";
    fileFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *fileName = [NSString stringWithFormat:@"TweakList-%@.txt", [fileFormatter stringFromDate:[NSDate date]]];
    NSString *path = [[TPBackupManager backupRoot] stringByAppendingPathComponent:fileName];
    NSError *error = nil;
    if (![text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Xuất báo cáo thất bại" message:error.localizedDescription ?: @"Lỗi không rõ" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [TPBackupManager recordHistoryAction:@"Xuất báo cáo" packageID:@"" ok:YES detail:fileName];
    TPShareSingleFile(self, path);
}

@end
