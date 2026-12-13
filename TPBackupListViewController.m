#import "TPBackupListViewController.h"
#import "TPBackupManager.h"
#import "TPBackupItemViewController.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPImportViewController.h"
#import "TPScheme.h"
#import "TPDpkg.h"
#import "TPLog.h"
#import "TPRepo.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TPRestoreEntry : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *typeLabel;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, assign) NSUInteger tweakCount;
@property (nonatomic, assign) BOOL hasPrefs;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, assign) TPScheme scheme;
@property (nonatomic, assign) NSInteger checkColor;
@property (nonatomic, assign) BOOL installedDone;
@property (nonatomic, assign) BOOL isNewest; // dot moi nhat trong kho (nhan "Moi")
@end
@implementation TPRestoreEntry
@end

@interface TPBackupListViewController () <UISearchResultsUpdating, UIDocumentPickerDelegate>
@property (nonatomic, copy) NSArray<NSArray<TPBackupItem *> *> *sections;
@property (nonatomic, copy) NSArray<TPBackupItem *> *allItems;
@property (nonatomic, strong) UISegmentedControl *modeControl;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedSections;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, assign) NSInteger sortMode;
@property (nonatomic, copy) NSArray<TPRestoreEntry *> *restoreEntries;
@property (nonatomic, copy) NSArray<TPRestoreEntry *> *allRestoreEntries;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedEntryKeys;
@property (nonatomic, assign) BOOL restoreExpanded;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *repos;
@property (nonatomic, assign) BOOL repoExpanded;
@property (nonatomic, strong) UISegmentedControl *repoFormatControl;
@property (nonatomic, strong) UISwitch *repoIncludeSwitch;
@property (nonatomic, copy) NSString *newestSectionKey;
- (void)reload;
- (NSArray<TPBackupItem *> *)vaultItems;
- (NSString *)sectionKeyForItem:(TPBackupItem *)item;
- (NSDate *)sessionDateForItem:(TPBackupItem *)item;
- (void)openBackupFolder;
- (BOOL)restoreMode;
- (BOOL)repoMode;
- (NSArray<NSDictionary<NSString *, NSString *> *> *)visibleRepos;
- (void)exportReposTapped;
- (void)importReposTapped;
- (TPScheme)currentFilter;
- (NSArray<TPRestoreEntry *> *)buildRestoreEntriesFromItems:(NSArray<TPBackupItem *> *)items;
- (void)updateFilterTitlesWithAll:(NSArray<TPBackupItem *> *)all;
- (void)buildHeaderAndFooter;
- (void)selectAllEntries;
- (void)selectNoneEntries;
- (void)restoreSelectedEntries;
- (void)deleteAllBackupsTapped;
- (void)selectAllReposTapped;
- (void)selectNoReposTapped;
- (void)deleteRestoreEntry:(TPRestoreEntry *)entry;
- (void)deleteSelectedEntriesTapped;
- (NSArray<TPBackupItem *> *)itemsForSection:(NSInteger)section;
@end

@implementation TPBackupListViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.navigationItem.title = @"Kho backup";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Kho backup"
            image:[UIImage systemImageNamed:@"archivebox"] tag:1];
        _sections = @[]; _allItems = @[]; _restoreEntries = @[]; _allRestoreEntries = @[]; _repos = @[];
        _selectedEntryKeys = [NSMutableSet set];
        _expandedSections = [NSMutableSet set];
        _searchText = @"";
    }
    return self;
}

- (BOOL)restoreMode { return self.modeControl.selectedSegmentIndex == 1; }
- (BOOL)repoMode { return self.modeControl.selectedSegmentIndex == 2; }
- (NSArray<NSDictionary<NSString *, NSString *> *> *)visibleRepos {
    NSString *query = [self.searchText.lowercaseString
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (query.length == 0) return self.repos ?: @[];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *visible = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *repo in self.repos ?: @[]) {
        if ([repo[@"name"].lowercaseString containsString:query] ||
            [repo[@"url"].lowercaseString containsString:query]) {
            [visible addObject:repo];
        }
    }
    return [visible copy];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *folder = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder"]
        style:UIBarButtonItemStylePlain target:self action:@selector(openBackupFolder)];
    UIBarButtonItem *importItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.down"]
        style:UIBarButtonItemStylePlain target:self action:@selector(openImport)];
    self.navigationItem.rightBarButtonItems = @[folder, importItem];
    self.modeControl = [[UISegmentedControl alloc] initWithItems:@[@"Kho backup", @"Kho restore", @"Repo"]];
    self.modeControl.selectedSegmentIndex = 0;
    [self.modeControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    self.filterControl = [[UISegmentedControl alloc] initWithItems:@[@"Tất cả", @"Rootless", @"Roothide", @"Rootful"]];
    self.filterControl.selectedSegmentIndex = 0;
    [self.filterControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Tìm tên / package ID trong kho";
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                style:UIBarButtonItemStylePlain target:self action:@selector(sortTapped)];
    self.repoFormatControl = [[UISegmentedControl alloc]
        initWithItems:@[@"Danh sách .txt", @"File nén .zip"]];
    self.repoFormatControl.selectedSegmentIndex = 0;
    self.repoIncludeSwitch = [[UISwitch alloc] init];
    self.repoIncludeSwitch.on = [TPRepo includeInBackupZip];
    [self.repoIncludeSwitch addTarget:self action:@selector(repoIncludeToggled)
                     forControlEvents:UIControlEventValueChanged];
    [self reload];
}

- (void)repoIncludeToggled {
    [TPRepo setIncludeInBackupZip:self.repoIncludeSwitch.on];
}

- (void)selectAllReposTapped {
    [TPRepo selectAllRepos];
    [self reload];
}

- (void)selectNoReposTapped {
    [TPRepo deselectAllRepos:self.repos];
    [self reload];
}

