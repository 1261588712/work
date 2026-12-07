//
//  NoAd.dylib — iBox (com.super.tvbox) 2.5.1
//  v8：缓存 bridge 实例 + 伪造 reward 回调
//
//  v6/v7 日志确认的事实：
//    1. playTapped → 0x1001d30b8 → 0x1001d4338 → 0x1001d4718
//         → WindMillRewardVideoAd.initWithRequest: / loadAdData
//         → showAdFromRootViewController:options:      ← 在这里拦
//    2. show 之前 bridge 已经 didLoad，self 就是 delegate 实例
//    3. bridge_didReward 之后 App 立刻进入 0x1001d35bc（播放流程）
//       => didReward 是唯一的解锁信号，didClose 只是收尾
//
//  v8 策略：
//    A. hook bridge.rewardedVideoAdDidLoad: 缓存 ad -> bridge 映射
//    B. hook swift_show：从缓存拿到 bridge，不展示广告，
//       0.25s 后按真实时序补 didVisible → didReward → didClose
//    C. 兜底 hook presentViewController：广告控制器一旦被 present 就拦下
//    D. 崩溃自愈：跳过后写标记，1.5s 无异常才清；下次启动发现标记就进安全模式
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <libkern/OSCacheControl.h>
#import <execinfo.h>
#import <dlfcn.h>
#import <string.h>
#import <stdint.h>

#define LOG_TAG @"[NoAd]"
#define NOAD_VER @"v11"

static const uint64_t kGates[] = {
    0x100b57c74ULL, 0x100b58458ULL, 0x100b5895cULL, 0x100b59668ULL,
    0x100b5a004ULL, 0x100b5aa80ULL, 0x100b5af00ULL,
};
static const uint32_t kPatch = 0x52800000U;
static const int      kGateCount = (int)(sizeof(kGates) / sizeof(kGates[0]));

static NSString *gLogPath = nil;

static void nlog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSLog(@"%@ %@", LOG_TAG, msg);

    if (!gLogPath) {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                              NSUserDomainMask, YES) firstObject];
        if (docs.length) gLogPath = [docs stringByAppendingPathComponent:@"NoAd.log"];
    }
    if (!gLogPath) return;

    static NSDateFormatter *df = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm:ss.SSS";
    });
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:[NSDate date]], msg];

    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
    if (!fh) {
        [line writeToFile:gLogPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } else {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        } @catch (__unused NSException *e) {}
    }
}

static void dump_stack(const char *tag) {
    void *frames[48];
    int n = backtrace(frames, 48);
    nlog(@"--- 栈 [%s] ---", tag);
    for (int i = 0; i < n && i < 14; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            uintptr_t off = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
            const char *b = strrchr(info.dli_fname, '/');
            nlog(@"    #%-2d %-22s + 0x%llx", i, b ? b + 1 : info.dli_fname,
                 (unsigned long long)off);
        }
    }
}

#pragma mark - 门槛补丁（/resolve 流程）

