#import "TPRestoreManager.h"
#import "TPBackupManager.h"
#import "TPDpkg.h"
#import "TPDebReader.h"
#import "TPLog.h"
#import "TPHelperClient.h"
#import "TPConvert.h"
#import <UIKit/UIKit.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

extern char **environ;

#pragma mark - So sánh phiên bản (đủ dùng cho cảnh báo hạ cấp)

static NSArray<NSString *> *TPVersionRuns(NSString *version) {
    NSMutableArray<NSString *> *runs = [NSMutableArray array];
    NSUInteger i = 0;
    while (i < version.length) {
        unichar c = [version characterAtIndex:i];
        BOOL digit = (c >= '0' && c <= '9');
        NSUInteger j = i;
        while (j < version.length) {
            unichar d = [version characterAtIndex:j];
            if (((d >= '0' && d <= '9')) != digit) break;
            j++;
        }
        [runs addObject:[version substringWithRange:NSMakeRange(i, j - i)]];
        i = j;
    }
    return [runs copy];
}

static BOOL TPIsDigitRun(NSString *run) {
    if (run.length == 0) return NO;
    unichar c = [run characterAtIndex:0];
    return c >= '0' && c <= '9';
}

// <0 nếu a<b, 0 nếu bằng, >0 nếu a>b.
static int TPCompareVersions(NSString *a, NSString *b) {
    NSArray<NSString *> *ra = TPVersionRuns(a ?: @"");
    NSArray<NSString *> *rb = TPVersionRuns(b ?: @"");
    NSUInteger n = MAX(ra.count, rb.count);
    for (NSUInteger i = 0; i < n; i++) {
        NSString *x = i < ra.count ? ra[i] : @"";
        NSString *y = i < rb.count ? rb[i] : @"";
        if ([x isEqualToString:y]) continue;
        if (TPIsDigitRun(x) && TPIsDigitRun(y)) {
            NSString *xs = [x stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0"]];
            NSString *ys = [y stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0"]];
            if (xs.length != ys.length) return xs.length > ys.length ? 1 : -1;
            int cmp = [xs compare:ys];
            if (cmp != 0) return cmp > 0 ? 1 : -1;
            continue;
        }
        if ([x isEqualToString:@"~"]) return -1;
        if ([y isEqualToString:@"~"]) return 1;
        int cmp = [x compare:y];
        if (cmp != 0) return cmp > 0 ? 1 : -1;
    }
    return 0;
}

#pragma mark - Đường dẫn đích khi restore

static NSString *TPDestinationForDebPath(NSString *debPath) {
    NSString *neutral = [TPConvert neutralPathForDebPath:debPath];
    if ([neutral isEqualToString:@"var/mobile"] || [neutral hasPrefix:@"var/mobile/"]) {
        return [@"/" stringByAppendingString:neutral];
    }
    return [[TPDpkg jbPrefix] stringByAppendingFormat:@"/%@", neutral];
}

// Ghi dữ liệu ra đích: thử trực tiếp, không được thì qua helper root.
static BOOL TPWriteDataToDestination(NSData *data, NSString *dest, unsigned int mode) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
  withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:dest error:nil];
    if ([data writeToFile:dest atomically:NO]) {
        [fm setAttributes:@{ NSFilePosixPermissions: @(mode > 0 ? mode : 0644) }
             ofItemAtPath:dest error:nil];
        return YES;
    }
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tp-restore-%@", [[NSUUID UUID] UUIDString]]];
    if (![data writeToFile:tmp atomically:YES]) return NO;
    BOOL ok = [TPHelperClient copyFileAtPath:tmp toPath:dest
                                        mode:(mode > 0 ? mode : 0644) uid:0 gid:0 error:nil];
    [fm removeItemAtPath:tmp error:nil];
    return ok;
}

@interface TPRestoreManager ()
+ (NSSet<NSString *> *)installedAndProvidedIDs;
+ (NSString *)installedVersionForPackageID:(NSString *)packageID;
+ (NSString *)dpkgStatusPath;
+ (BOOL)updateDpkgForItem:(TPBackupItem *)item reader:(TPDebReader *)reader error:(NSString **)errorMessage;
@end

@implementation TPRestoreManager

