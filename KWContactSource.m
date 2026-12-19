//
//  KWContactSource.m
//  联系人与群的枚举（多接口兜底）
//

#import "KWContactSource.h"
#import "KWEngine.h"
#import <objc/message.h>

@implementation KWContactItem

- (BOOL)matchesTerm:(NSString *)term {
    if (!term.length) return NO;
    NSArray *fields = @[self.name ?: @"", self.remark ?: @"", self.nick ?: @"", self.wxid ?: @""];
    for (NSString *f in fields) {
        if (!f.length) continue;
        if ([f rangeOfString:term options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

@end

#pragma mark - 运行时小工具

static NSString *KWCSStr(id o, NSArray<NSString *> *sels) {
    if (!o) return nil;
    for (NSString *sn in sels) {
        SEL s = NSSelectorFromString(sn);
        if (!s || ![o respondsToSelector:s]) continue;
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)(o, s);
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) return v;
        } @catch (NSException *e) {}
    }
    return nil;
}

static id KWCSValue(id o, NSString *key) {
    if (!o || !key.length) return nil;
    @try {
        return [o valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

static NSArray *KWCSAsArray(id v) {
    if ([v isKindOfClass:[NSArray class]]) return v;
    if ([v isKindOfClass:[NSSet class]]) return [(NSSet *)v allObjects];
    return nil;
}

static id KWCSService(NSString *clsName) {
    Class ctxCls = objc_getClass("MMContext");
    Class c = objc_getClass(clsName.UTF8String);
    if (!ctxCls || !c) return nil;
    @try {
        SEL act = NSSelectorFromString(@"activeUserContext");
        if (![(id)ctxCls respondsToSelector:act]) return nil;
        id ctx = ((id (*)(id, SEL))objc_msgSend)((id)ctxCls, act);
        if (!ctx) return nil;
        SEL gs = NSSelectorFromString(@"getService:");
        if (![ctx respondsToSelector:gs]) return nil;
        return ((id (*)(id, SEL, Class))objc_msgSend)(ctx, gs, c);
    } @catch (NSException *e) {
        return nil;
    }
}

static id KWCSShared(NSString *clsName) {
    Class c = objc_getClass(clsName.UTF8String);
    if (!c) return nil;
    for (NSString *sn in @[@"sharedInstance", @"shareInstance", @"defaultManager", @"defaultMgr", @"getInstance"]) {
        SEL s = NSSelectorFromString(sn);
        if (![c respondsToSelector:s]) continue;
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)((id)c, s);
            if (v) return v;
        } @catch (NSException *e) {}
    }
    return nil;
}

static NSArray *KWCSNoArgArray(id o, NSArray<NSString *> *sels, NSString **used) {
    if (!o) return nil;
    for (NSString *sn in sels) {
        SEL s = NSSelectorFromString(sn);
        if (!s || ![o respondsToSelector:s]) continue;
        @try {
            NSArray *a = KWCSAsArray(((id (*)(id, SEL))objc_msgSend)(o, s));
            if (a.count) {
                if (used) *used = sn;
                return a;
            }
        } @catch (NSException *e) {}
    }
    return nil;
}

static NSArray *KWCSIntArray(id o, NSArray<NSString *> *sels, int arg, NSString **used) {
    if (!o) return nil;
    for (NSString *sn in sels) {
        SEL s = NSSelectorFromString(sn);
        if (!s || ![o respondsToSelector:s]) continue;
        @try {
            NSArray *a = KWCSAsArray(((id (*)(id, SEL, int))objc_msgSend)(o, s, arg));
            if (a.count) {
                if (used) *used = [NSString stringWithFormat:@"%@%d", sn, arg];
                return a;
            }
        } @catch (NSException *e) {}
    }
    return nil;
}

#pragma mark - 字段提取

static NSString *KCSIdOf(id o) {
    if ([o isKindOfClass:[NSString class]]) return o;
    if ([o isKindOfClass:[NSDictionary class]]) {
        NSSet *known = [NSSet setWithArray:@[@"m_nsUsrName", @"m_nsUserName", @"userName", @"UserName",
                                              @"wxid", @"usrName", @"username"]];
        for (NSString *k in known) {
            id v = o[k];
            if ([v isKindOfClass:[NSString class]] && [v length]) return v;
        }
        return nil;
    }
    NSString *s = KWCSStr(o, @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"UserName",
                                @"GetUserName", @"m_username", @"m_nsChatName", @"chatName"]);
    if (!s.length) {
        id c = KWCSValue(o, @"m_contact");
        if (c && c != o && ![c isKindOfClass:[NSString class]]) {
            s = KWCSStr(c, @[@"m_nsUsrName", @"m_nsUserName", @"userName"]);
        }
    }
    return s;
}

static void KCSFillNames(id o, NSString **remarkOut, NSString **nickOut) {
    NSString *remark = nil, *nick = nil;
    if ([o isKindOfClass:[NSDictionary class]]) {
        id v = o[@"m_nsRemark"] ?: o[@"remark"] ?: o[@"m_nsRemarkName"];
        if ([v isKindOfClass:[NSString class]]) remark = v;
        v = o[@"m_nsNickName"] ?: o[@"nickName"] ?: o[@"nick"];
        if ([v isKindOfClass:[NSString class]]) nick = v;
    } else if (o && ![o isKindOfClass:[NSString class]]) {
        remark = KWCSStr(o, @[@"m_nsRemark", @"m_nsRemarkName", @"remark"]);
        nick   = KWCSStr(o, @[@"m_nsNickName", @"nickName", @"nick"]);
        if (!nick.length) {
            id c = KWCSValue(o, @"m_contact");
            if (c && c != o && ![c isKindOfClass:[NSString class]]) {
                if (!remark.length) remark = KWCSStr(c, @[@"m_nsRemark", @"m_nsRemarkName"]);
                if (!nick.length)   nick   = KWCSStr(c, @[@"m_nsNickName", @"nickName"]);
            }
        }
    }
    if (remarkOut) *remarkOut = remark;
    if (nickOut)   *nickOut   = nick;
}

#pragma mark - 枚举

static NSArray *KWCSEnumerateContacts(NSString **usedOut) {
    id mgr = KWCSService(@"CContactMgr");
    if (!mgr) return nil;

    NSString *used = nil;
    NSArray *arr = KWCSNoArgArray(mgr, @[@"getContactList", @"getAllContactList", @"getAllContacts",
                                         @"getAllContact", @"getContacts", @"m_contactList"], &used);
    if (!arr.count) {
        for (int t = 0; t < 4 && !arr.count; t++) {
            NSString *u = nil;
            arr = KWCSIntArray(mgr, @[@"getContactListWithType:"], t, &u);
            if (arr.count) used = u;
        }
    }
    if (!arr.count) {
        for (NSString *k in @[@"m_arrContacts", @"m_contactList", @"m_allContacts", @"m_dicContacts", @"m_contactDict"]) {
            NSArray *a = KWCSAsArray(KWCSValue(mgr, k));
            if (a.count) { arr = a; used = k; break; }
        }
    }
    if (usedOut) *usedOut = used;
    return arr;
}

static NSArray *KWCSEnumerateSessions(NSString **usedOut) {
    id sm = KWCSShared(@"MMNewSessionMgr");
    if (!sm) sm = KWCSService(@"MMNewSessionMgr");
    if (!sm) sm = KWCSShared(@"MMSessionMgr");
    if (!sm) return nil;

    NSString *used = nil;
    NSArray *arr = KWCSNoArgArray(sm, @[@"GetAllSessions", @"GetSessionList", @"GetAllSession",
                                        @"GetSessions", @"GetSessionArray", @"getSessionList",
                                        @"getAllSessions", @"m_arrSession"], &used);

    // 计数 + 下标 逐个取（部分版本只有这一对接口）
    if (!arr.count) {
        SEL cntSel = NSSelectorFromString(@"GetSessionCount");
        SEL atSel  = NSSelectorFromString(@"GetSessionAtIndex:");
        if ([sm respondsToSelector:cntSel] && [sm respondsToSelector:atSel]) {
            @try {
                unsigned int n = ((unsigned int (*)(id, SEL))objc_msgSend)(sm, cntSel);
                if (n > 0 && n <= 5000) {
                    NSMutableArray *out = [NSMutableArray array];
                    for (unsigned int i = 0; i < n; i++) {
                        id s = ((id (*)(id, SEL, unsigned int))objc_msgSend)(sm, atSel, i);
                        if (s) [out addObject:s];
                    }
                    if (out.count) { arr = out; used = @"GetSessionCount+AtIndex"; }
                }
            } @catch (NSException *e) {}
        }
    }
    if (!arr.count) {
        for (NSString *k in @[@"m_arrSessions", @"m_sessions", @"m_sessionList", @"m_arrSessionList"]) {
            NSArray *a = KWCSAsArray(KWCSValue(sm, k));
            if (a.count) { arr = a; used = k; break; }
        }
    }
    if (usedOut) *usedOut = used;
    return arr;
}

#pragma mark - KWContactSource

static NSArray<KWContactItem *> *gItems = nil;
static NSTimeInterval gLoadedAt = 0;
static NSString *gSummary = nil;

@implementation KWContactSource

+ (void)invalidate {
    gItems = nil;
    gLoadedAt = 0;
}

+ (NSString *)sourceSummary {
    if (!gSummary) [self items];
    return gSummary ?: @"";
}

+ (NSArray<KWContactItem *> *)items {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (gItems && now - gLoadedAt < 20) return gItems;

    NSString *local = KWLocalAccountId();
    NSMutableDictionary<NSString *, KWContactItem *> *map = [NSMutableDictionary dictionary];

    // 1) 最近会话（决定排序 + 补全联系人里没有的群）
    NSString *sesApi = nil;
    NSArray *sessions = KWCSEnumerateSessions(&sesApi);
    NSInteger sesCount = 0;
    if (sessions.count) {
        NSInteger rank = 0;
        for (id s in sessions) {
            NSString *uid = KCSIdOf(s);
            if (!uid.length) continue;
            if ([uid isEqualToString:local]) continue;
            KWContactItem *it = map[uid];
            if (!it) {
                it = [[KWContactItem alloc] init];
                it.wxid = uid;
                it.recentRank = NSIntegerMax;
                map[uid] = it;
                sesCount++;
            }
            if (it.recentRank == NSIntegerMax) it.recentRank = rank++;
            NSString *rem = nil, *nick = nil;
            KCSFillNames(s, &rem, &nick);
            if (nick.length && !it.nick.length) it.nick = nick;
            if (rem.length && !it.remark.length) it.remark = rem;
            it.isGroup = [uid hasSuffix:@"@chatroom"];
        }
    }

    // 2) 联系人 / 群
    NSString *ctcApi = nil;
    NSArray *contacts = KWCSEnumerateContacts(&ctcApi);
    NSInteger ctcCount = 0;
    if (contacts.count) {
        for (id c in contacts) {
            NSString *uid = KCSIdOf(c);
            if (!uid.length) continue;
            if ([uid isEqualToString:local]) continue;
            KWContactItem *it = map[uid];
            if (!it) {
                it = [[KWContactItem alloc] init];
                it.wxid = uid;
                it.recentRank = NSIntegerMax;
                map[uid] = it;
                ctcCount++;
            }
            NSString *rem = nil, *nick = nil;
            KCSFillNames(c, &rem, &nick);
            if (rem.length) it.remark = rem;
            if (nick.length) it.nick = nick;
            it.isGroup = [uid hasSuffix:@"@chatroom"];
        }
    }

    // 3) 只有 id 的（会话里来的）用联系人库补名字；仍是 id 就保持 id
    for (KWContactItem *it in map.allValues) {
        it.isGroup = [it.wxid hasSuffix:@"@chatroom"];
        if (!it.remark.length || !it.nick.length) {
            NSString *resolved = KWResolveName(it.wxid);
            if (resolved.length && ![resolved isEqualToString:it.wxid]) {
                if (!it.nick.length) it.nick = resolved;
            }
        }
        it.name = it.remark.length ? it.remark : (it.nick.length ? it.nick : it.wxid);
    }

    NSArray *sorted = [map.allValues sortedArrayUsingComparator:^NSComparisonResult(KWContactItem *a, KWContactItem *b) {
        BOOL ra = a.recentRank != NSIntegerMax, rb = b.recentRank != NSIntegerMax;
        if (ra && rb) return a.recentRank < b.recentRank ? NSOrderedAscending : NSOrderedDescending;
        if (ra != rb) return ra ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult r = [a.name localizedStandardCompare:b.name];
        if (r == NSOrderedSame) r = [a.wxid compare:b.wxid];
        return r;
    }];

    gItems = sorted ?: @[];
    gLoadedAt = now;

    NSMutableString *sum = [NSMutableString string];
    [sum appendFormat:@"联系人接口：%@", ctcApi.length ? [NSString stringWithFormat:@"%@（%ld 个）", ctcApi, (long)ctcCount] : @"未找到"];
    [sum appendFormat:@" · 会话接口：%@", sesApi.length ? [NSString stringWithFormat:@"%@（%ld 个）", sesApi, (long)sesCount] : @"未找到"];
    gSummary = [sum copy];

    NSLog(@"[KWReply] 联系人枚举 %@", gSummary);
    return gItems;
}

@end
