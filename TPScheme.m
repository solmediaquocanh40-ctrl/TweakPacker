#import "TPScheme.h"
#import "TPDpkg.h"
#import "TPLog.h"
#include <unistd.h>

@implementation TPSchemeUtil

+ (NSString *)nameForScheme:(TPScheme)scheme {
    switch (scheme) {
        case TPSchemeRootless: return @"Rootless";
        case TPSchemeRoothide: return @"Roothide";
        case TPSchemeRootful:  return @"Rootful";
        default:               return @"Chưa rõ dạng";
    }
}

+ (TPScheme)deviceScheme {
    static TPScheme cached = TPSchemeUnknown;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *prefix = [TPDpkg jbPrefix];
        // Bang chung: dich cua symlink /var/jb (Dopamine: /var/jb ->
        // /private/preboot/.../dopamine-XXX/procursus).
        char target[1024];
        ssize_t len = readlink("/var/jb", target, sizeof(target) - 1);
        NSString *varJbTarget = nil;
        if (len > 0) { target[len] = '\0'; varJbTarget = [NSString stringWithUTF8String:target]; }
        BOOL varJbExists = [TPDpkg pathExistsAt:@"/var/jb/Library/dpkg/status"];
        BOOL libroothide = [TPDpkg pathExistsAt:
            [prefix stringByAppendingString:@"/usr/lib/libroothide.dylib"]] ||
            [TPDpkg pathExistsAt:@"/.jbroot"];
        BOOL jbrootRandom = [prefix containsString:@".jbroot-"];
        BOOL dopamineMark = [prefix containsString:@"/dopamine-"] ||
            [varJbTarget containsString:@"/dopamine-"];
        if (prefix.length == 0) {
            cached = TPSchemeRootful;
        } else if (varJbExists && !libroothide) {
            // Co /var/jb + dpkg status, khong dau hieu roothide = rootless
            // (Dopamine ke ca khi jbroot canonical nam trong preboot).
            cached = TPSchemeRootless;
        } else if (jbrootRandom || libroothide) {
            cached = TPSchemeRoothide;
        } else if ([prefix isEqualToString:@"/var/jb"] || dopamineMark) {
            cached = TPSchemeRootless;
        } else {
            cached = TPSchemeRoothide;
        }
        TPLog(@"Nhan dien dang may: %@ (jbPrefix '%@', /var/jb -> '%@', varJbStatus %d, libroothide %d, jbrootRandom %d, dopamine %d)",
              [TPSchemeUtil nameForScheme:cached], prefix,
              varJbTarget ?: @"(khong co)", varJbExists, libroothide,
              jbrootRandom, dopamineMark);
    });
    return cached;
}

+ (NSString *)architectureForScheme:(TPScheme)scheme {
    switch (scheme) {
        case TPSchemeRootless: return @"iphoneos-arm64";
        case TPSchemeRoothide: return @"iphoneos-arm64e";
        case TPSchemeRootful:  return @"iphoneos-arm";
        default:               return @"iphoneos-arm64";
    }
}

+ (TPScheme)schemeForArchitecture:(NSString *)architecture paths:(NSArray<NSString *> *)paths {
    BOOL hasVarJb = NO;
    BOOL hasPlainLibrary = NO;
    for (NSString *path in paths) {
        NSString *p = [path hasPrefix:@"./"] ? [path substringFromIndex:2] : path;
        if ([p hasPrefix:@"var/jb/"]) hasVarJb = YES;
        if ([p hasPrefix:@"Library/"] || [p hasPrefix:@"Applications/"] || [p hasPrefix:@"usr/"]) hasPlainLibrary = YES;
    }
    NSString *arch = architecture.lowercaseString ?: @"";
    if (hasVarJb) return TPSchemeRootless;
    if ([arch isEqualToString:@"iphoneos-arm64e"]) return TPSchemeRoothide;
    if ([arch isEqualToString:@"iphoneos-arm"]) return TPSchemeRootful;
    if ([arch isEqualToString:@"iphoneos-arm64"] && hasPlainLibrary) return TPSchemeRootless;
    if (hasPlainLibrary) return TPSchemeRootful;
    return TPSchemeUnknown;
}

+ (UIView *)badgeViewForScheme:(TPScheme)scheme {
    UILabel *label = [[UILabel alloc] init];
    label.text = [NSString stringWithFormat:@" %@ ", [self nameForScheme:scheme]];
    label.font = [UIFont boldSystemFontOfSize:10.5];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.layer.cornerRadius = 9.0;
    label.layer.masksToBounds = YES;
    [label sizeToFit];
    CGRect frame = label.frame;
    frame.size.width += 8.0;
    frame.size.height = 18.0;
    label.frame = frame;
    return label;
}

+ (UIView *)accessoryViewForScheme:(TPScheme)scheme trailingSymbol:(NSString *)symbol {
    UIView *badge = [self badgeViewForScheme:scheme];
    if (symbol.length == 0) return badge;
    UILabel *trailing = [[UILabel alloc] init];
    trailing.text = symbol;
    trailing.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    trailing.textColor = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
    [trailing sizeToFit];
    CGFloat width = badge.frame.size.width + 6.0 + trailing.frame.size.width;
    CGFloat height = MAX(badge.frame.size.height, trailing.frame.size.height);
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    badge.frame = CGRectMake(0, (height - badge.frame.size.height) / 2.0, badge.frame.size.width, badge.frame.size.height);
    trailing.frame = CGRectMake(badge.frame.size.width + 6.0, (height - trailing.frame.size.height) / 2.0,
                                 trailing.frame.size.width, trailing.frame.size.height);
    [container addSubview:badge];
    [container addSubview:trailing];
    return container;
}

@end
