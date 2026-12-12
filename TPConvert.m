#import "TPConvert.h"
#import "TPDebReader.h"
#import "TPDebBuilder.h"
#import "TPLog.h"
#import "TPDpkg.h"
#include <string.h>
#import "TPHelperClient.h"

@implementation TPConvert

+ (NSString *)neutralPathForDebPath:(NSString *)debPath {
    NSString *p = debPath ?: @"";
    while ([p hasPrefix:@"./"]) p = [p substringFromIndex:2];
    if ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    if ([p hasPrefix:@"var/jb/"]) p = [p substringFromIndex:7];
    // Prefs/file nam duoi jbroot roothide (duong dan ngau nhien): bo tien to
    // jbroot de ve dang trung tinh, tranh nhung sai duong dan vao .deb.
    NSString *jb = [TPDpkg jbPrefix];
    if (jb.length > 1) {
        NSString *jbRel = [jb hasPrefix:@"/"] ? [jb substringFromIndex:1] : jb;
        if ([p hasPrefix:[jbRel stringByAppendingString:@"/"]]) {
            p = [p substringFromIndex:jbRel.length + 1];
        }
    }
    return p;
}

+ (NSString *)pathForNeutralPath:(NSString *)neutralPath scheme:(TPScheme)scheme {
    if ([neutralPath isEqualToString:@"var/mobile"] || [neutralPath hasPrefix:@"var/mobile/"]) {
        return neutralPath;
    }
    if (scheme == TPSchemeRootless) return [@"var/jb/" stringByAppendingString:neutralPath];
    return neutralPath;
}

// Mach-O: kiểm tra lát arm64e / arm64 trong binary (fat hoặc thin).
+ (BOOL)data:(NSData *)data hasMachOSlice:(unsigned int)cpuSubtype {
    const unsigned char *bytes = data.bytes;
    if (data.length < 8) return NO;
    unsigned int magic = ((unsigned int)bytes[0] << 24) | ((unsigned int)bytes[1] << 16) |
                         ((unsigned int)bytes[2] << 8) | bytes[3];
    if (magic == 0xcafebabe || magic == 0xcafebabf) {
        unsigned int count = ((unsigned int)bytes[4] << 24) | ((unsigned int)bytes[5] << 16) |
                             ((unsigned int)bytes[6] << 8) | bytes[7];
        NSUInteger entrySize = (magic == 0xcafebabf) ? 32 : 20;
        for (unsigned int i = 0; i < count; i++) {
            NSUInteger offset = 8 + i * entrySize;
            if (offset + 8 > data.length) break;
            unsigned int cpuType = ((unsigned int)bytes[offset] << 24) | ((unsigned int)bytes[offset + 1] << 16) |
                                   ((unsigned int)bytes[offset + 2] << 8) | bytes[offset + 3];
            unsigned int subtype = ((unsigned int)bytes[offset + 4] << 24) | ((unsigned int)bytes[offset + 5] << 16) |
                                   ((unsigned int)bytes[offset + 6] << 8) | bytes[offset + 7];
            if (cpuType == 0x0100000c && (subtype & 0xffffff) == cpuSubtype) return YES;
        }
        return NO;
    }
    // Thin little-endian 64-bit: magic cf fa ed fe, cputype/subtype LE tại 4/8.
    if (bytes[0] == 0xcf && bytes[1] == 0xfa && bytes[2] == 0xed && bytes[3] == 0xfe && data.length >= 12) {
        unsigned int cpuType = (unsigned int)bytes[4] | ((unsigned int)bytes[5] << 8) |
                               ((unsigned int)bytes[6] << 16) | ((unsigned int)bytes[7] << 24);
        unsigned int subtype = (unsigned int)bytes[8] | ((unsigned int)bytes[9] << 8) |
                               ((unsigned int)bytes[10] << 16) | ((unsigned int)bytes[11] << 24);
        return cpuType == 0x0100000c && (subtype & 0xffffff) == cpuSubtype;
    }
    return NO;
}

