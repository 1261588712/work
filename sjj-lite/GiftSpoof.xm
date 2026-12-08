// GiftSpoof.xm — 直播礼物伪装
// 还原自 siwenjiajia.dylib（抖音 41.4.2 / com.ss.iphone.ugc.Aweme）
//
// ── 二进制证据链 ────────────────────────────────────────────────
// 0x4a7960  SJJGiftSpoofInstall()     一次性 objc_getClass 取 10 个类后挂 hook
// 0x528a18  SJJHook(Class, SEL, IMP, ctx)   插件自有替换函数（不是 MobileSubstrate）
// 0x4af924  SJJGiftSpoofActive()      三层判定：静态位 → 设置开关 → 是否在直播间
// 0x4af96c  SJJCallOriginal()         关闭时回原实现
// 0x4aa330  SJJBuildParamModel()      ParamModel 十个 setter 的顺序
// 0x4aa5a0  SJJDispatchFakeGift()     impl 非空走 callWithParamModel:，
//                                     0x4aa5c0 的 cbz x22 表示 impl 为 nil 时回落
//                                     dispatchFakeGiftViewWithModel:
// 0x4a9dc0  SJJBuildGiftMessage()     20 个字段 + isFaked* 三标记
// 0x4aab24  SJJDispatchGiftMessage()
// 0x4b3be0  水印层，读 giftID / giftName
// 0x4afdfc  水印策略：hide_watermark 开关 + 额度计数
// 0x4be6c4  余额伪造点，读 sjj_live_gift_diamonds
// 0x2f3bc0  live_gift_local_config     直播间入口
//
// ── hook 表（selref 0x139f3e0 ~ 0x139f450）─────────────────────
//   IESLiveGiftPanelViewModelSendGiftHelper
//     hasPlentyDiamand:                    恒 YES
//     p_shouldSkipDiamondCheck             恒 YES
//     showLackOfBanlance:                  吞掉余额不足弹窗
//     realToConsumeDiamond                 恒 0
//   IESLiveSendGiftAPIImpl
//     sendGiftWithGiftId:config:count:sendType:sendScene:extra:callback:
//                                          ← 唯一真实出口，改本地派发
//   IESLiveGiveGiftStore
//     sendWithConfig:params:isFirstCombo:callback:
//   IESLiveCreateFakeGiftViewMethodImpl
//     callWithParamModel:completionHandler:  官方假礼物入口
//   IESLiveRebornGiftAnimationStore
//     fakeNodeWithParamModel:              动画节点
//   IESLiveGiftMessageStrategy
//     dispatchGiftMessage:                 公屏消息
//   IESLivePublicScreenDataFlowManager
//     jointAttributedString:withMessage:   聊天区富文本
//
// ── 结论 ──────────────────────────────────────────────────────
// 整个功能 100% 跑在客户端。它拦截本机送礼调用，用抖音自带的
// IESLiveCreateFakeGiftView* 接口渲染动画与消息，网络请求从未发出，
// 主播收不到、服务端无感知、账户不扣钻石。
// isFaked* 三个字段是抖音自己定义的 —— 官方客户端本就留了假礼物通道。

#import "PSConfig.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 类缓存

static Class PSGiftClass(NSString *name) {
    static NSMutableDictionary<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    id hit = cache[name];
    if (hit) return (hit == [NSNull null]) ? Nil : (Class)hit;
    Class c = NSClassFromString(name);
    cache[name] = c ?: (id)[NSNull null];
    return c;
}

#pragma mark - 直播间判定（对应 0x4af924 的第三层）

