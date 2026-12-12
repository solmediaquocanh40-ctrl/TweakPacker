#import "TPDebReader.h"
#import "TPLog.h"
#import "TPDpkg.h"
#import <zlib.h>
#include <spawn.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <fcntl.h>
#include <errno.h>

extern char **environ;

@implementation TPDebEntry

- (BOOL)isFile { return self.type == '0'; }
- (BOOL)isDirectory { return self.type == '5'; }
- (BOOL)isLink { return self.type == '2'; }

@end

#pragma mark - Gunzip (zlib)

static NSData *TPGunzipData(NSData *data) {
    if (data.length == 0) return nil;
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, 15 + 16) != Z_OK) return nil;
    NSMutableData *output = [NSMutableData data];
    stream.next_in = (Bytef *)data.bytes;
    stream.avail_in = (uInt)data.length;
    unsigned char buffer[128 * 1024];
    int ret = Z_OK;
    while (ret != Z_STREAM_END) {
        stream.next_out = buffer;
        stream.avail_out = (uInt)sizeof(buffer);
        ret = inflate(&stream, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END && ret != Z_BUF_ERROR) {
            inflateEnd(&stream);
            return nil;
        }
        NSUInteger produced = sizeof(buffer) - stream.avail_out;
        if (produced > 0) [output appendBytes:buffer length:produced];
        if (ret == Z_BUF_ERROR && produced == 0) break;
    }
    inflateEnd(&stream);
    return [output copy];
}

#pragma mark - Tar (đọc)

static unsigned long long TPOctalValue(const unsigned char *field, NSUInteger length) {
    char buffer[32];
    NSUInteger n = MIN(length, (NSUInteger)sizeof(buffer) - 1);
    memcpy(buffer, field, n);
    buffer[n] = '\0';
    return strtoull(buffer, NULL, 8);
}

static NSString *TPStringFromField(const unsigned char *field, NSUInteger length) {
    NSUInteger n = 0;
    while (n < length && field[n] != '\0') n++;
    return [[NSString alloc] initWithBytes:field length:n encoding:NSUTF8StringEncoding] ?: @"";
}

static NSString *TPNormalizeTarPath(NSString *path) {
    NSString *p = path;
    while ([p hasPrefix:@"./"]) p = [p substringFromIndex:2];
    if ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    return p;
}

@interface TPTarListing : NSObject
@property (nonatomic, strong) NSMutableArray<TPDebEntry *> *entries;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSData *> *fileData;
@end

@implementation TPTarListing
@end