+ (NSArray<NSString *> *)warningsForReader:(TPDebReader *)reader toScheme:(TPScheme)scheme {
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    BOOL needsArm64e = (scheme == TPSchemeRootful || scheme == TPSchemeRoothide);
    BOOL needsArm64 = (scheme == TPSchemeRootless);
    for (TPDebEntry *entry in reader.dataEntries) {
        if (!entry.isFile) continue;
        NSString *lower = entry.path.lowercaseString;
        BOOL isBinary = [lower hasSuffix:@".dylib"] ||
                        [lower containsString:@".app/"] ||
                        [lower containsString:@"dynamiclibraries/"];
        if (!isBinary) continue;
        NSData *data = [reader dataForEntry:entry];
        if (!data || data.length < 4) continue;
        BOOL hasArm64 = [self data:data hasMachOSlice:0];   // CPU_SUBTYPE_ARM64_ALL
        BOOL hasArm64e = [self data:data hasMachOSlice:2];  // CPU_SUBTYPE_ARM64E
        if (!hasArm64 && !hasArm64e) continue; // không phải Mach-O arm64, bỏ qua
        if (needsArm64e && !hasArm64e) {
            [warnings addObject:[NSString stringWithFormat:
                @"%@ thiếu lát arm64e — convert sang %@ cài được nhưng có thể không chích vào SpringBoard/app arm64e.",
                entry.path.lastPathComponent, [TPSchemeUtil nameForScheme:scheme]]];
        }
        if (needsArm64 && !hasArm64 && hasArm64e) {
            [warnings addObject:[NSString stringWithFormat:
                @"%@ chỉ có lát arm64e — máy Rootless cần arm64, tweak có thể không nạp được.",
                entry.path.lastPathComponent]];
        }
    }
    // Script cai dat con tham chieu /var/jb khi dich khong phai rootless:
    // phan viet lai duoc da viet lai luc convert/backup, con sot lai la canh bao ro.
    if (scheme != TPSchemeRootless) {
        for (NSString *script in reader.maintainerScriptNames) {
            NSData *data = [reader controlDataForEntryName:script];
            NSString *text = data ? [[NSString alloc] initWithData:data
                                                           encoding:NSUTF8StringEncoding] : nil;
            if (text && [text containsString:@"/var/jb"]) {
                [warnings addObject:[NSString stringWithFormat:
                    @"Script %@ còn tham chiếu /var/jb — máy %@ không có đường dẫn này, script có thể lỗi khi cài. Kiểm tra script trước khi restore.",
                    script, [TPSchemeUtil nameForScheme:scheme]]];
            }
        }
        // Plist nhi phan chua /var/jb: khong viet lai dang text duoc.
        NSData *needle = [@"/var/jb/" dataUsingEncoding:NSUTF8StringEncoding];
        for (TPDebEntry *entry in reader.dataEntries) {
            if (!entry.isFile || ![entry.path.lowercaseString hasSuffix:@".plist"]) continue;
            NSData *data = [reader dataForEntry:entry];
            if (data.length > 6 &&
                memcmp(data.bytes, "bplist", 6) == 0 &&
                [data rangeOfData:needle options:0
                            range:NSMakeRange(0, data.length)].location != NSNotFound) {
                [warnings addObject:[NSString stringWithFormat:
                    @"%@ là plist nhị phân chứa đường dẫn /var/jb/ — convert không viết lại được, tweak có thể tìm sai file ở dạng %@.",
                    entry.path.lastPathComponent, [TPSchemeUtil nameForScheme:scheme]]];
            }
        }
    }
    // Install name/rpath con /var/jb khi dich roothide/rootful: se duoc va
    // luc convert/backup; kiem tra file chua va thi bao ro ten binary.
    if (scheme != TPSchemeRootless) {
        NSData *needle = [@"/var/jb/" dataUsingEncoding:NSUTF8StringEncoding];
        for (TPDebEntry *entry in reader.dataEntries) {
            if (!entry.isFile) continue;
            NSString *lower = entry.path.lowercaseString;
            if (!([lower hasSuffix:@".dylib"] || [lower containsString:@".app/"] ||
                  [lower containsString:@"dynamiclibraries/"])) continue;
            NSData *data = [reader dataForEntry:entry];
            if (data && [data rangeOfData:needle options:0
                                    range:NSMakeRange(0, data.length)].location != NSNotFound) {
                NSString *warning = [NSString stringWithFormat:
                    @"%@ chứa đường dẫn cứng /var/jb/ trong binary — convert sẽ vá install name/rpath sang đường dẫn tương đối ngắn nhất (@loader_path/...) và ký lại bằng ldid; phần đường dẫn cứng trong code vẫn có thể tìm sai file ở dạng %@.",
                    entry.path.lastPathComponent, [TPSchemeUtil nameForScheme:scheme]];
                if (![warnings containsObject:warning]) [warnings addObject:warning];
            }
        }
    }
    // Phu thuoc dac thu mot dang may: CHI canh bao khi that su convert
    // sang dang khac (Depends bi viet lai). Goi native dung dang dich
    // (vd Axon rootless khai mobilesubstrate, Sileo tu xu ly) khong canh bao.
    NSMutableArray<NSString *> *pkgPaths = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) [pkgPaths addObject:entry.path];
    TPScheme pkgScheme = [TPSchemeUtil schemeForArchitecture:
        [reader controlField:@"Architecture"] paths:pkgPaths];
    BOOL converting = (pkgScheme != TPSchemeUnknown && pkgScheme != scheme);
    NSString *depends = [[reader controlField:@"Depends"] lowercaseString] ?: @"";
    if (converting && scheme == TPSchemeRootful && [depends containsString:@"ellekit"]) {
        [warnings addObject:@"Depends khai ellekit — đã đổi sang mobilesubstrate cho Rootful, kiểm tra tweak có chạy với Substrate không."];
    }
    if (converting && scheme != TPSchemeRootful && [depends containsString:@"mobilesubstrate"]) {
        [warnings addObject:[NSString stringWithFormat:
            @"Depends khai mobilesubstrate — đã đổi sang ellekit cho %@, kiểm tra tweak có chạy với ElleKit không.",
            [TPSchemeUtil nameForScheme:scheme]]];
    }
    // RootHide Patcher tu choi convert goi loi/he thong — o day canh bao do ro.
    NSArray<NSString *> *corePackages = @[
        @"ellekit", @"org.coolstar.sileo", @"xyz.willy.zebra",
        @"com.tigisoftware.filza", @"com.opa334.choicy",
        @"emt.paisseon.xinamine", @"preferenceloader", @"ws.hbang.common",
        @"com.roothide.patcher", @"dpkg", @"apt", @"firmware",
    ];
    NSString *packageID = [[reader controlField:@"Package"] lowercaseString] ?: @"";
    for (NSString *core in corePackages) {
        if ([packageID isEqualToString:core] ||
            [packageID hasSuffix:[@"." stringByAppendingString:core]]) {
            [warnings addObject:[NSString stringWithFormat:
                @"%@ là gói lõi/hệ thống (%@) — RootHide Patcher cũng từ chối convert loại này, nên dùng bản gốc đúng dạng máy thay vì bản convert.",
                packageID, core]];
            break;
        }
    }
    if ([depends containsString:@"libhooker"]) {
        [warnings addObject:@"Depends khai libhooker (dạng máy cũ) — máy đích có thể không có gói này."];
    }
    // Gop canh bao trung nhau (nhieu lat/file cung mot noi dung), giu thu tu.
    NSMutableArray<NSString *> *deduped = [NSMutableArray array];
    for (NSString *warning in warnings) {
        if (![deduped containsObject:warning]) [deduped addObject:warning];
    }
    return [deduped copy];
}

+ (BOOL)isRewritableTextPath:(NSString *)path {
    NSString *lower = path.lowercaseString;
    return [lower hasSuffix:@".plist"] || [lower hasSuffix:@".sh"] ||
           [lower hasSuffix:@".json"] || [lower hasSuffix:@".txt"] ||
           [lower hasSuffix:@".xml"] || [lower hasSuffix:@".conf"] ||
           [lower containsString:@"launchdaemons/"] ||
           [lower containsString:@"preferenceloader/preferences/"];
}

+ (NSArray<NSString *> *)convertWarningsForDebAtPath:(NSString *)debPath toScheme:(TPScheme)scheme {
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:nil];
    if (!reader) return @[@"Không đọc được file .deb để dự đoán cảnh báo convert."];
    return [self warningsForReader:reader toScheme:scheme];
}

// Viết lại đường dẫn jb trong nội dung text (plist/script/conffiles).
+ (NSData *)rewriteTextData:(NSData *)data fromScheme:(TPScheme)from toScheme:(TPScheme)to {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) return data;
    NSString *result = text;
    if (to == TPSchemeRootless && from != TPSchemeRootless) {
        result = [result stringByReplacingOccurrencesOfString:@"/Library/" withString:@"/var/jb/Library/"];
        result = [result stringByReplacingOccurrencesOfString:@"/Applications/" withString:@"/var/jb/Applications/"];
        result = [result stringByReplacingOccurrencesOfString:@"/usr/lib/" withString:@"/var/jb/usr/lib/"];
        result = [result stringByReplacingOccurrencesOfString:@"/usr/bin/" withString:@"/var/jb/usr/bin/"];
    } else if (to != TPSchemeRootless && from == TPSchemeRootless) {
        result = [result stringByReplacingOccurrencesOfString:@"/var/jb/" withString:@"/"];
        result = [result stringByReplacingOccurrencesOfString:@"\"/var/jb\"" withString:@"\"/\""];
        result = [result stringByReplacingOccurrencesOfString:@"'/var/jb'" withString:@"'/'"];
        result = [result stringByReplacingOccurrencesOfString:@" /var/jb " withString:@" / "];
    }
    return [result dataUsingEncoding:NSUTF8StringEncoding] ?: data;
}

