#import "TPSettingsViewController.h"
#import "TPTheme.h"
#import "TPBackupManager.h"
#import "TPFormat.h"
#import "TPLog.h"
#import "TPHelperClient.h"
#import "TPScheme.h"
#import "TPDpkg.h"
#import "ADLog/ADLog.h"
#import <PhotosUI/PhotosUI.h>

@interface TPSettingsViewController () <PHPickerViewControllerDelegate>
- (void)pickBackgroundImage;
- (void)shareLog;
- (void)reportError;
- (void)checkForUpdate;
@end

@implementation TPSettingsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.navigationItem.title = @"Cài đặt";
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cài đặt" image:[UIImage systemImageNamed:@"gearshape"] tag:5];
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
    [self.tableView reloadData];
}

// section 0: nền (8 chế độ + chọn ảnh + xoá ảnh) / 1: nơi lưu trữ / 2: thông tin
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        NSInteger rows = (NSInteger)[TPTheme modeNames].count + 1; // + "Chọn ảnh từ thư viện…"
        if ([TPTheme backgroundImage]) rows += 1;                  // + "Xoá ảnh nền"
        return rows;
    }
    if (section == 1) return 2;
    return 7;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Nền ứng dụng";
    if (section == 1) return @"Nơi lưu trữ";
    return @"Thông tin & gỡ lỗi";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"SettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.text = nil;
    cell.imageView.image = nil;
    NSInteger modeCount = (NSInteger)[TPTheme modeNames].count;
    if (indexPath.section == 0) {
        if (indexPath.row < modeCount) {
            cell.textLabel.text = [TPTheme modeNames][(NSUInteger)indexPath.row];
            if (indexPath.row == 7) {
                cell.detailTextLabel.text = [TPTheme backgroundImage] ? @"Đã có ảnh — bấm để dùng ảnh này làm nền" : @"Chưa chọn ảnh nào";
            }
            cell.accessoryType = ([TPTheme currentMode] == indexPath.row) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } else if (indexPath.row == modeCount) {
            cell.textLabel.text = @"Chọn ảnh từ thư viện…";
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else {
            cell.textLabel.text = @"Xoá ảnh nền";
            cell.textLabel.textColor = [UIColor systemRedColor];
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Thư mục lưu backup";
            cell.detailTextLabel.text = [TPBackupManager backupRoot];
            cell.detailTextLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            NSArray<TPBackupItem *> *items = [TPBackupManager allItems];
            cell.textLabel.text = @"Mở thư mục lưu trữ";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu bản backup • %@", (unsigned long)items.count, TPSizeString([TPBackupManager totalSizeOfItems:items])];
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"Phiên bản TweakPacker";
            cell.detailTextLabel.text = @"1.2.17";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"Dạng máy hiện tại";
            cell.detailTextLabel.text = [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]];
            cell.accessoryView = [TPSchemeUtil badgeViewForScheme:[TPSchemeUtil deviceScheme]];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"Helper root";
            cell.detailTextLabel.text = [TPHelperClient helperStatusText];
            cell.detailTextLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 3) {
            cell.textLabel.text = @"Chia sẻ log gỡ lỗi";
            cell.detailTextLabel.text = TPLogFilePath();
            cell.detailTextLabel.numberOfLines = 0;
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else if (indexPath.row == 4) {
            cell.textLabel.text = @"Báo cáo lỗi";
            cell.detailTextLabel.text = @"Gửi file log kèm thông tin máy để được kiểm tra và sửa lỗi";
            cell.detailTextLabel.numberOfLines = 0;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 5) {
            cell.textLabel.text = @"Kiểm tra cập nhật";
            cell.detailTextLabel.text = @"Kiểm tra bản mới từ AD Repo";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"Xoá cache khởi động";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                @"Cache danh sách gói + icon: %@ (trần tối đa ~20 MB). Xoá xong lần mở sau app đọc lại từ đầu, không mất backup.",
                TPSizeString([TPDpkg startupCacheSizeBytes])];
            cell.detailTextLabel.numberOfLines = 0;
            cell.textLabel.textColor = [UIColor systemRedColor];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger modeCount = (NSInteger)[TPTheme modeNames].count;
    if (indexPath.section == 0) {
        if (indexPath.row < modeCount) {
            if (indexPath.row == 7 && ![TPTheme backgroundImage]) {
                [self pickBackgroundImage];
                return;
            }
            [TPTheme setMode:indexPath.row];
            [TPTheme applyTintToAllWindows];
            [TPTheme applyToTableView:self.tableView];
            [self.tableView reloadData];
        } else if (indexPath.row == modeCount) {
            [self pickBackgroundImage];
        } else {
            [TPTheme removeBackgroundImage];
            [TPTheme applyTintToAllWindows];
            [TPTheme applyToTableView:self.tableView];
            [self.tableView reloadData];
        }
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        [TPOpenFolder presentFromViewController:self path:[TPBackupManager backupRoot] anchorView:cell];
    } else if (indexPath.section == 2 && indexPath.row == 3) {
        [self shareLog];
    } else if (indexPath.section == 2 && indexPath.row == 4) {
        [self reportError];
    } else if (indexPath.section == 2 && indexPath.row == 5) {
        [self checkForUpdate];
    } else if (indexPath.section == 2 && indexPath.row == 6) {
        UIAlertController *confirm = [UIAlertController
            alertControllerWithTitle:@"Xoá cache khởi động?"
                             message:[NSString stringWithFormat:
                                      @"Cache hiện tại %@. Chỉ xoá cache danh sách gói + icon để mở app nhanh; KHÔNG xoá backup, không gỡ tweak.",
                                      TPSizeString([TPDpkg startupCacheSizeBytes])]
                      preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Xoá cache" style:UIAlertActionStyleDestructive
                                                  handler:^(UIAlertAction *a) {
            [TPDpkg clearStartupCache];
            [self.tableView reloadData];
        }]];
        [self presentViewController:confirm animated:YES completion:nil];
    }
}

