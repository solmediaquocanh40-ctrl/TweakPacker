#import "TPDpkg.h"
#import "TPLog.h"
#import "TPHelperClient.h"
#include <sys/stat.h>
#include <stdlib.h>

@implementation TPPackage
@end

@interface TPDpkg ()
+ (NSString *)absolutePath:(NSString *)suffix;
+ (TPPackage *)packageFromStanza:(NSString *)stanza;
+ (NSString *)findIconPathForPackage:(TPPackage *)package;
@end

@implementation TPDpkg

+ (NSString *)jbPrefix {
    static NSString *prefix = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        struct stat st;
        prefix = @"";
        // 1) Suy jbroot tu duong dan app: <jbroot>/Applications/TweakPacker.app
        //    (rootless: /var/jb, roothide Relaxin: duong dan ngau nhien,
        //     rootful: /Applications -> ung vien "/" -> coi la rootful "").
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        NSString *bundlePath = [NSBundle mainBundle].bundlePath;
        if (bundlePath.length > 0) {
            NSString *root = [[bundlePath stringByDeletingLastPathComponent]
                              stringByDeletingLastPathComponent];
            if (root.length > 1) [candidates addObject:root];
        }
        NSString *exePath = [NSBundle mainBundle].executablePath;
        if (exePath.length > 0) {
            NSString *root = [[[exePath stringByDeletingLastPathComponent]
                               stringByDeletingLastPathComponent]
                              stringByDeletingLastPathComponent];
            if (root.length > 1 && ![candidates containsObject:root]) {
                [candidates addObject:root];
            }
        }
        const char *envRoot = getenv("JBROOT");
        if (envRoot && envRoot[0] == '/') {
            NSString *root = [NSString stringWithUTF8String:envRoot];
            if (root.length > 1 && ![candidates containsObject:root]) {
                [candidates addObject:root];
            }
        }
        // 1.2.5: uu tien /var/jb TRUOC. Tren Dopamine, bundlePath bi
        // canonical hoa thanh /private/preboot/.../dopamine-XXX/procursus
        // nen ung vien suy tu app thang truoc, prefix thanh duong dan
        // preboot va deviceScheme ket luan nham Roothide. /var/jb ton tai
        // + co dpkg status = rootless chac chan, lay lam prefix chuan.
        if (lstat("/var/jb/Library/dpkg/status", &st) == 0) {
            prefix = @"/var/jb";
            return;
        }
        [candidates addObject:@"/var/jb"];
        for (NSString *candidate in candidates) {
            NSString *status = [candidate stringByAppendingString:@"/Library/dpkg/status"];
            if (lstat([status fileSystemRepresentation], &st) == 0) {
                prefix = candidate;
                break;
            }
        }
    });
    return prefix;
}

+ (NSString *)absolutePath:(NSString *)suffix {
    return [[self jbPrefix] stringByAppendingString:suffix];
}

+ (NSString *)dpkgInfoDirectory {
    return [self absolutePath:@"/Library/dpkg/info"];
}

+ (BOOL)pathExistsAt:(NSString *)path {
    struct stat st;
    return lstat([path fileSystemRepresentation], &st) == 0;
}

+ (NSString *)realPathForListedPath:(NSString *)listedPath {
    if ([self pathExistsAt:listedPath]) return listedPath;
    NSString *prefix = [self jbPrefix];
    if (prefix.length > 0) {
        NSString *candidate = [prefix stringByAppendingString:listedPath];
        if ([self pathExistsAt:candidate]) return candidate;
    }
    return nil;
}

+ (NSString *)debPathForListedPath:(NSString *)listedPath {
    NSString *p = listedPath;
    if ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    if ([p hasPrefix:@"var/jb/"]) p = [p substringFromIndex:7];
    return p;
}

+ (NSString *)packageCachePath {
    return @"/var/mobile/Documents/TweakPacker-packages-cache.json";
}

+ (NSDictionary *)serializePackage:(TPPackage *)pkg {
    return @{
        @"packageID": pkg.packageID ?: @"", @"displayName": pkg.displayName ?: @"",
        @"version": pkg.version ?: @"", @"architecture": pkg.architecture ?: @"",
        @"section": pkg.section ?: @"", @"author": pkg.author ?: @"",
        @"dependsRaw": pkg.dependsRaw ?: @"", @"conflictsRaw": pkg.conflictsRaw ?: @"",
        @"shortDescription": pkg.shortDescription ?: @"", @"iconField": pkg.iconField ?: @"",
        @"controlText": pkg.controlText ?: @"", @"listedPaths": pkg.listedPaths ?: @[],
        @"isTweak": @(pkg.isTweak), @"totalSize": @(pkg.totalSize),
        @"fileCount": @(pkg.fileCount), @"sizeComputed": @(pkg.sizeComputed),
    };
}

+ (TPPackage *)deserializePackage:(NSDictionary *)dict {
    TPPackage *pkg = [[TPPackage alloc] init];
    pkg.packageID = dict[@"packageID"] ?: @"";
    pkg.displayName = dict[@"displayName"] ?: pkg.packageID;
    pkg.version = dict[@"version"] ?: @"";
    pkg.architecture = dict[@"architecture"] ?: @"";
    pkg.section = dict[@"section"] ?: @"";
    pkg.author = dict[@"author"] ?: @"";
    pkg.dependsRaw = dict[@"dependsRaw"] ?: @"";
    pkg.conflictsRaw = dict[@"conflictsRaw"] ?: @"";
    pkg.shortDescription = dict[@"shortDescription"] ?: @"";
    pkg.iconField = dict[@"iconField"] ?: @"";
    pkg.controlText = dict[@"controlText"] ?: @"";
    pkg.listedPaths = dict[@"listedPaths"] ?: @[];
    pkg.isTweak = [dict[@"isTweak"] boolValue];
    pkg.totalSize = [dict[@"totalSize"] unsignedLongLongValue];
    pkg.fileCount = [dict[@"fileCount"] unsignedIntegerValue];
    pkg.sizeComputed = [dict[@"sizeComputed"] boolValue];
    return pkg;
}

