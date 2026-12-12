#import <Foundation/Foundation.h>
#import "TPScheme.h"

NS_ASSUME_NONNULL_BEGIN

@class TPBackupItem;

typedef NS_ENUM(NSInteger, TPCheckColor) {
    TPCheckColorGreen = 0,  // an toàn + đầy đủ
    TPCheckColorYellow,     // cài được, thiếu/cảnh báo nhẹ
    TPCheckColorRed,        // không nên cài
};

// Kết quả kiểm tra 1 file .deb.
@interface TPCheckResult : NSObject
@property (nonatomic, copy) NSString *debPath;
@property (nonatomic, copy) NSString *packageID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, assign) TPScheme scheme;
@property (nonatomic, assign) TPScheme targetScheme; // dạng máy đích đã chấm theo
@property (nonatomic, assign) NSInteger percent;      // 0..100 sẵn sàng cài đặt
@property (nonatomic, assign) TPCheckColor color;
// Từng mục checklist: [{title, ok (NSNumber), detail}]
@property (nonatomic, copy) NSArray<NSDictionary *> *checklist;
// File thiếu: [{name, path (đường dẫn gốc dự kiến), type}]
@property (nonatomic, copy) NSArray<NSDictionary *> *missingFiles;
// File thừa so với danh sách gốc: [{name, path, type, detail}]
@property (nonatomic, copy) NSArray<NSDictionary *> *extraFiles;
// File lệch dung lượng/SHA-256: [{name, path, type, detail}]
@property (nonatomic, copy) NSArray<NSDictionary *> *mismatchedFiles;
// Cảnh báo an toàn / convert.
@property (nonatomic, copy) NSArray<NSString *> *warnings;
// Tung khoan tru diem kem ly do: [{points, reason}] — khong con diem tru kho hieu.
@property (nonatomic, copy) NSArray<NSDictionary *> *deductions;
@property (nonatomic, assign) BOOL hasPrefs;
@property (nonatomic, copy) NSArray<NSString *> *scriptNames;
- (NSString *)colorName;
- (NSString *)reportText;
@end

@interface TPCheck : NSObject
// Kiểm tra .deb; item (nếu có) là bản backup/manifest để đối chiếu đủ file.
// Không có item thì đối chiếu với bản đang cài trên máy (dpkg) nếu trùng package.
// Dạng đích mặc định: dạng của bản backup (item) nếu có, không thì giữ theo
// chính gói — kiểm tra gói roothide trên máy rootless không bị trừ điểm lệch
// dạng oan.
+ (TPCheckResult *)checkDebAtPath:(NSString *)debPath item:(nullable TPBackupItem *)item;
// Như trên nhưng chấm theo dạng máy đích chỉ định (tab Kiểm tra chọn tay).
// targetScheme = TPSchemeUnknown nghĩa là giữ theo gói/bản backup như API cũ.
+ (TPCheckResult *)checkDebAtPath:(NSString *)debPath
                             item:(nullable TPBackupItem *)item
                     targetScheme:(TPScheme)targetScheme;
@end

NS_ASSUME_NONNULL_END
