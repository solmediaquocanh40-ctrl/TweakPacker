#import "TPTheme.h"
#import "TPDebBuilder.h"
#import "TPLog.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const TPThemeModeKey = @"TPThemeMode";
static const NSInteger TPContainerTag = 7700;
static const NSInteger TPEmptyLabelTag = 7701;


// Nền gradient ngọc lục bảo đồng bộ ảnh mô tả: sáng mint, tối xanh ngọc sâu.
@interface TPGradientView : UIView
@property (nonatomic, assign) NSInteger mode;
@end
@implementation TPGradientView
+ (Class)layerClass { return [CAGradientLayer class]; }
- (void)setMode:(NSInteger)mode { _mode = mode; [self refresh]; }
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self refresh];
}
- (void)refresh {
    BOOL dark = self.mode != 8 && self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSArray *light, *darkColors;
    switch (self.mode) {
        case 3: light=@[(id)[UIColor colorWithRed:.86 green:.93 blue:1 alpha:1].CGColor,(id)[UIColor colorWithRed:.72 green:.85 blue:1 alpha:1].CGColor];
                darkColors=@[(id)[UIColor colorWithRed:.02 green:.07 blue:.18 alpha:1].CGColor,(id)[UIColor colorWithRed:.03 green:.14 blue:.30 alpha:1].CGColor]; break;
        case 4: light=@[(id)[UIColor colorWithRed:.93 green:.89 blue:1 alpha:1].CGColor,(id)[UIColor colorWithRed:.84 green:.76 blue:1 alpha:1].CGColor];
                darkColors=@[(id)[UIColor colorWithRed:.10 green:.05 blue:.20 alpha:1].CGColor,(id)[UIColor colorWithRed:.18 green:.08 blue:.32 alpha:1].CGColor]; break;
        case 5: light=@[(id)[UIColor colorWithRed:1 green:.93 blue:.84 alpha:1].CGColor,(id)[UIColor colorWithRed:1 green:.84 blue:.66 alpha:1].CGColor];
                darkColors=@[(id)[UIColor colorWithRed:.20 green:.10 blue:.02 alpha:1].CGColor,(id)[UIColor colorWithRed:.32 green:.16 blue:.03 alpha:1].CGColor]; break;
        case 6: light=@[(id)[UIColor colorWithRed:1 green:.89 blue:.94 alpha:1].CGColor,(id)[UIColor colorWithRed:1 green:.78 blue:.87 alpha:1].CGColor];
                darkColors=@[(id)[UIColor colorWithRed:.20 green:.05 blue:.12 alpha:1].CGColor,(id)[UIColor colorWithRed:.32 green:.08 blue:.20 alpha:1].CGColor]; break;
        default: light=@[(id)[UIColor colorWithRed:.89 green:.98 blue:.93 alpha:1].CGColor,(id)[UIColor colorWithRed:.76 green:.95 blue:.85 alpha:1].CGColor];
                 darkColors=@[(id)[UIColor colorWithRed:.015 green:.13 blue:.09 alpha:1].CGColor,(id)[UIColor colorWithRed:.005 green:.07 blue:.045 alpha:1].CGColor]; break;
    }
    CAGradientLayer *layer = (CAGradientLayer *)self.layer;
    layer.colors = dark ? darkColors : light;
    layer.startPoint = CGPointMake(0, 0);
    layer.endPoint = CGPointMake(0, 1);
}
@end

@implementation TPTheme

+ (NSInteger)currentMode {
    // Mặc định ngọc lục bảo (đồng bộ ảnh mô tả trên AD Repo); anh chọn
    // chế độ khác trong Cài đặt thì tôn trọng lựa chọn đã lưu.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults boolForKey:@"TPThemeEmeraldDefaultV2"]) {
        [defaults setBool:YES forKey:@"TPThemeEmeraldDefaultV2"];
        if ([defaults integerForKey:TPThemeModeKey] == 0) [defaults setInteger:2 forKey:TPThemeModeKey];
    }
    return [defaults integerForKey:TPThemeModeKey];
}

+ (void)setMode:(NSInteger)mode {
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:TPThemeModeKey];
    TPLog(@"Doi nen ung dung: che do %ld", (long)mode);
}

+ (NSArray<NSString *> *)modeNames {
    return @[@"Theo hệ thống", @"Đen tuyền", @"Ngọc lục bảo", @"Xanh dương", @"Tím", @"Cam", @"Hồng", @"Ảnh tuỳ chọn", @"Sáng mint"];
}

