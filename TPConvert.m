#import "TPConvert.h"
#import "TPDebReader.h"
#import "TPDebBuilder.h"
#import "TPLog.h"
#include <string.h>

@implementation TPConvert

+ (NSString *)neutralPathForDebPath:(NSString *)debPath {
    NSString *p = debPath ?: @"";
    while ([p hasPrefix:@"./"]) p = [p substringFromIndex:2];
    if ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    if ([p hasPrefix:@"var/jb/"]) p = [p substringFromIndex:7];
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
        // Đường dẫn cứng /var/jb trong binary: đóng gói lại không sửa được.
        if (scheme != TPSchemeRootless) {
            NSData *needle = [@"/var/jb/" dataUsingEncoding:NSUTF8StringEncoding];
            if ([data rangeOfData:needle options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) {
                [warnings addObject:[NSString stringWithFormat:
                    @"%@ chứa đường dẫn cứng /var/jb/ trong binary — convert không sửa được phần này, tweak có thể tìm sai file khi chạy ở dạng %@.",
                    entry.path.lastPathComponent, [TPSchemeUtil nameForScheme:scheme]]];
            }
        }
    }
    return [warnings copy];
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
        } else if ([line hasPrefix:@"Depends:"]) {
            NSString *depends = [line substringFromIndex:8];
            // Phụ thuộc injection theo dạng máy: rootless/roothide dùng ElleKit,
            // rootful dùng MobileSubstrate. Chỉ thay khi gói có khai một trong hai.
            if (scheme == TPSchemeRootful) {
                depends = [depends stringByReplacingOccurrencesOfString:@"ellekit" withString:@"mobilesubstrate"];
            } else {
                depends = [depends stringByReplacingOccurrencesOfString:@"mobilesubstrate" withString:@"ellekit"];
            }
            [lines addObject:[@"Depends:" stringByAppendingString:depends]];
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
        if (entry.isFile) {
            NSData *data = [reader dataForEntry:entry];
            if (!data) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Không đọc được file %@ trong gói.", entry.path];
                return NO;
            }
            NSString *lower = entry.path.lowercaseString;
            if ([lower hasSuffix:@".plist"] || [lower hasSuffix:@".sh"] ||
                [lower containsString:@"launchdaemons/"]) {
                data = [self rewriteTextData:data fromScheme:from toScheme:scheme];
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

@end
