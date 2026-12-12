#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Cầu nối tới helper root (tweakpacker-helper, setuid root qua postinst).
// Mọi thao tác cần quyền root đều đi qua đây: đọc prefs, restore prefs đúng
// chủ/quyền + làm mới cfprefsd, chạy script cài đặt, uicache, tìm file toàn máy.
// Helper chỉ nhận lệnh cố định đã kiểm tra đầu vào — không chạy shell tuỳ ý.
@interface TPHelperClient : NSObject

// Đường dẫn helper tìm thấy trên máy, nil nếu không có.
+ (nullable NSString *)helperPath;
// Helper có mặt, thuộc root và có bit setuid hay không.
+ (BOOL)helperReady;
// Mô tả trạng thái helper cho giao diện/log (tiếng Việt).
+ (NSString *)helperStatusText;

// Chạy một lệnh helper, trả mã thoát; output (stdout+stderr) ghi vào outOutput nếu cần.
+ (int)runCommand:(NSArray<NSString *> *)arguments output:(NSString * _Nullable * _Nullable)outOutput;

// Chép file bằng quyền root, đặt quyền + chủ sở hữu đích (uid/gid -1 = giữ nguyên).
+ (BOOL)copyFileAtPath:(NSString *)source
                toPath:(NSString *)destination
                  mode:(unsigned int)mode
                   uid:(int)uid
                   gid:(int)gid
                 error:(NSString * _Nullable * _Nullable)errorMessage;
+ (BOOL)makeDirectoryAtPath:(NSString *)path mode:(unsigned int)mode uid:(int)uid gid:(int)gid;
+ (BOOL)createSymlinkAtPath:(NSString *)path target:(NSString *)target;
+ (BOOL)removeItemAtPath:(NSString *)path;
// Liệt kê tên mục trong thư mục bằng quyền root (thư mục app thường không đọc được).
+ (nullable NSArray<NSString *> *)listDirectoryAtPath:(NSString *)path;
// Chạy script cài đặt (preinst/postinst...) bằng quyền root với 1 tham số.
+ (BOOL)runMaintainerScriptAtPath:(NSString *)scriptPath
                         argument:(NSString *)argument
                           output:(NSString * _Nullable * _Nullable)outOutput;
// Đăng ký lại icon app (uicache -p, dự phòng -a).
+ (BOOL)runUICacheForAppAtPath:(nullable NSString *)appPath;
// Làm mới bộ nhớ đệm prefs (cfprefsd) sau khi restore prefs.
+ (BOOL)flushPrefsCache;
// Gỡ gói xung đột bằng dpkg qua helper root (mã gói đã kiểm tra trong helper).
+ (BOOL)removePackageWithID:(NSString *)packageID
                     output:(NSString * _Nullable * _Nullable)outOutput;
// Tìm file theo tên trên toàn máy (giới hạn thư mục + số kết quả).
// cancelFlag: con trỏ BOOL, đặt YES từ luồng khác để dừng (giết tiến trình helper).
+ (NSArray<NSString *> *)searchDeviceForFragment:(NSString *)fragment
                                     maxResults:(NSUInteger)maxResults;
// Tim file theo dung ten tren toan may qua helper root.
+ (NSArray<NSString *> *)searchDeviceForFileName:(NSString *)fileName
                                      maxResults:(NSUInteger)maxResults
                                      cancelFlag:(BOOL *)cancelFlag;
// Chi muc file du lieu toan may (duyet mot lan qua helper root) — app cache
// cho ca dot backup thay vi quet lai theo tung tweak.
+ (NSArray<NSString *> *)prefsIndexPaths;
// Them repo vao sources.list.d qua helper root (sao luu file cu, chong trung).
// filePath: file tam moi dong "deb <url> ./". Output: "added=X duplicate=Y failed=Z".
+ (BOOL)installSourcesFromFile:(NSString *)filePath
                        output:(NSString * _Nullable * _Nullable)outOutput;
// Ky lai Mach-O bang ldid tren may (sau khi va install name/rpath).
+ (BOOL)resignMachOAtPath:(NSString *)path
                   output:(NSString * _Nullable * _Nullable)outOutput;

@end

NS_ASSUME_NONNULL_END
