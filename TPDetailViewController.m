#import "TPDetailViewController.h"
#import "TPDpkg.h"
#import "TPBackupManager.h"
#import "TPBackupOptionsViewController.h"
#import "TPScheme.h"
#import "TPFileListViewController.h"
#import "TPProgressHUD.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPLog.h"

@interface TPDetailViewController ()
@property (nonatomic, strong) TPPackage *package;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *foundPrefs;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *prefsCandidates;
- (NSArray<NSArray<NSString *> *> *)infoRows;
- (void)backupThisPackage;
- (void)runBackupWithOptions:(TPBackupOptions *)options;
- (void)showFileList;
- (void)searchPrefsWholeDevice;
- (void)shareBackupItem:(TPBackupItem *)item;
@end

@implementation TPDetailViewController

- (instancetype)initWithPackage:(TPPackage *)package {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _package = package;
        self.title = package.displayName;
        _foundPrefs = @[];
        _prefsCandidates = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Ra prefs o nen: lan dau dung chi muc toan may, khong chan man hinh.
    TPPackage *package = self.package;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *found = [TPDpkg prefsFilesForPackage:package];
        NSArray *candidates = [TPDpkg prefsCandidatesForPackage:package];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.foundPrefs = found;
            self.prefsCandidates = candidates;
            [self.tableView reloadData];
        });
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
}

- (NSArray<NSArray<NSString *> *> *)infoRows {
    TPPackage *pkg = self.package;
    NSString *prefsText;
    if (self.foundPrefs.count > 0) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSDictionary<NSString *, NSString *> *found in self.foundPrefs) {
            [names addObject:found[@"source"] ?: @""];
        }
        prefsText = [NSString stringWithFormat:@"Có (%lu): %@", (unsigned long)self.foundPrefs.count, [names componentsJoinedByString:@", "]];
    } else {
        prefsText = @"Không thấy file prefs (đã dò thư mục Preferences của máy + jbroot + thư mục riêng của tweak — xem log để biết các đường đã kiểm)";
    }
    return @[
        @[@"Tên", pkg.displayName ?: @""],
        @[@"Package", pkg.packageID ?: @""],
        @[@"Phiên bản", pkg.version ?: @""],
        @[@"Tác giả", pkg.author.length > 0 ? pkg.author : @"—"],
        @[@"Mục", pkg.section.length > 0 ? pkg.section : @"—"],
        @[@"Kiến trúc", pkg.architecture ?: @""],
        @[@"Dung lượng", TPSizeString(pkg.totalSize)],
        @[@"Số file", [NSString stringWithFormat:@"%lu", (unsigned long)pkg.fileCount]],
        @[@"Thông số (prefs)", prefsText],
        @[@"Phụ thuộc", pkg.dependsRaw.length > 0 ? pkg.dependsRaw : @"Không có"],
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.prefsCandidates.count > 0 ? 4 : 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return (NSInteger)[self infoRows].count;
    if (section == 1) return 1;
    if (section == 2) return 3;
    return (NSInteger)self.prefsCandidates.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Thông tin";
    if (section == 1) return @"Mô tả";
    if (section == 2) return @"Thao tác";
    return @"Prefs ứng viên — tick xác nhận mới kèm khi backup";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"DetailCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 0) {
        NSArray *infoRows = [self infoRows];
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)infoRows.count) return cell;
        NSArray<NSString *> *row = infoRows[(NSUInteger)indexPath.row];
        cell.textLabel.text = row[0];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:14];
        cell.detailTextLabel.text = row[1];
        cell.detailTextLabel.numberOfLines = 0;
    } else if (indexPath.section == 1) {
        cell.textLabel.text = self.package.shortDescription.length > 0 ? self.package.shortDescription : @"—";
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.text = nil;
    } else if (indexPath.section == 3) {
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.prefsCandidates.count) return cell;
        NSDictionary *candidate = self.prefsCandidates[(NSUInteger)indexPath.row];
        NSString *path = candidate[@"source"] ?: @"";
        BOOL confirmed = [TPDpkg isPrefsCandidateConfirmed:path forPackage:self.package];
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textLabel.text = [NSString stringWithFormat:@"%@ %@",
                               confirmed ? @"☑" : @"☐", candidate[@"label"] ?: path.lastPathComponent];
        cell.detailTextLabel.text = [NSString stringWithFormat:
            @"%@\nKhớp mảnh tên, chưa chắc của tweak này — tick xác nhận thì lần backup sau mới kèm theo.",
            path];
        cell.detailTextLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else {
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.detailTextLabel.text = nil;
        if (indexPath.row == 2) {
            cell.textLabel.text = @"Tìm prefs toàn máy";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else if (indexPath.row == 0) {
            cell.textLabel.text = @"Backup tweak này";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else {
            cell.textLabel.text = [NSString stringWithFormat:@"Xem danh sách file (%lu)", (unsigned long)self.package.listedPaths.count];
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 3) {
        if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.prefsCandidates.count) return;
        NSString *path = self.prefsCandidates[(NSUInteger)indexPath.row][@"source"] ?: @"";
        BOOL confirmed = [TPDpkg isPrefsCandidateConfirmed:path forPackage:self.package];
        [TPDpkg setPrefsCandidate:path confirmed:!confirmed forPackage:self.package];
        TPPackage *package = self.package;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSArray *found = [TPDpkg prefsFilesForPackage:package];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.foundPrefs = found;
                [self.tableView reloadData];
            });
        });
        [tableView reloadRowsAtIndexPaths:@[indexPath]
                         withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    if (indexPath.section != 2) return;
    if (indexPath.row == 0) {
        [self backupThisPackage];
    } else if (indexPath.row == 2) {
        [self searchPrefsWholeDevice];
    } else {
        [self showFileList];
    }
}

