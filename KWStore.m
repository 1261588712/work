//
//  KWStore.m
//
//  存储说明（1.3.0 起）
//  ---------------------------------------------------------------
//  1.2.0 及以前直接 [dict writeToFile:@"/var/mobile/Library/Preferences/xxx.plist"]，
//  但微信进程带着 app 沙盒，往 Preferences 目录写会 EPERM 失败；返回值又被忽略，
//  于是规则只存在内存里 —— 当前列表能看到，重进设置页 reload 就全没了。
//
//  现在主存储走 CFPreferences（cfprefsd 代写，不受 app 沙盒限制），
//  同时在 app 沙盒内留一份副本作为兜底；旧版遗留的文件只读一次用于迁移。
//

#import "KWStore.h"
#import "KWDiag.h"
#import <CoreFoundation/CoreFoundation.h>

// 偏好域。cfprefsd 会落到 /var/mobile/Library/Preferences/com.yg.kwreply.plist
static CFStringRef KW_DOMAIN = CFSTR("com.yg.kwreply");

// 1.2.0 及以前写的位置，升级时读一次
static NSString * const KW_LEGACY_PATH = @"/var/mobile/Library/Preferences/com.yg.kwreply.plist";

// 沙盒兜底路径，一定可写
static NSString *KWBackupPath(void) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return [dir stringByAppendingPathComponent:@"com.yg.kwreply.plist"];
}

#pragma mark - plist 安全

/// 深拷贝成不可变 plist 对象。含非 plist 对象（CContact、block 之类）时返回 nil，
/// 这样坏数据会在写盘前被抓住，而不是写完才发现整个文件没了。
static NSDictionary *KWImmutableCopy(NSDictionary *d) {
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    CFPropertyListRef c = CFPropertyListCreateDeepCopy(kCFAllocatorDefault,
                                                       (__bridge CFPropertyListRef)d,
                                                       kCFPropertyListImmutable);
    return (__bridge_transfer NSDictionary *)c;
}

#pragma mark - CFPreferences 薄封装

static void KWPrefsSet(NSString *key, id value) {
    if (!key) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             KW_DOMAIN);
}

static id KWPrefsGet(NSString *key) {
    if (!key) return nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, KW_DOMAIN);
    return (__bridge_transfer id)v;
}

/// 写入并校验：同步后读回 __ts，能对上才算真的进了 cfprefsd
static BOOL KWPrefsWrite(NSDictionary *snap) {
    NSNumber *ts = @([[NSDate date] timeIntervalSince1970]);
    NSMutableDictionary *w = [snap mutableCopy];
    w[@"__ts"] = ts;

    for (NSString *k in w) {
        KWPrefsSet(k, w[k]);
    }
    Boolean sync = CFPreferencesAppSynchronize(KW_DOMAIN);

    BOOL match = NO;
    CFPropertyListRef back = CFPreferencesCopyAppValue(CFSTR("__ts"), KW_DOMAIN);
    if (back) {
        if (CFGetTypeID(back) == CFNumberGetTypeID()) {
            match = [(__bridge NSNumber *)back isEqualToNumber:ts];
        }
        CFRelease(back);
    }

    if (!sync || !match) {
        NSLog(@"[KWReply] CFPreferences 写入未生效 sync=%d match=%d",
              (int)sync, (int)match);
        return NO;
    }
    return YES;
}

#pragma mark -

@interface KWStore ()
@property (nonatomic, strong) NSMutableDictionary *root;
@property (nonatomic, strong) NSRecursiveLock *lock;
@property (nonatomic, assign, readwrite) BOOL lastSaveOK;
@end

@implementation KWStore

+ (instancetype)shared {
    static KWStore *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[KWStore alloc] init]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = [[NSRecursiveLock alloc] init];
        _root = [NSMutableDictionary dictionary];
        _lastSaveOK = YES;
        [self reload];
    }
    return self;
}

#pragma mark - 读

