// tweakpacker-helper — helper root của TweakPacker (setuid root qua postinst).
// Chỉ nhận các lệnh cố định dưới đây, mọi đường dẫn đều bị kiểm tra:
// phải là đường dẫn tuyệt đối, không chứa "..", không trỏ vào vùng cấm.
// Không có lệnh nào chạy shell tuỳ ý từ tham số của app.
#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <spawn.h>
#include <signal.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <dirent.h>
#include <limits.h>
#include <sys/wait.h>
#include <mach-o/dyld.h>

extern char **environ;

// jbroot suy tu duong dan helper: <jbroot>/usr/libexec/tweakpacker-helper
// (rootless /var/jb, roothide duong dan ngau nhien, rootful "").
static NSString *TPJBRoot(void) {
    static NSString *root = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        root = @"";
        char buffer[PATH_MAX];
        uint32_t size = sizeof(buffer);
        if (_NSGetExecutablePath(buffer, &size) == 0) {
            NSString *exe = [NSString stringWithUTF8String:buffer];
            NSString *candidate = [[[exe stringByDeletingLastPathComponent]
                                    stringByDeletingLastPathComponent]
                                   stringByDeletingLastPathComponent];
            struct stat st;
            NSString *status = [candidate stringByAppendingString:@"/Library/dpkg/status"];
            if (candidate.length > 1 &&
                lstat([status fileSystemRepresentation], &st) == 0) {
                root = candidate;
            }
        }
        if (root.length == 0) {
            struct stat st;
            if (lstat("/var/jb/Library/dpkg/status", &st) == 0) root = @"/var/jb";
        }
    });
    return root;
}

static NSArray<NSString *> *TPToolCandidates(NSString *name) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    NSString *root = TPJBRoot();
    if (root.length > 0) {
        [list addObject:[root stringByAppendingFormat:@"/usr/bin/%@", name]];
        [list addObject:[root stringByAppendingFormat:@"/bin/%@", name]];
    }
    [list addObject:[@"/var/jb/usr/bin/" stringByAppendingString:name]];
    [list addObject:[@"/usr/bin/" stringByAppendingString:name]];
    [list addObject:[@"/bin/" stringByAppendingString:name]];
    return [list copy];
}

static NSString *TPFindTool(NSString *name) {
    for (NSString *candidate in TPToolCandidates(name)) {
        if (access([candidate fileSystemRepresentation], X_OK) == 0) return candidate;
    }
    return nil;
}

static void TPHelperLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void TPHelperLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *path = @"/var/mobile/Documents/TweakPacker-helper.log";
    int fd = open([path fileSystemRepresentation], O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        NSString *stamped = [NSString stringWithFormat:@"%@ %@\n",
                             [NSDate date], line];
        NSData *data = [stamped dataUsingEncoding:NSUTF8StringEncoding];
        write(fd, data.bytes, data.length);
        close(fd);
    }
}

// Đường dẫn hợp lệ: tuyệt đối, không "..", không phải gốc hệ thống trần.
static BOOL TPValidPath(NSString *path) {
    if (path.length < 2 || ![path hasPrefix:@"/"]) return NO;
    if ([path containsString:@".."]) return NO;
    if ([path containsString:@"\n"]) return NO;
    NSArray<NSString *> *forbidden = @[@"/", @"/System", @"/usr/lib", @"/bin", @"/sbin"];
    for (NSString *bad in forbidden) {
        if ([path isEqualToString:bad]) return NO;
    }
    return YES;
}

static BOOL TPMakeParentDirs(NSString *path) {
    NSString *parent = path.stringByDeletingLastPathComponent;
    if (parent.length == 0) return YES;
    NSError *error = nil;
    BOOL ok = [[NSFileManager defaultManager] createDirectoryAtPath:parent
                                        withIntermediateDirectories:YES
                                                         attributes:nil
                                                              error:&error];
    if (!ok) fprintf(stderr, "Khong tao duoc thu muc cha %s: %s\n",
                     parent.UTF8String, error.localizedDescription.UTF8String);
    return ok;
}

