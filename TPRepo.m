#import "TPRepo.h"
#import "TPDpkg.h"
#import "TPHelperClient.h"
#import "TPArchive.h"
#import "TPTheme.h"
#import "TPLog.h"

@implementation TPRepo

+ (NSString *)normalizedURL:(NSString *)url {
    NSString *clean = [(url ?: @"") stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    while ([clean hasSuffix:@"/"]) clean = [clean substringToIndex:clean.length - 1];
    return clean;
}

+ (BOOL)includeInBackupZip {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:@"TPIncludeRepoInBackup"] == nil) return YES;
    return [defaults boolForKey:@"TPIncludeRepoInBackup"];
}

+ (NSMutableSet<NSString *> *)excludedRepoURLs {
    NSArray<NSString *> *saved =
        [[NSUserDefaults standardUserDefaults] arrayForKey:@"TPExcludedRepoURLs"];
    return [NSMutableSet setWithArray:saved ?: @[]];
}

+ (void)saveExcludedRepoURLs:(NSSet<NSString *> *)excluded {
    [[NSUserDefaults standardUserDefaults] setObject:[excluded allObjects]
                                              forKey:@"TPExcludedRepoURLs"];
}

+ (BOOL)isRepoSelected:(NSDictionary<NSString *, NSString *> *)repo {
    return ![[self excludedRepoURLs] containsObject:[self normalizedURL:repo[@"url"]]];
}

+ (void)setRepo:(NSDictionary<NSString *, NSString *> *)repo selected:(BOOL)selected {
    NSMutableSet<NSString *> *excluded = [self excludedRepoURLs];
    NSString *key = [self normalizedURL:repo[@"url"]];
    if (selected) [excluded removeObject:key]; else [excluded addObject:key];
    [self saveExcludedRepoURLs:excluded];
}

+ (void)selectAllRepos {
    [self saveExcludedRepoURLs:[NSSet set]];
    TPLog(@"Repo: chon tat ca");
}

+ (void)deselectAllRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    NSMutableSet<NSString *> *excluded = [NSMutableSet set];
    for (NSDictionary *repo in repos) [excluded addObject:[self normalizedURL:repo[@"url"]]];
    [self saveExcludedRepoURLs:excluded];
    TPLog(@"Repo: bo chon tat ca (%lu repo)", (unsigned long)repos.count);
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)selectedReposFrom:
    (NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    NSMutableArray *selected = [NSMutableArray array];
    for (NSDictionary *repo in repos ?: @[]) {
        if ([self isRepoSelected:repo]) [selected addObject:repo];
    }
    return [selected copy];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)selectedCurrentRepos {
    return [self selectedReposFrom:[self currentRepos]];
}

+ (void)setIncludeInBackupZip:(BOOL)include {
    [[NSUserDefaults standardUserDefaults] setBool:include forKey:@"TPIncludeRepoInBackup"];
    TPLog(@"Kem file repo vao zip backup: %@", include ? @"BAT" : @"TAT");
}

+ (NSString *)readTextFileAtPath:(NSString *)path {
    // File nguon tuy chon khong ton tai thi im lang, khong goi helper
    // (1.2.5 spam log loi listdir/copy cho /etc/apt/... khong co).
    if (![TPDpkg pathExistsAt:path]) return nil;
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding error:nil];
    if (text) return text;
    // App khong doc truc tiep duoc thi nho helper root chep ra thu muc tam.
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tp-repo-%@", path.lastPathComponent]];
    NSString *error = nil;
    if ([TPHelperClient copyFileAtPath:path toPath:tmp mode:0644 uid:501 gid:501 error:&error]) {
        text = [NSString stringWithContentsOfFile:tmp encoding:NSUTF8StringEncoding error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    }
    return text;
}

+ (NSString *)nameForURL:(NSString *)url {
    NSURL *parsed = [NSURL URLWithString:url];
    return parsed.host.length > 0 ? parsed.host : url;
}

+ (void)addRepoName:(NSString *)name
                url:(NSString *)url
               into:(NSMutableArray<NSDictionary<NSString *, NSString *> *> *)repos
               seen:(NSMutableSet<NSString *> *)seen {
    [self addRepoName:name url:url raw:nil into:repos seen:seen];
}