+ (NSString *)adjustedControlText:(NSString *)controlText toScheme:(TPScheme)scheme {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    BOOL sawArch = NO;
    for (NSString *line in [controlText componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"Architecture:"]) {
            [lines addObject:[@"Architecture: " stringByAppendingString:[TPSchemeUtil architectureForScheme:scheme]]];
            sawArch = YES;
        } else if ([line hasPrefix:@"Icon:"]) {
            NSString *icon = [[line substringFromIndex:5]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (scheme != TPSchemeRootless && [icon hasPrefix:@"/var/jb/"]) {
                icon = [@"/" stringByAppendingString:[icon substringFromIndex:8]];
            } else if (scheme == TPSchemeRootless && [icon hasPrefix:@"/Library/"]) {
                icon = [@"/var/jb" stringByAppendingString:icon];
            }
            [lines addObject:[@"Icon: " stringByAppendingString:icon]];
        } else if ([line hasPrefix:@"Installed-Size:"]) {
            continue; // dung luong cu sai sau convert, bo di
        } else if ([line hasPrefix:@"Depends:"] || [line hasPrefix:@"Pre-Depends:"]) {
            NSRange colon = [line rangeOfString:@":"];
            NSString *field = [line substringToIndex:colon.location + 1];
            NSString *depends = [line substringFromIndex:colon.location + 1];
            // Phụ thuộc injection theo dạng máy: rootless/roothide dùng ElleKit,
            // rootful dùng MobileSubstrate. Chỉ thay khi gói có khai một trong hai.
            if (scheme == TPSchemeRootful) {
                depends = [depends stringByReplacingOccurrencesOfString:@"ellekit" withString:@"mobilesubstrate"];
            } else {
                depends = [depends stringByReplacingOccurrencesOfString:@"mobilesubstrate" withString:@"ellekit"];
            }
            [lines addObject:[field stringByAppendingString:depends]];
        } else {
            [lines addObject:line];
        }
    }
    if (!sawArch) {
        [lines insertObject:[@"Architecture: " stringByAppendingString:[TPSchemeUtil architectureForScheme:scheme]]
                    atIndex:MIN((NSUInteger)2, lines.count)];
    }
    NSString *joined = [lines componentsJoinedByString:@"\n"];
    if (![joined hasSuffix:@"\n"]) joined = [joined stringByAppendingString:@"\n"];
    return joined;
}

+ (BOOL)convertDebAtPath:(NSString *)debPath
                toScheme:(TPScheme)scheme
                  toPath:(NSString *)outPath
                warnings:(NSArray<NSString *> **)outWarnings
                   error:(NSString **)errorMessage {
    NSError *readError = nil;
    TPDebReader *reader = [TPDebReader readerWithPath:debPath error:&readError];
    if (!reader) {
        if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Không đọc được .deb để convert: %@",
                                           readError.localizedDescription ?: @"lỗi không rõ"];
        return NO;
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) [paths addObject:entry.path];
    TPScheme from = [TPSchemeUtil schemeForArchitecture:[reader controlField:@"Architecture"] paths:paths];
    NSMutableArray<NSString *> *allWarnings =
        [[self warningsForReader:reader toScheme:scheme] mutableCopy];
    if (outWarnings) *outWarnings = [allWarnings copy];

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (TPDebEntry *entry in reader.dataEntries) {
        NSString *neutral = [self neutralPathForDebPath:entry.path];
        if (neutral.length == 0) continue;
        NSString *dest = [self pathForNeutralPath:neutral scheme:scheme];
        NSMutableDictionary *item = [NSMutableDictionary dictionary];
        item[@"path"] = dest;
        item[@"type"] = [NSString stringWithFormat:@"%c", entry.type];
        item[@"mode"] = @(entry.mode);
        item[@"uid"] = @(entry.uid);
        item[@"gid"] = @(entry.gid);
        if (entry.isFile) {
            NSData *data = [reader dataForEntry:entry];
            if (!data) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Không đọc được file %@ trong gói.", entry.path];
                return NO;
            }
            if ([self isRewritableTextPath:entry.path]) {
                data = [self rewriteTextData:data fromScheme:from toScheme:scheme];
            }
            if (from != scheme) {
                NSMutableArray<NSString *> *patchWarnings = [NSMutableArray array];
                BOOL modified = NO;
                // Truyen duong dan trong .deb de tinh do sau thu muc cua
                // binary -> duong tuong doi ngan nhat (LiquidGlaze...).
                data = [self patchMachOData:data
                                   fileName:entry.path.lastPathComponent
                                 binaryPath:entry.path
                                 fromScheme:from toScheme:scheme
                                   modified:&modified
                                   warnings:patchWarnings];
                if (patchWarnings.count > 0) [self notePatchWarnings:patchWarnings];
                for (NSString *warning in patchWarnings) {
                    if (![allWarnings containsObject:warning]) {
                        [allWarnings addObject:warning];
                    }
                }
            }
            item[@"data"] = data;
        } else if (entry.isLink) {
            NSString *target = entry.linkTarget ?: @"";
            if ([target hasPrefix:@"/"]) {
                NSString *neutralTarget = [self neutralPathForDebPath:target];
                target = [@"/" stringByAppendingString:[self pathForNeutralPath:neutralTarget scheme:scheme]];
            }
            item[@"link"] = target;
        }
        [entries addObject:[item copy]];
    }
    NSMutableDictionary<NSString *, NSData *> *controlFiles = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"preinst", @"postinst", @"prerm", @"postrm", @"conffiles"]) {
        NSData *data = [reader controlDataForEntryName:name];
        if (data) controlFiles[name] = [self rewriteTextData:data fromScheme:from toScheme:scheme];
    }
    NSString *control = [self adjustedControlText:reader.controlText toScheme:scheme];
    if (outWarnings) *outWarnings = [allWarnings copy];
    NSError *writeError = nil;
    BOOL ok = [TPDebBuilder writeDebToPath:outPath controlText:control
                                   entries:entries controlFiles:controlFiles error:&writeError];
    if (!ok && errorMessage) *errorMessage = writeError.localizedDescription ?: @"Ghi .deb convert thất bại.";
    if (ok) {
        TPLog(@"Convert %@ -> %@ (%@), canh bao: %lu", debPath.lastPathComponent,
              outPath.lastPathComponent, [TPSchemeUtil nameForScheme:scheme],
              (unsigned long)(outWarnings ? (*outWarnings).count : 0));
    }
    return ok;
}


#pragma mark - Vá Mach-O (install name / rpath) + ký lại

// Ky thuat hoc tu RootHide Patcher (GPL-3, roothide/RootHidePatcher patch.sh)
// va Derootifier cua haxi0: doi duong dan thu vien/rpath trong load command
// Mach-O sang dang tuong doi jbroot roi ky lai bang ldid. Dang
// @loader_path/.jbroot/... cua patcher dai hon slot cu o nhieu binary
// (LiquidGlaze: rpath /var/jb/Library/Frameworks 26 ky tu, dang .jbroot 39)
// nen o day chon dang NGAN NHAT vua slot theo do sau thu muc cua binary,
// @rpath + LC_RPATH them vao header pad khi dang tuong doi khong vua;
// chi canh bao khi that su khong con cach nao, kem so ky tu can/con trong.
// Xinamine/Xinam1ne dung symlink tuong thich o tang jailbreak — app khong tao
// duoc symlink he thong tren may dich nen khong ap dung, thay bang rpath tuong doi.

static NSMutableArray<NSString *> *TPPatchWarnings = nil;

