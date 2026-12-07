//
//  NoAd.dylib — iBox (com.super.tvbox) 2.5.1
//  v7：拦截激励视频展示 + 伪造 delegate 回调
//
//  v6 日志确认的完整链路：
//      playTapped (0x1001dec44)
//        → 0x1001de940 (playTapped body)
//          → 0x1001d30b8 (播放主体)
//            → 0x1001d4338 (广告流程，w0=1 硬编码)
//              → WindMillRewardVideoAd.initWithRequest:
//                → loadAdData
//                  → showAdFromRootViewController:options:   ← 这里拦
//                    → (用户看完 29s) → bridge → App delegate → 播放
//
//  广告是异步的，App 靠 delegate 回调才知道"看完了"。
//  所以不能只是不展示，必须把 delegate 的成功回调补上。
//
//  策略：
//    1. 拦 showAdFromRootViewController:options:
//    2. 读 delegate，检查它是否实现了 didRewardSuccess + didClose
//    3. 实现完整 → 不展示广告，直接按顺序回调（0.2s 后，给 UI 让路）
//    4. 不完整 → 回退原实现，照常展示广告（保证不废）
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
    for (int i = 0; i < n && i < 16; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            uintptr_t off = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
            const char *b = strrchr(info.dli_fname, '/');
            nlog(@"    #%-2d %-22s + 0x%llx", i, b ? b + 1 : info.dli_fname,
                 (unsigned long long)off);
        }
    }
}

#pragma mark - 门槛补丁（保留，用于 /resolve 流程）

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

#pragma mark - hook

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

static IMP g_swift_show = NULL;
static IMP g_wind_show = NULL;

// 崩溃自愈：跳过后写标记，回调成功才删。下次启动若发现标记还在，
// 说明上次跳过后崩了 → 自动退回正常展示，避免崩溃循环。
static BOOL gSkipEnabled = YES;

static NSString *flag_path(void) {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                          NSUserDomainMask, YES) firstObject];
    return docs ? [docs stringByAppendingPathComponent:@"noad_trying"] : nil;
}

static void flag_set(void) {
    NSString *p = flag_path();
    if (p) [[NSFileManager defaultManager] createFileAtPath:p contents:[NSData data] attributes:nil];
}

static void flag_clear(void) {
    NSString *p = flag_path();
    if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
}

static void hook_swift_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"▶ swift_show  %@", NSStringFromClass([self class]));

    id d = nil;
    SEL dsel = NSSelectorFromString(@"delegate");
    if ([self respondsToSelector:dsel]) {
        d = ((id (*)(id, SEL))objc_msgSend)(self, dsel);
    }

    SEL sVisible = NSSelectorFromString(@"rewardedVideoAdDidVisible:");
    SEL sReward  = NSSelectorFromString(@"rewardedVideoAd:didRewardSuccessWithInfo:");
    SEL sFinish  = NSSelectorFromString(@"rewardedVideoAd:didPlayFinishWithError:");
    SEL sClose   = NSSelectorFromString(@"rewardedVideoAdDidClose:");

    BOOL okVisible = d && [d respondsToSelector:sVisible];
    BOOL okReward  = d && [d respondsToSelector:sReward];
    BOOL okFinish  = d && [d respondsToSelector:sFinish];
    BOOL okClose   = d && [d respondsToSelector:sClose];

    nlog(@"   delegate = %@", d ? NSStringFromClass([d class]) : @"nil");
    nlog(@"   didVisible=%d didReward=%d didFinish=%d didClose=%d",
         okVisible, okReward, okFinish, okClose);

    if (!gSkipEnabled) {
        nlog(@"   安全模式（上次跳过后异常），正常展示广告");
        if (g_swift_show) ((void (*)(id, SEL, id, id))g_swift_show)(self, _cmd, vc, opts);
        return;
    }

    if (okReward && okClose) {
        nlog(@"★★★ 跳过广告：0.2s 后伪造回调");
        flag_set();
        __weak id wd = d;
        __weak id ws = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            id dd = wd, ss = ws;
            if (!dd || !ss) { nlog(@"   对象已释放，放弃"); flag_clear(); return; }

            if (okVisible) {
                nlog(@"   → didVisible");
                ((void (*)(id, SEL, id))objc_msgSend)(dd, sVisible, ss);
            }
            if (okFinish) {
                nlog(@"   → didPlayFinish(error=nil)");
                ((void (*)(id, SEL, id, id))objc_msgSend)(dd, sFinish, ss, nil);
            }
            nlog(@"   → didRewardSuccess(info=nil)");
            ((void (*)(id, SEL, id, id))objc_msgSend)(dd, sReward, ss, nil);

            nlog(@"   → didClose");
            ((void (*)(id, SEL, id))objc_msgSend)(dd, sClose, ss);
            nlog(@"★★★ 回调完成");

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                flag_clear();
                nlog(@"   1s 无异常，清除标记");
            });
        });
        return;   // 不调原实现 = 不展示广告
    }

    nlog(@"   delegate 回调不完整，回退正常展示");
    if (g_swift_show) ((void (*)(id, SEL, id, id))g_swift_show)(self, _cmd, vc, opts);
}

static void hook_wind_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"▶ wind_show  %@", NSStringFromClass([self class]));
    if (g_wind_show) ((void (*)(id, SEL, id, id))g_wind_show)(self, _cmd, vc, opts);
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
        nlog(@"===== NoAd v7 loaded =====");

        // 崩溃自愈检查
        NSString *p = flag_path();
        if (p && [[NSFileManager defaultManager] fileExistsAtPath:p]) {
            gSkipEnabled = NO;
            nlog(@"⚠ 检测到上次跳过广告后异常退出，本次进入安全模式（正常展示广告）");
            nlog(@"  删除 Documents/noad_trying 可重新尝试跳过");
        }

        patch_all_gates();

        Class swiftRV = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
        if (swiftRV) {
            swizzle(swiftRV, @"showAdFromRootViewController:options:",
                    (IMP)hook_swift_show, &g_swift_show);
        } else {
            nlog(@"!! WindMillRewardVideoAd 未找到");
        }

        Class windRV = NSClassFromString(@"WindRewardVideoAd");
        if (windRV) {
            swizzle(windRV, @"showAdFromRootViewController:options:",
                    (IMP)hook_wind_show, &g_wind_show);
        }

        Class splash = NSClassFromString(@"_TtC6Player20SplashViewController");
        if (splash) {
            swizzle(splash, @"viewDidAppear:", (IMP)hook_viewDidAppear, (IMP *)&orig_viewDidAppear);
        }

        nlog(@"===== NoAd v7 ready =====");
    }
}
