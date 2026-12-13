#import "ADLog.h"
#import <sys/utsname.h>

// ADLogSecrets.h chỉ tồn tại trong CI (sinh từ GitHub Actions secret,
// không commit — xem tools/gen_adlog_secrets.py). Không có file này thì
// hasEmbeddedBot = NO và Báo cáo lỗi dùng đường dự phòng chia sẻ/mở Telegram.
#if __has_include("ADLogSecrets.h")
#import "ADLogSecrets.h"
#endif
#ifndef ADLOG_HAS_SECRETS
#define ADLOG_HAS_SECRETS 0
#endif
#ifndef ADLOG_HAS_GH
#define ADLOG_HAS_GH 0
#endif

@interface ADLog ()
#if ADLOG_HAS_SECRETS
+ (void)sendLogFile:(NSString *)path caption:(NSString *)caption
 fromViewController:(UIViewController *)viewController;
#endif
#if ADLOG_HAS_GH
+ (void)createGitHubIssueWithPackage:(NSString *)packageID version:(NSString *)version
                                body:(NSString *)body logPath:(NSString *)path
                  fromViewController:(UIViewController *)viewController;
#endif
+ (void)presentFallbackForLogFile:(NSString *)path package:(NSString *)packageID
                          version:(NSString *)version
               fromViewController:(UIViewController *)viewController;
+ (void)presentFallbackForLogFile:(NSString *)path package:(NSString *)packageID
                          version:(NSString *)version
               fromViewController:(UIViewController *)viewController
                            title:(NSString *)title;
+ (NSString *)latestVersionForPackage:(NSString *)packageID inPackagesText:(NSString *)text;
+ (void)presentUpdateAlertForPackage:(NSString *)packageID currentVersion:(NSString *)currentVersion
                       latestVersion:(NSString *)latestVersion repoURL:(NSString *)repoURL;
@end

static NSString *const ADLogBotUsername = @"ADRepoLogBot";
static NSString *const ADLogRepoURLString = @"https://solmedia13.github.io/ad-repo/";

#pragma mark - Ghép token từ mảnh XOR (chỉ lúc gửi)

#if ADLOG_HAS_SECRETS
// Mỗi mảnh là mảng byte đã XOR với khoá chạy (key + vị trí). Ghép xong dùng
// ngay rồi xoá bộ đệm; token nguyên vẹn không nằm trong binary dạng chuỗi.
static NSString *ADLogAssemble(const unsigned char *const *fragments,
                               const unsigned int *lengths,
                               unsigned int fragmentCount,
                               unsigned char key) {
    NSMutableData *data = [NSMutableData data];
    unsigned int pos = 0;
    for (unsigned int f = 0; f < fragmentCount; f++) {
        for (unsigned int i = 0; i < lengths[f]; i++) {
            unsigned char c = (unsigned char)(fragments[f][i] ^ (unsigned char)(key + pos));
            [data appendBytes:&c length:1];
            pos++;
        }
    }
    NSString *result = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    // Xoá bộ đệm trung gian.
    if (data.length) memset(data.mutableBytes, 0, data.length);
    return result;
}
#endif

#pragma mark - Tiện ích

static UIViewController *ADLogTopViewController(void) {
    UIWindow *window = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) { window = w; break; }
            if (!window) window = w;
        }
        if (window.isKeyWindow) break;
    }
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = ((UITabBarController *)vc).selectedViewController;
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = ((UINavigationController *)vc).visibleViewController;
    }
    return vc;
}

static void ADLogPresentAlert(UIViewController *from, NSString *title, NSString *message,
                              NSArray<UIAlertAction *> *actions) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = from ?: ADLogTopViewController();
        if (!presenter) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        for (UIAlertAction *action in actions) [alert addAction:action];
        if (alert.actions.count == 0) {
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        }
        [presenter presentViewController:alert animated:YES completion:nil];
    });
}

