//
//  NoAd.dylib — iBox (com.super.tvbox) 2.5.1
//  v6：诊断版 —— 全链路埋点，抓广告真实调用栈
//
//  v5 结论：7 个 Set.contains 门槛全部 patch 成功，但激励视频照旧弹出，
//  且 PlayerViewController.showRewardVideoAd 一次都没被调用。
//  → 广告不是从 PlayerViewController 发起的，那 7 个门槛属于 /resolve 解析流程，
//    而广告在解析之前就已经弹了。
//
//  v6 只做一件事：不管广告从哪条路来，只要它要 present 一个 VC，就抓栈。
//  同时 hook WindMill 激励视频的三层入口（OC 底层 / Swift 封装 / delegate bridge）。
//  不改变任何行为，不会崩。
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

static const uint64_t kGates[] = {
    0x100b57c74ULL, 0x100b58458ULL, 0x100b5895cULL, 0x100b59668ULL,
    0x100b5a004ULL, 0x100b5aa80ULL, 0x100b5af00ULL,
};
static const uint32_t kPatch = 0x52800000U;   // mov w0, #0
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

// 只打印 Player 主二进制和 WindMill 相关的帧，过滤系统噪音
static void dump_stack(const char *tag) {
    void *frames[64];
    int n = backtrace(frames, 64);
    nlog(@"--- 调用栈 [%s] (%d 帧) ---", tag, n);
    for (int i = 0; i < n && i < 26; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            uintptr_t off = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
            const char *b = strrchr(info.dli_fname, '/');
            nlog(@"    #%-2d %-26s + 0x%llx", i, b ? b + 1 : info.dli_fname,
                 (unsigned long long)off);
        } else {
            nlog(@"    #%-2d ?", i);
        }
    }
}

#pragma mark - 门槛补丁（保留）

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

#pragma mark - 通用 hook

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

