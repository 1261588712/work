//
//  NoAd.dylib — iBox (com.super.tvbox) 2.5.1
//  v5：全量门槛补丁（7 个 Set.contains 调用点）
//
//  为什么 v4 没效果：
//    二进制里「请先观看广告后再播放」这句 throw 出现在 3 个独立的 Swift 函数中
//    （0x100b56d34 / 0x100b58250 / 0x100b5a954，编译器把同一段泛型检查内联了 7 份）。
//    v4 只改了 0x100b5aa80 一处，用户点播放走的是另外两条路径，所以广告照旧。
//
//  判定链（每个副本都长这样）：
//      bl   0x100361dfc        ; Set<X>.contains(episode)  —— 该剧集是否在"需看广告"集合里
//      tbz  w0, #0, <正常路径>  ; w0 == 0 → 不需要广告 → 正常解析播放
//      ...  throw 1009 "请先观看广告后再播放"
//
//  做法：把 7 条 bl 全部改成 mov w0,#0。门槛永远判「不需要广告」，
//  App 自己继续走 /resolve/qualities 拿播放地址，不碰 PlayerViewController 任何字段。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <libkern/OSCacheControl.h>
#import <string.h>
#import <stdint.h>

#define LOG_TAG @"[NoAd]"

// 7 个门槛调用点（__TEXT,__text 虚拟地址）
static const uint64_t kGates[] = {
    0x100b57c74ULL,   // 函数 0x100b56d34
    0x100b58458ULL,   // 函数 0x100b58250  分支 1
    0x100b5895cULL,   // 函数 0x100b58250  分支 2
    0x100b59668ULL,   // 函数 0x100b58250  分支 3
    0x100b5a004ULL,   // 函数 0x100b58250  分支 4
    0x100b5aa80ULL,   // 函数 0x100b5a954  分支 1
    0x100b5af00ULL,   // 函数 0x100b5a954  分支 2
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
        if (docs.length) {
            gLogPath = [docs stringByAppendingPathComponent:@"NoAd.log"];
        }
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

#pragma mark - 运行时补丁

// 把一页改成可写（iOS 15+ 的 __TEXT 需要 VM_PROT_COPY 才能写共享页）
static kern_return_t make_writable(uintptr_t addr, size_t len, vm_size_t pageSize, vm_address_t *outPage) {
    vm_address_t page = (vm_address_t)addr & ~((vm_address_t)pageSize - 1);
    vm_address_t last = ((vm_address_t)addr + len - 1) & ~((vm_address_t)pageSize - 1);
    *outPage = page;
    return vm_protect(mach_task_self(), page, (last - page) + pageSize, false,
                      VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
}

static int patch_all_gates(void) {
    const char *img = _dyld_get_image_name(0);
    uintptr_t slide = _dyld_get_image_vmaddr_slide(0);
    nlog(@"main image = %s  slide = 0x%lx", img ?: "?", (unsigned long)slide);

    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    if (!pageSize) pageSize = 16384;

    int okCount = 0;
    for (int i = 0; i < kGateCount; i++) {
        uintptr_t addr = slide + (uintptr_t)kGates[i];
        uint32_t cur = *(volatile uint32_t *)addr;

        // 校验：必须是一条 bl（0x94000000 掩码）或已经是我们的补丁
        if (cur == kPatch) {
            nlog(@"  [%d] 0x%llx 已是 mov w0,#0，跳过", i, kGates[i]);
            okCount++;
            continue;
        }
        if ((cur & 0xFC000000U) != 0x94000000U) {
            nlog(@"  [%d] 0x%llx 不是 bl 指令（实际 0x%08x），跳过", i, kGates[i], cur);
            continue;
        }

        vm_address_t page = 0;
        kern_return_t kr = make_writable(addr, 4, pageSize, &page);
        if (kr != KERN_SUCCESS) {
            nlog(@"  [%d] 0x%llx vm_protect 失败：%d", i, kGates[i], kr);
            continue;
        }

        *(volatile uint32_t *)addr = kPatch;
        sys_icache_invalidate((void *)addr, sizeof(uint32_t));

        vm_protect(mach_task_self(), page, pageSize, false,
                   VM_PROT_READ | VM_PROT_EXECUTE);

        uint32_t after = *(volatile uint32_t *)addr;
        BOOL ok = (after == kPatch);
        if (ok) okCount++;
        nlog(@"  [%d] 0x%llx 0x%08x -> 0x%08x %@", i, kGates[i], cur, after,
             ok ? @"OK" : @"写入后校验失败");
    }
    nlog(@"门槛补丁：%d/%d 生效", okCount, kGateCount);
    return okCount;
}

#pragma mark - 开屏

static void (*orig_viewDidAppear)(id, SEL, BOOL);
static BOOL gSplashHandled = NO;

static void call_void(id obj, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (obj && [obj respondsToSelector:s]) {
        ((void (*)(id, SEL))objc_msgSend)(obj, s);
    } else {
        nlog(@"%@ 不响应 %@", NSStringFromClass([obj class]), selName);
    }
}

static void hook_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (orig_viewDidAppear) orig_viewDidAppear(self, _cmd, animated);

    if (gSplashHandled) return;
    gSplashHandled = YES;

    nlog(@"SplashViewController.viewDidAppear -> 0.15s 后关闭开屏");
    __weak id weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id strong = weakSelf;
        if (!strong) return;
        call_void(strong, @"splashAdDidClose");
    });
}

