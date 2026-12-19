//
//  KWStore.h
//  配置读写：CFPreferences 域 com.yg.kwreply
//  （cfprefsd 落到 /var/mobile/Library/Preferences/com.yg.kwreply.plist；
//    app 沙盒内另存一份副本作兜底）
//

#import <Foundation/Foundation.h>
#import "KWRule.h"

@interface KWStore : NSObject

@property (nonatomic, assign) BOOL     globalEnable;
@property (nonatomic, assign) BOOL     timeoutEnable;   // 关闭 60 秒时间窗
@property (nonatomic, assign) BOOL     hitAll;          // YES=全部命中  NO=仅第一条
@property (nonatomic, assign) BOOL     keepAlive;       // 后台常驻：微信退后台仍保活（默认开）

/// 最近一次写盘是否成功。失败时规则只在本次运行内有效。
@property (nonatomic, assign, readonly) BOOL lastSaveOK;

+ (instancetype)shared;

- (NSArray<KWRule *> *)rules;
- (void)setRules:(NSArray<KWRule *> *)rules;

- (void)addRule:(KWRule *)rule;
- (void)removeRuleAtIndex:(NSUInteger)index;
- (void)moveRuleFrom:(NSUInteger)from to:(NSUInteger)to;
- (void)replaceRuleAtIndex:(NSUInteger)index with:(KWRule *)rule;

// 运行时状态（冷却 / 一次性回复）
- (NSTimeInterval)lastHitFor:(NSString *)key;
- (void)setLastHit:(NSTimeInterval)ts for:(NSString *)key;
- (BOOL)hasRepliedOnce:(NSString *)key;
- (void)markRepliedOnce:(NSString *)key;

- (void)reload;
- (void)flush;

@end
