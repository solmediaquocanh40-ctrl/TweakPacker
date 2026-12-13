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
        @"https://api.github.com/repos/AD-repo-vn/ad-log/issues"];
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
[self presentFallbackForLogFile:path package:packageID version:version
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
        @"%@\n\nHãy chia sẻ file log kèm mô tả lỗi.",
        [self deviceInfoString]];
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
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil];
    ADLogPresentAlert(viewController, title, message, @[share, cancel]);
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
