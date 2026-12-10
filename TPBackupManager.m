#import "TPBackupManager.h"
#import "TPDpkg.h"
#import "TPDebBuilder.h"
#import "TPDebReader.h"
#import "TPLog.h"
#import "TPArchive.h"
#import "TPCheck.h"
#import "TPConvert.h"
#import "TPHelperClient.h"
#include <sys/stat.h>

@implementation TPBackupItem

- (BOOL)hasPrefs {
    return self.prefsBackups.count > 0;
}

- (NSUInteger)fileCount {
    NSUInteger n = 0;
    for (NSDictionary *f in self.fileList) {
        NSString *type = f[@"type"];
        if ([type isEqualToString:@"0"] || [type isEqualToString:@"2"]) n++;
    }
    return n;
}

- (NSString *)sessionDirectory {
    NSString *root = self.sessionRoot.length > 0 ? self.sessionRoot : [TPBackupManager backupRoot];
    if (self.sessionName.length > 0) {
        return [root stringByAppendingPathComponent:self.sessionName];
    }
    return root;
}

@end

@implementation TPBackupOptions
+ (instancetype)defaultOptions {
    TPBackupOptions *options = [[TPBackupOptions alloc] init];
    options.scheme = TPSchemeUnknown;
    options.saveRoot = [TPBackupManager backupRoot];
    options.sessionName = @"";
    options.zipFormat = NO;
    options.zipPassword = @"";
    options.includePrefs = YES;
    options.includeData = NO;
    return options;
}
@end

@interface TPBackupManager ()
+ (TPBackupItem *)itemFromManifestAtPath:(NSString *)manifestPath sessionName:(NSString *)sessionName;
+ (TPBackupItem *)legacyItemForDebAtPath:(NSString *)debPath;
+ (NSString *)historyFilePath;
+ (NSDateFormatter *)sessionNameFormatter;
+ (void)recordHistoryActionLocked:(NSString *)action packageID:(NSString *)packageID ok:(BOOL)ok detail:(NSString *)detail;
+ (TPScheme)schemeFromManifestName:(NSString *)name;
+ (NSString *)sanitizedSessionName:(NSString *)name;
+ (BOOL)copySourceFile:(NSString *)src toPath:(NSString *)dest;
@end

@implementation TPBackupManager

+ (NSString *)backupRoot {
    return [TPDebBuilder outputDirectory];
}

+ (NSDateFormatter *)sessionNameFormatter {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyyMMdd-HHmmss";
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return formatter;
}

+ (NSString *)defaultSessionName {
    return [@"Backup-" stringByAppendingString:[[self sessionNameFormatter] stringFromDate:[NSDate date]]];
}

+ (NSString *)sanitizedSessionName:(NSString *)name {
    NSString *clean = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    clean = [[clean componentsSeparatedByCharactersInSet:
              [NSCharacterSet characterSetWithCharactersInString:@"/:\\"]] componentsJoinedByString:@"-"];
    return clean;
}

+ (NSString *)createSessionDirectoryWithName:(NSString *)name inRoot:(NSString *)root {
    NSString *base = [self sanitizedSessionName:name ?: @""];
    if (base.length == 0) base = [self defaultSessionName];
    NSString *effectiveRoot = root.length > 0 ? root : [self backupRoot];
    [[NSFileManager defaultManager] createDirectoryAtPath:effectiveRoot
                              withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *candidate = base;
    NSUInteger suffix = 1;
    while ([TPDpkg pathExistsAt:[effectiveRoot stringByAppendingPathComponent:candidate]] ||
           [TPDpkg pathExistsAt:[effectiveRoot stringByAppendingPathComponent:[candidate stringByAppendingString:@".zip"]]]) {
        suffix++;
        candidate = [NSString stringWithFormat:@"%@-%lu", base, (unsigned long)suffix];
    }
    NSString *path = [effectiveRoot stringByAppendingPathComponent:candidate];
    [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    TPLog(@"Tao thu muc dot backup: %@", path);
    return path;
}

+ (NSString *)createSessionDirectory {
    return [self createSessionDirectoryWithName:nil inRoot:[self backupRoot]];
}

+ (unsigned long long)freeSpaceAtPath:(NSString *)path {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:path error:nil];
    return [attrs[NSFileSystemFreeSize] unsignedLongLongValue];
}

+ (NSString *)zipSessionAtPath:(NSString *)sessionDirectory
                      password:(NSString *)password
                         error:(NSString **)errorMessage {
    NSString *zipPath = [TPArchive zipSessionDirectory:sessionDirectory password:password error:errorMessage];
    if (zipPath) {
        [self recordHistoryAction:@"Nén zip đợt backup" packageID:@"" ok:YES detail:zipPath.lastPathComponent];
    }
    return zipPath;
}

+ (NSString *)renameSession:(NSString *)oldName toName:(NSString *)newName {
    NSString *clean = [self sanitizedSessionName:newName ?: @""];
    if (clean.length == 0 || [clean isEqualToString:oldName]) return nil;
    NSString *root = [self backupRoot];
    NSString *oldPath = [root stringByAppendingPathComponent:oldName];
    NSString *candidate = clean;
    NSUInteger suffix = 1;
    while ([TPDpkg pathExistsAt:[root stringByAppendingPathComponent:candidate]]) {
        suffix++;
        candidate = [NSString stringWithFormat:@"%@-%lu", clean, (unsigned long)suffix];
    }
    NSError *error = nil;
    if (![[NSFileManager defaultManager] moveItemAtPath:oldPath
                                                 toPath:[root stringByAppendingPathComponent:candidate]
                                                  error:&error]) {
        TPLog(@"Doi ten dot backup loi: %@ -> %@ (%@)", oldName, candidate, error.localizedDescription);
        return nil;
    }
    [self recordHistoryAction:@"Đổi tên đợt backup" packageID:@"" ok:YES
                       detail:[NSString stringWithFormat:@"%@ → %@", oldName, candidate]];
    return candidate;
}

#pragma mark - Backup

+ (TPBackupItem *)backupPackage:(TPPackage *)package intoSession:(NSString *)sessionDirectory progress:(void (^)(NSString *, float))progress error:(NSString **)errorMessage {
    return [self backupPackage:package intoSession:sessionDirectory
                       options:[TPBackupOptions defaultOptions]
                      progress:progress error:errorMessage];
}

// Chép 1 file nguồn vào thư mục đợt: thử trực tiếp, không được thì qua helper root.
+ (BOOL)copySourceFile:(NSString *)src toPath:(NSString *)dest {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:dest error:nil];
    NSError *copyError = nil;
    if ([fm copyItemAtPath:src toPath:dest error:&copyError]) return YES;
    NSString *helperError = nil;
    BOOL ok = [TPHelperClient copyFileAtPath:src toPath:dest mode:0644 uid:501 gid:501 error:&helperError];
    if (!ok) {
        TPLog(@"Khong chep duoc %@ (truc tiep: %@; helper: %@)", src,
              copyError.localizedDescription ?: @"", helperError ?: @"");
    }
    return ok;
}