static TPTarListing *TPParseTar(NSData *tarData) {
    TPTarListing *listing = [[TPTarListing alloc] init];
    listing.entries = [NSMutableArray array];
    listing.fileData = [NSMutableDictionary dictionary];
    const unsigned char *bytes = tarData.bytes;
    NSUInteger total = tarData.length;
    NSUInteger offset = 0;
    NSString *pendingLongName = nil;
    while (offset + 512 <= total) {
        const unsigned char *header = bytes + offset;
        BOOL allZero = YES;
        for (int i = 0; i < 512; i++) {
            if (header[i] != 0) { allZero = NO; break; }
        }
        if (allZero) break;

        NSString *name = TPStringFromField(header + 0, 100);
        unsigned long long size = TPOctalValue(header + 124, 12);
        unsigned int mode = (unsigned int)TPOctalValue(header + 100, 8);
        char type = (char)header[156];
        if (type == '\0') type = '0';
        NSString *linkName = TPStringFromField(header + 157, 100);
        NSString *prefix = TPStringFromField(header + 345, 155);
        if (prefix.length > 0) name = [prefix stringByAppendingFormat:@"/%@", name];

        NSUInteger dataOffset = offset + 512;
        NSUInteger paddedSize = (NSUInteger)((size + 511) / 512) * 512;

        if (type == 'L') {
            // GNU longlink: dữ liệu là tên đầy đủ của mục ngay sau, kết thúc bằng ký tự NUL.
            if (dataOffset + size <= total) {
                NSUInteger effective = 0;
                while (effective < size && bytes[dataOffset + effective] != 0) effective++;
                pendingLongName = [[NSString alloc] initWithBytes:bytes + dataOffset length:effective encoding:NSUTF8StringEncoding];
            }
        } else if (type == 'x' || type == 'g') {
            // Header mở rộng pax — bỏ qua, không chứa file thật.
        } else {
            if (pendingLongName.length > 0) {
                name = pendingLongName;
                pendingLongName = nil;
            }
            TPDebEntry *entry = [[TPDebEntry alloc] init];
            entry.path = TPNormalizeTarPath(name);
            if (type == '5' && [entry.path hasSuffix:@"/"]) {
                entry.path = [entry.path substringToIndex:entry.path.length - 1];
            }
            entry.type = type;
            entry.size = size;
            entry.mode = mode;
        entry.uid = (unsigned int)TPOctalValue(header + 108, 8);
        entry.gid = (unsigned int)TPOctalValue(header + 116, 8);
            entry.linkTarget = linkName;
            if (entry.path.length > 0) {
                [listing.entries addObject:entry];
                if (entry.isFile && dataOffset + size <= total) {
                    listing.fileData[entry.path] = [NSData dataWithBytes:bytes + dataOffset length:(NSUInteger)size];
                }
            }
        }
        offset = dataOffset + paddedSize;
    }
    return listing;
}

#pragma mark - Ar (đọc)

static NSDictionary<NSString *, NSData *> *TPParseAr(NSData *data, NSError **error) {
    NSString *magic = [[NSString alloc] initWithBytes:data.bytes length:MIN((NSUInteger)8, data.length) encoding:NSASCIIStringEncoding];
    if (![magic isEqualToString:@"!<arch>\n"]) {
        if (error) *error = [NSError errorWithDomain:@"TweakPacker" code:10 userInfo:@{ NSLocalizedDescriptionKey: @"File không đúng định dạng .deb (ar)" }];
        return nil;
    }
    NSMutableDictionary<NSString *, NSData *> *members = [NSMutableDictionary dictionary];
    const unsigned char *bytes = data.bytes;
    NSUInteger total = data.length;
    NSUInteger offset = 8;
    while (offset + 60 <= total) {
        const unsigned char *header = bytes + offset;
        if (header[58] != '`' || header[59] != '\n') break;
        NSString *name = TPStringFromField(header + 0, 16);
        name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([name hasSuffix:@"/"]) name = [name substringToIndex:name.length - 1];
        // Trường size của ar là số thập phân.
        char sizeBuffer[16];
        memcpy(sizeBuffer, header + 48, 10);
        sizeBuffer[10] = '\0';
        unsigned long long size = strtoull(sizeBuffer, NULL, 10);
        NSUInteger dataOffset = offset + 60;
        if (dataOffset + size > total) break;
        members[name] = [NSData dataWithBytes:bytes + dataOffset length:(NSUInteger)size];
        offset = dataOffset + (NSUInteger)size + (size % 2 == 1 ? 1 : 0);
    }
    return [members copy];
}

#pragma mark - TPDebReader

@interface TPDebReader ()
@property (nonatomic, copy) NSString *debPath;
@property (nonatomic, copy) NSString *controlText;
@property (nonatomic, copy) NSArray<TPDebEntry *> *controlEntries;
@property (nonatomic, copy) NSArray<TPDebEntry *> *dataEntries;
@property (nonatomic, strong) NSDictionary<NSString *, NSData *> *controlFileData;
@property (nonatomic, strong) NSDictionary<NSString *, NSData *> *dataFileData;
- (BOOL)loadFromPath:(NSString *)path error:(NSError **)error;
- (NSData *)tarDataFromMember:(NSData *)member name:(NSString *)name error:(NSError **)error;
@end

@implementation TPDebReader

