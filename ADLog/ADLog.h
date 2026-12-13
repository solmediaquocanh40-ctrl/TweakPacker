// ADLog — module dùng chung cho mọi tweak/IPA của AD.
// 1) "Báo cáo lỗi": gom log + thông tin máy, gửi file log về Telegram bot
//    @ADRepoLogBot (sendDocument). Token/chat_id KHÔNG nằm trong source:
//    CI sinh ADLogSecrets.h từ GitHub Actions secret (ADLOG_BOT_TOKEN,
//    ADLOG_CHAT_ID), token bị tách mảnh + XOR, chỉ ghép lại lúc gửi.
//    Không có secret -> build vẫn chạy, nút Báo cáo lỗi tự chuyển sang
//    chia sẻ file log / mở t.me/ADRepoLogBot.
// 2) Kiểm tra cập nhật từ AD Repo (file Packages), có bản mới thì báo và
//    mở Sileo tới source để cập nhật.
//
// Cách dùng trong tweak/app khác: copy thư mục ADLog/ vào project, thêm
// ADLog/ADLog.m vào *_FILES trong Makefile, thêm bước sinh secrets vào
// workflow (xem README.md trong thư mục này).
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ADLog : NSObject

// YES nếu bản build này có nhúng token bot (CI có secret). NO = dùng fallback.
+ (BOOL)hasEmbeddedBot;

// Thông tin máy: model (vd iPhone13,3), iOS, dạng máy suy từ bố cục jailbreak.
+ (NSString *)deviceInfoString;

// Gửi báo cáo lỗi. logText: nội dung log (có thể nil/rỗng).
// extraInfo: thông tin bổ sung của app gọi (dạng máy chính xác, trạng thái...),
// có thể nil. fromViewController: nơi hiện hộp thoại; nil = tự tìm màn hình trên cùng.
+ (void)reportErrorWithPackage:(NSString *)packageID
                       version:(NSString *)version
                       logText:(nullable NSString *)logText
                     extraInfo:(nullable NSString *)extraInfo
            fromViewController:(nullable UIViewController *)viewController;

// Kiểm tra cập nhật, tối đa 1 lần/ngày cho mỗi package, im lặng nếu không có
// bản mới hoặc lỗi mạng. repoURL vd @"https://ad-repo-vn.github.io/ad-repo/".
+ (void)checkForUpdatePackage:(NSString *)packageID
               currentVersion:(NSString *)currentVersion
                      repoURL:(NSString *)repoURL;

// Bản đầy đủ: force=YES bỏ qua giới hạn 1 lần/ngày (nút bấm tay).
// completion (có thể nil) chạy trên main queue: found=YES nếu có bản mới
// (hộp thoại đã được hiện), latestVersion là bản mới nhất tìm được (có thể nil).
+ (void)checkForUpdatePackage:(NSString *)packageID
               currentVersion:(NSString *)currentVersion
                      repoURL:(NSString *)repoURL
                        force:(BOOL)force
                   completion:(nullable void (^)(BOOL found, NSString *_Nullable latestVersion))completion;

@end

NS_ASSUME_NONNULL_END