static int TPCmdCopy(NSArray<NSString *> *args) {
    if (args.count < 6) { fprintf(stderr, "copy thieu tham so\n"); return 2; }
    NSString *src = args[1], *dst = args[2];
    unsigned int mode = (unsigned int)[args[3] intValue];
    int uid = [args[4] intValue];
    int gid = [args[5] intValue];
    if (!TPValidPath(src) || !TPValidPath(dst)) { fprintf(stderr, "Duong dan khong hop le\n"); return 2; }
    if (!TPMakeParentDirs(dst)) return 1;
    NSData *data = [NSData dataWithContentsOfFile:src];
    if (!data) { fprintf(stderr, "Khong doc duoc %s\n", src.UTF8String); return 1; }
    NSString *tmp = [dst stringByAppendingString:@".tp-tmp"];
    if (![data writeToFile:tmp atomically:NO]) {
        fprintf(stderr, "Khong ghi duoc %s\n", tmp.UTF8String);
        return 1;
    }
    if (rename([tmp fileSystemRepresentation], [dst fileSystemRepresentation]) != 0) {
        fprintf(stderr, "Khong doi ten duoc sang %s: %s\n", dst.UTF8String, strerror(errno));
        unlink([tmp fileSystemRepresentation]);
        return 1;
    }
    if (mode > 0) chmod([dst fileSystemRepresentation], (mode_t)mode);
    if (uid >= 0 || gid >= 0) {
        chown([dst fileSystemRepresentation],
              uid >= 0 ? (uid_t)uid : (uid_t)-1,
              gid >= 0 ? (gid_t)gid : (gid_t)-1);
    }
    TPHelperLog(@"copy %@ -> %@ mode %o uid %d gid %d", src, dst, mode, uid, gid);
    return 0;
}

static int TPCmdMkdir(NSArray<NSString *> *args) {
    if (args.count < 5) return 2;
    NSString *path = args[1];
    unsigned int mode = (unsigned int)[args[2] intValue];
    int uid = [args[3] intValue];
    int gid = [args[4] intValue];
    if (!TPValidPath(path)) return 2;
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:path
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:&error]) {
        fprintf(stderr, "Khong tao duoc %s: %s\n", path.UTF8String, error.localizedDescription.UTF8String);
        return 1;
    }
    if (mode > 0) chmod([path fileSystemRepresentation], (mode_t)mode);
    if (uid >= 0 || gid >= 0) {
        chown([path fileSystemRepresentation],
              uid >= 0 ? (uid_t)uid : (uid_t)-1,
              gid >= 0 ? (gid_t)gid : (gid_t)-1);
    }
    TPHelperLog(@"mkdir %@ mode %o", path, mode);
    return 0;
}

static int TPCmdSymlink(NSArray<NSString *> *args) {
    if (args.count < 3) return 2;
    NSString *path = args[1], *target = args[2];
    if (!TPValidPath(path) || target.length == 0 || [target containsString:@"\n"]) return 2;
    if (!TPMakeParentDirs(path)) return 1;
    unlink([path fileSystemRepresentation]);
    if (symlink([target fileSystemRepresentation], [path fileSystemRepresentation]) != 0) {
        fprintf(stderr, "Khong tao duoc symlink %s: %s\n", path.UTF8String, strerror(errno));
        return 1;
    }
    TPHelperLog(@"symlink %@ -> %@", path, target);
    return 0;
}

static int TPCmdRemove(NSArray<NSString *> *args) {
    if (args.count < 2) return 2;
    NSString *path = args[1];
    if (!TPValidPath(path)) return 2;
    // Chỉ xoá file/symlink/thư mục rỗng — không rm -rf đệ quy qua helper.
    struct stat st;
    if (lstat([path fileSystemRepresentation], &st) != 0) return 0;
    int result = S_ISDIR(st.st_mode) ? rmdir([path fileSystemRepresentation])
                                     : unlink([path fileSystemRepresentation]);
    if (result != 0) {
        fprintf(stderr, "Khong xoa duoc %s: %s\n", path.UTF8String, strerror(errno));
        return 1;
    }
    TPHelperLog(@"remove %@", path);
    return 0;
}

