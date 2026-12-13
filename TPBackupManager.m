#import "TPBackupManager.h"
#import "TPFastCore.h"
#import "TPDpkg.h"
#import "TPDebBuilder.h"
#import "TPDebReader.h"
#import "TPLog.h"
#import "TPArchive.h"
#import "TPCheck.h"
#import "TPConvert.h"
#import "TPHelperClient.h"
#import "TPRepo.h"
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
    options.includeData = YES;
    options.includeRepo = [TPRepo includeInBackupZip];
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

+ (BOOL)pathContainsCanonicalJbrootMarker:(NSString *)path {
    NSString *p = path ?: @"";
    return [p containsString:@"preboot/"] ||
           [p containsString:@"/procursus/"] ||
           [p hasPrefix:@"procursus/"] ||
           [p containsString:@".jbroot-"] ||
           [p containsString:@"/.jbroot/"] ||
           [p hasPrefix:@".jbroot/"] ||
           [p hasPrefix:@"private/"];
}

// Bóc mọi tiền tố jbroot canonical khỏi đường dẫn nguồn. Nguồn prefs trên
// Dopamine thường bị canonical hoá thành
// /private/preboot/<hash>/dopamine-XXX/procursus/Library/... trong khi
// jbPrefix là /var/jb, nên cách cũ (chỉ bóc /var/jb) để lọt nguyên đường
// dẫn canonical vào .deb (bằng chứng libSandy 1.2.7). Lặp tới khi ổn định
// để xử lý cả dạng lồng nhau (var/jb/private/preboot/.../procursus/...).
+ (NSString *)normalizedNeutralPathForSourcePath:(NSString *)path {
    NSString *p = [(path ?: @"") stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSInteger iteration = 0; iteration < 8; iteration++) {
        NSString *before = p;
        while ([p hasPrefix:@"./"]) p = [p substringFromIndex:2];
        while ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
        if ([p hasPrefix:@"private/var/jb/"]) {
            p = [p substringFromIndex:@"private/var/jb/".length];
        } else if ([p hasPrefix:@"private/var/"]) {
            // /private/var/mobile/... -> var/mobile/... (giữ nguyên phần var/).
            p = [p substringFromIndex:@"private/".length];
        }
        // .../procursus/... của jbroot canonical trong preboot.
        if ([p hasPrefix:@"procursus/"]) {
            p = [p substringFromIndex:@"procursus/".length];
        } else {
            NSRange procursus = [p rangeOfString:@"/procursus/"];
            if (procursus.location != NSNotFound) {
                NSString *prefix = [p substringToIndex:procursus.location];
                if ([prefix containsString:@"preboot"] ||
                    [prefix containsString:@"dopamine-"] ||
                    [prefix containsString:@".jbroot-"] ||
                    [prefix hasPrefix:@"private/"]) {
                    p = [p substringFromIndex:procursus.location + procursus.length];
                }
            }
        }
        // private/preboot/<hash>/dopamine-XXX/... (không có procursus).
        if ([p containsString:@"preboot/"]) {
            NSRange dopamine = [p rangeOfString:@"/dopamine-"];
            if (dopamine.location != NSNotFound) {
                NSRange slash = [p rangeOfString:@"/" options:0
                                            range:NSMakeRange(dopamine.location + 1,
                                                              p.length - dopamine.location - 1)];
                if (slash.location != NSNotFound) {
                    p = [p substringFromIndex:slash.location + 1];
                }
            }
        }
        // .jbroot-XXXX/ (roothide) và .jbroot/ ở bất kỳ vị trí tiền tố nào.
        for (NSString *marker in @[@".jbroot-", @".jbroot/"]) {
            if ([p hasPrefix:marker]) {
                NSRange slash = [p rangeOfString:@"/"];
                if (slash.location != NSNotFound) {
                    p = [p substringFromIndex:slash.location + 1];
                }
            } else {
                NSRange found = [p rangeOfString:[@"/" stringByAppendingString:marker]];
                if (found.location != NSNotFound) {
                    NSUInteger segmentStart = found.location + 1;
                    NSRange slash = [p rangeOfString:@"/" options:0
                                                range:NSMakeRange(segmentStart,
                                                                  p.length - segmentStart)];
                    if (slash.location != NSNotFound) {
                        p = [p substringFromIndex:slash.location + 1];
                    }
                }
            }
        }
        if ([p isEqualToString:@"var/jb"]) {
            p = @"";
        } else if ([p hasPrefix:@"var/jb/"]) {
            p = [p substringFromIndex:@"var/jb/".length];
        }
        if ([p isEqualToString:before]) break;
    }
    return p;
}