+ (TPBackupItem *)backupPackage:(TPPackage *)package
                    intoSession:(NSString *)sessionDirectory
                        options:(TPBackupOptions *)options
                       progress:(void (^)(NSString *, float))progress
                          error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    TPScheme scheme = options.scheme != TPSchemeUnknown ? options.scheme : [TPSchemeUtil deviceScheme];

    // 1) Rà prefs + dữ liệu TRƯỚC khi đóng gói để nhúng vào .deb.
    if (progress) progress(@"Đang rà thông số (prefs)…", 0.1f);
    NSMutableArray<NSDictionary *> *prefsBackups = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *extraEntries = [NSMutableArray array];
    BOOL prefsScanned = options.includePrefs;
    if (options.includePrefs) {
        for (NSDictionary<NSString *, NSString *> *found in [TPDpkg prefsFilesForPackage:package]) {
            NSString *label = found[@"label"] ?: @"";
            NSString *src = found[@"source"] ?: @"";
            if (src.length == 0) continue;
            NSString *safeLabel = [[label componentsSeparatedByCharactersInSet:
                                    [NSCharacterSet characterSetWithCharactersInString:@"/:"]]
                                   componentsJoinedByString:@"_"];
            if (safeLabel.length == 0) safeLabel = @"prefs";
            NSString *fileName = [NSString stringWithFormat:@"%@.prefs.%@.plist", package.packageID, safeLabel];
            NSString *dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            NSUInteger n = 1;
            while ([TPDpkg pathExistsAt:dest]) {
                n++;
                fileName = [NSString stringWithFormat:@"%@.prefs.%@-%lu.plist", package.packageID, safeLabel, (unsigned long)n];
                dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            }
            if (![self copySourceFile:src toPath:dest]) continue;
            NSData *data = [NSData dataWithContentsOfFile:dest];
            // Nhúng vào .deb đúng đường dẫn gốc (var/mobile/... giữ nguyên mọi dạng máy;
            // prefs trong jbroot thì theo dạng đích).
            NSString *neutral = [TPConvert neutralPathForDebPath:src];
            NSString *debEntryPath = [TPConvert pathForNeutralPath:neutral scheme:scheme];
            if (data) {
                [extraEntries addObject:@{ @"path": debEntryPath, @"data": data, @"mode": @0644 }];
            }
            [prefsBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
            TPLog(@"Da backup prefs %@ -> %@ (nhung vao .deb tai %@)", src, fileName, debEntryPath);
        }
    }
    NSMutableArray<NSDictionary *> *dataBackups = [NSMutableArray array];
    if (options.includeData) {
        if (progress) progress(@"Đang rà dữ liệu của tweak…", 0.2f);
        for (NSDictionary<NSString *, NSString *> *found in [TPDpkg dataFilesForPackage:package]) {
            NSString *src = found[@"source"] ?: @"";
            NSString *label = found[@"label"] ?: src.lastPathComponent;
            if (src.length == 0) continue;
            NSString *safeName = [[label componentsSeparatedByString:@"/"] componentsJoinedByString:@"_"];
            NSString *fileName = [NSString stringWithFormat:@"%@.data.%@", package.packageID, safeName];
            NSString *dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            if (![self copySourceFile:src toPath:dest]) continue;
            NSData *data = [NSData dataWithContentsOfFile:dest];
            NSString *neutral = [TPConvert neutralPathForDebPath:src];
            if (data) {
                [extraEntries addObject:@{ @"path": [TPConvert pathForNeutralPath:neutral scheme:scheme],
                                           @"data": data, @"mode": @0644 }];
            }
            [dataBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
        }
    }

    // 2) Đóng gói .deb theo dạng đích, prefs/dữ liệu đã nhúng sẵn.
    if (progress) progress(@"Đang đóng gói .deb…", 0.4f);
    NSUInteger packed = 0;
    NSUInteger skipped = 0;
    NSError *buildError = nil;
    NSString *debPath = [TPDebBuilder buildDebForPackage:package
                                              toDirectory:sessionDirectory
                                                   scheme:scheme
                                             extraEntries:extraEntries
                                                fileCount:&packed skipped:&skipped error:&buildError];
    if (!debPath) {
        NSString *message = buildError.localizedDescription ?: @"Đóng gói .deb thất bại";
        if (errorMessage) *errorMessage = message;
        [self recordHistoryAction:@"Backup" packageID:package.packageID ok:NO detail:message];
        return nil;
    }
    // Đổi tên file .deb gắn hậu tố dạng máy khi convert khác dạng máy hiện tại.
    NSArray<NSString *> *convertWarnings = @[];
    if (scheme != [TPSchemeUtil deviceScheme]) {
        convertWarnings = [TPConvert convertWarningsForDebAtPath:debPath toScheme:scheme];
        NSString *suffix = [NSString stringWithFormat:@"-%@.deb", [TPSchemeUtil nameForScheme:scheme].lowercaseString];
        NSString *renamed = [[debPath stringByDeletingPathExtension] stringByAppendingString:suffix];
        if (![TPDpkg pathExistsAt:renamed] &&
            [fm moveItemAtPath:debPath toPath:renamed error:nil]) {
            debPath = renamed;
        }
    }

    // 3) Kiểm tra toàn vẹn + tự kiểm tra 3 màu.
    if (progress) progress(@"Đang kiểm tra lại file .deb…", 0.8f);
    NSMutableSet<NSString *> *expected = [NSMutableSet set];
    for (NSString *listed in package.listedPaths) {
        NSString *real = [TPDpkg realPathForListedPath:listed];
        if (!real) continue;
        struct stat st;
        if (lstat([real fileSystemRepresentation], &st) != 0) continue;
        if (S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)) {
            [expected addObject:[TPDebBuilder debPathForListedPath:listed scheme:scheme]];
        }
    }
    for (NSDictionary *extra in extraEntries) {
        [expected addObject:extra[@"path"]];
    }
    NSError *readError = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:&readError];
    NSMutableSet<NSString *> *foundPaths = [NSMutableSet set];
    NSMutableArray<NSDictionary *> *fileList = [NSMutableArray array];
    NSArray<NSString *> *scriptNames = @[];
    if (reader) {
        for (TPDebEntry *entry in reader.dataEntries) {
            NSMutableDictionary *row = [NSMutableDictionary dictionary];
            row[@"path"] = entry.path;
            row[@"size"] = @(entry.size);
            row[@"type"] = [NSString stringWithFormat:@"%c", entry.type];
            if (entry.isFile) {
                NSData *data = [reader dataForEntry:entry];
                if (data) row[@"sha256"] = [TPArchive sha256HexForData:data];
            }
            [fileList addObject:[row copy]];
            if (entry.isFile || entry.isLink) [foundPaths addObject:entry.path];
        }
        scriptNames = reader.maintainerScriptNames;
    }
    NSMutableSet<NSString *> *missing = [expected mutableCopy];
    [missing minusSet:foundPaths];
    BOOL integrityOK = reader != nil && missing.count == 0;
    NSString *prefsNote = nil;
    if (!prefsScanned) {
        prefsNote = @"không kèm prefs (theo tuỳ chọn)";
    } else if (prefsBackups.count > 0) {
        prefsNote = [NSString stringWithFormat:@"có %lu file prefs", (unsigned long)prefsBackups.count];
    } else {
        prefsNote = @"tweak chưa có file prefs trên máy (đã rà kỹ, không phải lỗi)";
    }
    NSString *integrityNote = nil;
    if (reader == nil) {
        integrityNote = [NSString stringWithFormat:@"Không đọc lại được .deb: %@",
                         readError.localizedDescription ?: @"lỗi không rõ"];
    } else if (integrityOK) {
        integrityNote = [NSString stringWithFormat:@"Đủ %lu/%lu file · %@",
                         (unsigned long)foundPaths.count, (unsigned long)expected.count, prefsNote];
    } else {
        integrityNote = [NSString stringWithFormat:@"Thiếu %lu file so với danh sách gốc (%lu) · %@",
                         (unsigned long)missing.count, (unsigned long)expected.count, prefsNote];
    }

    NSDate *now = [NSDate date];
    TPBackupItem *item = [[TPBackupItem alloc] init];
    item.sessionName = sessionDirectory.lastPathComponent;
    item.sessionRoot = sessionDirectory.stringByDeletingLastPathComponent;
    item.date = now;
    item.packageID = package.packageID;
    item.displayName = package.displayName;
    item.version = package.version;
    item.author = package.author;
    item.debPath = debPath;
    struct stat dst;
    item.debSize = lstat([debPath fileSystemRepresentation], &dst) == 0 ? (unsigned long long)dst.st_size : 0;
    item.prefsBackups = [prefsBackups copy];
    item.dataBackups = [dataBackups copy];
    item.fileList = [fileList copy];
    item.dependsRaw = package.dependsRaw;
    item.conflictsRaw = package.conflictsRaw;
    NSDictionary<NSString *, NSString *> *origin = [TPDpkg sourceInfoForPackageID:package.packageID];
    item.originSourceName = origin[@"sourceName"] ?: @"";
    item.originSourceURL = origin[@"sourceURL"] ?: @"";
    item.scriptNames = scriptNames;
    item.integrityOK = integrityOK;
    item.integrityNote = integrityNote;
    item.legacy = NO;
    item.scheme = scheme;
    item.convertWarnings = convertWarnings;
    item.checkPercent = -1;
    item.checkColor = 1;

    // Tự kiểm tra 3 màu ngay sau backup.
    TPCheckResult *check = [TPCheck checkDebAtPath:debPath item:item];
    item.checkPercent = check.percent;
    item.checkColor = check.color;

    NSDictionary *manifest = @{
        @"package": package.packageID ?: @"",
        @"name": package.displayName ?: @"",
        @"version": package.version ?: @"",
        @"author": package.author ?: @"",
        @"date": @([now timeIntervalSince1970]),
        @"deb": debPath.lastPathComponent ?: @"",
        @"scheme": [TPSchemeUtil nameForScheme:scheme],
        @"prefs": [prefsBackups copy],
        @"data": [dataBackups copy],
        @"files": [fileList copy],
        @"depends": package.dependsRaw ?: @"",
        @"conflicts": package.conflictsRaw ?: @"",
        @"originSourceName": item.originSourceName ?: @"",
        @"originSourceURL": item.originSourceURL ?: @"",
        @"scripts": scriptNames ?: @[],
        @"integrityOK": @(integrityOK),
        @"integrityNote": integrityNote ?: @"",
        @"checkPercent": @(item.checkPercent),
        @"checkColor": @(item.checkColor),
        @"convertWarnings": convertWarnings ?: @[],
        @"appVersion": @"1.2.1",
    };
    NSString *manifestPath = [sessionDirectory stringByAppendingPathComponent:
                              [package.packageID stringByAppendingString:@".manifest.json"]];
    NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest
                                                           options:NSJSONWritingPrettyPrinted error:nil];
    [manifestData writeToFile:manifestPath atomically:YES];
    // Báo cáo kiểm tra dạng text đi kèm (vào zip luôn nếu chọn nén).
    NSString *reportPath = [sessionDirectory stringByAppendingPathComponent:
                            [package.packageID stringByAppendingString:@".kiem-tra.txt"]];
    [[check reportText] writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

    if (progress) progress(@"Xong", 1.0f);
    [self recordHistoryAction:@"Backup" packageID:package.packageID ok:YES
                       detail:[NSString stringWithFormat:@"%@ — %@ · kiểm tra %ld%%",
                               package.version, integrityNote, (long)item.checkPercent]];
    TPLog(@"Backup xong %@: %@, prefs: %lu, data: %lu, kiem tra %ld%%",
          package.packageID, integrityNote, (unsigned long)prefsBackups.count,
          (unsigned long)dataBackups.count, (long)item.checkPercent);
    return item;
}

