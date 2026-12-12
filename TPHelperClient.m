#import "TPHelperClient.h"
#import "TPDpkg.h"
#import "TPLog.h"
#include <sys/stat.h>
#include <spawn.h>
#include <signal.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <fcntl.h>
#include <sys/wait.h>

extern char **environ;

@implementation TPHelperClient

+ (NSString *)helperPath {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *prefix = [TPDpkg jbPrefix];
    if (prefix.length > 0) {
        [candidates addObject:[prefix stringByAppendingString:@"/usr/libexec/tweakpacker-helper"]];
    }
    [candidates addObject:@"/usr/libexec/tweakpacker-helper"];
    [candidates addObject:@"/var/jb/usr/libexec/tweakpacker-helper"];
    for (NSString *candidate in candidates) {
        if ([TPDpkg pathExistsAt:candidate]) return candidate;
    }
    return nil;
}

+ (BOOL)helperReady {
    NSString *path = [self helperPath];
    if (!path) return NO;
    struct stat st;
    if (stat([path fileSystemRepresentation], &st) != 0) return NO;
    return st.st_uid == 0 && (st.st_mode & S_ISUID) != 0;
}

+ (NSString *)helperStatusText {
    NSString *path = [self helperPath];
    if (!path) return @"Chưa thấy helper root — cài lại TweakPacker qua Sileo để postinst đặt helper.";
    if (![self helperReady]) {
        return [NSString stringWithFormat:@"Helper có mặt tại %@ nhưng chưa đúng quyền root/setuid — cài lại qua Sileo để sửa.", path];
    }
    return [NSString stringWithFormat:@"Helper root sẵn sàng: %@", path];
}

+ (int)runCommand:(NSArray<NSString *> *)arguments output:(NSString **)outOutput {
    return [self runCommand:arguments output:outOutput cancelFlag:NULL];
}

+ (int)runCommand:(NSArray<NSString *> *)arguments output:(NSString **)outOutput cancelFlag:(BOOL *)cancelFlag {
    NSString *helper = [self helperPath];
    if (!helper) {
        if (outOutput) *outOutput = @"Không thấy helper root trên máy.";
        return 127;
    }
    int pipeFds[2];
    if (pipe(pipeFds) != 0) return 126;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipeFds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipeFds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipeFds[0]);
    posix_spawn_file_actions_addclose(&actions, pipeFds[1]);

    NSUInteger argc = arguments.count + 1;
    char **argv = calloc(argc + 1, sizeof(char *));
    argv[0] = strdup([helper fileSystemRepresentation]);
    for (NSUInteger i = 0; i < arguments.count; i++) {
        argv[i + 1] = strdup([arguments[i] fileSystemRepresentation]);
    }
    pid_t pid = 0;
    int spawnResult = posix_spawn(&pid, [helper fileSystemRepresentation], &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(pipeFds[1]);
    for (NSUInteger i = 0; i < argc; i++) free(argv[i]);
    free(argv);
    if (spawnResult != 0) {
        close(pipeFds[0]);
        if (outOutput) *outOutput = [NSString stringWithFormat:@"Không chạy được helper (lỗi %d).", spawnResult];
        return 126;
    }
    NSMutableData *data = [NSMutableData data];
    char buffer[4096];
    // Đọc không chặn để còn kiểm tra cờ huỷ trong lúc helper chạy lâu (tìm file).
    int flags = fcntl(pipeFds[0], F_GETFL, 0);
    fcntl(pipeFds[0], F_SETFL, flags | O_NONBLOCK);
    int status = 0;
    BOOL exited = NO;
    while (!exited) {
        ssize_t n = read(pipeFds[0], buffer, sizeof(buffer));
        if (n > 0) {
            [data appendBytes:buffer length:(NSUInteger)n];
            continue;
        }
        pid_t done = waitpid(pid, &status, WNOHANG);
        if (done == pid) {
            exited = YES;
        } else {
            if (cancelFlag && *cancelFlag) {
                kill(pid, SIGKILL);
                waitpid(pid, &status, 0);
                exited = YES;
                status = -1;
            } else {
                usleep(20000);
            }
        }
    }
    // Đọc nốt phần còn lại trong ống.
    ssize_t n = 0;
    while ((n = read(pipeFds[0], buffer, sizeof(buffer))) > 0) {
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    close(pipeFds[0]);
    if (outOutput) {
        *outOutput = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    }
    if (status == -1) return 130;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 125;
}

+ (BOOL)copyFileAtPath:(NSString *)source
                toPath:(NSString *)destination
                  mode:(unsigned int)mode
                   uid:(int)uid
                   gid:(int)gid
                 error:(NSString **)errorMessage {
    NSString *output = nil;
    int code = [self runCommand:@[@"copy", source, destination,
                                  [NSString stringWithFormat:@"%u", mode],
                                  [NSString stringWithFormat:@"%d", uid],
                                  [NSString stringWithFormat:@"%d", gid]]
                         output:&output];
    if (code != 0) {
        if (errorMessage) *errorMessage = output.length > 0 ? output : @"Helper chép file thất bại.";
        TPLog(@"Helper copy loi %d: %@ -> %@ (%@)", code, source, destination, output ?: @"");
        return NO;
    }
    return YES;
}

+ (BOOL)makeDirectoryAtPath:(NSString *)path mode:(unsigned int)mode uid:(int)uid gid:(int)gid {
    return [self runCommand:@[@"mkdir", path,
                              [NSString stringWithFormat:@"%u", mode],
                              [NSString stringWithFormat:@"%d", uid],
                              [NSString stringWithFormat:@"%d", gid]]
                     output:NULL] == 0;
}

+ (BOOL)createSymlinkAtPath:(NSString *)path target:(NSString *)target {
    return [self runCommand:@[@"symlink", path, target] output:NULL] == 0;
}

+ (BOOL)removeItemAtPath:(NSString *)path {
    return [self runCommand:@[@"remove", path] output:NULL] == 0;
}

+ (NSArray<NSString *> *)listDirectoryAtPath:(NSString *)path {
    NSString *output = nil;
    int code = [self runCommand:@[@"listdir", path] output:&output];
    if (code != 0) {
        TPLog(@"Helper listdir loi %d: %@ (%@)", code, path, output ?: @"");
        return nil;
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        if (line.length > 0) [names addObject:line];
    }
    return [names copy];
}

+ (BOOL)runMaintainerScriptAtPath:(NSString *)scriptPath
                         argument:(NSString *)argument
                           output:(NSString **)outOutput {
    int code = [self runCommand:@[@"run-script", scriptPath, argument ?: @"configure"] output:outOutput];
    TPLog(@"Helper run-script %@ %@ -> ma %d", scriptPath, argument ?: @"configure", code);
    return code == 0;
}

+ (BOOL)runUICacheForAppAtPath:(NSString *)appPath {
    NSArray<NSString *> *args = appPath.length > 0 ? @[@"uicache", appPath] : @[@"uicache"];
    return [self runCommand:args output:NULL] == 0;
}

+ (BOOL)flushPrefsCache {
    return [self runCommand:@[@"flush-prefs"] output:NULL] == 0;
}

+ (NSArray<NSString *> *)searchDeviceForFragment:(NSString *)fragment
                                     maxResults:(NSUInteger)maxResults {
    NSString *output = nil;
    int code = [self runCommand:@[@"search-frag", fragment ?: @"",
                                  [NSString stringWithFormat:@"%lu", (unsigned long)maxResults]]
                         output:&output];
    if (code != 0 && code != 130) {
        TPLog(@"Helper search-frag loi %d: %@ (%@)", code, fragment, output ?: @"");
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"/"]) [paths addObject:line];
    }
    return [paths copy];
}

