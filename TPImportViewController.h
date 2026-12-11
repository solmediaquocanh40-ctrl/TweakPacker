#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Import/restore từ file .deb, thư mục, .zip/.tar.gz: hiện danh sách chọn trước,
// nhãn dạng máy cuối hàng, convert 3 dạng, restore theo lô dừng khi lỗi.
@interface TPImportViewController : UITableViewController
// Mở sẵn một đường dẫn (file/thư mục/zip) để xem trước.
- (void)importPath:(NSString *)path;
// Mở nhiều đường dẫn cùng lúc (Kho restore tick nhiều mục): gộp danh sách, bỏ trùng.
- (void)importPaths:(NSArray<NSString *> *)paths;
@end

NS_ASSUME_NONNULL_END