+ (void)addRepoName:(NSString *)name
                url:(NSString *)url
                raw:(NSString *)raw
               into:(NSMutableArray<NSDictionary<NSString *, NSString *> *> *)repos
               seen:(NSMutableSet<NSString *> *)seen {
    NSString *clean = [(url ?: @"") stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![clean hasPrefix:@"https://"] && ![clean hasPrefix:@"http://"]) return;
    NSURL *parsedURL = [NSURL URLWithString:clean];
    NSString *host = parsedURL.host.lowercaseString ?: @"";
    if (host.length == 0 || (![host containsString:@"."] &&
        ![host isEqualToString:@"localhost"])) return;
    NSString *urlPath = parsedURL.path.lowercaseString ?: @"";
    if ([urlPath hasSuffix:@".deb"] || [urlPath hasSuffix:@"/packages"] ||
        [urlPath hasSuffix:@"/packages.gz"] || [urlPath hasSuffix:@"/release"]) return;
    NSString *key = [self normalizedURL:clean];
    if ([seen containsObject:key]) return;
    [seen addObject:key];
    NSString *cleanName = [(name ?: @"") stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanName.length == 0) cleanName = [self nameForURL:clean];
    [repos addObject:raw.length > 0 ? @{ @"name": cleanName, @"url": clean, @"raw": raw } : @{ @"name": cleanName, @"url": clean }];
}

+ (void)parseListText:(NSString *)text
                 into:(NSMutableArray<NSDictionary<NSString *, NSString *> *> *)repos
                 seen:(NSMutableSet<NSString *> *)seen {
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0 || [trimmed hasPrefix:@"#"]) continue;
        NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:
                                      [NSCharacterSet whitespaceCharacterSet]];
        NSMutableArray<NSString *> *clean = [NSMutableArray array];
        for (NSString *part in parts) if (part.length > 0) [clean addObject:part];
        if (clean.count < 3 ||
            (![clean[0] isEqualToString:@"deb"] && ![clean[0] isEqualToString:@"deb-src"])) continue;
        NSUInteger urlIndex = 1;
        if ([clean[1] hasPrefix:@"["]) {
            // deb [arch=...] https://... suite
            while (urlIndex < clean.count && ![clean[urlIndex] hasPrefix:@"http"]) urlIndex++;
        }
        if (urlIndex >= clean.count) continue;
        [self addRepoName:nil url:clean[urlIndex] raw:trimmed into:repos seen:seen];
    }
}