+ (NSArray<NSString *> *)searchDeviceForFileName:(NSString *)fileName
                                      maxResults:(NSUInteger)maxResults
                                      cancelFlag:(BOOL *)cancelFlag {
    NSString *output = nil;
    int code = [self runCommand:@[@"search", fileName,
                                  [NSString stringWithFormat:@"%lu", (unsigned long)maxResults]]
                         output:&output
                     cancelFlag:cancelFlag];
    if (code != 0 && code != 130) {
        TPLog(@"Helper search loi %d: %@ (%@)", code, fileName, output ?: @"");
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"/"]) [paths addObject:line];
    }
    return [paths copy];
}


+ (BOOL)removePackageWithID:(NSString *)packageID output:(NSString **)outOutput {
    return [self runCommand:@[@"dpkg-remove", packageID ?: @""] output:outOutput] == 0;
}


+ (NSArray<NSString *> *)prefsIndexPaths {
    NSString *output = nil;
    int code = [self runCommand:@[@"index-prefs"] output:&output];
    if (code != 0) {
        TPLog(@"Helper index-prefs loi %d (%@)", code, output ?: @"");
        return @[];
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"/"]) [paths addObject:line];
    }
    return [paths copy];
}

+ (BOOL)installSourcesFromFile:(NSString *)filePath output:(NSString **)outOutput {
    int code = [self runCommand:@[@"add-sources", filePath ?: @""] output:outOutput];
    if (code != 0) {
        TPLog(@"Helper add-sources loi %d (%@)", code, outOutput ? (*outOutput ?: @"") : @"");
    }
    return code == 0;
}


+ (BOOL)resignMachOAtPath:(NSString *)path output:(NSString **)outOutput {
    int code = [self runCommand:@[@"resign", path ?: @""] output:outOutput];
    if (code != 0) {
        TPLog(@"Helper resign loi %d: %@ (%@)", code, path,
              outOutput ? (*outOutput ?: @"") : @"");
    }
    return code == 0;
}

@end