+ (NSString *)iconCacheDirectory {
    return @"/var/mobile/Documents/TweakPacker-icon-cache-v2";
}

+ (unsigned long long)startupCacheSizeBytes {
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long total = 0;
    NSDictionary *attrs = [fm attributesOfItemAtPath:[self packageCachePath] error:nil];
    total += [attrs[NSFileSize] unsignedLongLongValue];
    for (NSString *file in [fm contentsOfDirectoryAtPath:[self iconCacheDirectory] error:nil] ?: @[]) {
        NSDictionary *a = [fm attributesOfItemAtPath:
            [[self iconCacheDirectory] stringByAppendingPathComponent:file] error:nil];
        total += [a[NSFileSize] unsignedLongLongValue];
    }
    return total;
}

+ (void)pruneStartupCacheIfNeeded {
    const unsigned long long cap = 20ULL * 1024 * 1024;
    if ([self startupCacheSizeBytes] <= cap) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    for (NSString *file in [fm contentsOfDirectoryAtPath:[self iconCacheDirectory] error:nil] ?: @[]) {
        [files addObject:[[self iconCacheDirectory] stringByAppendingPathComponent:file]];
    }
    [files sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSDate *da = [fm attributesOfItemAtPath:a error:nil][NSFileModificationDate];
        NSDate *db = [fm attributesOfItemAtPath:b error:nil][NSFileModificationDate];
        return [da compare:db];
    }];
    for (NSString *path in files) {
        if ([self startupCacheSizeBytes] <= cap) break;
        [fm removeItemAtPath:path error:nil];
    }
    TPLog(@"Cache khoi dong da cat ve %llu byte (tran 20MB)", [self startupCacheSizeBytes]);
}

+ (void)clearStartupCache {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:[self packageCachePath] error:nil];
    [fm removeItemAtPath:[self iconCacheDirectory] error:nil];
    [fm removeItemAtPath:@"/var/mobile/Documents/TweakPacker-icon-cache" error:nil];
}

// Cache icon bản cũ (trước 1.2.3) có thể chứa ảnh placeholder đã lưu cứng — xoá một lần khi nâng cấp.
+ (void)purgeLegacyIconCacheOnce {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *legacy = @"/var/mobile/Documents/TweakPacker-icon-cache";
        if ([[NSFileManager defaultManager] fileExistsAtPath:legacy]) {
            [[NSFileManager defaultManager] removeItemAtPath:legacy error:nil];
            TPLog(@"Da xoa cache icon cu (truoc 1.2.3) de tai lai icon that");
        }
    });
}

+ (void)computeSizeForPackage:(TPPackage *)package {
    if (package.sizeComputed) return;
    unsigned long long size = 0;
    NSUInteger files = 0;
    for (NSString *listed in package.listedPaths) {
        NSString *real = [self realPathForListedPath:listed];
        if (!real) continue;
        struct stat st;
        if (lstat([real fileSystemRepresentation], &st) != 0) continue;
        if (S_ISREG(st.st_mode)) { files++; size += (unsigned long long)st.st_size; }
        else if (S_ISLNK(st.st_mode)) { files++; }
    }
    package.totalSize = size;
    package.fileCount = files;
    package.sizeComputed = YES;
}