// So sánh phiên bản kiểu 1.2.12 / 1.2.12: tách số theo dấu chấm, phần không
// phải số coi như 0. Trả NSOrderedDescending nếu a > b.
static NSComparisonResult ADLogCompareVersions(NSString *a, NSString *b) {
    NSArray<NSString *> *pa = [a componentsSeparatedByString:@"."];
    NSArray<NSString *> *pb = [b componentsSeparatedByString:@"."];
    NSUInteger count = MAX(pa.count, pb.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger va = i < pa.count ? [pa[i] integerValue] : 0;
        NSInteger vb = i < pb.count ? [pb[i] integerValue] : 0;
        if (va != vb) return va > vb ? NSOrderedDescending : NSOrderedAscending;
    }
    return NSOrderedSame;
}

@implementation ADLog

+ (BOOL)hasEmbeddedBot {
    return ADLOG_HAS_SECRETS ? YES : NO;
}

+ (NSString *)deviceInfoString {
    struct utsname info;
    uname(&info);
    NSString *model = [NSString stringWithUTF8String:info.machine] ?: @"?";
    NSString *ios = [UIDevice currentDevice].systemVersion ?: @"?";
    NSString *scheme = @"không rõ";
    NSFileManager *fm = [NSFileManager defaultManager];
    // Roothide: jbroot nằm dưới /var/containers/Bundle/Application/.jbroot-*
    BOOL roothide = NO;
    NSArray<NSString *> *bundleApps = [fm contentsOfDirectoryAtPath:@"/var/containers/Bundle/Application" error:nil];
    for (NSString *name in bundleApps) {
        if ([name hasPrefix:@".jbroot"]) { roothide = YES; break; }
    }
    if (roothide) {
        scheme = @"roothide";
    } else if ([fm fileExistsAtPath:@"/var/jb"]) {
        scheme = @"rootless";
    } else if ([fm fileExistsAtPath:@"/Library/MobileSubstrate"] ||
               [fm fileExistsAtPath:@"/usr/lib/TweakInject"]) {
        scheme = @"rootful";
    }
    return [NSString stringWithFormat:@"Máy: %@ • iOS %@ • Dạng máy: %@", model, ios, scheme];
}

#pragma mark - Báo cáo lỗi

+ (void)reportErrorWithPackage:(NSString *)packageID
                       version:(NSString *)version
                       logText:(NSString *)logText
                     extraInfo:(NSString *)extraInfo
            fromViewController:(UIViewController *)viewController {
    NSString *device = [self deviceInfoString];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];

    // Cắt log còn tối đa ~1,5 MB phần cuối để gửi nhanh.
    NSString *log = logText ?: @"";
    NSUInteger maxChars = 1500000;
    if (log.length > maxChars) {
        log = [@"…(đã cắt phần đầu log)…\n" stringByAppendingString:
               [log substringFromIndex:log.length - maxChars]];
    }
    if (log.length == 0) log = @"(không có log)";

    NSMutableString *body = [NSMutableString string];
    [body appendFormat:@"Báo cáo lỗi %@ %@\n%@\nThời gian: %@\n", packageID, version, device, stamp];
    if (extraInfo.length) [body appendFormat:@"%@\n", extraInfo];
    [body appendFormat:@"\n----- LOG -----\n%@\n", log];

    NSString *fileName = [NSString stringWithFormat:@"%@-%@-log.txt",
                          [packageID lastPathComponent] ?: @"ADLog", version];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:fileName];
    [body writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSString *caption = [NSString stringWithFormat:@"🐞 %@ %@\n%@%@",
                         packageID, version, device,
                         extraInfo.length ? [NSString stringWithFormat:@"\n%@", extraInfo] : @""];
    if (caption.length > 1000) caption = [caption substringToIndex:1000];

#if ADLOG_HAS_GH
    // Đường chính: GitHub Issue trong repo private (bridge poll được).
    // Telegram kênh: bot không nhận tin chính nó đăng (giới hạn Bot API)
    // nên chỉ còn là dự phòng khi tạo issue thất bại.
    [self createGitHubIssueWithPackage:packageID version:version body:body
                               logPath:path fromViewController:viewController];
#elif ADLOG_HAS_SECRETS
    [self sendLogFile:path caption:caption fromViewController:viewController];
#else
    [self presentFallbackForLogFile:path
                            package:packageID
                            version:version
                 fromViewController:viewController];
#endif
}

