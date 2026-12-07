//
//  KWEngine.h
//  匹配与发送
//

#import <Foundation/Foundation.h>
#import "KWRule.h"

@interface KWEngine : NSObject

+ (void)bootstrap;
+ (void)handleWrap:(id)wrap;          // 传入 CMessageWrap

@end
