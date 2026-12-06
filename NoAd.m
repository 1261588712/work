// NoAd.m — iBox (com.super.tvbox) 去广告注入  v2
//
// v1 崩溃原因（已修）：
//   1. 字段偏移写错。0xd30 / 0xd48 是「全局槽」的地址，不是 self 的偏移。
//      反汇编里是 ldr x8,[slot]; ldr x9,[self,x8]，真实偏移存在槽里。
//      槽初始值：unlocked=0x70  acc=0x80  last_ts=0x78  guard=0x48
//      直接写 self+0xd30 越过对象边界，踩坏相邻堆块 -> 点播放即崩。
//   2. rewardedAdDidClose 在 unlocked==0 时会回调 showRewardVideoAd，
//      而 v1 的 showReward hook 又去调 close，形成无限递归。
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
// Swift stored property 偏移表，位于主二进制 0x103ddc000 起。
// 相对 __TEXT 基址（0x100000000）的偏移是 0x3ddc000。
#define SLOT_BASE_DELTA  0x3ddc000ULL
#define SLOT_UNLOCKED    0xd30u   // -> Bool  已解锁
#define SLOT_LAST_TS     0xd40u   // -> Int64 上次时间戳
#define SLOT_ACC         0xd48u   // -> Int64 累计观看(ms)
#define SLOT_GUARD       0xd08u   // -> 播放上下文对象，close 里 cbz 后 brk

// 静态初始值，槽读不到时兜底
#define FB_UNLOCKED  0x70u
#define FB_LAST_TS   0x78u
#define FB_ACC       0x80u
#define FB_GUARD     0x48u

static uintptr_t image_base(void) {
    static uintptr_t b = 0;
    if (!b) b = (uintptr_t)_dyld_get_image_header(0);
    return b;
}