- (void)searchPrefsWholeDevice {
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang tìm prefs toàn máy…"];
    TPPackage *package = self.package;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary<NSString *, NSString *> *> *found = [TPDpkg prefsFilesForPackage:package];
        NSArray<NSDictionary<NSString *, NSString *> *> *candidates = [TPDpkg prefsCandidatesForPackage:package];
        NSString *report = [TPDpkg lastPrefsSearchReport];
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            self.foundPrefs = found;
            self.prefsCandidates = candidates;
            [self.tableView reloadData];
            NSString *message;
            if (found.count > 0) {
                NSMutableArray<NSString *> *paths = [NSMutableArray array];
                for (NSDictionary *f in found) [paths addObject:f[@"source"] ?: @""];
                message = [NSString stringWithFormat:@"Thấy %lu file prefs đúng domain:\n%@%@",
                           (unsigned long)found.count,
                           [paths componentsJoinedByString:@"\n"],
                           candidates.count > 0
                               ? [NSString stringWithFormat:@"\n\nCó %lu file ứng viên khớp mảnh tên ở mục cuối trang này — tick xác nhận nếu đúng của tweak này, app không tự kèm.",
                                  (unsigned long)candidates.count]
                               : @""];
            } else {
                message = [NSString stringWithFormat:
                    @"Không thấy file prefs nào. Đã rà: %@.\nTweak này có thể chưa từng ghi setting xuống đĩa, hoặc lưu trong bộ nhớ của app đích.",
                    report];
            }
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Tìm prefs toàn máy" message:message
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)showFileList {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSString *path in self.package.listedPaths) {
        [entries addObject:@{ @"path": path }];
    }
    TPFileListViewController *vc = [[TPFileListViewController alloc] initWithTitle:@"Danh sách file" entries:[entries copy]];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)backupThisPackage {
    TPPackage *package = self.package;
    TPBackupOptionsViewController *optionsVC =
        [[TPBackupOptionsViewController alloc] initWithPackageCount:1
                                                          totalSize:package.totalSize
                                                         completion:^(TPBackupOptions *options) {
        if (!options) return;
        [self runBackupWithOptions:options];
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:optionsVC];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)runBackupWithOptions:(TPBackupOptions *)options {
    TPPackage *package = self.package;
    TPProgressHUD *hud = [TPProgressHUD showInView:self.view title:@"Đang backup…"];
    [hud updateWithStep:package.displayName fraction:0.05f];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *session = [TPBackupManager createSessionDirectoryWithName:options.sessionName
                                                                      inRoot:options.saveRoot];
        NSString *errorMessage = nil;
        TPBackupItem *item = [TPBackupManager backupPackage:package intoSession:session options:options progress:^(NSString *step, float fraction) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [hud updateWithStep:[NSString stringWithFormat:@"%@\n%@", package.displayName, step] fraction:fraction];
            });
        } error:&errorMessage];
        NSString *zipWarning = nil;
        if (item && options.zipFormat) {
            NSString *zipError = nil;
            NSString *zipPath = [TPBackupManager zipSessionAtPath:session
                                                         password:options.zipPassword
                                                            error:&zipError];
            BOOL zipIsDirectory = NO;
            BOOL zipExists = zipPath.length > 0 &&
                [[NSFileManager defaultManager] fileExistsAtPath:zipPath
                                                     isDirectory:&zipIsDirectory] &&
                !zipIsDirectory;
            if (zipExists) {
                // Chi xoa thu muc dot khi file zip that su nam tren dia;
                // archivePath la file duy nhat con lai de chia se/mo kho.
                [[NSFileManager defaultManager] removeItemAtPath:session error:nil];
                item.archivePath = zipPath;
            } else {
                // Giu nguyen thu muc dot (khong xoa) de con ban backup dung duoc.
                zipWarning = [NSString stringWithFormat:
                    @"\nChưa nén zip được (%@) — đã giữ nguyên thư mục đợt backup.",
                    zipError ?: @"không thấy file zip sau khi nén"];
            }
        }
        if (item) {
            // Nho dich luu (ke ca dich tuy chon ngoai kho mac dinh) de Kho
            // backup quet thay dot vua backup.
            TPVaultRememberDirectory(options.saveRoot);
            if (item.archivePath.length > 0) {
                TPVaultRememberDirectory(item.archivePath.stringByDeletingLastPathComponent);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [hud dismiss];
            if (!item) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Backup chưa xong" message:errorMessage ?: @"Lỗi không rõ" preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                return;
            }
            NSMutableString *message = [NSMutableString stringWithFormat:@"Đã backup %@ %@ vào đợt %@.\nKiểm tra: %@ · %ld%% (%@)",
                item.displayName, item.version, item.sessionName, item.integrityNote,
                (long)item.checkPercent, item.checkColor == 0 ? @"xanh" : (item.checkColor == 2 ? @"đỏ" : @"vàng")];
            if (zipWarning) [message appendString:zipWarning];
            if (item.hasPrefs) {
                for (NSDictionary *prefs in item.prefsBackups) {
                    [message appendFormat:@"\nPrefs: %@", prefs[@"source"] ?: @""];
                }
            } else {
                [message appendString:@"\nPrefs: tweak chưa có file prefs trên máy (đã rà kỹ)."];
            }
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Kết quả backup" message:message preferredStyle:UIAlertControllerStyleAlert];
            UIAlertAction *share = [UIAlertAction actionWithTitle:@"Chia sẻ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [self shareBackupItem:item];
            }];
            [alert addAction:share];
            alert.preferredAction = share;
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)shareBackupItem:(TPBackupItem *)item {
    // Chia se dung MOT file that: dot zip thi file .zip (thu muc dot da bi
    // xoa sau khi nen, debPath/prefs ben trong khong con ton tai — ban cu
    // chia se chinh cac duong da chet do nen bang chia se hong), dot thu muc
    // thi file .deb trong dot. Khong kem prefs/manifest: chi can mot URL
    // thieu la ca bang chia se hong, ma prefs da nam trong zip/dot roi.
    NSString *primary = item.archivePath.length > 0 ? item.archivePath : item.debPath;
    NSString *path = primary;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    BOOL primaryExists = primary.length > 0 &&
        [fm fileExistsAtPath:primary isDirectory:&isDirectory] && !isDirectory;
    if (!primaryExists && item.archivePath.length > 0 && item.debPath.length > 0) {
        BOOL debIsDirectory = NO;
        if ([fm fileExistsAtPath:item.debPath isDirectory:&debIsDirectory] && !debIsDirectory) {
            // Zip khong con nhung thu muc dot van con (nen zip hong giua
            // chung): chia se .deb thay vi bao thieu file zip.
            path = item.debPath;
        }
    }
    // TPShareSingleFile tu kiem tra lai va bao ro duong dan neu van thieu.
    TPShareSingleFile(self, path);
}

@end
