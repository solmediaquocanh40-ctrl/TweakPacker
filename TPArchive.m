#import "TPArchive.h"
#import "TPLog.h"
#import <zlib.h>
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <string.h>
#include <stdlib.h>

#pragma mark - Tiện ích nhị phân

static void TPAppendU16(NSMutableData *data, unsigned int value) {
    unsigned char bytes[2] = { (unsigned char)(value & 0xff), (unsigned char)((value >> 8) & 0xff) };
    [data appendBytes:bytes length:2];
}
static void TPAppendU32(NSMutableData *data, unsigned int value) {
    unsigned char bytes[4] = { (unsigned char)(value & 0xff), (unsigned char)((value >> 8) & 0xff),
                               (unsigned char)((value >> 16) & 0xff), (unsigned char)((value >> 24) & 0xff) };
    [data appendBytes:bytes length:4];
}
static unsigned int TPReadU16(const unsigned char *p) {
    return (unsigned int)p[0] | ((unsigned int)p[1] << 8);
}
static unsigned int TPReadU32(const unsigned char *p) {
    return (unsigned int)p[0] | ((unsigned int)p[1] << 8) | ((unsigned int)p[2] << 16) | ((unsigned int)p[3] << 24);
}

// Đường dẫn trong file nén an toàn: tương đối, không "..", không tuyệt đối.
static BOOL TPSafeArchivePath(NSString *path) {
    if (path.length == 0) return NO;
    if ([path hasPrefix:@"/"]) return NO;
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if ([part isEqualToString:@".."]) return NO;
    }
    return YES;
}

#pragma mark - ZipCrypto (khoá truyền thống của zip)

static unsigned int TPZipCrcTable[256];
static BOOL TPZipCrcReady = NO;
static void TPZipInitCrc(void) {
    if (TPZipCrcReady) return;
    for (unsigned int i = 0; i < 256; i++) {
        unsigned int c = i;
        for (int k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320U ^ (c >> 1)) : (c >> 1);
        TPZipCrcTable[i] = c;
    }
    TPZipCrcReady = YES;
}
static unsigned int TPZipCrc32Update(unsigned int crc, unsigned char byte) {
    return TPZipCrcTable[(crc ^ byte) & 0xff] ^ (crc >> 8);
}

typedef struct {
    unsigned int keys[3];
} TPZipKeys;

static void TPZipKeysInit(TPZipKeys *state, NSString *password) {
    TPZipInitCrc();
    state->keys[0] = 0x12345678U;
    state->keys[1] = 0x23456789U;
    state->keys[2] = 0x34567890U;
    NSData *pw = [password dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = pw.bytes;
    for (NSUInteger i = 0; i < pw.length; i++) {
        state->keys[0] = TPZipCrc32Update(state->keys[0], bytes[i]);
        state->keys[1] = state->keys[1] + (state->keys[0] & 0xff);
        state->keys[1] = state->keys[1] * 134775813U + 1;
        state->keys[2] = TPZipCrc32Update(state->keys[2], (unsigned char)(state->keys[1] >> 24));
    }
}
static unsigned char TPZipMagicByte(TPZipKeys *state) {
    unsigned int temp = (state->keys[2] & 0xffff) | 2;
    return (unsigned char)((temp * (temp ^ 1)) >> 8);
}
static void TPZipKeysUpdate(TPZipKeys *state, unsigned char plain) {
    state->keys[0] = TPZipCrc32Update(state->keys[0], plain);
    state->keys[1] = state->keys[1] + (state->keys[0] & 0xff);
    state->keys[1] = state->keys[1] * 134775813U + 1;
    state->keys[2] = TPZipCrc32Update(state->keys[2], (unsigned char)(state->keys[1] >> 24));
}
static NSData *TPZipEncrypt(NSData *data, NSString *password, unsigned int crc) {
    TPZipKeys state;
    TPZipKeysInit(&state, password);
    NSMutableData *out = [NSMutableData dataWithLength:data.length + 12];
    unsigned char *dst = out.mutableBytes;
    // 11 byte ngẫu nhiên + 1 byte kiểm tra (byte cao của CRC).
    for (int i = 0; i < 11; i++) {
        unsigned char plain = (unsigned char)(arc4random() & 0xff);
        dst[i] = plain ^ TPZipMagicByte(&state);
        TPZipKeysUpdate(&state, plain);
    }
    unsigned char check = (unsigned char)((crc >> 24) & 0xff);
    dst[11] = check ^ TPZipMagicByte(&state);
    TPZipKeysUpdate(&state, check);
    const unsigned char *src = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        dst[12 + i] = src[i] ^ TPZipMagicByte(&state);
        TPZipKeysUpdate(&state, src[i]);
    }
    return [out copy];
}
static NSData *TPZipDecrypt(NSData *data, NSString *password, unsigned int crc) {
    if (data.length < 12) return nil;
    TPZipKeys state;
    TPZipKeysInit(&state, password);
    const unsigned char *src = data.bytes;
    unsigned char check = 0;
    for (int i = 0; i < 12; i++) {
        unsigned char plain = src[i] ^ TPZipMagicByte(&state);
        TPZipKeysUpdate(&state, plain);
        check = plain;
    }
    if (check != (unsigned char)((crc >> 24) & 0xff)) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:data.length - 12];
    unsigned char *dst = out.mutableBytes;
    for (NSUInteger i = 12; i < data.length; i++) {
        unsigned char plain = src[i] ^ TPZipMagicByte(&state);
        TPZipKeysUpdate(&state, plain);
        dst[i - 12] = plain;
    }
    return [out copy];
}