+ (NSString *)dpkgStatusPath {
    return [[TPDpkg jbPrefix] stringByAppendingString:@"/Library/dpkg/status"];
}

+ (NSSet<NSString *> *)installedAndProvidedIDs {
    NSString *raw = [NSString stringWithContentsOfFile:[self dpkgStatusPath] encoding:NSUTF8StringEncoding error:nil];
    NSMutableSet<NSString *> *ids = [NSMutableSet set];
    for (NSString *stanza in [raw componentsSeparatedByString:@"\n\n"]) {
        if (![stanza containsString:@"install ok installed"]) continue;
        for (NSString *line in [stanza componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"Package: "]) {
                [ids addObject:[line substringFromIndex:9]];
            } else if ([line hasPrefix:@"Provides: "]) {
                NSString *provides = [line substringFromIndex:10];
                for (NSString *part in [provides componentsSeparatedByString:@","]) {
                    NSString *p = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    NSRange paren = [p rangeOfString:@"("];
                    if (paren.location != NSNotFound) p = [[p substringToIndex:paren.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    if (p.length > 0) [ids addObject:p];
                }
            }
        }
    }
    return [ids copy];
}

+ (NSString *)installedVersionForPackageID:(NSString *)packageID {
    for (TPPackage *pkg in [TPDpkg installedPackages]) {
        if ([pkg.packageID isEqualToString:packageID]) return pkg.version;
    }
    return nil;
}

+ (NSArray<NSString *> *)missingDependenciesForItem:(TPBackupItem *)item {
    static NSSet<NSString *> *virtualIDs = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        virtualIDs = [NSSet setWithObjects:@"firmware", @"base", @"apt", @"apt7", @"dpkg", @"tar",
                        @"coreutils", @"coreutils-bin", @"bash", @"sh", nil];
    });
    if (item.dependsRaw.length == 0) return @[];
    NSSet<NSString *> *installed = [self installedAndProvidedIDs];
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSString *part in [item.dependsRaw componentsSeparatedByString:@","]) {
        NSString *dep = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRange alt = [dep rangeOfString:@"|"];
        if (alt.location != NSNotFound) dep = [[dep substringToIndex:alt.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRange paren = [dep rangeOfString:@"("];
        if (paren.location != NSNotFound) dep = [[dep substringToIndex:paren.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (dep.length == 0) continue;
        if ([virtualIDs containsObject:dep]) continue;
        if ([dep hasPrefix:@"gsc."] || [dep hasPrefix:@"cy+"]) continue;
        if ([dep isEqualToString:item.packageID]) continue;
        if (![installed containsObject:dep] && ![missing containsObject:dep]) {
            [missing addObject:dep];
        }
    }
    return [missing copy];
}


+ (NSArray<NSDictionary<NSString *, NSString *> *> *)missingDependencyDetailsForItem:(TPBackupItem *)item {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *details = [NSMutableArray array];
    for (NSString *depID in [self missingDependenciesForItem:item]) {
        NSDictionary<NSString *, NSString *> *info = [TPDpkg sourceInfoForPackageID:depID];
        [details addObject:@{
            @"packageID": depID,
            @"name": info[@"name"] ?: depID,
            @"sourceName": info[@"sourceName"] ?: @"",
            @"sourceURL": info[@"sourceURL"] ?: @"",
        }];
    }
    return [details copy];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)conflictingInstalledForItem:(TPBackupItem *)item {
    if (item.conflictsRaw.length == 0) return @[];
    NSMutableDictionary<NSString *, NSString *> *installedNames = [NSMutableDictionary dictionary];
    for (TPPackage *pkg in [TPDpkg installedPackages]) {
        installedNames[pkg.packageID] = pkg.displayName ?: pkg.packageID;
    }
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *conflicts = [NSMutableArray array];
    for (NSString *part in [item.conflictsRaw componentsSeparatedByString:@","]) {
        NSString *dep = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRange paren = [dep rangeOfString:@"("];
        if (paren.location != NSNotFound) {
            dep = [[dep substringToIndex:paren.location]
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        }
        if (dep.length == 0 || [dep isEqualToString:item.packageID]) continue;
        NSString *name = installedNames[dep];
        if (name) [conflicts addObject:@{ @"packageID": dep, @"name": name }];
    }
    return [conflicts copy];
}


+ (BOOL)isDangerousSystemPackageID:(NSString *)packageID {
    static NSSet<NSString *> *dangerous = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dangerous = [NSSet setWithObjects:
            @"dpkg", @"apt", @"apt7", @"ellekit", @"mobilesubstrate",
            @"com.saurik.substrate.safemode", @"preferenceloader",
            @"org.coolstar.libhooker", @"libhooker", @"substrate",
            @"cydia", @"sileo", @"org.coolstar.sileo", @"zebra",
            @"firmware", @"base", @"uikittools", @"coreutils", @"bash",
            @"com.ex.substitute", @"substitute", @"tweakinject",
            @"ws.hbang.common", @"libpackageinfo", @"applist", nil];
    });
    NSString *lower = packageID.lowercaseString ?: @"";
    if ([dangerous containsObject:lower]) return YES;
    for (NSString *prefix in @[@"com.saurik.", @"org.coolstar.", @"ellekit",
                               @"mobilesubstrate", @"preferenceloader"]) {
        if ([lower hasPrefix:prefix]) return YES;
    }
    return NO;
}

+ (NSString *)firmwareWarningForItem:(TPBackupItem *)item {
    if (item.dependsRaw.length == 0) return nil;
    NSString *device = [UIDevice currentDevice].systemVersion ?: @"";
    for (NSString *part in [item.dependsRaw componentsSeparatedByString:@","]) {
        NSString *dep = [part stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceCharacterSet]];
        if (![dep hasPrefix:@"firmware"]) continue;
        NSRange open = [dep rangeOfString:@"("];
        NSRange close = [dep rangeOfString:@")"];
        if (open.location == NSNotFound || close.location == NSNotFound) continue;
        NSString *inside = [[dep substringWithRange:
            NSMakeRange(open.location + 1, close.location - open.location - 1)]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSArray<NSString *> *bits = [inside componentsSeparatedByString:@" "];
        if (bits.count < 2) continue;
        NSString *op = bits[0];
        NSString *bound = bits[bits.count - 1];
        int cmp = TPCompareVersions(device, bound);
        BOOL bad = NO;
        if ([op isEqualToString:@">="] && cmp < 0) bad = YES;
        if ([op isEqualToString:@">>"] && cmp <= 0) bad = YES;
        if ([op isEqualToString:@"<<"] && cmp >= 0) bad = YES;
        if ([op isEqualToString:@"<="] && cmp > 0) bad = YES;
        if ([op isEqualToString:@"="] && cmp != 0) bad = YES;
        if (bad) {
            return [NSString stringWithFormat:
                @"Gói yêu cầu firmware %@ %@, máy đang iOS %@ — có thể không tương thích.",
                op, bound, device];
        }
    }
    return nil;
}

+ (NSArray<NSString *> *)blockingProblemsForItem:(TPBackupItem *)item {
    NSMutableArray<NSString *> *problems = [NSMutableArray array];
    if (![TPDpkg pathExistsAt:item.debPath]) {
        [problems addObject:@"Không thấy file .deb của bản backup này nữa."];
    }
    NSArray<NSString *> *missing = [self missingDependenciesForItem:item];
    if (missing.count > 0) {
        [problems addObject:[NSString stringWithFormat:@"Thiếu gói phụ thuộc: %@ — restore tại máy sẽ làm dpkg báo trạng thái lỗi, hãy dùng đường Sileo để nó tự kéo đủ.", [missing componentsJoinedByString:@", "]]];
    }
    return [problems copy];
}

+ (NSArray<NSString *> *)warningsForItem:(TPBackupItem *)item {
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    if (item.scriptNames.count > 0) {
        if ([TPHelperClient helperReady]) {
            [warnings addObject:[NSString stringWithFormat:@"Gói có script cài đặt (%@) — app sẽ chạy các script này bằng helper root như Sileo.", [item.scriptNames componentsJoinedByString:@", "]]];
        } else {
            [warnings addObject:[NSString stringWithFormat:@"Gói có script cài đặt (%@) nhưng helper root chưa sẵn sàng (%@) — script sẽ KHÔNG chạy. Cài lại TweakPacker qua Sileo hoặc restore qua Sileo.", [item.scriptNames componentsJoinedByString:@", "], [TPHelperClient helperStatusText]]];
        }
    }
    NSString *installedVersion = [self installedVersionForPackageID:item.packageID];
    if (installedVersion == nil) {
        [warnings addObject:@"Tweak này hiện chưa được cài trên máy — restore sẽ cài mới hoàn toàn."];
    } else if (TPCompareVersions(item.version, installedVersion) < 0) {
        [warnings addObject:[NSString stringWithFormat:@"Bản backup là %@, cũ hơn bản đang cài (%@) — đây là HẠ CẤP.", item.version, installedVersion]];
    }
    if (item.hasPrefs) {
        for (NSDictionary<NSString *, NSString *> *prefs in item.prefsBackups) {
            NSString *dest = prefs[@"source"];
            if (dest.length == 0 && prefs[@"domain"].length > 0) {
                dest = [TPDpkg prefsFilePathForDomain:prefs[@"domain"]];
            }
            if (dest.length > 0 && [TPDpkg pathExistsAt:dest]) {
                [warnings addObject:@"Thông số hiện tại của tweak sẽ bị ghi đè bằng thông số trong bản backup."];
                break;
            }
        }
    }
    return [warnings copy];
}

#pragma mark - Restore tại máy

+ (NSString *)snapshotCurrentPrefsForItem:(TPBackupItem *)item {
    if (!item.hasPrefs) return nil;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *dir = [[[TPBackupManager backupRoot] stringByAppendingPathComponent:@"prefs-snapshots"]
                     stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@",
                                                     item.packageID, [formatter stringFromDate:[NSDate date]]]];
    NSUInteger saved = 0;
    for (NSDictionary<NSString *, NSString *> *prefs in item.prefsBackups) {
        NSString *src = prefs[@"source"];
        if (src.length == 0 && prefs[@"domain"].length > 0) {
            src = [TPDpkg prefsFilePathForDomain:prefs[@"domain"]];
        }
        if (src.length == 0 || ![TPDpkg pathExistsAt:src]) continue;
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *dest = [dir stringByAppendingPathComponent:src.lastPathComponent];
        NSError *copyError = nil;
        if ([[NSFileManager defaultManager] copyItemAtPath:src toPath:dest error:&copyError] ||
            [TPHelperClient copyFileAtPath:src toPath:dest mode:0644 uid:501 gid:501 error:nil]) {
            saved++;
        }
    }
    if (saved == 0) return nil;
    TPLog(@"Da chup snapshot prefs hien tai cua %@ -> %@ (%lu file)",
          item.packageID, dir, (unsigned long)saved);
    [TPBackupManager recordHistoryAction:@"Snapshot prefs trước restore" packageID:item.packageID
                                      ok:YES detail:dir.lastPathComponent];
    return dir;
}

+ (BOOL)restoreInApp:(TPBackupItem *)item progress:(void (^)(NSString *))progress error:(NSString **)errorMessage {
    return [self restoreItem:item includePrefs:YES progress:progress error:errorMessage];
}

+ (BOOL)restoreTweakOnly:(TPBackupItem *)item progress:(void (^)(NSString *))progress error:(NSString **)errorMessage {
    return [self restoreItem:item includePrefs:NO progress:progress error:errorMessage];
}

+ (BOOL)restoreItem:(TPBackupItem *)item includePrefs:(BOOL)includePrefs progress:(void (^)(NSString *))progress error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *blocking = [self blockingProblemsForItem:item];
    if (blocking.count > 0) {
        if (errorMessage) *errorMessage = [blocking componentsJoinedByString:@"\n"];
        [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:NO detail:[blocking firstObject] ?: @""];
        return NO;
    }

    if (progress) progress(@"Đang đọc file .deb…");
    NSError *readError = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:item.debPath error:&readError];
    if (!reader) {
        NSString *message = [NSString stringWithFormat:@"Không đọc được file .deb: %@", readError.localizedDescription ?: @"lỗi không rõ"];
        if (errorMessage) *errorMessage = message;
        [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:NO detail:message];
        return NO;
    }
    // Kiểm tra trước: mọi file trong .deb phải có dữ liệu đọc được, tránh chép nửa vời.
    for (TPDebEntry *entry in reader.dataEntries) {
        if (entry.isFile && [reader dataForEntry:entry] == nil) {
            NSString *message = [NSString stringWithFormat:@"File trong .deb đọc không được: %@", entry.path];
            if (errorMessage) *errorMessage = message;
            [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:NO detail:message];
            return NO;
        }
    }

    // Sao lưu dpkg status trước khi đụng vào bất cứ thứ gì.
    NSString *snapshotDir = [[TPBackupManager backupRoot] stringByAppendingPathComponent:@"dpkg-snapshots"];
    [fm createDirectoryAtPath:snapshotDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *snapshotPath = [snapshotDir stringByAppendingPathComponent:[NSString stringWithFormat:@"status-%@", [formatter stringFromDate:[NSDate date]]]];
    [fm copyItemAtPath:[self dpkgStatusPath] toPath:snapshotPath error:nil];
    TPLog(@"Da sao luu dpkg status -> %@", snapshotPath);
    // Snapshot prefs hiện tại trước khi cài (kể cả khi bản backup không có prefs).
    if (includePrefs) {
        [self snapshotCurrentPrefsForItem:item];
    }
    // Chụp bản ĐANG CÀI trước khi ghi đè/hạ cấp để có đường quay lui trọn gói.
    {
        TPPackage *installedPkg = nil;
        for (TPPackage *pkg in [TPDpkg installedPackages]) {
            if ([pkg.packageID isEqualToString:item.packageID]) { installedPkg = pkg; break; }
        }
        if (installedPkg) {
            NSDateFormatter *rollbackFmt = [[NSDateFormatter alloc] init];
            rollbackFmt.dateFormat = @"yyyyMMdd-HHmmss";
            rollbackFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            NSString *rollbackDir = [[[TPBackupManager backupRoot]
                stringByAppendingPathComponent:@"rollback"]
                stringByAppendingPathComponent:[NSString stringWithFormat:@"Truoc-restore-%@-%@",
                    item.packageID, [rollbackFmt stringFromDate:[NSDate date]]]];
            [fm createDirectoryAtPath:rollbackDir withIntermediateDirectories:YES
                           attributes:nil error:nil];
            NSString *rollbackError = nil;
            TPBackupItem *snapshot = [TPBackupManager backupPackage:installedPkg
                                                        intoSession:rollbackDir
                                                           progress:nil
                                                              error:&rollbackError];
            TPLog(@"Snapshot ban dang cai %@ %@ truoc restore: %@",
                  item.packageID, installedPkg.version,
                  snapshot ? rollbackDir : (rollbackError ?: @"loi"));
            [TPBackupManager recordHistoryAction:@"Snapshot trước restore"
                                       packageID:item.packageID
                                              ok:snapshot != nil
                                          detail:snapshot
                                              ? [NSString stringWithFormat:@"Bản đang cài %@ đã chụp vào %@",
                                                 installedPkg.version, rollbackDir]
                                              : (rollbackError ?: @"Không chụp được bản đang cài")];
        }
    }
    // Chạy preinst bằng helper root trước khi chép file (như dpkg/Sileo).
    NSMutableDictionary<NSString *, NSString *> *stagedScripts = [NSMutableDictionary dictionary];
    for (NSString *script in @[@"preinst", @"postinst", @"prerm", @"postrm"]) {
        NSData *scriptData = [reader controlDataForEntryName:script];
        if (!scriptData) continue;
        NSString *staged = [NSTemporaryDirectory() stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"tp-%@-%@", item.packageID, script]];
        [scriptData writeToFile:staged atomically:YES];
        [fm setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:staged error:nil];
        stagedScripts[script] = staged;
    }
    if (stagedScripts[@"preinst"] && [TPHelperClient helperReady]) {
        if (progress) progress(@"Đang chạy script preinst…");
        NSString *scriptOutput = nil;
        BOOL scriptOK = [TPHelperClient runMaintainerScriptAtPath:stagedScripts[@"preinst"]
                                                         argument:@"install" output:&scriptOutput];
        if (!scriptOK) {
            TPLog(@"preinst cua %@ loi: %@", item.packageID, scriptOutput ?: @"");
        }
    }

    if (progress) progress(@"Đang chép file của tweak…");
    NSUInteger written = 0;
    NSUInteger skipped = 0;
    NSMutableArray<TPDebEntry *> *sorted = [reader.dataEntries mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(TPDebEntry *a, TPDebEntry *b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? NSOrderedAscending : NSOrderedDescending;
        return [a.path compare:b.path];
    }];
    for (TPDebEntry *entry in sorted) {
        NSString *dest = TPDestinationForDebPath(entry.path);
        if (entry.isDirectory) {
            if (![fm createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil]) {
                [TPHelperClient makeDirectoryAtPath:dest
                                               mode:(entry.mode > 0 ? entry.mode : 0755) uid:0 gid:0];
            } else if (entry.mode > 0) {
                [fm setAttributes:@{ NSFilePosixPermissions: @(entry.mode) } ofItemAtPath:dest error:nil];
            }
            written++;
        } else if (entry.isLink) {
            [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            [fm removeItemAtPath:dest error:nil];
            NSError *linkError = nil;
            if ([fm createSymbolicLinkAtPath:dest withDestinationPath:entry.linkTarget ?: @"" error:&linkError] ||
                [TPHelperClient createSymlinkAtPath:dest target:entry.linkTarget ?: @""]) {
                written++;
            } else {
                skipped++;
                TPLog(@"Khong tao duoc symlink %@ -> %@: %@", dest, entry.linkTarget, linkError.localizedDescription);
            }
        } else if (entry.isFile) {
            NSData *data = [reader dataForEntry:entry];
            // Prefs nhúng trong .deb: chỉ ghi khi restore kèm prefs.
            NSString *neutral = [TPConvert neutralPathForDebPath:entry.path];
            BOOL isEmbeddedPrefs = [neutral hasPrefix:@"var/mobile/Library/Preferences/"];
            if (isEmbeddedPrefs && !includePrefs) {
                continue;
            }
            if (TPWriteDataToDestination(data, dest, entry.mode)) {
                written++;
            } else {
                skipped++;
                TPLog(@"Khong ghi duoc file: %@", dest);
            }
        } else {
            skipped++;
        }
    }
    if (written == 0) {
        NSString *message = @"Không chép được file nào — có thể app không có quyền ghi vào thư mục hệ thống của máy.";
        if (errorMessage) *errorMessage = message;
        [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:NO detail:message];
        return NO;
    }

    if (progress) progress(@"Đang khôi phục thông số (prefs)…");
    NSString *prefsError = nil;
    // Snapshot prefs hiện tại trước khi cài (kể cả khi bản backup không có prefs).
    if (includePrefs) {
        [self restorePrefsOnly:item error:&prefsError];
        if (prefsError) TPLog(@"Restore prefs kem theo co loi: %@", prefsError);
    }

    if (progress) progress(@"Đang cập nhật cơ sở dữ liệu gói (dpkg)…");
    NSString *dpkgError = nil;
    if (![self updateDpkgForItem:item reader:reader error:&dpkgError]) {
        if (errorMessage) {
            *errorMessage = [NSString stringWithFormat:@"Đã chép %lu file vào máy nhưng CHƯA ghi được dpkg (%@). Hãy cài chính file .deb này qua Sileo để hoàn tất — file đã nằm sẵn trong máy nên Sileo sẽ nhận ngay.", (unsigned long)written, dpkgError ?: @"lỗi không rõ"];
        }
        [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:NO detail:@"Chép file xong, ghi dpkg thất bại"];
        return NO;
    }

    // Chạy postinst + uicache bằng helper root để hoàn tất như cài qua Sileo.
    if (stagedScripts[@"postinst"] && [TPHelperClient helperReady]) {
        if (progress) progress(@"Đang chạy script postinst…");
        NSString *scriptOutput = nil;
        BOOL scriptOK = [TPHelperClient runMaintainerScriptAtPath:stagedScripts[@"postinst"]
                                                         argument:@"configure" output:&scriptOutput];
        if (!scriptOK) {
            TPLog(@"postinst cua %@ loi: %@", item.packageID, scriptOutput ?: @"");
        }
    }
    for (TPDebEntry *entry in reader.dataEntries) {
        NSString *neutral = [TPConvert neutralPathForDebPath:entry.path];
        if ([neutral hasPrefix:@"Applications/"] && [neutral containsString:@".app/"]) {
            NSString *appName = [[neutral componentsSeparatedByString:@"/"] objectAtIndex:1];
            NSString *appPath = [[TPDpkg jbPrefix] stringByAppendingFormat:@"/Applications/%@", appName];
            [TPHelperClient runUICacheForAppAtPath:appPath];
            break;
        }
    }
    NSString *detail = [NSString stringWithFormat:@"%@ — chép %lu mục, bỏ qua %lu", item.version, (unsigned long)written, (unsigned long)skipped];
    [TPBackupManager recordHistoryAction:@"Restore tại máy" packageID:item.packageID ok:YES detail:detail];
    TPLog(@"Restore tai may xong %@: %@", item.packageID, detail);
    return YES;
}