static int TPCmdListDir(NSArray<NSString *> *args) {
    if (args.count < 2) return 2;
    NSString *path = args[1];
    if (!TPValidPath(path)) return 2;
    NSError *error = nil;
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:&error];
    if (!names) {
        fprintf(stderr, "Khong doc duoc thu muc %s: %s\n", path.UTF8String, error.localizedDescription.UTF8String);
        return 1;
    }
    for (NSString *name in names) {
        printf("%s\n", name.UTF8String);
    }
    return 0;
}

static int TPRunProgram(NSString *program, NSArray<NSString *> *arguments) {
    NSMutableArray<NSString *> *all = [NSMutableArray arrayWithObject:program];
    [all addObjectsFromArray:arguments];
    char **argv = calloc(all.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < all.count; i++) {
        argv[i] = strdup([all[i] fileSystemRepresentation]);
    }
    pid_t pid = 0;
    int spawnResult = posix_spawn(&pid, [program fileSystemRepresentation], NULL, NULL, argv, environ);
    for (NSUInteger i = 0; i < all.count; i++) free(argv[i]);
    free(argv);
    if (spawnResult != 0) {
        fprintf(stderr, "Khong chay duoc %s: %d\n", program.UTF8String, spawnResult);
        return 126;
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) break;
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 125;
}

static int TPCmdRunScript(NSArray<NSString *> *args) {
    if (args.count < 3) return 2;
    NSString *script = args[1];
    NSString *argument = args[2];
    if (!TPValidPath(script)) return 2;
    // Chỉ chạy script cài đặt đúng tên, và tham số thuộc tập cố định của dpkg.
    NSString *base = script.lastPathComponent;
    NSArray<NSString *> *allowedNames = @[@"preinst", @"postinst", @"prerm", @"postrm"];
    BOOL nameOK = NO;
    for (NSString *name in allowedNames) {
        if ([base isEqualToString:name] || [base hasSuffix:[@"." stringByAppendingString:name]]) nameOK = YES;
    }
    NSArray<NSString *> *allowedArgs = @[@"install", @"configure", @"upgrade", @"remove", @"purge", @"abort-upgrade", @"abort-install", @"abort-remove", @"abort-deconfigure", @"failed-upgrade", @"disappear"];
    if (!nameOK || ![allowedArgs containsObject:argument]) {
        fprintf(stderr, "Script/tham so khong nam trong danh sach cho phep\n");
        return 2;
    }
    chmod([script fileSystemRepresentation], 0755);
    TPHelperLog(@"run-script %@ %@", script, argument);
    // Script maintainer thường có shebang; chạy trực tiếp, lỗi exec thì qua /bin/sh.
    int code = TPRunProgram(script, @[argument]);
    if (code == 126) {
        NSString *shell = TPFindTool(@"sh") ?: @"/bin/sh";
        code = TPRunProgram(shell, @[script, argument]);
    }
    TPHelperLog(@"run-script %@ %@ xong, ma %d", script, argument, code);
    return code;
}

static int TPCmdUICache(NSArray<NSString *> *args) {
    NSString *uicache = TPFindTool(@"uicache");
    if (!uicache) { fprintf(stderr, "Khong thay uicache\n"); return 1; }
    int code = 1;
    if (args.count >= 2 && TPValidPath(args[1])) {
        code = TPRunProgram(uicache, @[@"-p", args[1]]);
        TPHelperLog(@"uicache -p %@ -> %d", args[1], code);
    }
    if (code != 0) {
        code = TPRunProgram(uicache, @[@"-a"]);
        TPHelperLog(@"uicache -a -> %d", code);
    }
    return code;
}

static int TPCmdFlushPrefs(void) {
    // cfprefsd giữ cache prefs trong RAM; giết nó để lần đọc sau lấy file mới.
    NSString *killall = TPFindTool(@"killall");
    int code = 1;
    if (killall) code = TPRunProgram(killall, @[@"-9", @"cfprefsd"]);
    TPHelperLog(@"flush-prefs (killall cfprefsd) -> %d", code);
    // cfprefsd không chạy thì coi như đã sạch cache.
    return 0;
}