static int patch_all_gates(void) {
    uintptr_t slide = _dyld_get_image_vmaddr_slide(0);
    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    if (!pageSize) pageSize = 16384;

    int okCount = 0;
    for (int i = 0; i < kGateCount; i++) {
        uintptr_t addr = slide + (uintptr_t)kGates[i];
        uint32_t cur = *(volatile uint32_t *)addr;
        if (cur == kPatch) { okCount++; continue; }
        if ((cur & 0xFC000000U) != 0x94000000U) continue;

        vm_address_t page = (vm_address_t)addr & ~((vm_address_t)pageSize - 1);
        kern_return_t kr = vm_protect(mach_task_self(), page, pageSize, false,
                                      VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
        if (kr != KERN_SUCCESS) continue;

        *(volatile uint32_t *)addr = kPatch;
        sys_icache_invalidate((void *)addr, sizeof(uint32_t));
        vm_protect(mach_task_self(), page, pageSize, false, VM_PROT_READ | VM_PROT_EXECUTE);
        if (*(volatile uint32_t *)addr == kPatch) okCount++;
    }
    nlog(@"门槛补丁：%d/%d", okCount, kGateCount);
    return okCount;
}

#pragma mark - ad -> bridge 缓存

#define kCacheN 12
static __unsafe_unretained id gAdCache[kCacheN];
static __unsafe_unretained id gBrCache[kCacheN];
static int gCacheIdx = 0;

static void cache_put(id ad, id br) {
    if (!ad || !br) return;
    for (int i = 0; i < kCacheN; i++) {
        if (gAdCache[i] == ad) { gBrCache[i] = br; return; }
    }
    gAdCache[gCacheIdx] = ad;
    gBrCache[gCacheIdx] = br;
    gCacheIdx = (gCacheIdx + 1) % kCacheN;
}

static id cache_get(id ad) {
    if (!ad) return nil;
    for (int i = 0; i < kCacheN; i++) {
        if (gAdCache[i] == ad) return gBrCache[i];
    }
    return nil;
}

static id cache_last(void) {
    int i = (gCacheIdx - 1 + kCacheN) % kCacheN;
    return gBrCache[i];
}

// 最近一次 didLoad 的 bridge（strong 持有，避免悬空）
static id gLastBridge;

// 只有同时实现 didRewardSuccess + didClose 的才算真 delegate
// （v8 日志证明 WindMillRewardVideoAd.delegate 返回的是 BazyAdxRewardedAd 这类
//  广告平台适配器，它不响应任何回调，必须用 WindMillRewardVideoAdBridge）
static BOOL is_valid_bridge(id b) {
    if (!b) return NO;
    SEL sReward = NSSelectorFromString(@"rewardedVideoAd:didRewardSuccessWithInfo:");
    SEL sClose  = NSSelectorFromString(@"rewardedVideoAdDidClose:");
    return [b respondsToSelector:sReward] && [b respondsToSelector:sClose];
}

// 从 ad 对象上找 delegate：缓存 → 最近 bridge → ivar 扫描 → selector，全部过 valid 检查
static id find_delegate(id ad) {
    if (!ad) return nil;

    id c = cache_get(ad);
    if (is_valid_bridge(c)) { nlog(@"   bridge via cache %p", c); return c; }

    if (is_valid_bridge(gLastBridge)) {
        nlog(@"   bridge via last %p", gLastBridge);
        return gLastBridge;
    }

    // ivar 扫描，找名字含 delegate / listener 的对象
    Class cls = object_getClass(ad);
    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    id found = nil;
    for (unsigned int i = 0; i < n; i++) {
        const char *nm = ivar_getName(ivars[i]);
        if (!nm) continue;
        if (!(strstr(nm, "delegate") || strstr(nm, "Delegate") ||
              strstr(nm, "listener") || strstr(nm, "Listener"))) continue;
        @try {
            id v = object_getIvar(ad, ivars[i]);
            if (is_valid_bridge(v)) { found = v; nlog(@"   bridge via ivar %s", nm); break; }
        } @catch (__unused NSException *e) {}
    }
    if (ivars) free(ivars);
    if (found) return found;

    // 最后才试 selector（可能是 adapter，需要 valid 检查过滤）
    SEL dsel = NSSelectorFromString(@"delegate");
    if ([ad respondsToSelector:dsel]) {
        id d = ((id (*)(id, SEL))objc_msgSend)(ad, dsel);
        if (is_valid_bridge(d)) { nlog(@"   bridge via selector %p", d); return d; }
        nlog(@"   selector 返回 %@ 不是 bridge，丢弃", d ? NSStringFromClass([d class]) : @"nil");
    }

    @try {
        id d = [ad valueForKey:@"delegate"];
        if (is_valid_bridge(d)) { nlog(@"   bridge via KVC %p", d); return d; }
    } @catch (__unused NSException *e) {}

    nlog(@"   !! 没有可用的 bridge");
    return nil;
}

#pragma mark - 伪造回调

// WindMillRewardInfo 是 Swift 类，属性 isCompeltedView（SDK 自己拼错，少个 e）
// 表示「是否完整看完」。App 的 listener 大概率靠它判断，传 nil 会直接 return。
static id make_reward_info(void) {
    static Class infoCls = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        infoCls = NSClassFromString(@"_TtC11WindMillSDK18WindMillRewardInfo");
        if (!infoCls) infoCls = NSClassFromString(@"WindMillRewardInfo");
    });
    if (!infoCls) { nlog(@"   !! WindMillRewardInfo 类未找到"); return nil; }

    id info = nil;
    @try { info = [[infoCls alloc] init]; }
    @catch (NSException *e) { nlog(@"   !! info init 失败: %@", e.reason); return nil; }
    if (!info) return nil;

    @try {
        SEL s = NSSelectorFromString(@"setIsCompeltedView:");
        if ([info respondsToSelector:s]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(info, s, YES);
            nlog(@"   构造 info %p  isCompeltedView=YES", info);
        } else {
            [info setValue:@YES forKey:@"isCompeltedView"];
            nlog(@"   构造 info %p  KVC isCompeltedView=YES", info);
        }
    } @catch (NSException *e) {
        nlog(@"   !! 设置 isCompeltedView 失败: %@", e.reason);
    }
    return info;
}

