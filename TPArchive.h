#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Nén/giải nén phục vụ backup .zip và import .zip/.tar.gz.
// Zip: deflate qua zlib, mật khẩu kiểu ZipCrypto truyền thống (mở được bằng
// hầu hết trình giải nén; đây là khoá nhẹ chống xem trộm, không phải mã hoá mạnh).
// Mọi đường dẫn trong file nén đều bị kiểm tra chống zip-slip (../, đường tuyệt đối).
@interface TPArchive : NSObject

// Nén toàn bộ thư mục thành 1 file .zip. password rỗng/nil = không mật khẩu.
+ (BOOL)zipDirectoryAtPath:(NSString *)directory
                    toPath:(NSString *)zipPath
                  password:(nullable NSString *)password
                     error:(NSString * _Nullable * _Nullable)errorMessage;
// Nén 1 thư mục đợt backup sẵn có trong kho thành .zip cùng tên.
+ (nullable NSString *)zipSessionDirectory:(NSString *)sessionDirectory
                                  password:(nullable NSString *)password
                                     error:(NSString * _Nullable * _Nullable)errorMessage;

// Danh sách mục trong zip: [{name, size, encrypted}]
+ (nullable NSArray<NSDictionary *> *)zipEntriesAtPath:(NSString *)zipPath;
// Đọc 1 mục trong zip theo tên (nil nếu không có / sai mật khẩu).
+ (nullable NSData *)zipDataForEntry:(NSString *)entryName
                              atPath:(NSString *)zipPath
                            password:(nullable NSString *)password;
// Giải nén zip vào thư mục đích (tạo mới). Chặn zip-slip.
+ (BOOL)unzipAtPath:(NSString *)zipPath
        toDirectory:(NSString *)destination
           password:(nullable NSString *)password
              error:(NSString * _Nullable * _Nullable)errorMessage;
// Giải nén .tar.gz / .tgz / .tar vào thư mục đích. Chặn path traversal.
+ (BOOL)untarAtPath:(NSString *)tarPath
        toDirectory:(NSString *)destination
              error:(NSString * _Nullable * _Nullable)errorMessage;
// SHA-256 hex của dữ liệu / file (ghi vào manifest để kiểm toàn vẹn).
+ (NSString *)sha256HexForData:(NSData *)data;
+ (nullable NSString *)sha256HexForFileAtPath:(NSString *)path;

@end

NS_ASSUME_NONNULL_END
