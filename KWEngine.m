//
//  KWEngine.m
//  1.6.0
//
//  1.6.0 相比 1.5.0：
//    · 每条文本消息生成一个结构化事件（谁 / 哪个群 / 发了什么 / 结果 / 每条规则的判定），
//      诊断页直接可读；不再刷原始日志行
//    · 新增 statusLines，诊断页顶部只列关键状态
//

#import "KWEngine.h"
#import "KWStore.h"
#import "KWDiag.h"
#import "KWContactSource.h"
#import "KWKeepAlive.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>

#pragma mark - 运行时小工具

static Class KWClass(NSString *name) {
    if (!name.length) return Nil;
    return objc_getClass([name UTF8String]);
}

static BOOL KWResponds(id obj, NSString *selName) {
    if (!obj || !selName.length) return NO;
    SEL s = NSSelectorFromString(selName);
    return s && [obj respondsToSelector:s];
}

static id KWCall(id obj, NSString *selName) {
    if (!KWResponds(obj, selName)) return nil;
    SEL s = NSSelectorFromString(selName);
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, s);
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *KWStr(id obj, NSString *selName) {
    id v = KWCall(obj, selName);
    if ([v isKindOfClass:[NSString class]]) return v;
    return nil;
}

static BOOL KWUIntValue(id obj, NSString *selName, unsigned int *out) {
    if (!KWResponds(obj, selName)) return NO;
    SEL s = NSSelectorFromString(selName);
    @try {
        *out = ((unsigned int (*)(id, SEL))objc_msgSend)(obj, s);
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

static BOOL KWBoolValue(id obj, NSString *selName, BOOL *out) {
    if (!KWResponds(obj, selName)) return NO;
    SEL s = NSSelectorFromString(selName);
    @try {
        *out = ((BOOL (*)(id, SEL))objc_msgSend)(obj, s);
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

static NSString *KWTrunc(NSString *s, NSUInteger max) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    if (s.length <= max) return s;
    return [[s substringToIndex:max] stringByAppendingString:@"…"];
}

#pragma mark - 账号 / 联系人

// 1.2 秒启动时可能还没登录，取不到不能永久缓存
static NSString *KWLocalWxid(void) {
    static NSString *cached = nil;
    static NSTimeInterval lastTry = 0;
    if (cached.length) return cached;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - lastTry < 1.0) return cached;
    lastTry = now;

    Class c = KWClass(@"SettingUtil");
    if (!c) return nil;
    SEL s = NSSelectorFromString(@"getLocalUsrName:");
    if (![c respondsToSelector:s]) return nil;
    @try {
        id v = ((id (*)(id, SEL, id))objc_msgSend)((id)c, s, nil);
        if ([v isKindOfClass:[NSString class]] && [v length]) cached = [v copy];
    } @catch (NSException *e) {}
    return cached;
}

NSString *KWLocalAccountId(void) {
    return KWLocalWxid();
}

static id KWContactFor(NSString *wxid) {
    if (!wxid.length) return nil;
    Class ctxCls = KWClass(@"MMContext");
    Class mgrCls = KWClass(@"CContactMgr");
    if (!ctxCls || !mgrCls) return nil;

    @try {
        id ctx = ((id (*)(id, SEL))objc_msgSend)((id)ctxCls, @selector(activeUserContext));
        if (!ctx) return nil;
        id mgr = ((id (*)(id, SEL, Class))objc_msgSend)(ctx, @selector(getService:), mgrCls);
        if (!mgr || ![mgr respondsToSelector:@selector(getContactByName:)]) return nil;
        return ((id (*)(id, SEL, id))objc_msgSend)(mgr, @selector(getContactByName:), wxid);
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *KWNickname(NSString *wxid) {
    id c = KWContactFor(wxid);
    if (!c) return wxid ?: @"";
    NSString *remark = KWStr(c, @"m_nsRemark");
    NSString *nick   = KWStr(c, @"m_nsNickName");
    if (remark.length) return remark;
    if (nick.length)   return nick;
    return wxid ?: @"";
}

NSString *KWResolveName(NSString *wxid) {
    if (!wxid.length) return @"";
    if ([wxid isEqualToString:KWLocalWxid()]) return @"我";
    id c = KWContactFor(wxid);
    if (!c) return wxid;
    NSString *remark = KWStr(c, @"m_nsRemark");
    NSString *nick   = KWStr(c, @"m_nsNickName");
    if (remark.length) return remark;
    if (nick.length)   return nick;
    return wxid;
}

BOOL KWContactKnown(NSString *wxid) {
    return KWContactFor(wxid) != nil;
}

static NSString *KWFormatTime(NSString *fmt) {
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    df.dateFormat = fmt;
    return [df stringFromDate:[NSDate date]];
}

static NSString *KWWeekday(void) {
    NSArray *w = @[@"周日", @"周一", @"周二", @"周三", @"周四", @"周五", @"周六"];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSInteger i = [cal component:NSCalendarUnitWeekday fromDate:[NSDate date]];
    if (i < 1 || i > 7) return @"";
    return w[i - 1];
}

// 变量替换：先长后短，避免 [时] 吃掉 [时间]
static NSString *KWFillVariables(NSString *tpl, NSString *keyword,
                                 NSString *senderWxid, NSString *content) {
    if (!tpl.length) return @"";
    NSString *s = tpl;
    s = [s stringByReplacingOccurrencesOfString:@"[时间]" withString:KWFormatTime(@"yyyy-MM-dd HH:mm:ss")];
    s = [s stringByReplacingOccurrencesOfString:@"[年]"   withString:KWFormatTime(@"yyyy")];
    s = [s stringByReplacingOccurrencesOfString:@"[月]"   withString:KWFormatTime(@"MM")];
    s = [s stringByReplacingOccurrencesOfString:@"[日]"   withString:KWFormatTime(@"dd")];
    s = [s stringByReplacingOccurrencesOfString:@"[时]"   withString:KWFormatTime(@"HH")];
    s = [s stringByReplacingOccurrencesOfString:@"[分]"   withString:KWFormatTime(@"mm")];
    s = [s stringByReplacingOccurrencesOfString:@"[秒]"   withString:KWFormatTime(@"ss")];
    s = [s stringByReplacingOccurrencesOfString:@"[星期]" withString:KWWeekday()];
    s = [s stringByReplacingOccurrencesOfString:@"[网名]" withString:KWNickname(senderWxid)];
    s = [s stringByReplacingOccurrencesOfString:@"[备注]" withString:KWNickname(senderWxid)];
    s = [s stringByReplacingOccurrencesOfString:@"[关键词]" withString:keyword ?: @""];
    s = [s stringByReplacingOccurrencesOfString:@"[原文]" withString:content ?: @""];
    return s;
}

#pragma mark - 匹配

static BOOL KWMatchOne(NSString *content, NSString *kw, NSInteger mode, BOOL caseSensitive) {
    if (mode == KWMatchAny) return YES;
    if (!kw.length) return NO;
    NSString *c = content ?: @"";
    NSString *k = kw;
    if (!caseSensitive) {
        c = [c lowercaseString];
        k = [k lowercaseString];
    }
    switch (mode) {
        case KWMatchExact:  return [c isEqualToString:k];
        case KWMatchFuzzy:  return [c containsString:k];
        case KWMatchPrefix: return [c hasPrefix:k];
        case KWMatchSuffix: return [c hasSuffix:k];
        default:            return NO;
    }
}

// 群消息在部分版本里带 "wxid:\n" 前缀，精确/开头匹配会因此打不中
static NSString *KWStripGroupPrefix(NSString *content, NSString *from, NSString *sender) {
    if (!content.length) return content;
    NSRange nl = [content rangeOfString:@"\n"];
    if (nl.location == NSNotFound || nl.location > 64) return content;
    NSString *head = [content substringToIndex:nl.location];
    if (!head.length) return content;
    if ([head containsString:@" "]) return content;
    if ((from.length && [head isEqualToString:from]) ||
        (sender.length && [head isEqualToString:sender]) ||
        [head hasSuffix:@":"]) {
        return [content substringFromIndex:nl.location + 1];
    }
    return content;
}

static BOOL KWInTimeWindow(KWRule *r) {
    if (r.timeMode == 0) return YES;
    NSDate *now = [NSDate date];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSInteger h = [cal component:NSCalendarUnitHour fromDate:now];
    NSInteger m = [cal component:NSCalendarUnitMinute fromDate:now];
    NSInteger cur = h * 60 + m;
    NSInteger a = r.hour1 * 60 + r.min1;
    NSInteger b = r.hour2 * 60 + r.min2;
    if (a <= b) return cur >= a && cur <= b;
    return cur >= a || cur <= b;   // 跨零点
}

// 会话 id 在不同版本里可能落在 GetChatName / m_nsRealChatUsr / toUsr / fromUsr 任一处，
// 命中任一候选就算在范围内，避免因为取错字段导致“指定对象”永远不匹配。
static BOOL KWListMatches(NSArray *list, NSArray *candidates, NSString *sender) {
    if (![list isKindOfClass:[NSArray class]] || list.count == 0) return NO;
    for (NSString *u in list) {
        if (![u isKindOfClass:[NSString class]] || !u.length) continue;
        if (sender && [u isEqualToString:sender]) return YES;
        for (NSString *c in candidates) {
            if ([c isKindOfClass:[NSString class]] && [u isEqualToString:c]) return YES;
        }
    }
    return NO;
}

#pragma mark - 群资料（群主 / 管理员）

static NSMutableDictionary<NSString *, NSDictionary *> *KWGroupCache(void) {
    static NSMutableDictionary *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

// 元素可能是 wxid 字符串，也可能是 CContact 对象
static NSString *KWEntryWxid(id e) {
    if ([e isKindOfClass:[NSString class]]) return [(NSString *)e length] ? (NSString *)e : nil;
    if (!e) return nil;
    for (NSString *k in @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"wxid"]) {
        NSString *u = KWStr(e, k);
        if (u.length) return u;
    }
    return nil;
}

static NSArray<NSString *> *KWAdminArray(id raw) {
    if (!raw) return @[];
    NSMutableArray *out = [NSMutableArray array];

    if ([raw isKindOfClass:[NSString class]]) {
        NSString *s = raw;
        for (NSString *sep in @[@",", @";", @"|", @"\n", @" "]) {
            if ([s containsString:sep]) s = [s stringByReplacingOccurrencesOfString:sep withString:@"\n"];
        }
        for (NSString *p in [s componentsSeparatedByString:@"\n"]) {
            NSString *t = [p stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length && ![out containsObject:t]) [out addObject:t];
        }
        return out;
    }

    NSArray *list = nil;
    if ([raw isKindOfClass:[NSSet class]])       list = [raw allObjects];
    else if ([raw isKindOfClass:[NSArray class]]) list = raw;
    if (!list.count) return @[];

    for (id e in list) {
        NSString *u = KWEntryWxid(e);
        if (u.length && ![out containsObject:u]) [out addObject:u];
    }
    return out;
}

// 群资料：m_nsOwner 是群主 wxid，admins 是管理员 wxid 数组（原包用的就是这两个）
// 读失败按 5 秒短缓存重试，成功后缓存 60 秒
static NSDictionary *KWGroupInfo(NSString *groupId) {
    if (!groupId.length) return nil;

    NSMutableDictionary *cache = KWGroupCache();
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

    @synchronized (cache) {
        NSDictionary *c = cache[groupId];
        if (c) {
            double ttl = [c[@"ok"] boolValue] ? 60.0 : 5.0;
            if (now - [c[@"ts"] doubleValue] < ttl) return c;
        }
    }

    id g = KWContactFor(groupId);
    NSString *owner = @"";
    NSArray *admins = @[];

    if (g) {
        NSString *o = KWStr(g, @"m_nsOwner");
        if (!o.length) o = KWStr(g, @"owner");
        if (!o.length) {
            @try {
                id v = [g valueForKey:@"m_nsOwner"];
                if ([v isKindOfClass:[NSString class]]) o = v;
            } @catch (NSException *e) {}
        }
        if (o.length) owner = o;

        id raw = KWCall(g, @"admins");
        if (!raw) {
            for (NSString *k in @[@"m_nsAdminList", @"nsAdminList", @"adminList", @"m_nsAdmin"]) {
                @try {
                    id v = [g valueForKey:k];
                    if ([v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSSet class]] ||
                        [v isKindOfClass:[NSString class]]) { raw = v; break; }
                } @catch (NSException *e) {}
            }
        }
        admins = KWAdminArray(raw);
    }

    NSDictionary *info = @{@"owner":  owner,
                           @"admins": admins,
                           @"ok":     @(owner.length > 0 || admins.count > 0),
                           @"found":  @(g != nil),
                           @"ts":     @(now)};

    @synchronized (cache) {
        if (cache.count > 256) [cache removeAllObjects];
        cache[groupId] = info;
    }
    return info;
}

static BOOL KWUserInList(NSArray *list, NSString *wxid) {
    if (![list isKindOfClass:[NSArray class]] || !list.count || !wxid.length) return NO;
    for (id e in list) {
        NSString *u = KWEntryWxid(e);
        if (u.length && [u isEqualToString:wxid]) return YES;
    }
    return NO;
}

static NSString *KWRoleName(NSInteger role) {
    if (role >= KWRoleOwner) return @"群主";
    if (role >= KWRoleAdmin) return @"管理员";
    return @"普通成员";
}

// 判定某人在群里的身份。
// resolved = NO 表示群资料读不到、也没配手动名单 —— 此时调用方要跳过并写明原因，
// 不能放行，否则“只回群主/管理员”会变成“群里所有人都回”。
static NSInteger KWRoleForRule(KWRule *r, NSString *groupId, NSString *wxid,
                               BOOL *resolved, BOOL *fromManual) {
    if (resolved)   *resolved = NO;
    if (fromManual) *fromManual = NO;
    if (!groupId.length || !wxid.length) return KWRoleMember;

    NSDictionary *info = KWGroupInfo(groupId);
    NSInteger role = KWRoleMember;
    BOOL ok = [info[@"ok"] boolValue];

    if (ok) {
        NSString *owner = info[@"owner"];
        if (owner.length && [owner isEqualToString:wxid]) {
            role = KWRoleOwner;
        } else if (KWUserInList(info[@"admins"], wxid)) {
            role = KWRoleAdmin;
        }
    }

    if (role == KWRoleMember && KWUserInList(r.adminUsers, wxid)) {
        role = KWRoleAdmin;      // 手动名单里的人一律按管理员对待
        ok = YES;
        if (fromManual) *fromManual = YES;
    }

    if (resolved) *resolved = ok;
    return role;
}


#pragma mark - 发送

static NSMutableDictionary<NSString *, NSNumber *> *KWRecentSent(void) {
    static NSMutableDictionary *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

static BOOL KWIsRecentlySent(NSString *text) {
    if (!text.length) return NO;
    NSMutableDictionary *d = KWRecentSent();
    NSNumber *ts = d[text];
    if (!ts) return NO;
    if ([[NSDate date] timeIntervalSince1970] - ts.doubleValue > 5.0) {
        [d removeObjectForKey:text];
        return NO;
    }
    return YES;
}

static void KWMarkSent(NSString *text) {
    if (!text.length) return;
    KWRecentSent()[text] = @([[NSDate date] timeIntervalSince1970]);
}

// 本插件自己的发送过程中，消息通道会回调回来，用深度计数挡掉
static NSInteger KWSendDepth = 0;
static BOOL KWInSend(void) {
    @synchronized ([KWEngine class]) { return KWSendDepth > 0; }
}

static BOOL KWSendTextTo(NSString *toUser, NSString *text) {
    if (!toUser.length || !text.length) return NO;

    Class wrapCls = KWClass(@"CMessageWrap");
    Class mgrCls  = KWClass(@"CMessageMgr");
    Class ctxCls  = KWClass(@"MMContext");
    if (!wrapCls || !mgrCls || !ctxCls) {
        KWDiagLog(@"发送失败：缺类 wrap=%d mgr=%d ctx=%d",
                  wrapCls != Nil, mgrCls != Nil, ctxCls != Nil);
        return NO;
    }

    @synchronized ([KWEngine class]) { KWSendDepth++; }
    KWMarkSent(text);

    BOOL ok = NO;
    @try {
        id wrap = ((id (*)(id, SEL, unsigned int))objc_msgSend)(
                    ((id (*)(id, SEL))objc_msgSend)((id)wrapCls, @selector(alloc)),
                    @selector(initWithMsgType:), 1);

        NSString *local = KWLocalWxid();
        if (local) {
            SEL s = NSSelectorFromString(@"setM_nsFromUsr:");
            if ([wrap respondsToSelector:s])
                ((void (*)(id, SEL, id))objc_msgSend)(wrap, s, local);
        }
        SEL st = NSSelectorFromString(@"setM_nsToUsr:");
        if ([wrap respondsToSelector:st])
            ((void (*)(id, SEL, id))objc_msgSend)(wrap, st, toUser);

        SEL sr = NSSelectorFromString(@"setM_nsRealChatUsr:");
        if ([wrap respondsToSelector:sr])
            ((void (*)(id, SEL, id))objc_msgSend)(wrap, sr, toUser);

        SEL sc = NSSelectorFromString(@"setM_nsContent:");
        if ([wrap respondsToSelector:sc])
            ((void (*)(id, SEL, id))objc_msgSend)(wrap, sc, text);

        SEL ss = NSSelectorFromString(@"setM_uiStatus:");
        if ([wrap respondsToSelector:ss])
            ((void (*)(id, SEL, unsigned int))objc_msgSend)(wrap, ss, 4);   // 4 = 发送中

        SEL stm = NSSelectorFromString(@"setM_uiCreateTime:");
        if ([wrap respondsToSelector:stm])
            ((void (*)(id, SEL, unsigned int))objc_msgSend)(
                wrap, stm, (unsigned int)[[NSDate date] timeIntervalSince1970]);

        id ctx = ((id (*)(id, SEL))objc_msgSend)((id)ctxCls, @selector(activeUserContext));
        id mgr = ctx ? ((id (*)(id, SEL, Class))objc_msgSend)(ctx, @selector(getService:), mgrCls) : nil;
        if (!mgr || ![mgr respondsToSelector:@selector(AddMsg:MsgWrap:)]) {
            KWDiagLog(@"发送失败：拿不到 CMessageMgr 或没有 AddMsg:MsgWrap:");
        } else {
            ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, @selector(AddMsg:MsgWrap:), toUser, wrap);
            ok = YES;
        }
    } @catch (NSException *e) {
        KWDiagLog(@"发送异常：%@", e.reason ?: e.name);
    }

    @synchronized ([KWEngine class]) { if (KWSendDepth > 0) KWSendDepth--; }
    return ok;
}

#pragma mark - 去重（两个 hook 都会进同一条消息）

static BOOL KWSeenRecently(NSString *key) {
    static NSMutableDictionary<NSString *, NSNumber *> *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [NSMutableDictionary dictionary]; });

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized (d) {
        NSMutableArray *dead = [NSMutableArray array];
        for (NSString *k in d) {
            if (now - [d[k] doubleValue] > 1.5) [dead addObject:k];
        }
        for (NSString *k in dead) [d removeObjectForKey:k];
        if (d[key]) return YES;
        d[key] = @(now);
        if (d.count > 256) [d removeAllObjects];
        return NO;
    }
}

// 同一会话 + 同一规则 1 秒内只发一次，兜底防重
static BOOL KWJustReplied(NSString *key, BOOL mark) {
    static NSMutableDictionary<NSString *, NSNumber *> *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [NSMutableDictionary dictionary]; });

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized (d) {
        for (NSString *k in [d allKeys]) {
            if (now - [d[k] doubleValue] > 1.0) [d removeObjectForKey:k];
        }
        if (d[key]) return YES;
        if (mark) d[key] = @(now);
        return NO;
    }
}

