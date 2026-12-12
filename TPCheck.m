#import "TPCheck.h"
#import "TPBackupManager.h"
#import "TPConvert.h"
#import "TPDebReader.h"
#import "TPDpkg.h"
#import "TPRestoreManager.h"
#import "TPArchive.h"
#import "TPLog.h"
#include <sys/stat.h>

@implementation TPCheckResult
- (NSString *)colorName {
    switch (self.color) {
        case TPCheckColorGreen: return @"Xanh — an toàn, đầy đủ";
        case TPCheckColorYellow: return @"Vàng — cài được, còn thiếu/cảnh báo nhẹ";
        default: return @"Đỏ — không nên cài";
    }
}
- (NSString *)reportText {
    NSMutableString *text = [NSMutableString string];
    [text appendFormat:@"TweakPacker — Báo cáo kiểm tra .deb\nFile: %@\nGói: %@ (%@) phiên bản %@\nDạng máy: %@ · Dạng đích chấm theo: %@\nKết quả: %ld%% — %@\n\nChecklist:\n",
     self.debPath.lastPathComponent, self.displayName, self.packageID, self.version,
     [TPSchemeUtil nameForScheme:self.scheme],
     [TPSchemeUtil nameForScheme:self.targetScheme], (long)self.percent, [self colorName]];
    for (NSDictionary *row in self.checklist) {
        [text appendFormat:@"%@ %@%@\n", [row[@"ok"] boolValue] ? @"[OK]" : @"[!!]",
         row[@"title"] ?: @"",
         [row[@"detail"] length] > 0 ? [NSString stringWithFormat:@" — %@", row[@"detail"]] : @""];
    }
    [text appendFormat:@"\nRà sâu từng file: thiếu %lu · thừa %lu · lệch dung lượng/SHA %lu\n",
     (unsigned long)self.missingFiles.count, (unsigned long)self.extraFiles.count,
     (unsigned long)self.mismatchedFiles.count];
    [text appendString:@"\nFile thiếu:\n"];
    if (self.missingFiles.count == 0) [text appendString:@"- Không thiếu file nào\n"];
    for (NSDictionary *missing in self.missingFiles) {
        [text appendFormat:@"- %@ — %@ (%@)\n", missing[@"name"] ?: @"?",
         missing[@"path"] ?: @"?", missing[@"type"] ?: @""];
    }
    [text appendString:@"\nFile thừa:\n"];
    if (self.extraFiles.count == 0) [text appendString:@"- Không thừa file nào\n"];
    for (NSDictionary *extra in self.extraFiles) {
        [text appendFormat:@"- %@ — %@ (%@)%@\n", extra[@"name"] ?: @"?",
         extra[@"path"] ?: @"?", extra[@"type"] ?: @"",
         [extra[@"detail"] length] > 0 ? [NSString stringWithFormat:@" — %@", extra[@"detail"]] : @""];
    }
    [text appendString:@"\nFile lệch dung lượng/SHA-256:\n"];
    if (self.mismatchedFiles.count == 0) [text appendString:@"- Không lệch file nào\n"];
    for (NSDictionary *m in self.mismatchedFiles) {
        [text appendFormat:@"- %@ — %@ (%@) — %@\n", m[@"name"] ?: @"?",
         m[@"path"] ?: @"?", m[@"type"] ?: @"", m[@"detail"] ?: @""];
    }
    if (self.deductions.count > 0) {
        [text appendString:@"\nTrừ điểm (từng khoản kèm lý do):\n"];
        for (NSDictionary *d in self.deductions) {
            [text appendFormat:@"- -%@ điểm: %@\n", d[@"points"], d[@"reason"]];
        }
    }
    if (self.warnings.count > 0) {
        [text appendString:@"\nCảnh báo:\n"];
        for (NSString *warning in self.warnings) {
            [text appendFormat:@"- %@\n", warning];
        }
    }
    return [text copy];
}
@end

@interface TPCheck ()
+ (NSString *)typeNameForPath:(NSString *)path;
+ (NSString *)missingDetailText:(NSArray<NSDictionary *> *)missing;
// Chuẩn hoá mọi đường dẫn đem so khớp bằng đúng bộ chuẩn hoá lúc nhúng
// prefs/dữ liệu (bóc preboot/procursus/.jbroot-XXXX//var/jb), để prefs
// nhúng được nhận diện thay vì bị tính file thừa.
+ (NSString *)normalizedPath:(NSString *)path;
+ (BOOL)isEmbeddedPrefsLikePath:(NSString *)neutralPath;
+ (NSArray<NSString *> *)dedupedStrings:(NSArray<NSString *> *)strings;
@end