- (void)exportReposTapped {
    NSArray<NSDictionary<NSString *, NSString *> *> *allRepos = [TPRepo currentRepos];
    self.repos = allRepos;
    NSArray<NSDictionary<NSString *, NSString *> *> *repos =
        [TPRepo selectedReposFrom:allRepos];
    if (repos.count == 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:allRepos.count == 0 ? @"Chưa đọc được repo nào" : @"Chưa tick repo nào"
            message:allRepos.count == 0
                ? @"Không thấy nguồn Sileo trên máy này. Kiểm tra helper root trong Cài đặt rồi thử lại."
                : @"Tick chọn repo muốn xuất, hoặc bấm Chọn tất cả."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    BOOL zip = self.repoFormatControl.selectedSegmentIndex == 1;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *name = [NSString stringWithFormat:@"Repo-Sileo-%@.%@",
                      [formatter stringFromDate:[NSDate date]], zip ? @"zip" : @"txt"];
    NSString *path = [[TPBackupManager backupRoot] stringByAppendingPathComponent:name];
    NSString *errorMessage = nil;
    if (![TPRepo exportRepos:repos toPath:path error:&errorMessage]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Xuất repo thất bại"
            message:errorMessage ?: @"Lỗi không rõ"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    // Reload truoc khi mo bang chia se (tranh dung lai bang trong luc trinh
    // bay), chia se dung mot file vua xuat va kiem tra ton tai truoc.
    [self reload];
    if (TPShareSingleFile(self, path)) {
        [TPBackupManager recordHistoryAction:@"Xuất repo Sileo" packageID:@"" ok:YES
                                      detail:[NSString stringWithFormat:@"%lu repo -> %@",
                                              (unsigned long)repos.count, name]];
    }
}

- (void)importReposTapped {
    UTType *textType = [UTType typeWithIdentifier:@"public.plain-text"];
    UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    UTType *jsonType = [UTType typeWithIdentifier:@"public.json"];
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    if (textType) [types addObject:textType];
    if (zipType) [types addObject:zipType];
    if (jsonType) [types addObject:jsonType];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    [url startAccessingSecurityScopedResource];
    // Chep vao thu muc tam truoc khi doc (file ngoai sandbox).
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:url.lastPathComponent];
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:tmp error:nil];
    [url stopAccessingSecurityScopedResource];
    NSArray<NSDictionary<NSString *, NSString *> *> *repos = [TPRepo reposFromFileAtPath:tmp];
    if (repos.count == 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Không đọc được repo trong file"
            message:@"File cần là danh sách .txt (mỗi dòng một repo), .zip hoặc .json do TweakPacker xuất."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    TPRepoImportViewController *vc = [[TPRepoImportViewController alloc] initWithRepos:repos];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
    [self reload];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchText = searchController.searchBar.text ?: @"";
    [self reload];
}

- (void)sortTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Sắp xếp kho backup"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSString *> *titles = @[@"Lỗi/đỏ trước", @"Tên A-Z", @"Dung lượng lớn trước", @"Ngày backup mới trước"];
    for (NSInteger mode = 0; mode < (NSInteger)titles.count; mode++) {
        NSString *title = mode == self.sortMode
            ? [titles[(NSUInteger)mode] stringByAppendingString:@" ✓"] : titles[(NSUInteger)mode];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *a) { self.sortMode = mode; [self reload]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openImport {
    TPImportViewController *vc = [[TPImportViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)openBackupFolder {
    // Mo thu muc chua dot backup moi nhat (co the la dich tuy chon ngoai kho
    // mac dinh), khong co ban nao thi mo kho mac dinh.
    NSString *path = [TPBackupManager backupRoot];
    TPBackupItem *newest = nil;
    NSDate *newestDate = nil;
    for (TPBackupItem *item in [self vaultItems]) {
        NSDate *date = [self sessionDateForItem:item];
        if (date && (!newestDate || [date compare:newestDate] == NSOrderedDescending)) {
            newest = item;
            newestDate = date;
        }
    }
    if (newest.sessionRoot.length > 0) path = newest.sessionRoot;
    [TPOpenFolder presentFromViewController:self path:path anchorView:nil];
}

// Quet toan bo kho: thu muc mac dinh + moi dich backup tuy chon da nho
// (TPVaultExtraDirs + dich dang chon TPBackupSaveRoot). Truoc day chi quet
// thu muc mac dinh nen backup vao dich tuy chon (vd AppGroup File Provider
// Storage/TweakParker) xong sang Kho khong thay dot vua backup.
- (NSArray<TPBackupItem *> *)vaultItems {
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *directory in TPVaultScanDirectories([TPBackupManager backupRoot])) {
        for (TPBackupItem *item in [TPBackupManager itemsInDirectory:directory] ?: @[]) {
            // Khu trung: cung mot file (dot zip nhieu tweak thi phan biet
            // bang packageID) chi hien mot lan du quet trung thu muc.
            NSString *file = item.archivePath.length > 0 ? item.archivePath : item.debPath;
            NSString *key = [NSString stringWithFormat:@"%@|%@",
                             [file stringByStandardizingPath] ?: @"",
                             item.packageID ?: @""];
            if ([seen containsObject:key]) continue;
            [seen addObject:key];
            [items addObject:item];
        }
    }
    [items sortUsingComparator:^NSComparisonResult(TPBackupItem *a, TPBackupItem *b) {
        NSDate *dateA = [self sessionDateForItem:a];
        NSDate *dateB = [self sessionDateForItem:b];
        if (!dateA) return NSOrderedDescending;
        if (!dateB) return NSOrderedAscending;
        return [dateB compare:dateA];
    }];
    return [items copy];
}

// Khoa gom dot: duong dan that cua dot/file zip, de hai dot trung ten o hai
// thu muc dich khac nhau khong bi tron thanh mot.
- (NSString *)sectionKeyForItem:(TPBackupItem *)item {
    if (item.archivePath.length > 0) {
        return [@"archive:" stringByAppendingString:
                [item.archivePath stringByStandardizingPath] ?: @""];
    }
    if (item.legacy) {
        return [@"legacy:" stringByAppendingString:
                [item.sessionRoot stringByStandardizingPath] ?: @""];
    }
    return [@"session:" stringByAppendingString:
            [[item sessionDirectory] stringByStandardizingPath] ?: @""];
}

// Ngay cua dot: mtime cua thu muc dot/file zip tren dia (dot vua backup thi
// mtime la luc backup xong), du phong ngay ghi trong manifest.
- (NSDate *)sessionDateForItem:(TPBackupItem *)item {
    NSString *path = item.archivePath.length > 0 ? item.archivePath
                   : item.legacy ? item.debPath
                   : [item sessionDirectory];
    NSDate *modified = path.length > 0
        ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil][NSFileModificationDate]
        : nil;
    if (modified && item.date) {
        return [modified compare:item.date] == NSOrderedDescending ? modified : item.date;
    }
    return modified ?: item.date;
}

- (TPScheme)currentFilter {
    switch (self.filterControl.selectedSegmentIndex) {
        case 1: return TPSchemeRootless;
        case 2: return TPSchemeRoothide;
        case 3: return TPSchemeRootful;
        default: return TPSchemeUnknown;
    }
}

- (NSArray<TPRestoreEntry *> *)buildRestoreEntriesFromItems:(NSArray<TPBackupItem *> *)items {
    NSMutableDictionary<NSString *, NSString *> *installedVersions = [NSMutableDictionary dictionary];
    for (TPPackage *pkg in [TPDpkg installedPackages]) {
        if (pkg.packageID.length > 0) installedVersions[pkg.packageID] = pkg.version ?: @"";
    }
    NSMutableDictionary<NSString *, TPRestoreEntry *> *byKey = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *doneCount = [NSMutableDictionary dictionary];
    for (TPBackupItem *item in items) {
        NSString *key, *name, *type, *path;
        if (item.archivePath.length > 0) {
            key = [@"archive:" stringByAppendingString:item.archivePath];
            name = item.archivePath.lastPathComponent; type = @"File nén"; path = item.archivePath;
        } else if (item.legacy) {
            key = [@"deb:" stringByAppendingString:item.debPath ?: @""];
            name = [NSString stringWithFormat:@"%@ %@", item.displayName ?: item.packageID, item.version ?: @""];
            type = @"File .deb lẻ"; path = item.debPath;
        } else {
            NSString *dir = [item sessionDirectory];
            key = [@"session:" stringByAppendingString:dir ?: item.sessionName ?: @""];
            name = item.sessionName; type = @"Thư mục đợt"; path = dir;
        }
        TPRestoreEntry *entry = byKey[key];
        if (!entry) {
            entry = [[TPRestoreEntry alloc] init];
            entry.key = key; entry.name = name; entry.typeLabel = type; entry.path = path;
            entry.scheme = item.scheme; entry.checkColor = item.checkColor; entry.date = item.date;
            byKey[key] = entry; [order addObject:key];
        }
        entry.tweakCount += 1;
        if (item.hasPrefs) entry.hasPrefs = YES;
        NSDate *itemDate = [self sessionDateForItem:item];
        if (itemDate && (!entry.date || [itemDate compare:entry.date] == NSOrderedDescending)) entry.date = itemDate;
        if (item.checkColor > entry.checkColor) entry.checkColor = item.checkColor;
        if ([installedVersions[item.packageID] isEqualToString:item.version ?: @""]) {
            doneCount[key] = @([doneCount[key] unsignedIntegerValue] + 1);
        }
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    // File zip/.deb le o moi thu muc dich da nho, khong chi kho mac dinh.
    NSMutableArray<NSString *> *loosePaths = [NSMutableArray array];
    for (NSString *root in TPVaultScanDirectories([TPBackupManager backupRoot])) {
        for (NSString *child in [fm contentsOfDirectoryAtPath:root error:nil] ?: @[]) {
            [loosePaths addObject:[root stringByAppendingPathComponent:child]];
        }
    }
    for (NSString *full in loosePaths) {
        NSString *child = full.lastPathComponent;
        NSString *lower = child.lowercaseString;
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
        BOOL archive = [lower hasSuffix:@".zip"] || [lower hasSuffix:@".tar.gz"] ||
                       [lower hasSuffix:@".tgz"] || [lower hasSuffix:@".tar"];
        BOOL deb = [lower hasSuffix:@".deb"];
        if (!archive && !deb) continue;
        NSString *key = [(archive ? @"archive:" : @"deb:") stringByAppendingString:full];
        if (byKey[key]) continue;
        TPRestoreEntry *entry = [[TPRestoreEntry alloc] init];
        entry.key = key; entry.name = child;
        entry.typeLabel = archive ? @"File nén" : @"File .deb lẻ";
        entry.path = full; entry.tweakCount = 1; entry.checkColor = -1;
        entry.scheme = TPSchemeUnknown;
        entry.date = [fm attributesOfItemAtPath:full error:nil][NSFileModificationDate];
        byKey[key] = entry; [order addObject:key];
    }
    NSMutableArray<TPRestoreEntry *> *entries = [NSMutableArray array];
    for (NSString *key in order) {
        TPRestoreEntry *entry = byKey[key];
        entry.installedDone = entry.tweakCount > 0 &&
            [doneCount[key] unsignedIntegerValue] >= entry.tweakCount;
        [entries addObject:entry];
    }
    [entries sortUsingComparator:^NSComparisonResult(TPRestoreEntry *a, TPRestoreEntry *b) {
        if (!a.date) return NSOrderedDescending;
        if (!b.date) return NSOrderedAscending;
        return [b.date compare:a.date];
    }];
    // Dot moi nhat nam tren cung va mang nhan "Moi" (vua backup xong la thay
    // ngay, ke ca khi nam o dich tuy chon).
    if (entries.count > 0) entries.firstObject.isNewest = YES;
    return [entries copy];
}

- (void)reload {
    if ([self repoMode]) {
        self.repos = [TPRepo currentRepos];
        [self buildHeaderAndFooter];
        if ([self visibleRepos].count == 0) {
            [TPTheme setEmptyMessage:@"Chưa đọc được repo nào trong Sileo.\nKiểm tra helper root trong Cài đặt, hoặc nhập repo từ file .txt/.zip ở phía trên."
                        forTableView:self.tableView];
        } else {
            [TPTheme setEmptyMessage:nil forTableView:self.tableView];
        }
        [self.tableView reloadData];
        return;
    }
    NSArray<TPBackupItem *> *all = [self vaultItems];
    TPScheme filter = [self currentFilter];
    NSString *query = [self.searchText.lowercaseString
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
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
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<TPBackupItem *> *> *groups = [NSMutableDictionary dictionary];
    for (TPBackupItem *item in items) {
        NSString *key = [self sectionKeyForItem:item];
        NSMutableArray<TPBackupItem *> *group = groups[key];
        if (!group) { group = [NSMutableArray array]; groups[key] = group; [order addObject:key]; }
        [group addObject:item];
    }
    // Dot moi nhat (theo mtime dot/file zip, ke ca o dich tuy chon) luon nam
    // tren cung va mang nhan "Moi" o tieu de muc; cac dot con lai giu thu tu
    // theo kieu sap xep dang chon.
    self.newestSectionKey = nil;
    NSDate *newestDate = nil;
    for (NSString *key in order) {
        for (TPBackupItem *item in groups[key]) {
            NSDate *date = [self sessionDateForItem:item];
            if (date && (!newestDate || [date compare:newestDate] == NSOrderedDescending)) {
                newestDate = date;
                self.newestSectionKey = key;
            }
        }
    }
    if (self.newestSectionKey) {
        [order removeObject:self.newestSectionKey];
        [order insertObject:self.newestSectionKey atIndex:0];
    }
    NSMutableArray<NSArray<TPBackupItem *> *> *frozen = [NSMutableArray array];
    for (NSString *key in order) [frozen addObject:[groups[key] copy]];
    self.sections = [frozen copy];
    [self.expandedSections removeAllObjects];

    self.allRestoreEntries = [self buildRestoreEntriesFromItems:all];
    NSMutableArray<TPRestoreEntry *> *visible = [NSMutableArray array];
    for (TPRestoreEntry *entry in self.allRestoreEntries) {
        if (filter != TPSchemeUnknown && entry.scheme != filter) continue;
        if (query.length > 0 && ![entry.name.lowercaseString containsString:query]) continue;
        [visible addObject:entry];
    }
    self.restoreEntries = [visible copy];
    NSMutableSet<NSString *> *alive = [NSMutableSet set];
    for (TPRestoreEntry *entry in self.allRestoreEntries) [alive addObject:entry.key];
    [self.selectedEntryKeys intersectSet:alive];

    [self updateFilterTitlesWithAll:all];
    [self buildHeaderAndFooter];
    BOOL empty = [self restoreMode] ? (self.restoreEntries.count == 0) : (items.count == 0);
    if (empty) {
        NSString *message;
        if (filter != TPSchemeUnknown) {
            message = [NSString stringWithFormat:
                @"Chưa có bản backup dạng %@.\nẤn 'Tất cả' ở thanh lọc phía trên để xem toàn bộ kho.",
                [TPSchemeUtil nameForScheme:filter]];
        } else if ([self restoreMode]) {
            message = @"Kho restore trống.\nBackup tweak ở tab Đã cài, đồ backup sẽ nằm sẵn ở đây để restore.";
        } else {
            message = @"Chưa có bản backup nào.\nSang tab Đã cài, chọn tweak rồi bấm Backup.";
        }
        [TPTheme setEmptyMessage:message forTableView:self.tableView];
    } else {
        [TPTheme setEmptyMessage:nil forTableView:self.tableView];
    }
    [self.tableView reloadData];
}

- (void)updateFilterTitlesWithAll:(NSArray<TPBackupItem *> *)all {
    NSUInteger total = 0, rootless = 0, roothide = 0, rootful = 0;
    if ([self restoreMode]) {
        for (TPRestoreEntry *e in self.allRestoreEntries) {
            total++;
            if (e.scheme == TPSchemeRootless) rootless++;
            else if (e.scheme == TPSchemeRoothide) roothide++;
            else if (e.scheme == TPSchemeRootful) rootful++;
        }
    } else {
        for (TPBackupItem *item in all) {
            total++;
            if (item.scheme == TPSchemeRootless) rootless++;
            else if (item.scheme == TPSchemeRoothide) roothide++;
            else if (item.scheme == TPSchemeRootful) rootful++;
        }
    }
    [self.filterControl setTitle:[NSString stringWithFormat:@"Tất cả · %lu", (unsigned long)total] forSegmentAtIndex:0];
    [self.filterControl setTitle:[NSString stringWithFormat:@"Rootless · %lu", (unsigned long)rootless] forSegmentAtIndex:1];
    [self.filterControl setTitle:[NSString stringWithFormat:@"Roothide · %lu", (unsigned long)roothide] forSegmentAtIndex:2];
    [self.filterControl setTitle:[NSString stringWithFormat:@"Rootful · %lu", (unsigned long)rootful] forSegmentAtIndex:3];
}

- (void)buildHeaderAndFooter {
    CGFloat width = self.view.bounds.size.width;
    if ([self repoMode]) {
        UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 292)];
        self.modeControl.frame = CGRectMake(16, 8, width - 32, 34);
        self.modeControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [header addSubview:self.modeControl];
        UILabel *summary = [[UILabel alloc] initWithFrame:CGRectMake(16, 46, width - 32, 32)];
        summary.numberOfLines = 2;
        summary.textAlignment = NSTextAlignmentCenter;
        summary.font = [UIFont systemFontOfSize:13];
        summary.textColor = [UIColor secondaryLabelColor];
        NSUInteger selectedRepos = [TPRepo selectedReposFrom:self.repos].count;
        summary.text = [NSString stringWithFormat:
            @"Toàn bộ repo trong Sileo: %lu repo · đã tick %lu\nXuất/kèm zip chỉ lấy repo đã tick.",
            (unsigned long)self.repos.count, (unsigned long)selectedRepos];
        [header addSubview:summary];
        UIButton *selectAllRepos = [UIButton buttonWithType:UIButtonTypeSystem];
        [selectAllRepos setTitle:@"☑ Chọn tất cả" forState:UIControlStateNormal];
        selectAllRepos.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        selectAllRepos.frame = CGRectMake(16, 80, 150, 34);
        selectAllRepos.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [selectAllRepos addTarget:self action:@selector(selectAllReposTapped)
                 forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:selectAllRepos];
        UIButton *selectNoRepos = [UIButton buttonWithType:UIButtonTypeSystem];
        [selectNoRepos setTitle:@"Bỏ chọn tất cả" forState:UIControlStateNormal];
        selectNoRepos.titleLabel.font = [UIFont systemFontOfSize:15];
        selectNoRepos.frame = CGRectMake(width - 166, 80, 150, 34);
        selectNoRepos.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [selectNoRepos addTarget:self action:@selector(selectNoReposTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:selectNoRepos];
        UILabel *formatLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 118, width - 32, 20)];
        formatLabel.text = @"Định dạng xuất";
        formatLabel.font = [UIFont boldSystemFontOfSize:14];
        [header addSubview:formatLabel];
        self.repoFormatControl.frame = CGRectMake(16, 140, width - 32, 34);
        self.repoFormatControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [header addSubview:self.repoFormatControl];
        UILabel *includeLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 182, width - 90, 34)];
        includeLabel.text = @"Kèm repo vào zip backup tweak";
        includeLabel.font = [UIFont systemFontOfSize:14];
        includeLabel.numberOfLines = 2;
        [header addSubview:includeLabel];
        self.repoIncludeSwitch.on = [TPRepo includeInBackupZip];
        self.repoIncludeSwitch.frame = CGRectMake(width - 67, 184, 51, 31);
        [header addSubview:self.repoIncludeSwitch];
        UIButton *exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [exportButton setTitle:[NSString stringWithFormat:@"Xuất %lu repo đã tick",
                                (unsigned long)selectedRepos]
                      forState:UIControlStateNormal];
        exportButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        exportButton.backgroundColor = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        [exportButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        exportButton.layer.cornerRadius = 14;
        exportButton.frame = CGRectMake(16, 228, width - 32, 44);
        exportButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [exportButton addTarget:self action:@selector(exportReposTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:exportButton];
        self.tableView.tableHeaderView = header;
        UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 72)];
        UIButton *importButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [importButton setTitle:@"Nhập repo từ file .txt / .zip" forState:UIControlStateNormal];
        importButton.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        importButton.layer.cornerRadius = 14;
        importButton.frame = CGRectMake(16, 10, width - 32, 46);
        importButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [importButton addTarget:self action:@selector(importReposTapped)
               forControlEvents:UIControlEventTouchUpInside];
        [footer addSubview:importButton];
        self.tableView.tableFooterView = footer;
        return;
    }
    BOOL restore = [self restoreMode];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, restore ? 168 : 128)];
    self.modeControl.frame = CGRectMake(16, 8, width - 32, 34);
    self.modeControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:self.modeControl];
    UILabel *summary = [[UILabel alloc] initWithFrame:CGRectMake(16, 46, width - 32, 32)];
    summary.numberOfLines = 2;
    summary.textAlignment = NSTextAlignmentCenter;
    summary.font = [UIFont systemFontOfSize:13];
    summary.textColor = [UIColor secondaryLabelColor];
    if (restore) {
        NSUInteger done = 0;
        for (TPRestoreEntry *e in self.restoreEntries) if (e.installedDone) done++;
        summary.text = [NSString stringWithFormat:
            @"Toàn bộ đồ đã backup nằm sẵn ở đây — tick rồi Restore, khỏi đi tìm file.\nĐã chọn %lu · đã cài đủ %lu · còn %lu",
            (unsigned long)self.selectedEntryKeys.count, (unsigned long)done,
            (unsigned long)(self.restoreEntries.count > done ? self.restoreEntries.count - done : 0)];
    } else {
        summary.text = [NSString stringWithFormat:@"Tổng cộng: %lu bản backup • %@",
            (unsigned long)self.allItems.count,
            TPSizeString([TPBackupManager totalSizeOfItems:self.allItems])];
    }
    [header addSubview:summary];
    self.filterControl.frame = CGRectMake(16, 82, width - 32, 32);
    self.filterControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:self.filterControl];
    if (restore) {
        UIButton *selectAll = [UIButton buttonWithType:UIButtonTypeSystem];
        [selectAll setTitle:@"☑ Chọn tất cả" forState:UIControlStateNormal];
        selectAll.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        selectAll.frame = CGRectMake(16, 120, 150, 36);
        selectAll.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [selectAll addTarget:self action:@selector(selectAllEntries) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:selectAll];
        UIButton *selectNone = [UIButton buttonWithType:UIButtonTypeSystem];
        [selectNone setTitle:@"Bỏ chọn tất cả" forState:UIControlStateNormal];
        selectNone.titleLabel.font = [UIFont systemFontOfSize:15];
        selectNone.frame = CGRectMake(width - 166, 120, 150, 36);
        selectNone.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        [selectNone addTarget:self action:@selector(selectNoneEntries) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:selectNone];
    }
    self.tableView.tableHeaderView = header;
    if (restore) {
        UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 186)];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        NSUInteger selected = self.selectedEntryKeys.count;
        [button setTitle:selected > 0
            ? [NSString stringWithFormat:@"Restore %lu mục đã chọn", (unsigned long)selected]
            : @"Tick chọn mục rồi bấm Restore" forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont boldSystemFontOfSize:17];
        button.backgroundColor = selected > 0
            ? [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0]
            : [UIColor systemGray3Color];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.layer.cornerRadius = 16;
        button.frame = CGRectMake(16, 10, width - 32, 52);
        button.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [button addTarget:self action:@selector(restoreSelectedEntries) forControlEvents:UIControlEventTouchUpInside];
        [footer addSubview:button];
        UIButton *deleteSelected = [UIButton buttonWithType:UIButtonTypeSystem];
        [deleteSelected setTitle:selected > 0
            ? [NSString stringWithFormat:@"Xoá %lu mục đã tick", (unsigned long)selected]
            : @"Xoá các mục đã tick" forState:UIControlStateNormal];
        deleteSelected.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [deleteSelected setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        deleteSelected.frame = CGRectMake(16, 66, width - 32, 36);
        deleteSelected.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [deleteSelected addTarget:self action:@selector(deleteSelectedEntriesTapped)
                 forControlEvents:UIControlEventTouchUpInside];
        [footer addSubview:deleteSelected];
        UIButton *deleteAll = [UIButton buttonWithType:UIButtonTypeSystem];
        [deleteAll setTitle:@"Xoá tất cả backup" forState:UIControlStateNormal];
        deleteAll.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [deleteAll setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        deleteAll.frame = CGRectMake(16, 104, width - 32, 36);
        deleteAll.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [deleteAll addTarget:self action:@selector(deleteAllBackupsTapped)
            forControlEvents:UIControlEventTouchUpInside];
        [footer addSubview:deleteAll];
        UILabel *note = [[UILabel alloc] initWithFrame:CGRectMake(16, 144, width - 32, 20)];
        note.text = [NSString stringWithFormat:@"Máy này: %@ · gói khác dạng chỉ convert khi restore trên máy này · file gốc không bị sửa",
                     [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]]];
        note.font = [UIFont systemFontOfSize:12];
        note.textAlignment = NSTextAlignmentCenter;
        note.textColor = [UIColor secondaryLabelColor];
        [footer addSubview:note];
        self.tableView.tableFooterView = footer;
    } else {
        UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 72)];
        UIButton *deleteAll = [UIButton buttonWithType:UIButtonTypeSystem];
        [deleteAll setTitle:@"Xoá tất cả backup" forState:UIControlStateNormal];
        deleteAll.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        [deleteAll setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        deleteAll.frame = CGRectMake(16, 10, width - 32, 46);
        deleteAll.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [deleteAll addTarget:self action:@selector(deleteAllBackupsTapped)
            forControlEvents:UIControlEventTouchUpInside];
        [footer addSubview:deleteAll];
        self.tableView.tableFooterView = footer;
    }
}

