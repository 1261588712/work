//
//  KWDiag.m
//

#import "KWDiag.h"

static const NSUInteger KWDiagMaxMessages = 200;
static const NSUInteger KWDiagMaxSysLogs  = 80;

static NSMutableArray<NSDictionary *> *KWDiagMsgs(void) {
    static NSMutableArray *a = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ a = [NSMutableArray arrayWithCapacity:64]; });
    return a;
}

static NSMutableArray<NSString *> *KWDiagSys(void) {
    static NSMutableArray *a = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ a = [NSMutableArray arrayWithCapacity:32]; });
    return a;
}

static NSString *KWDiagHook = @"未安装";

void KWDiagSetHookState(NSString *state) {
    @synchronized (KWDiagMsgs()) {
        KWDiagHook = [state copy] ?: @"未安装";
    }
}

NSString *KWDiagHookState(void) {
    NSString *s;
    @synchronized (KWDiagMsgs()) { s = KWDiagHook; }
    return s ?: @"未安装";
}

#pragma mark - 写入

void KWDiagLog(NSString *fmt, ...) {
    if (!fmt) return;
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!body) return;

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"%@  %@", [df stringFromDate:[NSDate date]], body];

    NSMutableArray *buf = KWDiagSys();
    @synchronized (buf) {
        [buf addObject:line];
        while (buf.count > KWDiagMaxSysLogs) [buf removeObjectAtIndex:0];
    }
    NSLog(@"[KWReply] %@", body);
}

void KWDiagAddMessageEvent(NSMutableDictionary *ev) {
    if (![ev isKindOfClass:[NSMutableDictionary class]]) return;
    NSMutableArray *buf = KWDiagMsgs();
    @synchronized (buf) {
        [buf addObject:ev];
        while (buf.count > KWDiagMaxMessages) [buf removeObjectAtIndex:0];
    }
}

void KWDiagClear(void) {
    NSMutableArray *m = KWDiagMsgs();
    @synchronized (m) { [m removeAllObjects]; }
    NSMutableArray *s = KWDiagSys();
    @synchronized (s) { [s removeAllObjects]; }
}

NSUInteger KWDiagCount(void) {
    NSMutableArray *buf = KWDiagMsgs();
    NSUInteger n;
    @synchronized (buf) { n = buf.count; }
    return n;
}

NSArray<NSDictionary *> *KWDiagMessageEvents(void) {
    NSMutableArray *buf = KWDiagMsgs();
    NSArray *copy;
    @synchronized (buf) { copy = [buf copy]; }
    return copy ?: @[];
}

NSArray<NSString *> *KWDiagSysLogs(void) {
    NSMutableArray *buf = KWDiagSys();
    NSArray *copy;
    @synchronized (buf) { copy = [buf copy]; }
    return copy ?: @[];
}

#pragma mark - 文本格式化

static NSString *KWDiagShort(NSString *s, NSUInteger max) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    if (s.length <= max) return s;
    return [[s substringToIndex:max] stringByAppendingString:@"…"];
}