#pragma mark - Deflate / Inflate thô

static NSData *TPDeflateRaw(NSData *data) {
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:data.length + 1024];
    stream.next_in = (Bytef *)data.bytes;
    stream.avail_in = (uInt)data.length;
    stream.next_out = out.mutableBytes;
    stream.avail_out = (uInt)out.length;
    int ret = deflate(&stream, Z_FINISH);
    NSUInteger produced = out.length - stream.avail_out;
    deflateEnd(&stream);
    if (ret != Z_STREAM_END) return nil;
    out.length = produced;
    return [out copy];
}
static NSData *TPInflateRaw(NSData *data, NSUInteger expectedSize) {
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, -15) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:expectedSize > 0 ? expectedSize : data.length * 4 + 1024];
    stream.next_in = (Bytef *)data.bytes;
    stream.avail_in = (uInt)data.length;
    stream.next_out = out.mutableBytes;
    stream.avail_out = (uInt)out.length;
    int ret = inflate(&stream, Z_FINISH);
    NSUInteger produced = out.length - stream.avail_out;
    inflateEnd(&stream);
    if (ret != Z_STREAM_END && ret != Z_OK && ret != Z_BUF_ERROR) return nil;
    out.length = produced;
    return [out copy];
}
static NSData *TPGunzip(NSData *data) {
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, 15 + 16) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData data];
    stream.next_in = (Bytef *)data.bytes;
    stream.avail_in = (uInt)data.length;
    unsigned char buffer[128 * 1024];
    int ret = Z_OK;
    while (ret != Z_STREAM_END) {
        stream.next_out = buffer;
        stream.avail_out = sizeof(buffer);
        ret = inflate(&stream, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END && ret != Z_BUF_ERROR) {
            inflateEnd(&stream);
            return nil;
        }
        NSUInteger produced = sizeof(buffer) - stream.avail_out;
        if (produced > 0) [out appendBytes:buffer length:produced];
        if (ret == Z_BUF_ERROR && produced == 0) break;
    }
    inflateEnd(&stream);
    return [out copy];
}

@implementation TPArchive

#pragma mark - SHA-256

+ (NSString *)sha256HexForData:(NSData *)data {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex copy];
}

+ (NSString *)sha256HexForFileAtPath:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    return [self sha256HexForData:data];
}

#pragma mark - Ghi zip