static void fire_reward(id ad, id bridge) {
    if (!bridge) { nlog(@"   !! bridge 为 nil，无法回调"); return; }
    if (!is_valid_bridge(bridge)) {
        nlog(@"   !! %@ 不是有效 bridge，放弃", NSStringFromClass([bridge class]));
        return;
    }

    // 同一个广告对象 2 秒内只解锁一次；不同广告各自独立
    static __unsafe_unretained id lastAd;
    static NSTimeInterval lastFire = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (ad == lastAd && now - lastFire < 2.0) {
        nlog(@"   同一广告 2s 内已解锁，跳过");
        return;
    }
    lastAd = ad;
    lastFire = now;

    SEL sVisible = NSSelectorFromString(@"rewardedVideoAdDidVisible:");
    SEL sReward  = NSSelectorFromString(@"rewardedVideoAd:didRewardSuccessWithInfo:");
    SEL sFinish  = NSSelectorFromString(@"rewardedVideoAd:didPlayFinishWithError:");
    SEL sClose   = NSSelectorFromString(@"rewardedVideoAdDidClose:");

    nlog(@"   目标 bridge = %@", NSStringFromClass([bridge class]));

    // 诊断：App listener 可能检查广告是否就绪
    SEL sReady = NSSelectorFromString(@"isAdReady");
    if ([ad respondsToSelector:sReady]) {
        BOOL r = ((BOOL (*)(id, SEL))objc_msgSend)(ad, sReady);
        nlog(@"   ad.isAdReady = %d", r);
    }

    if ([bridge respondsToSelector:sVisible]) {
        nlog(@"   → didVisible");
        ((void (*)(id, SEL, id))objc_msgSend)(bridge, sVisible, ad);
    }
    // didPlayFinish 跳过：v10 崩在这一步（bridge 内部会读广告的播放状态，
    // 伪造场景下该状态不存在）。reward 才是解锁信号，这一步对解锁无用。
    if ([bridge respondsToSelector:sReward]) {
        id info = make_reward_info();
        nlog(@"   → didRewardSuccess(info=%p)", info);
        ((void (*)(id, SEL, id, id))objc_msgSend)(bridge, sReward, ad, info);
    }
    if ([bridge respondsToSelector:sClose]) {
        nlog(@"   → didClose");
        ((void (*)(id, SEL, id))objc_msgSend)(bridge, sClose, ad);
    }
    nlog(@"   回调序列完成");
}

#pragma mark - hook 基础设施

static void swizzle(Class cls, NSString *selName, IMP newImp, IMP *outOld) {
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        nlog(@"  ✗ %@ 无方法 %@", NSStringFromClass(cls), selName);
        return;
    }
    if (outOld) *outOld = method_getImplementation(m);
    method_setImplementation(m, newImp);
    nlog(@"  ✓ %@ %@", NSStringFromClass(cls), selName);
}

#pragma mark - 自愈标记

static BOOL gSkipEnabled = YES;

static NSString *flag_path(void) {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                          NSUserDomainMask, YES) firstObject];
    return docs ? [docs stringByAppendingPathComponent:@"noad_trying"] : nil;
}

