// NoAd.m — iBox (com.super.tvbox) 去广告注入
//
// 目标：
//   1. 开屏广告      SplashViewController
//   2. 每日首次播放  PlayerViewController.showRewardVideoAd
//   3. 兜底           WindMill / CSJ / GDT / KS 聚合层 show 方法
//
// 编译（GitHub Actions macos runner 或任意装了 Xcode 的机器）：
//   xcrun --sdk iphoneos clang -arch arm64 -dynamiclib -O2 \
//     -isysroot $(xcrun --sdk iphoneos --show-sdk-path) \
//     -miphoneos-version-min=12.0 -fobjc-arc \
//     -framework Foundation -framework UIKit \
//     -o NoAd.dylib NoAd.m
//
// 注入后由 TrollStore / TrollFools 安装，不校验签名。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>

// ---------------------------------------------------------------- 日志
// 打开后可在 Console.app 过滤 "NoAd" 看每一条命中，便于一次迭代收敛。
static BOOL kVerbose = YES;
#define LOG(fmt, ...) do { if (kVerbose) NSLog(@"[NoAd] " fmt, ##__VA_ARGS__); } while (0)

// ---------------------------------------------------------------- 基址
// 主二进制 vmaddr 基址固定 0x100000000（非 PIE 偏移），
// 全局字段偏移缓存位于 0x103ddc000 段，实际 ivar 偏移存在那里。
static uintptr_t image_base(void) {
    static uintptr_t b = 0;
    if (!b) b = (uintptr_t)_dyld_get_image_header(0);
    return b;
}

static uintptr_t *global_slot(uint32_t addr) {
    // addr 是主二进制内的绝对 vmaddr（如 0x103ddc000 + 0xd48）
    return (uintptr_t *)(image_base() + (addr - 0x100000000ULL));
}

static size_t field_offset(uint32_t addr) {
    uintptr_t *p = global_slot(addr);
    intptr_t v = (intptr_t)*p;
    if (v == -1 || v == 0) return 0;   // 尚未解析
    return (size_t)v;
}

// ---------------------------------------------------------------- 通用 swizzle
static void swizzle(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { LOG(@"miss -[%@ %@]", cls, NSStringFromSelector(sel)); return; }
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
    LOG(@"hook  -[%@ %@] @%p", cls, NSStringFromSelector(sel), (void *)newImp);
}

static void swizzle_class(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    Method m = class_getClassMethod(cls, sel);
    if (!m) { LOG(@"miss +[%@ %@]", cls, NSStringFromSelector(sel)); return; }
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
    LOG(@"hook  +[%@ %@] @%p", cls, NSStringFromSelector(sel), (void *)newImp);
}

static void call_void(id obj, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (obj && [obj respondsToSelector:s])
        ((void (*)(id, SEL))objc_msgSend)(obj, s);
}

static void call_void_obj(id obj, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (obj && [obj respondsToSelector:s])
        ((void (*)(id, SEL, id))objc_msgSend)(obj, s, arg);
}

static void call_void_obj2(id obj, NSString *selName, id a1, id a2) {
    SEL s = NSSelectorFromString(selName);
    if (obj && [obj respondsToSelector:s])
        ((void (*)(id, SEL, id, id))objc_msgSend)(obj, s, a1, a2);
}

// Swift 类在 ObjC 运行时里的注册名是 mangled 形式，两种都试一遍
static Class find_class(NSString *mangled, NSString *dotted) {
    Class c = NSClassFromString(mangled);
    if (!c) c = NSClassFromString(dotted);
    if (!c) LOG(@"class miss: %@ / %@", mangled, dotted);
    return c;
}

// ================================================================ 1. 开屏
// SplashViewController 的 @objc 回调：
//   splashAdDidLoad: / splashAdDidShow / splashAdDidClose / splashAdDidSkip
// 广告一加载完就立刻走关闭路径，开屏不渲染。
static void (*orig_splashDidLoad)(id, SEL, id);

static void hook_splashDidLoad(id self, SEL _cmd, id ad) {
    LOG(@"splashAdDidLoad -> 立即关闭");
    call_void(self, @"splashAdDidClose");
}

static void (*orig_splashDidShow)(id, SEL);

static void hook_splashDidShow(id self, SEL _cmd) {
    LOG(@"splashAdDidShow -> 立即关闭");
    call_void(self, @"splashAdDidClose");
}

// ================================================================ 2. 每日首次播放
// showRewardVideoAd 是 @objc 薄壳，内部调 Swift 实现。
// 直接不调原实现：先把累计观看时长顶到阈值以上，再触发 reward + close 回调。
//
// 关键字段（来自反汇编 rewardedAdDidReward: @0x1005ff280）：
//   0xd30 段 + 0xd30 -> Bool 已解锁标记（strb w9,#1）
//   0xd48 段 + 0xd48 -> Int  累计观看时长（ms）
// 阈值判断：累计 / 1000 >= config[0x118] 时置位。
#define OFF_FLAG_ADDR 0x103ddc000u
#define OFF_ACC_ADDR  0x103ddc000u
#define OFF_FLAG      0xd30u
#define OFF_ACC       0xd48u
#define FAKE_WATCH_MS 10000000ULL   // 10000 秒，足够越过任何阈值

