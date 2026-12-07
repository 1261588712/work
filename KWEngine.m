//
//  KWEngine.m
//

#import "KWEngine.h"
#import "KWStore.h"
#import <UIKit/UIKit.h>

#pragma mark - 微信运行时接口

@interface CMessageWrap : NSObject
- (instancetype)initWithMsgType:(unsigned int)type;
- (unsigned int)m_uiMessageType;
- (unsigned int)m_uiCreateTime;
- (unsigned int)m_uiAppMsgInnerType;
- (NSString *)m_nsContent;
- (NSString *)m_nsFromUsr;
- (NSString *)m_nsToUsr;
- (NSString *)m_nsRealChatUsr;
- (NSString *)m_nsNickName;
- (BOOL)IsChatRoomMessage;
- (BOOL)IsAtMe;
- (void)setM_nsFromUsr:(NSString *)v;
- (void)setM_nsToUsr:(NSString *)v;
- (void)setM_nsContent:(NSString *)v;
- (void)setM_uiStatus:(unsigned int)v;
- (void)setM_uiCreateTime:(unsigned int)v;
@end

@interface CMessageMgr : NSObject
- (void)AddMsg:(NSString *)toUser MsgWrap:(CMessageWrap *)wrap;
@end

@interface MMContext : NSObject
+ (instancetype)activeUserContext;
- (id)getService:(Class)cls;
@end

@interface SettingUtil : NSObject
+ (NSString *)getLocalUsrName:(id)unused;
@end

@interface CContactMgr : NSObject
- (id)getContactByName:(NSString *)name;
@end

#pragma mark - 工具

static NSString *KWLocalWxid(void) {
    Class c = objc_getClass("SettingUtil");
    if (!c) return nil;
    @try {
        return [c getLocalUsrName:nil];
    } @catch (NSException *e) {
        return nil;
    }
}

static id KWContactFor(NSString *wxid) {
    if (!wxid.length) return nil;
    Class ctxCls = objc_getClass("MMContext");
    Class mgrCls = objc_getClass("CContactMgr");
    if (!ctxCls || !mgrCls) return nil;
    @try {
        id ctx = [ctxCls activeUserContext];
        id mgr = [ctx getService:mgrCls];
        if ([mgr respondsToSelector:@selector(getContactByName:)]) {
            return [mgr getContactByName:wxid];
        }
    } @catch (NSException *e) {}
    return nil;
}