@implementation TPCheck

+ (void)addCheck:(NSMutableArray<NSDictionary *> *)checklist
           title:(NSString *)title ok:(BOOL)ok detail:(NSString *)detail {
    [checklist addObject:@{ @"title": title, @"ok": @(ok), @"detail": detail ?: @"" }];
}

// Quét script cài đặt tìm mẫu nguy hiểm. Trả danh sách cảnh báo; critical nếu có mẫu nặng.
+ (NSArray<NSString *> *)scriptWarningsForReader:(TPDebReader *)reader critical:(BOOL *)outCritical {
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    BOOL critical = NO;
    NSArray<NSDictionary *> *patterns = @[
        @{ @"needle": @"rm -rf /", @"label": @"xoá đệ quy từ gốc hệ thống (rm -rf /)", @"critical": @YES },
        @{ @"needle": @"rm -rf /*", @"label": @"xoá toàn bộ hệ thống", @"critical": @YES },
        @{ @"needle": @"curl", @"label": @"tải dữ liệu từ mạng (curl)", @"critical": @NO },
        @{ @"needle": @"wget", @"label": @"tải dữ liệu từ mạng (wget)", @"critical": @NO },
        @{ @"needle": @"| sh", @"label": @"chạy script tải từ mạng (| sh)", @"critical": @YES },
        @{ @"needle": @"|sh", @"label": @"chạy script tải từ mạng (|sh)", @"critical": @YES },
        @{ @"needle": @"chmod 777", @"label": @"chmod 777 (mở quyền toàn bộ)", @"critical": @NO },
        @{ @"needle": @"chmod 4755", @"label": @"đặt setuid (chmod 4755)", @"critical": @NO },
        @{ @"needle": @"chown root", @"label": @"chuyển file cho root sở hữu", @"critical": @NO },
        @{ @"needle": @"nvram", @"label": @"ghi NVRAM", @"critical": @YES },
        @{ @"needle": @"dd if=", @"label": @"ghi đĩa trực tiếp (dd)", @"critical": @YES },
    ];
    for (NSString *script in reader.maintainerScriptNames) {
        NSData *data = [reader controlDataForEntryName:script];
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (!text) continue;
        NSString *lower = text.lowercaseString;
        for (NSDictionary *pattern in patterns) {
            if ([lower containsString:pattern[@"needle"]]) {
                [warnings addObject:[NSString stringWithFormat:@"Script %@ có dấu hiệu: %@.",
                                     script, pattern[@"label"]]];
                if ([pattern[@"critical"] boolValue]) critical = YES;
            }
        }
    }
    if (outCritical) *outCritical = critical;
    return [warnings copy];
}

+ (NSString *)normalizedPath:(NSString *)path {
    return [TPBackupManager normalizedNeutralPathForSourcePath:path ?: @""];
}

+ (BOOL)isEmbeddedPrefsLikePath:(NSString *)neutralPath {
    NSString *lower = neutralPath.lowercaseString;
    if ([lower hasSuffix:@".prefs.plist"]) return YES;
    if ([lower hasSuffix:@".plist"] &&
        ([lower containsString:@"/preferences/"] ||
         [lower hasPrefix:@"var/mobile/library/preferences/"] ||
         [lower containsString:@"/libsandy/"] ||
         [lower hasPrefix:@"library/libsandy/"])) return YES;
    if ([lower containsString:@"application support/"] &&
        ([lower hasSuffix:@".plist"] || [lower hasSuffix:@".json"])) return YES;
    return NO;
}

+ (NSArray<NSString *> *)dedupedStrings:(NSArray<NSString *> *)strings {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (NSString *string in strings) {
        if (string.length > 0 && ![result containsObject:string]) {
            [result addObject:string];
        }
    }
    return [result copy];
}

+ (NSString *)missingDetailText:(NSArray<NSDictionary *> *)missing {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *m in missing) {
        [lines addObject:[NSString stringWithFormat:@"%@ (%@) tại %@",
                          m[@"name"] ?: @"?", m[@"type"] ?: @"file", m[@"path"] ?: @"?"]];
    }
    return [NSString stringWithFormat:@"Thiếu %lu file: %@",
            (unsigned long)missing.count, [lines componentsJoinedByString:@"; "]];
}

+ (TPCheckResult *)checkDebAtPath:(NSString *)debPath item:(TPBackupItem *)item {
    return [self checkDebAtPath:debPath item:item targetScheme:TPSchemeUnknown];
}