static void (*orig_reward)(id, SEL, id);

static void hook_reward(id self, SEL _cmd, id info) {
    if (orig_reward) orig_reward(self, _cmd, info);   // 先走原逻辑，顺带解析字段偏移
    size_t off = field_offset(OFF_FLAG_ADDR + OFF_FLAG);
    if (off) {
        *(char *)((char *)self + off) = 1;
        LOG(@"reward -> 强制置位 unlocked @+0x%zx", off);
    } else {
        LOG(@"reward -> 字段偏移未解析");
    }
}

static void (*orig_showReward)(id, SEL);

static void hook_showReward(id self, SEL _cmd) {
    LOG(@"showRewardVideoAd -> 拦截，不渲染广告");

    // 第一遍：触发字段偏移解析
    SEL rew = NSSelectorFromString(@"rewardedAdDidReward:");
    if ([self respondsToSelector:rew])
        ((void (*)(id, SEL, id))objc_msgSend)(self, rew, nil);

    // 把累计时长顶过阈值
    size_t acc = field_offset(OFF_ACC_ADDR + OFF_ACC);
    if (acc) {
        *(unsigned long long *)((char *)self + acc) = FAKE_WATCH_MS;
        LOG(@"累计时长写入 @+0x%zx = %llu", acc, FAKE_WATCH_MS);
        if ([self respondsToSelector:rew])
            ((void (*)(id, SEL, id))objc_msgSend)(self, rew, nil);
    }

    // 关闭回调，让播放流程继续
    call_void(self, @"rewardedAdDidClose");
    LOG(@"showRewardVideoAd -> 已伪造奖励并关闭");
}

// ================================================================ 3. 兜底：聚合层
// 万一上面的 app 层回调改名/改流程，这一层保证广告不渲染。
static void (*orig_wm_splash_loadShow)(id, SEL);

static void hook_wm_splash_loadShow(id self, SEL _cmd) {
    LOG(@"WindMillSplashAd.loadAdAndShow -> 拦截");
    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    if (d) call_void_obj(d, @"splashAdDidClose:", self);
}

static void (*orig_wm_reward_show)(id, SEL, id, id);

static void hook_wm_reward_show(id self, SEL _cmd, id vc, id opt) {
    LOG(@"WindMillRewardVideoAd.showAdFromRootViewController -> 拦截");
    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    if (d) {
        Class infoCls = find_class(@"_TtC11WindMillSDK18WindMillRewardInfo",
                                   @"WindMillSDK.WindMillRewardInfo");
        id info = nil;
        if (infoCls) {
            info = ((id (*)(id, SEL))objc_msgSend)((id)infoCls, NSSelectorFromString(@"alloc"));
            info = ((id (*)(id, SEL))objc_msgSend)(info, NSSelectorFromString(@"init"));
        }
        call_void_obj2(d, @"rewardedVideoAd:didRewardSuccessWithInfo:", self, info);
        call_void_obj(d, @"rewardedVideoAdDidClose:", self);
    }
}

// ================================================================ 装配
__attribute__((constructor))
static void NoAd_init(void) {
    LOG(@"===== NoAd loaded =====");

    Class splash = find_class(@"_TtC6Player20SplashViewController",
                              @"Player.SplashViewController");
    if (splash) {
        swizzle(splash, NSSelectorFromString(@"splashAdDidLoad:"),
                (IMP)hook_splashDidLoad, (IMP *)&orig_splashDidLoad);
        swizzle(splash, NSSelectorFromString(@"splashAdDidShow"),
                (IMP)hook_splashDidShow, (IMP *)&orig_splashDidShow);
    }

    Class player = find_class(@"_TtC6Player20PlayerViewController",
                              @"Player.PlayerViewController");
    if (player) {
        swizzle(player, NSSelectorFromString(@"showRewardVideoAd"),
                (IMP)hook_showReward, (IMP *)&orig_showReward);
        swizzle(player, NSSelectorFromString(@"rewardedAdDidReward:"),
                (IMP)hook_reward, (IMP *)&orig_reward);
    }

    Class wmSplash = find_class(@"_TtC11WindMillSDK16WindMillSplashAd",
                                @"WindMillSDK.WindMillSplashAd");
    if (wmSplash)
        swizzle(wmSplash, NSSelectorFromString(@"loadAdAndShow"),
                (IMP)hook_wm_splash_loadShow, (IMP *)&orig_wm_splash_loadShow);

    Class wmReward = find_class(@"_TtC11WindMillSDK21WindMillRewardVideoAd",
                                @"WindMillSDK.WindMillRewardVideoAd");
    if (wmReward)
        swizzle(wmReward, NSSelectorFromString(@"showAdFromRootViewController:options:"),
                (IMP)hook_wm_reward_show, (IMP *)&orig_wm_reward_show);

    LOG(@"===== NoAd ready =====");
}