+ (void)parseSourcesText:(NSString *)text
                    into:(NSMutableArray<NSDictionary<NSString *, NSString *> *> *)repos
                    seen:(NSMutableSet<NSString *> *)seen {
    // Dinh dang deb822 cua Sileo: cac khoi cach nhau dong trong,
    // moi khoi co URIs: https://... va co the co Name:.
    for (NSString *block in [text componentsSeparatedByString:@"\n\n"]) {
        NSString *name = nil;
        BOOL typesOK = NO;
        NSMutableArray<NSString *> *urls = [NSMutableArray array];
        for (NSString *line in [block componentsSeparatedByString:@"\n"]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([trimmed hasPrefix:@"URIs:"]) {
                NSString *rest = [[trimmed substringFromIndex:5] stringByTrimmingCharactersInSet:
                                  [NSCharacterSet whitespaceCharacterSet]];
                for (NSString *part in [rest componentsSeparatedByCharactersInSet:
                                        [NSCharacterSet whitespaceCharacterSet]]) {
                    if (part.length > 0) [urls addObject:part];
                }
            } else if ([trimmed hasPrefix:@"Types:"]) {
                NSString *types = [trimmed substringFromIndex:6].lowercaseString;
                if ([types containsString:@"deb"]) typesOK = YES;
            } else if ([trimmed hasPrefix:@"Name:"]) {
                name = [[trimmed substringFromIndex:5] stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceCharacterSet]];
            }
        }
        if (!typesOK) continue; // stanza khong khai Types: deb -> khong phai nguon
        for (NSString *url in urls) {
            [self addRepoName:name url:url raw:[block stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] into:repos seen:seen];
        }
    }
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)currentRepos {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *repos = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *prefix = [TPDpkg jbPrefix];
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    [dirs addObject:[prefix stringByAppendingString:@"/etc/apt/sources.list.d"]];
    if (prefix.length > 0) [dirs addObject:@"/etc/apt/sources.list.d"];
    NSUInteger filesRead = 0;
    for (NSString *dir in dirs) {
        if (![TPDpkg pathExistsAt:dir]) continue; // tuy chon, im lang
        for (NSString *file in [[NSFileManager defaultManager]
                                 contentsOfDirectoryAtPath:dir error:nil] ?: @[]) {
            NSString *lower = file.lowercaseString;
            if (![lower hasSuffix:@".list"] && ![lower hasSuffix:@".sources"]) continue;
            NSString *text = [self readTextFileAtPath:
                              [dir stringByAppendingPathComponent:file]];
            if (text.length == 0) continue;
            filesRead++;
            NSUInteger before = repos.count;
            if ([lower hasSuffix:@".sources"]) {
                [self parseSourcesText:text into:repos seen:seen];
            } else {
                [self parseListText:text into:repos seen:seen];
            }
            TPLog(@"Repo: doc %@ -> +%lu repo (tong %lu)", file,
                  (unsigned long)(repos.count - before), (unsigned long)repos.count);
        }
    }
    NSString *singlePath = [prefix stringByAppendingString:@"/etc/apt/sources.list"];
    if ([TPDpkg pathExistsAt:singlePath]) {
        NSString *single = [self readTextFileAtPath:singlePath];
        if (single.length > 0) {
            filesRead++;
            NSUInteger before = repos.count;
            [self parseListText:single into:repos seen:seen];
            TPLog(@"Repo: doc sources.list -> +%lu repo (tong %lu)",
                  (unsigned long)(repos.count - before), (unsigned long)repos.count);
        }
    }
    // 1.2.8: bo tran 100 repo. Anh xac nhan may that co khoang 257 repo
    // Sileo. Van kiem tra dinh dang nghiem ngat tung dong/stanza o tren,
    // chi bo gioi han so luong. Log tung file + tong de doi chieu.
    [repos sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    if (repos.count == 0) {
        TPLog(@"Repo: khong tim thay file nguon Sileo nao doc duoc (jbroot '%@', %lu file da doc) — khong kem repo vao zip",
              prefix, (unsigned long)filesRead);
    } else {
        TPLog(@"Repo Sileo tren may: %lu repo tu %lu file nguon (jbroot '%@')",
              (unsigned long)repos.count, (unsigned long)filesRead, prefix);
    }
    return [repos copy];
}

+ (NSString *)exportTextForRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    NSMutableString *text = [NSMutableString string];
    [text appendString:@"# TweakPacker — danh sách repo Sileo\n"];
    [text appendFormat:@"# Xuất lúc %@ · %lu repo\n",
     [NSDate date], (unsigned long)repos.count];
    [text appendString:@"# Mỗi dòng: Tên repo | địa chỉ repo\n"];
    for (NSDictionary *repo in repos) {
        if ([repo[@"raw"] length] > 0) [text appendFormat:@"%@\n", repo[@"raw"]];
        else [text appendFormat:@"%@ | %@\n", repo[@"name"] ?: @"", repo[@"url"] ?: @""];
    }
    return [text copy];
}

+ (NSData *)jsonDataForRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    NSDictionary *payload = @{
        @"app": @"TweakPacker",
        @"appVersion": @"1.2.16",
        @"date": @([[NSDate date] timeIntervalSince1970]),
        @"repos": repos ?: @[],
    };
    return [NSJSONSerialization dataWithJSONObject:payload
                                           options:NSJSONWritingPrettyPrinted error:nil];
}