#pragma mark - 引擎

@implementation KWEngine

+ (void)bootstrap {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        KWDiagLog(@"加载完成 · 版本 2.2.0 · domain=com.yg.kwreply");
        [[KWStore shared] reload];
        KWDiagLog(@"规则 %lu 条 · 总开关=%@",
                  (unsigned long)[[KWStore shared] rules].count,
                  [KWStore shared].globalEnable ? @"开" : @"关");
    });
}

+ (void)handleWrap:(id)wrap {
    [self handleWrap:wrap context:nil];
}

+ (void)handleWrap:(id)wrap context:(id)context {
    if (!wrap) return;

    Class wrapCls = KWClass(@"CMessageWrap");
    if (wrapCls && ![wrap isKindOfClass:wrapCls]) return;

    if (KWInSend()) return;                 // 自己刚发出去的那条，不参与匹配

    KWStore *store = [KWStore shared];

    // ---- 类型：只处理文本；图片/表情/链接直接略过，不进日志（否则群里表情包会刷屏）
    unsigned int msgType = 0;
    BOOL hasType = KWUIntValue(wrap, @"m_uiMessageType", &msgType);
    if (hasType && msgType != 1 && msgType != 0) return;

    // ---- 内容
    NSString *rawContent = KWStr(wrap, @"m_nsContent");
    if (!rawContent.length) return;

    // 链接/文件/图片这类 app 消息正文是 XML，误当文本会把整段 XML 拿去匹配
    if ([rawContent hasPrefix:@"<?xml"] || [rawContent hasPrefix:@"<msg"]) return;

    if (KWIsRecentlySent(rawContent)) return;

    // ---- 收发双方
    NSString *fromUsr = KWStr(wrap, @"m_nsFromUsr");
    NSString *toUsr   = KWStr(wrap, @"m_nsToUsr");
    // 群消息：m_nsFromUsr 可能是群 id（xxx@chatroom），真正发信人是 m_nsRealChatUsr
    //（"群消息的发信人，具体是群里的哪个人"）。之前只看 fromUsr，所有群成员都被当成群本身
    NSString *realUsr = KWStr(wrap, @"m_nsRealChatUsr");
    if (!realUsr.length) {
        @try {
            id v = [wrap valueForKey:@"m_nsRealChatUsr"];
            if ([v isKindOfClass:[NSString class]]) realUsr = v;
        } @catch (NSException *e) {}
    }
    NSString *local   = KWLocalWxid();

    BOOL isSelf = NO;
    BOOL known = NO;
    Class wc = KWClass(@"CMessageWrap");
    if (wc && [wc respondsToSelector:@selector(isSenderFromMsgWrap:)]) {
        @try {
            isSelf = ((BOOL (*)(id, SEL, id))objc_msgSend)(
                        (id)wc, @selector(isSenderFromMsgWrap:), wrap);
            known = YES;
        } @catch (NSException *e) {}
    }
    if (!known) isSelf = (local.length && fromUsr.length && [fromUsr isEqualToString:local]);
    // 再按真实发信人对一次：群消息 fromUsr 是群 id 时，isSenderFromMsgWrap: 可能认不出来
    if (!isSelf && local.length) {
        if (fromUsr.length && [fromUsr isEqualToString:local]) isSelf = YES;
        if (realUsr.length && [realUsr isEqualToString:local]) isSelf = YES;
    }

    // ---- 群聊判定
    BOOL isGroup = NO;
    BOOL gotGroupFlag = KWBoolValue(wrap, @"IsChatRoomMessage", &isGroup);
    if (!gotGroupFlag) {
        isGroup = ([toUsr hasSuffix:@"@chatroom"] || [fromUsr hasSuffix:@"@chatroom"] ||
                   [KWStr(wrap, @"GetChatName") hasSuffix:@"@chatroom"]);
    }

    // ---- 会话 id：GetChatName 最可靠
    NSString *chatId = KWStr(wrap, @"GetChatName");
    if (!chatId.length) {
        if (isGroup && toUsr.length && [toUsr hasSuffix:@"@chatroom"]) chatId = toUsr;
        else if (realUsr.length && [realUsr hasSuffix:@"@chatroom"]) chatId = realUsr;
    }
    if (!chatId.length) {
        if (isSelf)       chatId = toUsr;
        else if (isGroup) chatId = toUsr.length ? toUsr : fromUsr;
        else              chatId = fromUsr.length ? fromUsr : toUsr;
    }
    if (!chatId.length && [context isKindOfClass:[NSString class]] &&
        [context hasSuffix:@"@chatroom"]) {
        chatId = context;
    }
    if (!chatId.length) {
        KWDiagLog(@"跳过：拿不到会话 id（from=%@ to=%@）", fromUsr, toUsr);
        return;
    }

    // 会话 id 是 @chatroom，就一定是群 —— 避免群标记取错导致身份过滤被当成私聊跳过
    if (!isGroup && [chatId hasSuffix:@"@chatroom"]) isGroup = YES;

    // 发送人：群聊必须用 m_nsRealChatUsr（群里的具体成员），私聊才用 fromUsr
    NSString *sender = nil;
    if (isSelf) {
        sender = local ?: fromUsr;
    } else if (isGroup) {
        if (realUsr.length && ![realUsr hasSuffix:@"@chatroom"]) sender = realUsr;
        if (!sender.length && fromUsr.length && ![fromUsr hasSuffix:@"@chatroom"]) sender = fromUsr;
    } else {
        sender = fromUsr;
    }
    if (!sender.length) sender = fromUsr;

    // 判定“在不在指定对象里”时把几个可能的会话字段都放进候选集
    NSMutableArray *candidates = [NSMutableArray array];
    NSArray *pool = @[chatId ?: @"",
                      realUsr ?: @"",
                      toUsr ?: @"", fromUsr ?: @"", sender ?: @"",
                      [context isKindOfClass:[NSString class]] ? context : @""];
    for (id c in pool) {
        if ([c isKindOfClass:[NSString class]] && [c length] && ![candidates containsObject:c]) {
            [candidates addObject:c];
        }
    }

    // ---- 去重：preAdd 与 AddMsg 会对同一条消息各回调一次（相隔毫秒）
    // 键只用「发送人 + 正文」，因为两个 hook 里拿到的会话字段可能不一致
    // 群消息带 "wxid:\n" 前缀，先剥掉再算去重键，否则 preAdd 与 AddMsg 两处的正文
    // 形态不同，会绕过去重、一条消息回两次
    NSString *body = KWStripGroupPrefix(rawContent, fromUsr, sender);
    NSString *dedupe = [NSString stringWithFormat:@"%@|%lu",
                        sender ?: @"", (unsigned long)body.hash];
    if (KWSeenRecently(dedupe)) return;

    // ---- 从这里开始，无论回不回，这条消息都会出现在诊断页
    NSMutableArray *steps = [NSMutableArray array];
    NSMutableDictionary *ev = [NSMutableDictionary dictionary];
    ev[@"ts"]         = @([[NSDate date] timeIntervalSince1970]);
    ev[@"chatId"]     = chatId ?: @"";
    ev[@"chatName"]   = KWResolveName(chatId) ?: chatId;
    ev[@"isGroup"]    = @(isGroup);
    ev[@"senderId"]   = sender ?: @"";
    ev[@"senderName"] = (isSelf ? @"我" : KWResolveName(sender)) ?: sender ?: @"?";
    ev[@"isSelf"]     = @(isSelf);
    ev[@"content"]    = body ?: @"";
    ev[@"outcome"]    = @"skipped";
    ev[@"steps"]      = steps;
    KWDiagAddMessageEvent(ev);

    if (!store.globalEnable) {
        ev[@"reason"] = @"总开关关着（设置页 → 启用关键词回复）";
        return;
    }

    // ---- 时间窗
    unsigned int ct = 0;
    if (KWUIntValue(wrap, @"m_uiCreateTime", &ct) && ct > 0) {
        NSTimeInterval age = [[NSDate date] timeIntervalSince1970] - (NSTimeInterval)ct;
        if (age > 0 && age < 86400 * 7 && !store.timeoutEnable && age > 300.0) {
            ev[@"reason"] = [NSString stringWithFormat:@"消息已经过去 %.0f 秒（超过 5 分钟）", age];
            return;
        }
    }

    // ---- 规则
    NSArray<KWRule *> *rules = [store rules];
    if (rules.count == 0) {
        ev[@"reason"] = @"还没有规则";
        return;
    }

    NSMutableArray *matched = [NSMutableArray array];
    NSString *mainReason = nil;

    for (NSUInteger i = 0; i < rules.count; i++) {
        KWRule *r = rules[i];
        NSString *tag = [NSString stringWithFormat:@"规则%lu「%@」", (unsigned long)(i + 1),
                         r.name.length ? r.name : @"未命名"];

        if (!r.enabled) {
            [steps addObject:[NSString stringWithFormat:@"%@：规则是关闭的", tag]];
            mainReason = @"规则是关闭的";
            continue;
        }
        if (isSelf && !r.allowSelf) {
            [steps addObject:[NSString stringWithFormat:@"%@：这是你自己发的消息，规则没开“允许自己触发”", tag]];
            mainReason = @"自己发的消息不触发";
            continue;
        }
        if (!KWInTimeWindow(r)) {
            [steps addObject:[NSString stringWithFormat:@"%@：不在设定时段 %02ld:%02ld-%02ld:%02ld",
                              tag, (long)r.hour1, (long)r.min1, (long)r.hour2, (long)r.min2]];
            mainReason = @"不在设定时段";
            continue;
        }
        if (r.scope == KWScopePrivate && isGroup) {
            [steps addObject:[NSString stringWithFormat:@"%@：只作用于私聊，这是群消息", tag]];
            mainReason = @"规则只作用于私聊";
            continue;
        }
        if (r.scope == KWScopeGroup && !isGroup) {
            [steps addObject:[NSString stringWithFormat:@"%@：只作用于群聊，这是私聊", tag]];
            mainReason = @"规则只作用于群聊";
            continue;
        }
        if (r.scope == KWScopeInclude) {
            if (!KWListMatches(r.includeUsers, candidates, sender)) {
                [steps addObject:[NSString stringWithFormat:@"%@：%@不在指定对象里（指定了 %lu 个对象）",
                                  tag, ev[@"senderName"], (unsigned long)r.includeUsers.count]];
                mainReason = @"不在指定对象里";
                continue;
            }
        }
        if (KWListMatches(r.excludeUsers, candidates, sender)) {
            [steps addObject:[NSString stringWithFormat:@"%@：%@在排除对象里", tag, ev[@"senderName"]]];
            mainReason = @"在排除对象里";
            continue;
        }

        // 群内身份：指定群 + “群主/管理员” = 只回这两个身份，其他人一律不打扰
        NSInteger role = KWRoleMember;
        if (r.adminMode != KWAdminAny) {
            if (!isGroup) {
                [steps addObject:[NSString stringWithFormat:@"%@：身份过滤只对群聊生效，这是私聊", tag]];
                mainReason = @"身份过滤只对群聊生效";
                continue;
            }
            BOOL resolved = NO, manual = NO;
            role = KWRoleForRule(r, chatId, sender, &resolved, &manual);
            if (!resolved) {
                [steps addObject:[NSString stringWithFormat:
                                  @"%@：读不到本群资料，确认不了 %@ 是不是群主/管理员"
                                  @"（可到规则的「补充管理员」里手动选他）", tag, ev[@"senderName"]]];
                mainReason = @"读不到群资料，确认不了身份";
                continue;
            }
            if (r.adminMode == KWAdminOwner && role < KWRoleOwner) {
                [steps addObject:[NSString stringWithFormat:@"%@：%@ 在群里是%@，规则只回群主",
                                  tag, ev[@"senderName"], KWRoleName(role)]];
                mainReason = [NSString stringWithFormat:@"发送人是%@，规则只回群主", KWRoleName(role)];
                continue;
            }
            if (r.adminMode == KWAdminOwnerAdmin && role < KWRoleAdmin) {
                [steps addObject:[NSString stringWithFormat:@"%@：%@ 在群里是%@，规则只回群主/管理员",
                                  tag, ev[@"senderName"], KWRoleName(role)]];
                mainReason = [NSString stringWithFormat:@"发送人是%@，规则只回群主/管理员", KWRoleName(role)];
                continue;
            }
            if (r.adminMode == KWAdminOwner && role >= KWRoleOwner) {
                [steps addObject:[NSString stringWithFormat:@"%@：%@ 是%@%@，身份通过",
                                  tag, ev[@"senderName"], KWRoleName(role), manual ? @"（手动名单）" : @""]];
            } else if (r.adminMode == KWAdminOwnerAdmin && role >= KWRoleAdmin) {
                [steps addObject:[NSString stringWithFormat:@"%@：%@ 是%@%@，身份通过",
                                  tag, ev[@"senderName"], KWRoleName(role), manual ? @"（手动名单）" : @""]];
            }
        } else if (isGroup && r.adminReplyText.length > 0) {
            BOOL resolved = NO, manual = NO;
            role = KWRoleForRule(r, chatId, sender, &resolved, &manual);
        }

        // 关键词
        NSArray *kws = [r keywordList];
        if (r.searchMode != KWMatchAny && kws.count == 0) {
            [steps addObject:[NSString stringWithFormat:@"%@：规则没填关键词", tag]];
            mainReason = @"规则没填关键词";
            continue;
        }

        NSString *hitKw = nil;
        if (r.searchMode == KWMatchAny) {
            hitKw = @"";
        } else {
            for (NSString *kw in kws) {
                if (KWMatchOne(body, kw, r.searchMode, r.caseSensitive)) { hitKw = kw; break; }
            }
        }
        if (hitKw == nil) {
            [steps addObject:[NSString stringWithFormat:@"%@：没命中关键词（规则词=%@）",
                              tag, [kws componentsJoinedByString:@"|"]]];
            mainReason = @"关键词不匹配";
            continue;
        }

        // 冷却
        NSString *coolKey = [NSString stringWithFormat:@"%@_%@_%ld", sender ?: @"", hitKw, (long)r.searchMode];
        if (r.cooldown > 0) {
            NSTimeInterval last = [store lastHitFor:coolKey];
            if (last > 0 && ([[NSDate date] timeIntervalSince1970] - last) < r.cooldown) {
                [steps addObject:[NSString stringWithFormat:
                                  @"%@：命中关键词「%@」，但 %@ 还在冷却（%ld 秒内不重复回）",
                                  tag, hitKw.length ? hitKw : @"任意", ev[@"senderName"], (long)r.cooldown]];
                mainReason = @"冷却中";
                continue;
            }
        }

        // 一次性
        NSString *onceKey = [NSString stringWithFormat:@"%@_%@_%@", r.ruleId, sender ?: @"", hitKw];
        if (r.oncePerUser && [store hasRepliedOnce:onceKey]) {
            [steps addObject:[NSString stringWithFormat:
                              @"%@：命中关键词「%@」，但已经给 %@ 回过一次（每人只回一次）",
                              tag, hitKw.length ? hitKw : @"任意", ev[@"senderName"]]];
            mainReason = @"这个人已经回过了（每人只回一次）";
            continue;
        }

        [steps addObject:[NSString stringWithFormat:@"%@：命中关键词「%@」✓",
                          tag, hitKw.length ? hitKw : @"任意关键词"]];
        [matched addObject:@{@"rule": r, @"kw": hitKw, @"cool": coolKey,
                             @"once": onceKey, @"role": @(role)}];
        if (!store.hitAll) break;
    }

    if (matched.count == 0) {
        ev[@"reason"] = (rules.count == 1 && mainReason.length)
                      ? mainReason
                      : [NSString stringWithFormat:@"%lu 条规则都没有命中", (unsigned long)rules.count];
        return;
    }

    // ---- 发送
    NSMutableArray *replyTexts = [NSMutableArray array];
    NSMutableArray *ruleNames  = [NSMutableArray array];
    NSUInteger replyCount = 0;

    for (NSDictionary *m in matched) {
        KWRule *r      = m[@"rule"];
        NSString *kw   = m[@"kw"];
        NSString *cool = m[@"cool"];
        NSString *once = m[@"once"];
        NSInteger role = [m[@"role"] integerValue];
        NSString *rn   = r.name.length ? r.name : @"未命名";

        NSString *reply = r.replyText ?: @"";
        if (role >= KWRoleAdmin && r.adminReplyText.length) {
            reply = r.adminReplyText;
        }

        if (r.lineMode) {
            NSArray *lines = [reply componentsSeparatedByCharactersInSet:
                              [NSCharacterSet newlineCharacterSet]];
            NSMutableArray *clean = [NSMutableArray array];
            for (NSString *l in lines) if (l.length) [clean addObject:l];
            if (clean.count == 0) continue;
            NSInteger idx = r.lineCursor % (NSInteger)clean.count;
            reply = clean[idx];
            r.lineCursor = (idx + 1) % (NSInteger)clean.count;

            NSMutableArray *all = [[store rules] mutableCopy];
            for (NSUInteger i = 0; i < all.count; i++) {
                KWRule *x = all[i];
                if ([x.ruleId isEqualToString:r.ruleId]) {
                    x.lineCursor = r.lineCursor;
                    [store replaceRuleAtIndex:i with:x];
                    break;
                }
            }
        }

        NSString *text = KWFillVariables(reply, kw, sender, body);
        if (!text.length) {
            [steps addObject:[NSString stringWithFormat:@"%@：回复内容为空，没发", rn]];
            continue;
        }

        if (r.atSender && isGroup && !isSelf) {
            NSString *nick = KWNickname(sender);
            if (nick.length) text = [NSString stringWithFormat:@"@%@\u2005%@", nick, text];
        }

        // 兜底：同一会话同一规则 1 秒内不重复发
        NSString *guardKey = [NSString stringWithFormat:@"%@|%@", chatId, r.ruleId];
        if (KWJustReplied(guardKey, YES)) {
            [steps addObject:[NSString stringWithFormat:@"%@：1 秒内已经对这条会话回过，防重跳过", rn]];
            continue;
        }

        [store setLastHit:[[NSDate date] timeIntervalSince1970] for:cool];
        if (r.oncePerUser) [store markRepliedOnce:once];

        NSString *sendTo = chatId;
        double delay = r.delaySeconds;
        __block NSString *sendText = text;

        replyCount++;
        [replyTexts addObject:text];
        if (![ruleNames containsObject:rn]) [ruleNames addObject:rn];
        ev[@"keyword"] = kw.length ? kw : @"任意关键词";
        ev[@"delay"] = @(MAX([ev[@"delay"] doubleValue], delay));

        void (^fire)(void) = ^{
            BOOL ok = KWSendTextTo(sendTo, sendText);
            ev[@"sendOK"] = @(ok);
            if (!ok) {
                [steps addObject:[NSString stringWithFormat:@"%@：发送失败（看下面系统日志）", rn]];
            }
        };

        if (delay > 0.05) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), fire);
        } else {
            dispatch_async(dispatch_get_main_queue(), fire);
        }
    }

    if (replyCount > 0) {
        ev[@"outcome"]    = @"replied";
        ev[@"replyCount"] = @(replyCount);
        ev[@"ruleName"]   = [ruleNames componentsJoinedByString:@"、"];
        ev[@"reply"]      = [replyTexts componentsJoinedByString:@"\n---\n"];
    } else if (![ev[@"reason"] length]) {
        ev[@"reason"] = @"命中了规则，但没发出去（内容为空或 1 秒内刚回过）";
    }
}