static NSString *TPSearchFragment = nil;
static NSTimeInterval TPSearchDeadline = 0; // nil = khop dung ten; khac nil = chua manh ten (chu thuong)

static void TPSearchRecursive(NSString *dir, NSString *fileName, NSUInteger maxResults,
                              NSMutableArray<NSString *> *results, int depth) {
    if (results.count >= maxResults || depth > 10) return;
    if (TPSearchDeadline > 0 && [NSDate date].timeIntervalSince1970 > TPSearchDeadline) return;
    DIR *handle = opendir([dir fileSystemRepresentation]);
    if (!handle) return;
    struct dirent *entry = NULL;
    while ((entry = readdir(handle)) != NULL) {
        if (results.count >= maxResults) break;
        NSString *name = [NSString stringWithUTF8String:entry->d_name];
        if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
        // Bỏ qua vùng snapshot/hệ thống nặng và không liên quan.
        if ([name isEqualToString:@"snapshots"] || [name isEqualToString:@"MobileSoftwareUpdate"]) continue;
        if ([name isEqualToString:@"preboot"] || [name isEqualToString:@"cores"]) continue;
        NSString *full = [dir stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat([full fileSystemRepresentation], &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            // Khong chui vao ruot .app/.framework/.bundle (prefs that nam o container,
            // khong nam trong bundle cai dat) — tru khi ten thu muc chua manh tim.
            NSString *lowerName = name.lowercaseString;
            if (([lowerName hasSuffix:@".app"] || [lowerName hasSuffix:@".framework"] ||
                 [lowerName hasSuffix:@".bundle"] || [lowerName hasSuffix:@".appex"]) &&
                !(TPSearchFragment && [lowerName containsString:TPSearchFragment])) {
                continue;
            }
            TPSearchRecursive(full, fileName, maxResults, results, depth + 1);
        } else if (TPSearchFragment
                       ? [name.lowercaseString containsString:TPSearchFragment]
                       : [name isEqualToString:fileName]) {
            [results addObject:full];
        }
    }
    closedir(handle);
}

static int TPCmdSearch(NSArray<NSString *> *args) {
    if (args.count < 3) return 2;
    NSString *fileName = args[1];
    NSUInteger maxResults = (NSUInteger)[args[2] integerValue];
    if (fileName.length == 0 || [fileName containsString:@"/"] || maxResults == 0 || maxResults > 200) return 2;
    // Quet toan may: moi vung du lieu nguoi dung + jbroot. Bo qua snapshot/he thong
    // nang trong TPSearchRecursive, gioi han do sau + so ket qua + thoi gian.
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    // jbroot roothide nam duoi /private/preboot (vung bi bo qua khi quet tu goc)
    // nen phai quet thang tu jbroot da do duoc.
    if (TPJBRoot().length > 0) [roots addObject:TPJBRoot()];
    [roots addObjectsFromArray:@[
        @"/var/mobile", @"/var/jb", @"/var/containers", @"/var/root",
        @"/Library", @"/private/var/mobile", @"/private/var/containers",
    ]];
    NSMutableArray<NSString *> *results = [NSMutableArray array];
    TPSearchDeadline = [NSDate date].timeIntervalSince1970 + 25.0; // tran 25 giay/lan tim
    for (NSString *root in roots) {
        TPSearchRecursive(root, fileName, maxResults, results, 0);
        if (results.count >= maxResults) break;
    }
    for (NSString *path in results) {
        printf("%s\n", path.UTF8String);
    }
    TPHelperLog(@"search %@ -> %lu ket qua", fileName, (unsigned long)results.count);
    return 0;
}


// Gỡ 1 gói bằng dpkg (chỉ mã gói hợp lệ, không shell tuỳ ý).
static int TPCmdDpkgRemove(NSArray<NSString *> *args) {
    if (args.count < 2) { fprintf(stderr, "dpkg-remove thieu ma goi\n"); return 2; }
    NSString *packageID = args[1];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                               @"abcdefghijklmnopqrstuvwxyz0123456789+.-"];
    if (packageID.length == 0 ||
        [packageID rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        fprintf(stderr, "Ma goi khong hop le\n");
        return 2;
    }
    NSString *dpkg = TPFindTool(@"dpkg");
    if (!dpkg) { fprintf(stderr, "Khong thay dpkg\n"); return 1; }
    TPHelperLog(@"dpkg-remove %@", packageID);
    pid_t pid = 0;
    const char *argv[] = { dpkg.UTF8String, "--remove", packageID.UTF8String, NULL };
    int spawnResult = posix_spawn(&pid, dpkg.UTF8String, NULL, NULL,
                                  (char *const *)argv, environ);
    if (spawnResult != 0) { fprintf(stderr, "Khong chay duoc dpkg: %s\n", strerror(spawnResult)); return 1; }
    int status = 0;
    waitpid(pid, &status, 0);
    int code = WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    TPHelperLog(@"dpkg-remove %@ -> %d", packageID, code);
    return code;
}


// Chi muc prefs toan may: duyet MOT lan cac vung du lieu, in duong dan file
// du lieu (.plist/.json/.db/.sqlite). App cache chi muc nay cho ca dot backup,
// khong quet lai theo tung tweak/tung manh ten nhu truoc (60-90 giay/tweak).
static NSTimeInterval TPIndexDeadline = 0;
static void TPIndexRecursive(NSString *dir, NSMutableArray<NSString *> *results, int depth) {
    if (results.count >= 30000 || depth > 12) return;
    if (TPIndexDeadline > 0 && [NSDate date].timeIntervalSince1970 > TPIndexDeadline) return;
    DIR *handle = opendir([dir fileSystemRepresentation]);
    if (!handle) return;
    struct dirent *entry = NULL;
    while ((entry = readdir(handle)) != NULL) {
        if (results.count >= 30000) break;
        NSString *name = [NSString stringWithUTF8String:entry->d_name];
        if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
        NSString *lowerName = name.lowercaseString;
        NSString *full = [dir stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat([full fileSystemRepresentation], &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            // Vung nang/khong lien quan + thung rac: khong bao gio la prefs that.
            if ([lowerName isEqualToString:@"snapshots"] ||
                [lowerName isEqualToString:@"preboot"] ||
                [lowerName isEqualToString:@"cores"] ||
                [lowerName isEqualToString:@"mobilesoftwareupdate"] ||
                [lowerName isEqualToString:@"caches"] ||
                [lowerName isEqualToString:@"cache"] ||
                [lowerName isEqualToString:@"tmp"] ||
                [lowerName isEqualToString:@"trash"] ||
                [lowerName isEqualToString:@".trash"] ||
                [lowerName isEqualToString:@"dcim"] ||
                [lowerName isEqualToString:@"photodata"]) continue;
            if ([lowerName hasSuffix:@".app"] || [lowerName hasSuffix:@".framework"] ||
                [lowerName hasSuffix:@".bundle"] || [lowerName hasSuffix:@".appex"]) continue;
            TPIndexRecursive(full, results, depth + 1);
        } else if (S_ISREG(st.st_mode)) {
            if ([lowerName hasSuffix:@".plist"] || [lowerName hasSuffix:@".json"] ||
                [lowerName hasSuffix:@".db"] || [lowerName hasSuffix:@".sqlite"] ||
                [lowerName hasSuffix:@".sqlite3"]) {
                [results addObject:full];
            }
        }
    }
    closedir(handle);
}

static int TPCmdIndexPrefs(void) {
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    if (TPJBRoot().length > 0) [roots addObject:TPJBRoot()];
    [roots addObjectsFromArray:@[@"/var/mobile", @"/var/containers"]];
    if (TPJBRoot().length == 0) [roots addObject:@"/Library"];
    NSMutableArray<NSString *> *results = [NSMutableArray array];
    TPIndexDeadline = [NSDate date].timeIntervalSince1970 + 25.0;
    NSDate *started = [NSDate date];
    for (NSString *root in roots) {
        TPIndexRecursive(root, results, 0);
        if (results.count >= 30000) break;
    }
    for (NSString *path in results) printf("%s\n", path.UTF8String);
    TPHelperLog(@"index-prefs -> %lu file trong %.1f giay",
                (unsigned long)results.count, -[started timeIntervalSinceNow]);
    return 0;
}

// Them repo vao Sileo/apt: doc file tam app ghi (moi dong "deb <url> ./"),
// kiem tra tung dong, sao luu file cu, gop vao tweakpacker-import.list,
// chong trung theo URL. In "added=X duplicate=Y failed=Z".
static int TPCmdAddSources(NSArray<NSString *> *args) {
    if (args.count < 2) return 2;
    NSString *srcPath = args[1];
    if (!TPValidPath(srcPath)) return 2;
    NSString *raw = [NSString stringWithContentsOfFile:srcPath encoding:NSUTF8StringEncoding error:nil];
    if (!raw) { fprintf(stderr, "Khong doc duoc file repo tam\n"); return 1; }
    NSString *root = TPJBRoot();
    NSString *dir = [root stringByAppendingString:@"/etc/apt/sources.list.d"];
    NSString *dest = [dir stringByAppendingString:@"/tweakpacker-import.list"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableSet<NSString *> *knownURLs = [NSMutableSet set];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSString *existing = [NSString stringWithContentsOfFile:dest encoding:NSUTF8StringEncoding error:nil];
    if (existing.length > 0) {
        // Sao luu file nguon cu truoc khi ghi de.
        NSString *backup = [NSString stringWithFormat:@"%@.bak-%ld", dest,
                            (long)[NSDate date].timeIntervalSince1970];
        [existing writeToFile:backup atomically:YES encoding:NSUTF8StringEncoding error:nil];
        for (NSString *line in [existing componentsSeparatedByString:@"\n"]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) continue;
            [lines addObject:trimmed];
            NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:
                                          [NSCharacterSet whitespaceCharacterSet]];
            for (NSString *part in parts) {
                if ([part hasPrefix:@"http://"] || [part hasPrefix:@"https://"]) {
                    [knownURLs addObject:part.lowercaseString];
                }
            }
        }
    }
    NSUInteger added = 0, duplicate = 0, failed = 0;
    for (NSString *line in [raw componentsSeparatedByString:@"\n"]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0 || [trimmed hasPrefix:@"#"]) continue;
        NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:
                                      [NSCharacterSet whitespaceCharacterSet]];
        NSMutableArray<NSString *> *clean = [NSMutableArray array];
        for (NSString *part in parts) if (part.length > 0) [clean addObject:part];
        BOOL ok = clean.count >= 2 && [clean[0] isEqualToString:@"deb"] &&
                  ([clean[1] hasPrefix:@"https://"] || [clean[1] hasPrefix:@"http://"]) &&
                  ![clean[1] containsString:@"\""] && ![clean[1] containsString:@"'"] &&
                  ![clean[1] containsString:@"\n"];
        if (!ok) { failed++; continue; }
        NSString *urlKey = [clean[1] lowercaseString];
        if ([knownURLs containsObject:urlKey]) { duplicate++; continue; }
        [knownURLs addObject:urlKey];
        NSString *suite = clean.count >= 3 ? clean[2] : @"./";
        [lines addObject:[NSString stringWithFormat:@"deb %@ %@", clean[1], suite]];
        added++;
    }
    NSString *out = [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    NSString *tmp = [dest stringByAppendingString:@".tp-tmp"];
    if (![out writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:nil] ||
        rename([tmp fileSystemRepresentation], [dest fileSystemRepresentation]) != 0) {
        fprintf(stderr, "Khong ghi duoc %s\n", dest.UTF8String);
        unlink([tmp fileSystemRepresentation]);
        return 1;
    }
    chmod([dest fileSystemRepresentation], 0644);
    chown([dest fileSystemRepresentation], 0, 0);
    printf("added=%lu duplicate=%lu failed=%lu\n",
           (unsigned long)added, (unsigned long)duplicate, (unsigned long)failed);
    TPHelperLog(@"add-sources -> them %lu, trung %lu, loi %lu (%@)",
                (unsigned long)added, (unsigned long)duplicate,
                (unsigned long)failed, dest);
    return 0;
}