#pragma mark - Quét kho

+ (NSArray<TPBackupItem *> *)itemsInDirectory:(NSString *)directory {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    for (NSString *child in [fm contentsOfDirectoryAtPath:directory error:nil] ?: @[]) {
        NSString *childPath = [directory stringByAppendingPathComponent:child];
        BOOL isDir = NO;
        [fm fileExistsAtPath:childPath isDirectory:&isDir];
        if (isDir) {
            // Nhận diện đợt backup theo manifest bên trong — tên thư mục tuỳ ý.
            for (NSString *inner in [fm contentsOfDirectoryAtPath:childPath error:nil] ?: @[]) {
                if ([inner hasSuffix:@".manifest.json"]) {
                    TPBackupItem *item = [self itemFromManifestAtPath:
                                          [childPath stringByAppendingPathComponent:inner]
                                                         sessionName:child];
                    if (item) {
                        item.sessionRoot = directory;
                        [items addObject:item];
                    }
                }
            }
        } else if ([child.lowercaseString hasSuffix:@".deb"]) {
            TPBackupItem *item = [self legacyItemForDebAtPath:childPath];
            if (item) {
                item.sessionRoot = directory;
                [items addObject:item];
            }
        } else if ([child.lowercaseString hasSuffix:@".zip"]) {
            // Đợt backup dạng zip: đọc manifest trong zip để hiện trong kho.
            for (NSDictionary *entry in [TPArchive zipEntriesAtPath:childPath] ?: @[]) {
                NSString *entryName = entry[@"name"];
                if (![entryName hasSuffix:@".manifest.json"]) continue;
                NSData *data = [TPArchive zipDataForEntry:entryName atPath:childPath password:nil];
                if (!data) continue;
                NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if (![manifest isKindOfClass:[NSDictionary class]]) continue;
                TPBackupItem *item = [[TPBackupItem alloc] init];
                item.sessionName = child.stringByDeletingPathExtension;
                item.sessionRoot = directory;
                item.archivePath = childPath;
                item.date = [NSDate dateWithTimeIntervalSince1970:[manifest[@"date"] doubleValue]];
                item.packageID = manifest[@"package"] ?: @"";
                item.displayName = manifest[@"name"] ?: item.packageID;
                item.version = manifest[@"version"] ?: @"";
                item.author = manifest[@"author"] ?: @"";
                item.debPath = childPath;
                struct stat st;
                item.debSize = lstat([childPath fileSystemRepresentation], &st) == 0
                    ? (unsigned long long)st.st_size : 0;
                item.prefsBackups = [manifest[@"prefs"] isKindOfClass:[NSArray class]] ? manifest[@"prefs"] : @[];
                item.dataBackups = [manifest[@"data"] isKindOfClass:[NSArray class]] ? manifest[@"data"] : @[];
                item.fileList = [manifest[@"files"] isKindOfClass:[NSArray class]] ? manifest[@"files"] : @[];
                item.dependsRaw = manifest[@"depends"] ?: @"";
                item.conflictsRaw = manifest[@"conflicts"] ?: @"";
                item.originSourceName = manifest[@"originSourceName"] ?: @"";
                item.originSourceURL = manifest[@"originSourceURL"] ?: @"";
                item.scriptNames = [manifest[@"scripts"] isKindOfClass:[NSArray class]] ? manifest[@"scripts"] : @[];
                item.integrityOK = [manifest[@"integrityOK"] boolValue];
                item.integrityNote = manifest[@"integrityNote"] ?: @"";
                item.checkPercent = manifest[@"checkPercent"] ? [manifest[@"checkPercent"] integerValue] : -1;
                item.checkColor = manifest[@"checkColor"] ? [manifest[@"checkColor"] integerValue] : 1;
                item.scheme = [self schemeFromManifestName:manifest[@"scheme"]];
                item.legacy = NO;
                [items addObject:item];
            }
        }
    }
    [items sortUsingComparator:^NSComparisonResult(TPBackupItem *a, TPBackupItem *b) {
        return [b.date compare:a.date];
    }];
    return [items copy];
}