+ (NSString *)embedPathForSourcePath:(NSString *)path scheme:(TPScheme)scheme {
    NSString *neutral = [self normalizedNeutralPathForSourcePath:path];
    if (neutral.length == 0) return @"";
    NSString *embed = nil;
    if ([neutral isEqualToString:@"var/mobile"] ||
        [neutral hasPrefix:@"var/mobile/"]) {
        embed = neutral;
    } else if (scheme == TPSchemeRootless) {
        embed = [@"var/jb/" stringByAppendingString:neutral];
    } else {
        embed = neutral;
    }
    if ([self pathContainsCanonicalJbrootMarker:embed]) {
        // Lớp phòng thủ cuối: chuẩn hoá lại chính kết quả rồi áp dạng đích.
        NSString *retryNeutral = [self normalizedNeutralPathForSourcePath:embed];
        if (retryNeutral.length > 0 &&
            ![retryNeutral isEqualToString:@"var/mobile"] &&
            ![retryNeutral hasPrefix:@"var/mobile/"] &&
            scheme == TPSchemeRootless) {
            embed = [@"var/jb/" stringByAppendingString:retryNeutral];
        } else {
            embed = retryNeutral;
        }
    }
    if ([self pathContainsCanonicalJbrootMarker:embed]) {
        TPLog(@"CANH BAO LON: duong dan nhung van con dau vet canonical cua may nguon: %@ (nguon %@) — file nay se cai sai cho!", embed, path);
    }
    return embed;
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
    // Kem danh sach repo Sileo vao dot backup truoc khi nen (cong tac Repo, mac dinh bat).
    [TPRepo writeRepoFilesIntoDirectory:sessionDirectory];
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
    NSMutableArray<NSString *> *embedWarnings = [NSMutableArray array];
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
            // Nhúng vào .deb theo đường dẫn đã chuẩn hoá (bóc jbroot canonical
            // preboot/procursus/.jbroot-XXXX//var/jb; var/mobile/... giữ nguyên
            // mọi dạng máy, prefs trong jbroot thì theo dạng đích).
            NSString *neutral = [self normalizedNeutralPathForSourcePath:src];
            NSString *debEntryPath = [self embedPathForSourcePath:src scheme:scheme];
            if (data && debEntryPath.length > 0) {
                [extraEntries addObject:@{ @"path": debEntryPath, @"data": data, @"mode": @0644 }];
            }
            if ([self pathContainsCanonicalJbrootMarker:debEntryPath]) {
                NSString *warning = [NSString stringWithFormat:
                    @"⚠ Prefs %@ nhúng sai đường dẫn canonical %@ — file sẽ cài sai chỗ, cần kiểm tra lại bản backup này.",
                    src.lastPathComponent, debEntryPath];
                if (![embedWarnings containsObject:warning]) [embedWarnings addObject:warning];
                TPLog(@"CANH BAO LON: %@", warning);
            }
            [prefsBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"embedPath": debEntryPath, @"neutralPath": neutral,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
            TPLog(@"Da backup prefs %@ -> %@ (nhung vao .deb tai %@)", src, fileName, debEntryPath);
        }
    }
    // Ung vien prefs khop manh ten: chi ghi vao manifest/bao cao de anh tick
    // xac nhan o trang chi tiet — KHONG tu nhung vao .deb (loi gom nham 1.2.3).
    NSArray<NSDictionary *> *prefsCandidates = options.includePrefs
        ? [TPDpkg prefsCandidatesForPackage:package] : @[];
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
            NSString *neutral = [self normalizedNeutralPathForSourcePath:src];
            NSString *debEntryPath = [self embedPathForSourcePath:src scheme:scheme];
            if (data && debEntryPath.length > 0) {
                [extraEntries addObject:@{ @"path": debEntryPath,
                                           @"data": data, @"mode": @0644 }];
            }
            if ([self pathContainsCanonicalJbrootMarker:debEntryPath]) {
                NSString *warning = [NSString stringWithFormat:
                    @"⚠ Dữ liệu %@ nhúng sai đường dẫn canonical %@ — file sẽ cài sai chỗ, cần kiểm tra lại bản backup này.",
                    src.lastPathComponent, debEntryPath];
                if (![embedWarnings containsObject:warning]) [embedWarnings addObject:warning];
                TPLog(@"CANH BAO LON: %@", warning);
            }
            [dataBackups addObject:@{
                @"label": label, @"file": fileName, @"source": src,
                @"embedPath": debEntryPath, @"neutralPath": neutral,
                @"size": @(data.length),
                @"sha256": data ? [TPArchive sha256HexForData:data] : @"",
            }];
            TPLog(@"Da backup du lieu %@ -> %@ (nhung vao .deb tai %@)", src, fileName, debEntryPath);
        }
    }

    // 2) Đóng gói .deb theo dạng đích, prefs/dữ liệu đã nhúng sẵn.
    [TPConvert resetPatchWarnings];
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
    // Cảnh báo nhúng sai đường dẫn phải hiện kể cả khi không convert dạng máy.
    NSMutableArray<NSString *> *mergedWarnings = [embedWarnings mutableCopy];
    if (scheme != [TPSchemeUtil deviceScheme]) {
        for (NSString *warning in [TPConvert convertWarningsForDebAtPath:debPath toScheme:scheme]) {
            if (![mergedWarnings containsObject:warning]) [mergedWarnings addObject:warning];
        }
        for (NSString *warning in [TPConvert takePatchWarnings]) {
            if (![mergedWarnings containsObject:warning]) [mergedWarnings addObject:warning];
        }
        for (NSString *warning in mergedWarnings) {
            TPLog(@"Canh bao convert %@: %@", package.packageID, warning);
        }
        NSString *suffix = [NSString stringWithFormat:@"-%@.deb", [TPSchemeUtil nameForScheme:scheme].lowercaseString];
        NSString *renamed = [[debPath stringByDeletingPathExtension] stringByAppendingString:suffix];
        if (![TPDpkg pathExistsAt:renamed] &&
            [fm moveItemAtPath:debPath toPath:renamed error:nil]) {
            debPath = renamed;
        }
    }
    NSArray<NSString *> *convertWarnings = [mergedWarnings copy];

    // 3) Kiểm tra toàn vẹn + tự kiểm tra 3 màu.
    if (progress) progress(@"Đang kiểm tra lại file .deb…", 0.8f);
    NSMutableSet<NSString *> *expected = [NSMutableSet set];
    for (NSString *listed in package.listedPaths) {
        NSString *real = [TPDpkg realPathForListedPath:listed];
        if (!real) continue;
        struct stat st;
        if (lstat([real fileSystemRepresentation], &st) != 0) continue;
        if (S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)) {
            NSString *debPath = [TPDebBuilder debPathForListedPath:listed scheme:scheme];
            // /var, /var/jb la symlink jailbreak: khong dong goi, khong tinh la thieu.
            if ([debPath isEqualToString:@"var"] || [debPath isEqualToString:@"var/jb"] ||
                [listed isEqualToString:@"/var"] || [listed isEqualToString:@"/var/jb"]) continue;
            [expected addObject:debPath];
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
    NSMutableSet<NSString *> *extra = [foundPaths mutableCopy];
    [extra minusSet:expected];
    // Kiểm chứng sau đóng gói: không đường dẫn nào trong .deb được còn dấu
    // vết jbroot canonical của máy nguồn (preboot/procursus/.jbroot-).
    NSMutableArray<NSString *> *badEmbedPaths = [NSMutableArray array];
    for (NSString *path in [foundPaths.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if ([self pathContainsCanonicalJbrootMarker:path]) {
            [badEmbedPaths addObject:path];
            TPLog(@"CANH BAO LON: Backup %@: file trong .deb con duong dan canonical cua may nguon: %@ — se cai sai cho!",
                  package.packageID, path);
        }
    }
    BOOL integrityOK = reader != nil && missing.count == 0 && extra.count == 0 &&
                       badEmbedPaths.count == 0;
    NSMutableArray<NSDictionary *> *extraFiles = [NSMutableArray array];
    for (NSString *path in [extra.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *full = [@"/" stringByAppendingString:path];
        NSString *type = [path hasSuffix:@".dylib"] ? @"thư viện tweak (.dylib)"
            : [path hasSuffix:@".plist"] ? @"file cấu hình (.plist)"
            : @"file của tweak";
        [extraFiles addObject:@{ @"name": path.lastPathComponent ?: path,
                                 @"path": full, @"type": type,
                                 @"detail": @"không thuộc danh sách gốc dpkg/prefs đã chọn" }];
        TPLog(@"Backup %@: THUA file %@ (%@) tai %@ — khong thuoc danh sach goc",
              package.packageID, path.lastPathComponent, type, full);
    }
    // Liet ke tung file thieu: ten + duong dan day du + loai — khong bao gio chi bao so luong.
    NSMutableArray<NSDictionary *> *missingFiles = [NSMutableArray array];
    for (NSString *path in [missing.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *full = [@"/" stringByAppendingString:path];
        NSString *type = [path hasSuffix:@".dylib"] ? @"thư viện tweak (.dylib)"
            : [path hasSuffix:@".plist"] ? @"file cấu hình (.plist)"
            : [path containsString:@".bundle/"] ? @"file trong bundle cài đặt"
            : [path containsString:@".app/"] ? @"file trong app đi kèm"
            : @"file của tweak";
        [missingFiles addObject:@{ @"name": path.lastPathComponent ?: path,
                                   @"path": full, @"type": type }];
        TPLog(@"Backup %@: THIEU file %@ (%@) — duong dan du kien %@", package.packageID,
              path.lastPathComponent, type, full);
    }
    NSString *missingDetail = @"";
    if (missingFiles.count > 0) {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (NSDictionary *m in missingFiles) {
            [lines addObject:[NSString stringWithFormat:@"%@ (%@) tại %@", m[@"name"], m[@"type"], m[@"path"]]];
        }
        missingDetail = [NSString stringWithFormat:@"Thiếu %lu file: %@",
                         (unsigned long)missingFiles.count,
                         [lines componentsJoinedByString:@"; "]];
    }
    NSString *candidatesNote = prefsCandidates.count > 0
        ? [NSString stringWithFormat:
           @" · có %lu file prefs ứng viên mơ hồ (chưa kèm; duyệt chung cả đợt ở bảng kết quả hoặc tick ở trang chi tiết tweak): %@",
           (unsigned long)prefsCandidates.count,
           [[prefsCandidates valueForKey:@"source"] componentsJoinedByString:@", "]]
        : @"";
    NSString *prefsNote = nil;
    if (!prefsScanned) {
        prefsNote = @"không kèm prefs (theo tuỳ chọn)";
    } else if (prefsBackups.count > 0) {
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        for (NSDictionary *p in prefsBackups) [paths addObject:p[@"source"] ?: @""];
        prefsNote = [NSString stringWithFormat:@"có %lu file prefs: %@",
                     (unsigned long)prefsBackups.count,
                     [paths componentsJoinedByString:@", "]];
    } else {
        prefsNote = [NSString stringWithFormat:
            @"không thấy file prefs. Đã rà: %@. Nếu anh đã chỉnh tay tweak này, bấm 'Tìm prefs toàn máy' ở trang chi tiết tweak.",
            [TPDpkg lastPrefsSearchReport]];
    }
    NSString *integrityNote = nil;
    if (reader == nil) {
        integrityNote = [NSString stringWithFormat:@"Không đọc lại được .deb: %@",
                         readError.localizedDescription ?: @"lỗi không rõ"];
    } else if (integrityOK) {
        integrityNote = [NSString stringWithFormat:@"Đủ %lu/%lu file · thiếu 0 · thừa 0 · %@%@",
                         (unsigned long)foundPaths.count, (unsigned long)expected.count,
                         prefsNote, candidatesNote];
    } else if (missingFiles.count == 0 && extraFiles.count > 0) {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (NSDictionary *e in extraFiles) {
            [lines addObject:[NSString stringWithFormat:@"%@ (%@) tại %@", e[@"name"], e[@"type"], e[@"path"]]];
        }
        integrityNote = [NSString stringWithFormat:@"Thừa %lu file không thuộc danh sách gốc: %@ (danh sách gốc %lu file) · %@%@",
                         (unsigned long)extraFiles.count,
                         [lines componentsJoinedByString:@"; "],
                         (unsigned long)expected.count, prefsNote, candidatesNote];
    } else {
        integrityNote = [NSString stringWithFormat:@"%@ (danh sách gốc %lu file) · %@%@",
                         missingDetail, (unsigned long)expected.count, prefsNote, candidatesNote];
    }
    if (badEmbedPaths.count > 0) {
        integrityNote = [NSString stringWithFormat:
            @"⚠ CẢNH BÁO: %lu file trong .deb còn đường dẫn canonical của máy nguồn (sẽ cài sai chỗ): %@ · %@",
            (unsigned long)badEmbedPaths.count,
            [badEmbedPaths componentsJoinedByString:@", "], integrityNote];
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
    item.prefsCandidates = prefsCandidates ?: @[];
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
        @"prefsCandidates": prefsCandidates ?: @[],
        @"data": [dataBackups copy],
        @"files": [fileList copy],
        @"missingFiles": [missingFiles copy],
        @"extraFiles": [extraFiles copy],
        @"expectedFileCount": @(expected.count),
        @"foundFileCount": @(foundPaths.count),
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
        @"checkDeductions": check.deductions ?: @[],
        @"appVersion": @"1.2.17",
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

+ (NSArray<NSString *> *)backupStoreEntries {
    NSString *root = [self backupRoot];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    for (NSString *child in [fm contentsOfDirectoryAtPath:root error:nil] ?: @[]) {
        NSString *full = [root stringByAppendingPathComponent:child];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
        NSString *lower = child.lowercaseString;
        if (isDir) {
            // Thu muc dot backup: co manifest.json ben trong hoac ten Backup-*
            BOOL hasManifest = NO;
            for (NSString *inner in [fm contentsOfDirectoryAtPath:full error:nil] ?: @[]) {
                if ([inner hasSuffix:@".manifest.json"]) { hasManifest = YES; break; }
            }
            if (hasManifest || [child hasPrefix:@"Backup-"]) [entries addObject:full];
        } else if ([lower hasSuffix:@".zip"] || [lower hasSuffix:@".tar.gz"] ||
                   [lower hasSuffix:@".tgz"] || [lower hasSuffix:@".tar"] ||
                   [lower hasSuffix:@".deb"]) {
            [entries addObject:full];
        }
    }
    return [entries copy];
}

+ (unsigned long long)sizeOfPath:(NSString *)path {
    return TPFastDirectorySize(path.UTF8String);
}
+ (unsigned long long)legacySizeOfPath:(NSString *)path {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) return 0;
    if (!isDir) return [fm attributesOfItemAtPath:path error:nil][NSFileSize] ?
        [[fm attributesOfItemAtPath:path error:nil][NSFileSize] unsignedLongLongValue] : 0;
    unsigned long long total = 0;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:path];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject]) != nil) {
        NSString *full = [path stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular])
            total += [attrs[NSFileSize] unsignedLongLongValue];
    }
    return total;
}

