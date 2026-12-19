//
//  KWContactSource.h
//  可选对象（联系人与群）枚举 —— 给「搜索添加」选择器供数据
//
//  微信各版本的联系人/会话枚举接口名字不统一，这里按候选接口逐个尝试、
//  谁返回数组就用谁，全部失败时 items 为空，由选择器退回手动输入 / 原生选择器。
//

#import <Foundation/Foundation.h>

@interface KWContactItem : NSObject
@property (nonatomic, copy)   NSString *wxid;
@property (nonatomic, copy)   NSString *name;      // 备注 > 昵称/群名 > wxid
@property (nonatomic, copy)   NSString *nick;      // 昵称 / 群名
@property (nonatomic, copy)   NSString *remark;    // 备注
@property (nonatomic, assign) BOOL      isGroup;
@property (nonatomic, assign) NSInteger recentRank; // 0 = 最近会话第一条；NSIntegerMax = 非最近会话

/// 单个搜索词是否命中（名字 / 备注 / 昵称 / wxid，忽略大小写）
- (BOOL)matchesTerm:(NSString *)term;
@end

@interface KWContactSource : NSObject

/// 全部可选对象（已排除本机账号；最近会话在前，其余按名称排序）
+ (NSArray<KWContactItem *> *)items;

/// 强制下次重新枚举（联系人/群有增删时调）
+ (void)invalidate;

/// 枚举过程的一句话说明（用了哪个接口、各拿到多少），空态与自检用
+ (NSString *)sourceSummary;

@end