+ (TPScheme)schemeFromManifestName:(NSString *)name {
    if ([name isEqualToString:@"Rootless"]) return TPSchemeRootless;
    if ([name isEqualToString:@"Roothide"]) return TPSchemeRoothide;
    if ([name isEqualToString:@"Rootful"]) return TPSchemeRootful;
    return TPSchemeUnknown;
}

+ (NSArray<TPBackupItem *> *)allItems {
    return [self itemsInDirectory:[self backupRoot]];
}

+ (TPBackupItem *)itemFromManifestAtPath:(NSString *)manifestPath sessionName:(NSString *)sessionName;
+ (TPBackupItem *)legacyItemForDebAtPath:(NSString *)debPath;
+ (NSString *)historyFilePath;
+ (NSDateFormatter *)sessionNameFormatter;
+ (void)recordHistoryActionLocked:(NSString *)action packageID:(NSString *)packageID ok:(BOOL)ok detail:(NSString *)detail;
@end

@implementation TPBackupManager

+ (NSString *)backupRoot {
    return [TPDebBuilder outputDirectory];
}

+ (NSDateFormatter *)sessionNameFormatter {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyyMMdd-HHmmss";
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return formatter;
}

+ (NSString *)defaultSessionName {
    return [@"Backup-" stringByAppendingString:[[self sessionNameFormatter] stringFromDate:[NSDate date]]];
}

+ (NSString *)sanitizedSessionName:(NSString *)name {
    NSString *clean = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    clean = [[clean componentsSeparatedByCharactersInSet:
              [NSCharacterSet characterSetWithCharactersInString:@"/:\\"]] componentsJoinedByString:@"-"];
    return clean;
}