+ (BOOL)zipDirectoryAtPath:(NSString *)directory
                    toPath:(NSString *)zipPath
                  password:(NSString *)password
                     error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:directory];
    NSMutableArray<NSString *> *relativeFiles = [NSMutableArray array];
    NSString *relative = nil;
    while ((relative = [enumerator nextObject]) != nil) {
        NSString *full = [directory stringByAppendingPathComponent:relative];
        BOOL isDir = NO;
        [fm fileExistsAtPath:full isDirectory:&isDir];
        if (!isDir) [relativeFiles addObject:relative];
    }
    if (relativeFiles.count == 0) {
        if (errorMessage) *errorMessage = @"Thư mục trống, không có gì để nén.";
        return NO;
    }
    [relativeFiles sortUsingSelector:@selector(compare:)];
    BOOL encrypted = password.length > 0;
    NSMutableData *zip = [NSMutableData data];
    NSMutableData *central = [NSMutableData data];
    for (NSString *name in relativeFiles) {
        NSString *full = [directory stringByAppendingPathComponent:name];
        NSData *raw = [NSData dataWithContentsOfFile:full];
        if (!raw) continue;
        unsigned int crc = (unsigned int)crc32(0, raw.bytes, (uInt)raw.length);
        NSData *compressed = TPDeflateRaw(raw);
        unsigned int method = 8;
        if (!compressed || compressed.length >= raw.length) {
            compressed = raw;
            method = 0;
        }
        NSData *stored = encrypted ? TPZipEncrypt(compressed, password, crc) : compressed;
        NSData *nameData = [name dataUsingEncoding:NSUTF8StringEncoding];
        unsigned int localOffset = (unsigned int)zip.length;
        unsigned int flags = encrypted ? 0x0801 : 0x0800; // bit0 mã hoá, bit11 UTF-8
        TPAppendU32(zip, 0x04034b50);
        TPAppendU16(zip, 20);
        TPAppendU16(zip, flags);
        TPAppendU16(zip, method);
        TPAppendU16(zip, 0); TPAppendU16(zip, 0x21); // giờ/ngày DOS cố định 1980-01-01
        TPAppendU32(zip, crc);
        TPAppendU32(zip, (unsigned int)stored.length);
        TPAppendU32(zip, (unsigned int)raw.length);
        TPAppendU16(zip, (unsigned int)nameData.length);
        TPAppendU16(zip, 0);
        [zip appendData:nameData];
        [zip appendData:stored];

        TPAppendU32(central, 0x02014b50);
        TPAppendU16(central, 20);
        TPAppendU16(central, 20);
        TPAppendU16(central, flags);
        TPAppendU16(central, method);
        TPAppendU16(central, 0); TPAppendU16(central, 0x21);
        TPAppendU32(central, crc);
        TPAppendU32(central, (unsigned int)stored.length);
        TPAppendU32(central, (unsigned int)raw.length);
        TPAppendU16(central, (unsigned int)nameData.length);
        TPAppendU16(central, 0); TPAppendU16(central, 0); TPAppendU16(central, 0);
        TPAppendU16(central, 0);
        TPAppendU32(central, 0100644U << 16);
        TPAppendU32(central, localOffset);
        [central appendData:nameData];
    }
    unsigned int centralOffset = (unsigned int)zip.length;
    [zip appendData:central];
    TPAppendU32(zip, 0x06054b50);
    TPAppendU16(zip, 0); TPAppendU16(zip, 0);
    TPAppendU16(zip, (unsigned int)relativeFiles.count);
    TPAppendU16(zip, (unsigned int)relativeFiles.count);
    TPAppendU32(zip, (unsigned int)central.length);
    TPAppendU32(zip, centralOffset);
    TPAppendU16(zip, 0);
    [fm createDirectoryAtPath:zipPath.stringByDeletingLastPathComponent
  withIntermediateDirectories:YES attributes:nil error:nil];
    if (![zip writeToFile:zipPath atomically:YES]) {
        if (errorMessage) *errorMessage = @"Không ghi được file zip.";
        return NO;
    }
    TPLog(@"Da nen zip %@ (%lu file, mat khau: %@)", zipPath.lastPathComponent,
          (unsigned long)relativeFiles.count, encrypted ? @"co" : @"khong");
    return YES;
}

+ (NSString *)zipSessionDirectory:(NSString *)sessionDirectory
                         password:(NSString *)password
                            error:(NSString **)errorMessage {
    NSString *zipPath = [sessionDirectory.stringByDeletingLastPathComponent
                         stringByAppendingPathComponent:[sessionDirectory.lastPathComponent stringByAppendingString:@".zip"]];
    NSUInteger suffix = 1;
    NSString *candidate = zipPath;
    while ([[NSFileManager defaultManager] fileExistsAtPath:candidate]) {
        suffix++;
        candidate = [sessionDirectory.stringByDeletingLastPathComponent
                     stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%lu.zip",
                                                     sessionDirectory.lastPathComponent, (unsigned long)suffix]];
    }
    if (![self zipDirectoryAtPath:sessionDirectory toPath:candidate password:password error:errorMessage]) {
        return nil;
    }
    return candidate;
}

#pragma mark - Đọc zip