static void flag_set(void) {
    NSString *p = flag_path();
    if (p) {
        [NOAD_VER writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}

static void flag_clear(void) {
    NSString *p = flag_path();
    if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
}

#pragma mark - hooks

static IMP g_swift_show = NULL;
static IMP g_wind_show = NULL;
static IMP g_present = NULL;
static IMP g_bridge_load = NULL;
static IMP g_bridge_reward = NULL;
static IMP g_bridge_close = NULL;

static id gCurrentAd;

// bridge.rewardedVideoAdDidLoad:  —— 缓存 ad -> bridge
static void hook_bridge_load(id self, SEL _cmd, id ad) {
    gLastBridge = self;
    cache_put(ad, self);
    nlog(@"▶ bridge_didLoad  ad=%p bridge=%p", ad, self);
    if (g_bridge_load) ((void (*)(id, SEL, id))g_bridge_load)(self, _cmd, ad);
}

static void hook_bridge_reward(id self, SEL _cmd, id ad, id info) {
    nlog(@"▶ bridge_didReward  ad=%p info=%p", ad, info);
    if (g_bridge_reward) ((void (*)(id, SEL, id, id))g_bridge_reward)(self, _cmd, ad, info);
}

static void hook_bridge_close(id self, SEL _cmd, id ad) {
    nlog(@"▶ bridge_didClose  ad=%p", ad);
    if (g_bridge_close) ((void (*)(id, SEL, id))g_bridge_close)(self, _cmd, ad);
}

static void hook_swift_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"▶ swift_show  %@  ad=%p", NSStringFromClass([self class]), self);

    gCurrentAd = self;
    id bridge = find_delegate(self);

    if (!gSkipEnabled) {
        nlog(@"   安全模式：正常展示广告");
        if (g_swift_show) ((void (*)(id, SEL, id, id))g_swift_show)(self, _cmd, vc, opts);
        return;
    }

    if (!bridge) {
        nlog(@"   拿不到 bridge，回退正常展示");
        if (g_swift_show) ((void (*)(id, SEL, id, id))g_swift_show)(self, _cmd, vc, opts);
        return;
    }

    nlog(@"★★★ 跳过广告：0.25s 后伪造回调");
    flag_set();

    id ad = self;
    id br = bridge;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        fire_reward(ad, br);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            flag_clear();
            nlog(@"   1.5s 无异常，清除标记");
        });
    });
    // 不调原实现 = 不展示广告
}

static void hook_wind_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"▶ wind_show  %@", NSStringFromClass([self class]));
    if (g_wind_show) ((void (*)(id, SEL, id, id))g_wind_show)(self, _cmd, vc, opts);
}

// 只认明确的广告 SDK 前缀 / "XxxAdYyy" 形式，避免误拦普通弹窗
static BOOL is_ad_controller(NSString *cn) {
    if (!cn.length) return NO;
    static const char *kws[] = {"Reward", "reward", "Splash", "WindMill",
                                "BZi", "CSJ", "GDT", "Sigmob", "BUAd"};
    for (int i = 0; i < (int)(sizeof(kws) / sizeof(kws[0])); i++) {
        if ([cn containsString:[NSString stringWithUTF8String:kws[i]]]) return YES;
    }
    NSRange r = [cn rangeOfString:@"Ad"];
    while (r.location != NSNotFound) {
        NSUInteger after = r.location + r.length;
        if (after < cn.length) {
            unichar c = [cn characterAtIndex:after];
            if (c >= 'A' && c <= 'Z') return YES;
        }
        r = [cn rangeOfString:@"Ad" options:0
                        range:NSMakeRange(after, cn.length - after)];
    }
    return NO;
}

// 兜底：广告控制器一旦被 present 就拦下
static void hook_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, id completion) {
    NSString *cn = vc ? NSStringFromClass([vc class]) : @"nil";

    if (gSkipEnabled && vc && is_ad_controller(cn)) {
        nlog(@"★★★ 拦截 present 广告控制器: %@", cn);
        flag_set();

        id ad = gCurrentAd;
        id br = ad ? find_delegate(ad) : cache_last();
        if (br) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                fire_reward(ad, br);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    flag_clear();
                    nlog(@"   1.5s 无异常，清除标记");
                });
            });
        }
        return;   // 不 present
    }

    if (g_present) ((void (*)(id, SEL, UIViewController *, BOOL, id))g_present)(self, _cmd, vc, animated, completion);
}

static void (*orig_viewDidAppear)(id, SEL, BOOL);
static BOOL gSplashHandled = NO;