+ (NSString *)createSessionDirectoryWithName:(NSString *)name inRoot:(NSString *)root {
    NSString *base = [self sanitizedSessionName:name ?: @""];
    if (base.length == 0) base = [self defaultSessionName];
    NSString *effectiveRoot = root.length > 0 ? root : [self backupRoot];
    [[NSFileManager defaultManager] createDirectoryAtPath:effectiveRoot
                              withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *candidate = base;
    NSUInteger suffix = 1;
    while ([TPDpkg pathExistsAt:[effectiveRoot stringByAppendingPathComponent:candidate]] ||
           [TPDpkg pathExistsAt:[effectiveRoot stringByAppendingPathComponent:[candidate stringByAppendingString:@".zip"]]]) {
        suffix++;
        candidate = [NSString stringWithFormat:@"%@-%lu", base, (unsigned long)suffix];
    }
    NSString *path = [effectiveRoot stringByAppendingPathComponent:candidate];
    [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    TPLog(@"Tao thu muc dot backup: %@", path);
    return path;
}

+ (NSString *)createSessionDirectory {
    return [self createSessionDirectoryWithName:nil inRoot:[self backupRoot]];
}

+ (unsigned long long)freeSpaceAtPath:(NSString *)path {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:path error:nil];
    return [attrs[NSFileSystemFreeSize] unsignedLongLongValue];
}

+ (NSString *)zipSessionAtPath:(NSString *)sessionDirectory
                      password:(NSString *)password
                         error:(NSString **)errorMessage {
    NSString *zipPath = [TPArchive zipSessionDirectory:sessionDirectory password:password error:errorMessage];
    if (zipPath) {
        [self recordHistoryAction:@"Nén zip đợt backup" packageID:@"" ok:YES detail:zipPath.lastPathComponent];
    }
    return zipPath;
}

+ (NSString *)renameSession:(NSString *)oldName toName:(NSString *)newName {
    NSString *clean = [self sanitizedSessionName:newName ?: @""];
    if (clean.length == 0 || [clean isEqualToString:oldName]) return nil;
    NSString *root = [self backupRoot];
    NSString *oldPath = [root stringByAppendingPathComponent:oldName];
    NSString *candidate = clean;
    NSUInteger suffix = 1;
    while ([TPDpkg pathExistsAt:[root stringByAppendingPathComponent:candidate]]) {
        suffix++;
        candidate = [NSString stringWithFormat:@"%@-%lu", clean, (unsigned long)suffix];
    }
    NSError *error = nil;
    if (![[NSFileManager defaultManager] moveItemAtPath:oldPath
                                                 toPath:[root stringByAppendingPathComponent:candidate]
                                                  error:&error]) {
        TPLog(@"Doi ten dot backup loi: %@ -> %@ (%@)", oldName, candidate, error.localizedDescription);
        return nil;
    }
    [self recordHistoryAction:@"Đổi tên đợt backup" packageID:@"" ok:YES
                       detail:[NSString stringWithFormat:@"%@ → %@", oldName, candidate]];
    return candidate;
}

#pragma mark - Backup

+ (TPBackupItem *)backupPackage:(TPPackage *)package intoSession:(NSString *)sessionDirectory progress:(void (^)(NSString *, float))progress error:(NSString **)errorMessage {
    return [self backupPackage:package intoSession:sessionDirectory
                       options:[TPBackupOptions defaultOptions]
                      progress:progress error:errorMessage];
}

// Chép 1 file nguồn vào thư mục đợt: thử trực tiếp, không được thì qua helper root.
+ (BOOL)copySourceFile:(NSString *)src toPath:(NSString *)dest {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:dest error:nil];
    NSError *copyError = nil;
    if ([fm copyItemAtPath:src toPath:dest error:&copyError]) return YES;
    NSString *helperError = nil;
    BOOL ok = [TPHelperClient copyFileAtPath:src toPath:dest mode:0644 uid:501 gid:501 error:&helperError];
    if (!ok) {
        TPLog(@"Khong chep duoc %@ (truc tiep: %@; helper: %@)", src,
              copyError.localizedDescription ?: @"", helperError ?: @"");
    }
    return ok;
}

