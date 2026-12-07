//
//  KWEngine.h
//  匹配与发送
//

#import <Foundation/Foundation.h>
#import "KWRule.h"

@interface KWEngine : NSObject

+ (void)bootstrap;

/// context 是 hook 收到的第一个参数（会话 id / toUser），仅作兜底
+ (void)handleWrap:(id)wrap context:(id)context;
+ (void)handleWrap:(id)wrap;

/// 设置页“诊断”用的环境自检文本
+ (NSString *)selfCheck;

@end