- (void)deleteAllBackupsTapped {
    NSDictionary *stats = [TPBackupManager backupStoreStats];
    NSUInteger entries = [stats[@"entries"] unsignedIntegerValue];
    if (entries == 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Kho đã trống"
            message:@"Chưa có bản backup nào để xoá."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSString *message = [NSString stringWithFormat:
        @"Xoá toàn bộ %lu đợt backup và %lu file nén/.deb lẻ (%@) trong kho?\n\n"
        @"Chỉ xoá file backup trong thư mục kho. Không gỡ tweak khỏi máy, "
        @"không xoá cache hay cài đặt của TweakPacker. Xoá xong không khôi phục được.",
        (unsigned long)[stats[@"sessions"] unsignedIntegerValue],
        (unsigned long)[stats[@"files"] unsignedIntegerValue],
        TPSizeString([stats[@"bytes"] unsignedLongLongValue])];
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:@"Xoá tất cả backup" message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá tất cả"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSString *errorMessage = nil;
        NSInteger deleted = [TPBackupManager deleteAllBackups:&errorMessage];
        [weakSelf.selectedEntryKeys removeAllObjects];
        [weakSelf reload];
        UIAlertController *done = [UIAlertController
            alertControllerWithTitle:deleted >= 0 ? @"Đã xoá xong" : @"Xoá chưa xong"
            message:deleted >= 0
                ? [NSString stringWithFormat:@"Đã xoá %ld mục backup. Kho trống, anh backup lại từ đầu được rồi.", (long)deleted]
                : (errorMessage ?: @"Lỗi không rõ")
            preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [weakSelf presentViewController:done animated:YES completion:nil];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)deleteSelectedEntriesTapped {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (TPRestoreEntry *entry in self.allRestoreEntries) {
        if ([self.selectedEntryKeys containsObject:entry.key] && entry.path.length > 0) {
            [paths addObject:entry.path];
            [names addObject:entry.name ?: entry.path.lastPathComponent];
        }
    }
    if (paths.count == 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Chưa tick mục nào"
            message:@"Tick ô vuông ở đầu hàng những mục muốn xoá, hoặc bấm Chọn tất cả."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSString *message = [NSString stringWithFormat:
        @"Xoá %lu mục đã tick (%@)?\n\nChỉ xoá file backup trong kho, "
        @"không gỡ tweak khỏi máy. Xoá xong không khôi phục được.",
        (unsigned long)paths.count, [names componentsJoinedByString:@", "]];
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:@"Xoá các mục đã tick" message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSString *errorMessage = nil;
        NSInteger deleted = [TPBackupManager deleteBackupPaths:paths error:&errorMessage];
        [weakSelf.selectedEntryKeys removeAllObjects];
        [weakSelf reload];
        if (deleted < 0) {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Xoá chưa xong"
                message:errorMessage ?: @"Lỗi không rõ"
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)deleteRestoreEntry:(TPRestoreEntry *)entry {
    if (!entry || entry.path.length == 0) return;
    NSString *message = [NSString stringWithFormat:
        @"Xoá mục backup %@ (%@, %lu tweak)?\n\nChỉ xoá file backup trong kho, "
        @"không gỡ tweak khỏi máy. Xoá xong không khôi phục được.",
        entry.name ?: entry.path.lastPathComponent, entry.typeLabel ?: @"",
        (unsigned long)entry.tweakCount];
    UIAlertController *confirm = [UIAlertController
        alertControllerWithTitle:@"Xoá mục backup" message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSString *errorMessage = nil;
        NSInteger deleted = [TPBackupManager deleteBackupPaths:@[entry.path] error:&errorMessage];
        [weakSelf.selectedEntryKeys removeObject:entry.key];
        [weakSelf reload];
        if (deleted < 0) {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Xoá chưa xong"
                message:errorMessage ?: @"Lỗi không rõ"
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:alert animated:YES completion:nil];
        }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)selectAllEntries {
    for (TPRestoreEntry *entry in self.restoreEntries) [self.selectedEntryKeys addObject:entry.key];
    [self buildHeaderAndFooter];
    [self.tableView reloadData];
}

- (void)selectNoneEntries {
    [self.selectedEntryKeys removeAllObjects];
    [self buildHeaderAndFooter];
    [self.tableView reloadData];
}

- (void)restoreSelectedEntries {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (TPRestoreEntry *entry in self.allRestoreEntries) {
        if ([self.selectedEntryKeys containsObject:entry.key] && entry.path.length > 0) {
            [paths addObject:entry.path];
            TPLog(@"Kho restore: chon %@ (%@, dang %@) -> %@",
                  entry.name, entry.typeLabel,
                  [TPSchemeUtil nameForScheme:entry.scheme], entry.path);
        }
    }
    if (paths.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Chưa tick mục nào"
            message:@"Tick ô vuông ở đầu hàng những mục muốn restore, hoặc bấm Chọn tất cả."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    TPImportViewController *vc = [[TPImportViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc importPaths:[paths copy]];
}

- (NSArray<TPBackupItem *> *)itemsForSection:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)self.sections.count) return @[];
    return self.sections[(NSUInteger)section] ?: @[];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if ([self repoMode]) return [self visibleRepos].count > 0 ? 1 : 0;
    if ([self restoreMode]) return self.restoreEntries.count > 0 ? 1 : 0;
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self repoMode]) {
        NSUInteger count = [self visibleRepos].count;
        if (count <= 5) return (NSInteger)count;
        return self.repoExpanded ? (NSInteger)count + 1 : 6;
    }
    if ([self restoreMode]) {
        NSUInteger count = self.restoreEntries.count;
        if (count <= 5) return (NSInteger)count;
        return self.restoreExpanded ? (NSInteger)count + 1 : 6;
    }
    NSUInteger count = [self itemsForSection:section].count;
    if (count <= 5) return (NSInteger)count;
    return [self.expandedSections containsObject:@(section)] ? (NSInteger)count + 1 : 6;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self repoMode]) {
        return [NSString stringWithFormat:@"Repo Sileo • %lu · đã tick %lu",
                (unsigned long)[self visibleRepos].count,
                (unsigned long)[TPRepo selectedReposFrom:self.repos].count];
    }
    if ([self restoreMode]) {
        return [NSString stringWithFormat:@"Kho restore • %lu mục", (unsigned long)self.restoreEntries.count];
    }
    NSArray<TPBackupItem *> *items = [self itemsForSection:section];
    TPBackupItem *first = items.firstObject;
    if (!first) return nil;
    unsigned long long size = [TPBackupManager totalSizeOfItems:items];
    BOOL isNewest = self.newestSectionKey.length > 0 &&
        [[self sectionKeyForItem:first] isEqualToString:self.newestSectionKey];
    NSString *newestMark = isNewest ? @"Mới • " : @"";
    if (first.legacy) {
        return [NSString stringWithFormat:@"%@Bản lẻ • %lu bản • %@",
                newestMark, (unsigned long)items.count, TPSizeString(size)];
    }
    // Dot nam o dich tuy chon thi ghi them ten thu muc dich de biet no o dau.
    NSString *locationMark = @"";
    if (first.sessionRoot.length > 0 &&
        ![[first.sessionRoot stringByStandardizingPath]
            isEqualToString:[[TPBackupManager backupRoot] stringByStandardizingPath]]) {
        locationMark = [NSString stringWithFormat:@" • 📁 %@",
                        first.sessionRoot.lastPathComponent ?: @""];
    }
    return [NSString stringWithFormat:@"%@%@ • %@ • %lu bản • %@%@",
            newestMark, first.sessionName, TPDateTimeString(first.date),
            (unsigned long)items.count, TPSizeString(size), locationMark];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"BackupCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    for (UIView *sub in [cell.contentView.subviews copy]) {
        if (sub.tag == 777) [sub removeFromSuperview];
    }
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.numberOfLines = 0;
    cell.alpha = 1.0;
    cell.indentationLevel = 0;

    if ([self repoMode]) {
        NSArray<NSDictionary<NSString *, NSString *> *> *repos = [self visibleRepos];
        NSUInteger count = repos.count;
        if (count > 5 && indexPath.row == (self.repoExpanded ? (NSInteger)count : 5)) {
            cell.textLabel.text = self.repoExpanded
                ? @"Thu gọn danh sách ▲"
                : [NSString stringWithFormat:@"Còn %lu repo nữa ở dưới — bấm để xổ xuống xem ▼",
                   (unsigned long)(count - 5)];
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.detailTextLabel.text = nil;
            cell.accessoryView = nil;
            return cell;
        }
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) {
            cell.textLabel.text = nil; cell.detailTextLabel.text = nil; cell.accessoryView = nil;
            return cell;
        }
        NSDictionary<NSString *, NSString *> *repo = repos[(NSUInteger)indexPath.row];
        BOOL selected = [TPRepo isRepoSelected:repo];
        UIButton *tick = [UIButton buttonWithType:UIButtonTypeCustom];
        tick.tag = 777;
        tick.frame = CGRectMake(14, 14, 30, 30);
        tick.layer.cornerRadius = 9;
        tick.layer.borderWidth = 2;
        UIColor *green = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        tick.backgroundColor = selected ? green : [UIColor clearColor];
        tick.layer.borderColor = (selected ? green : [UIColor systemGray2Color]).CGColor;
        [tick setTitle:selected ? @"✓" : @"" forState:UIControlStateNormal];
        [tick setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        tick.titleLabel.font = [UIFont boldSystemFontOfSize:19];
        tick.userInteractionEnabled = NO;
        [cell.contentView addSubview:tick];
        cell.indentationLevel = 3;
        cell.indentationWidth = 16;
        cell.textLabel.text = repo[@"name"];
        cell.detailTextLabel.text = repo[@"url"];
        cell.accessoryView = nil;
        cell.alpha = selected ? 1.0 : 0.55;
        return cell;
    }
    if ([self restoreMode]) {
        NSUInteger count = self.restoreEntries.count;
        if (count > 5 && indexPath.row == (self.restoreExpanded ? (NSInteger)count : 5)) {
            cell.textLabel.text = self.restoreExpanded
                ? @"Thu gọn danh sách ▲"
                : [NSString stringWithFormat:@"Còn %lu mục nữa ở dưới — bấm để xổ xuống xem ▼",
                   (unsigned long)(count - 5)];
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.detailTextLabel.text = nil;
            cell.accessoryView = nil;
            return cell;
        }
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) {
            cell.textLabel.text = nil; cell.detailTextLabel.text = nil; cell.accessoryView = nil;
            return cell;
        }
        TPRestoreEntry *entry = self.restoreEntries[(NSUInteger)indexPath.row];
        BOOL selected = [self.selectedEntryKeys containsObject:entry.key];
        UIButton *tick = [UIButton buttonWithType:UIButtonTypeCustom];
        tick.tag = 777;
        tick.frame = CGRectMake(14, 14, 30, 30);
        tick.layer.cornerRadius = 9;
        tick.layer.borderWidth = 2;
        UIColor *green = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
        tick.backgroundColor = selected ? green : [UIColor clearColor];
        tick.layer.borderColor = (selected ? green : [UIColor systemGray2Color]).CGColor;
        [tick setTitle:selected ? @"✓" : @"" forState:UIControlStateNormal];
        [tick setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        tick.titleLabel.font = [UIFont boldSystemFontOfSize:19];
        tick.userInteractionEnabled = NO;
        [cell.contentView addSubview:tick];
        cell.indentationLevel = 3;
        cell.indentationWidth = 16;
        NSString *icon = [entry.typeLabel isEqualToString:@"Thư mục đợt"] ? @"🗂️"
            : [entry.typeLabel isEqualToString:@"File nén"] ? @"🗜️" : @"📦";
        cell.textLabel.text = [NSString stringWithFormat:@"%@%@ %@",
                               entry.isNewest ? @"Mới • " : @"", icon, entry.name ?: @""];
        NSMutableString *detail = [NSMutableString stringWithFormat:@"%@ · %lu tweak · %@",
            entry.typeLabel, (unsigned long)entry.tweakCount,
            entry.hasPrefs ? @"có prefs" : @"chưa rõ prefs"];
        if (entry.date) [detail appendFormat:@" · %@", TPDateTimeString(entry.date)];
        if (entry.checkColor == 0) [detail appendString:@" · ● Xanh"];
        else if (entry.checkColor == 2) [detail appendString:@" · ● Đỏ"];
        else if (entry.checkColor == 1) [detail appendString:@" · ● Vàng"];
        if (entry.installedDone) [detail appendString:@" · Đã cài đủ"];
        TPScheme device = [TPSchemeUtil deviceScheme];
        if (entry.scheme != TPSchemeUnknown && entry.scheme != device) {
            // Ghi ro goi dang gi + may nay dang gi; convert chi xay ra neu
            // restore TREN MAY NAY, khong phai goi bi convert nguoc san.
            [detail appendFormat:@"\nGói dạng %@ · máy này %@ — đã đúng dạng %@, đem qua máy %@ cài thẳng; chỉ khi restore trên máy này mới tự convert sang %@",
             [TPSchemeUtil nameForScheme:entry.scheme],
             [TPSchemeUtil nameForScheme:device],
             [TPSchemeUtil nameForScheme:entry.scheme],
             [TPSchemeUtil nameForScheme:entry.scheme],
             [TPSchemeUtil nameForScheme:device]];
        } else if (entry.scheme == device) {
            [detail appendFormat:@"\nGói dạng %@ · máy này %@ — đúng dạng máy này, giữ nguyên, không convert",
             [TPSchemeUtil nameForScheme:entry.scheme],
             [TPSchemeUtil nameForScheme:device]];
        } else {
            [detail appendFormat:@"\nGói chưa rõ dạng · máy này %@",
             [TPSchemeUtil nameForScheme:device]];
        }
        cell.detailTextLabel.text = [detail copy];
        cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:entry.scheme trailingSymbol:nil];
        if (entry.installedDone && !selected) cell.alpha = 0.55;
        return cell;
    }

    NSArray<TPBackupItem *> *sectionItems = [self itemsForSection:indexPath.section];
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
        return cell;
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)sectionItems.count) {
        cell.textLabel.text = nil; cell.detailTextLabel.text = nil; cell.accessoryView = nil;
        return cell;
    }
    TPBackupItem *item = sectionItems[(NSUInteger)indexPath.row];
    cell.textLabel.text = item.displayName;
    NSMutableString *detail = [NSMutableString stringWithFormat:@"%@  •  %@",
        item.version, TPSizeString(item.debSize)];
    [detail appendString:item.hasPrefs ? @"  •  có prefs" : @"  •  thiếu prefs"];
    if (item.archivePath.length > 0) [detail appendString:@"  •  zip"];
    if (item.checkPercent >= 0) {
        NSString *colorMark = item.checkColor == 0 ? @"● Xanh" : (item.checkColor == 2 ? @"● Đỏ" : @"● Vàng");
        [detail appendFormat:@"  •  %@ %ld%%", colorMark, (long)item.checkPercent];
    } else if (!item.legacy) {
        [detail appendString:item.integrityOK ? @"  •  ✓ đủ file" : @"  •  ⚠ thiếu file"];
    }
    if (!item.integrityOK && item.integrityNote.length > 0) {
        [detail appendFormat:@"\n%@", item.integrityNote];
    }
    cell.detailTextLabel.text = [detail copy];
    cell.accessoryView = [TPSchemeUtil accessoryViewForScheme:item.scheme trailingSymbol:@"›"];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self repoMode]) {
        NSArray<NSDictionary<NSString *, NSString *> *> *repos = [self visibleRepos];
        NSUInteger count = repos.count;
        if (count > 5 && indexPath.row == (self.repoExpanded ? (NSInteger)count : 5)) {
            self.repoExpanded = !self.repoExpanded;
            [tableView reloadData];
            return;
        }
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) return;
        NSDictionary<NSString *, NSString *> *repo = repos[(NSUInteger)indexPath.row];
        [TPRepo setRepo:repo selected:![TPRepo isRepoSelected:repo]];
        [self buildHeaderAndFooter];
        [tableView reloadRowsAtIndexPaths:@[indexPath]
                         withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    if ([self restoreMode]) {
        NSUInteger count = self.restoreEntries.count;
        if (count > 5 && indexPath.row == (self.restoreExpanded ? (NSInteger)count : 5)) {
            self.restoreExpanded = !self.restoreExpanded;
            [tableView reloadData];
            return;
        }
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) return;
        TPRestoreEntry *entry = self.restoreEntries[(NSUInteger)indexPath.row];
        if ([self.selectedEntryKeys containsObject:entry.key]) {
            [self.selectedEntryKeys removeObject:entry.key];
        } else {
            [self.selectedEntryKeys addObject:entry.key];
        }
        [self buildHeaderAndFooter];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    NSArray<TPBackupItem *> *sectionItems = [self itemsForSection:indexPath.section];
    BOOL expanded = [self.expandedSections containsObject:@(indexPath.section)];
    if (sectionItems.count > 5 &&
        indexPath.row == (expanded ? (NSInteger)sectionItems.count : 5)) {
        if (expanded) [self.expandedSections removeObject:@(indexPath.section)];
        else [self.expandedSections addObject:@(indexPath.section)];
        [tableView reloadData];
        return;
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)sectionItems.count) return;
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

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self repoMode]) return nil;
    if ([self restoreMode]) {
        NSUInteger count = self.restoreEntries.count;
        if (count > 5 && indexPath.row == (self.restoreExpanded ? (NSInteger)count : 5)) return nil;
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) return nil;
        TPRestoreEntry *entry = self.restoreEntries[(NSUInteger)indexPath.row];
        UIContextualAction *deleteEntry = [UIContextualAction
            contextualActionWithStyle:UIContextualActionStyleDestructive
            title:@"Xoá" handler:^(UIContextualAction *action, UIView *sourceView,
                                   void (^completion)(BOOL)) {
            [self deleteRestoreEntry:entry];
            completion(YES);
        }];
        return [UISwipeActionsConfiguration configurationWithActions:@[deleteEntry]];
    }
    NSArray<TPBackupItem *> *sectionItems = [self itemsForSection:indexPath.section];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)sectionItems.count) return nil;
    TPBackupItem *item = sectionItems[(NSUInteger)indexPath.row];
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Xoá" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Xoá bản backup"
            message:[NSString stringWithFormat:@"Xoá bản backup %@ %@? File .deb và prefs kèm theo sẽ bị xoá hẳn.",
                     item.displayName, item.version]
            preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel
            handler:^(UIAlertAction *a) { completion(NO); }]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive
            handler:^(UIAlertAction *a) {
                NSString *errorMessage = nil;
                [TPBackupManager deleteItem:item error:&errorMessage];
                [self reload];
                completion(YES);
            }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }];
    UIContextualAction *rename = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Đổi tên đợt" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Đổi tên thư mục đợt backup"
            message:item.sessionName preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.text = item.sessionName;
            textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel
            handler:^(UIAlertAction *a) { completion(NO); }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *a) {
                [TPBackupManager renameSession:item.sessionName
                                        toName:alert.textFields.firstObject.text ?: @""];
                [self reload];
                completion(YES);
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
    rename.backgroundColor = [UIColor systemBlueColor];
    UIContextualAction *zip = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Nén zip" handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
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