static void call_void(id obj, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (obj && [obj respondsToSelector:s]) {
        ((void (*)(id, SEL))objc_msgSend)(obj, s);
    }
}

static void hook_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (orig_viewDidAppear) orig_viewDidAppear(self, _cmd, animated);
    if (gSplashHandled) return;
    gSplashHandled = YES;
    nlog(@"SplashViewController.viewDidAppear -> 0.15s 后关闭");
    __weak id ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id s = ws;
        if (s) call_void(s, @"splashAdDidClose");
    });
}

#pragma mark - 入口

__attribute__((constructor))
static void NoAdInit(void) {
    @autoreleasepool {
        nlog(@"===== NoAd v11 loaded =====");

        NSString *p = flag_path();
        if (p && [[NSFileManager defaultManager] fileExistsAtPath:p]) {
            // 标记里带版本号：旧版本崩了留下的标记不阻塞新版本
            NSString *mark = [NSString stringWithContentsOfFile:p
                                                      encoding:NSUTF8StringEncoding error:NULL];
            if (mark && [mark isEqualToString:NOAD_VER]) {
                gSkipEnabled = NO;
                nlog(@"⚠ 上次跳过后异常退出 → 安全模式（正常展示广告）");
                nlog(@"  删掉 Documents/noad_trying 可重新尝试");
            } else {
                nlog(@"旧版本标记（%@），自动作废", mark ?: @"空");
                [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
            }
        }

        patch_all_gates();

        // 1) bridge（delegate 实例）
        Class bridge = NSClassFromString(@"_TtC11WindMillSDK27WindMillRewardVideoAdBridge");
        if (!bridge) {
            NSArray *cands = @[@"_TtC11WindMillSDK26WindMillRewardVideoAdBridge",
                               @"_TtC11WindMillSDK28WindMillRewardVideoAdBridge"];
            for (NSString *n in cands) {
                bridge = NSClassFromString(n);
                if (bridge) { nlog(@"   bridge 类名命中: %@", n); break; }
            }
        }
        if (!bridge) {
            // 扫所有已加载类，按后缀匹配（最稳）
            int total = objc_getClassList(NULL, 0);
            if (total > 0) {
                Class *all = (Class *)malloc(sizeof(Class) * total);
                total = objc_getClassList(all, total);
                for (int i = 0; i < total; i++) {
                    const char *nm = class_getName(all[i]);
                    if (nm && strstr(nm, "WindMillRewardVideoAdBridge")) {
                        bridge = all[i];
                        nlog(@"   bridge 扫描命中: %s", nm);
                        break;
                    }
                }
                free(all);
            }
        }
        if (bridge) {
            swizzle(bridge, @"rewardedVideoAdDidLoad:", (IMP)hook_bridge_load, &g_bridge_load);
            swizzle(bridge, @"rewardedVideoAd:didRewardSuccessWithInfo:", (IMP)hook_bridge_reward, &g_bridge_reward);
            swizzle(bridge, @"rewardedVideoAdDidClose:", (IMP)hook_bridge_close, &g_bridge_close);
        } else {
            nlog(@"!! WindMillRewardVideoAdBridge 未找到");
        }

        // 2) Swift 广告对象
        Class swiftRV = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
        if (swiftRV) {
            swizzle(swiftRV, @"showAdFromRootViewController:options:", (IMP)hook_swift_show, &g_swift_show);
        } else {
            nlog(@"!! WindMillRewardVideoAd 未找到");
        }

        Class windRV = NSClassFromString(@"WindRewardVideoAd");
        if (windRV) {
            swizzle(windRV, @"showAdFromRootViewController:options:", (IMP)hook_wind_show, &g_wind_show);
        }

        // 3) 开屏
        Class splash = NSClassFromString(@"_TtC6Player20SplashViewController");
        if (splash) {
            swizzle(splash, @"viewDidAppear:", (IMP)hook_viewDidAppear, (IMP *)&orig_viewDidAppear);
        }

        // 4) 兜底 present
        Class vcc = NSClassFromString(@"UIViewController");
        if (vcc) {
            swizzle(vcc, @"presentViewController:animated:completion:", (IMP)hook_present, &g_present);
        }

        nlog(@"===== NoAd v11 ready =====");
    }
}
