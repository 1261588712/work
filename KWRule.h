//
//  KWRule.h
//  关键词自动回复 —— 规则模型
//

#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, KWMatchMode) {
    KWMatchExact  = 0,   // 精确
    KWMatchFuzzy  = 1,   // 模糊包含
    KWMatchPrefix = 2,   // 开头
    KWMatchSuffix = 3,   // 结尾
    KWMatchAny    = 4,   // 任意关键词（收到任何文本都触发）
};

typedef NS_ENUM(NSInteger, KWMsgType) {
    KWMsgText      = 0,
    KWMsgImage     = 1,
    KWMsgVideo     = 2,
    KWMsgRedPacket = 3,
    KWMsgPat       = 4,   // 拍一拍
};

typedef NS_ENUM(NSInteger, KWScope) {
    KWScopeAll     = 0,   // 全局
    KWScopeInclude = 1,   // 指定的人/群
    KWScopePrivate = 2,   // 仅私聊
    KWScopeGroup   = 3,   // 仅群聊
};

typedef NS_ENUM(NSInteger, KWAdminMode) {
    KWAdminAny        = 0,   // 不限，群里任何人都触发
    KWAdminOwner      = 1,   // 仅群主
    KWAdminOwnerAdmin = 2,   // 群主 + 管理员
};

// 群内身份等级
typedef NS_ENUM(NSInteger, KWRoleLevel) {
    KWRoleMember = 0,
    KWRoleAdmin  = 1,
    KWRoleOwner  = 2,
};

@interface KWRule : NSObject

@property (nonatomic, copy)   NSString *ruleId;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, assign) BOOL      enabled;
@property (nonatomic, copy)   NSString *keywords;      // 多个用 | 分隔
@property (nonatomic, assign) NSInteger searchMode;
@property (nonatomic, assign) NSInteger msgType;
@property (nonatomic, copy)   NSString *replyText;
@property (nonatomic, assign) BOOL      caseSensitive;
@property (nonatomic, assign) NSInteger scope;
@property (nonatomic, copy)   NSArray  *includeUsers;
@property (nonatomic, copy)   NSArray  *excludeUsers;
@property (nonatomic, copy)   NSArray  *includeNames;   // 与 includeUsers 一一对应的显示名
@property (nonatomic, copy)   NSArray  *excludeNames;
@property (nonatomic, assign) NSInteger adminMode;       // 群内身份过滤
@property (nonatomic, copy)   NSString *adminReplyText;  // 管理员/群主命中时的专属回复
@property (nonatomic, copy)   NSArray  *adminUsers;      // 手动补充的管理员/群主 wxid（选填）
@property (nonatomic, copy)   NSArray  *adminNames;      // 与 adminUsers 一一对应的显示名
@property (nonatomic, assign) BOOL      allowSelf;
@property (nonatomic, assign) NSInteger timeMode;      // 0 全天  1 时段
@property (nonatomic, assign) NSInteger hour1, min1, hour2, min2;
@property (nonatomic, assign) double    delaySeconds;
@property (nonatomic, assign) NSInteger cooldown;      // 同一人两次触发最小间隔
@property (nonatomic, assign) BOOL      atSender;
@property (nonatomic, assign) BOOL      lineMode;      // 逐行回复
@property (nonatomic, assign) NSInteger lineCursor;
@property (nonatomic, assign) BOOL      oncePerUser;

+ (instancetype)ruleFromDict:(NSDictionary *)d;
- (NSDictionary *)dictRepresentation;

- (NSArray<NSString *> *)keywordList;
- (NSString *)displaySubtitle;

@end
