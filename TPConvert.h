#import <Foundation/Foundation.h>
#import "TPScheme.h"

NS_ASSUME_NONNULL_BEGIN

// Convert .deb giữa rootless / roothide / rootful: đổi bố cục đường dẫn,
// Architecture + Depends trong control, viết lại đường dẫn trong plist/script/
// symlink. File gốc không bị sửa. Giới hạn thật (thiếu lát arm64e, đường dẫn
// cứng /var/jb trong binary) được trả về dạng cảnh báo, không giấu.
@interface TPConvert : NSObject

// Convert file .deb sang dạng đích, ghi ra outPath.
// warnings: danh sách cảnh báo tiếng Việt; rỗng = "convert sạch".
+ (BOOL)convertDebAtPath:(NSString *)debPath
                toScheme:(TPScheme)scheme
                  toPath:(NSString *)outPath
                warnings:(NSArray<NSString *> * _Nullable * _Nullable)outWarnings
                   error:(NSString * _Nullable * _Nullable)errorMessage;

// Cảnh báo convert dự kiến cho một .deb (không ghi file) — dùng hiện trước khi bấm.
+ (NSArray<NSString *> *)convertWarningsForDebAtPath:(NSString *)debPath toScheme:(TPScheme)scheme;

// Chuẩn hoá đường dẫn trong gói về dạng trung tính (bỏ var/jb/, giữ var/mobile/).
+ (NSString *)neutralPathForDebPath:(NSString *)debPath;
// Đường dẫn đích theo dạng máy từ dạng trung tính.
+ (NSString *)pathForNeutralPath:(NSString *)neutralPath scheme:(TPScheme)scheme;
// Control da chinh theo dang dich: Architecture, Depends ellekit/substrate,
// bo Installed-Size cu. Dung chung cho convert file va backup tu ban dang cai.
+ (NSString *)adjustedControlText:(NSString *)controlText toScheme:(TPScheme)scheme;
// Viet lai duong dan jb trong noi dung text (plist/script/conffiles/json...).
+ (NSData *)rewriteTextData:(NSData *)data fromScheme:(TPScheme)from toScheme:(TPScheme)to;
// File text can viet lai duong dan khi convert (theo duoi file/duong dan).
+ (BOOL)isRewritableTextPath:(NSString *)path;

@end

NS_ASSUME_NONNULL_END