#if ADLOG_HAS_SECRETS
+ (void)sendLogFile:(NSString *)path
            caption:(NSString *)caption
 fromViewController:(UIViewController *)viewController {
    NSString *token = ADLogAssemble(ADLOG_TOKEN_FRAGMENTS, ADLOG_TOKEN_LENGTHS,
                                    ADLOG_TOKEN_FRAGMENT_COUNT, ADLOG_XOR_KEY);
    NSString *chatID = ADLogAssemble(ADLOG_CHAT_FRAGMENTS, ADLOG_CHAT_LENGTHS,
                                     ADLOG_CHAT_FRAGMENT_COUNT, ADLOG_XOR_KEY);
    NSData *fileData = [NSData dataWithContentsOfFile:path];
    if (token.length == 0 || chatID.length == 0 || fileData.length == 0) {
        [self presentFallbackForLogFile:path package:@"" version:@""
                     fromViewController:viewController];
        return;
    }

    NSString *boundary = [NSString stringWithFormat:@"ADLog-%@", [[NSUUID UUID] UUIDString]];
    NSMutableData *body = [NSMutableData data];
    void (^addField)(NSString *, NSString *) = ^(NSString *name, NSString *value) {
        [body appendData:[[NSString stringWithFormat:
            @"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n",
            boundary, name, value] dataUsingEncoding:NSUTF8StringEncoding]];
    };
    addField(@"chat_id", chatID);
    addField(@"caption", caption);
    [body appendData:[[NSString stringWithFormat:
        @"--%@\r\nContent-Disposition: form-data; name=\"document\"; filename=\"%@\"\r\n"
         "Content-Type: text/plain\r\n\r\n",
        boundary, [path lastPathComponent]] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:fileData];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary]
                      dataUsingEncoding:NSUTF8StringEncoding]];

    NSString *urlString = [NSString stringWithFormat:@"https://api.telegram.org/bot%@/sendDocument", token];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 60;
    [request setValue:[NSString stringWithFormat:@"multipart/form-data; boundary=%@", boundary]
   forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = body;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = viewController ?: ADLogTopViewController();
        UIAlertController *progress = [UIAlertController
            alertControllerWithTitle:@"Đang gửi báo cáo lỗi…"
                             message:@"Đang gửi file log, chờ một chút."
                      preferredStyle:UIAlertControllerStyleAlert];
        [presenter presentViewController:progress animated:YES completion:nil];

        NSURLSessionDataTask *task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            dispatch_async(dispatch_get_main_queue(), ^{
                [progress dismissViewControllerAnimated:YES completion:^{
                    if (!error && status == 200) {
                        ADLogPresentAlert(viewController, @"Đã gửi báo cáo lỗi",
                            @"Cảm ơn bạn! File log đã được gửi đi để kiểm tra và sửa lỗi.",
                            @[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]);
                    } else {
                        [self presentFallbackForLogFile:path package:@"" version:@""
                                     fromViewController:viewController
                                                  title:@"Gửi trực tiếp không thành công"];
                    }
                }];
            });
        }];
        [task resume];
    });
}
#endif