// Quét local header tuần tự: [{name, method, flags, crc, storedRange, size}]
+ (NSArray<NSDictionary *> *)zipLocalEntries:(NSData *)data {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    const unsigned char *bytes = data.bytes;
    NSUInteger total = data.length;
    NSUInteger offset = 0;
    while (offset + 30 <= total) {
        if (TPReadU32(bytes + offset) != 0x04034b50) break;
        unsigned int flags = TPReadU16(bytes + offset + 6);
        unsigned int method = TPReadU16(bytes + offset + 8);
        unsigned int crc = TPReadU32(bytes + offset + 14);
        unsigned int storedSize = TPReadU32(bytes + offset + 18);
        unsigned int rawSize = TPReadU32(bytes + offset + 22);
        unsigned int nameLength = TPReadU16(bytes + offset + 26);
        unsigned int extraLength = TPReadU16(bytes + offset + 28);
        NSUInteger nameOffset = offset + 30;
        NSUInteger dataOffset = nameOffset + nameLength + extraLength;
        if (dataOffset + storedSize > total) break;
        NSString *name = [[NSString alloc] initWithBytes:bytes + nameOffset
                                                  length:nameLength
                                                encoding:NSUTF8StringEncoding] ?: @"";
        [entries addObject:@{
            @"name": name,
            @"method": @(method),
            @"flags": @(flags),
            @"crc": @(crc),
            @"size": @(rawSize),
            @"dataOffset": @(dataOffset),
            @"storedSize": @(storedSize),
        }];
        offset = dataOffset + storedSize;
    }
    return [entries copy];
}

+ (NSArray<NSDictionary *> *)zipEntriesAtPath:(NSString *)zipPath {
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) return nil;
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    for (NSDictionary *entry in [self zipLocalEntries:data]) {
        [result addObject:@{
            @"name": entry[@"name"] ?: @"",
            @"size": entry[@"size"] ?: @0,
            @"encrypted": @(([entry[@"flags"] unsignedIntValue] & 1) != 0),
        }];
    }
    return [result copy];
}

+ (NSData *)zipEntryData:(NSDictionary *)entry fromData:(NSData *)data password:(NSString *)password {
    NSUInteger dataOffset = [entry[@"dataOffset"] unsignedIntegerValue];
    NSUInteger storedSize = [entry[@"storedSize"] unsignedIntegerValue];
    if (dataOffset + storedSize > data.length) return nil;
    NSData *stored = [data subdataWithRange:NSMakeRange(dataOffset, storedSize)];
    BOOL encrypted = ([entry[@"flags"] unsignedIntValue] & 1) != 0;
    if (encrypted) {
        if (password.length == 0) return nil;
        stored = TPZipDecrypt(stored, password, [entry[@"crc"] unsignedIntValue]);
        if (!stored) return nil;
    }
    unsigned int method = [entry[@"method"] unsignedIntValue];
    NSData *raw = nil;
    if (method == 0) {
        raw = stored;
    } else if (method == 8) {
        raw = TPInflateRaw(stored, [entry[@"size"] unsignedIntegerValue]);
    }
    if (!raw) return nil;
    unsigned int crc = (unsigned int)crc32(0, raw.bytes, (uInt)raw.length);
    if (crc != [entry[@"crc"] unsignedIntValue]) return nil;
    return raw;
}

+ (NSData *)zipDataForEntry:(NSString *)entryName
                     atPath:(NSString *)zipPath
                   password:(NSString *)password {
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) return nil;
    for (NSDictionary *entry in [self zipLocalEntries:data]) {
        if ([entry[@"name"] isEqualToString:entryName]) {
            return [self zipEntryData:entry fromData:data password:password];
        }
    }
    return nil;
}

