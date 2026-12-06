// NoAd.m — iBox (com.super.tvbox) 去广告注入
//
// 目标：
//   1. 开屏广告      SplashViewController
//   2. 每日首次播放  PlayerViewController.showRewardVideoAd
//   3. 兜底           WindMill 聚合层
//
// 编译（macOS + Xcode，见 .github/workflows/build.yml）：
//   xcrun --sdk iphoneos clang -arch arm64 -dynamiclib -O2 \
//     -isysroot $(xcrun --sdk iphoneos --show-sdk-path) \
//     -miphoneos-version-min=12.0 -fobjc-arc \
//     -framework Foundation -framework UIKit \
//     -o NoAd.dylib NoAd.m
//
// 注入后由 TrollStore 安装，不校验签名。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ---------------------------------------------------------------- 日志
// Console.app 过滤 "NoAd" 可看到每条命中，便于一次迭代收敛。
static BOOL kVerbose = YES;
#define LOG(fmt, ...) do { if (kVerbose) NSLog(@"[NoAd] " fmt, ##__VA_ARGS__); } while (0)

// ---------------------------------------------------------------- 字段偏移
// 来自 2.5.1 主二进制反汇编（rewardedAdDidReward: @0x1005ff280）：
//   strb w9, [x20, #0xd30]   -> Bool  已解锁标记
//   ldr  x?, [x20, #0xd48]   -> Int   累计观看时长(ms)
// 判定：累计 / 1000 >= 阈值 时置位 unlocked。
#define OFF_UNLOCKED  0xd30u
#define OFF_WATCH_MS  0xd48u
#define FAKE_WATCH_MS 10000000ULL   // 10000 秒，越过任何阈值

// ARC 下不能直接把 id 转 char*，统一走 __bridge void* -> uintptr_t 再算地址。
static uint8_t *base_of(id obj) {
    return (uint8_t *)(uintptr_t)(__bridge void *)obj;
}

static BOOL write_byte(id obj, size_t off, uint8_t val) {
    size_t sz = class_getInstanceSize(object_getClass(obj));
    if (off + 1 > sz) { LOG(@"越界 byte off=0x%zx size=0x%zx", off, sz); return NO; }
    base_of(obj)[off] = val;
    return YES;
}

static BOOL write_u64(id obj, size_t off, uint64_t val) {
    size_t sz = class_getInstanceSize(object_getClass(obj));
    if (off + 8 > sz) { LOG(@"越界 u64 off=0x%zx size=0x%zx", off, sz); return NO; }
    *(uint64_t *)(base_of(obj) + off) = val;
    return YES;
}

// ---------------------------------------------------------------- swizzle
static void swizzle(Class cls, SEL sel, IMP newImp, IMP *outOrig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { LOG(@"miss -[%@ %@]", cls, NSStringFromSelector(sel)); return; }
    if (outOrig) *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
    LOG(@"hook  -[%@ %@]", cls, NSStringFromSelector(sel));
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

// Swift 类在 ObjC 运行时的注册名是 mangled 形式，两种都试
static Class find_class(NSString *mangled, NSString *dotted) {
    Class c = NSClassFromString(mangled);
    if (!c) c = NSClassFromString(dotted);
    if (!c) LOG(@"class miss: %@", mangled);
    return c;
}

// ================================================================ 1. 开屏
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
static void (*orig_reward)(id, SEL, id);

static void hook_reward(id self, SEL _cmd, id info) {
    if (orig_reward) orig_reward(self, _cmd, info);
    if (write_byte(self, OFF_UNLOCKED, 1))
        LOG(@"reward -> unlocked 置位 @+0x%x", OFF_UNLOCKED);
}

static void (*orig_showReward)(id, SEL);

static void hook_showReward(id self, SEL _cmd) {
    LOG(@"showRewardVideoAd -> 拦截，不渲染广告");

    // 先把累计时长顶过阈值，再触发一次 reward 让原逻辑自己置位
    SEL rew = NSSelectorFromString(@"rewardedAdDidReward:");
    if (write_u64(self, OFF_WATCH_MS, FAKE_WATCH_MS))
        LOG(@"累计时长 @+0x%x = %llu", OFF_WATCH_MS, FAKE_WATCH_MS);

    if ([self respondsToSelector:rew])
        ((void (*)(id, SEL, id))objc_msgSend)(self, rew, nil);

    // 再兜一次，防止原逻辑未走到置位分支
    write_byte(self, OFF_UNLOCKED, 1);

    call_void(self, @"rewardedAdDidClose");
    LOG(@"showRewardVideoAd -> 已伪造奖励并关闭");
}

// ================================================================ 3. 兜底：聚合层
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
        LOG(@"PlayerViewController instanceSize = 0x%zx", class_getInstanceSize(player));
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
