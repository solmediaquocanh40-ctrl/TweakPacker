#import "TPAppDelegate.h"
#import "TPPackageListViewController.h"
#import "TPAppTweakViewController.h"
#import "TPBackupListViewController.h"
#import "TPCheckViewController.h"
#import "TPHistoryViewController.h"
#import "TPSettingsViewController.h"
#import "TPTheme.h"
#import "ADLog/ADLog.h"

@implementation TPAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

    TPPackageListViewController *packages = [[TPPackageListViewController alloc] init];
    packages.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Đã cài" image:[UIImage systemImageNamed:@"list.bullet"] tag:0];
    UINavigationController *navPackages = [[UINavigationController alloc] initWithRootViewController:packages];

    TPBackupListViewController *backups = [[TPBackupListViewController alloc] init];
    UINavigationController *navBackups = [[UINavigationController alloc] initWithRootViewController:backups];

    TPCheckViewController *check = [[TPCheckViewController alloc] init];
    UINavigationController *navCheck = [[UINavigationController alloc] initWithRootViewController:check];

    TPAppTweakViewController *appTweak = [[TPAppTweakViewController alloc] init];
    UINavigationController *navAppTweak = [[UINavigationController alloc] initWithRootViewController:appTweak];

    TPHistoryViewController *history = [[TPHistoryViewController alloc] init];
    UINavigationController *navHistory = [[UINavigationController alloc] initWithRootViewController:history];

    TPSettingsViewController *settings = [[TPSettingsViewController alloc] init];
    UINavigationController *navSettings = [[UINavigationController alloc] initWithRootViewController:settings];

    // Tab bar bản cũ như anh chốt: biểu tượng + nhãn đầy đủ, không chấm xanh.
    NSArray<NSString *> *tabTitles = @[@"Đã cài", @"Kho backup", @"Kiểm tra .deb", @"App & Tweak", @"Nhật ký", @"Cài đặt"];
    NSArray<NSString *> *tabIcons = @[@"list.bullet", @"archivebox", @"checkmark.shield", @"puzzlepiece.extension", @"clock.arrow.circlepath", @"gearshape"];
    NSArray<UINavigationController *> *navs = @[navPackages, navBackups, navCheck, navAppTweak, navHistory, navSettings];
    for (NSUInteger i = 0; i < navs.count; i++) {
        UIImage *icon = [UIImage systemImageNamed:tabIcons[i]];
        navs[i].tabBarItem = [[UITabBarItem alloc] initWithTitle:tabTitles[i] image:icon tag:(NSInteger)i];
        navs[i].topViewController.tabBarItem = [[UITabBarItem alloc] initWithTitle:tabTitles[i] image:icon tag:(NSInteger)i];
    }
    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = navs;
    self.window.rootViewController = tabs;
    [TPTheme applyTintToWindow:self.window];
    [self.window makeKeyAndVisible];
    // Kiểm tra cập nhật từ AD Repo: tối đa 1 lần/ngày, im lặng nếu không có bản mới.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ADLog checkForUpdatePackage:@"com.anhdang.tweakpacker"
                      currentVersion:@"1.2.15"
                             repoURL:@"https://ad-repo-vn.github.io/ad-repo/"];
    });
    return YES;
}

@end