+ (BOOL)unzipAtPath:(NSString *)zipPath
        toDirectory:(NSString *)destination
           password:(NSString *)password
              error:(NSString **)errorMessage {
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (!data) {
        if (errorMessage) *errorMessage = @"Không đọc được file zip.";
        return NO;
    }
    NSArray<NSDictionary *> *entries = [self zipLocalEntries:data];
    if (entries.count == 0) {
        if (errorMessage) *errorMessage = @"File không đúng định dạng zip hoặc zip trống.";
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSDictionary *entry in entries) {
        NSString *name = entry[@"name"];
        if ([name hasSuffix:@"/"]) continue;
        if (!TPSafeArchivePath(name)) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Zip chứa đường dẫn nguy hiểm: %@", name];
            TPLog(@"Chan zip-slip: %@", name);
            return NO;
        }
        NSData *raw = [self zipEntryData:entry fromData:data password:password];
        if (!raw) {
            BOOL encrypted = ([entry[@"flags"] unsignedIntValue] & 1) != 0;
            if (errorMessage) {
                *errorMessage = encrypted ? @"Sai mật khẩu zip hoặc file zip hỏng."
                                          : [NSString stringWithFormat:@"Không giải nén được mục %@.", name];
            }
            return NO;
        }
        NSString *dest = [destination stringByAppendingPathComponent:name];
        [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
      withIntermediateDirectories:YES attributes:nil error:nil];
        if (![raw writeToFile:dest atomically:YES]) {
            if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Không ghi được %@", name];
            return NO;
        }
    }
    return YES;
}

#pragma mark - tar / tar.gz

+ (BOOL)untarAtPath:(NSString *)tarPath
        toDirectory:(NSString *)destination
              error:(NSString **)errorMessage {
    NSData *data = [NSData dataWithContentsOfFile:tarPath];
    if (!data) {
        if (errorMessage) *errorMessage = @"Không đọc được file nén.";
        return NO;
    }
    NSString *lower = tarPath.lowercaseString;
    if ([lower hasSuffix:@".gz"] || [lower hasSuffix:@".tgz"]) {
        data = TPGunzip(data);
        if (!data) {
            if (errorMessage) *errorMessage = @"Không giải nén được gzip trong file tar.";
            return NO;
        }
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:nil];
    const unsigned char *bytes = data.bytes;
    NSUInteger total = data.length;
    NSUInteger offset = 0;
    NSString *pendingLongName = nil;
    NSUInteger written = 0;
    while (offset + 512 <= total) {
        const unsigned char *header = bytes + offset;
        BOOL allZero = YES;
        for (int i = 0; i < 512; i++) {
            if (header[i] != 0) { allZero = NO; break; }
        }
        if (allZero) break;
        char nameBuffer[101];
        memcpy(nameBuffer, header, 100);
        nameBuffer[100] = '\0';
        NSString *name = [NSString stringWithUTF8String:nameBuffer] ?: @"";
        char sizeBuffer[13];
        memcpy(sizeBuffer, header + 124, 12);
        sizeBuffer[12] = '\0';
        unsigned long long size = strtoull(sizeBuffer, NULL, 8);
        char type = (char)header[156];
        char prefixBuffer[156];
        memcpy(prefixBuffer, header + 345, 155);
        prefixBuffer[155] = '\0';
        NSString *prefix = [NSString stringWithUTF8String:prefixBuffer] ?: @"";
        if (prefix.length > 0) name = [prefix stringByAppendingFormat:@"/%@", name];
        NSUInteger dataOffset = offset + 512;
        NSUInteger padded = (NSUInteger)((size + 511) / 512) * 512;
        if (type == 'L') {
            if (dataOffset + size <= total) {
                pendingLongName = [[NSString alloc] initWithBytes:bytes + dataOffset
                                                           length:(NSUInteger)size
                                                         encoding:NSUTF8StringEncoding];
                NSRange nulRange = [pendingLongName rangeOfString:@"\0"];
                if (nulRange.location != NSNotFound) {
                    pendingLongName = [pendingLongName substringToIndex:nulRange.location];
                }
            }
        } else if (type == '0' || type == '\0') {
            if (pendingLongName.length > 0) {
                name = pendingLongName;
                pendingLongName = nil;
            }
            NSString *clean = name;
            while ([clean hasPrefix:@"./"]) clean = [clean substringFromIndex:2];
            if (!TPSafeArchivePath(clean)) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"File nén chứa đường dẫn nguy hiểm: %@", name];
                TPLog(@"Chan tar-slip: %@", name);
                return NO;
            }
            if (dataOffset + size > total) break;
            NSString *dest = [destination stringByAppendingPathComponent:clean];
            [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
          withIntermediateDirectories:YES attributes:nil error:nil];
            NSData *raw = [data subdataWithRange:NSMakeRange(dataOffset, (NSUInteger)size)];
            if ([raw writeToFile:dest atomically:YES]) written++;
        }
        offset = dataOffset + padded;
    }
    if (written == 0) {
        if (errorMessage) *errorMessage = @"Không thấy file nào trong file nén tar.";
        return NO;
    }
    return YES;
}

@end