static void hook_splashDidLoad(id self, SEL _cmd, id ad) {
    nlog(@"splashAdDidLoad: -> 立即关闭");
    dispatch_async(dispatch_get_main_queue(), ^{
        call_void(self, @"splashAdDidClose");
    });
}

static void hook_wm_splash_loadShow(id self, SEL _cmd) {
    nlog(@"WindMillSplashAd.loadAdAndShow -> 拦截");
}

#pragma mark - 诊断：记录激励视频被谁触发

static void (*orig_showReward)(id, SEL);
static void hook_showReward(id self, SEL _cmd) {
    nlog(@"!! PlayerViewController.showRewardVideoAd 被调用（说明还有别的门槛没堵住）");
    if (orig_showReward) orig_showReward(self, _cmd);
}

static void swizzle(Class cls, SEL sel, IMP newImp, IMP *outOld) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        nlog(@"class_getInstanceMethod 失败：%@ %@", NSStringFromClass(cls), NSStringFromSelector(sel));
        return;
    }
    if (outOld) *outOld = method_getImplementation(m);
    method_setImplementation(m, newImp);
}

#pragma mark - 入口

__attribute__((constructor))
static void NoAdInit(void) {
    @autoreleasepool {
        nlog(@"===== NoAd v5 loaded =====");

        int ok = patch_all_gates();
        nlog(@"门槛补丁汇总：%d/%d", ok, kGateCount);

        Class splash = NSClassFromString(@"_TtC6Player20SplashViewController");
        if (splash) {
            swizzle(splash, NSSelectorFromString(@"viewDidAppear:"),
                    (IMP)hook_viewDidAppear, (IMP *)&orig_viewDidAppear);
            swizzle(splash, NSSelectorFromString(@"splashAdDidLoad:"),
                    (IMP)hook_splashDidLoad, NULL);
            nlog(@"SplashViewController 已挂载");
        } else {
            nlog(@"SplashViewController 未找到");
        }

        Class wmSplash = NSClassFromString(@"WindMillSDK.WindMillSplashAd");
        if (!wmSplash) wmSplash = NSClassFromString(@"WindMillSplashAd");
        if (wmSplash) {
            swizzle(wmSplash, NSSelectorFromString(@"loadAdAndShow"),
                    (IMP)hook_wm_splash_loadShow, NULL);
            nlog(@"WindMillSplashAd 已挂载");
        }

        Class pvc = NSClassFromString(@"_TtC6Player20PlayerViewController");
        if (pvc) {
            swizzle(pvc, NSSelectorFromString(@"showRewardVideoAd"),
                    (IMP)hook_showReward, (IMP *)&orig_showReward);
            nlog(@"PlayerViewController.showRewardVideoAd 诊断钩子已挂载");
        } else {
            nlog(@"PlayerViewController 未找到");
        }

        nlog(@"===== NoAd v5 ready =====");
    }
}