// Danh sách gói có cache đĩa + cache bộ nhớ, khoá theo mtime+dung lượng dpkg status.
// Mở app lần sau: đọc cache, không parse lại, không lstat từng file.
+ (NSArray<TPPackage *> *)installedPackages {
    NSDate *started = [NSDate date];
    NSString *statusPath = [self absolutePath:@"/Library/dpkg/status"];
    struct stat st;
    long long mtime = 0;
    long long statusSize = 0;
    if (lstat([statusPath fileSystemRepresentation], &st) == 0) {
        mtime = (long long)st.st_mtime;
        statusSize = (long long)st.st_size;
    }
    static NSArray<TPPackage *> *memoryCache = nil;
    static long long memoryMtime = -1;
    static long long memorySize = -1;
    @synchronized (self) {
        if (memoryCache && memoryMtime == mtime && memorySize == statusSize) {
            return memoryCache;
        }
    }
    // Cache đĩa.
    NSData *cacheData = [NSData dataWithContentsOfFile:[self packageCachePath]];
    if (cacheData) {
        NSDictionary *cache = [NSJSONSerialization JSONObjectWithData:cacheData options:0 error:nil];
        if ([cache[@"mtime"] longLongValue] == mtime &&
            [cache[@"statusSize"] longLongValue] == statusSize &&
            [cache[@"packages"] isKindOfClass:[NSArray class]]) {
            NSMutableArray<TPPackage *> *packages = [NSMutableArray array];
            for (NSDictionary *dict in cache[@"packages"]) {
                [packages addObject:[self deserializePackage:dict]];
            }
            @synchronized (self) {
                memoryCache = [packages copy];
                memoryMtime = mtime;
                memorySize = statusSize;
            }
            TPLog(@"Mo app: doc danh sach goi tu cache dia %lu goi trong %.0f ms",
                  (unsigned long)packages.count, -[started timeIntervalSinceNow] * 1000.0);
            return memoryCache;
        }
    }
    NSString *raw = [NSString stringWithContentsOfFile:statusPath encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) {
        TPLog(@"Khong doc duoc file trang thai dpkg: %@", statusPath);
        return @[];
    }
    NSMutableArray<TPPackage *> *packages = [NSMutableArray array];
    for (NSString *stanza in [raw componentsSeparatedByString:@"\n\n"]) {
        TPPackage *pkg = [self packageFromStanza:stanza];
        if (pkg) [packages addObject:pkg];
    }
    [packages sortUsingComparator:^NSComparisonResult(TPPackage *a, TPPackage *b) {
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];
    NSUInteger tweakCount = 0;
    for (TPPackage *pkg in packages) if (pkg.isTweak) tweakCount++;
    NSMutableArray<NSDictionary *> *serialized = [NSMutableArray array];
    for (TPPackage *pkg in packages) [serialized addObject:[self serializePackage:pkg]];
    NSDictionary *cache = @{ @"mtime": @(mtime), @"statusSize": @(statusSize),
                             @"packages": serialized };
    NSData *data = [NSJSONSerialization dataWithJSONObject:cache options:0 error:nil];
    [data writeToFile:[self packageCachePath] atomically:YES];
    @synchronized (self) {
        memoryCache = [packages copy];
        memoryMtime = mtime;
        memorySize = statusSize;
    }
    TPLog(@"Doc dpkg xong: %lu goi (%lu tweak) trong %.0f ms, tien to jb: '%@'",
          (unsigned long)packages.count, (unsigned long)tweakCount,
          -[started timeIntervalSinceNow] * 1000.0, [self jbPrefix]);
    return memoryCache;
}

+ (TPPackage *)packageFromStanza:(NSString *)stanza {
    NSString *trimmed = [stanza stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;

    NSArray<NSString *> *lines = [trimmed componentsSeparatedByString:@"\n"];
    NSMutableDictionary<NSString *, NSString *> *fields = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *controlLines = [NSMutableArray array];
    NSString *currentField = nil;
    BOOL dropCurrent = NO;
    for (NSString *line in lines) {
        BOOL continuation = [line hasPrefix:@" "] || [line hasPrefix:@"\t"];
        if (!continuation) {
            NSRange colon = [line rangeOfString:@": "];
            NSString *key = colon.location == NSNotFound ? line : [line substringToIndex:colon.location];
            NSString *value = colon.location == NSNotFound ? @"" : [line substringFromIndex:colon.location + 2];
            currentField = key;
            dropCurrent = [key isEqualToString:@"Status"] || [key isEqualToString:@"Conffiles"];
            if (fields[key] == nil) fields[key] = value;
        }
        if (!dropCurrent && currentField != nil) {
            [controlLines addObject:line];
        }
    }

    NSString *status = fields[@"Status"] ?: @"";
    if (![status containsString:@"install ok installed"]) return nil;
    NSString *packageID = fields[@"Package"];
    if (packageID.length == 0) return nil;

    TPPackage *pkg = [[TPPackage alloc] init];
    pkg.packageID = packageID;
    NSString *name = fields[@"Name"];
    pkg.displayName = name.length > 0 ? name : packageID;
    pkg.version = fields[@"Version"] ?: @"";
    pkg.architecture = fields[@"Architecture"] ?: @"iphoneos-arm";
    pkg.section = fields[@"Section"] ?: @"";
    NSString *author = fields[@"Author"];
    if (author.length == 0) author = fields[@"Maintainer"];
    pkg.author = author ?: @"";
    pkg.dependsRaw = fields[@"Depends"] ?: @"";
    pkg.conflictsRaw = fields[@"Conflicts"] ?: @"";
    NSString *desc = fields[@"Description"] ?: @"";
    pkg.shortDescription = [[desc componentsSeparatedByString:@"\n"] firstObject] ?: @"";
    pkg.iconField = fields[@"Icon"] ?: @"";
    pkg.controlText = [[controlLines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];

    NSString *listPath = [[self dpkgInfoDirectory] stringByAppendingPathComponent:[packageID stringByAppendingString:@".list"]];
    NSString *listRaw = [NSString stringWithContentsOfFile:listPath encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    if (listRaw) {
        for (NSString *line in [listRaw componentsSeparatedByString:@"\n"]) {
            NSString *p = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (p.length > 0 && ![p isEqualToString:@"/."]) [paths addObject:p];
        }
    }
    pkg.listedPaths = [paths copy];

    BOOL tweak = [pkg.section.lowercaseString hasPrefix:@"tweak"];
    for (NSString *listed in pkg.listedPaths) {
        NSString *lower = listed.lowercaseString;
        if ([lower containsString:@"mobilesubstrate/dynamiclibraries/"] ||
            [lower containsString:@"preferencebundles/"] ||
            [lower containsString:@"preferenceloader/preferences/"]) {
            tweak = YES;
            break;
        }
    }
    pkg.isTweak = tweak;
    pkg.totalSize = 0;
    pkg.fileCount = pkg.listedPaths.count;
    pkg.sizeComputed = NO;
    return pkg;
}

#pragma mark - Prefs

+ (NSString *)preferencesDirectory {
    return @"/var/mobile/Library/Preferences";
}

+ (NSString *)prefsFilePathForDomain:(NSString *)domain {
    return [[self preferencesDirectory] stringByAppendingPathComponent:[domain stringByAppendingString:@".plist"]];
}

+ (void)collectDefaultsFromObject:(id)object into:(NSMutableArray<NSString *> *)domains seen:(NSMutableSet<NSString *> *)seen {
    if ([object isKindOfClass:[NSDictionary class]]) {
        id def = ((NSDictionary *)object)[@"defaults"];
        if ([def isKindOfClass:[NSString class]] && [def length] > 0 && ![seen containsObject:def]) {
            [seen addObject:def];
            [domains addObject:def];
        }
        for (id value in ((NSDictionary *)object).allValues) {
            [self collectDefaultsFromObject:value into:domains seen:seen];
        }
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)object) {
            [self collectDefaultsFromObject:value into:domains seen:seen];
        }
    }
}

+ (NSArray<NSString *> *)prefsDomainsForPackage:(TPPackage *)package {
    NSMutableArray<NSString *> *domains = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    if (package.packageID.length > 0) {
        [seen addObject:package.packageID];
        [domains addObject:package.packageID];
    }
    // Quét TOÀN BỘ plist specifier trong PreferenceBundle (Root + trang con),
    // đệ quy mọi cấp để lấy defaults — không chỉ items cấp 1 của Root.plist.
    for (NSString *listed in package.listedPaths) {
        NSString *lower = listed.lowercaseString;
        // Ca PreferenceBundle lan entry PreferenceLoader (defaults co the khai o day).
        if (!([lower containsString:@"preferencebundles/"] ||
              [lower containsString:@"preferenceloader/preferences/"]) ||
            ![lower hasSuffix:@".plist"]) continue;
        NSString *real = [self realPathForListedPath:listed];
        if (!real) continue;
        id plist = [NSDictionary dictionaryWithContentsOfFile:real];
        if (!plist) plist = [NSArray arrayWithContentsOfFile:real];
        if (plist) [self collectDefaultsFromObject:plist into:domains seen:seen];
        if ([lower hasSuffix:@"info.plist"]) {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:real];
            NSString *bundleID = info[@"CFBundleIdentifier"];
            if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0 && ![seen containsObject:bundleID]) {
                [seen addObject:bundleID];
                [domains addObject:bundleID];
            }
        }
    }
    TPLog(@"Prefs domains %@: %@", package.packageID, [domains componentsJoinedByString:@", "]);
    return [domains copy];
}