static NSString *KWNickname(NSString *wxid) {
    id c = KWContactFor(wxid);
    if (!c) return wxid ?: @"";
    NSString *remark = nil, *nick = nil;
    @try { remark = [c valueForKey:@"m_nsRemark"]; } @catch (NSException *e) {}
    @try { nick   = [c valueForKey:@"m_nsNickName"]; } @catch (NSException *e) {}
    if (remark.length) return remark;
    if (nick.length)   return nick;
    return wxid ?: @"";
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

static BOOL KWUserListContains(NSArray *list, NSString *chatId, NSString *sender) {
    if (![list isKindOfClass:[NSArray class]] || list.count == 0) return NO;
    for (NSString *u in list) {
        if (![u isKindOfClass:[NSString class]] || !u.length) continue;
        if (chatId && [u isEqualToString:chatId]) return YES;
        if (sender && [u isEqualToString:sender]) return YES;
    }
    return NO;
}

#pragma mark - 群身份

// 身份缓存：群管理变动不频繁，避免每条消息都走一遍 KVC
static NSMutableDictionary<NSString *, NSDictionary *> *KWRoleCache(void) {
    static NSMutableDictionary *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

// admins 是微信 CContact 的原生属性，不同版本返回 wxid 数组或 CContact 数组
static BOOL KWAdminListContains(id group, NSString *wxid) {
    id raw = nil;

    @try {
        if ([group respondsToSelector:@selector(admins)]) {
            raw = [group performSelector:@selector(admins)];
        }
    } @catch (NSException *e) {}

    BOOL usable = [raw isKindOfClass:[NSArray class]] ||
                  [raw isKindOfClass:[NSSet class]] ||
                  [raw isKindOfClass:[NSString class]];

    if (!usable) {
        raw = nil;
        for (NSString *k in @[@"m_nsAdminList", @"nsAdminList", @"m_nsAdmin", @"adminList"]) {
            @try {
                id v = [group valueForKey:k];
                if ([v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSSet class]] ||
                    [v isKindOfClass:[NSString class]]) {
                    raw = v;
                    break;
                }
            } @catch (NSException *e) {}
        }
    }
    if (!raw) return NO;

    // 少数版本把管理员拼成一个字符串
    if ([raw isKindOfClass:[NSString class]]) {
        NSString *s = raw;
        for (NSString *sep in @[@",", @";", @"|", @"\n", @" "]) {
            if (![s containsString:sep]) continue;
            for (NSString *p in [s componentsSeparatedByString:sep]) {
                NSString *t = [p stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if ([t isEqualToString:wxid]) return YES;
            }
        }
        return [s isEqualToString:wxid];
    }

    NSArray *list = [raw isKindOfClass:[NSSet class]] ? [raw allObjects] : raw;
    if (!list.count) return NO;

    for (id e in list) {
        if ([e isKindOfClass:[NSString class]]) {
            if ([e isEqualToString:wxid]) return YES;
            continue;
        }
        for (NSString *k in @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"wxid"]) {
            NSString *u = nil;
            @try { u = [e valueForKey:k]; } @catch (NSException *e) {}
            if ([u isKindOfClass:[NSString class]] && [u isEqualToString:wxid]) return YES;
        }
    }
    return NO;
}

// 身份识别失败时的诊断输出，进程内最多 20 条，避免刷屏
static void KWLogRoleMiss(NSString *groupId, NSString *wxid) {
    static NSMutableSet *logged = nil;
    static NSInteger total = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ logged = [NSMutableSet set]; });

    @synchronized (logged) {
        if (total >= 20) return;
        NSString *k = [NSString stringWithFormat:@"%@|%@", groupId, wxid];
        if ([logged containsObject:k]) return;
        [logged addObject:k];
        total++;
        NSLog(@"[KWReply] 未识别为群主/管理员 group=%@ wxid=%@", groupId, wxid);
    }
}

static NSInteger KWResolveRole(NSString *groupId, NSString *wxid) {
    if (!groupId.length || !wxid.length) return KWRoleMember;

    NSMutableDictionary *cache = KWRoleCache();
    NSString *key = [NSString stringWithFormat:@"%@|%@", groupId, wxid];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];

    @synchronized (cache) {
        NSDictionary *c = cache[key];
        if (c && now - [c[@"ts"] doubleValue] < 60.0) return [c[@"role"] integerValue];
    }

    NSInteger role = KWRoleMember;
    id group = KWContactFor(groupId);
    if (group) {
        NSString *owner = nil;
        @try { owner = [group valueForKey:@"m_nsOwner"]; } @catch (NSException *e) {}
        if (![owner isKindOfClass:[NSString class]]) owner = nil;

        if (owner.length && [owner isEqualToString:wxid]) {
            role = KWRoleOwner;
        } else if (KWAdminListContains(group, wxid)) {
            role = KWRoleAdmin;
        }
    }

    if (role == KWRoleMember) KWLogRoleMiss(groupId, wxid);

    @synchronized (cache) {
        if (cache.count > 512) [cache removeAllObjects];
        cache[key] = @{@"role": @(role), @"ts": @(now)};
    }
    return role;
}

#pragma mark - 发送

// 防自触发：刚由本插件发出的文本，5 秒内不参与匹配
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

