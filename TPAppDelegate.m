#import "TPAppDelegate.h"
#import "TPPackageListViewController.h"
#import "TPAppTweakViewController.h"
#import "TPBackupListViewController.h"
#import "TPCheckViewController.h"
#import "TPHistoryViewController.h"
#import "TPSettingsViewController.h"
#import "TPTheme.h"
#import "ADLog/ADLog.h"

// Tab bar theo ý anh: BỎ biểu tượng tròn/vuông của tab, chỉ giữ chấm
// tròn xanh ngọc trên chữ tên tab, căn giữa theo từng tab (kể cả nút
// More). Tab đang chọn chấm sáng ngọc lục bảo, tab khác chấm xanh ngọc
// mờ. Chấm vẽ SAU CÙNG và luôn đưa lên mặt trước nhất của tab bar.
@interface TPTabBarController : UITabBarController
@property (nonatomic, strong) NSMutableArray<UIView *> *tabDots;
- (void)layoutTabDots;
@end

@implementation TPTabBarController

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutTabDots];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.view setNeedsLayout];
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    [super tabBar:tabBar didSelectItem:item];
    // Đổi tab: vẽ lại chấm ngay ở vòng layout kế tiếp.
    dispatch_async(dispatch_get_main_queue(), ^{ [self layoutTabDots]; });
}

// Nhãn chữ tên tab nằm trong nút tab: tìm UILabel thấp nhất trong nút.
- (UILabel *)titleLabelInButton:(UIView *)button {
    UILabel *found = nil;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:[UILabel class]] && sub.frame.size.height > 0) {
            if (!found || sub.frame.origin.y > found.frame.origin.y) found = (UILabel *)sub;
        }
    }
    return found;
}

- (void)layoutTabDots {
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
    if (buttons.count == 0) return;
    if (!self.tabDots) self.tabDots = [NSMutableArray array];
    while (self.tabDots.count < buttons.count) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
        dot.layer.cornerRadius = 3;
        dot.userInteractionEnabled = NO;
        [self.tabDots addObject:dot];
    }
    // 6 tab thì UIKit gom tab thừa vào nút More ở cuối.
    NSUInteger selectedButton = self.selectedIndex;
    if (selectedButton >= buttons.count) selectedButton = buttons.count - 1;
    for (NSUInteger i = 0; i < self.tabDots.count; i++) {
        UIView *dot = self.tabDots[i];
        if (i >= buttons.count) {
            dot.hidden = YES;
            continue;
        }
        dot.hidden = NO;
        UIView *button = buttons[i];
        // Bỏ biểu tượng tab (kể cả biểu tượng hệ thống của nút More):
        // chỉ còn chấm xanh ngọc + chữ tên tab.
        for (UIView *sub in button.subviews) {
            if ([sub isKindOfClass:[UIImageView class]]) sub.hidden = YES;
        }
        UILabel *label = [self titleLabelInButton:button];
        CGFloat centerX = CGRectGetMidX(button.frame);
        CGFloat centerY;
        if (label) {
            // Ngay phía trên chữ tên tab — không còn biểu tượng phía trên.
            CGRect labelFrame = [button convertRect:label.frame toView:self.tabBar];
            centerX = CGRectGetMidX(labelFrame);
            centerY = CGRectGetMinY(labelFrame) - 11;
        } else {
            centerY = CGRectGetMaxY(button.frame) - 20;
        }
        BOOL selected = (i == selectedButton);
        CGFloat size = selected ? 13 : 12;
        dot.frame = CGRectMake(centerX - size / 2, centerY - size / 2, size, size);
        dot.layer.cornerRadius = size / 2;
        // Màu chấm đúng hình mẫu: tab chọn xanh ngọc sáng, tab khác
        // xanh nhạt (nền tối) / xám xanh (nền sáng mint).
        dot.backgroundColor = selected
            ? [UIColor colorWithRed:0.06 green:0.79 blue:0.55 alpha:1.0]
            : [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                  return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                      ? [UIColor colorWithRed:0.73 green:0.85 blue:0.78 alpha:1.0]
                      : [UIColor colorWithRed:0.36 green:0.48 blue:0.42 alpha:1.0];
              }];
        // Luôn nằm trên cùng, không bị nút tab/biểu tượng che.
        [self.tabBar addSubview:dot];
        [self.tabBar bringSubviewToFront:dot];
    }
}

@end

@implementation TPAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

    TPPackageListViewController *packages = [[TPPackageListViewController alloc] init];
    packages.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Đã cài" image:nil tag:0];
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
                      currentVersion:@"1.2.12"
                             repoURL:@"https://solmedia13.github.io/ad-repo/"];
    });
    return YES;
}

@end