+ (NSArray<NSString *> *)listDirectoryAtPath:(NSString *)path {
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil];
    if (names) return names;
    // App thường không đọc được /var/mobile/Library/Preferences — nhờ helper root.
    NSArray<NSString *> *viaHelper = [TPHelperClient listDirectoryAtPath:path];
    if (viaHelper) {
        TPLog(@"Listdir qua helper root: %@ (%lu muc)", path, (unsigned long)viaHelper.count);
        return viaHelper;
    }
    TPLog(@"Khong liet ke duoc thu muc %@ (ca qua helper) — kiem tra helper root", path);
    return @[];
}

#pragma mark - Dò file prefs (3 lớp)

static NSString *TPLastPrefsReport = @"";
+ (NSString *)lastPrefsSearchReport { return TPLastPrefsReport ?: @""; }

+ (NSArray<NSString *> *)preferencesDirectories {
    NSMutableArray<NSString *> *dirs = [NSMutableArray arrayWithObject:@"/var/mobile/Library/Preferences"];
    NSString *jb = [[self jbPrefix] stringByAppendingString:@"/Library/Preferences"];
    if (![dirs containsObject:jb]) [dirs addObject:jb];
    // Roothide/rootless doi khi prefs nam duoi jbroot/var/mobile (neu khac duong tren).
    NSString *jbMobile = [[self jbPrefix] stringByAppendingString:@"/var/mobile/Library/Preferences"];
    if ([self jbPrefix].length > 0 && ![dirs containsObject:jbMobile] &&
        [self pathExistsAt:jbMobile]) {
        [dirs addObject:jbMobile];
    }
    return [dirs copy];
}


+ (BOOL)isExcludedPrefsPath:(NSString *)path {
    NSString *lower = path.lowercaseString;
    // File loc inject cua chinh tweak (TweakInject/MobileSubstrate
    // DynamicLibraries) khong phai prefs — 1.2.4 liet ke LiquidGlaze*.plist
    // trong usr/lib/TweakInject thanh ung vien prefs.
    if ([lower containsString:@"/tweakinject/"] ||
        [lower containsString:@"/mobilesubstrate/dynamiclibraries/"] ||
        [lower containsString:@"/dynamiclibraries/"]) return YES;
    return [lower containsString:@"/trash/"] ||
           [lower containsString:@"/.trash/"] ||
           [lower containsString:@"/documents/tweakpacker/"] ||
           [lower containsString:@"/library/preferencebundles/"] ||
           [lower containsString:@"/library/preferenceloader/"] ||
           [lower containsString:@"/var/lib/dpkg/"] ||
           [lower containsString:@"/library/dpkg/"] ||
           [lower hasSuffix:@".manifest.json"] ||
           [lower containsString:@"/caches/"];
}

// Chi muc file du lieu toan may: dung MOT lan qua helper root, cache 10 phut
// cho ca dot backup. Truoc day moi tweak quet lai toan may theo tung manh ten
// (60-90 giay/tweak); gio cac tweak sau chi tra trong chi muc.
+ (NSArray<NSString *> *)prefsIndex {
    static NSArray<NSString *> *index = nil;
    static NSDate *builtAt = nil;
    @synchronized (self) {
        if (index && builtAt && -[builtAt timeIntervalSinceNow] < 600.0) {
            return index;
        }
    }
    NSDate *started = [NSDate date];
    NSArray<NSString *> *paths = [TPHelperClient prefsIndexPaths];
    @synchronized (self) {
        index = paths ?: @[];
        builtAt = [NSDate date];
    }
    TPLog(@"Chi muc prefs toan may: %lu file du lieu, dung trong %.1f giay (cache 10 phut cho ca dot backup)",
          (unsigned long)index.count, -[started timeIntervalSinceNow]);
    return index;
}