#pragma mark - Ảnh nền

+ (NSString *)backgroundImagePath {
    return [[TPDebBuilder outputDirectory] stringByAppendingPathComponent:@"theme-background.jpg"];
}

+ (void)saveBackgroundImage:(UIImage *)image {
    NSData *data = UIImageJPEGRepresentation(image, 0.85);
    [data writeToFile:[self backgroundImagePath] atomically:YES];
}

+ (UIImage *)backgroundImage {
    return [UIImage imageWithContentsOfFile:[self backgroundImagePath]];
}

+ (void)removeBackgroundImage {
    [[NSFileManager defaultManager] removeItemAtPath:[self backgroundImagePath] error:nil];
    if ([self currentMode] == 7) [self setMode:0];
}

#pragma mark - Màu nền

+ (UIColor *)dynamicColorWithLight:(UIColor *)light dark:(UIColor *)dark {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

+ (UIColor *)backgroundColorForMode:(NSInteger)mode tableStyle:(UITableViewStyle)style {
    switch (mode) {
        case 1:
            return [UIColor blackColor];
        case 8:
            return [UIColor colorWithRed:0.87 green:0.97 blue:0.92 alpha:1.0];
        case 2:
            return [self dynamicColorWithLight:[UIColor colorWithRed:0.87 green:0.97 blue:0.92 alpha:1.0]
                                          dark:[UIColor colorWithRed:0.01 green:0.10 blue:0.07 alpha:1.0]];
        case 3:
            return [self dynamicColorWithLight:[UIColor colorWithRed:0.88 green:0.93 blue:1.0 alpha:1.0]
                                          dark:[UIColor colorWithRed:0.04 green:0.09 blue:0.18 alpha:1.0]];
        case 4:
            return [self dynamicColorWithLight:[UIColor colorWithRed:0.94 green:0.90 blue:1.0 alpha:1.0]
                                          dark:[UIColor colorWithRed:0.11 green:0.06 blue:0.20 alpha:1.0]];
        case 5:
            return [self dynamicColorWithLight:[UIColor colorWithRed:1.0 green:0.93 blue:0.84 alpha:1.0]
                                          dark:[UIColor colorWithRed:0.20 green:0.11 blue:0.03 alpha:1.0]];
        case 6:
            return [self dynamicColorWithLight:[UIColor colorWithRed:1.0 green:0.89 blue:0.94 alpha:1.0]
                                          dark:[UIColor colorWithRed:0.20 green:0.06 blue:0.12 alpha:1.0]];
        default:
            return style == UITableViewStylePlain ? [UIColor systemBackgroundColor] : [UIColor systemGroupedBackgroundColor];
    }
}

+ (UIColor *)accentColorForMode:(NSInteger)mode {
    switch (mode) {
        case 2: case 8: return [UIColor colorWithRed:0.02 green:0.72 blue:0.47 alpha:1.0];
        case 3: return [UIColor systemBlueColor];
        case 4: return [UIColor systemPurpleColor];
        case 5: return [UIColor systemOrangeColor];
        case 6: return [UIColor systemPinkColor];
        default: return nil;
    }
}

+ (void)applyTintToWindow:(UIWindow *)window {
    NSInteger mode = [self currentMode];
    window.tintColor = [self accentColorForMode:mode];
    window.overrideUserInterfaceStyle = (mode == 8) ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;
    if ((mode >= 2 && mode <= 6) || mode == 8) {
        UIColor *bar = [self dynamicColorWithLight:[UIColor colorWithRed:0.88 green:0.97 blue:0.92 alpha:0.82]
                                              dark:[UIColor colorWithRed:0.02 green:0.16 blue:0.11 alpha:0.82]];
        UITabBarAppearance *tabAppearance = [[UITabBarAppearance alloc] init];
        [tabAppearance configureWithTransparentBackground];
        tabAppearance.backgroundColor = bar;
        tabAppearance.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
        [UITabBar appearance].standardAppearance = tabAppearance;
        if (@available(iOS 15.0, *)) [UITabBar appearance].scrollEdgeAppearance = tabAppearance;
        UINavigationBarAppearance *navAppearance = [[UINavigationBarAppearance alloc] init];
        [navAppearance configureWithTransparentBackground];
        navAppearance.backgroundColor = bar;
        navAppearance.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
        [UINavigationBar appearance].standardAppearance = navAppearance;
        [UINavigationBar appearance].scrollEdgeAppearance = navAppearance;
        [UIToolbar appearance].barTintColor = bar;
        [UIToolbar appearance].translucent = YES;
    }
}

+ (void)applyTintToAllWindows {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in [(UIWindowScene *)scene windows]) {
            [self applyTintToWindow:window];
        }
    }
}