static BOOL KWSendTextTo(NSString *toUser, NSString *text) {
    if (!toUser.length || !text.length) return NO;
    KWMarkSent(text);
    Class wrapCls = objc_getClass("CMessageWrap");
    Class mgrCls  = objc_getClass("CMessageMgr");
    Class ctxCls  = objc_getClass("MMContext");
    if (!wrapCls || !mgrCls || !ctxCls) return NO;

    @try {
        CMessageWrap *wrap = [[wrapCls alloc] initWithMsgType:1];
        NSString *local = KWLocalWxid();
        if (local) [wrap setM_nsFromUsr:local];
        [wrap setM_nsToUsr:toUser];
        [wrap setM_uiStatus:4];                 // 4 = 发送中
        [wrap setM_nsContent:text];
        [wrap setM_uiCreateTime:(unsigned int)[[NSDate date] timeIntervalSince1970]];

        id ctx = [ctxCls activeUserContext];
        CMessageMgr *mgr = [ctx getService:mgrCls];
        if (![mgr respondsToSelector:@selector(AddMsg:MsgWrap:)]) return NO;
        [mgr AddMsg:toUser MsgWrap:wrap];
        return YES;
    } @catch (NSException *e) {
        NSLog(@"[KWReply] send failed: %@", e);
        return NO;
    }
}

#pragma mark - 引擎

@implementation KWEngine

+ (void)bootstrap {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSLog(@"[KWReply] loaded, conf=%@", @"/var/mobile/Library/Preferences/com.yg.kwreply.plist");
        [[KWStore shared] reload];
    });
}