- (void)pickBackgroundImage {
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *result = results.firstObject;
    if (!result) return;
    [result.itemProvider loadObjectOfClass:[UIImage class] completionHandler:^(__kindof id<NSItemProviderReading> object, NSError *error) {
        if (![object isKindOfClass:[UIImage class]]) return;
        UIImage *image = (UIImage *)object;
        dispatch_async(dispatch_get_main_queue(), ^{
            [TPTheme saveBackgroundImage:image];
            [TPTheme setMode:7];
            [TPTheme applyTintToAllWindows];
            [TPTheme applyToTableView:self.tableView];
            [self.tableView reloadData];
        });
    }];
}

- (void)reportError {
    NSString *logText = [NSString stringWithContentsOfFile:TPLogFilePath()
                                                  encoding:NSUTF8StringEncoding error:nil];
    NSString *extra = [NSString stringWithFormat:@"Dạng máy (app nhận diện): %@ • Helper root: %@",
                       [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]],
                       [TPHelperClient helperStatusText]];
    [ADLog reportErrorWithPackage:@"com.anhdang.tweakpacker"
                          version:@"1.2.17"
                          logText:logText
                        extraInfo:extra
               fromViewController:self];
}

- (void)checkForUpdate {
    [ADLog checkForUpdatePackage:@"com.anhdang.tweakpacker"
                  currentVersion:@"1.2.17"
                         repoURL:@"https://ad-repo-vn.github.io/ad-repo/"
                           force:YES
                      completion:^(BOOL found, NSString *latestVersion) {
        if (found) return; // ADLog đã hiện hộp thoại cập nhật.
        NSString *message = latestVersion.length
            ? [NSString stringWithFormat:@"Bạn đang dùng bản mới nhất (%@).", latestVersion]
            : @"Chưa kiểm tra được (mạng hoặc repo). Thử lại sau nhé.";
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Kiểm tra cập nhật"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)shareLog {
    NSString *path = TPLogFilePath();
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Chưa có file log" message:@"File log gỡ lỗi chưa được tạo." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    TPShareSingleFile(self, path);
}

@end