/// 二进制用弱引用持有直播间 VC，这里遍历窗口栈做等价判断。
/// 前两层是静态位与设置开关，第三层就是「当前是否在直播间」。
static BOOL PSGiftInLiveRoom(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *wins = [NSMutableArray array];
    if (app.windows.count) [wins addObjectsFromArray:app.windows];
    for (UIScene *sc in app.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (![wins containsObject:w]) [wins addObject:w];
        }
    }

    for (UIWindow *w in wins) {
        UIViewController *vc = w.rootViewController;
        int depth = 0;
        while (vc && depth++ < 24) {
            NSString *n = NSStringFromClass([vc class]);
            if ([n containsString:@"LiveRoom"] || [n containsString:@"AWELive"] ||
                [n containsString:@"IESLive"]) return YES;
            if (vc.presentedViewController) vc = vc.presentedViewController;
            else if ([vc isKindOfClass:[UINavigationController class]])
                vc = [(UINavigationController *)vc topViewController];
            else if ([vc isKindOfClass:[UITabBarController class]])
                vc = [(UITabBarController *)vc selectedViewController];
            else break;
        }
    }
    return NO;
}

BOOL PSGiftActive(void) {
    if (!PSPrefBool(kPSGiftEnabled, NO)) return NO;
    return PSGiftInLiveRoom();
}

void PSGiftSetEnabled(BOOL on) {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPSGiftEnabled];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:kPSGiftNotifyState
                                                        object:nil
                                                      userInfo:@{ @"enabled": @(on) }];
}

/// 伪装余额：面板上显示的钻石数（对应 0x4be6c4）
long long PSGiftFakeBalance(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    id v = [d objectForKey:kPSGiftDiamonds];
    if (v) {
        long long n = [v longLongValue];
        if (n > 0) return n;
    }
    return 9999999;
}

#pragma mark - 礼物数据提取

static id PSGiftCurrentItem(id panelModel) {
    return PSFirst(panelModel, @[@"currentSelectedGiftItem",
                                @"realToSendItem",
                                @"selectedItem",
                                @"giftItem"]);
}

static id PSGiftModelOf(id item) {
    return PSFirst(item, @[@"giftModel", @"domainModel"]) ?: item;
}

static NSNumber *PSGiftIDOf(id item) {
    id v = PSFirst(PSGiftModelOf(item), @[@"giftID", @"giftId", @"gift_id"]);
    if (!v) v = PSFirst(item, @[@"giftID", @"giftId"]);
    if ([v isKindOfClass:[NSNumber class]]) return v;
    if ([v respondsToSelector:@selector(longLongValue)]) return @([v longLongValue]);
    return nil;
}

static NSNumber *PSGiftPriceOf(id item) {
    id v = PSFirst(PSGiftModelOf(item), @[@"price", @"diamondCount", @"diamond_count"]);
    if (!v) v = PSValue(item, @"price");
    return [v isKindOfClass:[NSNumber class]] ? v : nil;
}

