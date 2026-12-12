#import "TPBackupOptionsViewController.h"
#import "TPTheme.h"
#import "TPFormat.h"
#import "TPLog.h"
#import "TPRepo.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TPBackupOptionsViewController () <UIDocumentPickerDelegate>
@property (nonatomic, assign) NSUInteger packageCount;
@property (nonatomic, assign) unsigned long long totalSize;
@property (nonatomic, copy) void (^completion)(TPBackupOptions * _Nullable);
@property (nonatomic, strong) TPBackupOptions *options;
@property (nonatomic, strong) UISegmentedControl *schemeControl;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *pathField;
@property (nonatomic, strong) UISegmentedControl *formatControl;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic, strong) UISwitch *prefsSwitch;
@property (nonatomic, strong) UISwitch *dataSwitch;
@property (nonatomic, strong) UISwitch *repoSwitch;
- (void)startTapped;
- (void)cancelTapped;
- (void)chooseFolderTapped;
- (void)refreshFreeSpace;
@end

@implementation TPBackupOptionsViewController

- (instancetype)initWithPackageCount:(NSUInteger)packageCount
                         totalSize:(unsigned long long)totalSize
                        completion:(void (^)(TPBackupOptions * _Nullable))completion {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.packageCount = packageCount;
        self.totalSize = totalSize;
        self.completion = completion;
        self.options = [TPBackupOptions defaultOptions];
        // Nhớ đường dẫn lưu lần trước.
        NSString *remembered = [[NSUserDefaults standardUserDefaults] stringForKey:@"TPBackupSaveRoot"];
        if (remembered.length > 0) self.options.saveRoot = remembered;
        self.title = [NSString stringWithFormat:@"Backup %lu tweak", (unsigned long)packageCount];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"‹ Quay lại" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(cancelTapped)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Bắt đầu" style:UIBarButtonItemStyleDone
                                        target:self action:@selector(startTapped)];

    self.schemeControl = [[UISegmentedControl alloc] initWithItems:@[@"Giữ nguyên", @"Rootless", @"Roothide", @"Rootful"]];
    self.schemeControl.selectedSegmentIndex = 0;
    self.nameField = [[UITextField alloc] init];
    self.nameField.placeholder = [TPBackupManager defaultSessionName];
    self.nameField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.nameField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.pathField = [[UITextField alloc] init];
    self.pathField.text = self.options.saveRoot;
    self.pathField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.pathField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.pathField.font = [UIFont systemFontOfSize:13];
    self.formatControl = [[UISegmentedControl alloc] initWithItems:@[@"Thư mục", @"File nén .zip"]];
    self.formatControl.selectedSegmentIndex = 0;
    [self.formatControl addTarget:self action:@selector(refreshFreeSpace)
                 forControlEvents:UIControlEventValueChanged];
    self.passwordField = [[UITextField alloc] init];
    self.passwordField.placeholder = @"Mật khẩu zip (để trống = không đặt)";
    self.passwordField.secureTextEntry = YES;
    self.prefsSwitch = [[UISwitch alloc] init];
    self.prefsSwitch.on = YES;
    self.dataSwitch = [[UISwitch alloc] init];
    self.dataSwitch.on = YES;
    self.repoSwitch = [[UISwitch alloc] init];
    self.repoSwitch.on = [TPRepo includeInBackupZip];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
}

- (void)cancelTapped {
    [self dismissViewControllerAnimated:YES completion:^{
        if (self.completion) self.completion(nil);
    }];
}