+ (BOOL)exportRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos
             toPath:(NSString *)path
              error:(NSString **)errorMessage {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent
  withIntermediateDirectories:YES attributes:nil error:nil];
    if ([path.lowercaseString hasSuffix:@".zip"]) {
        NSString *staging = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"tp-repos-%ld",
                              (long)[NSDate date].timeIntervalSince1970]];
        [fm createDirectoryAtPath:staging withIntermediateDirectories:YES
                       attributes:nil error:nil];
        [[self jsonDataForRepos:repos]
            writeToFile:[staging stringByAppendingPathComponent:@"repos.json"] atomically:YES];
        [[self exportTextForRepos:repos]
            writeToFile:[staging stringByAppendingPathComponent:@"repos.txt"]
             atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSDictionary *manifest = @{
            @"app": @"TweakPacker", @"appVersion": @"1.2.16",
            @"kind": @"sileo-repos", @"count": @(repos.count),
            @"date": @([[NSDate date] timeIntervalSince1970]),
        };
        [[NSJSONSerialization dataWithJSONObject:manifest
                                         options:NSJSONWritingPrettyPrinted error:nil]
            writeToFile:[staging stringByAppendingPathComponent:@"manifest.json"] atomically:YES];
        BOOL ok = [TPArchive zipDirectoryAtPath:staging toPath:path
                                       password:nil error:errorMessage];
        [fm removeItemAtPath:staging error:nil];
        // Chi bao thanh cong khi file zip that su nam tren dia va khong rong:
        // noi goi se chia se dung file nay, bao ok ma file thieu thi bang
        // chia se hong ma khong ro ly do.
        BOOL isDirectory = NO;
        unsigned long long size = [[fm attributesOfItemAtPath:path error:nil] fileSize];
        ok = ok && [fm fileExistsAtPath:path isDirectory:&isDirectory] &&
             !isDirectory && size > 0;
        if (ok) {
            TPLog(@"Da xuat %lu repo ra zip %@", (unsigned long)repos.count, path);
        } else if (errorMessage && !*errorMessage) {
            *errorMessage = [NSString stringWithFormat:
                @"Không tạo được file zip repo tại:\n%@", path];
        }
        return ok;
    }
    BOOL ok = [[self exportTextForRepos:repos] writeToFile:path atomically:YES
                                                  encoding:NSUTF8StringEncoding error:nil];
    BOOL isDirectory = NO;
    ok = ok && [fm fileExistsAtPath:path isDirectory:&isDirectory] && !isDirectory;
    if (!ok && errorMessage) {
        *errorMessage = [NSString stringWithFormat:
            @"Không ghi được file danh sách repo tại:\n%@", path];
    }
    if (ok) TPLog(@"Da xuat %lu repo ra txt %@", (unsigned long)repos.count, path);
    return ok;
}

+ (void)writeRepoFilesIntoDirectory:(NSString *)directory {
    if (![self includeInBackupZip]) return;
    NSArray<NSDictionary<NSString *, NSString *> *> *repos = [self selectedCurrentRepos];
    if (repos.count == 0) {
        TPLog(@"Khong co repo nao duoc tick de kem vao zip backup");
        return;
    }
    [[self exportTextForRepos:repos]
        writeToFile:[directory stringByAppendingPathComponent:@"repos.txt"]
         atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [[self jsonDataForRepos:repos]
        writeToFile:[directory stringByAppendingPathComponent:@"repos.json"] atomically:YES];
    TPLog(@"Da kem %lu repo (repos.txt + repos.json) vao dot backup %@",
          (unsigned long)repos.count, directory.lastPathComponent);
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)reposFromText:(NSString *)text {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *repos = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0 || [trimmed hasPrefix:@"#"]) continue;
        // Dang apt list: deb https://... ./
        if ([trimmed hasPrefix:@"deb "]) {
            [self parseListText:trimmed into:repos seen:seen];
            continue;
        }
        NSRange http = [trimmed rangeOfString:@"http"];
        if (http.location == NSNotFound) continue;
        NSString *url = [[trimmed substringFromIndex:http.location]
                         componentsSeparatedByCharactersInSet:
                         [NSCharacterSet whitespaceCharacterSet]].firstObject;
        NSString *name = nil;
        if (http.location > 0) {
            name = [[trimmed substringToIndex:http.location]
                    stringByTrimmingCharactersInSet:
                    [NSCharacterSet characterSetWithCharactersInString:@" \t|"]];
        }
        [self addRepoName:name url:url raw:[block stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] into:repos seen:seen];
    }
    return [repos copy];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)reposFromJSONData:(NSData *)data {
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSArray *list = nil;
    if ([parsed isKindOfClass:[NSDictionary class]]) list = parsed[@"repos"];
    if ([parsed isKindOfClass:[NSArray class]]) list = parsed;
    if (![list isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *repos = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id entry in list) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        [self addRepoName:entry[@"name"] url:entry[@"url"] raw:entry[@"raw"] into:repos seen:seen];
    }
    return [repos copy];
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)reposFromFileAtPath:(NSString *)path {
    NSString *lower = path.lowercaseString;
    if ([lower hasSuffix:@".zip"]) {
        for (NSDictionary *entry in [TPArchive zipEntriesAtPath:path] ?: @[]) {
            NSString *name = entry[@"name"];
            if ([name.lastPathComponent isEqualToString:@"repos.json"]) {
                NSData *data = [TPArchive zipDataForEntry:name atPath:path password:nil];
                NSArray *repos = [self reposFromJSONData:data];
                if (repos.count > 0) return repos;
            }
        }
        for (NSDictionary *entry in [TPArchive zipEntriesAtPath:path] ?: @[]) {
            NSString *name = entry[@"name"];
            if ([name.lastPathComponent isEqualToString:@"repos.txt"]) {
                NSData *data = [TPArchive zipDataForEntry:name atPath:path password:nil];
                NSString *text = data ? [[NSString alloc] initWithData:data
                                                              encoding:NSUTF8StringEncoding] : nil;
                if (text) return [self reposFromText:text];
            }
        }
        return @[];
    }
    if ([lower hasSuffix:@".json"]) {
        return [self reposFromJSONData:[NSData dataWithContentsOfFile:path]];
    }
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding error:nil];
    return text ? [self reposFromText:text] : @[];
}

