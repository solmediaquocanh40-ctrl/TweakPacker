#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Một repo (nguồn) của Sileo/apt: {name, url}.
@interface TPRepo : NSObject

// Toàn bộ repo đang có trong Sileo trên máy này (sources.list.d/*.list/*.sources
// + sources.list dưới jbroot: rootless /var/jb, roothide jbroot, rootful /).
// Trả [{name, url}] đã chống trùng theo URL, sắp theo tên.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)currentRepos;

// Tick chọn repo để xuất/kèm zip backup. Mặc định tick tất cả;
// chỉ lưu danh sách repo anh BỎ tick, repo mới thêm sau tự được tick.
+ (BOOL)isRepoSelected:(NSDictionary<NSString *, NSString *> *)repo;
+ (void)setRepo:(NSDictionary<NSString *, NSString *> *)repo selected:(BOOL)selected;
+ (void)selectAllRepos;
+ (void)deselectAllRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)selectedReposFrom:
    (NSArray<NSDictionary<NSString *, NSString *> *> *)repos;
// Repo đã tick trong toàn bộ repo Sileo hiện tại.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)selectedCurrentRepos;

// Công tắc kèm file repo vào zip backup tweak (mặc định BẬT, nhớ lựa chọn).
+ (BOOL)includeInBackupZip;
+ (void)setIncludeInBackupZip:(BOOL)include;

// Nội dung danh sách .txt: mỗi dòng "Tên | https://...".
+ (NSString *)exportTextForRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos;
// Xuất .txt / .zip (repos.json + repos.txt + manifest.json) ra đường dẫn đích.
+ (BOOL)exportRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos
             toPath:(NSString *)path
              error:(NSString * _Nullable * _Nullable)errorMessage;
// Ghi repos.txt + repos.json vào thư mục đợt backup (đi kèm zip backup).
+ (void)writeRepoFilesIntoDirectory:(NSString *)directory;

// Đọc repo từ file .txt / .zip / .json anh chọn. Trả [{name, url}].
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)reposFromFileAtPath:(NSString *)path;

// Thêm các repo đã tick vào Sileo qua helper root (sao lưu file nguồn cũ,
// chống trùng). Trả {added, duplicate, failed, detail}.
+ (NSDictionary *)addRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos;

// URL đã chuẩn hoá để so trùng (chữ thường, bỏ dấu / cuối).
+ (NSString *)normalizedURL:(NSString *)url;

@end

// Màn nhập repo: tick chọn, Chọn tất cả, repo đã có sẵn mờ + ghi "đã có sẵn",
// thêm một lượt rồi báo cáo thêm được/trùng/lỗi.
@interface TPRepoImportViewController : UITableViewController
- (instancetype)initWithRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos;
@end

NS_ASSUME_NONNULL_END
