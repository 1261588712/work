// NoAd.m — iBox (com.super.tvbox) 去广告注入  v3
//
// v1/v2 崩溃复盘：
//   v1 直接写 self+0xd30（3376 字节），越过对象边界，踩坏相邻堆。
//   v2 修正了偏移（从全局槽读到 0x70/0x80/0x78/0x48），但仍崩。
//
// v3 的结论：偏移本身没错，错的是「跳过广告展示」这一步。
//   -[PlayerViewController rewardedAdDidClose] 在 unlocked==1 分支里：
//       0x1005ff044  acc = 0
//       0x1005ff048  unlocked = 0
//       0x1005ff05c  bl 0x100c08a64        ← 全局状态访问
//       0x1005ff068  x0 = self[guard@0x48]
//       0x1005ff06c  cbz x0 -> brk #1      ← guard 为 nil 直接断点
//       0x1005ff078  bl 0x100341060        ← 继续播放，参数是 guard
//   0x100341060 依赖广告展示期间建立的一批状态。v2 从没让广告真的走过一遍，
//   直接跳进这里，状态缺失 -> 点播放即崩。
//
// v3 策略：不碰 App 的任何状态字段，不 hook App 自己的方法。
//   让 -[PlayerViewController showRewardVideoAd] 原样跑完（它自己会清零状态、
//   创建 WindMillRewardVideoAd、设置 delegate、调 show），
//   只在 WindMill 的 show 上拦一刀，异步回调 delegate 的
//   rewardedAdDidReward: -> rewardedAdDidClose，让 App 用自己的状态机收尾。
//
//   开屏同理：v2 回调的是 splashAdDidClose:（带冒号），而 App 实现的是
//   splashAdDidClose（无冒号，0x1002fb048）。respondsToSelector 返回 NO，
//   回调静默失败 -> 广告不展示也不关闭 -> 卡到超时才进主界面。
//   v3 用无冒号版本，并且异步调用，避免在 App 的调用栈里重入。
//
// 编译见 .github/workflows/build.yml

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>

static BOOL kVerbose = YES;
#define LOG(fmt, ...) do { if (kVerbose) NSLog(@"[NoAd] " fmt, ##__VA_ARGS__); } while (0)

// ---------------------------------------------------------------- 全局槽
// Swift stored property 偏移表，位于主二进制 0x103ddc000。
// 静态初值：unlocked=0x70  last_ts=0x78  acc=0x80  guard=0x48
#define SLOT_BASE_DELTA  0x3ddc000ULL
#define SLOT_GUARD       0xd08u
#define SLOT_UNLOCKED    0xd30u
#define SLOT_LAST_TS     0xd40u
#define SLOT_ACC         0xd48u

#define FB_GUARD     0x48u
#define FB_UNLOCKED  0x70u
#define FB_LAST_TS   0x78u
#define FB_ACC       0x80u

static uintptr_t image_base(void) {
    static uintptr_t b = 0;
    if (!b) b = (uintptr_t)_dyld_get_image_header(0);
    return b;
}

static size_t slot_off(size_t slot, size_t fallback) {
    uintptr_t *p = (uintptr_t *)(image_base() + SLOT_BASE_DELTA + slot);
    uintptr_t v = *p;
    if (v == 0 || (intptr_t)v < 0 || v > 0x4000) {
        LOG(@"槽 +0x%zx 异常 (0x%lx)，用兜底 0x%zx", slot, (unsigned long)v, fallback);
        return fallback;
    }
    return (size_t)v;
}

static uint8_t *base_of(id obj) {
    return (uint8_t *)(uintptr_t)(__bridge void *)obj;
}

static size_t inst_size(id obj) {
    return class_getInstanceSize(object_getClass(obj));
}

// ---------------------------------------------------------------- swizzle
static void swizzle(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { LOG(@"miss -[%@ %@]", cls, NSStringFromSelector(sel)); return; }
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
    LOG(@"hook  -[%@ %@]", cls, NSStringFromSelector(sel));
}

