#import "TPBackupListViewController.h"
#import "TPBackupManager.h"
#import "TPBackupItemViewController.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPImportViewController.h"
#import "TPScheme.h"

@interface TPBackupListViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSArray<TPBackupItem *> *> *sections;
@property (nonatomic, copy) NSArray<TPBackupItem *> *allItems;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedSections;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, assign) NSInteger sortMode; // 0 lỗi trước, 1 tên, 2 dung lượng, 3 ngày
- (void)reload;
- (NSString *)headerTitleForSection:(NSInteger)section;
- (void)openBackupFolder;
@end

@implementation TPBackupListViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Kho backup";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Kho backup" image:[UIImage systemImageNamed:@"archivebox"] tag:1];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *folder = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"] style:UIBarButtonItemStylePlain target:self action:@selector(openBackupFolder)];
    UIBarButtonItem *importItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.down"] style:UIBarButtonItemStylePlain target:self action:@selector(openImport)];
    self.navigationItem.rightBarButtonItems = @[folder, importItem];
    self.filterControl = [[UISegmentedControl alloc] initWithItems:@[@"Tất cả", @"Rootless", @"Roothide", @"Rootful"]];
    self.filterControl.selectedSegmentIndex = 0;
    [self.filterControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    self.expandedSections = [NSMutableSet set];
    self.searchText = @"";
    self.sortMode = 0;
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Tìm tên / package ID trong kho";
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                style:UIBarButtonItemStylePlain target:self action:@selector(sortTapped)];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [TPTheme applyToTableView:self.tableView];
    [self reload];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchText = searchController.searchBar.text ?: @"";
    [self reload];
}

- (void)sortTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Sắp xếp kho backup"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *titles = @[@"Lỗi/đỏ trước", @"Tên A-Z", @"Dung lượng lớn trước", @"Ngày backup mới trước"];
    for (NSInteger mode = 0; mode < (NSInteger)titles.count; mode++) {
        NSString *title = mode == self.sortMode
            ? [titles[(NSUInteger)mode] stringByAppendingString:@" ✓"] : titles[(NSUInteger)mode];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            self.sortMode = mode;
            [self reload];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openImport {
    TPImportViewController *vc = [[TPImportViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)openBackupFolder {
    [TPOpenFolder presentFromViewController:self path:[TPBackupManager backupRoot] anchorView:nil];
}

- (void)reload {
    NSArray<TPBackupItem *> *all = [TPBackupManager allItems];
    TPScheme filter = TPSchemeUnknown;
    switch (self.filterControl.selectedSegmentIndex) {
        case 1: filter = TPSchemeRootless; break;
        case 2: filter = TPSchemeRoothide; break;
        case 3: filter = TPSchemeRootful; break;
        default: break;
    }
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    NSString *query = [self.searchText.lowercaseString
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    for (TPBackupItem *item in all) {
        if (filter != TPSchemeUnknown && item.scheme != filter) continue;
        if (query.length > 0 &&
            ![item.displayName.lowercaseString containsString:query] &&
            ![item.packageID.lowercaseString containsString:query]) continue;
        [items addObject:item];
    }
    [items sortUsingComparator:^NSComparisonResult(TPBackupItem *a, TPBackupItem *b) {
        switch (self.sortMode) {
            case 1: return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
            case 2:
                if (a.debSize != b.debSize) return a.debSize > b.debSize ? NSOrderedAscending : NSOrderedDescending;
                return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
            case 3: return [b.date compare:a.date];
            default:
                if (a.checkColor != b.checkColor) return a.checkColor > b.checkColor ? NSOrderedAscending : NSOrderedDescending;
                return [b.date compare:a.date];
        }
    }];
    self.allItems = items;
    // Gom theo khoá đợt, giữ thứ tự xuất hiện đầu tiên (không phụ thuộc các bản cùng đợt có kề nhau hay không).
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<TPBackupItem *> *> *groups = [NSMutableDictionary dictionary];
    for (TPBackupItem *item in items) {
        NSString *key = item.legacy ? @"__legacy__" : item.sessionName;
        NSMutableArray<TPBackupItem *> *group = groups[key];
        if (!group) {
            group = [NSMutableArray array];
            groups[key] = group;
            [order addObject:key];
        }
        [group addObject:item];
    }
    NSMutableArray<NSArray<TPBackupItem *> *> *frozen = [NSMutableArray array];
    for (NSString *key in order) {
        [frozen addObject:[groups[key] copy]];
    }
    self.sections = [frozen copy];

    if (items.count == 0) {
        [TPTheme setEmptyMessage:@"Chưa có bản backup nào.\nSang tab Đã cài, chọn tweak rồi bấm Backup." forTableView:self.tableView];
        self.tableView.tableHeaderView = nil;
    } else {
        [TPTheme setEmptyMessage:nil forTableView:self.tableView];
        UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 82)];
        UILabel *summary = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 36)];
        summary.text = [NSString stringWithFormat:@"Tổng cộng: %lu bản backup • %@", (unsigned long)items.count, TPSizeString([TPBackupManager totalSizeOfItems:items])];
        summary.textAlignment = NSTextAlignmentCenter;
        summary.font = [UIFont systemFontOfSize:13];
        summary.textColor = [UIColor secondaryLabelColor];
        [header addSubview:summary];
        self.filterControl.frame = CGRectMake(16, 40, self.view.bounds.size.width - 32, 32);
        self.filterControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [header addSubview:self.filterControl];
        self.tableView.tableHeaderView = header;
    }
    [self.tableView reloadData];
}