// 从槽里读字段偏移；值不合理就退回静态值
static size_t slot_off(size_t slot, size_t fallback) {
    uintptr_t *p = (uintptr_t *)(image_base() + SLOT_BASE_DELTA + slot);
    uintptr_t v = *p;
    if (v == 0 || (intptr_t)v < 0 || v > 0x4000) {
        LOG(@"槽 +0x%zx 值异常 (0x%lx)，用兜底 0x%zx", slot, (unsigned long)v, fallback);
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

static BOOL write_byte(id obj, size_t off, uint8_t val) {
    size_t sz = inst_size(obj);
    if (off == 0 || off + 1 > sz) {
        LOG(@"拒绝写入 byte off=0x%zx size=0x%zx", off, sz);
        return NO;
    }
    base_of(obj)[off] = val;
    return YES;
}

static BOOL write_u64(id obj, size_t off, uint64_t val) {
    size_t sz = inst_size(obj);
    if (off == 0 || off + 8 > sz) {
        LOG(@"拒绝写入 u64 off=0x%zx size=0x%zx", off, sz);
        return NO;
    }
    *(uint64_t *)(base_of(obj) + off) = val;
    return YES;
}

static void *read_ptr(id obj, size_t off) {
    size_t sz = inst_size(obj);
    if (off == 0 || off + 8 > sz) return NULL;
    return *(void **)(base_of(obj) + off);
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

static Class find_class(NSString *mangled, NSString *dotted) {
    Class c = NSClassFromString(mangled);
    if (!c) c = NSClassFromString(dotted);
    if (!c) LOG(@"class miss: %@", mangled);
    return c;
}

// ================================================================ 1. 开屏
// splashAdDidClose / splashAdDidSkip 都跳到 0x1002fa61c：
// 清理广告视图 -> 进入主界面，不会回调 load，无递归风险。
static void (*orig_splashDidLoad)(id, SEL, id);

static void hook_splashDidLoad(id self, SEL _cmd, id ad) {
    LOG(@"splashAdDidLoad -> 直接走关闭路径");
    call_void(self, @"splashAdDidClose");
}

static void (*orig_splashDidShow)(id, SEL);

static void hook_splashDidShow(id self, SEL _cmd) {
    LOG(@"splashAdDidShow -> 直接走关闭路径");
    call_void(self, @"splashAdDidClose");
}

// ================================================================ 2. 每日首次播放
static void (*orig_reward)(id, SEL, id);

static void hook_reward(id self, SEL _cmd, id info) {
    if (orig_reward) orig_reward(self, _cmd, info);
    size_t off = slot_off(SLOT_UNLOCKED, FB_UNLOCKED);
    if (write_byte(self, off, 1))
        LOG(@"reward -> unlocked=1 @+0x%zx", off);
}

// 递归保护：close 内部可能回调 showRewardVideoAd
static __thread int g_showDepth = 0;

static void (*orig_showReward)(id, SEL);

static void hook_showReward(id self, SEL _cmd) {
    if (g_showDepth > 0) {
        LOG(@"showRewardVideoAd 递归进入，跳过");
        return;
    }
    g_showDepth++;

    size_t offFlag = slot_off(SLOT_UNLOCKED, FB_UNLOCKED);
    size_t offAcc  = slot_off(SLOT_ACC, FB_ACC);
    size_t offGuard = slot_off(SLOT_GUARD, FB_GUARD);

    LOG(@"showRewardVideoAd -> 拦截  flag@0x%zx acc@0x%zx guard@0x%zx size=0x%zx",
        offFlag, offAcc, offGuard, inst_size(self));

    // 先把状态摆成「刚看完广告」：unlocked=1，acc 归零
    write_byte(self, offFlag, 1);
    write_u64(self, offAcc, 0);

    // rewardedAdDidClose 在 unlocked==1 分支里会 cbz guard; brk #1
    void *guard = read_ptr(self, offGuard);
    LOG(@"guard 字段 = %p", guard);

    if (guard) {
        call_void(self, @"rewardedAdDidClose");
        LOG(@"已触发 rewardedAdDidClose（清零 + 起播）");
    } else {
        LOG(@"guard 为 nil，跳过 close 以避免 brk；仅保留 unlocked=1");
    }

    g_showDepth--;
}

// ================================================================ 3. 兜底：聚合层
static __thread int g_wmDepth = 0;

static void (*orig_wm_splash_loadShow)(id, SEL);

static void hook_wm_splash_loadShow(id self, SEL _cmd) {
    if (g_wmDepth > 0) return;
    g_wmDepth++;
    LOG(@"WindMillSplashAd.loadAdAndShow -> 拦截");
    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    if (d) call_void_obj(d, @"splashAdDidClose:", self);
    g_wmDepth--;
}

static void (*orig_wm_reward_show)(id, SEL, id, id);

static void hook_wm_reward_show(id self, SEL _cmd, id vc, id opt) {
    if (g_wmDepth > 0) return;
    g_wmDepth++;
    LOG(@"WindMillRewardVideoAd.showAdFromRootViewController -> 拦截");
    id d = ((id (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"delegate"));
    if (d) call_void_obj(d, @"rewardedVideoAdDidClose:", self);
    g_wmDepth--;
}

// ================================================================ 装配
__attribute__((constructor))
static void NoAd_init(void) {
    LOG(@"===== NoAd v2 loaded  base=0x%lx =====", (unsigned long)image_base());

    size_t f = slot_off(SLOT_UNLOCKED, FB_UNLOCKED);
    size_t a = slot_off(SLOT_ACC, FB_ACC);
    size_t l = slot_off(SLOT_LAST_TS, FB_LAST_TS);
    size_t g = slot_off(SLOT_GUARD, FB_GUARD);
    LOG(@"解析偏移: unlocked=0x%zx acc=0x%zx last=0x%zx guard=0x%zx", f, a, l, g);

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
        LOG(@"PlayerViewController instanceSize = 0x%zx", class_getInstanceSize(player));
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

    LOG(@"===== NoAd v2 ready =====");
}