static NSString *PSGiftNameOf(id item) {
    id v = PSFirst(PSGiftModelOf(item), @[@"giftName", @"gift_name", @"name", @"title"]);
    if (!v) v = PSFirst(item, @[@"giftName", @"title"]);
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

static BOOL PSGiftIsBig(id item) {
    id gm = PSGiftModelOf(item);
    return [PSValue(gm, @"isBigGift") boolValue]
        || [PSValue(gm, @"hasEffects") boolValue]
        || [PSValue(gm, @"isLynxGift") boolValue]
        || [PSValue(gm, @"isInteractiveGift") boolValue];
}

#pragma mark - 当前登录用户（ParamModel 需要 userID 才能正确取头像/昵称）

/// Class 对象不能走 KVC，必须直接用 objc_msgSend 打类方法
static id PSGiftClassGetter(Class c, NSString *sel) {
    if (!c || ![c respondsToSelector:NSSelectorFromString(sel)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)((id)c, NSSelectorFromString(sel));
}

static NSString *PSGiftCurrentUID(void) {
    Class H = PSGiftClass(@"IESLiveGiftPanelViewModelSendGiftHelper");
    if (H) {
        id user = PSGiftClassGetter(H, @"currentLoginUser");
        if (!user) {
            for (NSString *getter in @[@"currentLoginUserWithContext:", @"currentLoginUser"]) {
                if ([H respondsToSelector:NSSelectorFromString(getter)]) {
                    user = ((id (*)(id, SEL, id))objc_msgSend)((id)H,
                                NSSelectorFromString(getter), nil);
                    if (user) break;
                }
            }
        }
        id uid = PSFirst(user, @[@"id_p", @"uid", @"userID"]);
        if (uid) return [uid description];
    }
    // 回退：抖音把当前 uid 缓存在 NSUserDefaults
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    for (NSString *k in @[@"current_uid", @"passport_uid", @"last_login_uid"]) {
        NSString *s = [d objectForKey:k];
        if ([s isKindOfClass:[NSString class]] && s.length) return s;
    }
    return nil;
}

static NSString *PSGiftCurrentSecUID(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *s = [d objectForKey:@"current_sec_uid"];
    if ([s isKindOfClass:[NSString class]] && s.length) return s;
    s = [d objectForKey:@"sec_uid"];
    return [s isKindOfClass:[NSString class]] ? s : nil;
}

#pragma mark - 安全的 KVC 写入
// IESLiveCreateFakeGiftViewParamModel / HTSLiveGiftMessage 在部分版本是 Swift 类，
// 对 Swift 类做 setValue:forKey: 可能抛 NSUnknownKeyException，必须逐字段兜住。

static void PSGiftSet(id obj, NSString *key, id val) {
    if (!obj || !key.length || !val) return;
    @try {
        [obj setValue:val forKey:key];
    } @catch (NSException *e) {
        PSLog(@"kvc set %@ failed: %@", key, e.reason);
    }
}

#pragma mark - ParamModel（对应 0x4aa330 ~ 0x4aa56c）

static id PSGiftBuildParamModel(id item, NSInteger combo) {
    Class PM = PSGiftClass(@"IESLiveCreateFakeGiftViewParamModel");
    if (!PM) return nil;
    id m = [[PM alloc] init];
    if (!m) return nil;

    PSGiftSet(m, @"giftID", PSGiftIDOf(item));
    PSGiftSet(m, @"comboCount", @(MAX(combo, 1)));
    PSGiftSet(m, @"title", (PSGiftNameOf(item) ?: @"礼物"));
    PSGiftSet(m, @"describe", @"本机模拟");
    PSGiftSet(m, @"giftPrice", PSGiftPriceOf(item));

    // 1 = 普通礼物，2 = 大礼物 / 特效礼物
    PSGiftSet(m, @"type", @(PSGiftIsBig(item) ? 2 : 1));

    PSGiftSet(m, @"userID", PSGiftCurrentUID());
    PSGiftSet(m, @"secUserID", PSGiftCurrentSecUID());

    return m;
}

#pragma mark - block 安全调用
// 送礼回调的签名在不同版本间是 (BOOL, NSError*) 或 (id, NSError*)，直接强转会崩。
// 按 BLOCK_HAS_SIGNATURE 里的 type encoding 决定第一个参数怎么传。

typedef struct {
    unsigned long reserved;
    unsigned long size;
    void *rest[1];
} PSBlockDescriptor;

typedef struct {
    void *isa;
    volatile int flags;
    int reserved;
    void *invoke;
    PSBlockDescriptor *descriptor;
} PSBlockLayout;

#define PS_BLOCK_HAS_COPY_DISPOSE (1 << 25)
#define PS_BLOCK_HAS_SIGNATURE    (1 << 30)

static const char *PSBlockSignature(id block) {
    if (!block) return NULL;
    PSBlockLayout *l = (__bridge PSBlockLayout *)block;
    if (!(l->flags & PS_BLOCK_HAS_SIGNATURE)) return NULL;
    uint8_t *desc = (uint8_t *)l->descriptor;
    if (!desc) return NULL;
    uint8_t *p = desc + 2 * sizeof(unsigned long);
    if (l->flags & PS_BLOCK_HAS_COPY_DISPOSE) p += 2 * sizeof(void *);
    const char *sig = *(const char **)p;
    return sig;
}

/// 跳过返回值和 self/_cmd/@? 三个前缀，取第 idx 个显式参数的类型编码
static char PSBlockArgCode(const char *sig, int idx) {
    if (!sig) return 0;
    const char *p = sig;
    int seen = 0;
    while (*p) {
        while (*p == '-' || *p == '+' || *p == ' ') p++;
        // skip qualifiers
        while (*p && strchr("rnNoORVAa", *p)) p++;
        if (!*p) break;
        const char *start = p;
        // 跳过一整个类型
        if (*p == '^') { p++; while (*p == '^') p++; }
        if (*p == '@') {
            p++;
            if (*p == '?') p++;
            else if (*p == 34 /* 双引号 */) { p++; while (*p && *p != 34) p++; if (*p) p++; }
        } else if (*p == '{' || *p == '(' || *p == '[') {
            char open = *p, close = (open == '{') ? '}' : (open == '(' ? ')' : ']');
            int d = 0;
            while (*p) { if (*p == open) d++; else if (*p == close) { d--; if (!d) { p++; break; } } p++; }
        } else if (*p == 'b') {
            p++; while (*p >= '0' && *p <= '9') p++;
        } else {
            p++;
        }
        if (seen == idx) return *start;
        seen++;
        if (seen > idx) break;
    }
    return 0;
}

/// 只调 void 返回、两个参数以内的回调
static void PSGiftCallBlock(id block, BOOL successFlag, id payload) {
    if (!block) return;
    const char *sig = PSBlockSignature(block);
    char c0 = PSBlockArgCode(sig, 2);   // 第一个显式参数
    char c1 = PSBlockArgCode(sig, 3);

    @try {
        if (c0 == 'B' || c0 == 'c') {
            if (c1 == '@') ((void (^)(BOOL, id))block)(successFlag, payload);
            else           ((void (^)(BOOL))block)(successFlag);
        } else if (c0 == '@') {
            if (c1 == '@') ((void (^)(id, id))block)(successFlag ? payload : nil, nil);
            else           ((void (^)(id))block)(successFlag ? payload : nil);
        } else {
            // 拿不到签名：两参数对象版本是最常见形态
            ((void (^)(id, id))block)(successFlag ? (payload ?: @{}) : nil, nil);
        }
    } @catch (NSException *e) {
        PSLog(@"gift callback threw: %@", e.reason);
    }
}

#pragma mark - 派发（对应 0x4aa5a0 / 0x4aa608）

static id PSGiftResolveDispatcher(id anchor) {
    id cur = anchor;
    int depth = 0;
    while (cur && depth++ < 12) {
        if (PSResponds(cur, @"dispatchFakeGiftViewWithModel:") ||
            PSResponds(cur, @"callWithParamModel:completionHandler:")) return cur;
        if ([cur isKindOfClass:[UIView class]]) cur = [(UIView *)cur nextResponder];
        else break;
    }
    return nil;
}

static BOOL PSGiftDispatchFake(id paramModel, id anchor) {
    if (!paramModel) return NO;

    Class Impl = PSGiftClass(@"IESLiveCreateFakeGiftViewMethodImpl");
    if (Impl) {
        id impl = [[Impl alloc] init];
        if (PSResponds(impl, @"callWithParamModel:completionHandler:")) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(
                impl,
                NSSelectorFromString(@"callWithParamModel:completionHandler:"),
                paramModel,
                ^(id result, NSError *completionErr) {
                    if (completionErr) PSLog(@"fake gift error: %@", completionErr);
                });
            return YES;
        }
    }

    // 0x4aa5c0 的 cbz x22：impl 为空时走这条
    id host = PSGiftResolveDispatcher(anchor);
    if (PSResponds(host, @"dispatchFakeGiftViewWithModel:")) {
        PSSend(host, @"dispatchFakeGiftViewWithModel:", paramModel);
        return YES;
    }
    return NO;
}

#pragma mark - 礼物消息（对应 0x4a9dc0 / 0x4aab24）

static id PSGiftBuildMessage(id item, NSInteger combo) {
    Class MsgC = PSGiftClass(@"HTSLiveGiftMessage") ?: PSGiftClass(@"WebcastGiftMessage");
    if (!MsgC) return nil;
    id msg = [[MsgC alloc] init];
    if (!msg) return nil;

    PSGiftSet(msg, @"giftId", PSGiftIDOf(item));
    PSGiftSet(msg, @"giftName", PSGiftNameOf(item));
    PSGiftSet(msg, @"diamondCount", PSGiftPriceOf(item));
    PSGiftSet(msg, @"comboCount", @(MAX(combo, 1)));
    PSGiftSet(msg, @"method", @(1));
    PSGiftSet(msg, @"isShowMsg", @(YES));
    PSGiftSet(msg, @"isFakedNormalGift", @(YES));
    PSGiftSet(msg, @"isFakedInteractiveGift", @(YES));
    PSGiftSet(msg, @"userId", PSGiftCurrentUID());

    if (PSResponds(msg, @"setIsFakedBigGift:")) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(
            msg, NSSelectorFromString(@"setIsFakedBigGift:"), PSGiftIsBig(item));
    }
    return msg;
}