+ (TPBackupItem *)backupPackage:(TPPackage *)package
                    intoSession:(NSString *)sessionDirectory
                        options:(TPBackupOptions *)options
                       progress:(void (^)(NSString *, float))progress
                          error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    TPScheme scheme = options.scheme != TPSchemeUnknown ? options.scheme : [TPSchemeUtil deviceScheme];

    // 1) Rà prefs + dữ liệu TRƯỚC khi đóng gói để nhúng vào .deb.
    if (progress) progress(@"Đang rà thông số (prefs)…", 0.1f);
    NSMutableArray<NSDictionary *> *prefsBackups = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *extraEntries = [NSMutableArray array];
    BOOL prefsScanned = options.includePrefs;
    if (options.includePrefs) {
        for (NSDictionary<NSString *, NSString *> *found in [TPDpkg prefsFilesForPackage:package]) {
            NSString *label = found[@"label"] ?: @"";
            NSString *src = found[@"source"] ?: @"";
            if (src.length == 0) continue;
            NSString *safeLabel = [[label componentsSeparatedByCharactersInSet:
                                    [NSCharacterSet characterSetWithCharactersInString:@"/:"]]
                                   componentsJoinedByString:@"_"];
            if (safeLabel.length == 0) safeLabel = @"prefs";
            NSString *fileName = [NSString stringWithFormat:@"%@.prefs.%@.plist", package.packageID, safeLabel];
            NSString *dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            NSUInteger n = 1;
            while ([TPDpkg pathExistsAt:dest]) {
                n++;
                fileName = [NSString stringWithFormat:@"%@.prefs.%@-%lu.plist", package.packageID, safeLabel, (unsigned long)n];
                dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            }
            if (![self copySourceFile:src toPath:dest]) continue;
            NSData *data = [NSData dataWithContentsOfFile:dest];
            // Nhúng vào .deb đúng đường dẫn gốc (var/mobile/... giữ nguyên mọi dạng máy;
            // prefs trong jbroot thì theo dạng đích).
            NSString *neutral = [TPConvert neutralPathForDebPath:src];
            NSString *debEntryPath = [TPConvert pathForNeutralPath:neutral scheme:scheme];
            if (data) {
                [extraEntries addObject:@{ @"path": debEntryPath, @"data": data, @"mode": @0644 }];
            }
            [prefsBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
            TPLog(@"Da backup prefs %@ -> %@ (nhung vao .deb tai %@)", src, fileName, debEntryPath);
        }
    }
    NSMutableArray<NSDictionary *> *dataBackups = [NSMutableArray array];
    if (options.includeData) {
        if (progress) progress(@"Đang rà dữ liệu của tweak…", 0.2f);
        for (NSDictionary<NSString *, NSString *> *found in [TPDpkg dataFilesForPackage:package]) {
            NSString *src = found[@"source"] ?: @"";
            NSString *label = found[@"label"] ?: src.lastPathComponent;
            if (src.length == 0) continue;
            NSString *safeName = [[label componentsSeparatedByString:@"/"] componentsJoinedByString:@"_"];
            NSString *fileName = [NSString stringWithFormat:@"%@.data.%@", package.packageID, safeName];
            NSString *dest = [sessionDirectory stringByAppendingPathComponent:fileName];
            if (![self copySourceFile:src toPath:dest]) continue;
            NSData *data = [NSData dataWithContentsOfFile:dest];
            NSString *neutral = [TPConvert neutralPathForDebPath:src];
            if (data) {
                [extraEntries addObject:@{ @"path": [TPConvert pathForNeutralPath:neutral scheme:scheme],
                                           @"data": data, @"mode": @0644 }];
            }
            [dataBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
        }
    }

    // 2) Đóng gói .deb theo dạng đích, prefs/dữ liệu đã nhúng sẵn.
    if (progress) progress(@"Đang đóng gói .deb…", 0.4f);
    NSUInteger packed = 0;
    NSUInteger skipped = 0;
    NSError *buildError = nil;
    NSString *debPath = [TPDebBuilder buildDebForPackage:package
                                              toDirectory:sessionDirectory
                                                   scheme:scheme
                                             extraEntries:extraEntries
                                                fileCount:&packed skipped:&skipped error:&buildError];
    if (!debPath) {
        NSString *message = buildError.localizedDescription ?: @"Đóng gói .deb thất bại";
        if (errorMessage) *errorMessage = message;
        [self recordHistoryAction:@"Backup" packageID:package.packageID ok:NO detail:message];
        return nil;
    }
    // Đổi tên file .deb gắn hậu tố dạng máy khi convert khác dạng máy hiện tại.
    NSArray<NSString *> *convertWarnings = @[];
    if (scheme != [TPSchemeUtil deviceScheme]) {
        convertWarnings = [TPConvert convertWarningsForDebAtPath:debPath toScheme:scheme];
        NSString *suffix = [NSString stringWithFormat:@"-%@.deb", [TPSchemeUtil nameForScheme:scheme].lowercaseString];
        NSString *renamed = [[debPath stringByDeletingPathExtension] stringByAppendingString:suffix];
        if (![TPDpkg pathExistsAt:renamed] &&
            [fm moveItemAtPath:debPath toPath:renamed error:nil]) {
            debPath = renamed;
        }
    }

    // 3) Kiểm tra toàn vẹn + tự kiểm tra 3 màu.
    if (progress) progress(@"Đang kiểm tra lại file .deb…", 0.8f);
    NSMutableSet<NSString *> *expected = [NSMutableSet set];
    for (NSString *listed in package.listedPaths) {
        NSString *real = [TPDpkg realPathForListedPath:listed];
        if (!real) continue;
        struct stat st;
        if (lstat([real fileSystemRepresentation], &st) != 0) continue;
        if (S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)) {
            [expected addObject:[TPDebBuilder debPathForListedPath:listed scheme:scheme]];
        }
    }
    for (NSDictionary *extra in extraEntries) {
        [expected addObject:extra[@"path"]];
    }
    NSError *readError = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:&readError];
    NSMutableSet<NSString *> *foundPaths = [NSMutableSet set];
    NSMutableArray<NSDictionary *> *fileList = [NSMutableArray array];
    NSArray<NSString *> *scriptNames = @[];
    if (reader) {
        for (TPDebEntry *entry in reader.dataEntries) {
            NSMutableDictionary *row = [NSMutableDictionary dictionary];
            row[@"path"] = entry.path;
            row[@"size"] = @(entry.size);
            row[@"type"] = [NSString stringWithFormat:@"%c", entry.type];
            if (entry.isFile) {
                NSData *data = [reader dataForEntry:entry];
                if (data) row[@"sha256"] = [TPArchive sha256HexForData:data];
            }
            [fileList addObject:[row copy]];
            if (entry.isFile || entry.isLink) [foundPaths addObject:entry.path];
        }
        scriptNames = reader.maintainerScriptNames;
    }
    NSMutableSet<NSString *> *missing = [expected mutableCopy];
    [missing minusSet:foundPaths];
    BOOL integrityOK = reader != nil && missing.count == 0;
    NSString *prefsNote = nil;
    if (!prefsScanned) {
        prefsNote = @"không kèm prefs (theo tuỳ chọn)";
    } else if (prefsBackups.count > 0) {
        prefsNote = [NSString stringWithFormat:@"có %lu file prefs", (unsigned long)prefsBackups.count];
    } else {
        prefsNote = @"tweak chưa có file prefs trên máy (đã rà kỹ, không phải lỗi)";
    }
    NSString *integrityNote = nil;
    if (reader == nil) {
        integrityNote = [NSString stringWithFormat:@"Không đọc lại được .deb: %@",
                         readError.localizedDescription ?: @"lỗi không rõ"];
    } else if (integrityOK) {
        integrityNote = [NSString stringWithFormat:@"Đủ %lu/%lu file · %@",
                         (unsigned long)foundPaths.count, (unsigned long)expected.count, prefsNote];
    } else {
        integrityNote = [NSString stringWithFormat:@"Thiếu %lu file so với danh sách gốc (%lu) · %@",
                         (unsigned long)missing.count, (unsigned long)expected.count, prefsNote];
    }

    NSDate *now = [NSDate date];
    TPBackupItem *item = [[TPBackupItem alloc] init];
    item.sessionName = sessionDirectory.lastPathComponent;
    item.sessionRoot = sessionDirectory.stringByDeletingLastPathComponent;
    item.date = now;
    item.packageID = package.packageID;
    item.displayName = package.displayName;
    item.version = package.version;
    item.author = package.author;
    item.debPath = debPath;
    struct stat dst;
    item.debSize = lstat([debPath fileSystemRepresentation], &dst) == 0 ? (unsigned long long)dst.st_size : 0;
    item.prefsBackups = [prefsBackups copy];
    item.dataBackups = [dataBackups copy];
    item.fileList = [fileList copy];
    item.dependsRaw = package.dependsRaw;
    item.conflictsRaw = package.conflictsRaw;
    NSDictionary<NSString *, NSString *> *origin = [TPDpkg sourceInfoForPackageID:package.packageID];
    item.originSourceName = origin[@"sourceName"] ?: @"";
    item.originSourceURL = origin[@"sourceURL"] ?: @"";
    item.scriptNames = scriptNames;
    item.integrityOK = integrityOK;
    item.integrityNote = integrityNote;
    item.legacy = NO;
    item.scheme = scheme;
    item.convertWarnings = convertWarnings;
    item.checkPercent = -1;
    item.checkColor = 1;

    // Tự kiểm tra 3 màu ngay sau backup.
    TPCheckResult *check = [TPCheck checkDebAtPath:debPath item:item];
    item.checkPercent = check.percent;
    item.checkColor = check.color;

    NSDictionary *manifest = @{
        @"package": package.packageID ?: @"",
        @"name": package.displayName ?: @"",
        @"version": package.version ?: @"",
        @"author": package.author ?: @"",
        @"date": @([now timeIntervalSince1970]),
        @"deb": debPath.lastPathComponent ?: @"",
        @"scheme": [TPSchemeUtil nameForScheme:scheme],
        @"prefs": [prefsBackups copy],
        @"data": [dataBackups copy],
        @"files": [fileList copy],
        @"depends": package.dependsRaw ?: @"",
        @"conflicts": package.conflictsRaw ?: @"",
        @"originSourceName": item.originSourceName ?: @"",
        @"originSourceURL": item.originSourceURL ?: @"",
        @"scripts": scriptNames ?: @[],
        @"integrityOK": @(integrityOK),
        @"integrityNote": integrityNote ?: @"",
        @"checkPercent": @(item.checkPercent),
        @"checkColor": @(item.checkColor),
        @"convertWarnings": convertWarnings ?: @[],
        @"appVersion": @"1.2.1",
    };
    NSString *manifestPath = [sessionDirectory stringByAppendingPathComponent:
                              [package.packageID stringByAppendingString:@".manifest.json"]];
    NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest
                                                           options:NSJSONWritingPrettyPrinted error:nil];
    [manifestData writeToFile:manifestPath atomically:YES];
    // Báo cáo kiểm tra dạng text đi kèm (vào zip luôn nếu chọn nén).
    NSString *reportPath = [sessionDirectory stringByAppendingPathComponent:
                            [package.packageID stringByAppendingString:@".kiem-tra.txt"]];
    [[check reportText] writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

    if (progress) progress(@"Xong", 1.0f);
    [self recordHistoryAction:@"Backup" packageID:package.packageID ok:YES
                       detail:[NSString stringWithFormat:@"%@ — %@ · kiểm tra %ld%%",
                               package.version, integrityNote, (long)item.checkPercent]];
    TPLog(@"Backup xong %@: %@, prefs: %lu, data: %lu, kiem tra %ld%%",
          package.packageID, integrityNote, (unsigned long)prefsBackups.count,
          (unsigned long)dataBackups.count, (long)item.checkPercent);
    return item;
}