#pragma mark - 自检

+ (NSArray<NSDictionary *> *)statusLines {
    NSMutableArray *out = [NSMutableArray array];

    NSString *hook = KWDiagHookState();
    BOOL hookOK = [hook containsString:@"✓"];
    [out addObject:@{@"title": @"注入钩子",
                     @"value": hook,
                     @"level": @(hookOK ? 0 : 2)}];

    NSString *local = KWLocalWxid();
    [out addObject:@{@"title": @"本机账号",
                     @"value": local.length ? [NSString stringWithFormat:@"%@（%@）", KWResolveName(local), local]
                                            : @"取不到（可能还没登录）",
                     @"level": @(local.length ? 0 : 1)}];

    KWStore *st = [KWStore shared];
    [out addObject:@{@"title": @"总开关",
                     @"value": st.globalEnable ? @"开" : @"关着 —— 不会回任何消息",
                     @"level": @(st.globalEnable ? 0 : 2)}];
    [out addObject:@{@"title": @"时间限制",
                     @"value": st.timeoutEnable ? @"不限时长" : @"只回 5 分钟内的消息",
                     @"level": @0}];
    [out addObject:@{@"title": @"后台常驻",
                     @"value": KWKeepAliveStateText(),
                     @"level": @0}];
    [out addObject:@{@"title": @"命中模式",
                     @"value": st.hitAll ? @"全部命中都回" : @"只回第一条",
                     @"level": @0}];

    NSArray<KWRule *> *rules = [st rules];
    NSUInteger on = 0;
    for (KWRule *r in rules) if (r.enabled) on++;
    NSString *ruleText = rules.count
        ? [NSString stringWithFormat:@"%lu 条 · 启用 %lu 条", (unsigned long)rules.count, (unsigned long)on]
        : @"还没有规则";
    [out addObject:@{@"title": @"规则",
                     @"value": ruleText,
                     @"level": @(on > 0 ? 0 : (rules.count ? 1 : 2))}];

    return out;
}

