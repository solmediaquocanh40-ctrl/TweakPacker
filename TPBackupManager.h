#import <Foundation/Foundation.h>
#import "TPScheme.h"

@class TPPackage;

// Một bản backup của một tweak trong kho.
@interface TPBackupItem : NSObject

@property (nonatomic, copy) NSString *sessionName;   // tên thư mục đợt backup; "" nếu là bản lẻ từ 1.0.0
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSString *packageID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *debPath;
@property (nonatomic, assign) unsigned long long debSize;
// Các file prefs đã backup theo: [{label, file, source}] — file nằm cùng thư mục với .deb,
// source là đường dẫn gốc tuyệt đối để restore trả về đúng chỗ (manifest 1.1.0 cũ dùng khoá "domain").
@property (nonatomic, copy) NSArray<NSDictionary *> *prefsBackups;
// Danh sách file trong .deb: [{path, size, type}] — path dạng debPath.
@property (nonatomic, copy) NSArray<NSDictionary *> *fileList;
@property (nonatomic, copy) NSString *dependsRaw;
@property (nonatomic, copy) NSString *conflictsRaw;
@property (nonatomic, copy) NSString *originSourceName; // nguồn repo lúc backup
@property (nonatomic, copy) NSString *originSourceURL;
@property (nonatomic, copy) NSArray<NSString *> *scriptNames;
@property (nonatomic, assign) BOOL integrityOK;
@property (nonatomic, copy) NSString *integrityNote;
@property (nonatomic, assign) BOOL legacy;           // bản lẻ do 1.0.0 xuất, không có manifest
@property (nonatomic, assign) TPScheme scheme;       // dạng máy của gói trong bản backup
@property (nonatomic, assign) NSInteger checkPercent; // -1 = chưa kiểm tra
@property (nonatomic, assign) NSInteger checkColor;   // 0 xanh, 1 vàng, 2 đỏ
@property (nonatomic, copy) NSString *archivePath;    // file .zip chứa đợt này, nếu có
@property (nonatomic, copy) NSArray<NSDictionary *> *dataBackups; // dữ liệu ngoài prefs
@property (nonatomic, copy) NSArray<NSDictionary *> *prefsCandidates; // ứng viên prefs chưa kèm (duyệt chung cả đợt)
@property (nonatomic, copy) NSArray<NSString *> *convertWarnings;
@property (nonatomic, copy) NSString *sessionRoot;    // thư mục cha chứa đợt backup

@property (nonatomic, readonly) BOOL hasPrefs;
@property (nonatomic, readonly) NSUInteger fileCount; // chỉ tính file + symlink
- (NSString *)sessionDirectory;

@end

// Tuỳ chọn một đợt backup (bảng chọn trước khi backup).
@interface TPBackupOptions : NSObject
@property (nonatomic, assign) TPScheme scheme;       // Unknown = giữ nguyên dạng máy
@property (nonatomic, copy) NSString *saveRoot;      // thư mục lưu, mặc định backupRoot
@property (nonatomic, copy) NSString *sessionName;   // tên thư mục đợt; rỗng = mặc định ngày giờ
@property (nonatomic, assign) BOOL zipFormat;        // YES = gói cả đợt thành 1 file .zip
@property (nonatomic, copy) NSString *zipPassword;   // rỗng = không mật khẩu
@property (nonatomic, assign) BOOL includePrefs;
@property (nonatomic, assign) BOOL includeData;
@property (nonatomic, assign) BOOL includeRepo;      // kem file repo Sileo vao zip backup
+ (instancetype)defaultOptions;
@end

@interface TPBackupManager : NSObject