+ (NSSet<NSString *> *)otherPackageDomainsForPackage:(TPPackage *)package {
    NSMutableSet<NSString *> *others = [NSMutableSet set];
    for (TPPackage *pkg in [self installedPackages]) {
        NSString *pid = pkg.packageID.lowercaseString;
        if (pid.length > 0 && ![pid isEqualToString:package.packageID.lowercaseString]) {
            [others addObject:pid];
        }
    }
    return [others copy];
}

+ (BOOL)base:(NSString *)base belongsToOtherDomain:(NSSet<NSString *> *)others {
    // base la ten file bo duoi, chu thuong. Thuoc tweak khac neu bang dung
    // package ID cua no hoac bat dau bang "<packageID>.".
    if ([others containsObject:base]) return YES;
    NSArray<NSString *> *parts = [base componentsSeparatedByString:@"."];
    if (parts.count < 3) return NO;
    NSMutableString *prefix = [NSMutableString string];
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        if (i > 0) [prefix appendString:@"."];
        [prefix appendString:parts[i]];
        if (i >= 1 && [others containsObject:[prefix copy]]) return YES;
    }
    return NO;
}

+ (NSArray<NSString *> *)exactPrefsDomainsForPackage:(TPPackage *)package {
    NSMutableArray<NSString *> *domains = [[self prefsDomainsForPackage:package] mutableCopy];
    for (NSString *listed in package.listedPaths) {
        NSString *lower = listed.lowercaseString;
        if (![lower containsString:@"preferencebundles/"] || ![lower hasSuffix:@"info.plist"]) continue;
        NSString *real = [self realPathForListedPath:listed];
        if (!real) continue;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:real];
        NSString *bundleID = info[@"CFBundleIdentifier"];
        if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0 &&
            ![domains containsObject:bundleID]) {
            [domains addObject:bundleID];
        }
    }
    return [domains copy];
}

+ (NSString *)confirmedPrefsKeyForPackage:(TPPackage *)package {
    return [@"TPConfirmedPrefs." stringByAppendingString:package.packageID ?: @""];
}

