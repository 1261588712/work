//
//  KWEngine.h
//  匹配与发送
//

#import <Foundation/Foundation.h>
#import "KWRule.h"

/// 备注 > 昵称 > 原 id；查不到联系人时原样返回 wxid
FOUNDATION_EXPORT NSString *KWResolveName(NSString *wxid);

/// 本机登录账号 wxid（取不到返回 nil）
FOUNDATION_EXPORT NSString *KWLocalAccountId(void);

/// 联系人 / 群是否能在本地联系人库里查到
FOUNDATION_EXPORT BOOL KWContactKnown(NSString *wxid);

@interface KWEngine : NSObject

+ (void)bootstrap;

/// context 是 hook 收到的第一个参数（会话 id / toUser），仅作兜底
+ (void)handleWrap:(id)wrap context:(id)context;
+ (void)handleWrap:(id)wrap;

/// 诊断页顶部「运行状态」：每项 @{title, value, level}，level 0 正常 / 1 注意 / 2 有问题
+ (NSArray<NSDictionary *> *)statusLines;

/// 每条规则的详细自检文本（诊断页里点进去看 / 复制用）
+ (NSString *)selfCheck;

@end