- (void)reload {
    [self.lock lock];

    CFPreferencesAppSynchronize(KW_DOMAIN);

    NSArray      *rules   = nil;
    NSDictionary *global  = nil;
    NSDictionary *runtime = nil;

    id v = KWPrefsGet(@"rules");
    if ([v isKindOfClass:[NSArray class]])      rules = v;
    v = KWPrefsGet(@"global");
    if ([v isKindOfClass:[NSDictionary class]])  global = v;
    v = KWPrefsGet(@"runtime");
    if ([v isKindOfClass:[NSDictionary class]])  runtime = v;

    // 1) 旧版遗留文件：读到就迁进 CFPreferences
    if (!rules.count) {
        NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:KW_LEGACY_PATH];
        if ([old isKindOfClass:[NSDictionary class]] &&
            [old[@"rules"] isKindOfClass:[NSArray class]] &&
            [old[@"rules"] count]) {

            rules = old[@"rules"];
            if ([old[@"global"] isKindOfClass:[NSDictionary class]])  global  = old[@"global"];
            if ([old[@"runtime"] isKindOfClass:[NSDictionary class]]) runtime = old[@"runtime"];

            NSLog(@"[KWReply] 从旧文件迁移 %lu 条规则", (unsigned long)rules.count);
            KWPrefsWrite(@{@"rules": rules,
                           @"global": global ?: @{},
                           @"runtime": runtime ?: @{}});
        }
    }

    // 2) 沙盒副本
    if (!rules.count) {
        NSDictionary *bk = [NSDictionary dictionaryWithContentsOfFile:KWBackupPath()];
        if ([bk isKindOfClass:[NSDictionary class]]) {
            if ([bk[@"rules"] isKindOfClass:[NSArray class]])         rules   = bk[@"rules"];
            if (!global  && [bk[@"global"] isKindOfClass:[NSDictionary class]])  global  = bk[@"global"];
            if (!runtime && [bk[@"runtime"] isKindOfClass:[NSDictionary class]]) runtime = bk[@"runtime"];
            if (rules.count) NSLog(@"[KWReply] 从沙盒副本载入 %lu 条规则", (unsigned long)rules.count);
        }
    }

    // 3) 磁盘上确实没有：若内存里还留着本轮新增的规则（保存失败过），不要清掉，
    //    否则用户一关设置页就真丢了。
    if (!rules.count) {
        NSArray *mem = self.root[@"rules"];
        if ([mem isKindOfClass:[NSArray class]] && mem.count) {
            NSLog(@"[KWReply] 磁盘无规则，保留内存中的 %lu 条", (unsigned long)mem.count);
            [self.lock unlock];
            return;
        }
    }

    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    r[@"rules"]   = rules   ? [rules mutableCopy]   : [NSMutableArray array];
    r[@"global"]  = global  ? [global mutableCopy]  : [NSMutableDictionary dictionary];
    r[@"runtime"] = runtime ? [runtime mutableCopy] : [NSMutableDictionary dictionary];
    self.root = r;

    // ---- 配置迁移
    // schema 1（1.3.0 及以前）：allowSelf 默认 NO，等于自己发的消息永远不回。
    // 升到 2：把旧规则一次性打开，用户若不需要可在规则里关掉。
    BOOL needFlush = NO;
    NSDictionary *g0 = r[@"global"];
    NSInteger schema = [g0[@"schema"] integerValue];
    if (schema < 2) {
        NSMutableArray *fixed = [NSMutableArray array];
        NSArray *src = r[@"rules"];
        for (NSDictionary *d in src) {
            if (![d isKindOfClass:[NSDictionary class]]) continue;
            NSMutableDictionary *m = [d mutableCopy];
            m[@"allowSelf"] = @(YES);
            [fixed addObject:m];
        }
        r[@"rules"] = fixed;
        NSMutableDictionary *g = [r[@"global"] mutableCopy] ?: [NSMutableDictionary dictionary];
        g[@"schema"] = @(2);
        r[@"global"] = g;
        needFlush = YES;
        KWDiagLog(@"配置迁移 schema→2：%lu 条规则开放“自己也触发”", (unsigned long)fixed.count);
    }

    [self.lock unlock];

    if (needFlush) [self flushOnly:YES];
}

#pragma mark - 写

- (BOOL)flushOnly:(BOOL)withBackup {
    [self.lock lock];
    NSDictionary *raw = @{
        @"rules":   self.root[@"rules"]   ?: @[],
        @"global":  self.root[@"global"]  ?: @{},
        @"runtime": self.root[@"runtime"] ?: @{},
    };
    NSDictionary *snap = KWImmutableCopy(raw);
    [self.lock unlock];

    // 序列化不通过说明某条规则里混进了非 plist 对象，先拦下来并说清楚是哪类问题
    if (!snap) {
        NSLog(@"[KWReply] 规则里有非 plist 对象，本次不落盘（检查 includeUsers/Names 是否塞了 CContact）");
        self.lastSaveOK = NO;
        return NO;
    }

    BOOL prefsOK = KWPrefsWrite(snap);

    BOOL backupOK = YES;
    if (withBackup) {
        NSString *p = KWBackupPath();
        backupOK = [snap writeToFile:p atomically:YES];
        if (!backupOK) NSLog(@"[KWReply] 沙盒副本写入失败 %@", p);
    }

    BOOL ok = prefsOK || backupOK;
    self.lastSaveOK = ok;
    if (!ok) NSLog(@"[KWReply] 规则保存失败：CFPreferences 与沙盒副本都不可写");
    return ok;
}

- (void)flush {
    [self flushOnly:NO];
}

#pragma mark - 全局