+ (TPCheckResult *)checkDebAtPath:(NSString *)debPath
                             item:(TPBackupItem *)item
                     targetScheme:(TPScheme)requestedTargetScheme {
    TPCheckResult *result = [[TPCheckResult alloc] init];
    result.debPath = debPath;
    NSMutableArray<NSDictionary *> *checklist = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *missing = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *extraFiles = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *mismatched = [NSMutableArray array];
    NSMutableSet<NSString *> *expectedNeutral = [NSMutableSet set];
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    BOOL critical = NO;
    __block NSInteger score = 100;
    NSMutableArray<NSDictionary *> *deductions = [NSMutableArray array];
    void (^deduct)(NSInteger, NSString *) = ^(NSInteger points, NSString *reason) {
        // Cùng một lý do chỉ trừ một lần — tránh cảnh báo/trừ điểm trùng lặp.
        for (NSDictionary *existing in deductions) {
            if ([existing[@"reason"] isEqualToString:reason ?: @""]) {
                TPLog(@"Kiem tra %@: bo qua khoan tru trung lap — %@",
                      debPath.lastPathComponent, reason);
                return;
            }
        }
        score -= points;
        [deductions addObject:@{ @"points": @(points), @"reason": reason ?: @"" }];
        TPLog(@"Kiem tra %@: tru %ld diem — %@",
              debPath.lastPathComponent, (long)points, reason);
    };

    NSError *readError = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:&readError];
    if (!reader) {
        result.packageID = item.packageID ?: debPath.lastPathComponent;
        result.displayName = item.displayName ?: debPath.lastPathComponent;
        result.version = item.version ?: @"";
        result.scheme = TPSchemeUnknown;
        result.targetScheme = requestedTargetScheme != TPSchemeUnknown
            ? requestedTargetScheme
            : (item && item.scheme != TPSchemeUnknown ? item.scheme
                                                      : [TPSchemeUtil deviceScheme]);
        [self addCheck:checklist title:@"Cấu trúc gói .deb" ok:NO
                detail:readError.localizedDescription ?: @"Không đọc được gói"];
        result.checklist = [checklist copy];
        result.missingFiles = @[];
        result.extraFiles = @[];
        result.mismatchedFiles = @[];
        result.warnings = @[@"Gói hỏng hoặc dùng kiểu nén máy chưa đọc được — không nên cài."];
        result.percent = 0;
        result.deductions = @[@{ @"points": @100,
                                  @"reason": @"không đọc được cấu trúc gói .deb" }];
        result.color = TPCheckColorRed;
        result.hasPrefs = NO;
        result.scriptNames = @[];
        return result;
    }

    result.packageID = [reader controlField:@"Package"];
    NSString *name = [reader controlField:@"Name"];
    result.displayName = name.length > 0 ? name : result.packageID;
    result.version = [reader controlField:@"Version"];
    result.scriptNames = reader.maintainerScriptNames;

    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSMutableSet<NSString *> *neutralPaths = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSNumber *> *sizeByNeutral = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *badCanonicalPaths = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) {
        [paths addObject:entry.path];
        NSString *neutral = [self normalizedPath:entry.path];
        if (entry.isFile || entry.isLink) {
            [neutralPaths addObject:neutral];
            sizeByNeutral[neutral] = @(entry.size);
            if ([TPBackupManager pathContainsCanonicalJbrootMarker:entry.path] &&
                ![badCanonicalPaths containsObject:entry.path]) {
                [badCanonicalPaths addObject:entry.path];
            }
        }
    }
    result.scheme = [TPSchemeUtil schemeForArchitecture:[reader controlField:@"Architecture"] paths:paths];

    [self addCheck:checklist title:@"Cấu trúc gói .deb" ok:YES
            detail:[NSString stringWithFormat:@"%lu mục trong gói", (unsigned long)reader.dataEntries.count]];

    // Đủ file: đối chiếu manifest (nếu có) hoặc bản đang cài.
    NSArray<NSDictionary *> *expectedFiles = nil;
    NSString *expectedSource = nil;
    if (item && item.fileList.count > 0) {
        expectedFiles = item.fileList;
        expectedSource = @"manifest bản backup";
    }
    NSUInteger missingCount = 0;
    NSUInteger sizeDiffCount = 0;
    if (expectedFiles) {
        for (NSDictionary *file in expectedFiles) {
            NSString *type = file[@"type"];
            if (![type isEqualToString:@"0"] && ![type isEqualToString:@"2"]) continue;
            NSString *neutral = [self normalizedPath:file[@"path"] ?: @""];
            if ([neutral isEqualToString:@"var"] || [neutral isEqualToString:@"var/jb"]) continue;
            [expectedNeutral addObject:neutral];
            if (![neutralPaths containsObject:neutral]) {
                missingCount++;
                [missing addObject:@{
                    @"name": neutral.lastPathComponent ?: neutral,
                    @"path": [@"/" stringByAppendingString:neutral],
                    @"type": [self typeNameForPath:neutral],
                }];
            } else if (file[@"size"] && sizeByNeutral[neutral] &&
                       ![file[@"size"] isEqualToNumber:sizeByNeutral[neutral]]) {
                sizeDiffCount++;
                [mismatched addObject:@{
                    @"name": neutral.lastPathComponent ?: neutral,
                    @"path": [@"/" stringByAppendingString:neutral],
                    @"type": [self typeNameForPath:neutral],
                    @"detail": [NSString stringWithFormat:@"dung lượng manifest %@ byte, trong .deb %@ byte",
                                file[@"size"], sizeByNeutral[neutral]],
                }];
            }
            // Hash trong manifest (bản 1.2.1 trở đi).
            NSString *expectedHash = file[@"sha256"];
            if (expectedHash.length > 0 && [neutralPaths containsObject:neutral]) {
                for (TPDebEntry *entry in reader.dataEntries) {
                    if ([[self normalizedPath:entry.path] isEqualToString:neutral] && entry.isFile) {
                        NSData *data = [reader dataForEntry:entry];
                        NSString *hash = data ? [TPArchive sha256HexForData:data] : nil;
                        if (hash && ![hash isEqualToString:expectedHash]) {
                            critical = YES;
                            [mismatched addObject:@{
                                @"name": neutral.lastPathComponent ?: neutral,
                                @"path": [@"/" stringByAppendingString:neutral],
                                @"type": [self typeNameForPath:neutral],
                                @"detail": @"sai mã kiểm tra SHA-256 so với manifest — file có thể đã hỏng",
                            }];
                            [warnings addObject:[NSString stringWithFormat:
                                @"File %@ sai mã kiểm tra SHA-256 so với manifest — file có thể đã hỏng.", neutral]];
                        }
                        break;
                    }
                }
            }
        }
        BOOL complete = missingCount == 0;
        [self addCheck:checklist title:@"Đủ file so với manifest" ok:complete
                detail:complete ? [NSString stringWithFormat:@"Khớp %@", expectedSource]
                                : [self missingDetailText:missing]];
        if (!complete) { deduct(35, [self missingDetailText:missing]); critical = YES; }
        if (sizeDiffCount > 0) {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            for (NSDictionary *m in mismatched) {
                [lines addObject:[NSString stringWithFormat:@"%@ (%@)", m[@"path"], m[@"detail"]]];
            }
            deduct(10, [NSString stringWithFormat:@"%lu file lệch so với manifest: %@",
                        (unsigned long)sizeDiffCount, [lines componentsJoinedByString:@"; "]]);
            [warnings addObjectsFromArray:lines];
        }
    } else {
        // Đối chiếu bản đang cài nếu trùng package.
        TPPackage *installed = nil;
        for (TPPackage *pkg in [TPDpkg installedPackages]) {
            if ([pkg.packageID isEqualToString:result.packageID]) { installed = pkg; break; }
        }
        if (installed) {
            for (NSString *listed in installed.listedPaths) {
                NSString *neutral = [self normalizedPath:listed];
                NSString *real = [TPDpkg realPathForListedPath:listed];
                if (!real) continue;
                struct stat st;
                if (lstat([real fileSystemRepresentation], &st) != 0) continue;
                if (!S_ISREG(st.st_mode) && !S_ISLNK(st.st_mode)) continue;
                if ([neutral isEqualToString:@"var"] || [neutral isEqualToString:@"var/jb"] ||
                    [listed isEqualToString:@"/var"] || [listed isEqualToString:@"/var/jb"]) continue;
                [expectedNeutral addObject:neutral];
                if (![neutralPaths containsObject:neutral]) {
                    missingCount++;
                    [missing addObject:@{
                        @"name": neutral.lastPathComponent ?: neutral,
                        @"path": listed,
                        @"type": [self typeNameForPath:neutral],
                    }];
                }
            }
            BOOL complete = missingCount == 0;
            [self addCheck:checklist title:@"Đủ file so với bản đang cài" ok:complete
                    detail:complete ? [NSString stringWithFormat:@"Khớp bản đang cài %@", installed.version]
                                    : [self missingDetailText:missing]];
            if (!complete) { deduct(35, [self missingDetailText:missing]); critical = YES; }
        } else {
            [self addCheck:checklist title:@"Đối chiếu đủ file" ok:YES
                    detail:@"Chưa cài trên máy và không có manifest — chỉ kiểm cấu trúc nội bộ"];
            deduct(5, @"không có manifest và chưa cài trên máy nên không đối chiếu đủ file được");
        }
    }

    // Prefs/dữ liệu nhúng khai trong manifest: chuẩn hoá source/embedPath
    // bằng đúng bộ chuẩn hoá lúc backup rồi coi là file thuộc bản backup —
    // không liệt kê thừa, không trừ điểm (trước đây prefs libSandy nhúng ở
    // đường dẫn canonical bị tính thừa và trừ điểm).
    NSMutableSet<NSString *> *recognizedEmbedded = [NSMutableSet set];
    NSMutableSet<NSString *> *recognizedPrefs = [NSMutableSet set];
    if (item) {
        NSArray<NSArray<NSDictionary *> *> *embeddedGroups =
            @[item.prefsBackups ?: @[], item.dataBackups ?: @[]];
        for (NSUInteger groupIndex = 0; groupIndex < embeddedGroups.count; groupIndex++) {
            for (NSDictionary *entry in embeddedGroups[groupIndex]) {
                if (![entry isKindOfClass:[NSDictionary class]]) continue;
                for (NSString *key in @[@"embedPath", @"neutralPath", @"source"]) {
                    NSString *value = entry[key];
                    if (![value isKindOfClass:[NSString class]] || value.length == 0) continue;
                    NSString *neutral = [self normalizedPath:value];
                    if (neutral.length == 0) continue;
                    [recognizedEmbedded addObject:neutral];
                    if (groupIndex == 0) [recognizedPrefs addObject:neutral];
                }
            }
        }
    }
    // Chỉ bổ sung vào danh sách gốc khi đã có danh sách gốc để đối chiếu;
    // không có manifest/bản đang cài thì không rà thừa (tránh trừ oan).
    if (expectedNeutral.count > 0) {
        for (NSString *neutral in recognizedEmbedded) {
            if ([neutralPaths containsObject:neutral]) [expectedNeutral addObject:neutral];
        }
    }

    // File thừa: có trong .deb nhưng không có trong danh sách gốc
    // (manifest/bản đang cài). Prefs nhúng kèm theo vẫn liệt kê rõ,
    // ghi chú là prefs kèm theo chứ không trừ điểm oan.
    if (expectedNeutral.count > 0) {
        NSMutableArray<NSString *> *extraSorted =
            [[neutralPaths.allObjects sortedArrayUsingSelector:@selector(compare:)] mutableCopy];
        for (NSString *neutral in extraSorted) {
            if ([expectedNeutral containsObject:neutral]) continue;
            if ([recognizedEmbedded containsObject:neutral]) continue;
            BOOL embeddedPrefs = [self isEmbeddedPrefsLikePath:neutral];
            [extraFiles addObject:@{
                @"name": neutral.lastPathComponent ?: neutral,
                @"path": [@"/" stringByAppendingString:neutral],
                @"type": [self typeNameForPath:neutral],
                @"detail": embeddedPrefs ? @"prefs nhúng kèm theo (không thuộc danh sách gốc của gói)"
                                         : @"không thuộc danh sách gốc của gói",
            }];
            TPLog(@"Kiem tra %@: THUA file %@ tai /%@ (%@)",
                  debPath.lastPathComponent, neutral.lastPathComponent, neutral,
                  embeddedPrefs ? @"prefs nhung kem theo" : @"khong thuoc danh sach goc");
        }
        NSUInteger unexpectedExtra = 0;
        for (NSDictionary *e in extraFiles) {
            if (![e[@"detail"] hasPrefix:@"prefs nhúng"]) unexpectedExtra++;
        }
        [self addCheck:checklist title:@"Rà sâu thừa/thiếu/lệch từng file"
                    ok:(missingCount == 0 && unexpectedExtra == 0 && mismatched.count == 0)
                detail:[NSString stringWithFormat:
                        @"Danh sách gốc %lu file · trong .deb %lu file · thiếu %lu · thừa %lu · lệch %lu",
                        (unsigned long)expectedNeutral.count,
                        (unsigned long)neutralPaths.count,
                        (unsigned long)missingCount,
                        (unsigned long)extraFiles.count,
                        (unsigned long)mismatched.count]];
        if (unexpectedExtra > 0) {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            for (NSDictionary *e in extraFiles) {
                if (![e[@"detail"] hasPrefix:@"prefs nhúng"]) [lines addObject:e[@"path"]];
            }
            deduct(5, [NSString stringWithFormat:@"%lu file thừa không thuộc danh sách gốc: %@",
                       (unsigned long)unexpectedExtra, [lines componentsJoinedByString:@", "]]);
        }
    }

    // Prefs trong gói hoặc đi kèm bản backup.
    BOOL prefsInDeb = NO;
    for (NSString *neutral in neutralPaths) {
        // Prefs nhúng có thể nằm ở Preferences chung, libSandy, container
        // app, Application Support... hoặc được manifest khai rõ.
        if ([recognizedPrefs containsObject:neutral] ||
            [self isEmbeddedPrefsLikePath:neutral]) { prefsInDeb = YES; break; }
    }
    result.hasPrefs = prefsInDeb || (item && item.hasPrefs);
    [self addCheck:checklist title:@"Kèm prefs (setting đã chỉnh)" ok:result.hasPrefs
            detail:result.hasPrefs ? (prefsInDeb ? @"Có trong .deb" : @"Có file prefs đi kèm")
                                   : @"Không có — cài xong phải chỉnh lại từ đầu"];
    if (!result.hasPrefs) {
        deduct(18, @"thiếu prefs (setting đã chỉnh) — cài xong phải chỉnh lại từ đầu");
        [missing addObject:@{
            @"name": [NSString stringWithFormat:@"%@.plist", result.packageID],
            @"path": [NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", result.packageID],
            @"type": @"prefs (setting)",
        }];
    }

    // Script + conffiles.
    BOOL hasConffiles = [reader controlDataForEntryName:@"conffiles"] != nil;
    [self addCheck:checklist title:@"Script cài đặt" ok:YES
            detail:result.scriptNames.count > 0
                ? [NSString stringWithFormat:@"Có: %@", [result.scriptNames componentsJoinedByString:@", "]]
                : @"Không có (tweak đơn giản, bình thường)"];
    if (hasConffiles) {
        [self addCheck:checklist title:@"Conffiles" ok:YES detail:@"Có khai báo file cấu hình"];
    }

    // An toàn script + điểm nhạy cảm.
    BOOL scriptCritical = NO;
    NSArray<NSString *> *scriptWarnings =
        [self dedupedStrings:[self scriptWarningsForReader:reader critical:&scriptCritical]];
    [warnings addObjectsFromArray:scriptWarnings];
    if (scriptCritical) critical = YES;
    if (scriptWarnings.count > 0) deduct(scriptCritical ? 40 : 12, [NSString stringWithFormat:@"script cài đặt có %lu điểm cần lưu ý: %@", (unsigned long)scriptWarnings.count, [scriptWarnings componentsJoinedByString:@"; "]]);
    [self addCheck:checklist title:@"An toàn script cài đặt" ok:scriptWarnings.count == 0
            detail:scriptWarnings.count == 0 ? @"Không thấy mẫu nguy hiểm"
                                             : [NSString stringWithFormat:@"%lu điểm cần lưu ý",
                                                (unsigned long)scriptWarnings.count]];
    BOOL deductedSetuid = NO, deductedDaemon = NO;
    for (TPDebEntry *entry in reader.dataEntries) {
        NSString *neutral = [self normalizedPath:entry.path];
        if (entry.isFile && (entry.mode & 04000)) {
            if (!deductedSetuid) { deductedSetuid = YES;
            deduct(8, [NSString stringWithFormat:@"file setuid: %@", neutral]); }
            [warnings addObject:[NSString stringWithFormat:@"File setuid: %@", neutral]];
        }
        if ([neutral containsString:@"Library/LaunchDaemons/"] && entry.isFile) {
            [warnings addObject:[NSString stringWithFormat:@"Có daemon chạy nền: %@", neutral.lastPathComponent]];
            if (!deductedDaemon) { deductedDaemon = YES;
            deduct(4, [NSString stringWithFormat:@"có daemon chạy nền: %@", neutral.lastPathComponent]); }
        }
        if (([neutral hasPrefix:@"System/"] || [neutral hasPrefix:@"usr/libexec/"]) && entry.isFile) {
            // usr/libexec hợp lệ cho helper; System/ thì đáng ngờ trên máy jailbreak.
            if ([neutral hasPrefix:@"System/"]) {
                critical = YES;
                deduct(30, [NSString stringWithFormat:@"ghi vào vùng hệ thống: %@", neutral]);
                [warnings addObject:[NSString stringWithFormat:@"Ghi vào vùng hệ thống: %@", neutral]];
            }
        }
    }

    // Dạng máy đích: người dùng chọn tay ở tab Kiểm tra thì chấm theo lựa
    // chọn đó; không chọn (Unknown) thì giữ theo bản backup (item.scheme),
    // không có item thì giữ theo chính gói — kiểm tra gói roothide trên máy
    // rootless không còn bị trừ 25 điểm lệch dạng oan. Chỉ khi không suy
    // được dạng gói mới rơi về dạng máy hiện tại.
    TPScheme device = [TPSchemeUtil deviceScheme];
    TPScheme target = requestedTargetScheme;
    if (target == TPSchemeUnknown && item && item.scheme != TPSchemeUnknown) {
        target = item.scheme;
    }
    if (target == TPSchemeUnknown && result.scheme != TPSchemeUnknown) {
        target = result.scheme;
    }
    if (target == TPSchemeUnknown) target = device;
    result.targetScheme = target;
    BOOL schemeMatch = (result.scheme == target);
    [self addCheck:checklist title:@"Đúng dạng máy đích" ok:schemeMatch
            detail:[NSString stringWithFormat:@"Gói: %@ · Dạng đích: %@ · Máy hiện tại: %@%@",
                    [TPSchemeUtil nameForScheme:result.scheme],
                    [TPSchemeUtil nameForScheme:target],
                    [TPSchemeUtil nameForScheme:device],
                    schemeMatch ? @"" : @" — gói chưa đúng dạng đích, cần convert trước khi cài"]];
    if (!schemeMatch) {
        deduct(25, [NSString stringWithFormat:@"gói dạng %@ chưa đúng dạng đích %@",
                    [TPSchemeUtil nameForScheme:result.scheme],
                    [TPSchemeUtil nameForScheme:target]]);
        if (result.scheme == TPSchemeUnknown) critical = YES;
    }
    NSArray<NSString *> *convertWarnings =
        [self dedupedStrings:[TPConvert convertWarningsForDebAtPath:debPath toScheme:target]];
    for (NSString *warning in convertWarnings) {
        if (![warnings containsObject:warning]) [warnings addObject:warning];
    }
    // Tran theo nhom: 1.2.4 tru 15 diem/dylib duong dan cung, 4 dylib
    // thanh -60, goi du 143/143 file ra 25% do. Moi nhom tru toi da mot
    // lan, liet ke du ten file trong ly do.
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byCategory =
        [NSMutableDictionary dictionary];
    for (NSString *warning in convertWarnings) {
        NSString *category = @"khac";
        if ([warning containsString:@"thiếu lát arm64e"] ||
            [warning containsString:@"chỉ có lát arm64e"]) category = @"arm64e";
        else if ([warning containsString:@"đường dẫn cứng /var/jb"]) category = @"hardcoded";
        else if ([warning containsString:@"còn tham chiếu /var/jb"]) category = @"scriptpath";
        else if ([warning containsString:@"plist nhị phân"]) category = @"binplist";
        if (!byCategory[category]) byCategory[category] = [NSMutableArray array];
        [byCategory[category] addObject:warning];
    }
    NSDictionary<NSString *, NSNumber *> *capByCategory = @{
        @"arm64e": @35, @"hardcoded": @15, @"scriptpath": @15,
        @"binplist": @10, @"khac": @10,
    };
    for (NSString *category in byCategory) {
        NSArray<NSString *> *group = byCategory[category];
        if ([category isEqualToString:@"arm64e"]) critical = YES;
        deduct([capByCategory[category] integerValue],
               [group componentsJoinedByString:@"; "]);
    }
    // Prefs nhúng sai đường dẫn (nằm dưới var/jb/var/mobile) là lỗi convert;
    // gom thành một khoản trừ duy nhất liệt kê đủ file.
    NSMutableArray<NSString *> *wrongMobilePaths = [NSMutableArray array];
    for (NSString *path in paths) {
        NSString *trimmed = path;
        while ([trimmed hasPrefix:@"./"]) trimmed = [trimmed substringFromIndex:2];
        while ([trimmed hasPrefix:@"/"]) trimmed = [trimmed substringFromIndex:1];
        if ([trimmed hasPrefix:@"var/jb/var/mobile/"] &&
            ![wrongMobilePaths containsObject:trimmed]) {
            [wrongMobilePaths addObject:trimmed];
        }
    }
    if (wrongMobilePaths.count > 0) {
        critical = YES;
        deduct(20, [NSString stringWithFormat:
            @"prefs nhúng sai đường dẫn %@ — đúng phải là var/mobile/Library/Preferences/...",
            [[wrongMobilePaths sortedArrayUsingSelector:@selector(compare:)]
             componentsJoinedByString:@", "]]);
    }
    // File còn đường dẫn canonical của máy nguồn (preboot/procursus/
    // .jbroot-) sẽ cài sai chỗ trên mọi máy khác — một khoản trừ duy nhất.
    if (badCanonicalPaths.count > 0) {
        critical = YES;
        NSString *reason = [NSString stringWithFormat:
            @"%lu file nhúng sai đường dẫn canonical của máy nguồn (sẽ cài sai chỗ): %@",
            (unsigned long)badCanonicalPaths.count,
            [[badCanonicalPaths sortedArrayUsingSelector:@selector(compare:)]
             componentsJoinedByString:@", "]];
        deduct(20, reason);
        if (![warnings containsObject:reason]) [warnings addObject:reason];
    }

    // Phụ thuộc + xung đột.
    TPBackupItem *probe = item;
    if (!probe) {
        probe = [[TPBackupItem alloc] init];
        probe.packageID = result.packageID;
        probe.version = result.version;
        probe.dependsRaw = [reader controlField:@"Depends"];
        probe.debPath = debPath;
    }
    NSArray<NSString *> *missingDeps = [TPRestoreManager missingDependenciesForItem:probe];
    [self addCheck:checklist title:@"Phụ thuộc (Depends)" ok:missingDeps.count == 0
            detail:missingDeps.count == 0 ? @"Đủ trên máy"
                                          : [NSString stringWithFormat:@"Thiếu: %@",
                                             [missingDeps componentsJoinedByString:@", "]]];
    if (missingDeps.count > 0) deduct(15, [NSString stringWithFormat:@"thiếu phụ thuộc trên máy đích: %@", [missingDeps componentsJoinedByString:@", "]]);
    NSString *conflicts = [reader controlField:@"Conflicts"];
    if (conflicts.length > 0) {
        // Chi canh bao, khong tru diem khi kiem tra ban backup cua chinh
        // goi: xung dot chi thanh van de luc restore neu goi xung dot
        // dang cai tren may dich.
        [warnings addObject:[NSString stringWithFormat:
            @"Gói khai xung đột với: %@ (chỉ cần lưu ý khi restore nếu gói đó đang cài)", conflicts]];
    }

    if (score < 0) score = 0;
    if (score > 100) score = 100;
    result.percent = score;
    if (critical || score < 70) {
        result.color = TPCheckColorRed;
    } else if (score >= 100 && warnings.count == 0 && missing.count == 0) {
        result.color = TPCheckColorGreen;
    } else {
        result.color = TPCheckColorYellow;
    }
    result.checklist = [checklist copy];
    result.missingFiles = [missing copy];
    result.extraFiles = [extraFiles copy];
    result.mismatchedFiles = [mismatched copy];
    result.warnings = [self dedupedStrings:warnings];
    result.deductions = [deductions copy];
    TPLog(@"Kiem tra %@: %ld%% mau %@, thieu %lu, canh bao %lu, tru diem %lu khoan%@",
          debPath.lastPathComponent, (long)result.percent, [result colorName],
          (unsigned long)missing.count, (unsigned long)warnings.count,
          (unsigned long)deductions.count,
          deductions.count > 0
              ? [NSString stringWithFormat:@" (%@)",
                 [[deductions valueForKey:@"reason"] componentsJoinedByString:@"; "]]
              : @"");
    return result;
}

+ (NSString *)typeNameForPath:(NSString *)path {
    NSString *lower = path.lowercaseString;
    if ([lower hasSuffix:@".plist"] && [lower containsString:@"preferences"]) return @"prefs (setting)";
    if ([lower hasSuffix:@".dylib"]) return @"dylib";
    if ([lower containsString:@"dynamiclibraries/"]) return @"file chích tweak";
    if ([lower containsString:@"preferencebundles/"]) return @"PreferenceBundle";
    if ([lower containsString:@"launchdaemons/"]) return @"daemon";
    if ([lower hasSuffix:@".plist"]) return @"plist";
    return @"file của tweak";
}

@end
