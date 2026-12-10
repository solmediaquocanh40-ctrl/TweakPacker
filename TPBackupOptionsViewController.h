#import <UIKit/UIKit.h>
#import "TPBackupManager.h"

NS_ASSUME_NONNULL_BEGIN

// Bảng chọn trước khi backup: dạng máy/convert, tên thư mục đợt, đường dẫn lưu,
// định dạng thư mục/zip, kèm prefs/dữ liệu, dung lượng trống.
@interface TPBackupOptionsViewController : UITableViewController
- (instancetype)initWithPackageCount:(NSUInteger)packageCount
                         totalSize:(unsigned long long)totalSize
                        completion:(void (^)(TPBackupOptions * _Nullable options))completion;
@end

NS_ASSUME_NONNULL_END
