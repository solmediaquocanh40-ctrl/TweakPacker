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
@property (nonatomic, strong) UIView *selectedPill;
@property (nonatomic, assign) BOOL layingOutDots;
- (void)layoutTabDots;
@end

@implementation TPTabBarController

- (void)viewDidLoad {
    [super viewDidLoad];
    // Mọi theme chung bố cục chấm xanh: chữ tab chọn xanh ngọc, tab khác xám.
    self.tabBar.tintColor = [UIColor colorWithRed:0.06 green:0.79 blue:0.55 alpha:1.0];
    self.tabBar.unselectedItemTintColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.78 green:0.86 blue:0.81 alpha:1.0]
            : [UIColor colorWithRed:0.30 green:0.42 blue:0.37 alpha:1.0];
    }];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutTabDots];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.view setNeedsLayout];
}

// KHÔNG ghi đè tabBar:didSelectItem: — UITabBarController tự làm delegate
// nội bộ của tab bar, chen vào đường chọn tab làm app văng khi ấn tab khác
// (1.2.13). Đổi tab tự kích hoạt layout, viewDidLayoutSubviews vẽ lại chấm.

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
    // Chống tái nhập: sửa subview trong lúc layout từng làm tab bar tự
    // đánh dấu cần layout lại -> vòng lặp vô hạn -> app văng lúc mở.
    if (self.layingOutDots) return;
    self.layingOutDots = YES;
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
    if (buttons.count == 0) { self.layingOutDots = NO; return; }
    if (!self.tabDots) self.tabDots = [NSMutableArray array];
    while (self.tabDots.count < buttons.count) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
        dot.layer.cornerRadius = 3;
        dot.userInteractionEnabled = NO;
        [self.tabDots addObject:dot];
    }
    // Màu tạo một lần để so sánh được, tránh gán lại mỗi vòng layout.
    static UIColor *selColor, *unselColor, *pillColor;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        selColor = [UIColor colorWithRed:0.06 green:0.79 blue:0.55 alpha:1.0];
        unselColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.73 green:0.85 blue:0.78 alpha:1.0]
                : [UIColor colorWithRed:0.36 green:0.48 blue:0.42 alpha:1.0];
        }];
        pillColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.04 green:0.45 blue:0.31 alpha:0.45]
                : [UIColor colorWithRed:0.55 green:0.92 blue:0.76 alpha:0.55];
        }];
    });
    // 6 tab thì UIKit gom tab thừa vào nút More ở cuối.
    NSUInteger selectedButton = self.selectedIndex;
    if (selectedButton >= buttons.count) selectedButton = buttons.count - 1;
    if (!self.selectedPill) {
        self.selectedPill = [[UIView alloc] init];
        self.selectedPill.userInteractionEnabled = NO;
    }
    UIView *selBtn = buttons[selectedButton];
    CGFloat pillH = MIN(selBtn.frame.size.height - 8, 44);
    CGRect pillFrame = CGRectMake(selBtn.frame.origin.x + 4,
        CGRectGetMidY(selBtn.frame) - pillH / 2,
        selBtn.frame.size.width - 8, pillH);
    if (!CGRectEqualToRect(self.selectedPill.frame, pillFrame))
        self.selectedPill.frame = pillFrame;
    if (self.selectedPill.layer.cornerRadius != pillH / 2)
        self.selectedPill.layer.cornerRadius = pillH / 2;
    if (self.selectedPill.backgroundColor != pillColor)
        self.selectedPill.backgroundColor = pillColor;
    // Chỉ chèn khi chưa có trong tab bar hoặc đang nằm trên nút tab.
    NSUInteger pillIdx = [self.tabBar.subviews indexOfObject:self.selectedPill];
    NSUInteger selIdx = [self.tabBar.subviews indexOfObject:selBtn];
    if (pillIdx == NSNotFound || pillIdx > selIdx)
        [self.tabBar insertSubview:self.selectedPill belowSubview:selBtn];
    for (NSUInteger i = 0; i < self.tabDots.count; i++) {
        UIView *dot = self.tabDots[i];
        if (i >= buttons.count) {
            if (!dot.hidden) dot.hidden = YES;
            continue;
        }
        if (dot.hidden) dot.hidden = NO;
        UIView *button = buttons[i];
        // KHÔNG ẩn UIImageView trong vòng layout: UIKit bật lại ảnh nút
        // More khi layout nút, nuôi vòng layout bất đồng bộ. Icon tab đã
        // image:nil từ đầu nên không cần ẩn.
        // Chấm căn giữa tab, phía trên chữ, nằm gọn trong pill.
        BOOL selected = (i == selectedButton);
        CGFloat size = selected ? 13 : 12;
        CGRect dotFrame = CGRectMake(CGRectGetMidX(button.frame) - size / 2,
            CGRectGetMidY(button.frame) - 13 - size / 2, size, size);
        if (!CGRectEqualToRect(dot.frame, dotFrame)) dot.frame = dotFrame;
        if (dot.layer.cornerRadius != size / 2) dot.layer.cornerRadius = size / 2;
        UIColor *color = selected ? selColor : unselColor;
        if (dot.backgroundColor != color) dot.backgroundColor = color;
        if (dot.superview != self.tabBar) {
            [self.tabBar addSubview:dot];
        } else if ([self.tabBar.subviews indexOfObject:dot] <
                   [self.tabBar.subviews indexOfObject:button]) {
            [self.tabBar bringSubviewToFront:dot];
        }
    }
    self.layingOutDots = NO;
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

    navPackages.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Đã cài" image:nil tag:0];
    navBackups.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Kho" image:nil tag:1];
    navCheck.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Kiểm tra" image:nil tag:2];
    navAppTweak.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"App" image:nil tag:3];
    navHistory.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Nhật ký" image:nil tag:4];
    navSettings.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cài đặt" image:nil tag:5];
    // Nhãn tab ngắn chốt ở CẢ nav lẫn root VC: title dài của root VC
    // (vd "TweakPacker") từng ghi đè nhãn "Đã cài" trên tab bar.
    NSArray<NSString *> *tabTitles = @[@"Đã cài", @"Kho", @"Kiểm tra", @"App", @"Nhật ký", @"Cài đặt"];
    NSArray<UINavigationController *> *navs = @[navPackages, navBackups, navCheck, navAppTweak, navHistory, navSettings];
    for (NSUInteger i = 0; i < navs.count; i++) {
        UINavigationController *nav = navs[i];
        nav.tabBarItem.title = tabTitles[i];
        nav.tabBarItem.image = nil;
        nav.tabBarItem.titlePositionAdjustment = UIOffsetMake(0, 7);
        nav.topViewController.tabBarItem.title = tabTitles[i];
        nav.topViewController.tabBarItem.image = nil;
        nav.topViewController.tabBarItem.titlePositionAdjustment = UIOffsetMake(0, 7);
    }
    TPTabBarController *tabs = [[TPTabBarController alloc] init];
    tabs.viewControllers = @[navPackages, navBackups, navCheck, navAppTweak, navHistory, navSettings];
    self.window.rootViewController = tabs;
    [TPTheme applyTintToWindow:self.window];
    [self.window makeKeyAndVisible];
    // Kiểm tra cập nhật từ AD Repo: tối đa 1 lần/ngày, im lặng nếu không có bản mới.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ADLog checkForUpdatePackage:@"com.anhdang.tweakpacker"
                      currentVersion:@"1.2.14"
                             repoURL:@"https://solmedia13.github.io/ad-repo/"];
    });
    return YES;
}

@end