#pragma mark - Áp nền

+ (UIView *)imageContainerWithImage:(UIImage *)image {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
    container.tag = TPContainerTag;
    UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
    imageView.contentMode = UIViewContentModeScaleAspectFill;
    imageView.clipsToBounds = YES;
    imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    imageView.frame = container.bounds;
    [container addSubview:imageView];
    UIView *dim = [[UIView alloc] initWithFrame:container.bounds];
    dim.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.22];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [container addSubview:dim];
    return container;
}

+ (BOOL)imageModeActive {
    return [self currentMode] == 7 && [self backgroundImage] != nil;
}

+ (void)applyToTableView:(UITableView *)tableView {
    if ([self imageModeActive]) {
        tableView.backgroundColor = [UIColor clearColor];
        tableView.backgroundView = [self imageContainerWithImage:[self backgroundImage]];
        return;
    }
    NSInteger mode = [self currentMode];
    if (mode == 7) mode = 0;
    if ((mode >= 2 && mode <= 6) || mode == 8) {
        // Gradient + thẻ/hàng trong suốt nhẹ như ảnh mô tả. Sáng mint: thẻ trắng rõ.
        tableView.backgroundColor = [UIColor clearColor];
        TPGradientView *gradient = [[TPGradientView alloc] initWithFrame:tableView.bounds];
        gradient.mode = mode;
        gradient.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        tableView.backgroundView = gradient;
        UIColor *card = (mode == 8) ? [[UIColor whiteColor] colorWithAlphaComponent:0.92]
            : [self dynamicColorWithLight:[[UIColor whiteColor] colorWithAlphaComponent:0.72]
                                               dark:[UIColor colorWithRed:0.05 green:0.20 blue:0.14 alpha:0.55]];
        [UITableViewCell appearance].backgroundColor = card;
        for (UITableViewCell *cell in tableView.visibleCells) {
            cell.backgroundColor = card;
            cell.contentView.backgroundColor = [UIColor clearColor];
        }
        tableView.separatorColor = [self dynamicColorWithLight:[UIColor colorWithRed:0.05 green:0.45 blue:0.32 alpha:0.18]
                                                           dark:[UIColor colorWithRed:0.4 green:0.9 blue:0.7 alpha:0.16]];
        return;
    }
    tableView.backgroundView = nil;
    [UITableViewCell appearance].backgroundColor = nil;
    tableView.backgroundColor = [self backgroundColorForMode:mode tableStyle:tableView.style];
}

+ (void)setEmptyMessage:(NSString *)message forTableView:(UITableView *)tableView {
    if ([self imageModeActive]) {
        if (tableView.backgroundView == nil || tableView.backgroundView.tag != TPContainerTag) {
            [self applyToTableView:tableView];
        }
        UIView *container = tableView.backgroundView;
        UILabel *label = (UILabel *)[container viewWithTag:TPEmptyLabelTag];
        if (message.length == 0) {
            label.hidden = YES;
            return;
        }
        if (!label) {
            label = [[UILabel alloc] init];
            label.tag = TPEmptyLabelTag;
            label.numberOfLines = 0;
            label.textAlignment = NSTextAlignmentCenter;
            label.font = [UIFont systemFontOfSize:15];
            label.textColor = [UIColor whiteColor];
            label.shadowColor = [[UIColor blackColor] colorWithAlphaComponent:0.6];
            label.shadowOffset = CGSizeMake(0, 1);
            label.translatesAutoresizingMaskIntoConstraints = NO;
            [container addSubview:label];
            [NSLayoutConstraint activateConstraints:@[
                [label.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
                [label.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
                [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:container.leadingAnchor constant:24],
                [label.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-24],
            ]];
        }
        label.text = message;
        label.hidden = NO;
        return;
    }
    if (message.length == 0) {
        tableView.backgroundView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] init];
    label.text = message;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = [UIColor secondaryLabelColor];
    tableView.backgroundView = label;
}

@end

#pragma mark - Mở thư mục

@implementation TPOpenFolder

+ (void)presentFromViewController:(UIViewController *)viewController path:(NSString *)path anchorView:(UIView *)anchorView {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Mở thư mục" message:path preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Mở trong Filza" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *encoded = [path stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
        NSURL *url = [NSURL URLWithString:[@"filza://view" stringByAppendingString:encoded ?: path]];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
            if (!success) {
                [UIPasteboard generalPasteboard].string = path;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Chưa mở được Filza" message:@"Có thể máy chưa cài Filza. Em đã sao chép đường dẫn, anh dán vào Filza/Files là tới nơi." preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [viewController presentViewController:alert animated:YES completion:nil];
            }
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Mở trong Files" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *encoded = [path stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]];
        NSURL *url = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:encoded ?: path]];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Sao chép đường dẫn" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = path;
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = anchorView ?: viewController.view;
    sheet.popoverPresentationController.sourceRect = anchorView ? anchorView.bounds : CGRectMake(viewController.view.bounds.size.width / 2.0, viewController.view.bounds.size.height / 2.0, 1, 1);
    [viewController presentViewController:sheet animated:YES completion:nil];
}