+ (NSString *)selfCheck {
    NSMutableString *s = [NSMutableString string];

    [s appendFormat:@"版本      2.2.0\n"];
    [s appendFormat:@"钩子      %@\n", KWDiagHookState()];
    [s appendFormat:@"联系人源  %@\n", [KWContactSource sourceSummary]];

    NSString *wxid = KWLocalWxid();
    [s appendFormat:@"本机 wxid %@\n", wxid.length ? wxid : @"(取不到，可能还没登录)"];

    KWStore *st = [KWStore shared];
    [s appendFormat:@"全局开关  %@\n", st.globalEnable ? @"开" : @"关 ← 关着就不会回任何消息"];
    [s appendFormat:@"时间限制  %@\n", st.timeoutEnable ? @"不限制" : @"超过 300 秒的消息忽略"];
    [s appendFormat:@"命中模式  %@\n", st.hitAll ? @"全部命中" : @"仅第一条"];

    NSArray<KWRule *> *rules = [st rules];
    NSUInteger on = 0;
    for (KWRule *r in rules) if (r.enabled) on++;
    [s appendFormat:@"规则      %lu 条（启用 %lu）\n", (unsigned long)rules.count, (unsigned long)on];

    NSArray *scopes = @[@"全局", @"指定对象", @"仅私聊", @"仅群聊"];
    NSArray *adminModes = @[@"不限", @"仅群主", @"群主+管理员"];
    NSArray *modes = @[@"精确", @"模糊", @"开头", @"结尾", @"任意"];

    for (NSUInteger i = 0; i < rules.count; i++) {
        KWRule *r = rules[i];
        NSString *mode = (r.searchMode >= 0 && r.searchMode < (NSInteger)modes.count) ? modes[r.searchMode] : @"?";
        NSString *scope = (r.scope >= 0 && r.scope < (NSInteger)scopes.count) ? scopes[r.scope] : @"?";
        NSString *am = (r.adminMode >= 0 && r.adminMode < (NSInteger)adminModes.count) ? adminModes[r.adminMode] : @"?";

        [s appendFormat:@"\n#%lu %@  %@\n", (unsigned long)(i + 1),
         r.name.length ? r.name : @"未命名", r.enabled ? @"✓ 启用" : @"✗ 已关闭"];
        [s appendFormat:@"  关键词  %@（%@）\n", r.keywords.length ? r.keywords : @"空", mode];
        [s appendFormat:@"  范围    %@", scope];
        if (r.scope == KWScopeInclude) {
            [s appendFormat:@"（%lu 个）", (unsigned long)r.includeUsers.count];
        }
        [s appendString:@"\n"];
        [s appendFormat:@"  身份    %@ · 自己也触发 %@%@\n", am, r.allowSelf ? @"是" : @"否",
         r.adminUsers.count ? [NSString stringWithFormat:@" · 手动管理员 %lu 人", (unsigned long)r.adminUsers.count] : @""];
        [s appendFormat:@"  回复    %lu 字%@%@\n", (unsigned long)r.replyText.length,
         r.adminReplyText.length ? @" · 管理员专属语" : @"",
         r.delaySeconds > 0 ? [NSString stringWithFormat:@" · 延时 %.1fs", r.delaySeconds] : @""];

        if (r.scope == KWScopeInclude) {
            if (!r.includeUsers.count) {
                [s appendString:@"  ⚠️ 范围选了“指定对象”但一个都没选，永远不会命中\n"];
            }
            for (NSUInteger j = 0; j < r.includeUsers.count; j++) {
                id u = r.includeUsers[j];
                if (![u isKindOfClass:[NSString class]] || ![u length]) continue;
                NSString *name = (j < r.includeNames.count) ? r.includeNames[j] : @"";
                BOOL isRoom = [u hasSuffix:@"@chatroom"];
                id c = KWContactFor(u);
                if (!c) {
                    [s appendFormat:@"  ✗ %@ %@ —— 联系人里查不到，可能是群已解散/号已删\n", u, name];
                    continue;
                }
                [s appendFormat:@"  ✓ %@ %@%@", u, KWResolveName(u), isRoom ? @"（群）" : @"（联系人）"];

                if (isRoom) {
                    NSDictionary *gi = KWGroupInfo(u);
                    if ([gi[@"ok"] boolValue]) {
                        NSArray *a = gi[@"admins"];
                        NSUInteger n = MIN((NSUInteger)3, a.count);
                        NSString *preview = n ? [[a subarrayWithRange:NSMakeRange(0, n)]
                                                 componentsJoinedByString:@","] : @"无";
                        [s appendFormat:@"\n      群主=%@ 管理员=%lu 人[%@%@]", gi[@"owner"],
                         (unsigned long)a.count, preview, a.count > n ? @",…" : @""];
                        if (r.adminMode != KWAdminAny) {
                            [s appendString:@" → 只回群主/管理员"];
                        }
                    } else {
                        [s appendFormat:@"\n      ⚠️ 读不到群资料，身份过滤会跳过这个群；"
                                          "到规则里「补充管理员」手动指定谁能触发"];
                    }
                }
                [s appendString:@"\n"];
            }
        }

        if (r.adminUsers.count) {
            NSMutableArray *an = [NSMutableArray array];
            for (NSUInteger j = 0; j < r.adminUsers.count; j++) {
                NSString *u = r.adminUsers[j];
                if (![u isKindOfClass:[NSString class]] || ![u length]) continue;
                NSString *nm = (j < r.adminNames.count) ? r.adminNames[j] : @"";
                [an addObject:nm.length ? [NSString stringWithFormat:@"%@(%@)", nm, u] : u];
            }
            [s appendFormat:@"  手动管理员 %@\n", [an componentsJoinedByString:@"、"]];
        }
    }
    return s;
}

@end