+ (NSDictionary *)backupStoreStats {
    NSArray<NSString *> *entries = [self backupStoreEntries];
    NSUInteger sessions = 0;
    unsigned long long bytes = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in entries) {
        BOOL isDir = NO;
        [fm fileExistsAtPath:path isDirectory:&isDir];
        if (isDir) sessions++;
        bytes += [self sizeOfPath:path];
    }
    return @{ @"sessions": @(sessions), @"files": @(entries.count - sessions),
              @"entries": @(entries.count), @"bytes": @(bytes) };
}

+ (NSInteger)deleteBackupPaths:(NSArray<NSString *> *)paths error:(NSString **)errorMessage {
    NSMutableArray<NSString *> *roots = [NSMutableArray arrayWithObject:[[self backupRoot] stringByStandardizingPath]];
    for (NSString *extra in [[NSUserDefaults standardUserDefaults] arrayForKey:@"TPVaultExtraDirs"] ?: @[]) {
        if ([extra isKindOfClass:[NSString class]] && extra.length > 0) [roots addObject:[extra stringByStandardizingPath]];
    }
    NSString *saveRoot = [[NSUserDefaults standardUserDefaults] stringForKey:@"TPBackupSaveRoot"];
    if (saveRoot.length > 0) [roots addObject:[saveRoot stringByStandardizingPath]];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSInteger deleted = 0;
    for (NSString *path in paths) {
        NSString *standard = [path stringByStandardizingPath];
        // Chi xoa trong thu muc kho, khong bao gio ra ngoai.
        BOOL inVault = NO;
        for (NSString *root in roots) if ([standard hasPrefix:[root stringByAppendingString:@"/"]]) inVault = YES;
        if (!inVault) {
            TPLog(@"Bo qua xoa ngoai kho: %@", standard);
            continue;
        }
        NSError *error = nil;
        if ([fm fileExistsAtPath:standard] &&
            ![fm removeItemAtPath:standard error:&error]) {
            if (errorMessage) *errorMessage = error.localizedDescription;
            return -1;
        }
        deleted++;
        TPLog(@"Da xoa backup: %@", standard.lastPathComponent);
    }
    [self recordHistoryAction:@"Xoá backup hàng loạt" packageID:@"" ok:YES
                       detail:[NSString stringWithFormat:@"%ld mục", (long)deleted]];
    return deleted;
}

+ (NSInteger)deleteAllBackups:(NSString **)errorMessage {
    return [self deleteBackupPaths:[self backupStoreEntries] error:errorMessage];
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
