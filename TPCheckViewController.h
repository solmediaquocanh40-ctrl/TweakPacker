#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class TPBackupItem;

// Tab Kiểm tra .deb: chọn file, xem % sẵn sàng + thanh đỏ/vàng/xanh,
// file thiếu kèm nút mở đường dẫn / tìm trên máy, xuất báo cáo.
@interface TPCheckViewController : UITableViewController
// Mở sẵn kết quả kiểm tra cho một bản backup trong kho.
- (void)checkItem:(TPBackupItem *)item;
- (void)checkDebAtPath:(NSString *)path item:(nullable TPBackupItem *)item;
@end

NS_ASSUME_NONNULL_END