+ (NSDictionary *)addRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    NSMutableSet<NSString *> *existing = [NSMutableSet set];
    for (NSDictionary *repo in [self currentRepos]) {
        [existing addObject:[self normalizedURL:repo[@"url"]]];
    }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSUInteger duplicate = 0;
    for (NSDictionary *repo in repos) {
        NSString *url = repo[@"url"] ?: @"";
        if ([existing containsObject:[self normalizedURL:url]]) {
            duplicate++;
            continue;
        }
        NSString *raw = repo[@"raw"] ?: @"";
        [lines addObject:([raw hasPrefix:@"deb "] || [raw containsString:@"URIs:"]) ? raw : [NSString stringWithFormat:@"deb %@ ./", url]];
    }
    if (lines.count == 0) {
        return @{ @"added": @0, @"duplicate": @(duplicate), @"failed": @0,
                  @"detail": @"Không có repo mới nào để thêm." };
    }
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tp-add-repos-%ld.list",
                      (long)[NSDate date].timeIntervalSince1970]];
    NSString *body = [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    if (![body writeToFile:tmp atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        return @{ @"added": @0, @"duplicate": @(duplicate), @"failed": @(lines.count),
                  @"detail": @"Không ghi được file tạm để thêm repo." };
    }
    NSString *output = nil;
    BOOL ok = [TPHelperClient installSourcesFromFile:tmp output:&output];
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    if (!ok) {
        TPLog(@"Them repo that bai: %@", output ?: @"");
        return @{ @"added": @0, @"duplicate": @(duplicate), @"failed": @(lines.count),
                  @"detail": [NSString stringWithFormat:
                      @"Helper root không ghi được file nguồn (%@). Kiểm tra helper trong Cài đặt, hoặc thêm tay từng repo trong Sileo.",
                      output.length > 0 ? output : @"lỗi không rõ"] };
    }
    NSUInteger added = lines.count;
    NSUInteger failed = 0;
    // Helper in "added=X duplicate=Y failed=Z" — lay so that neu doc duoc.
    for (NSString *token in [output componentsSeparatedByCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        if ([token hasPrefix:@"added="]) added = (NSUInteger)[[token substringFromIndex:6] integerValue];
        if ([token hasPrefix:@"failed="]) failed = (NSUInteger)[[token substringFromIndex:7] integerValue];
        if ([token hasPrefix:@"duplicate="]) {
            duplicate += (NSUInteger)[[token substringFromIndex:10] integerValue];
        }
    }
    TPLog(@"Them repo xong: them %lu, trung %lu, loi %lu",
          (unsigned long)added, (unsigned long)duplicate, (unsigned long)failed);
    return @{ @"added": @(added), @"duplicate": @(duplicate), @"failed": @(failed),
              @"detail": @"Mở Sileo làm mới nguồn để thấy repo mới." };
}

@end

#pragma mark - Màn nhập repo

@interface TPRepoImportViewController ()
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *repos;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *selected;
@property (nonatomic, strong) NSSet<NSString *> *existingURLs;
@property (nonatomic, assign) BOOL expanded;
- (BOOL)isDuplicateAtIndex:(NSUInteger)index;
- (void)buildHeaderAndFooter;
- (void)selectAllTapped;
- (void)selectNoneTapped;
- (void)addTapped;
@end

@implementation TPRepoImportViewController

- (instancetype)initWithRepos:(NSArray<NSDictionary<NSString *, NSString *> *> *)repos {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _repos = [repos copy];
        _selected = [NSMutableSet set];
        NSMutableSet<NSString *> *existing = [NSMutableSet set];
        for (NSDictionary *repo in [TPRepo currentRepos]) {
            [existing addObject:[TPRepo normalizedURL:repo[@"url"]]];
        }
        _existingURLs = [existing copy];
        for (NSUInteger i = 0; i < _repos.count; i++) {
            if (![self isDuplicateAtIndex:i]) [_selected addObject:@(i)];
        }
        self.title = @"Nhập repo";
    }
    return self;
}

- (BOOL)isDuplicateAtIndex:(NSUInteger)index {
    if (index >= self.repos.count) return NO;
    return [self.existingURLs containsObject:
            [TPRepo normalizedURL:self.repos[index][@"url"]]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildHeaderAndFooter];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self tp_installBackButtonIfNeeded];
    [TPTheme applyToTableView:self.tableView];
}

