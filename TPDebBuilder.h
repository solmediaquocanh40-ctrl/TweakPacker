#import <Foundation/Foundation.h>
#import "TPScheme.h"

@class TPPackage;

@interface TPDebBuilder : NSObject

// Thư mục chứa các file .deb đã xuất: /var/mobile/Documents/TweakPacker (dự phòng: Documents của app).
+ (NSString *)outputDirectory;

// Đóng gói 1 tweak thành file .deb cài lại được. Trả về đường dẫn file, hoặc nil nếu lỗi.
+ (NSString *)buildDebForPackage:(TPPackage *)package
                       fileCount:(NSUInteger *)outFileCount
                         skipped:(NSUInteger *)outSkipped
                           error:(NSError **)error;

// Như trên nhưng ghi file .deb vào thư mục chỉ định (dùng cho các đợt backup theo phiên).
+ (NSString *)buildDebForPackage:(TPPackage *)package
                     toDirectory:(NSString *)directory
                       fileCount:(NSUInteger *)outFileCount
                         skipped:(NSUInteger *)outSkipped
                           error:(NSError **)error;

// Đóng gói theo dạng máy đích + mục bổ sung (prefs/dữ liệu nhúng vào .deb).
// extraEntries: [{path (debPath), data, mode}] — path đã ở dạng đích cuối cùng.
+ (NSString *)buildDebForPackage:(TPPackage *)package
                     toDirectory:(NSString *)directory
                          scheme:(TPScheme)scheme
                    extraEntries:(NSArray<NSDictionary *> *)extraEntries
                       fileCount:(NSUInteger *)outFileCount
                         skipped:(NSUInteger *)outSkipped
                           error:(NSError **)error;

// Ghi .deb generic từ danh sách mục đã có sẵn dữ liệu (dùng cho convert/import).
// entries: [{path, type ('0'/'5'/'2'), mode, data (file), link (symlink)}]
// controlFiles: {tên: NSData} cho script/conffiles trong control.tar.
+ (BOOL)writeDebToPath:(NSString *)outPath
           controlText:(NSString *)controlText
               entries:(NSArray<NSDictionary *> *)entries
          controlFiles:(NSDictionary<NSString *, NSData *> *)controlFiles
                 error:(NSError **)error;

// debPath của một đường dẫn .list theo dạng máy đích (rootless thêm var/jb/).
+ (NSString *)debPathForListedPath:(NSString *)listedPath scheme:(TPScheme)scheme;

@end