static void PSGiftDispatchMessage(id msg, id anchor) {
    if (!msg) return;
    id host = PSGiftResolveDispatcher(anchor);
    if (PSResponds(host, @"dispatchGiftMessage:")) {
        PSSend(host, @"dispatchGiftMessage:", msg);
    }
}

#pragma mark - 水印层（对应 0x4b3be0）

@interface PSGiftWatermarkView : UIView
@end

@implementation PSGiftWatermarkView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];

        UILabel *tag = [[UILabel alloc] init];
        tag.text = @"本机模拟 · 未真实送出";
        tag.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        tag.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        tag.textAlignment = NSTextAlignmentCenter;
        tag.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.34];
        tag.layer.cornerRadius = 11;
        tag.clipsToBounds = YES;
        tag.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:tag];

        [NSLayoutConstraint activateConstraints:@[
            [tag.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [tag.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [tag.widthAnchor  constraintEqualToConstant:168],
            [tag.heightAnchor constraintEqualToConstant:22],
        ]];
    }
    return self;
}

@end

static const NSInteger kPSGiftWatermarkTag = 0x50534757; // 'PSGW'

/// 对应 0x4afdfc：hide_watermark 开启且有额度时放行一次
static BOOL PSGiftWatermarkNeeded(void) {
    if (PSPrefBool(kPSGiftHideWatermark, NO)) {
        NSInteger quota = PSPrefInt(kPSGiftWatermarkUsage, 0);
        if (quota > 0) {
            PSPrefSetInt(kPSGiftWatermarkUsage, quota - 1);
            return NO;
        }
    }
    return PSPrefBool(kPSGiftWatermark, YES);
}