+ (BOOL)updateDpkgForItem:(TPBackupItem *)item reader:(TPDebReader *)reader error:(NSString **)errorMessage {
    NSString *infoDir = [TPDpkg dpkgInfoDirectory];

    // info/<id>.list
    NSMutableArray<NSString *> *listLines = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) {
        [listLines addObject:[@"/" stringByAppendingString:entry.path]];
    }
    NSString *listPath = [infoDir stringByAppendingPathComponent:[item.packageID stringByAppendingString:@".list"]];
    NSString *listText = [[listLines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    if (!TPWriteDataToDestination([listText dataUsingEncoding:NSUTF8StringEncoding], listPath, 0644)) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"không ghi được %@", listPath];
        return NO;
    }
    // info/<id>.<script> để Sileo gỡ/cập nhật sau này vẫn chạy đúng script.
    for (NSString *script in @[@"preinst", @"postinst", @"prerm", @"postrm"]) {
        NSData *data = [reader controlDataForEntryName:script];
        if (!data) continue;
        NSString *path = [infoDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", item.packageID, script]];
        TPWriteDataToDestination(data, path, 0755);
    }

    // status: thay stanza của gói này bằng stanza trong .deb + dòng Status.
    NSString *controlText = [reader.controlText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (controlText.length == 0) {
        if (errorMessage) *errorMessage = @"file control trong .deb trống";
        return NO;
    }
    NSMutableArray<NSString *> *lines = [[controlText componentsSeparatedByString:@"\n"] mutableCopy];
    [lines insertObject:@"Status: install ok installed" atIndex:MIN((NSUInteger)1, lines.count)];
    NSString *newStanza = [lines componentsJoinedByString:@"\n"];

    NSString *statusPath = [self dpkgStatusPath];
    NSString *raw = [NSString stringWithContentsOfFile:statusPath encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) {
        if (errorMessage) *errorMessage = @"không đọc được dpkg status";
        return NO;
    }
    NSMutableArray<NSString *> *stanzas = [NSMutableArray array];
    BOOL replaced = NO;
    for (NSString *stanza in [raw componentsSeparatedByString:@"\n\n"]) {
        NSString *trimmed = [stanza stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) continue;
        NSString *firstLine = [[trimmed componentsSeparatedByString:@"\n"] firstObject] ?: @"";
        if ([firstLine isEqualToString:[@"Package: " stringByAppendingString:item.packageID]]) {
            [stanzas addObject:newStanza];
            replaced = YES;
        } else {
            [stanzas addObject:trimmed];
        }
    }
    if (!replaced) [stanzas addObject:newStanza];
    NSString *newRaw = [[stanzas componentsJoinedByString:@"\n\n"] stringByAppendingString:@"\n"];
    if (!TPWriteDataToDestination([newRaw dataUsingEncoding:NSUTF8StringEncoding], statusPath, 0644)) {
        if (errorMessage) *errorMessage = @"không ghi được dpkg status (cả qua helper root)";
        return NO;
    }
    return YES;
}

#pragma mark - Chỉ restore prefs

+ (BOOL)restorePrefsOnly:(TPBackupItem *)item error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!item.hasPrefs) {
        if (errorMessage) *errorMessage = @"Bản backup này không có file prefs.";
        return NO;
    }
    [self snapshotCurrentPrefsForItem:item];
    NSString *sessionDir = [item sessionDirectory];
    NSUInteger done = 0;
    for (NSDictionary<NSString *, NSString *> *prefs in item.prefsBackups) {
        NSString *file = prefs[@"file"];
        // Bản 1.1.1 trở đi ghi sẵn đường dẫn gốc (source); manifest 1.1.0 chỉ có domain thì suy ra đường mặc định.
        NSString *dest = prefs[@"source"];
        if (dest.length == 0 && prefs[@"domain"].length > 0) {
            dest = [TPDpkg prefsFilePathForDomain:prefs[@"domain"]];
        }
        if (file.length == 0 || dest.length == 0) continue;
        NSString *src = [sessionDir stringByAppendingPathComponent:file];
        [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:dest error:nil];
        NSError *copyError = nil;
        BOOL copied = [fm copyItemAtPath:src toPath:dest error:&copyError];
        if (!copied) {
            // Prefs thuộc mobile (501); helper root chép + đặt đúng chủ/quyền.
            copied = [TPHelperClient copyFileAtPath:src toPath:dest mode:0600 uid:501 gid:501 error:nil];
        } else {
            [fm setAttributes:@{ NSFilePosixPermissions: @0600 } ofItemAtPath:dest error:nil];
        }
        if (copied) {
            done++;
            TPLog(@"Da khoi phuc prefs -> %@", dest);
        } else {
            TPLog(@"Khong khoi phuc duoc prefs -> %@: %@ (helper: %@)", dest,
                  copyError.localizedDescription ?: @"", [TPHelperClient helperStatusText]);
        }
    }
    if (done == 0) {
        NSString *message = @"Không chép lại được file prefs nào.";
        if (errorMessage) *errorMessage = message;
        [TPBackupManager recordHistoryAction:@"Restore prefs" packageID:item.packageID ok:NO detail:message];
        return NO;
    }
    // Làm mới cache cfprefsd để Cài đặt đọc setting mới ngay.
    [TPHelperClient flushPrefsCache];
    [TPBackupManager recordHistoryAction:@"Restore prefs" packageID:item.packageID ok:YES detail:[NSString stringWithFormat:@"%lu file prefs", (unsigned long)done]];
    return YES;
}