+ (NSArray<NSString *> *)confirmedPrefsPathsForPackage:(TPPackage *)package {
    id saved = [[NSUserDefaults standardUserDefaults]
                objectForKey:[self confirmedPrefsKeyForPackage:package]];
    if (![saved isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (id entry in (NSArray *)saved) {
        if ([entry isKindOfClass:[NSString class]]) [paths addObject:entry];
    }
    return [paths copy];
}

+ (BOOL)isPrefsCandidateConfirmed:(NSString *)path forPackage:(TPPackage *)package {
    return [[self confirmedPrefsPathsForPackage:package] containsObject:path];
}

+ (void)setPrefsCandidate:(NSString *)path confirmed:(BOOL)confirmed forPackage:(TPPackage *)package {
    NSMutableArray<NSString *> *paths =
        [[self confirmedPrefsPathsForPackage:package] mutableCopy];
    if (confirmed && ![paths containsObject:path]) [paths addObject:path];
    if (!confirmed) [paths removeObject:path];
    [[NSUserDefaults standardUserDefaults] setObject:[paths copy]
                                              forKey:[self confirmedPrefsKeyForPackage:package]];
    TPLog(@"Prefs ung vien %@ cho %@: %@", confirmed ? @"DA TICK xac nhan" : @"bo tick",
          package.packageID, path);
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)prefsFilesForPackage:(TPPackage *)package {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *results = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    void (^addFile)(NSString *, NSString *) = ^(NSString *label, NSString *path) {
        NSString *canonical = [[path stringByResolvingSymlinksInPath] stringByStandardizingPath];
        if (path.length == 0 || [seen containsObject:canonical]) return;
        if ([TPDpkg isExcludedPrefsPath:path]) return;
        if (![TPDpkg pathExistsAt:path]) return;
        [seen addObject:canonical];
        [results addObject:@{ @"label": label ?: @"", @"source": path }];
        TPLog(@"Prefs: tim thay [%@] -> %@", label, path);
    };

    NSArray<NSString *> *domains = [self exactPrefsDomainsForPackage:package];
    NSMutableSet<NSString *> *domainLower = [NSMutableSet set];
    for (NSString *domain in domains) [domainLower addObject:domain.lowercaseString];
    NSArray<NSString *> *dirs = [self preferencesDirectories];

    // Lop 1: dung chinh xac <domain>.plist trong moi thu muc Preferences.
    for (NSString *domain in domains) {
        for (NSString *dir in dirs) {
            addFile(domain, [dir stringByAppendingPathComponent:
                             [domain stringByAppendingString:@".plist"]]);
        }
    }
    // Lop 1b: file phu <domain>.*.plist (khop tien to domain + dau cham).
    for (NSString *dir in dirs) {
        for (NSString *file in [self listDirectoryAtPath:dir]) {
            if (![file.lowercaseString hasSuffix:@".plist"]) continue;
            NSString *base = file.stringByDeletingPathExtension;
            NSString *baseLower = base.lowercaseString;
            for (NSString *domain in domainLower) {
                if ([baseLower isEqualToString:domain] ||
                    [baseLower hasPrefix:[domain stringByAppendingString:@"."]]) {
                    addFile(base, [dir stringByAppendingPathComponent:file]);
                    break;
                }
            }
        }
    }
    // Lop 2: file dung ten domain nam o noi khac (container app, group
    // container, Application Support...) — tra trong chi muc toan may.
    NSMutableSet<NSString *> *installedReal = [NSMutableSet set];
    for (NSString *listed in package.listedPaths) {
        NSString *real = [self realPathForListedPath:listed];
        if (real) [installedReal addObject:real];
        [installedReal addObject:listed];
    }
    for (NSString *path in [self prefsIndex]) {
        if ([installedReal containsObject:path]) continue;
        NSString *file = path.lastPathComponent;
        if (![file.lowercaseString hasSuffix:@".plist"]) continue;
        NSString *base = file.stringByDeletingPathExtension;
        NSString *baseLower = base.lowercaseString;
        for (NSString *domain in domainLower) {
            if ([baseLower isEqualToString:domain] ||
                [baseLower hasPrefix:[domain stringByAppendingString:@"."]]) {
                addFile(base, path);
                break;
            }
        }
    }
    // Lop 3: file ung vien anh da tick xac nhan o trang chi tiet tweak.
    for (NSString *path in [self confirmedPrefsPathsForPackage:package]) {
        addFile(path.lastPathComponent, path);
    }
    // Lop 4 (1.2.8): ung vien do chac cao tu kem, khong bat tick tay tung
    // tweak khi backup hang loat: ten file chua dung package ID, hoac file
    // nam trong thu muc rieng mang ten package ID / ten tweak. Ung vien
    // con lai van chi liet ke de duyet chung ca dot.
    NSString *pidLower2 = package.packageID.lowercaseString;
    NSString *lastComp2 = [[pidLower2 componentsSeparatedByString:@"."] lastObject] ?: @"";
    for (NSString *path in [self prefsIndex]) {
        if ([seen containsObject:path] || [installedReal containsObject:path]) continue;
        if ([self isExcludedPrefsPath:path]) continue;
        NSString *fileLower = path.lastPathComponent.lowercaseString;
        if (![fileLower hasSuffix:@".plist"]) continue;
        NSString *baseLower = [fileLower stringByDeletingPathExtension];
        BOOL otherDomain = NO;
        for (NSString *domain in domainLower) {
            if ([baseLower isEqualToString:domain] ||
                [baseLower hasPrefix:[domain stringByAppendingString:@"."]]) { otherDomain = YES; break; }
        }
        if (otherDomain) continue; // da o lop 1/2
        NSArray<NSString *> *comps = [path.lowercaseString pathComponents];
        BOOL ownDir = [comps containsObject:pidLower2] ||
            (lastComp2.length >= 4 && [comps containsObject:lastComp2] &&
             ![path.lowercaseString containsString:@"/preferences/"]);
        BOOL nameHasID = pidLower2.length > 0 && [baseLower containsString:pidLower2];
        if (ownDir || nameHasID) {
            TPLog(@"Prefs do chac cao tu kem cho %@: %@ (%@)", package.packageID, path,
                  nameHasID ? @"ten file chua package ID" : @"thu muc rieng cua tweak");
            addFile(path.lastPathComponent, path);
        }
    }

    TPLastPrefsReport = [NSString stringWithFormat:
        @"%@; tên miền đúng chính xác: %@ (file khớp mảnh tên chỉ là ứng viên, không tự kèm)",
        [dirs componentsJoinedByString:@", "],
        [domains componentsJoinedByString:@", "]];
    if (results.count == 0) {
        TPLog(@"Prefs: %@ — KHONG tim thay file prefs dung domain. Da kiem: %@; helper: %@",
              package.packageID, TPLastPrefsReport, [TPHelperClient helperStatusText]);
    } else {
        TPLog(@"Prefs: %@ — tong cong %lu file dung domain/xac nhan. Da kiem: %@",
              package.packageID, (unsigned long)results.count, TPLastPrefsReport);
    }
    return [results copy];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)prefsCandidatesForPackage:(TPPackage *)package {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *results = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSSet<NSString *> *others = [self otherPackageDomainsForPackage:package];
    NSArray<NSString *> *domains = [self exactPrefsDomainsForPackage:package];
    NSMutableSet<NSString *> *domainLower = [NSMutableSet set];
    for (NSString *domain in domains) [domainLower addObject:domain.lowercaseString];
    NSMutableSet<NSString *> *exactPaths = [NSMutableSet set];
    for (NSDictionary *found in [self prefsFilesForPackage:package]) {
        [exactPaths addObject:found[@"source"] ?: @""];
    }
    NSString *pidLower = package.packageID.lowercaseString;
    NSString *lastComp = [[pidLower componentsSeparatedByString:@"."] lastObject] ?: pidLower;
    NSMutableSet<NSString *> *fragments = [NSMutableSet set];
    if (lastComp.length >= 4) [fragments addObject:lastComp];
    NSString *displayFrag = [[package.displayName.lowercaseString
        componentsSeparatedByCharactersInSet:
            [[NSCharacterSet alphanumericCharacterSet] invertedSet]]
        componentsJoinedByString:@""];
    if (displayFrag.length >= 5) [fragments addObject:displayFrag];
    if (fragments.count == 0) return @[];

    NSMutableSet<NSString *> *installedReal = [NSMutableSet set];
    NSMutableSet<NSString *> *installedSuffix = [NSMutableSet set];
    for (NSString *listed in package.listedPaths) {
        NSString *real = [self realPathForListedPath:listed];
        if (real) [installedReal addObject:real];
        [installedReal addObject:listed];
        // So khop hau to trung tinh: listed /var/jb/usr/lib/... trong khi
        // chi muc toan may ghi duong dan canonical preboot/.../procursus/...
        // nen so truc tiep truot va file cua chinh goi bi liet ke ung vien.
        [installedSuffix addObject:[self debPathForListedPath:listed]];
    }
    NSString *jb = [self jbPrefix];
    for (NSString *path in [self prefsIndex]) {
        if (results.count >= 30) break;
        NSString *suffix = path;
        if (jb.length > 1 && [suffix hasPrefix:[jb stringByAppendingString:@"/"]])
            suffix = [suffix substringFromIndex:jb.length + 1];
        else if ([suffix hasPrefix:@"/var/jb/"]) suffix = [suffix substringFromIndex:8];
        else if ([suffix hasPrefix:@"/"]) suffix = [suffix substringFromIndex:1];
        // Duong dan canonical preboot: cat toi sau /procursus/
        NSRange proc = [suffix rangeOfString:@"/procursus/"];
        if (proc.location != NSNotFound)
            suffix = [suffix substringFromIndex:proc.location + proc.length];
        if ([installedSuffix containsObject:suffix]) continue;
        if ([seen containsObject:path] || [exactPaths containsObject:path]) continue;
        if ([installedReal containsObject:path]) continue;
        if ([self isExcludedPrefsPath:path]) continue;
        NSString *file = path.lastPathComponent;
        NSString *base = file.stringByDeletingPathExtension.lowercaseString;
        BOOL exactDomain = NO;
        for (NSString *domain in domainLower) {
            if ([base isEqualToString:domain] ||
                [base hasPrefix:[domain stringByAppendingString:@"."]]) {
                exactDomain = YES;
                break;
            }
        }
        if (exactDomain) continue; // da nam trong danh sach tu dong kem
        if ([self base:base belongsToOtherDomain:others]) continue;
        NSString *parent = path.stringByDeletingLastPathComponent.lastPathComponent.lowercaseString;
        BOOL hit = NO;
        for (NSString *fragment in fragments) {
            if ([base containsString:fragment] || [parent containsString:fragment]) {
                hit = YES;
                break;
            }
        }
        if (!hit) continue;
        // Do chac cao da tu kem o prefsFiles (exactPaths chua chung) nen
        // khong con xuat hien o day; con lai la mo ho that su.
        [seen addObject:canonical];
        [results addObject:@{ @"label": file, @"source": path,
                              @"reason": @"khớp mảnh tên, chưa chắc của tweak này — duyệt chung cả đợt hoặc tick ở trang chi tiết" }];
        TPLog(@"Prefs UNG VIEN (khong tu kem) cho %@: %@", package.packageID, path);
    }
    TPLog(@"Prefs ung vien %@: %lu file (chi liet ke, khong tu nhung vao .deb)",
          package.packageID, (unsigned long)results.count);
    return [results copy];
}


+ (NSArray<NSDictionary<NSString *, NSString *> *> *)dataFilesForPackage:(TPPackage *)package {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *results = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *lastComp = [[package.packageID.lowercaseString componentsSeparatedByString:@"."] lastObject] ?: @"";
    if (lastComp.length < 4) return @[];
    NSArray<NSString *> *roots = @[
        [[self jbPrefix] stringByAppendingString:@"/Library"],
        @"/var/mobile/Library",
        @"/var/mobile/Library/Application Support",
        @"/var/mobile/Documents",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in roots) {
        for (NSString *folder in [self listDirectoryAtPath:root]) {
            // Chi thu muc dung ten tweak (khong khop manh ten — tranh gom du lieu tweak khac).
            NSString *folderLower = folder.lowercaseString;
            if (![folderLower isEqualToString:lastComp] &&
                ![folderLower isEqualToString:package.packageID.lowercaseString] &&
                ![folderLower isEqualToString:package.displayName.lowercaseString]) continue;
            if ([folderLower isEqualToString:@"preferences"]) continue;
            NSString *folderPath = [root stringByAppendingPathComponent:folder];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:folderPath isDirectory:&isDir] || !isDir) continue;
            // Liệt kê đệ quy tối đa 200 file trong thư mục dữ liệu riêng.
            NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:folderPath];
            NSString *relative = nil;
            NSUInteger count = 0;
            while ((relative = [enumerator nextObject]) != nil && count < 200) {
                NSString *full = [folderPath stringByAppendingPathComponent:relative];
                BOOL subDir = NO;
                [fm fileExistsAtPath:full isDirectory:&subDir];
                if (subDir || [seen containsObject:full]) continue;
                [seen addObject:full];
                [results addObject:@{ @"label": [NSString stringWithFormat:@"%@/%@", folder, relative],
                                      @"source": full }];
                count++;
            }
        }
    }
    TPLog(@"Data files %@: %lu file", package.packageID, (unsigned long)results.count);
    return [results copy];
}

