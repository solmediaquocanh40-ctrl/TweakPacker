#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TPScheme) {
    TPSchemeUnknown = 0,
    TPSchemeRootless,
    TPSchemeRoothide,
    TPSchemeRootful,
};

// Nhận diện + nhãn dạng máy (rootless/roothide/rootful) dùng khắp app.
// Nhãn: pill cuối hàng, chữ trắng nền xanh lá — đúng mẫu Quoc duyệt.
@interface TPSchemeUtil : NSObject

+ (NSString *)nameForScheme:(TPScheme)scheme;
// Dạng máy hiện tại (suy từ bố cục jailbreak trên máy).
+ (TPScheme)deviceScheme;
// Architecture ghi vào control khi convert sang dạng đích.
+ (NSString *)architectureForScheme:(TPScheme)scheme;
// Suy dạng máy của một .deb từ architecture + bố cục đường dẫn bên trong.
// paths: debPath (không có "/" đầu). Trả TPSchemeUnknown nếu dấu hiệu mâu thuẫn.
+ (TPScheme)schemeForArchitecture:(nullable NSString *)architecture paths:(NSArray<NSString *> *)paths;
// Nhãn pill chữ trắng nền xanh lá để gắn cuối hàng (accessoryView).
+ (UIView *)badgeViewForScheme:(TPScheme)scheme;
// accessoryView gồm [nhãn dạng máy] + dấu phụ tuỳ chọn (✓ chọn / › điều hướng).
+ (UIView *)accessoryViewForScheme:(TPScheme)scheme trailingSymbol:(nullable NSString *)symbol;

@end

NS_ASSUME_NONNULL_END