- (void)buildHeaderAndFooter {
    CGFloat width = self.view.bounds.size.width;
    NSUInteger duplicates = 0;
    for (NSUInteger i = 0; i < self.repos.count; i++) {
        if ([self isDuplicateAtIndex:i]) duplicates++;
    }
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 86)];
    UILabel *summary = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, width - 32, 34)];
    summary.numberOfLines = 2;
    summary.textAlignment = NSTextAlignmentCenter;
    summary.font = [UIFont systemFontOfSize:13];
    summary.textColor = [UIColor secondaryLabelColor];
    summary.text = [NSString stringWithFormat:
        @"%lu repo trong file · đã chọn %lu · đã có sẵn %lu",
        (unsigned long)self.repos.count, (unsigned long)self.selected.count,
        (unsigned long)duplicates];
    [header addSubview:summary];
    UIButton *selectAll = [UIButton buttonWithType:UIButtonTypeSystem];
    [selectAll setTitle:@"☑ Chọn tất cả" forState:UIControlStateNormal];
    selectAll.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    selectAll.frame = CGRectMake(16, 44, 150, 36);
    selectAll.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [selectAll addTarget:self action:@selector(selectAllTapped)
        forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:selectAll];
    UIButton *selectNone = [UIButton buttonWithType:UIButtonTypeSystem];
    [selectNone setTitle:@"Bỏ chọn tất cả" forState:UIControlStateNormal];
    selectNone.titleLabel.font = [UIFont systemFontOfSize:15];
    selectNone.frame = CGRectMake(width - 166, 44, 150, 36);
    selectNone.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [selectNone addTarget:self action:@selector(selectNoneTapped)
         forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:selectNone];
    self.tableView.tableHeaderView = header;

    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 92)];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    NSUInteger selected = self.selected.count;
    [button setTitle:selected > 0
        ? [NSString stringWithFormat:@"Thêm %lu repo vào Sileo", (unsigned long)selected]
        : @"Tick chọn repo rồi bấm Thêm" forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    button.backgroundColor = selected > 0
        ? [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0]
        : [UIColor systemGray3Color];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.layer.cornerRadius = 16;
    button.frame = CGRectMake(16, 10, width - 32, 52);
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [button addTarget:self action:@selector(addTapped)
     forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:button];
    UILabel *note = [[UILabel alloc] initWithFrame:CGRectMake(16, 66, width - 32, 20)];
    note.text = @"File nguồn cũ được sao lưu trước khi thêm · repo trùng tự bỏ qua";
    note.font = [UIFont systemFontOfSize:12];
    note.textAlignment = NSTextAlignmentCenter;
    note.textColor = [UIColor secondaryLabelColor];
    [footer addSubview:note];
    self.tableView.tableFooterView = footer;
}

- (void)selectAllTapped {
    for (NSUInteger i = 0; i < self.repos.count; i++) {
        if (![self isDuplicateAtIndex:i]) [self.selected addObject:@(i)];
    }
    [self buildHeaderAndFooter];
    [self.tableView reloadData];
}