#pragma mark - Icon

+ (NSString *)iconPathForPackage:(TPPackage *)package {
    static NSMutableDictionary<NSString *, id> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    id cached = cache[package.packageID];
    if (cached != nil) {
        return [cached isKindOfClass:[NSString class]] ? cached : nil;
    }
    NSString *found = [self findIconPathForPackage:package];
    cache[package.packageID] = found ?: [NSNull null];
    return found;
}

+ (NSString *)findIconPathForPackage:(TPPackage *)package {
    // 0) Trường Icon: trong dpkg status (đường dẫn tuyệt đối hoặc tên file trong PreferenceLoader/Icons).
    if (package.iconField.length > 0) {
        NSString *icon = package.iconField;
        if ([icon hasPrefix:@"/"]) {
            NSString *p = [self realPathForListedPath:icon];
            if (p) return p;
        } else {
            NSString *base = [icon stringByDeletingPathExtension];
            for (NSString *candidate in @[icon, [icon stringByAppendingString:@".png"],
                                          [base stringByAppendingString:@"@2x.png"],
                                          [base stringByAppendingString:@"@3x.png"]]) {
                NSString *p = [self realPathForListedPath:
                    [@"/Library/PreferenceLoader/Icons/" stringByAppendingString:candidate]];
                if (p) return p;
            }
        }
    }
    // 1) Icon khai trong mục PreferenceLoader.
    for (NSString *listed in package.listedPaths) {
        NSString *lower = listed.lowercaseString;
        if (![lower containsString:@"preferenceloader/preferences/"] || ![lower hasSuffix:@".plist"]) continue;
        NSString *real = [self realPathForListedPath:listed];
        if (!real) continue;
        NSDictionary *entryPlist = [NSDictionary dictionaryWithContentsOfFile:real];
        NSDictionary *entry = entryPlist[@"entry"];
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSString *icon = entry[@"icon"];
        if (![icon isKindOfClass:[NSString class]] || icon.length == 0) continue;
        if ([icon hasPrefix:@"/"]) {
            NSString *p = [self realPathForListedPath:icon];
            if (p) return p;
        }
        NSString *base = [icon stringByDeletingPathExtension];
        for (NSString *candidate in @[icon,
                                      [icon stringByAppendingString:@".png"],
                                      [base stringByAppendingString:@"@2x.png"],
                                      [base stringByAppendingString:@"@3x.png"]]) {
            NSString *p = [self realPathForListedPath:[@"/Library/PreferenceLoader/Icons/" stringByAppendingString:candidate]];
            if (p) return p;
        }
    }
    // 2) icon.png trong .bundle, rồi AppIcon trong .app.
    NSString *appIconPath = nil;
    for (NSString *listed in package.listedPaths) {
        NSString *lower = listed.lowercaseString;
        NSString *last = lower.lastPathComponent;
        if (([lower containsString:@".bundle/"] || [lower containsString:@"preferencebundles/"]) &&
            ([last isEqualToString:@"icon.png"] || [last isEqualToString:@"icon@2x.png"] ||
             [last isEqualToString:@"icon@3x.png"] || ([last hasPrefix:@"icon"] && [last hasSuffix:@".png"]))) {
            NSString *p = [self realPathForListedPath:listed];
            if (p) return p;
        }
        if (appIconPath == nil && [lower containsString:@".app/"] && [last hasPrefix:@"appicon60x60"]) {
            appIconPath = [self realPathForListedPath:listed];
        }
    }
    return appIconPath;
}


