#import <UIKit/UIKit.h>

// Trình bày một view controller sau khi hộp thoại/bảng chọn hiện tại đã đóng hẳn.
// Gọi present ngay trong handler của UIAlertAction dễ gây văng app ("presentation in progress"),
// nên mọi chỗ chia sẻ đều đi qua đây.
// Bản cũ chỉ chờ cố định 0,35 giây rồi present từ chính presenter: nếu alert/sheet
// đóng chậm hơn, hoặc presenter đang bị một modal khác che, UIKit lặng lẽ bỏ qua
// lệnh present (bảng chia sẻ không hiện, không báo lỗi). Bản này chờ tới khi
// chuỗi trình bày đứng yên rồi present từ view controller trên cùng còn sống
// trong cửa sổ; thử lại tối đa ~5 giây, presenter đã rời cửa sổ hẳn thì bỏ qua.
static inline void TPPresentDelayedAttempt(UIViewController *presenter,
                                           UIViewController *presented,
                                           NSInteger attempt) {
    NSTimeInterval delay = attempt == 0 ? 0.35 : 0.2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!presenter || !presented) return;
        // Leo lên gốc (tab/nav) rồi đi theo chuỗi modal để tìm màn trên cùng:
        // present từ một màn đang bị modal khác che cũng bị UIKit bỏ qua.
        UIViewController *top = presenter;
        while (top.parentViewController) top = top.parentViewController;
        BOOL transitioning = top.beingPresented || top.beingDismissed;
        while (top.presentedViewController) {
            top = top.presentedViewController;
            if (top == presented) return; // đã hiện rồi
            if (top.beingPresented || top.beingDismissed) transitioning = YES;
        }
        // Alert/sheet còn trên cùng nghĩa là nó chưa đóng xong (handler của nó
        // vừa gọi tới đây) — present từ alert sẽ hỏng, phải chờ nó đóng.
        BOOL blocked = transitioning || !top.view.window ||
                       [top isKindOfClass:[UIAlertController class]];
        if (blocked) {
            if (attempt < 25) TPPresentDelayedAttempt(presenter, presented, attempt + 1);
            return;
        }
        if ([presented isKindOfClass:[UIActivityViewController class]] &&
            !presented.popoverPresentationController.sourceView &&
            !presented.popoverPresentationController.barButtonItem) {
            presented.popoverPresentationController.sourceView = top.view;
            presented.popoverPresentationController.sourceRect =
                CGRectMake(top.view.bounds.size.width / 2.0,
                           top.view.bounds.size.height / 2.0, 1, 1);
        }
        [top presentViewController:presented animated:YES completion:nil];
    });
}

static inline void TPPresentDelayed(UIViewController *presenter, UIViewController *presented) {
    TPPresentDelayedAttempt(presenter, presented, 0);
}

// Chia sẻ ĐÚNG MỘT file thật: kiểm tra file tồn tại (và không phải thư mục)
// trước khi mở bảng chia sẻ. Thiếu file thì báo rõ đường dẫn bị thiếu thay vì
// mở bảng chia sẻ với URL chết (UIKit hiện bảng trống / không hiện gì).
// Trả YES nếu đã mở bảng chia sẻ, NO nếu file thiếu (đã hiện cảnh báo).
static inline BOOL TPShareSingleFile(UIViewController *presenter, NSString *path) {
    BOOL isDirectory = NO;
    BOOL exists = path.length > 0 &&
        [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory] &&
        !isDirectory;
    if (!exists) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"Không chia sẻ được"
            message:[NSString stringWithFormat:
                @"Không thấy file cần chia sẻ tại:\n%@\n\nFile có thể đã bị xoá hoặc di chuyển. Mở Kho backup để kiểm tra lại bản backup này.",
                path.length > 0 ? path : @"(đường dẫn trống)"]
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        TPPresentDelayed(presenter, alert);
        return NO;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = presenter.view;
    share.popoverPresentationController.sourceRect =
        CGRectMake(presenter.view.bounds.size.width / 2.0,
                   presenter.view.bounds.size.height / 2.0, 1, 1);
    TPPresentDelayed(presenter, share);
    return YES;
}

