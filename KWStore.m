//
//  KWStore.m
//

#import "KWStore.h"

#define KW_CONF_PATH @"/var/mobile/Library/Preferences/com.yg.kwreply.plist"

@interface KWStore ()
@property (nonatomic, strong) NSMutableDictionary *root;
@property (nonatomic, strong) NSRecursiveLock *lock;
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
        [self reload];
    }
    return self;
}

- (void)reload {
    [self.lock lock];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:KW_CONF_PATH];
    self.root = [NSMutableDictionary dictionary];
    if ([d isKindOfClass:[NSDictionary class]]) [self.root addEntriesFromDictionary:d];
    if (![self.root[@"rules"] isKindOfClass:[NSArray class]])     self.root[@"rules"] = [@[] mutableCopy];
    if (![self.root[@"global"] isKindOfClass:[NSDictionary class]]) self.root[@"global"] = [@{} mutableCopy];
    if (![self.root[@"runtime"] isKindOfClass:[NSDictionary class]]) self.root[@"runtime"] = [@{} mutableCopy];
    [self.lock unlock];
}

- (void)flush {
    [self.lock lock];
    NSDictionary *snapshot = [self.root copy];
    [self.lock unlock];

    NSString *dir = [KW_CONF_PATH stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    [snapshot writeToFile:KW_CONF_PATH atomically:YES];
}

#pragma mark - 全局

- (BOOL)globalEnable {
    return [self.root[@"global"][@"enable"] boolValue];
}

- (void)setGlobalEnable:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy];
    g[@"enable"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flush];
}

- (BOOL)timeoutEnable {
    return [self.root[@"global"][@"timeoutEnable"] boolValue];
}

- (void)setTimeoutEnable:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy];
    g[@"timeoutEnable"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flush];
}

- (BOOL)hitAll {
    return [self.root[@"global"][@"hitAll"] boolValue];
}

- (void)setHitAll:(BOOL)v {
    [self.lock lock];
    NSMutableDictionary *g = [self.root[@"global"] mutableCopy];
    g[@"hitAll"] = @(v);
    self.root[@"global"] = g;
    [self.lock unlock];
    [self flush];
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
    for (KWRule *r in rules) [arr addObject:[r dictRepresentation]];
    [self.lock lock];
    self.root[@"rules"] = arr;
    [self.lock unlock];
    [self flush];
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
    NSMutableDictionary *rt = [self.root[@"runtime"] mutableCopy];
    NSMutableDictionary *hit = [rt[@"lastHit"] mutableCopy] ?: [NSMutableDictionary dictionary];
    hit[key] = @(ts);
    rt[@"lastHit"] = hit;
    self.root[@"runtime"] = rt;
    [self.lock unlock];
    [self flush];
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
    NSMutableDictionary *rt = [self.root[@"runtime"] mutableCopy];
    NSMutableDictionary *once = [rt[@"once"] mutableCopy] ?: [NSMutableDictionary dictionary];
    once[key] = @(YES);
    rt[@"once"] = once;
    self.root[@"runtime"] = rt;
    [self.lock unlock];
    [self flush];
}

@end