+ (void)resetPatchWarnings {
    @synchronized (self) { TPPatchWarnings = [NSMutableArray array]; }
}
+ (void)notePatchWarnings:(NSArray<NSString *> *)warnings {
    @synchronized (self) {
        if (!TPPatchWarnings) TPPatchWarnings = [NSMutableArray array];
        for (NSString *w in warnings) {
            if (![TPPatchWarnings containsObject:w]) [TPPatchWarnings addObject:w];
        }
    }
}
+ (NSArray<NSString *> *)takePatchWarnings {
    @synchronized (self) {
        NSArray<NSString *> *out = [TPPatchWarnings copy] ?: @[];
        TPPatchWarnings = [NSMutableArray array];
        return out;
    }
}

+ (void)addPatchWarning:(NSString *)warning to:(NSMutableArray<NSString *> *)warnings {
    if (warning.length > 0 && ![warnings containsObject:warning]) {
        [warnings addObject:warning];
    }
}

+ (NSArray<NSString *> *)pathComponents:(NSString *)path {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (part.length > 0 && ![part isEqualToString:@"."]) [out addObject:part];
    }
    return [out copy];
}

// Duong dan tuong doi ngan nhat tu thu muc chua binary (binaryDir, cac thanh
// phan tu goc jbroot, vd [usr, lib, TweakInject]) toi dich trong jbroot
// (target, vd Library/Frameworks/Foo.framework/Foo): leo len bang "../" toi
// tien to chung roi di xuong. Cung thu muc -> @loader_path/<ten>; dich la
// chinh thu muc chua binary -> @loader_path. Day la dang ngan hon han
// @loader_path/.jbroot/... khi dich cung cay (usr/lib, cung bundle...),
// con khac cay sau (TweakInject -> Library/Frameworks) thi dai hon 1 ky tu
// nen phai so sanh ca hai dang roi chon dang vua slot.
+ (NSString * _Nullable)loaderRelativePathFromBinaryDir:(NSArray<NSString *> * _Nullable)binaryDir
                                                toTarget:(NSString *)target {
    if (!binaryDir) return nil;
    NSArray<NSString *> *targetParts = [self pathComponents:target];
    NSUInteger common = 0;
    while (common < binaryDir.count && common < targetParts.count &&
           [binaryDir[common] isEqualToString:targetParts[common]]) {
        common++;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSUInteger i = common; i < binaryDir.count; i++) [parts addObject:@".."];
    for (NSUInteger i = common; i < targetParts.count; i++) [parts addObject:targetParts[i]];
    if (parts.count == 0) return @"@loader_path";
    return [@"@loader_path/" stringByAppendingString:[parts componentsJoinedByString:@"/"]];
}

// Nguoc lai: @loader_path/... (ke ca dang .jbroot) -> duong dan trung tinh
// trong jbroot. Tra nil neu leo ra ngoai goc jbroot hoac khong biet do sau.
+ (NSString * _Nullable)resolveLoaderPath:(NSString *)path
                                binaryDir:(NSArray<NSString *> * _Nullable)binaryDir {
    if ([path isEqualToString:@"@loader_path"]) {
        return binaryDir ? [binaryDir componentsJoinedByString:@"/"] : nil;
    }
    if (![path hasPrefix:@"@loader_path/"]) return nil;
    NSString *rest = [path substringFromIndex:@"@loader_path/".length];
    if ([rest isEqualToString:@".jbroot"]) return @"";
    if ([rest hasPrefix:@".jbroot/"]) return [rest substringFromIndex:@".jbroot/".length];
    if (!binaryDir) return nil;
    NSMutableArray<NSString *> *stack = [binaryDir mutableCopy];
    for (NSString *part in [self pathComponents:rest]) {
        if ([part isEqualToString:@".."]) {
            if (stack.count == 0) return nil;
            [stack removeLastObject];
        } else {
            [stack addObject:part];
        }
    }
    return [stack componentsJoinedByString:@"/"];
}

// Dich trung tinh trong jbroot cua mot install name/rpath can viet lai,
// nil = khong can/khong viet lai duoc (duong dan he thong, @rpath san co...).
+ (NSString * _Nullable)neutralTargetForPath:(NSString *)path
                                  fromScheme:(TPScheme)from
                                    toScheme:(TPScheme)to
                                   binaryDir:(NSArray<NSString *> * _Nullable)binaryDir {
    // Derootifier (haxi0): CydiaSubstrate cu -> libsubstrate trong jbroot.
    if (from == TPSchemeRootful && to != TPSchemeRootful &&
        [path isEqualToString:@"/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"]) {
        return @"usr/lib/libsubstrate.dylib";
    }
    if (to == TPSchemeRoothide && from == TPSchemeRootless) {
        if ([path isEqualToString:@"/var/jb"]) return @"";
        if ([path hasPrefix:@"/var/jb/"]) return [path substringFromIndex:8];
        return nil;
    }
    if (to == TPSchemeRootful && from == TPSchemeRootless) {
        if ([path isEqualToString:@"/var/jb"]) return @"";
        if ([path hasPrefix:@"/var/jb/"]) return [path substringFromIndex:8];
        return nil;
    }
    if (to != TPSchemeRootful && from == TPSchemeRootful) {
        // Chi cac cay chac chan thuoc jbroot; /usr/lib/libSystem... o dang
        // rootful la thu vien he thong nhung cung la noi libsubstrate nam,
        // ban goc da map ca /usr/lib/ sang @rpath nen giu nguyen pham vi do.
        if ([path isEqualToString:@"/Library/Frameworks"] ||
            [path hasPrefix:@"/Library/Frameworks/"] ||
            [path isEqualToString:@"/usr/lib"] ||
            [path hasPrefix:@"/usr/lib/"]) {
            return [path substringFromIndex:1];
        }
        return nil;
    }
    if (from == TPSchemeRoothide && to != TPSchemeRoothide) {
        return [self resolveLoaderPath:path binaryDir:binaryDir];
    }
    return nil;
}

// Cac dang dung doc lap duoc (khong can rpath), ngan truoc dai sau.
+ (NSArray<NSString *> *)standaloneCandidatesForTarget:(NSString *)target
                                              toScheme:(TPScheme)to
                                             binaryDir:(NSArray<NSString *> * _Nullable)binaryDir {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (to == TPSchemeRoothide) {
        NSString *relative = [self loaderRelativePathFromBinaryDir:binaryDir toTarget:target];
        if (relative) [candidates addObject:relative];
        NSString *jbroot = target.length > 0
            ? [@"@loader_path/.jbroot/" stringByAppendingString:target]
            : @"@loader_path/.jbroot";
        if (![candidates containsObject:jbroot]) [candidates addObject:jbroot];
    } else if (to == TPSchemeRootless) {
        [candidates addObject:target.length > 0
            ? [@"/var/jb/" stringByAppendingString:target] : @"/var/jb"];
    } else if (to == TPSchemeRootful) {
        [candidates addObject:target.length > 0
            ? [@"/" stringByAppendingString:target] : @"/"];
    }
    return [candidates sortedArrayUsingComparator:
        ^NSComparisonResult(NSString *a, NSString *b) {
            if (a.length != b.length) return a.length < b.length ? NSOrderedAscending : NSOrderedDescending;
            return [a compare:b];
        }];
}