#pragma mark - Respring

+ (BOOL)attemptRespring {
    // SpringBoard chạy cùng user mobile với app — tìm PID rồi gửi SIGTERM.
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t length = 0;
    if (sysctl(mib, 4, NULL, &length, NULL, 0) == 0 && length > 0) {
        struct kinfo_proc *procs = malloc(length);
        if (procs != NULL) {
            if (sysctl(mib, 4, procs, &length, NULL, 0) == 0) {
                size_t count = length / sizeof(struct kinfo_proc);
                pid_t sbPid = -1;
                for (size_t i = 0; i < count; i++) {
                    if (strcmp(procs[i].kp_proc.p_comm, "SpringBoard") == 0) {
                        sbPid = procs[i].kp_proc.p_pid;
                        break;
                    }
                }
                free(procs);
                if (sbPid > 0 && kill(sbPid, SIGTERM) == 0) {
                    TPLog(@"Da gui SIGTERM cho SpringBoard (pid %d) de respring", (int)sbPid);
                    return YES;
                }
            } else {
                free(procs);
            }
        }
    }
    // Dự phòng: sbreload nếu máy có.
    NSMutableArray<NSString *> *sbreloadCandidates = [NSMutableArray array];
    if ([TPDpkg jbPrefix].length > 0) {
        [sbreloadCandidates addObject:[[TPDpkg jbPrefix] stringByAppendingString:@"/usr/bin/sbreload"]];
    }
    [sbreloadCandidates addObjectsFromArray:@[@"/var/jb/usr/bin/sbreload", @"/usr/bin/sbreload"]];
    for (NSString *candidate in sbreloadCandidates) {
        if (![TPDpkg pathExistsAt:candidate]) continue;
        pid_t pid = 0;
        const char *path = [candidate fileSystemRepresentation];
        char *const argv[] = { (char *)path, NULL };
        if (posix_spawn(&pid, path, NULL, NULL, argv, environ) == 0) {
            TPLog(@"Da chay sbreload: %@", candidate);
            return YES;
        }
    }
    TPLog(@"Khong respring tu dong duoc");
    return NO;
}

@end