static NSString *KWDiagOneLine(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    NSString *t = [s stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    t = [t stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "];
    return t;
}

static NSString *KWDiagTimeText(NSString *fmt, NSTimeInterval ts) {
    NSDate *d = ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : [NSDate date];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = fmt;
    return [df stringFromDate:d];
}

static BOOL KWDiagReplied(NSDictionary *ev) {
    return [ev[@"outcome"] isEqualToString:@"replied"];
}

NSString *KWDiagEventHeadline(NSDictionary *ev) {
    if (![ev isKindOfClass:[NSDictionary class]]) return @"";

    BOOL isGroup = [ev[@"isGroup"] boolValue];
    NSString *chat   = [ev[@"chatName"] length] ? ev[@"chatName"] : (ev[@"chatId"] ?: @"?");
    NSString *sender = [ev[@"senderName"] length] ? ev[@"senderName"] : (ev[@"senderId"] ?: @"?");
    NSString *body   = KWDiagOneLine(ev[@"content"]);
    NSString *shortBody = KWDiagShort(body, 60);

    if (isGroup) {
        return [NSString stringWithFormat:@"群「%@」%@：%@", chat, sender, shortBody];
    }
    if ([ev[@"isSelf"] boolValue]) {
        return [NSString stringWithFormat:@"私聊「%@」（我发的）：%@", chat, shortBody];
    }
    return [NSString stringWithFormat:@"%@：%@", chat, shortBody];
}

NSString *KWDiagEventResultLine(NSDictionary *ev) {
    if (![ev isKindOfClass:[NSDictionary class]]) return @"";

    if (KWDiagReplied(ev)) {
        NSMutableString *s = [NSMutableString stringWithString:@"✓ 已回复"];
        NSString *rule = ev[@"ruleName"];
        if ([rule isKindOfClass:[NSString class]] && rule.length) {
            [s appendFormat:@" · 规则「%@」", rule];
        }
        NSInteger n = [ev[@"replyCount"] integerValue];
        if (n > 1) [s appendFormat:@" ×%ld", (long)n];
        if (ev[@"sendOK"] && ![ev[@"sendOK"] boolValue]) [s appendString:@" · 但发送失败"];
        return s;
    }

    NSString *reason = ev[@"reason"];
    if ([reason isKindOfClass:[NSString class]] && reason.length) {
        return [NSString stringWithFormat:@"✗ 未回复 · %@", reason];
    }
    return @"✗ 未回复";
}

NSString *KWDiagEventDetailText(NSDictionary *ev) {
    if (![ev isKindOfClass:[NSDictionary class]]) return @"";

    NSMutableString *s = [NSMutableString string];
    BOOL isGroup = [ev[@"isGroup"] boolValue];
    NSString *chatName = ev[@"chatName"] ?: @"";
    NSString *chatId   = ev[@"chatId"] ?: @"";

    [s appendFormat:@"时间        %@\n", KWDiagTimeText(@"yyyy-MM-dd HH:mm:ss", [ev[@"ts"] doubleValue])];
    [s appendFormat:@"会话        %@「%@」\n", isGroup ? @"群" : @"私聊",
     chatName.length ? chatName : chatId];
    if (chatId.length) [s appendFormat:@"会话 id     %@\n", chatId];

    NSString *senderName = ev[@"senderName"] ?: @"?";
    NSString *senderId   = ev[@"senderId"] ?: @"";
    [s appendFormat:@"发送人      %@%@\n", senderName,
     [ev[@"isSelf"] boolValue] ? @"（我自己）" : @""];
    if (senderId.length && !(isGroup == NO && [senderId isEqualToString:chatId])) {
        [s appendFormat:@"发送人 id   %@\n", senderId];
    }
    [s appendFormat:@"消息内容    %@\n", ev[@"content"] ?: @""];

    [s appendString:@"────────────────────\n"];
    if (KWDiagReplied(ev)) {
        [s appendString:@"结论        已回复\n"];
        if ([ev[@"ruleName"] length])  [s appendFormat:@"使用规则    %@\n", ev[@"ruleName"]];
        if ([ev[@"keyword"] length])   [s appendFormat:@"命中关键词  %@\n", ev[@"keyword"]];
        if ([ev[@"reply"] length])     [s appendFormat:@"回复内容    %@\n", ev[@"reply"]];
        if (ev[@"delay"] && [ev[@"delay"] doubleValue] > 0) {
            [s appendFormat:@"延时        %.1f 秒\n", [ev[@"delay"] doubleValue]];
        }
        if (ev[@"sendOK"]) {
            [s appendFormat:@"发送结果    %@\n", [ev[@"sendOK"] boolValue] ? @"成功" : @"失败（原因见系统日志）"];
        } else {
            [s appendString:@"发送结果    等待发送…\n"];
        }
    } else {
        [s appendString:@"结论        未回复\n"];
        if ([ev[@"reason"] length]) [s appendFormat:@"原因        %@\n", ev[@"reason"]];
    }

    NSArray *steps = ev[@"steps"];
    if ([steps isKindOfClass:[NSArray class]] && steps.count) {
        [s appendString:@"\n判定过程\n"];
        for (NSString *st in steps) {
            [s appendFormat:@"  · %@\n", st];
        }
    }
    return s;
}

NSString *KWDiagPlainText(void) {
    NSMutableString *s = [NSMutableString string];

    NSArray<NSDictionary *> *evs = KWDiagMessageEvents();
    [s appendFormat:@"【消息记录】共 %lu 条（新 → 旧）\n", (unsigned long)evs.count];
    if (!evs.count) {
        [s appendString:@"（还没有消息。装上后在会话里发一条消息，再回来刷新）\n"];
    }
    for (NSDictionary *ev in [evs reverseObjectEnumerator]) {
        [s appendFormat:@"%@  %@\n", KWDiagTimeText(@"MM-dd HH:mm:ss", [ev[@"ts"] doubleValue]),
         KWDiagEventHeadline(ev)];
        [s appendFormat:@"    %@\n", KWDiagEventResultLine(ev)];
        if ([ev[@"reply"] length]) {
            [s appendFormat:@"    回复：%@\n", KWDiagOneLine(ev[@"reply"])];
        }
        NSArray *steps = ev[@"steps"];
        if ([steps isKindOfClass:[NSArray class]] && steps.count) {
            for (NSString *st in steps) [s appendFormat:@"      · %@\n", st];
        }
    }

    NSArray<NSString *> *sys = KWDiagSysLogs();
    [s appendFormat:@"\n【系统】共 %lu 条（新 → 旧）\n", (unsigned long)sys.count];
    if (!sys.count) [s appendString:@"（空）\n"];
    for (NSString *line in [sys reverseObjectEnumerator]) {
        [s appendFormat:@"%@\n", line];
    }
    return s;
}