// Thư mục gốc chứa mọi bản backup (= thư mục xuất file của TPDebBuilder).
+ (NSString *)backupRoot;
// Chuẩn hoá đường dẫn nguồn (prefs/dữ liệu) về dạng trung tính tương đối
// theo dạng máy: bóc tiền tố jbroot canonical (private/preboot/.../procursus/,
// .jbroot-XXXX/, /var/jb/), /private/var/mobile -> var/mobile/...;
// var/mobile/... giữ nguyên. Dùng chung cho nhúng vào .deb và tab Kiểm tra
// để hai nơi luôn khớp nhau.
+ (NSString *)normalizedNeutralPathForSourcePath:(NSString *)path;
// Đường dẫn nhúng vào .deb cho một file prefs/dữ liệu theo dạng đích
// (rootless thêm var/jb/, var/mobile/... giữ nguyên mọi dạng).
+ (NSString *)embedPathForSourcePath:(NSString *)path scheme:(TPScheme)scheme;
// YES nếu đường dẫn còn chứa dấu vết jbroot canonical của máy nguồn
// (preboot/, /procursus/, .jbroot-, private/...) — không bao giờ được
// xuất hiện trong .deb.
+ (BOOL)pathContainsCanonicalJbrootMarker:(NSString *)path;
// Tạo thư mục cho một đợt backup mới: Backup-yyyyMMdd-HHmmss, trùng thì thêm -2, -3...
+ (NSString *)createSessionDirectory;
// Tên thư mục đợt mặc định theo ngày giờ (hiện sẵn trong bảng chọn).
+ (NSString *)defaultSessionName;
// Tạo thư mục đợt với tên tuỳ chọn trong thư mục lưu tuỳ chọn; trùng tên thêm -2.
+ (NSString *)createSessionDirectoryWithName:(NSString *)name inRoot:(NSString *)root;
// Dung lượng trống tại thư mục (byte), 0 nếu không đọc được.
+ (unsigned long long)freeSpaceAtPath:(NSString *)path;
// Nén một thư mục đợt thành .zip; trả đường dẫn zip.
+ (NSString *)zipSessionAtPath:(NSString *)sessionDirectory
                      password:(NSString *)password
                         error:(NSString **)errorMessage;
// Đổi tên thư mục đợt backup trong kho; trả tên mới hoặc nil nếu lỗi.
+ (NSString *)renameSession:(NSString *)oldName toName:(NSString *)newName;
// Quét các bản backup trong một thư mục bất kỳ (import thư mục).
+ (NSArray<TPBackupItem *> *)itemsInDirectory:(NSString *)directory;

// Backup 1 gói vào thư mục đợt: đóng .deb + chép prefs + tự kiểm tra toàn vẹn + ghi manifest.
// progress nhận (mô tả bước, tỉ lệ 0..1) — có thể nil.
+ (TPBackupItem *)backupPackage:(TPPackage *)package
                    intoSession:(NSString *)sessionDirectory
                       progress:(void (^)(NSString *step, float fraction))progress
                          error:(NSString **)errorMessage;
// Backup theo tuỳ chọn đầy đủ (scheme/convert, prefs nhúng, dữ liệu, kiểm tra tự động).
+ (TPBackupItem *)backupPackage:(TPPackage *)package
                    intoSession:(NSString *)sessionDirectory
                        options:(TPBackupOptions *)options
                       progress:(void (^)(NSString *step, float fraction))progress
                          error:(NSString **)errorMessage;

// Quét toàn bộ kho, mới nhất xếp trước. Gồm cả bản lẻ .deb của 1.0.0 (legacy).
+ (NSArray<TPBackupItem *> *)allItems;
+ (BOOL)deleteItem:(TPBackupItem *)item error:(NSString **)errorMessage;
// Thong ke kho de xac nhan truoc khi xoa het: {sessions, files, bytes}
+ (NSDictionary *)backupStoreStats;
// Xoa TOAN BO file backup trong thu muc kho (dot thu muc, zip/tar, .deb le).
// Chi xoa file backup trong kho; khong go tweak, khong xoa cache/cai dat,
// giu history.json va file khac. Tra so muc da xoa, -1 neu loi.
+ (NSInteger)deleteAllBackups:(NSString **)errorMessage;
// Xoa cac duong dan backup cu the (muc da tick o Kho restore), chi trong kho.
+ (NSInteger)deleteBackupPaths:(NSArray<NSString *> *)paths error:(NSString **)errorMessage;
+ (unsigned long long)totalSizeOfItems:(NSArray<TPBackupItem *> *)items;

// Nhật ký hoạt động trong app.
+ (void)recordHistoryAction:(NSString *)action packageID:(NSString *)packageID ok:(BOOL)ok detail:(NSString *)detail;
+ (NSArray<NSDictionary *> *)historyEntries; // mới nhất trước

// So sánh 2 bản backup: {added: [path], removed: [path], changed: [{path, sizeA, sizeB}]}
+ (NSDictionary *)compareItem:(TPBackupItem *)a withItem:(TPBackupItem *)b;

@end