static void PSGiftAttachWatermark(UIView *host) {
    if (!host) return;
    if (!PSGiftWatermarkNeeded()) return;
    if ([host viewWithTag:kPSGiftWatermarkTag]) return;

    PSGiftWatermarkView *wm = [[PSGiftWatermarkView alloc] initWithFrame:host.bounds];
    wm.tag = kPSGiftWatermarkTag;
    wm.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:wm];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[host viewWithTag:kPSGiftWatermarkTag] removeFromSuperview];
    });
}

static void PSGiftRemoveWatermark(UIView *host) {
    [[host viewWithTag:kPSGiftWatermarkTag] removeFromSuperview];
}

#pragma mark - 对外 API

BOOL PSGiftPlayCurrentSelection(id panelModel, id anchor, NSInteger combo) {
    if (!PSGiftActive()) return NO;
    id item = PSGiftCurrentItem(panelModel);
    if (!item) return NO;

    id param = PSGiftBuildParamModel(item, combo);
    if (!PSGiftDispatchFake(param, anchor)) return NO;

    PSGiftDispatchMessage(PSGiftBuildMessage(item, combo), anchor);

    NSDictionary *info = @{ @"giftID": PSGiftIDOf(item) ?: @0,
                            @"name":   PSGiftNameOf(item) ?: @"" };
    [[NSNotificationCenter defaultCenter] postNotificationName:kPSGiftNotifyRecorded
                                                        object:nil
                                                      userInfo:info];
    return YES;
}