- (NSString *)headerTitleForSection:(NSInteger)section {
    NSArray<TPBackupItem *> *items = self.sections[(NSUInteger)section];
    TPBackupItem *first = items.firstObject;
    unsigned long long size = [TPBackupManager totalSizeOfItems:items];
    if (first.legacy) {
        return [NSString stringWithFormat:@"Bản lẻ (TweakPacker 1.0.0) • %lu bản • %@", (unsigned long)items.count, TPSizeString(size)];
    }
    return [NSString stringWithFormat:@"%@ • %@ • %lu bản • %@", first.sessionName, TPDateTimeString(first.date), (unsigned long)items.count, TPSizeString(size)];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSUInteger count = self.sections[(NSUInteger)section].count;
    if (count <= 5) return (NSInteger)count;
    return [self.expandedSections containsObject:@(section)]
        ? (NSInteger)count + 1 : 6; // 5 hàng + hàng xổ xuống
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [self headerTitleForSection:section];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"BackupCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    NSArray<TPBackupItem *> *sectionItems = self.sections[(NSUInteger)indexPath.section];
    BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
    if (sectionItems.count > 5 &&
        indexPath.row == (expanded ? (NSInteger)sectionItems.count : 5)) {
        cell.textLabel.text = expanded
            ? @"Thu gọn danh sách ▲"
            : [NSString stringWithFormat:@"Còn %lu tweak nữa ở dưới — bấm để xổ xuống xem ▼",
               (unsigned long)(sectionItems.count - 5)];
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.detailTextLabel.text = nil;
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.textColor = [UIColor labelColor];
    TPBackupItem *item = sectionItems[(NSUInteger)indexPath.row];
    cell.textLabel.text = item.displayName;
    NSMutableString *detail = [NSMutableString stringWithFormat:@"%@  •  %@", item.version, TPSizeString(item.debSize)];
    [detail appendString:item.hasPrefs ? @"  •  có prefs" : @"  •  thiếu prefs"];
    if (item.archivePath.length > 0) [detail appendString:@"  •  zip"];
    if (item.checkPercent >= 0) {
        NSString *colorMark = item.checkColor == 0 ? @"● Xanh" : (item.checkColor == 2 ? @"● Đỏ" : @"● Vàng");
        [detail appendFormat:@"  •  %@ %ld%%", colorMark, (long)item.checkPercent];
    } else if (!item.legacy) {
        [detail appendString:item.integrityOK ? @"  •  ✓ đủ file" : @"  •  ⚠ thiếu file"];
    }
    cell.detailTextLabel.text = [detail copy];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme trailingSymbol:@"›"];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray<TPBackupItem *> *sectionItems = self.sections[(NSUInteger)indexPath.section];
    BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
    if (sectionItems.count > 5 &&
        indexPath.row == (expanded ? (NSInteger)sectionItems.count : 5)) {
        if (expanded) [self.expandedSections removeObject:@(indexPath.section)];
        else [self.expandedSections addObject:@(indexPath.section)];
        [tableView reloadData];
        return;
    }
    TPBackupItem *item = sectionItems[(NSUInteger)indexPath.row];
    if (item.archivePath.length > 0) {
        TPImportViewController *vc = [[TPImportViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        [vc importPath:item.archivePath];
        return;
    }
    TPBackupItemViewController *vc = [[TPBackupItemViewController alloc] initWithItem:item];
    [self.navigationController pushViewController:vc animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray<TPBackupItem *> *sectionItems = self.sections[(NSUInteger)indexPath.section];
    if (indexPath.row >= (NSInteger)sectionItems.count) return nil;
    TPBackupItem *item = sectionItems[(NSUInteger)indexPath.row];
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Xoá bản backup" message:[NSString stringWithFormat:@"Xoá bản backup %@ %@? File .deb và prefs kèm theo sẽ bị xoá hẳn.", item.displayName, item.version] preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { completion(NO); }]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            NSString *errorMessage = nil;
            [TPBackupManager deleteItem:item error:&errorMessage];
            [self reload];
            completion(YES);
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }];
    UIContextualAction *rename = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Đổi tên đợt" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Đổi tên thư mục đợt backup"
                                                                       message:item.sessionName
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.text = item.sessionName;
            textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { completion(NO); }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [TPBackupManager renameSession:item.sessionName toName:alert.textFields.firstObject.text ?: @""];
            [self reload];
            completion(YES);
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
    rename.backgroundColor = [UIColor systemBlueColor];
    UIContextualAction *zip = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Nén zip" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *errorMessage = nil;
            NSString *zipPath = [TPBackupManager zipSessionAtPath:[item sessionDirectory]
                                                         password:nil error:&errorMessage];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self reload];
                UIAlertController *alert = [UIAlertController
                    alertControllerWithTitle:zipPath ? @"Đã nén zip" : @"Nén zip thất bại"
                                     message:zipPath ?: (errorMessage ?: @"Lỗi không rõ")
                              preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                completion(zipPath != nil);
            });
        });
    }];
    zip.backgroundColor = [UIColor systemGreenColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete, rename, zip]];
}

@end
