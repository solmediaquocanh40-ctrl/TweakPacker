#import "TPAppDelegate.h"
#import "TPPackageListViewController.h"
#import "TPAppTweakViewController.h"
#import "TPBackupListViewController.h"
#import "TPCheckViewController.h"
#import "TPHistoryViewController.h"
#import "TPSettingsViewController.h"
#import "TPTheme.h"
#import "ADLog/ADLog.h"

// Tab bar: mỗi tab có dấu chấm phía trên chữ tên tab — tab đang chọn
// chấm sáng ngọc lục bảo, tab khác chấm mờ, như ảnh mô tả.
@interface TPTabBarController : UITabBarController
@property (nonatomic, strong) NSMutableArray<UIView *> *tabDots;
@end

@implementation TPTabBarController

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *subview in self.tabBar.subviews) {
        if ([subview isKindOfClass:[UIControl class]] && subview.frame.size.width > 0) {
            [buttons addObject:subview];
        }
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
        if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    if (!self.tabDots) self.tabDots = [NSMutableArray array];
    while (self.tabDots.count < buttons.count) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 5, 5)];
        dot.layer.cornerRadius = 2.5;
        dot.userInteractionEnabled = NO;
        [self.tabBar addSubview:dot];
        [self.tabDots addObject:dot];
    }
    // 6 tab thì UIKit gom tab thừa vào nút More ở cuối.
    NSUInteger selectedButton = self.selectedIndex;
    if (buttons.count > 0 && selectedButton >= buttons.count) {
        selectedButton = buttons.count - 1;
    }
    for (NSUInteger i = 0; i < self.tabDots.count; i++) {
        UIView *dot = self.tabDots[i];
        if (i >= buttons.count) {
            dot.hidden = YES;
            continue;
        }
        dot.hidden = NO;
        CGRect frame = buttons[i].frame;
        // Chấm nằm ngay phía trên chữ tên tab (chữ ở đáy nút tab).
        dot.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMaxY(frame) - 21);
        BOOL selected = (i == selectedButton);
        dot.backgroundColor = selected
            ? [UIColor colorWithRed:0.10 green:0.72 blue:0.50 alpha:1.0]
            : [UIColor colorWithRed:0.10 green:0.72 blue:0.50 alpha:0.28];
        dot.transform = selected ? CGAffineTransformMakeScale(1.25, 1.25)
                                 : CGAffineTransformIdentity;
    }
}

@end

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

    TPTabBarController *tabs = [[TPTabBarController alloc] init];
    tabs.viewControllers = @[navPackages, navBackups, navCheck, navAppTweak, navHistory, navSettings];
    self.window.rootViewController = tabs;
    [TPTheme applyTintToWindow:self.window];
    [self.window makeKeyAndVisible];
    // Kiểm tra cập nhật từ AD Repo: tối đa 1 lần/ngày, im lặng nếu không có bản mới.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ADLog checkForUpdatePackage:@"com.anhdang.tweakpacker"
                      currentVersion:@"1.2.10"
                             repoURL:@"https://solmedia13.github.io/ad-repo/"];
    });
    return YES;
}

@end