#pragma mark - HOOK: 钻石校验（面板层，4 个方法）

// 整个礼物模块的 hook 放进独立 group：默认不注册，
// 只有设置里开启礼物伪装后才 %init。
// 原因：IESLive* 是直播模块的类，很多在冷启动阶段懒加载或未就绪，
// 过早 hook 会拖住启动流程（表现为卡开屏）。
%group GiftHooks

%hook IESLiveGiftPanelViewModelSendGiftHelper

- (BOOL)hasPlentyDiamand:(id)arg {
    if (PSGiftActive()) return YES;
    return %orig;
}

- (BOOL)p_shouldSkipDiamondCheck {
    if (PSGiftActive()) return YES;
    return %orig;
}

- (void)showLackOfBanlance:(id)arg {
    if (PSGiftActive()) {
        PSLog(@"suppressed balance alert");
        return;
    }
    %orig;
}

- (long long)realToConsumeDiamond {
    if (PSGiftActive()) return 0;
    return %orig;
}

%end

#pragma mark - HOOK: 送礼出口（唯一真正发网络的地方）

%hook IESLiveSendGiftAPIImpl

- (void)sendGiftWithGiftId:(id)giftId
                    config:(id)config
                     count:(NSInteger)count
                  sendType:(NSInteger)sendType
                 sendScene:(NSInteger)sendScene
                     extra:(id)extra
                  callback:(id)callback {
    if (!PSGiftActive()) { %orig; return; }

    id item = PSFirst(config, @[@"giftItem", @"giftModel"]) ?: config;
    if (!item) { %orig; return; }

    // 连击：count 是本次点击数（群连击时 >1）。窗口内继续点击会累加成
    // 一套连击动画；原插件用 associated object 挂 combo context，这里用
    // 等价的进程状态机（first 由 isFirstCombo hook 驱动）。
    NSInteger combo = PSGiftComboTick(NO, count);

    id param = PSGiftBuildParamModel(item, combo);
    BOOL ok = PSGiftDispatchFake(param, self);
    if (!ok) {
        PSGiftComboReset();
        PSLog(@"fake gift unavailable, falling back to orig");
        %orig;
        return;
    }

    PSGiftDispatchMessage(PSGiftBuildMessage(item, combo), self);

    PSLog(@"local gift: id=%@ name=%@ count=%ld combo=%ld",
          PSGiftIDOf(item), PSGiftNameOf(item), (long)count, (long)combo);

    // 伪造成功回调，让 UI 走正常结束流程
    PSGiftCallBlock(callback, YES,
        @{ @"localSpoof": @(YES), @"comboCount": @(combo) });
}

%end

%hook IESLiveGiveGiftStore

- (void)sendWithConfig:(id)config
                params:(id)params
           isFirstCombo:(BOOL)first
              callback:(id)callback {
    if (!PSGiftActive()) { %orig; return; }

    id item = PSFirst(config, @[@"giftItem", @"giftModel"]) ?: PSFirst(params, @[@"giftItem"]);
    if (!item) { %orig; return; }

    // first=YES 就是一轮新连击的起点（二进制里这里会 objc_setAssociatedObject
    // 写入 combo context）。把上下文挂在 config 上，与新版本兼容。
    static char kPSGiftComboCtxKey;
    NSInteger combo = PSGiftComboTick(first, 1);
    objc_setAssociatedObject(config ?: self, &kPSGiftComboCtxKey,
                             @(combo), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!PSGiftDispatchFake(PSGiftBuildParamModel(item, combo), self)) {
        PSGiftComboReset();
        %orig;
        return;
    }
    PSGiftDispatchMessage(PSGiftBuildMessage(item, combo), self);
    PSGiftCallBlock(callback, YES,
        @{ @"localSpoof": @(YES), @"comboCount": @(combo) });
    PSLog(@"local gift via store: %@ first=%d combo=%ld",
          PSGiftNameOf(item), first, (long)combo);
}