- (void)startTapped {
    NSString *root = [self.pathField.text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (root.length == 0) root = [TPBackupManager backupRoot];
    // Kiểm tra dung lượng trống + ghi được trước khi chạy.
    [[NSFileManager defaultManager] createDirectoryAtPath:root
                              withIntermediateDirectories:YES attributes:nil error:nil];
    unsigned long long freeSpace = [TPBackupManager freeSpaceAtPath:root];
    unsigned long long needed = self.totalSize + 5 * 1024 * 1024;
    if (freeSpace > 0 && freeSpace < needed) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Không đủ dung lượng trống"
                             message:[NSString stringWithFormat:@"Cần khoảng %@ nhưng nơi lưu chỉ còn %@. Chọn thư mục khác hoặc dọn bớt.",
                                      TPSizeString(needed), TPSizeString(freeSpace)]
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSString *probe = [root stringByAppendingPathComponent:@".tp-write-test"];
    if (![@"ok" writeToFile:probe atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Không ghi được vào thư mục này"
                             message:root
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [[NSFileManager defaultManager] removeItemAtPath:probe error:nil];

    self.options.saveRoot = root;
    [[NSUserDefaults standardUserDefaults] setObject:root forKey:@"TPBackupSaveRoot"];
    self.options.sessionName = self.nameField.text ?: @"";
    switch (self.schemeControl.selectedSegmentIndex) {
        case 1: self.options.scheme = TPSchemeRootless; break;
        case 2: self.options.scheme = TPSchemeRoothide; break;
        case 3: self.options.scheme = TPSchemeRootful; break;
        default: self.options.scheme = TPSchemeUnknown; break;
    }
    self.options.zipFormat = self.formatControl.selectedSegmentIndex == 1;
    self.options.zipPassword = self.passwordField.text ?: @"";
    self.options.includePrefs = self.prefsSwitch.on;
    self.options.includeData = self.dataSwitch.on;
    self.options.includeRepo = self.repoSwitch.on;
    [TPRepo setIncludeInBackupZip:self.repoSwitch.on];
    TPBackupOptions *result = self.options;
    [self dismissViewControllerAnimated:YES completion:^{
        if (self.completion) self.completion(result);
    }];
}

- (void)chooseFolderTapped {
    UTType *folderType = [UTType typeWithIdentifier:@"public.folder"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[folderType]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    [url startAccessingSecurityScopedResource];
    self.pathField.text = url.path;
    [url stopAccessingSecurityScopedResource];
    [self.tableView reloadData];
}

- (void)refreshFreeSpace {
    [self.tableView reloadData];
}

#pragma mark - Bảng

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 1;
        case 1: return 3;
        case 2: return self.formatControl.selectedSegmentIndex == 1 ? 2 : 1;
        default: return 3;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"Dạng máy";
        case 1: return @"Nơi lưu";
        case 2: return @"Định dạng";
        default: return @"Kèm theo";
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        NSString *root = self.pathField.text.length > 0 ? self.pathField.text : [TPBackupManager backupRoot];
        NSString *name = self.nameField.text.length > 0 ? self.nameField.text : [TPBackupManager defaultSessionName];
        unsigned long long freeSpace = [TPBackupManager freeSpaceAtPath:root];
        return [NSString stringWithFormat:@"Sẽ lưu vào: %@/%@%@\nCòn trống: %@ · cần khoảng %@",
                root, name,
                self.formatControl.selectedSegmentIndex == 1 ? @".zip" : @"/",
                freeSpace > 0 ? TPSizeString(freeSpace) : @"chưa rõ",
                TPSizeString(self.totalSize)];
    }
    if (section == 0) {
        return [NSString stringWithFormat:@"Máy hiện tại: %@. Convert sang dạng khác sẽ gắn nhãn cảnh báo nếu thiếu lát arm64e hoặc còn đường dẫn cứng trong binary.",
                [TPSchemeUtil nameForScheme:[TPSchemeUtil deviceScheme]]];
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"OptionCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.text = nil;
    cell.detailTextLabel.text = nil;
    for (UIView *subview in [cell.contentView.subviews copy]) {
        if (subview != cell.textLabel && subview != cell.detailTextLabel && subview != cell.imageView) {
            [subview removeFromSuperview];
        }
    }
    UIView *control = nil;
    if (indexPath.section == 0) {
        control = self.schemeControl;
    } else if (indexPath.section == 1 && indexPath.row == 0) {
        cell.textLabel.text = @"Tên thư mục đợt backup";
        cell.detailTextLabel.text = @"Để trống = tên mặc định theo ngày giờ";
        cell.accessoryView = nil;
        control = nil;
        // Ô nhập nằm dưới nhãn: dùng accessoryView rộng.
        self.nameField.frame = CGRectMake(0, 0, 170, 32);
        self.nameField.textAlignment = NSTextAlignmentRight;
        cell.accessoryView = self.nameField;
        return cell;
    } else if (indexPath.section == 1 && indexPath.row == 1) {
        control = self.pathField;
    } else if (indexPath.section == 1 && indexPath.row == 2) {
        cell.textLabel.text = @"Chọn thư mục…";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    } else if (indexPath.section == 2 && indexPath.row == 0) {
        control = self.formatControl;
    } else if (indexPath.section == 2 && indexPath.row == 1) {
        control = self.passwordField;
    } else if (indexPath.section == 3 && indexPath.row == 0) {
        cell.textLabel.text = @"Kèm prefs (setting đã chỉnh)";
        cell.accessoryView = self.prefsSwitch;
        return cell;
    } else if (indexPath.section == 3 && indexPath.row == 1) {
        cell.textLabel.text = @"Kèm dữ liệu của tweak";
        cell.detailTextLabel.text = @"Thư mục dữ liệu riêng ngoài prefs";
        cell.accessoryView = self.dataSwitch;
        return cell;
    } else if (indexPath.section == 3 && indexPath.row == 2) {
        cell.textLabel.text = @"Kèm danh sách repo Sileo";
        cell.detailTextLabel.text = @"repos.txt + repos.json đi kèm zip backup, qua máy mới nhập một lượt";
        cell.accessoryView = self.repoSwitch;
        return cell;
    }
    if (control) {
        control.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:control];
        [NSLayoutConstraint activateConstraints:@[
            [control.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [control.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [control.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [control.heightAnchor constraintEqualToConstant:34],
        ]];
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && indexPath.row == 2) {
        [self chooseFolderTapped];
    }
}

@end