// 异步调用无参方法，避免在 App 调用栈里重入
static void async_call0(id obj, NSString *selName) {
    if (!obj) { LOG(@"%@ 目标为 nil", selName); return; }
    SEL s = NSSelectorFromString(selName);
    if (![obj respondsToSelector:s]) {
        LOG(@"%@ 不响应 %@", NSStringFromClass([obj class]), selName);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        ((void (*)(id, SEL))objc_msgSend)(obj, s);
        LOG(@"已回调 %@", selName);
    });
}

static void async_call1(id obj, NSString *selName, id arg) {
    if (!obj) { LOG(@"%@ 目标为 nil", selName); return; }
    SEL s = NSSelectorFromString(selName);
    if (![obj respondsToSelector:s]) {
        LOG(@"%@ 不响应 %@", NSStringFromClass([obj class]), selName);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        ((void (*)(id, SEL, id))objc_msgSend)(obj, s, arg);
        LOG(@"已回调 %@", selName);
    });
}

// ================================================================ 1. 开屏
// splashAdDidLoad: 的原实现会把广告视图加进窗口并展示。
// 这里不调原实现，直接异步走关闭路径。
// splashAdDidClose (0x1002fb048) 与 splashAdDidSkip (0x1002fb04c)
// 都跳到 0x1002fa61c：摘除广告视图 -> 进入主界面，不回调 load，无递归。
static void (*orig_splashDidLoad)(id, SEL, id);

static void hook_splashDidLoad(id self, SEL _cmd, id ad) {
    LOG(@"splashAdDidLoad: -> 不展示，异步关闭");
    async_call0(self, @"splashAdDidClose");
}

// 兜底：WindMill 直接调 loadAdAndShow 时同样拦掉。
// 注意 delegate 的方法名是 splashAdDidClose（无冒号）。
static void (*orig_wm_splash_show)(id, SEL);

static void hook_wm_splash_show(id self, SEL _cmd) {
    LOG(@"WindMillSplashAd.loadAdAndShow -> 拦截");
    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    async_call0(d, @"splashAdDidClose");
}

// ================================================================ 2. 激励视频
// 不 hook showRewardVideoAd：让 App 自己清零状态、建广告对象、设 delegate。
// 只拦 WindMill 的展示，然后异步把「看完了」的结果回灌给 delegate。
static void (*orig_wm_reward_show)(id, SEL, id, id);

static __thread int g_rewardDepth = 0;

static void hook_wm_reward_show(id self, SEL _cmd, id vc, id opt) {
    LOG(@"WindMillRewardVideoAd.show -> 拦截");

    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    if (!d) { LOG(@"delegate 为 nil，无法回调"); return; }
    LOG(@"delegate = %@", NSStringFromClass([d class]));

    if (g_rewardDepth > 0) { LOG(@"递归进入，跳过"); return; }
    g_rewardDepth++;

    dispatch_async(dispatch_get_main_queue(), ^{
        size_t sz = inst_size(d);
        uint8_t *base = base_of(d);

        // 1) last_ts 清零。rewardedAdDidReward: 里 delta = now - last_ts，
        //    last_ts=0 时 delta 等于当前时间戳，远超阈值，
        //    acc 直接达标，App 自己的代码会置 unlocked=1。
        size_t offLast = slot_off(SLOT_LAST_TS, FB_LAST_TS);
        if (offLast + 8 <= sz) {
            *(uint64_t *)(base + offLast) = 0;
            LOG(@"last_ts 清零 @+0x%zx", offLast);
        } else {
            LOG(@"last_ts 越界 off=0x%zx size=0x%zx", offLast, sz);
        }

        // 2) 触发 reward，走 App 自己的累计 + 阈值判断 + 置位
        SEL sReward = NSSelectorFromString(@"rewardedAdDidReward:");
        if ([d respondsToSelector:sReward]) {
            ((void (*)(id, SEL, id))objc_msgSend)(d, sReward, nil);
            LOG(@"已触发 rewardedAdDidReward:");
        } else {
            LOG(@"delegate 不响应 rewardedAdDidReward:");
        }

        // 3) 兜底：若 App 因阈值/溢出没置位，这里补一刀
        size_t offFlag = slot_off(SLOT_UNLOCKED, FB_UNLOCKED);
        if (offFlag + 1 <= sz) {
            if (base[offFlag] == 0) {
                base[offFlag] = 1;
                LOG(@"unlocked 未置位，手动补 @+0x%zx", offFlag);
            } else {
                LOG(@"unlocked 已由 App 置位 @+0x%zx", offFlag);
            }
        } else {
            LOG(@"unlocked 越界 off=0x%zx size=0x%zx", offFlag, sz);
        }

        // 4) close 前确认 guard 非 nil，否则 App 内部会 brk #1
        size_t offGuard = slot_off(SLOT_GUARD, FB_GUARD);
        void *guard = NULL;
        if (offGuard + 8 <= sz) guard = *(void **)(base + offGuard);
        LOG(@"guard = %p (off=0x%zx size=0x%zx)", guard, offGuard, sz);

        if (!guard) {
            LOG(@"guard 为 nil，跳过 close 以避免 brk");
            g_rewardDepth--;
            return;
        }

        // 5) 走 App 自己的关闭路径：清零状态 -> 继续播放
        SEL sClose = NSSelectorFromString(@"rewardedAdDidClose");
        if ([d respondsToSelector:sClose]) {
            ((void (*)(id, SEL))objc_msgSend)(d, sClose);
            LOG(@"已触发 rewardedAdDidClose");
        } else {
            LOG(@"delegate 不响应 rewardedAdDidClose");
        }

        g_rewardDepth--;
    });
}