%end

#pragma mark - HOOK: 群连击 / 卡组礼物
// 二进制 0x4a7f4c sendGiftWithGroupCount:interceptTracker: 走的是独立通道：
// 组礼物一次送出 N 个，不逐条走 sendGiftWithGiftId。
// 0x4a7e0c pr_showCardGroupConsumeAlertWithName:groupCount:actionBlock:cancelBlock:
// 原本弹二次确认，插件直接执行 actionBlock(YES) 跳过。

%hook IESLiveFantasticGiftGroupSelectionListItem

- (void)sendGiftWithGroupCount:(NSInteger)groupCount
              interceptTracker:(id)tracker {
    if (!PSGiftActive()) { %orig; return; }

    id item = PSFirst(self, @[@"giftItem", @"giftModel", @"selectedGift"]);
    if (!item) { %orig; return; }

    NSInteger combo = PSGiftComboTick(NO, MAX(groupCount, 1));
    if (!PSGiftDispatchFake(PSGiftBuildParamModel(item, combo), self)) {
        PSGiftComboReset();
        %orig;
        return;
    }
    PSGiftDispatchMessage(PSGiftBuildMessage(item, combo), self);
    PSLog(@"group combo: %@ x%ld -> combo=%ld",
          PSGiftNameOf(item), (long)groupCount, (long)combo);
}

- (void)pr_showCardGroupConsumeAlertWithName:(id)name
                                  groupCount:(NSInteger)groupCount
                                 actionBlock:(id)actionBlock
                                cancelBlock:(id)cancelBlock {
    if (PSGiftActive() && actionBlock) {
        PSGiftCallBlock(actionBlock, YES, nil);
        return;
    }
    %orig;
}

- (BOOL)hasPlentyDiamand:(id)arg {
    return PSGiftActive() ? YES : %orig;
}
- (void)showLackOfBanlance:(id)arg {
    if (PSGiftActive()) return;
    %orig;
}
- (long long)realToConsumeDiamond {
    return PSGiftActive() ? 0 : %orig;
}

%end

#pragma mark - HOOK: 公屏与动画

%hook IESLivePublicScreenDataFlowManager

- (id)jointAttributedString:(id)str withMessage:(id)msg {
    id r = %orig;
    if (PSGiftActive() && msg && [r isKindOfClass:[NSMutableAttributedString class]]) {
        NSString *name = PSValue(msg, @"giftName");
        if ([name isKindOfClass:[NSString class]] && name.length) {
            // 连击数后缀：抖音原生会在连击时把 xN 合到同一条消息，
            // 这里补的是模拟器自己的连击计数，避免公屏显示 x1。
            NSString *suffix = @"  ·本机模拟";
            id c = PSFirst(msg, @[@"comboCount", @"giftCount"]);
            NSInteger n = [c respondsToSelector:@selector(integerValue)] ? [c integerValue] : 0;
            if (PSGiftComboEnabled() && n > 1)
                suffix = [NSString stringWithFormat:@"  ·本机模拟 x%ld", (long)n];

            [(NSMutableAttributedString *)r appendAttributedString:
                [[NSAttributedString alloc] initWithString:suffix
                    attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11],
                                  NSForegroundColorAttributeName: [UIColor colorWithWhite:0.75 alpha:1] }]];
        }
    }
    return r;
}

%end

%hook IESLiveRebornGiftAnimationStore

- (id)fakeNodeWithParamModel:(id)param {
    id node = %orig;
    if (PSGiftActive() && node) {
        // 把连击数同步进动画节点，让 xN 连击动画能正确叠加
        id c = PSValue(param, @"comboCount");
        if ([c respondsToSelector:@selector(integerValue)] && [c integerValue] > 1) {
            PSGiftSet(node, @"comboCount", c);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIWindow *w = [UIApplication sharedApplication].windows.firstObject;
            if (w) PSGiftAttachWatermark(w);
        });
    }
    return node;
}

%end