#if ADLOG_HAS_GH
+ (void)createGitHubIssueWithPackage:(NSString *)packageID version:(NSString *)version
                                body:(NSString *)body logPath:(NSString *)path
                  fromViewController:(UIViewController *)viewController {
    NSString *ghToken = ADLogAssemble(ADLOG_GH_FRAGMENTS, ADLOG_GH_LENGTHS,
                                      ADLOG_GH_FRAGMENT_COUNT, ADLOG_XOR_KEY);
    // Issue body tối đa 65536 ký tự: cắt log còn ~55k phần cuối.
    NSString *issueBody = body ?: @"";
    if (issueBody.length > 55000) {
        issueBody = [@"…(đã cắt phần đầu log)…\n" stringByAppendingString:
                     [issueBody substringFromIndex:issueBody.length - 55000]];
    }
    NSDictionary *payload = @{
        @"title": [NSString stringWithFormat:@"[ADLog] %@ %@", packageID, version],
        @"body": [NSString stringWithFormat:@"```\n%@\n```", issueBody],
        @"labels": @[@"adlog"],
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    NSURL *url = [NSURL URLWithString:
        @"https://api.github.com/repos/solmediaquocanh9-sketch/TweakPacker/issues"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 60;
    [request setValue:[NSString stringWithFormat:@"Bearer %@", ghToken]
   forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];
    request.HTTPBody = json;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = viewController ?: ADLogTopViewController();
        UIAlertController *progress = [UIAlertController
            alertControllerWithTitle:@"Đang gửi báo cáo lỗi…"
                             message:@"Đang gửi file log, chờ một chút."
                      preferredStyle:UIAlertControllerStyleAlert];
        [presenter presentViewController:progress animated:YES completion:nil];
        NSURLSessionDataTask *task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            dispatch_async(dispatch_get_main_queue(), ^{
                [progress dismissViewControllerAnimated:YES completion:^{
                    if (!error && status == 201) {
                        ADLogPresentAlert(viewController, @"Đã gửi báo cáo lỗi",
                            @"Cảm ơn bạn! File log đã được gửi đi để kiểm tra và sửa lỗi.",
                            @[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]);
                    } else {
#if ADLOG_HAS_SECRETS
                        [self sendLogFile:path
                                  caption:[NSString stringWithFormat:@"🐞 %@ %@", packageID, version]
                       fromViewController:viewController];
#else
                        [self presentFallbackForLogFile:path package:packageID version:version
                                     fromViewController:viewController
                                                  title:@"Gửi trực tiếp không thành công"];
#endif
                    }
                }];
            });
        }];
        [task resume];
    });
}
#endif

+ (void)presentFallbackForLogFile:(NSString *)path
                          package:(NSString *)packageID
                          version:(NSString *)version
               fromViewController:(UIViewController *)viewController {
    [self presentFallbackForLogFile:path package:packageID version:version
                 fromViewController:viewController title:@"Báo cáo lỗi"];
}

+ (void)presentFallbackForLogFile:(NSString *)path
                          package:(NSString *)packageID
                          version:(NSString *)version
               fromViewController:(UIViewController *)viewController
                            title:(NSString *)title {
    NSString *message = [NSString stringWithFormat:
        @"%@\n\nHãy chia sẻ file log kèm mô tả lỗi, hoặc mở Telegram @%@ để gửi.",
        [self deviceInfoString], ADLogBotUsername];
    UIAlertAction *share = [UIAlertAction actionWithTitle:@"Chia sẻ file log"
                                                    style:UIAlertActionStyleDefault
                                                  handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *presenter = viewController ?: ADLogTopViewController();
            if (!presenter) return;
            UIActivityViewController *shareVC = [[UIActivityViewController alloc]
                initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            shareVC.popoverPresentationController.sourceView = presenter.view;
            shareVC.popoverPresentationController.sourceRect =
                CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
            [presenter presentViewController:shareVC animated:YES completion:nil];
        });
    }];
    UIAlertAction *telegram = [UIAlertAction actionWithTitle:@"Mở Telegram @ADRepoLogBot"
                                                       style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction *action) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://t.me/%@", ADLogBotUsername]];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil];
    ADLogPresentAlert(viewController, title, message, @[share, telegram, cancel]);
}