- (void)selectNoneTapped {
    [self.selected removeAllObjects];
    [self buildHeaderAndFooter];
    [self.tableView reloadData];
}

- (void)addTapped {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *chosen = [NSMutableArray array];
    for (NSNumber *index in self.selected) {
        if (index.unsignedIntegerValue < self.repos.count) {
            [chosen addObject:self.repos[index.unsignedIntegerValue]];
        }
    }
    if (chosen.count == 0) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *report = [TPRepo addRepos:[chosen copy]];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *message = [NSString stringWithFormat:
                @"Thêm được: %@ repo\nĐã có sẵn (trùng): %@\nLỗi: %@\n%@",
                report[@"added"], report[@"duplicate"], report[@"failed"],
                report[@"detail"] ?: @""];
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Nhập repo xong" message:message
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                    [self.navigationController popViewControllerAnimated:YES];
                }]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSUInteger count = self.repos.count;
    if (count <= 5) return (NSInteger)count;
    return self.expanded ? (NSInteger)count + 1 : 6;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"Repo trong file • %lu", (unsigned long)self.repos.count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuseID = @"RepoImportCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:reuseID];
    }
    for (UIView *sub in [cell.contentView.subviews copy]) {
        if (sub.tag == 777) [sub removeFromSuperview];
    }
    cell.alpha = 1.0;
    cell.indentationLevel = 0;
    NSUInteger count = self.repos.count;
    if (count > 5 && indexPath.row == (self.expanded ? (NSInteger)count : 5)) {
        cell.textLabel.text = self.expanded
            ? @"Thu gọn danh sách ▲"
            : [NSString stringWithFormat:@"Còn %lu repo nữa ở dưới — bấm để xổ xuống xem ▼",
               (unsigned long)(count - 5)];
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.detailTextLabel.text = nil;
        cell.accessoryView = nil;
        return cell;
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) {
        cell.textLabel.text = nil;
        cell.detailTextLabel.text = nil;
        cell.accessoryView = nil;
        return cell;
    }
    NSUInteger index = (NSUInteger)indexPath.row;
    NSDictionary *repo = self.repos[index];
    BOOL duplicate = [self isDuplicateAtIndex:index];
    BOOL selected = [self.selected containsObject:@(index)];
    UIButton *tick = [UIButton buttonWithType:UIButtonTypeCustom];
    tick.tag = 777;
    tick.frame = CGRectMake(14, 14, 30, 30);
    tick.layer.cornerRadius = 9;
    tick.layer.borderWidth = 2;
    UIColor *green = [UIColor colorWithRed:0.04 green:0.62 blue:0.35 alpha:1.0];
    tick.backgroundColor = selected && !duplicate ? green : [UIColor clearColor];
    tick.layer.borderColor = (selected && !duplicate ? green
                              : [UIColor systemGray2Color]).CGColor;
    [tick setTitle:selected && !duplicate ? @"✓" : @"" forState:UIControlStateNormal];
    [tick setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    tick.titleLabel.font = [UIFont boldSystemFontOfSize:19];
    tick.userInteractionEnabled = NO;
    [cell.contentView addSubview:tick];
    cell.indentationLevel = 3;
    cell.indentationWidth = 16;
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.text = repo[@"name"];
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.text = duplicate
        ? [NSString stringWithFormat:@"%@ · đã có sẵn", repo[@"url"]]
        : [NSString stringWithFormat:@"%@ · chưa có trên máy này", repo[@"url"]];
    cell.accessoryView = nil;
    if (duplicate) cell.alpha = 0.5;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSUInteger count = self.repos.count;
    if (count > 5 && indexPath.row == (self.expanded ? (NSInteger)count : 5)) {
        self.expanded = !self.expanded;
        [tableView reloadData];
        return;
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)count) return;
    NSUInteger index = (NSUInteger)indexPath.row;
    if ([self isDuplicateAtIndex:index]) return;
    if ([self.selected containsObject:@(index)]) {
        [self.selected removeObject:@(index)];
    } else {
        [self.selected addObject:@(index)];
    }
    [self buildHeaderAndFooter];
    [tableView reloadRowsAtIndexPaths:@[indexPath]
                     withRowAnimation:UITableViewRowAnimationNone];
}

@end