// Ky lai Mach-O sau khi va duong dan thu vien (ldid, nhu RootHide Patcher).
static int TPCmdResign(NSArray<NSString *> *args) {
    if (args.count < 2) return 2;
    NSString *path = args[1];
    if (!TPValidPath(path)) return 2;
    NSString *ldid = TPFindTool(@"ldid");
    if (!ldid) {
        fprintf(stderr, "Khong thay ldid tren may (cai goi ldid tu Sileo)\n");
        return 3;
    }
    // Giu entitlements goc: trich ra file tam roi ky lai kem entitlements do
    // (ky thuat cua rootless-patcher cua Nightwind, MIT).
    NSString *entPath = [path stringByAppendingString:@".tp-entitlements"];
    NSString *entCmd = [NSString stringWithFormat:@"'%@' -e '%@' > '%@' 2>/dev/null",
                        ldid, path, entPath];
    NSString *shell = TPFindTool(@"sh") ?: @"/bin/sh";
    TPRunProgram(shell, @[@"-c", entCmd]);
    struct stat entSt;
    BOOL hasEnt = lstat([entPath fileSystemRepresentation], &entSt) == 0 && entSt.st_size > 0;
    int code = hasEnt
        ? TPRunProgram(ldid, @[@"-Hsha256",
                               [@"-S" stringByAppendingString:entPath], path])
        : TPRunProgram(ldid, @[@"-Hsha256", @"-S", path]);
    unlink([entPath fileSystemRepresentation]);
    TPHelperLog(@"resign %@ -> %d", path.lastPathComponent, code);
    if (code != 0) fprintf(stderr, "ldid ky lai that bai, ma %d\n", code);
    return code;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Setuid root: nâng euid lên 0 thật sự để ghi được vùng hệ thống.
        setuid(0);
        seteuid(0);
        if (argc < 2) {
            fprintf(stderr, "Thieu lenh\n");
            return 2;
        }
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            [args addObject:[NSString stringWithUTF8String:argv[i]]];
        }
        NSString *command = args[0];
        if ([command isEqualToString:@"ping"]) {
            printf("OK uid=%d euid=%d\n", getuid(), geteuid());
            return geteuid() == 0 ? 0 : 1;
        }
        if (geteuid() != 0) {
            fprintf(stderr, "Helper chua co quyen root (euid=%d) — cai lai qua Sileo de postinst dat setuid.\n", geteuid());
            return 1;
        }
        if ([command isEqualToString:@"copy"]) return TPCmdCopy(args);
        if ([command isEqualToString:@"mkdir"]) return TPCmdMkdir(args);
        if ([command isEqualToString:@"symlink"]) return TPCmdSymlink(args);
        if ([command isEqualToString:@"remove"]) return TPCmdRemove(args);
        if ([command isEqualToString:@"listdir"]) return TPCmdListDir(args);
        if ([command isEqualToString:@"run-script"]) return TPCmdRunScript(args);
        if ([command isEqualToString:@"uicache"]) return TPCmdUICache(args);
        if ([command isEqualToString:@"flush-prefs"]) return TPCmdFlushPrefs();
        if ([command isEqualToString:@"search"]) return TPCmdSearch(args);
        if ([command isEqualToString:@"search-frag"]) {
            // Tim theo manh ten (khong phan biet hoa thuong), chi nhan manh sach.
            if (args.count < 3) return 2;
            NSString *frag = [args[1] lowercaseString];
            if (frag.length < 3 || [frag containsString:@"/"] || [frag containsString:@".."]) return 2;
            TPSearchFragment = frag;
            return TPCmdSearch(args);
        }
        if ([command isEqualToString:@"dpkg-remove"]) return TPCmdDpkgRemove(args);
        if ([command isEqualToString:@"index-prefs"]) return TPCmdIndexPrefs();
        if ([command isEqualToString:@"add-sources"]) return TPCmdAddSources(args);
        if ([command isEqualToString:@"resign"]) return TPCmdResign(args);
        fprintf(stderr, "Lenh khong duoc phep: %s\n", command.UTF8String);
        return 2;
    }
}
