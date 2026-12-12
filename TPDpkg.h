#import <Foundation/Foundation.h>

@interface TPPackage : NSObject

@property (nonatomic, copy) NSString *packageID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *architecture;
@property (nonatomic, copy) NSString *section;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *dependsRaw;
@property (nonatomic, copy) NSString *conflictsRaw;
@property (nonatomic, copy) NSString *shortDescription;
@property (nonatomic, copy) NSString *iconField; // trường Icon: trong dpkg status (nếu có)
// Nguyên văn stanza trong dpkg status, đã bỏ trường Status và Conffiles — dùng làm file control khi đóng lại .deb.
@property (nonatomic, copy) NSString *controlText;
// Các đường dẫn file gói đã đăng ký khi cài (nguyên văn trong dpkg info/<id>.list).
@property (nonatomic, copy) NSArray<NSString *> *listedPaths;
@property (nonatomic, assign) BOOL isTweak;
@property (nonatomic, assign) unsigned long long totalSize;
@property (nonatomic, assign) NSUInteger fileCount;
@property (nonatomic, assign) BOOL sizeComputed; // dung lượng tính lười ở nền

@end

@interface TPDpkg : NSObject

// "" trên máy rootful, "/var/jb" trên máy rootless/roothide.
+ (NSString *)jbPrefix;
+ (NSString *)dpkgInfoDirectory;
+ (NSArray<TPPackage *> *)installedPackages;
// Tính dung lượng thật (lstat mọi file) — gọi ở nền/on-demand, không lúc mở app.
+ (void)computeSizeForPackage:(TPPackage *)package;
// Cache khởi động (danh sách gói + icon), trần cứng ~20MB.
+ (unsigned long long)startupCacheSizeBytes;
+ (void)pruneStartupCacheIfNeeded;
+ (void)clearStartupCache;
+ (void)purgeLegacyIconCacheOnce;
+ (NSString *)iconCacheDirectory;
// Kiểm tra tồn tại bằng lstat — thấy cả symlink gãy.
+ (BOOL)pathExistsAt:(NSString *)path;
// Đường dẫn thật trên đĩa của một dòng trong .list (thử nguyên văn, rồi thử thêm tiền tố jb).
+ (NSString *)realPathForListedPath:(NSString *)listedPath;
// Đường dẫn ghi vào trong .deb (bỏ "/" đầu và tiền tố var/jb nếu có).
+ (NSString *)debPathForListedPath:(NSString *)listedPath;
// Thư mục chứa file thông số (prefs) của các tweak.
+ (NSString *)preferencesDirectory;
+ (NSString *)prefsFilePathForDomain:(NSString *)domain;
// Các domain prefs có thể có của gói: package ID + mọi giá trị "defaults" đọc được trong Root.plist của PreferenceBundle thuộc gói.
+ (NSArray<NSString *> *)prefsDomainsForPackage:(TPPackage *)package;
// Mọi thư mục Preferences cần dò: /var/mobile/Library/Preferences + <jbroot>/Library/Preferences.
+ (NSArray<NSString *> *)preferencesDirectories;
// File prefs TU DONG kem theo backup: CHI domain dung chinh xac (package ID,
// bundle ID, defaults khai trong PreferenceBundle), <domain>.plist va
// <domain>.*.plist, cong file ung vien anh da tick xac nhan o trang chi tiet.
// File khop manh ten gan giong KHONG tu kem nua (1.2.3 gom nham prefs tweak khac).
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)prefsFilesForPackage:(TPPackage *)package;
// Ung vien prefs khop manh ten (chua chac cua tweak nay) — chi liet ke de anh
// tick xac nhan, khong bao gio tu nhung vao .deb. Loai thung rac/thu muc backup/
// domain dung cua tweak khac.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)prefsCandidatesForPackage:(TPPackage *)package;
// Tick/bo tick xac nhan mot file ung vien cho mot goi (luu ben qua cac dot backup).
+ (BOOL)isPrefsCandidateConfirmed:(NSString *)path forPackage:(TPPackage *)package;
+ (void)setPrefsCandidate:(NSString *)path confirmed:(BOOL)confirmed forPackage:(TPPackage *)package;
// Tom tat cac noi da ra prefs o lan quet gan nhat (de hien cho nguoi dung khi khong thay).
+ (NSString *)lastPrefsSearchReport;
// Dữ liệu riêng của tweak ngoài prefs (thư mục Library/<Tên>, Application Support...).
// Trả về [{label, source}] như prefsFilesForPackage.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)dataFilesForPackage:(TPPackage *)package;
// Liệt kê thư mục: thử trực tiếp, không được thì qua helper root.
+ (NSArray<NSString *> *)listDirectoryAtPath:(NSString *)path;
// Đường dẫn file icon của gói (PreferenceLoader / bundle / app), nil nếu không có. Có cache theo package ID.
+ (NSString *)iconPathForPackage:(TPPackage *)package;
// Nguồn repo chứa gói theo danh sách apt trên máy (lists + sources.list.d).
// Trả {packageID, name, sourceName, sourceURL} hoặc nil nếu không biết nguồn.
+ (NSDictionary<NSString *, NSString *> *)sourceInfoForPackageID:(NSString *)packageID;

@end