+ (NSDictionary<NSString *, NSString *> *)sourceInfoForPackageID:(NSString *)packageID {
    if (packageID.length == 0) return nil;
    static NSMutableDictionary<NSString *, NSDictionary *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    if (cache[packageID]) {
        return [cache[packageID] isEqual:[NSNull null]] ? nil : cache[packageID];
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *prefix = [self jbPrefix];
    NSArray<NSString *> *listsDirs = @[
        [prefix stringByAppendingString:@"/var/lib/apt/lists"],
        @"/var/lib/apt/lists",
    ];
    NSString *needle = [NSString stringWithFormat:@"\nPackage: %@\n", packageID];
    NSDictionary<NSString *, NSString *> *found = nil;
    for (NSString *dir in listsDirs) {
        for (NSString *file in [fm contentsOfDirectoryAtPath:dir error:nil] ?: @[]) {
            if (![file hasSuffix:@"_Packages"]) continue;
            NSString *path = [dir stringByAppendingPathComponent:file];
            NSString *raw = [NSString stringWithContentsOfFile:path
                                                      encoding:NSUTF8StringEncoding error:nil];
            if (!raw) continue;
            NSString *padded = [@"\n" stringByAppendingString:raw];
            NSRange hit = [padded rangeOfString:needle];
            if (hit.location == NSNotFound) continue;
            // Lấy stanza chứa gói để đọc Name.
            NSUInteger start = hit.location;
            NSRange endRange = [padded rangeOfString:@"\n\n" options:0
                                               range:NSMakeRange(start, padded.length - start)];
            NSUInteger end = endRange.location == NSNotFound ? padded.length : endRange.location;
            NSString *stanza = [padded substringWithRange:NSMakeRange(start, end - start)];
            NSString *name = packageID;
            for (NSString *line in [stanza componentsSeparatedByString:@"\n"]) {
                if ([line hasPrefix:@"Name: "]) name = [line substringFromIndex:6];
            }
            // Tên file lists: <host>[_<path>]_dists_<suite>_..._Packages
            NSString *base = file;
            NSRange dists = [base rangeOfString:@"_dists_"];
            if (dists.location != NSNotFound) base = [base substringToIndex:dists.location];
            NSArray<NSString *> *parts = [base componentsSeparatedByString:@"_"];
            NSString *host = parts.firstObject ?: @"";
            NSString *repoPath = parts.count > 1
                ? [[parts subarrayWithRange:NSMakeRange(1, parts.count - 1)] componentsJoinedByString:@"/"]
                : @"";
            NSString *url = repoPath.length > 0
                ? [NSString stringWithFormat:@"https://%@/%@/", host, repoPath]
                : [NSString stringWithFormat:@"https://%@/", host];
            found = @{ @"packageID": packageID, @"name": name,
                       @"sourceName": host, @"sourceURL": url };
            break;
        }
        if (found) break;
    }
    cache[packageID] = found ?: (NSDictionary *)[NSNull null];
    return found;
}

@end