// Cac dang @rpath/... cho dich, theo thu tu uu tien: thu muc chuan
// (Library/Frameworks, usr/lib — rpath ngan, dung chung duoc) truoc,
// thu muc chua thang dich (@rpath/<ten file> — ngan nhat o slot nhung
// rpath dai hon) sau, chi dung khi dang chuan cung khong vua slot.
// Moi phan tu: @{@"form": @rpath/..., @"dir": thu muc rpath trung tinh}.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)rpathCandidatesForTarget:(NSString *)target
                                                                    toScheme:(TPScheme)to {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *out = [NSMutableArray array];
    if (to == TPSchemeRootful || target.length == 0) return [out copy];
    NSMutableSet<NSString *> *seenDirs = [NSMutableSet set];
    for (NSString *dir in @[@"Library/Frameworks", @"usr/lib"]) {
        if ([target hasPrefix:[dir stringByAppendingString:@"/"]]) {
            [seenDirs addObject:dir];
            [out addObject:@{@"dir": dir,
                             @"form": [@"@rpath/" stringByAppendingString:
                                       [target substringFromIndex:dir.length + 1]]}];
        }
    }
    NSString *exactDir = target.stringByDeletingLastPathComponent;
    if (![seenDirs containsObject:exactDir]) {
        [out addObject:@{@"dir": exactDir,
                         @"form": [@"@rpath/" stringByAppendingString:
                                   target.lastPathComponent]}];
    }
    return [out copy];
}

// Thu muc jbroot ma mot rpath san co dang tro toi (du da viet lai hay chua),
// nil neu rpath he thong/khong xac dinh duoc. Dung de biet @rpath da duoc
// bao phu chua, tranh them LC_RPATH trung.
+ (NSString * _Nullable)rpathTargetDirForPath:(NSString *)path
                                   fromScheme:(TPScheme)from
                                     toScheme:(TPScheme)to
                                    binaryDir:(NSArray<NSString *> * _Nullable)binaryDir {
    NSString *target = [self neutralTargetForPath:path fromScheme:from
                                         toScheme:to binaryDir:binaryDir];
    if (target) return target;
    NSString *resolved = [self resolveLoaderPath:path binaryDir:binaryDir];
    if (resolved) return resolved;
    if (to == TPSchemeRootless && [path hasPrefix:@"/var/jb/"]) {
        return [path substringFromIndex:8];
    }
    if (to == TPSchemeRootless && [path isEqualToString:@"/var/jb"]) return @"";
    return nil;
}