#pragma mark - Quét kho

+ (NSArray<TPBackupItem *> *)allItems {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [self backupRoot];
    NSMutableArray<TPBackupItem *> *items = [NSMutableArray array];
    NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:root error:nil] ?: @[];
    for (NSString *child in children) {
        NSString *childPath = [root stringByAppendingPathComponent:child];
        BOOL isDir = NO;
        [fm fileExistsAtPath:childPath isDirectory:&isDir];
        if (isDir && [child hasPrefix:@"Backup-"]) {
            for (NSString *inner in [fm contentsOfDirectoryAtPath:childPath error:nil] ?: @[]) {
                if ([inner hasSuffix:@".manifest.json"]) {
                    TPBackupItem *item = [self itemFromManifestAtPath:[childPath stringByAppendingPathComponent:inner] sessionName:child];
                    if (item) [items addObject:item];
                }
            }
        } else if (!isDir && [child.lowercaseString hasSuffix:@".deb"]) {
            TPBackupItem *item = [self legacyItemForDebAtPath:childPath];
            if (item) [items addObject:item];
        }
    }
    [items sortUsingComparator:^NSComparisonResult(TPBackupItem *a, TPBackupItem *b) {
        return [b.date compare:a.date];
    }];
    return [items copy];
}

+ (TPBackupItem *)itemFromManifestAtPath:(NSString *)manifestPath sessionName:(NSString *)sessionName {
    NSData *data = [NSData dataWithContentsOfFile:manifestPath];
    if (!data) return nil;
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![m isKindOfClass:[NSDictionary class]]) return nil;
    NSString *sessionDir = manifestPath.stringByDeletingLastPathComponent;
    TPBackupItem *item = [[TPBackupItem alloc] init];
    item.sessionName = sessionName;
    item.date = [NSDate dateWithTimeIntervalSince1970:[m[@"date"] doubleValue]];
    item.packageID = m[@"package"] ?: @"";
    item.displayName = m[@"name"] ?: item.packageID;
    item.version = m[@"version"] ?: @"";
    item.author = m[@"author"] ?: @"";
    item.debPath = [sessionDir stringByAppendingPathComponent:m[@"deb"] ?: @""];
    struct stat st;
    item.debSize = lstat([item.debPath fileSystemRepresentation], &st) == 0 ? (unsigned long long)st.st_size : 0;
    item.prefsBackups = [m[@"prefs"] isKindOfClass:[NSArray class]] ? m[@"prefs"] : @[];
    item.fileList = [m[@"files"] isKindOfClass:[NSArray class]] ? m[@"files"] : @[];
    item.dependsRaw = m[@"depends"] ?: @"";
    item.conflictsRaw = m[@"conflicts"] ?: @"";
    item.originSourceName = m[@"originSourceName"] ?: @"";
    item.originSourceURL = m[@"originSourceURL"] ?: @"";
    item.scriptNames = [m[@"scripts"] isKindOfClass:[NSArray class]] ? m[@"scripts"] : @[];
    item.integrityOK = [m[@"integrityOK"] boolValue];
    item.integrityNote = m[@"integrityNote"] ?: @"";
    item.dataBackups = [m[@"data"] isKindOfClass:[NSArray class]] ? m[@"data"] : @[];
    item.checkPercent = m[@"checkPercent"] ? [m[@"checkPercent"] integerValue] : -1;
    item.checkColor = m[@"checkColor"] ? [m[@"checkColor"] integerValue] : (item.integrityOK ? 0 : 1);
    item.convertWarnings = [m[@"convertWarnings"] isKindOfClass:[NSArray class]] ? m[@"convertWarnings"] : @[];
    item.scheme = [self schemeFromManifestName:m[@"scheme"]];
    if (item.scheme == TPSchemeUnknown) item.scheme = [TPSchemeUtil deviceScheme];
    item.legacy = NO;
    if (![TPDpkg pathExistsAt:item.debPath]) return nil;
    return item;
}