#pragma mark - Kiểm tra cập nhật

+ (void)checkForUpdatePackage:(NSString *)packageID
               currentVersion:(NSString *)currentVersion
                      repoURL:(NSString *)repoURL {
    [self checkForUpdatePackage:packageID currentVersion:currentVersion
                        repoURL:repoURL force:NO completion:nil];
}

+ (void)checkForUpdatePackage:(NSString *)packageID
               currentVersion:(NSString *)currentVersion
                      repoURL:(NSString *)repoURL
                        force:(BOOL)force
                   completion:(void (^)(BOOL, NSString *))completion {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *throttleKey = [NSString stringWithFormat:@"ADLogLastUpdateCheck.%@", packageID];
    if (!force) {
        NSDate *last = [defaults objectForKey:throttleKey];
        if (last && [[NSDate date] timeIntervalSinceDate:last] < 24 * 60 * 60) {
            if (completion) completion(NO, nil);
            return;
        }
    }
    [defaults setObject:[NSDate date] forKey:throttleKey];

    NSString *base = repoURL.length ? repoURL : ADLogRepoURLString;
    if (![base hasSuffix:@"/"]) base = [base stringByAppendingString:@"/"];
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:@"Packages"]];
    if (!url) {
        if (completion) completion(NO, nil);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 20;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession]
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *latest = nil;
        if (!error && data.length) {
            NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            latest = [self latestVersionForPackage:packageID inPackagesText:text];
        }
        BOOL found = latest.length &&
            ADLogCompareVersions(latest, currentVersion) == NSOrderedDescending;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (found) {
                [self presentUpdateAlertForPackage:packageID
                                    currentVersion:currentVersion
                                     latestVersion:latest
                                           repoURL:base];
            }
            if (completion) completion(found, latest);
        });
    }];
    [task resume];
}

// Packages gồm nhiều stanza (mỗi architecture một stanza), cách nhau dòng trống.
// Lấy Version lớn nhất của đúng Package.
+ (NSString *)latestVersionForPackage:(NSString *)packageID inPackagesText:(NSString *)text {
    if (!text.length) return nil;
    NSString *latest = nil;
    NSArray<NSString *> *stanzas = [text componentsSeparatedByString:@"\n\n"];
    for (NSString *stanza in stanzas) {
        NSString *pkg = nil;
        NSString *ver = nil;
        for (NSString *line in [stanza componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"Package: "]) pkg = [line substringFromIndex:9];
            else if ([line hasPrefix:@"Version: "]) ver = [line substringFromIndex:9];
        }
        pkg = [pkg stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        ver = [ver stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([pkg isEqualToString:packageID] && ver.length) {
            if (!latest || ADLogCompareVersions(ver, latest) == NSOrderedDescending) latest = ver;
        }
    }
    return latest;
}

+ (void)presentUpdateAlertForPackage:(NSString *)packageID
                      currentVersion:(NSString *)currentVersion
                       latestVersion:(NSString *)latestVersion
                             repoURL:(NSString *)repoURL {
    NSString *message = [NSString stringWithFormat:
        @"Đã có bản %@ (bạn đang dùng %@). Mở Sileo để cập nhật từ AD Repo.",
        latestVersion, currentVersion];
    UIAlertAction *open = [UIAlertAction actionWithTitle:@"Mở Sileo cập nhật"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *action) {
        NSString *sileo = [NSString stringWithFormat:@"sileo://source/%@", repoURL];
        NSURL *url = [NSURL URLWithString:sileo];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
            if (!success) {
                NSURL *web = [NSURL URLWithString:repoURL];
                [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
            }
        }];
    }];
    UIAlertAction *later = [UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil];
    ADLogPresentAlert(nil, @"Có bản cập nhật mới", message, @[open, later]);
}

@end