+ (instancetype)readerWithPath:(NSString *)path error:(NSError **)error {
    TPDebReader *reader = [[TPDebReader alloc] init];
    if (![reader loadFromPath:path error:error]) return nil;
    return reader;
}

- (BOOL)loadFromPath:(NSString *)path error:(NSError **)error {
    self.debPath = path;
    NSData *raw = [NSData dataWithContentsOfFile:path];
    if (raw.length == 0) {
        if (error) *error = [NSError errorWithDomain:@"TweakPacker" code:11 userInfo:@{ NSLocalizedDescriptionKey: @"Không đọc được file .deb" }];
        return NO;
    }
    NSDictionary<NSString *, NSData *> *members = TPParseAr(raw, error);
    if (!members) return NO;

    NSData *controlMember = nil;
    NSData *dataMember = nil;
    NSString *controlName = nil;
    NSString *dataName = nil;
    for (NSString *name in members) {
        if ([name hasPrefix:@"control.tar"]) { controlMember = members[name]; controlName = name; }
        if ([name hasPrefix:@"data.tar"]) { dataMember = members[name]; dataName = name; }
    }
    if (!controlMember || !dataMember) {
        if (error) *error = [NSError errorWithDomain:@"TweakPacker" code:12 userInfo:@{ NSLocalizedDescriptionKey: @"File .deb thiếu control.tar hoặc data.tar" }];
        return NO;
    }
    NSData *controlTar = [self tarDataFromMember:controlMember name:controlName error:error];
    if (!controlTar) return NO;
    NSData *dataTar = [self tarDataFromMember:dataMember name:dataName error:error];
    if (!dataTar) return NO;

    TPTarListing *controlListing = TPParseTar(controlTar);
    TPTarListing *dataListing = TPParseTar(dataTar);
    self.controlEntries = [controlListing.entries copy];
    self.dataEntries = [dataListing.entries copy];
    self.controlFileData = [controlListing.fileData copy];
    self.dataFileData = [dataListing.fileData copy];

    NSData *controlData = self.controlFileData[@"control"];
    self.controlText = controlData ? [[NSString alloc] initWithData:controlData encoding:NSUTF8StringEncoding] : @"";
    return YES;
}