+ (TPBackupItem *)legacyItemForDebAtPath:(NSString *)debPath {
    NSError *error = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:&error];
    if (!reader) {
        TPLog(@"Bo qua .deb le khong doc duoc %@: %@", debPath.lastPathComponent, error.localizedDescription);
        return nil;
    }
    TPBackupItem *item = [[TPBackupItem alloc] init];
    item.sessionName = @"";
    item.packageID = [reader controlField:@"Package"];
    if (item.packageID.length == 0) item.packageID = debPath.lastPathComponent.stringByDeletingPathExtension;
    NSString *name = [reader controlField:@"Name"];
    item.displayName = name.length > 0 ? name : item.packageID;
    item.version = [reader controlField:@"Version"];
    NSString *author = [reader controlField:@"Author"];
    if (author.length == 0) author = [reader controlField:@"Maintainer"];
    item.author = author;
    item.debPath = debPath;
    struct stat st;
    if (lstat([debPath fileSystemRepresentation], &st) == 0) {
        item.debSize = (unsigned long long)st.st_size;
        item.date = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
    }
    NSMutableArray<NSDictionary *> *fileList = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) {
        [fileList addObject:@{ @"path": entry.path,
                               @"size": @(entry.size),
                               @"type": [NSString stringWithFormat:@"%c", entry.type] }];
    }
    item.fileList = [fileList copy];
    item.prefsBackups = @[];
    item.dependsRaw = [reader controlField:@"Depends"];
    item.conflictsRaw = [reader controlField:@"Conflicts"];
    item.scriptNames = reader.maintainerScriptNames;
    item.integrityOK = YES;
    item.integrityNote = @"Bản lẻ từ TweakPacker 1.0.0 — chưa có manifest/prefs";
    item.checkPercent = -1;
    item.checkColor = 1;
    NSMutableArray<NSString *> *legacyPaths = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) [legacyPaths addObject:entry.path];
    item.scheme = [TPSchemeUtil schemeForArchitecture:[reader controlField:@"Architecture"] paths:legacyPaths];
    item.legacy = YES;
    return item;
}

+ (BOOL)deleteItem:(TPBackupItem *)item error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *sessionDir = [item sessionDirectory];
    NSMutableArray<NSString *> *targets = [NSMutableArray arrayWithObject:item.debPath];
    for (NSDictionary<NSString *, NSString *> *prefs in item.prefsBackups) {
        NSString *file = prefs[@"file"];
        if (file.length > 0) [targets addObject:[sessionDir stringByAppendingPathComponent:file]];
    }
    for (NSDictionary *dataFile in item.dataBackups ?: @[]) {
        NSString *file = dataFile[@"file"];
        if (file.length > 0) [targets addObject:[sessionDir stringByAppendingPathComponent:file]];
    }
    [targets addObject:[sessionDir stringByAppendingPathComponent:
                        [item.packageID stringByAppendingString:@".kiem-tra.txt"]]];
    if (item.archivePath.length > 0) {
        targets = [NSMutableArray arrayWithObject:item.archivePath];
    }
    if (!item.legacy) {
        [targets addObject:[sessionDir stringByAppendingPathComponent:[item.packageID stringByAppendingString:@".manifest.json"]]];
    }
    for (NSString *path in targets) {
        NSError *error = nil;
        if ([TPDpkg pathExistsAt:path] && ![fm removeItemAtPath:path error:&error]) {
            if (errorMessage) *errorMessage = error.localizedDescription;
            return NO;
        }
    }
    if (!item.legacy) {
        NSArray *rest = [fm contentsOfDirectoryAtPath:sessionDir error:nil];
        if (rest.count == 0) [fm removeItemAtPath:sessionDir error:nil];
    }
    [self recordHistoryAction:@"Xoá backup" packageID:item.packageID ok:YES detail:item.version];
    TPLog(@"Da xoa ban backup %@ %@", item.packageID, item.version);
    return YES;
}

+ (unsigned long long)totalSizeOfItems:(NSArray<TPBackupItem *> *)items {
    unsigned long long total = 0;
    for (TPBackupItem *item in items) total += item.debSize;
    return total;
}

#pragma mark - Nhật ký

+ (NSString *)historyFilePath {
    return [[self backupRoot] stringByAppendingPathComponent:@"history.json"];
}

+ (void)recordHistoryAction:(NSString *)action packageID:(NSString *)packageID ok:(BOOL)ok detail:(NSString *)detail {
    @synchronized (self) {
        [self recordHistoryActionLocked:action packageID:packageID ok:ok detail:detail];
    }
}

+ (void)recordHistoryActionLocked:(NSString *)action packageID:(NSString *)packageID ok:(BOOL)ok detail:(NSString *)detail {
    NSString *path = [self historyFilePath];
    NSMutableArray *entries = [NSMutableArray array];
    NSData *existing = [NSData dataWithContentsOfFile:path];
    if (existing) {
        id parsed = [NSJSONSerialization JSONObjectWithData:existing options:0 error:nil];
        if ([parsed isKindOfClass:[NSArray class]]) [entries addObjectsFromArray:parsed];
    }
    [entries addObject:@{
        @"time": @([[NSDate date] timeIntervalSince1970]),
        @"action": action ?: @"",
        @"package": packageID ?: @"",
        @"ok": @(ok),
        @"detail": detail ?: @"",
    }];
    while (entries.count > 300) [entries removeObjectAtIndex:0];
    NSData *data = [NSJSONSerialization dataWithJSONObject:entries options:0 error:nil];
    [data writeToFile:path atomically:YES];
}

+ (NSArray<NSDictionary *> *)historyEntries {
    NSData *data = [NSData dataWithContentsOfFile:[self historyFilePath]];
    if (!data) return @[];
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary *> *clean = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if ([entry isKindOfClass:[NSDictionary class]]) [clean addObject:entry];
    }
    return [[clean reverseObjectEnumerator] allObjects];
}

#pragma mark - So sánh

+ (NSDictionary *)compareItem:(TPBackupItem *)a withItem:(TPBackupItem *)b {
    NSMutableDictionary<NSString *, NSNumber *> *mapA = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *mapB = [NSMutableDictionary dictionary];
    for (NSDictionary *f in a.fileList) {
        NSString *type = f[@"type"];
        if ([type isEqualToString:@"0"] || [type isEqualToString:@"2"]) mapA[f[@"path"]] = f[@"size"];
    }
    for (NSDictionary *f in b.fileList) {
        NSString *type = f[@"type"];
        if ([type isEqualToString:@"0"] || [type isEqualToString:@"2"]) mapB[f[@"path"]] = f[@"size"];
    }
    NSMutableArray<NSString *> *added = [NSMutableArray array];
    NSMutableArray<NSString *> *removed = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *changed = [NSMutableArray array];
    for (NSString *path in mapB) {
        if (!mapA[path]) [added addObject:path];
    }
    for (NSString *path in mapA) {
        if (!mapB[path]) {
            [removed addObject:path];
        } else if (![mapA[path] isEqualToNumber:mapB[path]]) {
            [changed addObject:@{ @"path": path, @"sizeA": mapA[path], @"sizeB": mapB[path] }];
        }
    }
    [added sortUsingSelector:@selector(compare:)];
    [removed sortUsingSelector:@selector(compare:)];
    [changed sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        return [x[@"path"] compare:y[@"path"]];
    }];
    return @{ @"added": [added copy], @"removed": [removed copy], @"changed": [changed copy] };
}

@end
