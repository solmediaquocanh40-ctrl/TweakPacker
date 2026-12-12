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
                    @"%@ chứa đường dẫn cứng /var/jb/ trong binary — convert sẽ vá install name/rpath sang @loader_path/.jbroot và ký lại bằng ldid; phần đường dẫn cứng trong code vẫn có thể tìm sai file ở dạng %@.",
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
    return [warnings copy];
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
    if (outWarnings) *outWarnings = [self warningsForReader:reader toScheme:scheme];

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
                data = [self patchMachOData:data
                                   fileName:entry.path.lastPathComponent
                                 fromScheme:from toScheme:scheme
                                   modified:&modified
                                   warnings:patchWarnings];
                if (patchWarnings.count > 0) [self notePatchWarnings:patchWarnings];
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
// Mach-O sang dang tuong doi jbroot (@loader_path/.jbroot/...) roi ky lai
// bang ldid. O day tu viet lai bang cach sua chuoi trong load command khi
// con cho trong cmdsize; khong du cho thi canh bao ro ten binary, khong im lang.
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

+ (NSString *)mappedLibraryPath:(NSString *)path
                     fromScheme:(TPScheme)from
                       toScheme:(TPScheme)to {
    // Derootifier (haxi0): CydiaSubstrate cu -> libsubstrate qua @rpath.
    if (from == TPSchemeRootful && to != TPSchemeRootful &&
        [path isEqualToString:@"/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"]) {
        return @"@rpath/libsubstrate.dylib";
    }
    if (to == TPSchemeRoothide && from == TPSchemeRootless &&
        [path hasPrefix:@"/var/jb/"]) {
        return [@"@loader_path/.jbroot/" stringByAppendingString:
                [path substringFromIndex:8]];
    }
    if (to == TPSchemeRootful && from == TPSchemeRootless &&
        [path hasPrefix:@"/var/jb/"]) {
        return [@"/" stringByAppendingString:[path substringFromIndex:8]];
    }
    if (to == TPSchemeRootless && from == TPSchemeRoothide &&
        [path hasPrefix:@"@loader_path/.jbroot/"]) {
        return [@"/var/jb/" stringByAppendingString:
                [path substringFromIndex:@"@loader_path/.jbroot/".length]];
    }
    if (to == TPSchemeRootless && from == TPSchemeRootful) {
        if ([path hasPrefix:@"/usr/lib/"]) {
            return [@"@rpath/" stringByAppendingString:[path substringFromIndex:9]];
        }
        if ([path hasPrefix:@"/Library/Frameworks/"]) {
            return [@"@rpath/" stringByAppendingString:
                    [path substringFromIndex:@"@Library/Frameworks/".length - 1]];
        }
    }
    if (to == TPSchemeRoothide && from == TPSchemeRootful) {
        if ([path hasPrefix:@"/usr/lib/"]) {
            return [@"@rpath/" stringByAppendingString:[path substringFromIndex:9]];
        }
        if ([path hasPrefix:@"/Library/Frameworks/"]) {
            return [@"@rpath/" stringByAppendingString:
                    [path substringFromIndex:@"@Library/Frameworks/".length - 1]];
        }
    }
    return nil;
}