// --- Kho backup: nhớ các thư mục đích tuỳ chọn ---
// Đích backup tuỳ chọn (vd AppGroup File Provider Storage/TweakParker) nằm
// ngoài thư mục kho mặc định; trước đây Kho chỉ quét thư mục mặc định nên
// backup xong sang Kho không thấy đợt vừa backup. Mọi đích đã dùng được nhớ
// vào TPVaultExtraDirs để Kho quét cả các thư mục đó. Đích đang chọn hiện tại
// do bảng tuỳ chọn lưu ở khoá TPBackupSaveRoot — đọc kèm và ghi nhớ luôn,
// để sau này đổi đích khác thì đích cũ vẫn còn trong danh sách quét.
static inline void TPVaultRememberDirectory(NSString *directory) {
    if (directory.length == 0) return;
    NSString *clean = [directory stringByStandardizingPath];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *dirs = [NSMutableArray array];
    for (id saved in [defaults arrayForKey:@"TPVaultExtraDirs"] ?: @[]) {
        if ([saved isKindOfClass:[NSString class]] && [saved length] > 0 &&
            ![dirs containsObject:[saved stringByStandardizingPath]]) {
            [dirs addObject:[saved stringByStandardizingPath]];
        }
    }
    [dirs removeObject:clean];
    [dirs addObject:clean]; // mới nhất ở cuối
    while (dirs.count > 20) [dirs removeObjectAtIndex:0];
    [defaults setObject:[dirs copy] forKey:@"TPVaultExtraDirs"];
}

// Danh sách thư mục Kho cần quét: thư mục mặc định trước, rồi các đích tuỳ
// chọn đã nhớ + đích đang chọn (TPBackupSaveRoot). Đã khử trùng theo đường
// dẫn chuẩn hoá. Thư mục tạm thời không đọc được vẫn giữ trong danh sách
// (quét ra rỗng) để không mất dấu khi nó quay lại.
static inline NSArray *TPVaultScanDirectories(NSString *defaultDirectory) {
    NSString *current = [[NSUserDefaults standardUserDefaults]
        stringForKey:@"TPBackupSaveRoot"];
    if (current.length > 0) TPVaultRememberDirectory(current);
    NSMutableArray *dirs = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *candidates = [NSMutableArray array];
    if (defaultDirectory.length > 0) [candidates addObject:defaultDirectory];
    for (id saved in [[NSUserDefaults standardUserDefaults]
                      arrayForKey:@"TPVaultExtraDirs"] ?: @[]) {
        if ([saved isKindOfClass:[NSString class]]) [candidates addObject:saved];
    }
    for (NSString *candidate in candidates) {
        if (candidate.length == 0) continue;
        NSString *clean = [candidate stringByStandardizingPath];
        if ([seen containsObject:clean]) continue;
        [seen addObject:clean];
        [dirs addObject:clean];
    }
    return [dirs copy];
}

// Nền ứng dụng tuỳ biến: màu theo hệ thống / đen / 5 màu / ảnh tự chọn.
@interface TPTheme : NSObject

// 0 hệ thống, 1 đen tuyền, 2 ngọc lục bảo, 3 xanh dương, 4 tím, 5 cam, 6 hồng, 7 ảnh tuỳ chọn, 8 sáng mint.
+ (NSInteger)currentMode;
+ (void)setMode:(NSInteger)mode;
+ (NSArray<NSString *> *)modeNames;

+ (void)saveBackgroundImage:(UIImage *)image;
+ (UIImage *)backgroundImage;
+ (void)removeBackgroundImage;

// Áp nền cho một bảng (màu hoặc ảnh + lớp mờ để chữ dễ đọc).
+ (void)applyToTableView:(UITableView *)tableView;
// Hiện/ẩn dòng chữ trạng thái rỗng (vd "Chưa có bản backup nào") tương thích cả chế độ ảnh nền.
+ (void)setEmptyMessage:(NSString *)message forTableView:(UITableView *)tableView;

+ (void)applyTintToWindow:(UIWindow *)window;
+ (void)applyTintToAllWindows;

@end

// Nút quay lại rõ ràng ở góc trái trên cho MỌI màn không phải màn gốc của tab:
// màn đẩy (push) thì bấm để lùi, màn trình bày (modal) thì bấm để đóng.
// Không gỡ nút chức năng sẵn có — nút quay lại đứng trước, nút cũ dời sang sau.
@interface UIViewController (TPBackButton)
- (void)tp_installBackButtonIfNeeded;
@end

// Bảng chọn mở một thư mục: Filza / Files / sao chép đường dẫn.
@interface TPOpenFolder : NSObject

+ (void)presentFromViewController:(UIViewController *)viewController path:(NSString *)path anchorView:(UIView *)anchorView;

@end