- (NSData *)tarDataFromMember:(NSData *)member name:(NSString *)name error:(NSError **)error {
    if ([name hasSuffix:@".gz"]) {
        NSData *tar = TPGunzipData(member);
        if (!tar) {
            if (error) *error = [NSError errorWithDomain:@"TweakPacker" code:13 userInfo:@{ NSLocalizedDescriptionKey: @"Giải nén gzip trong .deb thất bại" }];
            return nil;
        }
        return tar;
    }
    if ([name hasSuffix:@".tar"]) return member;
    // xz / zstd / bzip2 / lzma: nhờ công cụ giải nén có sẵn trên máy jailbreak
    // (apt thường kéo theo xz/zstd). Không có công cụ thì báo rõ, không đoán.
    NSString *toolName = nil;
    NSArray<NSString *> *toolArgs = nil;
    if ([name hasSuffix:@".xz"] || [name hasSuffix:@".lzma"]) {
        toolName = @"xz";
        toolArgs = @[@"-dc"];
    } else if ([name hasSuffix:@".zst"] || [name hasSuffix:@".zstd"]) {
        toolName = @"zstd";
        toolArgs = @[@"-dc", @"-q"];
    } else if ([name hasSuffix:@".bz2"]) {
        toolName = @"bzip2";
        toolArgs = @[@"-dc"];
    }
    if (toolName) {
        NSData *tar = [self decompressMember:member toolName:toolName arguments:toolArgs];
        if (tar) return tar;
        if (error) {
            *error = [NSError errorWithDomain:@"TweakPacker" code:14 userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Gói nén bằng %@ nhưng máy không có công cụ giải nén này (hoặc giải nén thất bại). Cài gói %@ qua Sileo rồi thử lại.", toolName, toolName] }];
        }
        return nil;
    }
    if (error) {
        *error = [NSError errorWithDomain:@"TweakPacker" code:14 userInfo:@{ NSLocalizedDescriptionKey: @"Bản .deb này dùng kiểu nén TweakPacker chưa đọc được." }];
    }
    return nil;
}

- (NSData *)decompressMember:(NSData *)member toolName:(NSString *)toolName arguments:(NSArray<NSString *> *)arguments {
    NSString *tool = nil;
    NSMutableArray<NSString *> *toolDirs = [NSMutableArray array];
    if ([TPDpkg jbPrefix].length > 0) {
        [toolDirs addObject:[[TPDpkg jbPrefix] stringByAppendingString:@"/usr/bin"]];
        [toolDirs addObject:[[TPDpkg jbPrefix] stringByAppendingString:@"/bin"]];
    }
    [toolDirs addObjectsFromArray:@[@"/var/jb/usr/bin", @"/usr/bin", @"/var/jb/bin", @"/bin"]];
    for (NSString *dir in toolDirs) {
        NSString *candidate = [dir stringByAppendingPathComponent:toolName];
        if (access([candidate fileSystemRepresentation], X_OK) == 0) { tool = candidate; break; }
    }
    if (!tool) {
        TPLog(@"Khong thay cong cu giai nen %@ tren may", toolName);
        return nil;
    }
    NSString *tmpIn = [NSTemporaryDirectory() stringByAppendingPathComponent:
                       [NSString stringWithFormat:@"tp-deb-%@.in", [[NSUUID UUID] UUIDString]]];
    NSString *tmpOut = [tmpIn stringByAppendingString:@".tar"];
    if (![member writeToFile:tmpIn atomically:YES]) return nil;
    NSMutableArray<NSString *> *allArgs = [NSMutableArray arrayWithObject:tool];
    [allArgs addObjectsFromArray:arguments];
    [allArgs addObject:tmpIn];
    int outFd = open([tmpOut fileSystemRepresentation], O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (outFd < 0) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpIn error:nil];
        return nil;
    }
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, outFd, STDOUT_FILENO);
    char **argv = calloc(allArgs.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < allArgs.count; i++) {
        argv[i] = strdup([allArgs[i] fileSystemRepresentation]);
    }
    pid_t pid = 0;
    int spawnResult = posix_spawn(&pid, [tool fileSystemRepresentation], &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(outFd);
    for (NSUInteger i = 0; i < allArgs.count; i++) free(argv[i]);
    free(argv);
    int status = 0;
    if (spawnResult == 0) {
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
    NSData *tar = nil;
    if (spawnResult == 0 && WIFEXITED(status) && WEXITSTATUS(status) == 0) {
        tar = [NSData dataWithContentsOfFile:tmpOut];
    } else {
        TPLog(@"Giai nen bang %@ that bai (spawn %d, status %d)", toolName, spawnResult, status);
    }
    [[NSFileManager defaultManager] removeItemAtPath:tmpIn error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:tmpOut error:nil];
    return tar;
}

- (NSData *)dataForEntry:(TPDebEntry *)entry {
    return self.dataFileData[entry.path];
}

- (NSData *)controlDataForEntryName:(NSString *)name {
    return self.controlFileData[name];
}

- (NSArray<NSString *> *)maintainerScriptNames {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (TPDebEntry *entry in self.controlEntries) {
        NSString *last = entry.path.lastPathComponent;
        if ([@[@"preinst", @"postinst", @"prerm", @"postrm"] containsObject:last]) {
            [names addObject:last];
        }
    }
    return [names copy];
}

- (NSString *)controlField:(NSString *)field {
    NSString *prefix = [field stringByAppendingString:@": "];
    for (NSString *line in [self.controlText componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:prefix]) {
            return [line substringFromIndex:prefix.length];
        }
    }
    return @"";
}

@end
