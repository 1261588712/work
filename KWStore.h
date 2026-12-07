//
//  KWStore.h
//  配置读写：/var/mobile/Library/Preferences/com.yg.kwreply.plist
//

#import <Foundation/Foundation.h>
#import "KWRule.h"

@interface KWStore : NSObject

@property (nonatomic, assign) BOOL     globalEnable;
@property (nonatomic, assign) BOOL     timeoutEnable;   // 关闭 60 秒时间窗
@property (nonatomic, assign) BOOL     hitAll;          // YES=全部命中  NO=仅第一条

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
