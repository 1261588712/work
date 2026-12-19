//
//  KWRule.m
//

#import "KWRule.h"

@implementation KWRule

- (instancetype)init {
    self = [super init];
    if (self) {
        _ruleId        = [[NSUUID UUID] UUIDString];
        _name          = @"新规则";
        _enabled       = YES;
        _keywords      = @"";
        _searchMode    = KWMatchFuzzy;
        _msgType       = KWMsgText;
        _replyText     = @"";
        _caseSensitive = NO;
        _scope         = KWScopeAll;
        _includeUsers  = @[];
        _excludeUsers  = @[];
        _includeNames  = @[];
        _excludeNames  = @[];
        _adminMode       = KWAdminAny;
        _adminReplyText  = @"";
        _adminUsers      = @[];
        _adminNames      = @[];
        _allowSelf     = YES;   // 1.4.0 起默认也响应自己发的消息
        _timeMode      = 0;
        _hour1         = 8;
        _min1          = 0;
        _hour2         = 23;
        _min2          = 59;
        _delaySeconds  = 0;
        _cooldown      = 0;
        _atSender      = NO;
        _lineMode      = NO;
        _lineCursor    = 0;
        _oncePerUser   = NO;
    }
    return self;
}

+ (instancetype)ruleFromDict:(NSDictionary *)d {
    KWRule *r = [[KWRule alloc] init];
    if (![d isKindOfClass:[NSDictionary class]]) return r;

    if (d[@"ruleId"])        r.ruleId        = [d[@"ruleId"] description];
    if (d[@"name"])          r.name          = [d[@"name"] description];
    if (d[@"keywords"])      r.keywords      = [d[@"keywords"] description];
    if (d[@"replyText"])     r.replyText     = [d[@"replyText"] description];
    if (d[@"enabled"])       r.enabled       = [d[@"enabled"] boolValue];
    if (d[@"searchMode"])    r.searchMode    = [d[@"searchMode"] integerValue];
    if (d[@"msgType"])       r.msgType       = [d[@"msgType"] integerValue];
    if (d[@"caseSensitive"]) r.caseSensitive = [d[@"caseSensitive"] boolValue];
    if (d[@"scope"])         r.scope         = [d[@"scope"] integerValue];
    if (d[@"adminMode"])     r.adminMode     = [d[@"adminMode"] integerValue];
    if (d[@"adminReplyText"]) r.adminReplyText = [d[@"adminReplyText"] description];
    if (d[@"allowSelf"])     r.allowSelf     = [d[@"allowSelf"] boolValue];
    else                     r.allowSelf     = YES;   // 旧数据缺字段时按新默认
    if (d[@"timeMode"])      r.timeMode      = [d[@"timeMode"] integerValue];
    if (d[@"hour1"])         r.hour1         = [d[@"hour1"] integerValue];
    if (d[@"min1"])          r.min1          = [d[@"min1"] integerValue];
    if (d[@"hour2"])         r.hour2         = [d[@"hour2"] integerValue];
    if (d[@"min2"])          r.min2          = [d[@"min2"] integerValue];
    if (d[@"delaySeconds"])  r.delaySeconds  = [d[@"delaySeconds"] doubleValue];
    if (d[@"cooldown"])      r.cooldown      = [d[@"cooldown"] integerValue];
    if (d[@"atSender"])      r.atSender      = [d[@"atSender"] boolValue];
    if (d[@"lineMode"])      r.lineMode      = [d[@"lineMode"] boolValue];
    if (d[@"lineCursor"])    r.lineCursor    = [d[@"lineCursor"] integerValue];
    if (d[@"oncePerUser"])   r.oncePerUser   = [d[@"oncePerUser"] boolValue];

    id inc = d[@"includeUsers"];
    if ([inc isKindOfClass:[NSArray class]]) r.includeUsers = inc;
    id exc = d[@"excludeUsers"];
    if ([exc isKindOfClass:[NSArray class]]) r.excludeUsers = exc;
    id incN = d[@"includeNames"];
    if ([incN isKindOfClass:[NSArray class]]) r.includeNames = incN;
    id excN = d[@"excludeNames"];
    if ([excN isKindOfClass:[NSArray class]]) r.excludeNames = excN;
    id adm = d[@"adminUsers"];
    if ([adm isKindOfClass:[NSArray class]]) r.adminUsers = adm;
    id admN = d[@"adminNames"];
    if ([admN isKindOfClass:[NSArray class]]) r.adminNames = admN;

    return r;
}

- (NSDictionary *)dictRepresentation {
    return @{
        @"ruleId":        self.ruleId ?: @"",
        @"name":          self.name ?: @"",
        @"enabled":       @(self.enabled),
        @"keywords":      self.keywords ?: @"",
        @"searchMode":    @(self.searchMode),
        @"msgType":       @(self.msgType),
        @"replyText":     self.replyText ?: @"",
        @"caseSensitive": @(self.caseSensitive),
        @"scope":         @(self.scope),
        @"includeUsers":  self.includeUsers ?: @[],
        @"excludeUsers":  self.excludeUsers ?: @[],
        @"includeNames":  self.includeNames ?: @[],
        @"excludeNames":  self.excludeNames ?: @[],
        @"adminMode":     @(self.adminMode),
        @"adminReplyText": self.adminReplyText ?: @"",
        @"adminUsers":    self.adminUsers ?: @[],
        @"adminNames":    self.adminNames ?: @[],
        @"allowSelf":     @(self.allowSelf),
        @"timeMode":      @(self.timeMode),
        @"hour1":         @(self.hour1),
        @"min1":          @(self.min1),
        @"hour2":         @(self.hour2),
        @"min2":          @(self.min2),
        @"delaySeconds":  @(self.delaySeconds),
        @"cooldown":      @(self.cooldown),
        @"atSender":      @(self.atSender),
        @"lineMode":      @(self.lineMode),
        @"lineCursor":    @(self.lineCursor),
        @"oncePerUser":   @(self.oncePerUser),
    };
}

- (NSArray<NSString *> *)keywordList {
    if (self.keywords.length == 0) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *s in [self.keywords componentsSeparatedByString:@"|"]) {
        NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [out addObject:t];
    }
    return out;
}

- (NSString *)displaySubtitle {
    NSArray *modes = @[@"精确", @"模糊", @"开头", @"结尾", @"任意"];
    NSString *mode = (self.searchMode >= 0 && self.searchMode < (NSInteger)modes.count)
                   ? modes[self.searchMode] : @"?";
    NSArray *scopes = @[@"全局", @"仅指定", @"仅私聊", @"仅群聊"];
    NSString *scope = (self.scope >= 0 && self.scope < (NSInteger)scopes.count)
                    ? scopes[self.scope] : @"?";
    if (self.scope == KWScopeInclude && self.includeUsers.count) {
        scope = [NSString stringWithFormat:@"指定 %lu 个", (unsigned long)self.includeUsers.count];
    }
    NSString *tag = @"";
    if (self.adminMode == KWAdminOwner)      tag = @" · 仅群主";
    if (self.adminMode == KWAdminOwnerAdmin) tag = @" · 群主+管理员";
    if (self.adminReplyText.length)          tag = [tag stringByAppendingString:@" · 专属语"];
    NSString *kw = self.keywords.length ? self.keywords : @"（未填关键词）";
    if (self.searchMode == 4) kw = @"任意消息";
    if (kw.length > 20) kw = [[kw substringToIndex:20] stringByAppendingString:@"…"];
    return [NSString stringWithFormat:@"%@ · %@%@ · %@", mode, scope, tag, kw];
}

@end