@end


// Delegate cho vuốt mép trái quay lại (interactive pop): nút quay lại tự chế +
// hidesBackButton làm gesture mặc định bị chặn, nên phải tự cho phép khi
// ngăn xếp có hơn 1 màn. Vuốt xoá hàng là vuốt trái trên hàng, không đụng
// gesture mép trái này.
@interface TPInteractivePopDelegate : NSObject <UIGestureRecognizerDelegate>
@end
@implementation TPInteractivePopDelegate
+ (instancetype)shared {
    static TPInteractivePopDelegate *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[TPInteractivePopDelegate alloc] init]; });
    return shared;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    UIView *view = gestureRecognizer.view;
    UIResponder *responder = view;
    while (responder && ![responder isKindOfClass:[UINavigationController class]]) {
        responder = responder.nextResponder;
    }
    UINavigationController *nav = (UINavigationController *)responder;
    return nav.viewControllers.count > 1;
}
@end

@implementation UIViewController (TPBackButton)

- (void)tp_backTapped {
    UINavigationController *nav = self.navigationController;
    if (nav && nav.viewControllers.count > 1 && nav.topViewController == self) {
        [nav popViewControllerAnimated:YES];
    } else if (self.presentingViewController || (nav && nav.presentingViewController)) {
        [self dismissViewControllerAnimated:YES completion:nil];
    } else if (nav && nav.viewControllers.count > 1) {
        [nav popViewControllerAnimated:YES];
    }
}

- (void)tp_installBackButtonIfNeeded {
    UINavigationController *nav = self.navigationController;
    if (!nav) return;
    nav.interactivePopGestureRecognizer.enabled = YES;
    nav.interactivePopGestureRecognizer.delegate = [TPInteractivePopDelegate shared];
    BOOL pushed = nav.viewControllers.count > 1 && nav.viewControllers.firstObject != self;
    BOOL modalRoot = nav.viewControllers.firstObject == self &&
        (self.presentingViewController != nil || nav.presentingViewController != nil);
    if (!pushed && !modalRoot) return; // màn gốc của tab: giữ nguyên nút chức năng
    NSMutableArray<UIBarButtonItem *> *items =
        [NSMutableArray arrayWithArray:self.navigationItem.leftBarButtonItems ?: @[]];
    for (UIBarButtonItem *item in items) {
        if (item.tag == 99123) return; // đã gắn rồi
        if (modalRoot && ([item.title isEqualToString:@"Huỷ"] ||
                          [item.title isEqualToString:@"Đóng"] ||
                          [item.title isEqualToString:@"Quay lại"])) return;
    }
    UIBarButtonItem *back = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"chevron.left"]
                style:UIBarButtonItemStylePlain target:self action:@selector(tp_backTapped)];
    back.title = pushed ? @"Quay lại" : @"Đóng";
    back.tag = 99123;
    back.accessibilityLabel = pushed ? @"Quay lại" : @"Đóng";
    [items insertObject:back atIndex:0];
    self.navigationItem.leftBarButtonItems = items;
    self.navigationItem.hidesBackButton = YES; // dùng nút rõ ràng của mình, tránh trùng 2 nút
}

@end