%hook IESLiveRebornGiftAnimationNodeFactory

- (id)fakeNodeWithParamModel:(id)param {
    id node = %orig;
    if (PSGiftActive() && node) {
        id c = PSValue(param, @"comboCount");
        if ([c respondsToSelector:@selector(integerValue)] && [c integerValue] > 1)
            PSGiftSet(node, @"comboCount", c);
    }
    return node;
}

- (id)nodeWithMessage:(id)msg {
    id node = %orig;
    if (PSGiftActive() && node) {
        id c = PSFirst(msg, @[@"comboCount", @"giftCount"]);
        if ([c respondsToSelector:@selector(integerValue)] && [c integerValue] > 1)
            PSGiftSet(node, @"comboCount", c);
    }
    return node;
}

%end

#pragma mark - 直播间浮标入口

static char kPSGiftBtnKey;

@interface PSGiftEntryButton : UIButton
@end

@implementation PSGiftEntryButton

- (void)ps_handleTap {
    self.selected = !self.isSelected;
    [[NSUserDefaults standardUserDefaults] setBool:self.isSelected forKey:kPSGiftLocalConfig];
    if (self.isSelected) {
        PSLog(@"gift spoof: manual overlay on");
        [self ps_flash:self.isSelected ? @"礼物伪装：开" : @"礼物伪装：关"];
    } else {
        PSGiftRemoveWatermark(self.window);
        [self ps_flash:@"礼物伪装：关"];
    }
}

- (void)ps_flash:(NSString *)text {
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 150, 26)];
    tip.text = text;
    tip.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    tip.textColor = [UIColor whiteColor];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
    tip.layer.cornerRadius = 13;
    tip.clipsToBounds = YES;
    UIWindow *w = self.window ?: [UIApplication sharedApplication].windows.firstObject;
    tip.center = CGPointMake(w.bounds.size.width / 2, w.bounds.size.height * 0.28);
    [w addSubview:tip];
    [UIView animateWithDuration:0.3 delay:1.0 options:0 animations:^{
        tip.alpha = 0;
    } completion:^(__unused BOOL done) {
        [tip removeFromSuperview];
    }];
}

@end

static void PSGiftInstallEntry(UIViewController *roomVC) {
    if (!roomVC || !PSInHostApp()) return;
    if (!PSPrefBool(kPSGiftEnabled, NO)) return;
    if (!PSPrefBool(kPSGiftEntryEnabled, YES)) return;

    UIView *stage = roomVC.view;
    if (!stage) return;
    if (objc_getAssociatedObject(stage, &kPSGiftBtnKey)) return;

    PSGiftEntryButton *btn = [PSGiftEntryButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(12, 220, 44, 44);
    btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    btn.layer.cornerRadius = 22;
    btn.titleLabel.font = [UIFont systemFontOfSize:19];
    [btn setTitle:@"🎁" forState:UIControlStateNormal];
    [btn setTitle:@"⏹" forState:UIControlStateSelected];
    [btn addTarget:btn action:@selector(ps_handleTap) forControlEvents:UIControlEventTouchUpInside];
    [stage addSubview:btn];
    objc_setAssociatedObject(stage, &kPSGiftBtnKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    PSLog(@"gift entry installed on %@", NSStringFromClass([roomVC class]));
}

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!PSInHostApp()) return;
    if (!PSPrefBool(kPSGiftEnabled, NO)) return;
    NSString *n = NSStringFromClass([self class]);
    if ([n containsString:@"LiveRoom"] || [n containsString:@"AWELive"] ||
        [n containsString:@"IESLive"]) {
        PSGiftInstallEntry(self);
    }
}

%end

%end   // 结束 %group GiftHooks

%ctor {
    // 礼物伪装默认关闭。只有开启后才注册这一组 hook。
    // 直播类（IESLive*）在冷启动阶段未必就绪，默认不碰它们，
    // 主页伪装可独立工作。
    if (PSPrefBool(kPSGiftEnabled, NO)) {
        %init(GiftHooks);
    }
}