// Sua mot lat Mach-O thin 64-bit tai offset. Tra YES neu co sua.
+ (BOOL)patchThinMachO:(NSMutableData *)data
                offset:(NSUInteger)offset
              fileName:(NSString *)fileName
            fromScheme:(TPScheme)from
              toScheme:(TPScheme)to
              warnings:(NSMutableArray<NSString *> *)warnings {
    unsigned char *bytes = data.mutableBytes;
    if (offset + 32 > data.length) return NO;
    // mach_header_64: magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved
    uint32_t ncmds = 0, sizeofcmds = 0;
    memcpy(&ncmds, bytes + offset + 16, 4);
    memcpy(&sizeofcmds, bytes + offset + 20, 4);
    BOOL modified = NO;
    NSUInteger cursor = offset + 32;
    NSUInteger commandsEnd = cursor + sizeofcmds;
    if (commandsEnd > data.length) return NO;
    NSMutableSet<NSString *> *existingRpaths = [NSMutableSet set];
    for (uint32_t i = 0; i < ncmds && cursor + 8 <= commandsEnd; i++) {
        uint32_t cmd = 0, cmdsize = 0;
        memcpy(&cmd, bytes + cursor, 4);
        memcpy(&cmdsize, bytes + cursor + 4, 4);
        if (cmdsize < 8 || cursor + cmdsize > commandsEnd) break;
        uint32_t baseCmd = cmd & 0x7fffffff;
        // LC_LOAD_DYLIB=0xc, LC_ID_DYLIB=0xd, LC_LOAD_WEAK_DYLIB=0x18,
        // LC_REEXPORT_DYLIB=0x1f, LC_LOAD_UPWARD_DYLIB=0x23, LC_RPATH=0x1c
        BOOL isDylibCmd = (baseCmd == 0xc || baseCmd == 0xd || baseCmd == 0x18 ||
                           baseCmd == 0x1f || baseCmd == 0x23);
        BOOL isRpathCmd = (baseCmd == 0x1c);
        if (isDylibCmd || isRpathCmd) {
            uint32_t nameOffset = 0;
            memcpy(&nameOffset, bytes + cursor + 8, 4);
            if (nameOffset >= 12 && nameOffset < cmdsize) {
                const char *namePtr = (const char *)(bytes + cursor + nameOffset);
                NSUInteger maxLen = cmdsize - nameOffset;
                NSUInteger nameLen = strnlen(namePtr, maxLen);
                NSString *oldPath = [[NSString alloc] initWithBytes:namePtr
                                                             length:nameLen
                                                           encoding:NSUTF8StringEncoding];
                if (isRpathCmd && oldPath) [existingRpaths addObject:oldPath];
                NSString *newPath = oldPath
                    ? [self mappedLibraryPath:oldPath fromScheme:from toScheme:to] : nil;
                if (newPath && ![newPath isEqualToString:oldPath]) {
                    NSData *newData = [newPath dataUsingEncoding:NSUTF8StringEncoding];
                    if (newData.length + 1 <= maxLen) {
                        memset(bytes + cursor + nameOffset, 0, maxLen);
                        memcpy(bytes + cursor + nameOffset, newData.bytes, newData.length);
                        modified = YES;
                        TPLog(@"Va Mach-O %@: %@ %@ -> %@",
                              fileName, isRpathCmd ? @"rpath" : @"install name",
                              oldPath, newPath);
                    } else {
                        [warnings addObject:[NSString stringWithFormat:
                            @"%@: không đủ chỗ trong Mach-O để viết lại %@ %@ thành %@ — binary có thể không nạp được thư viện ở dạng %@.",
                            fileName, isRpathCmd ? @"rpath" : @"install name",
                            oldPath, newPath, [TPSchemeUtil nameForScheme:to]]];
                    }
                }
            }
        }
        cursor += cmdsize;
    }
    // Them rpath can thiet khi doi sang @rpath (rootful -> rootless/roothide)
    // neu con khoang trong sau load commands (header pad).
    if ((from == TPSchemeRootful) && (to == TPSchemeRootless || to == TPSchemeRoothide)) {
        NSArray<NSString *> *wanted = (to == TPSchemeRootless)
            ? @[@"/var/jb/usr/lib", @"/var/jb/Library/Frameworks", @"/usr/lib"]
            : @[@"@loader_path/.jbroot/usr/lib",
                @"@loader_path/.jbroot/Library/Frameworks", @"/usr/lib"];
        for (NSString *rpath in wanted) {
            if ([existingRpaths containsObject:rpath]) continue;
            NSData *rpathData = [rpath dataUsingEncoding:NSUTF8StringEncoding];
            NSUInteger cmdsize = (12 + rpathData.length + 1 + 7) & ~(NSUInteger)7;
            // Khoang trong: tu cuoi load commands toi byte khac 0 dau tien.
            NSUInteger freeSpace = 0;
            while (commandsEnd + freeSpace < data.length &&
                   bytes[commandsEnd + freeSpace] == 0 && freeSpace < 4096) {
                freeSpace++;
            }
            if (freeSpace < cmdsize) {
                [warnings addObject:[NSString stringWithFormat:
                    @"%@: không còn chỗ trống trong header Mach-O để thêm rpath %@ — thư viện @rpath có thể không tìm thấy ở dạng %@.",
                    fileName, rpath, [TPSchemeUtil nameForScheme:to]]];
                continue;
            }
            uint32_t cmd = 0x8000001c; // LC_RPATH | LC_REQ_DYLD
            uint32_t size32 = (uint32_t)cmdsize;
            uint32_t nameOffset = 12;
            memcpy(bytes + commandsEnd, &cmd, 4);
            memcpy(bytes + commandsEnd + 4, &size32, 4);
            memcpy(bytes + commandsEnd + 8, &nameOffset, 4);
            memcpy(bytes + commandsEnd + 12, rpathData.bytes, rpathData.length);
            // Cap nhat ncmds/sizeofcmds trong header.
            ncmds += 1;
            sizeofcmds += (uint32_t)cmdsize;
            memcpy(bytes + offset + 16, &ncmds, 4);
            memcpy(bytes + offset + 20, &sizeofcmds, 4);
            commandsEnd += cmdsize;
            [existingRpaths addObject:rpath];
            modified = YES;
            TPLog(@"Va Mach-O %@: them rpath %@", fileName, rpath);
        }
    }
    return modified;
}

+ (NSData *)patchMachOData:(NSData *)data
                  fileName:(NSString *)fileName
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
    NSMutableData *patched = [data mutableCopy];
    BOOL modified = NO;
    if (thin) {
        modified = [self patchThinMachO:patched offset:0 fileName:fileName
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
                            fileName:fileName fromScheme:from toScheme:to
                            warnings:warnings]) {
                modified = YES;
            }
        }
    }
    if (!modified) return data;
    if (outModified) *outModified = YES;
    // Ky lai bang ldid qua helper root; thieu cong cu thi canh bao ro.
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tp-patch-%ld-%@",
                      (long)[NSDate date].timeIntervalSince1970,
                      fileName.lastPathComponent ?: @"binary"]];
    if (![patched writeToFile:tmp atomically:YES]) {
        [warnings addObject:[NSString stringWithFormat:
            @"%@: đã vá đường dẫn thư viện nhưng không ghi được file tạm để ký lại.", fileName]];
        return patched;
    }
    NSString *output = nil;
    BOOL signedOK = [TPHelperClient resignMachOAtPath:tmp output:&output];
    if (signedOK) {
        NSData *resigned = [NSData dataWithContentsOfFile:tmp];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        if (resigned.length > 0) {
            TPLog(@"Va Mach-O %@: da ky lai bang ldid", fileName);
            return resigned;
        }
    }
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    [warnings addObject:[NSString stringWithFormat:
        @"%@: đã vá đường dẫn thư viện nhưng CHƯA ký lại được (%@). Cài gói ldid trên máy rồi backup/convert lại, hoặc ký tay trước khi cài — binary chưa ký lại có thể bị hệ thống từ chối nạp.",
        fileName, output.length > 0 ? output : @"không thấy ldid"]];
    return patched;
}

@end