// 统一的"打日志 + 调原实现"模板
#define LOG_ORIG0(NAME)                                                     \
    static IMP g_##NAME = NULL;                                             \
    static void hook_##NAME(id self, SEL _cmd) {                            \
        nlog(@"▶ %s  %@", #NAME, NSStringFromClass([self class]));          \
        dump_stack(#NAME);                                                  \
        if (g_##NAME) ((void (*)(id, SEL))g_##NAME)(self, _cmd);            \
    }

#define LOG_ORIG1(NAME, T1)                                                 \
    static IMP g_##NAME = NULL;                                             \
    static void hook_##NAME(id self, SEL _cmd, T1 a1) {                     \
        nlog(@"▶ %s  %@  arg=%p", #NAME, NSStringFromClass([self class]),   \
             (__bridge void *)a1);                                                   \
        dump_stack(#NAME);                                                  \
        if (g_##NAME) ((void (*)(id, SEL, T1))g_##NAME)(self, _cmd, a1);    \
    }

#define LOG_ORIG2(NAME, T1, T2)                                             \
    static IMP g_##NAME = NULL;                                             \
    static void hook_##NAME(id self, SEL _cmd, T1 a1, T2 a2) {              \
        nlog(@"▶ %s  %@  arg1=%p arg2=%p", #NAME,                           \
             NSStringFromClass([self class]), (__bridge void *)a1, (__bridge void *)a2);      \
        dump_stack(#NAME);                                                  \
        if (g_##NAME) ((void (*)(id, SEL, T1, T2))g_##NAME)(self, _cmd, a1, a2); \
    }

LOG_ORIG1(wind_init, id)
LOG_ORIG0(wind_load)

// show 的时候顺便把 delegate 是谁、实现了哪些回调打出来
static void probe_delegate(id self);

static IMP g_wind_show = NULL;
static void hook_wind_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"▶ showAdFromRootViewController:options:  %@", NSStringFromClass([self class]));
    probe_delegate(self);
    dump_stack("wind_show");
    if (g_wind_show) ((void (*)(id, SEL, id, id))g_wind_show)(self, _cmd, vc, opts);
}

static void probe_delegate(id self) {
    SEL dsel = NSSelectorFromString(@"delegate");
    if (![self respondsToSelector:dsel]) {
        nlog(@"   (无 delegate 属性)");
        return;
    }
    id d = ((id (*)(id, SEL))objc_msgSend)(self, dsel);
    if (!d) {
        nlog(@"   delegate = nil");
        return;
    }
    nlog(@"   delegate = %@", NSStringFromClass([d class]));
    NSArray *sels = @[@"rewardedVideoAdDidLoad:",
                      @"rewardedVideoAdDidVisible:",
                      @"rewardedVideoAd:didRewardSuccessWithInfo:",
                      @"rewardedVideoAdDidClose:",
                      @"rewardedVideoAd:didPlayFinishWithError:",
                      @"rewardedVideoAd:didLoadFailWithError:ext:"];
    for (NSString *s in sels) {
        BOOL r = [d respondsToSelector:NSSelectorFromString(s)];
        nlog(@"      %@ %@", r ? @"✓" : @"✗", s);
    }
}

LOG_ORIG1(swift_init, id)
LOG_ORIG0(swift_load)
LOG_ORIG2(swift_show, id, id)

LOG_ORIG1(bridge_didLoad, id)
LOG_ORIG0(bridge_didClose)
LOG_ORIG1(bridge_didReward, id)

#pragma mark - 终极兜底：任何广告 VC 的 present

static IMP g_present = NULL;
static void hook_present(id self, SEL _cmd, UIViewController *vc, BOOL animated, id completion) {
    NSString *cn = vc ? NSStringFromClass([vc class]) : @"nil";
    if ([cn rangeOfString:@"Ad" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"Reward" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"Wind" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"Splash" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"BZi" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"CSJ" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"GDT" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        nlog(@"★★★ present 广告控制器: %@ (from %@)", cn, NSStringFromClass([self class]));
        dump_stack("presentViewController");
    }
    if (g_present) ((void (*)(id, SEL, UIViewController *, BOOL, id))g_present)
        (self, _cmd, vc, animated, completion);
}

#pragma mark - 开屏（保留）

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
        nlog(@"===== NoAd v6 loaded =====");

        patch_all_gates();

        // 1) WindMill 激励视频：OC 底层类
        Class windRV = NSClassFromString(@"WindRewardVideoAd");
        if (windRV) {
            nlog(@"--- WindRewardVideoAd ---");
            swizzle(windRV, @"initWithRequest:", (IMP)hook_wind_init, &g_wind_init);
            swizzle(windRV, @"loadAdData", (IMP)hook_wind_load, &g_wind_load);
            swizzle(windRV, @"showAdFromRootViewController:options:",
                    (IMP)hook_wind_show, &g_wind_show);
        } else {
            nlog(@"!! WindRewardVideoAd 未找到");
        }

        // 2) WindMill 激励视频：Swift 封装类
        Class swiftRV = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
        if (swiftRV) {
            nlog(@"--- WindMillRewardVideoAd (Swift) ---");
            swizzle(swiftRV, @"initWithRequest:", (IMP)hook_swift_init, &g_swift_init);
            swizzle(swiftRV, @"loadAdData", (IMP)hook_swift_load, &g_swift_load);
            swizzle(swiftRV, @"showAdFromRootViewController:options:",
                    (IMP)hook_swift_show, &g_swift_show);
        } else {
            nlog(@"!! WindMillRewardVideoAd (Swift) 未找到");
        }

        // 3) delegate bridge：广告生命周期回调
        Class bridge = NSClassFromString(@"_TtC11WindMillSDK27WindMillRewardVideoAdBridge");
        if (bridge) {
            nlog(@"--- WindMillRewardVideoAdBridge ---");
            swizzle(bridge, @"rewardedVideoAdDidLoad:", (IMP)hook_bridge_didLoad, &g_bridge_didLoad);
            swizzle(bridge, @"rewardedVideoAdDidClose:", (IMP)hook_bridge_didClose, &g_bridge_didClose);
            swizzle(bridge, @"rewardedVideoAd:didRewardSuccessWithInfo:",
                    (IMP)hook_bridge_didReward, &g_bridge_didReward);
        } else {
            nlog(@"!! WindMillRewardVideoAdBridge 未找到");
        }

        // 4) 终极兜底
        Class vcc = NSClassFromString(@"UIViewController");
        SEL ps = NSSelectorFromString(@"presentViewController:animated:completion:");
        Method pm = class_getInstanceMethod(vcc, ps);
        if (pm) {
            g_present = method_getImplementation(pm);
            method_setImplementation(pm, (IMP)hook_present);
            nlog(@"  ✓ presentViewController 兜底钩子");
        }

        // 5) 开屏
        Class splash = NSClassFromString(@"_TtC6Player20SplashViewController");
        if (splash) {
            swizzle(splash, @"viewDidAppear:", (IMP)hook_viewDidAppear, (IMP *)&orig_viewDidAppear);
        }

        nlog(@"===== NoAd v6 ready =====");
    }
}