- (BOOL)globalEnable {
    id g = self.root[@"global"];
    id v = [g isKindOfClass:[NSDictionary class]] ? g[@"enable"] : nil;
    // 1.4.0：没设置过就是开。1.3.0 默认关，用户建完规则也收不到回复
    return v ? [v boolValue] : YES;
}

- (void)setGlobalEnable:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy] ?: [NSMutableDictionary dictionary];
    g[@"enable"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flushOnly:YES];
}

- (BOOL)timeoutEnable {
    return [self.root[@"global"][@"timeoutEnable"] boolValue];
}

- (void)setTimeoutEnable:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy] ?: [NSMutableDictionary dictionary];
    g[@"timeoutEnable"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flushOnly:YES];
}

- (BOOL)keepAlive {
    id g = self.root[@"global"];
    id v = [g isKindOfClass:[NSDictionary class]] ? g[@"keepAlive"] : nil;
    // 2.2.0 新增：没设置过默认开
    return v ? [v boolValue] : YES;
}

- (void)setKeepAlive:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy] ?: [NSMutableDictionary dictionary];
    g[@"keepAlive"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flushOnly:YES];
}

- (BOOL)hitAll {
    return [self.root[@"global"][@"hitAll"] boolValue];
}

- (void)setHitAll:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy] ?: [NSMutableDictionary dictionary];
    g[@"hitAll"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flushOnly:YES];
}

#pragma mark - 规则

- (NSArray<KWRule *> *)rules {
    [self.lock lock];
    NSArray *raw = self.root[@"rules"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in raw) {
        if ([d isKindOfClass:[NSDictionary class]]) {
            [out addObject:[KWRule ruleFromDict:d]];
        }
    }
    [self.lock unlock];
    return out;
}

- (void)setRules:(NSArray<KWRule *> *)rules {
    NSMutableArray *arr = [NSMutableArray array];
    for (KWRule *r in rules) {
        if (r) [arr addObject:[r dictRepresentation]];
    }
    [self.lock lock];
    self.root[@"rules"] = arr;
    [self.lock unlock];
    [self flushOnly:YES];
}

- (void)addRule:(KWRule *)rule {
    if (!rule) return;
    NSMutableArray *arr = [[self rules] mutableCopy];
    [arr addObject:rule];
    [self setRules:arr];
}

- (void)removeRuleAtIndex:(NSUInteger)index {
    NSMutableArray *arr = [[self rules] mutableCopy];
    if (index >= arr.count) return;
    [arr removeObjectAtIndex:index];
    [self setRules:arr];
}

- (void)moveRuleFrom:(NSUInteger)from to:(NSUInteger)to {
    NSMutableArray *arr = [[self rules] mutableCopy];
    if (from >= arr.count || to >= arr.count) return;
    KWRule *r = arr[from];
    [arr removeObjectAtIndex:from];
    [arr insertObject:r atIndex:to];
    [self setRules:arr];
}

- (void)replaceRuleAtIndex:(NSUInteger)index with:(KWRule *)rule {
    NSMutableArray *arr = [[self rules] mutableCopy];
    if (index >= arr.count || !rule) return;
    arr[index] = rule;
    [self setRules:arr];
}

#pragma mark - 运行时

- (NSTimeInterval)lastHitFor:(NSString *)key {
    if (!key.length) return 0;
    [self.lock lock];
    NSDictionary *rt = self.root[@"runtime"][@"lastHit"];
    NSTimeInterval t = [rt[key] doubleValue];
    [self.lock unlock];
    return t;
}

- (void)setLastHit:(NSTimeInterval)ts for:(NSString *)key {
    if (!key.length) return;
    [self.lock lock];
    NSMutableDictionary *rt = [self.root[@"runtime"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *hit = [rt[@"lastHit"] mutableCopy] ?: [NSMutableDictionary dictionary];

    // 冷却表只用于去重，超过 400 条就整体丢弃，避免无限增长拖慢每次落盘
    if (hit.count > 400) [hit removeAllObjects];
    hit[key] = @(ts);

    rt[@"lastHit"] = hit;
    self.root[@"runtime"] = rt;
    [self.lock unlock];
    [self flushOnly:NO];
}

- (BOOL)hasRepliedOnce:(NSString *)key {
    if (!key.length) return NO;
    [self.lock lock];
    NSDictionary *rt = self.root[@"runtime"][@"once"];
    BOOL v = [rt[key] boolValue];
    [self.lock unlock];
    return v;
}

- (void)markRepliedOnce:(NSString *)key {
    if (!key.length) return;
    [self.lock lock];
    NSMutableDictionary *rt = [self.root[@"runtime"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *once = [rt[@"once"] mutableCopy] ?: [NSMutableDictionary dictionary];
    once[key] = @(YES);
    rt[@"once"] = once;
    self.root[@"runtime"] = rt;
    [self.lock unlock];
    [self flushOnly:NO];
}

@end