// Them mot LC_RPATH vao header pad (khoang 0 sau load commands, truoc du
// lieu section dau tien). Tra NO + so byte can/con lai neu khong vua.
+ (BOOL)addRpath:(NSString *)rpath
          toData:(NSMutableData *)data
     sliceOffset:(NSUInteger)sliceOffset
     commandsEnd:(NSUInteger *)ioCommandsEnd
           ncmds:(uint32_t *)ioNcmds
     sizeofcmds:(uint32_t *)ioSizeofcmds
   minDataOffset:(NSUInteger)minDataOffset
          needed:(NSUInteger *)outNeeded
       available:(NSUInteger *)outAvailable {
    unsigned char *bytes = data.mutableBytes;
    NSData *rpathData = [rpath dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger cmdsize = (12 + rpathData.length + 1 + 7) & ~(NSUInteger)7;
    NSUInteger limit = data.length;
    if (minDataOffset > *ioCommandsEnd && minDataOffset < limit) limit = minDataOffset;
    NSUInteger freeSpace = 0;
    while (*ioCommandsEnd + freeSpace < limit &&
           bytes[*ioCommandsEnd + freeSpace] == 0 && freeSpace < 4096) {
        freeSpace++;
    }
    if (outNeeded) *outNeeded = cmdsize;
    if (outAvailable) *outAvailable = freeSpace;
    if (freeSpace < cmdsize) return NO;
    uint32_t cmd = 0x8000001c; // LC_RPATH | LC_REQ_DYLD
    uint32_t size32 = (uint32_t)cmdsize;
    uint32_t nameOffset = 12;
    memcpy(bytes + *ioCommandsEnd, &cmd, 4);
    memcpy(bytes + *ioCommandsEnd + 4, &size32, 4);
    memcpy(bytes + *ioCommandsEnd + 8, &nameOffset, 4);
    memset(bytes + *ioCommandsEnd + 12, 0, cmdsize - 12);
    memcpy(bytes + *ioCommandsEnd + 12, rpathData.bytes, rpathData.length);
    *ioNcmds += 1;
    *ioSizeofcmds += (uint32_t)cmdsize;
    memcpy(bytes + sliceOffset + 16, ioNcmds, 4);
    memcpy(bytes + sliceOffset + 20, ioSizeofcmds, 4);
    *ioCommandsEnd += cmdsize;
    return YES;
}

// Sua mot lat Mach-O thin 64-bit tai offset. Tra YES neu co sua.
// Hai luot: thu thap load command -> chon dang ngan nhat vua slot
// (@rpath chi khi dang tuong doi khong vua hoac rpath da co san bao phu)
// -> them LC_RPATH vao header pad cho cac truong hop con lai -> ap dung.
// Chi canh bao khi that su khong con cach nao, kem so ky tu can/con trong.
+ (BOOL)patchThinMachO:(NSMutableData *)data
                offset:(NSUInteger)offset
              fileName:(NSString *)fileName
             binaryDir:(NSArray<NSString *> * _Nullable)binaryDir
            fromScheme:(TPScheme)from
              toScheme:(TPScheme)to
              warnings:(NSMutableArray<NSString *> *)warnings {
    unsigned char *bytes = data.mutableBytes;
    if (offset + 32 > data.length) return NO;
    uint32_t ncmds = 0, sizeofcmds = 0;
    memcpy(&ncmds, bytes + offset + 16, 4);
    memcpy(&sizeofcmds, bytes + offset + 20, 4);
    NSUInteger cursor = offset + 32;
    NSUInteger commandsEnd = cursor + sizeofcmds;
    if (commandsEnd > data.length) return NO;

    // Luot 1: thu thap install name/rpath + gioi han header pad that
    // (offset section dau tien sau load commands, khong chi dem byte 0).
    NSMutableArray<NSMutableDictionary<NSString *, id> *> *cmds = [NSMutableArray array];
    NSMutableSet<NSString *> *existingRpathStrings = [NSMutableSet set];
    NSUInteger minDataOffset = data.length;
    BOOL hasOriginalRpathDep = NO;
    for (uint32_t i = 0; i < ncmds && cursor + 8 <= commandsEnd; i++) {
        uint32_t cmd = 0, cmdsize = 0;
        memcpy(&cmd, bytes + cursor, 4);
        memcpy(&cmdsize, bytes + cursor + 4, 4);
        if (cmdsize < 8 || cursor + cmdsize > commandsEnd) break;
        uint32_t baseCmd = cmd & 0x7fffffff;
        if (baseCmd == 0x19 && cmdsize >= 72) { // LC_SEGMENT_64
            uint32_t nsects = 0;
            memcpy(&nsects, bytes + cursor + 64, 4);
            for (uint32_t s = 0; s < nsects; s++) {
                NSUInteger sect = cursor + 72 + s * 80;
                if (sect + 80 > cursor + cmdsize) break;
                uint32_t sectOffset = 0;
                memcpy(&sectOffset, bytes + sect + 48, 4);
                NSUInteger absOffset = offset + sectOffset;
                if (sectOffset > 0 && absOffset > commandsEnd && absOffset < minDataOffset) {
                    minDataOffset = absOffset;
                }
            }
        }
        // LC_LOAD_DYLIB=0xc, LC_ID_DYLIB=0xd, LC_LOAD_WEAK_DYLIB=0x18,
        // LC_REEXPORT_DYLIB=0x1f, LC_LOAD_UPWARD_DYLIB=0x23, LC_RPATH=0x1c
        BOOL isDylibCmd = (baseCmd == 0xc || baseCmd == 0xd || baseCmd == 0x18 ||
                           baseCmd == 0x1f || baseCmd == 0x23);
        BOOL isRpathCmd = (baseCmd == 0x1c);
        if ((isDylibCmd || isRpathCmd) && cmdsize >= 12) {
            uint32_t nameOffset = 0;
            memcpy(&nameOffset, bytes + cursor + 8, 4);
            if (nameOffset >= 12 && nameOffset < cmdsize) {
                const char *namePtr = (const char *)(bytes + cursor + nameOffset);
                NSUInteger maxLen = cmdsize - nameOffset;
                NSUInteger nameLen = strnlen(namePtr, maxLen);
                NSString *oldPath = [[NSString alloc] initWithBytes:namePtr
                                                             length:nameLen
                                                           encoding:NSUTF8StringEncoding];
                if (oldPath) {
                    if (isRpathCmd) [existingRpathStrings addObject:oldPath];
                    if (isDylibCmd && [oldPath hasPrefix:@"@rpath/"]) hasOriginalRpathDep = YES;
                    NSMutableDictionary<NSString *, id> *entry = [NSMutableDictionary dictionary];
                    entry[@"cursor"] = @(cursor);
                    entry[@"nameOffset"] = @(nameOffset);
                    entry[@"maxLen"] = @(maxLen);
                    entry[@"oldPath"] = oldPath;
                    entry[@"isRpath"] = @(isRpathCmd);
                    NSString *target = [self neutralTargetForPath:oldPath
                                                        fromScheme:from toScheme:to
                                                         binaryDir:binaryDir];
                    if (target) entry[@"target"] = target;
                    [cmds addObject:entry];
                }
            }
        }
        cursor += cmdsize;
    }

    // Thu muc rpath da duoc bao phu ma khong can header pad: rpath san co
    // dung dang dich, hoac viet lai vua slot cua chinh no.
    NSMutableSet<NSString *> *coveredDirs = [NSMutableSet set];
    for (NSMutableDictionary<NSString *, id> *entry in cmds) {
        if (![entry[@"isRpath"] boolValue]) continue;
        NSString *oldPath = entry[@"oldPath"];
        NSString *dir = [self rpathTargetDirForPath:oldPath fromScheme:from
                                           toScheme:to binaryDir:binaryDir];
        if (!dir) continue;
        NSString *target = entry[@"target"];
        if (!target) {
            [coveredDirs addObject:dir];
        } else {
            NSUInteger maxLen = [entry[@"maxLen"] unsignedIntegerValue];
            for (NSString *candidate in [self standaloneCandidatesForTarget:target
                                                                    toScheme:to
                                                                   binaryDir:binaryDir]) {
                if (candidate.length + 1 <= maxLen) {
                    [coveredDirs addObject:dir];
                    break;
                }
            }
        }
    }

    // Luot 2a: chon dang cho tung install name. Dang doc lap ngan nhat vua
    // slot thang; @rpath chi thang khi ngan hon VA rpath da bao phu san,
    // hoac khi khong dang doc lap nao vua (luc do can them LC_RPATH).
    NSMutableSet<NSString *> *fallbackDirs = [NSMutableSet set];
    for (NSMutableDictionary<NSString *, id> *entry in cmds) {
        if ([entry[@"isRpath"] boolValue]) continue;
        NSString *target = entry[@"target"];
        if (!target) continue;
        NSUInteger maxLen = [entry[@"maxLen"] unsignedIntegerValue];
        NSArray<NSString *> *candidates = [self standaloneCandidatesForTarget:target
                                                                     toScheme:to
                                                                    binaryDir:binaryDir];
        NSString *chosen = nil;
        for (NSString *candidate in candidates) {
            if (candidate.length + 1 <= maxLen) { chosen = candidate; break; }
        }
        NSArray<NSDictionary<NSString *, NSString *> *> *rpathCandidates =
            [self rpathCandidatesForTarget:target toScheme:to];
        // @rpath da duoc bao phu san (khong ton header pad) va ngan hon
        // dang doc lap thi thang; con lai chi lam du phong khi khong dang
        // doc lap nao vua, uu tien thu muc chuan truoc thu muc thang dich.
        NSString *coveredForm = nil;
        for (NSDictionary<NSString *, NSString *> *candidate in rpathCandidates) {
            NSString *form = candidate[@"form"];
            if (form.length + 1 <= maxLen &&
                [coveredDirs containsObject:candidate[@"dir"]] &&
                (!coveredForm || form.length < coveredForm.length)) {
                coveredForm = form;
            }
        }
        if (coveredForm && (!chosen || coveredForm.length < chosen.length)) {
            chosen = coveredForm;
        } else if (!chosen) {
            for (NSDictionary<NSString *, NSString *> *candidate in rpathCandidates) {
                NSString *form = candidate[@"form"];
                if (form.length + 1 <= maxLen) {
                    chosen = form;
                    entry[@"fallbackDir"] = candidate[@"dir"];
                    [fallbackDirs addObject:candidate[@"dir"]];
                    break;
                }
            }
        }
        if (chosen) entry[@"chosen"] = chosen;
        if (candidates.count > 0) entry[@"shortestStandalone"] = candidates[0];
        NSString *shortestRpathForm = nil;
        for (NSDictionary<NSString *, NSString *> *candidate in rpathCandidates) {
            NSString *form = candidate[@"form"];
            if (!shortestRpathForm || form.length < shortestRpathForm.length) {
                shortestRpathForm = form;
            }
        }
        if (shortestRpathForm) entry[@"rpathForm"] = shortestRpathForm;
    }

    // Luot 2b: rpath san co. Vua slot thi viet lai; trung thu muc da bao phu
    // thi vo hieu hoa slot thua; khong vua thi xin them LC_RPATH thay the
    // vao header pad roi vo hieu hoa slot cu (khong xoa thang: dyld van
    // duyet cac rpath con lai, slot cu tro toi thu muc khong ton tai).
    NSMutableSet<NSString *> *coveredSoFar = [NSMutableSet set];
    NSMutableArray<NSMutableDictionary<NSString *, id> *> *replacements = [NSMutableArray array];
    for (NSMutableDictionary<NSString *, id> *entry in cmds) {
        if (![entry[@"isRpath"] boolValue]) continue;
        NSString *oldPath = entry[@"oldPath"];
        NSString *target = entry[@"target"];
        NSString *dir = [self rpathTargetDirForPath:oldPath fromScheme:from
                                           toScheme:to binaryDir:binaryDir];
        if (!target) {
            if (dir) [coveredSoFar addObject:dir];
            continue;
        }
        NSUInteger maxLen = [entry[@"maxLen"] unsignedIntegerValue];
        NSArray<NSString *> *candidates = [self standaloneCandidatesForTarget:target
                                                                     toScheme:to
                                                                    binaryDir:binaryDir];
        NSString *chosen = nil;
        for (NSString *candidate in candidates) {
            if (candidate.length + 1 <= maxLen) { chosen = candidate; break; }
        }
        if (candidates.count > 0) entry[@"shortestStandalone"] = candidates[0];
        if (chosen) {
            entry[@"chosen"] = chosen;
            if (dir) [coveredSoFar addObject:dir];
        } else if (dir && [coveredSoFar containsObject:dir]) {
            entry[@"neutralize"] = @YES;
        } else if (candidates.count > 0) {
            entry[@"replacementPath"] = candidates[0];
            if (dir) entry[@"replacementDir"] = dir;
            [replacements addObject:entry];
        }
    }

    // Luot 3: them LC_RPATH vao header pad theo thu tu uu tien:
    // thay the rpath cu khong vua slot > thu muc cho dep @rpath du phong >
    // rpath mac dinh khi tu rootful ma binary san co dep @rpath.
    BOOL modified = NO;
    NSMutableSet<NSString *> *addedDirs = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSNumber *> *padNeeded = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *padAvailable = [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *padQueue = [NSMutableArray array];
    NSMutableSet<NSString *> *queuedPaths = [NSMutableSet set];
    for (NSMutableDictionary<NSString *, id> *entry in replacements) {
        NSString *path = entry[@"replacementPath"];
        NSString *dir = entry[@"replacementDir"] ?: path;
        if ([existingRpathStrings containsObject:path]) {
            entry[@"replacementOK"] = @YES;
            [addedDirs addObject:dir];
            continue;
        }
        // Trung duong dan voi replacement da xep hang: chua danh dau OK,
        // vong danh dau sau luot 3 se quyet theo ket qua header pad that.
        if ([queuedPaths containsObject:path]) continue;
        [queuedPaths addObject:path];
        [padQueue addObject:@{@"path": path, @"dir": dir, @"kind": @"replacement"}];
    }
    for (NSString *dir in [[fallbackDirs allObjects]
                            sortedArrayUsingSelector:@selector(compare:)]) {
        if ([coveredDirs containsObject:dir] || [addedDirs containsObject:dir]) continue;
        NSArray<NSString *> *candidates = [self standaloneCandidatesForTarget:dir
                                                                     toScheme:to
                                                                    binaryDir:binaryDir];
        if (candidates.count == 0) continue;
        NSString *path = candidates[0];
        if ([existingRpathStrings containsObject:path]) {
            [addedDirs addObject:dir];
            continue;
        }
        if ([queuedPaths containsObject:path]) continue;
        [queuedPaths addObject:path];
        [padQueue addObject:@{@"path": path, @"dir": dir, @"kind": @"fallback"}];
    }
    if (from == TPSchemeRootful && to != TPSchemeRootful && hasOriginalRpathDep) {
        for (NSString *dir in @[@"Library/Frameworks", @"usr/lib"]) {
            if ([coveredDirs containsObject:dir] || [addedDirs containsObject:dir]) continue;
            NSArray<NSString *> *candidates = [self standaloneCandidatesForTarget:dir
                                                                         toScheme:to
                                                                        binaryDir:binaryDir];
            if (candidates.count == 0) continue;
            NSString *path = candidates[0];
            if ([existingRpathStrings containsObject:path] ||
                [queuedPaths containsObject:path]) continue;
            [queuedPaths addObject:path];
            [padQueue addObject:@{@"path": path, @"dir": dir, @"kind": @"blanket"}];
        }
        if (![existingRpathStrings containsObject:@"/usr/lib"] &&
            ![queuedPaths containsObject:@"/usr/lib"]) {
            [queuedPaths addObject:@"/usr/lib"];
            [padQueue addObject:@{@"path": @"/usr/lib", @"dir": @"/usr/lib",
                                  @"kind": @"blanket"}];
        }
    }
    for (NSDictionary<NSString *, NSString *> *item in padQueue) {
        NSString *path = item[@"path"];
        NSString *dir = item[@"dir"];
        NSUInteger needed = 0, available = 0;
        BOOL ok = [self addRpath:path toData:data sliceOffset:offset
                     commandsEnd:&commandsEnd ncmds:&ncmds sizeofcmds:&sizeofcmds
                   minDataOffset:minDataOffset needed:&needed available:&available];
        padNeeded[dir] = @(needed);
        padAvailable[dir] = @(available);
        if (ok) {
            modified = YES;
            [addedDirs addObject:dir];
            [existingRpathStrings addObject:path];
            TPLog(@"Va Mach-O %@: them rpath %@", fileName, path);
        } else if ([item[@"kind"] isEqualToString:@"blanket"]) {
            [self addPatchWarning:[NSString stringWithFormat:
                @"%@: không còn chỗ trống trong header Mach-O để thêm rpath %@ (cần %lu byte, còn %lu byte) — thư viện @rpath có thể không tìm thấy ở dạng %@.",
                fileName, path, (unsigned long)needed, (unsigned long)available,
                [TPSchemeUtil nameForScheme:to]] to:warnings];
        }
    }
    // Danh dau cac replacement da co rpath thay the that.
    for (NSMutableDictionary<NSString *, id> *entry in replacements) {
        NSString *dir = entry[@"replacementDir"] ?: entry[@"replacementPath"];
        if ([addedDirs containsObject:dir]) entry[@"replacementOK"] = @YES;
    }

    // Luot 4: ap dung. Dep du phong @rpath ma khong them duoc rpath thi
    // KHONG viet (de nguyen duong dan cu + canh bao ro so lieu).
    for (NSMutableDictionary<NSString *, id> *entry in cmds) {
        NSString *oldPath = entry[@"oldPath"];
        NSUInteger maxLen = [entry[@"maxLen"] unsignedIntegerValue];
        NSUInteger cursorPos = [entry[@"cursor"] unsignedIntegerValue];
        NSUInteger nameOffset = [entry[@"nameOffset"] unsignedIntegerValue];
        BOOL isRpath = [entry[@"isRpath"] boolValue];
        NSString *chosen = entry[@"chosen"];
        NSString *fallbackDir = entry[@"fallbackDir"];
        if (chosen && fallbackDir && ![addedDirs containsObject:fallbackDir] &&
            ![coveredDirs containsObject:fallbackDir]) {
            chosen = nil;
        }
        if (!chosen && [entry[@"neutralize"] boolValue]) {
            chosen = @"@loader_path/.tp-none";
            if (chosen.length + 1 > maxLen) chosen = @"/tp-none";
            if (chosen.length + 1 > maxLen) chosen = @"";
        }
        if (!chosen && [entry[@"replacementOK"] boolValue]) {
            chosen = @"@loader_path/.tp-none";
            if (chosen.length + 1 > maxLen) chosen = @"/tp-none";
            if (chosen.length + 1 > maxLen) chosen = @"";
        }
        if (chosen && ![chosen isEqualToString:oldPath]) {
            NSData *newData = [chosen dataUsingEncoding:NSUTF8StringEncoding];
            if (newData.length + 1 <= maxLen) {
                memset(bytes + cursorPos + nameOffset, 0, maxLen);
                memcpy(bytes + cursorPos + nameOffset, newData.bytes, newData.length);
                modified = YES;
                TPLog(@"Va Mach-O %@: %@ %@ -> %@",
                      fileName, isRpath ? @"rpath" : @"install name", oldPath, chosen);
                continue;
            }
            chosen = nil;
        }
        if (!chosen && entry[@"target"]) {
            // That su khong con cach nao: bao ro can bao nhieu, con bao nhieu.
            NSString *shortest = entry[@"shortestStandalone"] ?: oldPath;
            NSString *rpathForm = entry[@"rpathForm"];
            if (rpathForm && rpathForm.length < shortest.length) shortest = rpathForm;
            NSUInteger neededChars = shortest.length;
            NSString *padNote = @"";
            NSString *dir = fallbackDir ?: entry[@"replacementDir"];
            if (dir && padNeeded[dir]) {
                padNote = [NSString stringWithFormat:
                    @"; thêm LC_RPATH vào header pad cũng không vừa (cần %lu byte, còn %lu byte)",
                    (unsigned long)[padNeeded[dir] unsignedIntegerValue],
                    (unsigned long)[padAvailable[dir] unsignedIntegerValue]];
            }
            [self addPatchWarning:[NSString stringWithFormat:
                @"%@: không đủ chỗ trong Mach-O để viết lại %@ %@ thành dạng ngắn nhất %@ (cần %lu ký tự, chỗ trống %lu ký tự%@) — binary có thể không nạp được thư viện ở dạng %@.",
                fileName, isRpath ? @"rpath" : @"install name", oldPath, shortest,
                (unsigned long)neededChars,
                (unsigned long)(maxLen > 0 ? maxLen - 1 : 0), padNote,
                [TPSchemeUtil nameForScheme:to]] to:warnings];
        }
    }
    return modified;
}

+ (NSData *)patchMachOData:(NSData *)data
                  fileName:(NSString *)fileName
                binaryPath:(NSString * _Nullable)binaryPath
                fromScheme:(TPScheme)from
                  toScheme:(TPScheme)to
                  modified:(BOOL *)outModified
                  warnings:(NSMutableArray<NSString *> *)warnings {
    if (outModified) *outModified = NO;
    if (!data || data.length < 8 || from == to) return data;
    const unsigned char *head = data.bytes;
    BOOL fat = (head[0] == 0xca && head[1] == 0xfe && head[2] == 0xba && head[3] == 0xbe);
    BOOL fat64 = (head[0] == 0xca && head[1] == 0xfe && head[2] == 0xba && head[3] == 0xbf);
    BOOL thin = (head[0] == 0xcf && head[1] == 0xfa && head[2] == 0xed && head[3] == 0xfe);
    if (!fat && !fat64 && !thin) return data;
    // Thu muc chua binary trong jbroot (trung tinh) de tinh duong tuong doi.
    // Chi ten file, hoac binary nam ngoai jbroot (var/mobile/...), thi khong
    // biet do sau: binaryDir=nil, chi con dang .jbroot/@rpath + header pad.
    NSArray<NSString *> *binaryDir = nil;
    NSString *displayName = fileName;
    if (binaryPath.length > 0) {
        NSString *neutral = [self neutralPathForDebPath:binaryPath];
        if (displayName.length == 0) displayName = neutral.lastPathComponent;
        if ([neutral containsString:@"/"] &&
            ![neutral hasPrefix:@"var/mobile/"] &&
            ![neutral isEqualToString:@"var/mobile"]) {
            NSString *dir = neutral.stringByDeletingLastPathComponent;
            if (dir.length > 0) binaryDir = [self pathComponents:dir];
        }
    }
    if (displayName.length == 0) displayName = @"binary";
    NSMutableData *patched = [data mutableCopy];
    BOOL modified = NO;
    if (thin) {
        modified = [self patchThinMachO:patched offset:0 fileName:displayName
                              binaryDir:binaryDir
                             fromScheme:from toScheme:to warnings:warnings];
    } else {
        uint32_t count = ((uint32_t)head[4] << 24) | ((uint32_t)head[5] << 16) |
                         ((uint32_t)head[6] << 8) | head[7];
        NSUInteger entrySize = fat64 ? 32 : 20;
        for (uint32_t i = 0; i < count; i++) {
            NSUInteger entry = 8 + i * entrySize;
            if (entry + entrySize > data.length) break;
            const unsigned char *e = head + entry;
            uint64_t sliceOffset = 0;
            if (fat64) {
                for (int b = 0; b < 8; b++) {
                    sliceOffset = (sliceOffset << 8) | e[8 + b];
                }
            } else {
                sliceOffset = ((uint32_t)e[8] << 24) | ((uint32_t)e[9] << 16) |
                              ((uint32_t)e[10] << 8) | e[11];
            }
            if (sliceOffset + 32 > data.length) continue;
            if ([self patchThinMachO:patched offset:(NSUInteger)sliceOffset
                            fileName:displayName binaryDir:binaryDir
                          fromScheme:from toScheme:to
                            warnings:warnings]) {
                modified = YES;
            }
        }
    }
    if (!modified) return data;
    if (outModified) *outModified = YES;
    // Ky lai bang ldid qua helper root (giu entitlements goc o helper);
    // thieu cong cu thi canh bao ro.
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tp-patch-%ld-%@",
                      (long)[NSDate date].timeIntervalSince1970,
                      displayName.lastPathComponent ?: @"binary"]];
    if (![patched writeToFile:tmp atomically:YES]) {
        [self addPatchWarning:[NSString stringWithFormat:
            @"%@: đã vá đường dẫn thư viện nhưng không ghi được file tạm để ký lại.", displayName]
                           to:warnings];
        return patched;
    }
    NSString *output = nil;
    BOOL signedOK = [TPHelperClient resignMachOAtPath:tmp output:&output];
    if (signedOK) {
        NSData *resigned = [NSData dataWithContentsOfFile:tmp];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        if (resigned.length > 0) {
            TPLog(@"Va Mach-O %@: da ky lai bang ldid", displayName);
            return resigned;
        }
    }
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    [self addPatchWarning:[NSString stringWithFormat:
        @"%@: đã vá đường dẫn thư viện nhưng CHƯA ký lại được (%@). Cài gói ldid trên máy rồi backup/convert lại, hoặc ký tay trước khi cài — binary chưa ký lại có thể bị hệ thống từ chối nạp.",
        displayName, output.length > 0 ? output : @"không thấy ldid"] to:warnings];
    return patched;
}

+ (NSData *)patchMachOData:(NSData *)data
                  fileName:(NSString *)fileName
                fromScheme:(TPScheme)from
                  toScheme:(TPScheme)to
                  modified:(BOOL *)outModified
                  warnings:(NSMutableArray<NSString *> *)warnings {
    // Duong cu (backup tu ban dang cai): chi co ten file, khong biet do sau
    // thu muc. Van duoc huong @rpath + header pad; muon duong tuong doi
    // ngan nhat thi goi ban co binaryPath.
    return [self patchMachOData:data fileName:fileName binaryPath:nil
                     fromScheme:from toScheme:to
                       modified:outModified warnings:warnings];
}

@end