+ (void)handleWrap:(id)wrapObj {
    if (!wrapObj) return;
    if (![wrapObj isKindOfClass:objc_getClass("CMessageWrap")]) return;
    if (![KWStore shared].globalEnable) return;

    CMessageWrap *wrap = (CMessageWrap *)wrapObj;

    unsigned int msgType = 1;
    @try { msgType = [wrap m_uiMessageType]; } @catch (NSException *e) { return; }
    if (msgType != 1) return;                    // 只处理文本

    NSString *content = nil;
    @try { content = [wrap m_nsContent]; } @catch (NSException *e) { return; }
    if (!content.length) return;
    if (KWIsRecentlySent(content)) return;      // 自己刚发出去的回复，不再匹配

    NSString *fromUsr = nil, *toUsr = nil;
    @try { fromUsr = [wrap m_nsFromUsr]; } @catch (NSException *e) {}
    @try { toUsr   = [wrap m_nsToUsr];   } @catch (NSException *e) {}

    BOOL isGroup = NO;
    @try { isGroup = [wrap IsChatRoomMessage]; } @catch (NSException *e) {}
    if (!isGroup && [toUsr hasSuffix:@"@chatroom"]) isGroup = YES;

    NSString *local = KWLocalWxid();
    BOOL isSelf = (local && fromUsr && [fromUsr isEqualToString:local]);

    // 会话 id：自己发的看 toUsr；别人发的私聊看 fromUsr，群聊看 toUsr
    NSString *chatId = nil;
    if (isSelf)          chatId = toUsr;
    else if (isGroup)    chatId = toUsr;
    else                 chatId = fromUsr;
    if (!chatId.length) chatId = toUsr.length ? toUsr : fromUsr;

    // 发送者（群里是成员 wxid）
    NSString *sender = isSelf ? (local ?: fromUsr) : fromUsr;

    // 时间窗：只回 60 秒内的新消息
    if (![KWStore shared].timeoutEnable) {
        unsigned int ct = 0;
        @try { ct = [wrap m_uiCreateTime]; } @catch (NSException *e) {}
        if (ct > 0) {
            NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
            if (now - (NSTimeInterval)ct > 60.0) return;
        }
    }

    NSArray<KWRule *> *rules = [[KWStore shared] rules];
    if (rules.count == 0) return;

    NSMutableArray *matched = [NSMutableArray array];

    for (KWRule *r in rules) {
        if (!r.enabled) continue;
        if (isSelf && !r.allowSelf) continue;
        if (!KWInTimeWindow(r)) continue;

        // 作用范围
        if (r.scope == KWScopePrivate && isGroup) continue;
        if (r.scope == KWScopeGroup && !isGroup) continue;
        if (r.scope == KWScopeInclude) {
            if (!KWUserListContains(r.includeUsers, chatId, sender)) continue;
        }
        if (KWUserListContains(r.excludeUsers, chatId, sender)) continue;

        // 群内身份：仅群主 / 群主+管理员；或配了专属回复语时判定身份
        NSInteger role = KWRoleMember;
        if (r.adminMode != KWAdminAny) {
            if (!isGroup) continue;                 // 身份过滤只对群聊有意义
            role = KWResolveRole(chatId, sender);
            if (r.adminMode == KWAdminOwner      && role < KWRoleOwner) continue;
            if (r.adminMode == KWAdminOwnerAdmin && role < KWRoleAdmin) continue;
        } else if (isGroup && r.adminReplyText.length > 0) {
            role = KWResolveRole(chatId, sender);   // 仅用于挑选专属话术
        }

        // 关键词匹配
        NSArray *kws = [r keywordList];
        if (r.searchMode != KWMatchAny && kws.count == 0) continue;

        NSString *hitKw = nil;
        if (r.searchMode == KWMatchAny) {
            hitKw = @"";
        } else {
            for (NSString *kw in kws) {
                if (KWMatchOne(content, kw, r.searchMode, r.caseSensitive)) {
                    hitKw = kw;
                    break;
                }
            }
        }
        if (hitKw == nil) continue;

        // 冷却
        NSString *coolKey = [NSString stringWithFormat:@"%@_%@_%ld", sender ?: @"", hitKw, (long)r.searchMode];
        if (r.cooldown > 0) {
            NSTimeInterval last = [[KWStore shared] lastHitFor:coolKey];
            if (last > 0 && ([[NSDate date] timeIntervalSince1970] - last) < r.cooldown) continue;
        }

        // 一次性回复
        NSString *onceKey = [NSString stringWithFormat:@"%@_%@_%@", r.ruleId, sender ?: @"", hitKw];
        if (r.oncePerUser && [[KWStore shared] hasRepliedOnce:onceKey]) continue;

        [matched addObject:@{@"rule": r, @"kw": hitKw, @"cool": coolKey,
                             @"once": onceKey, @"role": @(role)}];
        if (![KWStore shared].hitAll) break;    // 仅第一条
    }

    for (NSDictionary *m in matched) {
        KWRule *r      = m[@"rule"];
        NSString *kw   = m[@"kw"];
        NSString *cool = m[@"cool"];
        NSString *once = m[@"once"];
        NSInteger role = [m[@"role"] integerValue];

        NSString *body = r.replyText ?: @"";
        if (role >= KWRoleAdmin && r.adminReplyText.length) {
            body = r.adminReplyText;            // 管理员/群主走专属话术
        }
        if (r.lineMode) {
            NSArray *lines = [body componentsSeparatedByCharactersInSet:
                              [NSCharacterSet newlineCharacterSet]];
            NSMutableArray *clean = [NSMutableArray array];
            for (NSString *l in lines) if (l.length) [clean addObject:l];
            if (clean.count == 0) continue;
            NSInteger idx = r.lineCursor % (NSInteger)clean.count;
            body = clean[idx];
            r.lineCursor = (idx + 1) % (NSInteger)clean.count;
            // 游标持久化：找到原规则位置写回
            NSMutableArray *all = [[[KWStore shared] rules] mutableCopy];
            for (NSUInteger i = 0; i < all.count; i++) {
                KWRule *x = all[i];
                if ([x.ruleId isEqualToString:r.ruleId]) {
                    x.lineCursor = r.lineCursor;
                    [[KWStore shared] replaceRuleAtIndex:i with:x];
                    break;
                }
            }
        }

        NSString *text = KWFillVariables(body, kw, sender, content);
        if (!text.length) continue;

        if (r.atSender && isGroup && !isSelf) {
            NSString *nick = KWNickname(sender);
            if (nick.length) text = [NSString stringWithFormat:@"@%@\u2005%@", nick, text];
        }

        [[KWStore shared] setLastHit:[[NSDate date] timeIntervalSince1970] for:cool];
        if (r.oncePerUser) [[KWStore shared] markRepliedOnce:once];

        NSString *target = chatId;
        double delay = r.delaySeconds;

        void (^fire)(void) = ^{
            KWSendTextTo(target, text);
        };

        if (delay > 0.05) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), fire);
        } else {
            dispatch_async(dispatch_get_main_queue(), fire);
        }
    }
}

@end