// ================================================================ 装配
__attribute__((constructor))
static void NoAd_init(void) {
    LOG(@"===== NoAd v3 loaded  base=0x%lx =====", (unsigned long)image_base());
    LOG(@"槽值: guard=0x%zx unlocked=0x%zx last=0x%zx acc=0x%zx",
        slot_off(SLOT_GUARD, FB_GUARD),
        slot_off(SLOT_UNLOCKED, FB_UNLOCKED),
        slot_off(SLOT_LAST_TS, FB_LAST_TS),
        slot_off(SLOT_ACC, FB_ACC));

    Class splash = NSClassFromString(@"_TtC6Player20SplashViewController");
    if (!splash) splash = NSClassFromString(@"Player.SplashViewController");
    if (splash) {
        LOG(@"SplashViewController instanceSize = 0x%zx", class_getInstanceSize(splash));
        swizzle(splash, NSSelectorFromString(@"splashAdDidLoad:"),
                (IMP)hook_splashDidLoad, (IMP *)&orig_splashDidLoad);
    } else {
        LOG(@"class miss: SplashViewController");
    }

    Class player = NSClassFromString(@"_TtC6Player20PlayerViewController");
    if (!player) player = NSClassFromString(@"Player.PlayerViewController");
    if (player) {
        LOG(@"PlayerViewController instanceSize = 0x%zx", class_getInstanceSize(player));
    } else {
        LOG(@"class miss: PlayerViewController");
    }

    Class wmSplash = NSClassFromString(@"_TtC11WindMillSDK16WindMillSplashAd");
    if (!wmSplash) wmSplash = NSClassFromString(@"WindMillSDK.WindMillSplashAd");
    if (wmSplash) {
        swizzle(wmSplash, NSSelectorFromString(@"loadAdAndShow"),
                (IMP)hook_wm_splash_show, (IMP *)&orig_wm_splash_show);
    } else {
        LOG(@"class miss: WindMillSplashAd");
    }

    Class wmReward = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
    if (!wmReward) wmReward = NSClassFromString(@"WindMillSDK.WindMillRewardVideoAd");
    if (wmReward) {
        swizzle(wmReward, NSSelectorFromString(@"showAdFromRootViewController:options:"),
                (IMP)hook_wm_reward_show, (IMP *)&orig_wm_reward_show);
    } else {
        LOG(@"class miss: WindMillRewardVideoAd");
    }

    LOG(@"===== NoAd v3 ready =====");
}
