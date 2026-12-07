//
//  NoAd.dylib — iBox (com.super.tvbox) 2.5.1
//  v4：不再 hook 广告回调，改为「运行时打补丁 + 开屏直接关闭」
//
//  为什么换方案：
//    v2/v3 都去伪造激励视频的成功回调，但 App 的解锁状态依赖广告展示期间
//    建立的播放器上下文（guard@0x48），伪造成功 = 状态缺失 = 崩溃；
//    伪造失败 = 广告永远加载不出来（HUD 卡死）。
//    真正的门槛是一条 throw：
//        0x100b5aa80  bl   0x100361dfc        ; Set.contains(episode)
//        0x100b5aa84  tbz  w0, #0, 0x100b5ab48
//        0x100b5aa88  ...  throw 1009 "请先观看广告后再播放"
//    把那条 bl 改成 mov w0,#0，门槛永远判定「不需要广告」，
//    App 自己继续走 /resolve/qualities 拿播放地址。
//    全程不碰 PlayerViewController 的任何字段，因此不可能再崩。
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

// 主二进制里的补丁点（__TEXT,__text）
static const uint64_t kGateVMAddr = 0x100b5aa80ULL;   // bl 0x100361dfc
static const uint32_t kGateOrig   = 0x97e01cdfU;      // 原始指令
static const uint32_t kGatePatch  = 0x52800000U;      // mov w0, #0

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

static BOOL patch_gate(void) {
    const char *img = _dyld_get_image_name(0);
    uintptr_t slide = _dyld_get_image_vmaddr_slide(0);
    nlog(@"main image = %s  slide = 0x%lx", img ?: "?", (unsigned long)slide);

    uintptr_t addr = slide + (uintptr_t)kGateVMAddr;
    uint32_t cur = *(volatile uint32_t *)addr;

    if (cur != kGateOrig) {
        nlog(@"补丁点指令不匹配：期望 0x%08x 实际 0x%08x，跳过（版本不同？）", kGateOrig, cur);
        return NO;
    }

    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    if (!pageSize) pageSize = 16384;

    vm_address_t page = (vm_address_t)addr & ~((vm_address_t)pageSize - 1);
    kern_return_t kr = vm_protect(mach_task_self(), page, pageSize, false,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        nlog(@"vm_protect(RW|COPY) 失败：%d，补丁未写入", kr);
        return NO;
    }

    *(volatile uint32_t *)addr = kGatePatch;
    sys_icache_invalidate((void *)addr, sizeof(uint32_t));

    vm_protect(mach_task_self(), page, pageSize, false,
               VM_PROT_READ | VM_PROT_EXECUTE);

    uint32_t after = *(volatile uint32_t *)addr;
    nlog(@"门槛补丁：0x%lx 0x%08x -> 0x%08x %@",
         (unsigned long)addr, cur, after, after == kGatePatch ? @"成功" : @"写入后校验失败");
    return after == kGatePatch;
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

    nlog(@"SplashViewController.viewDidAppear -> 直接关闭开屏");
    __weak id weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id strong = weakSelf;
        if (!strong) return;
        call_void(strong, @"splashAdDidClose");
    });
}

// 兜底：广告回调到达时也立刻关闭
static void hook_splashDidLoad(id self, SEL _cmd, id ad) {
    nlog(@"splashAdDidLoad: -> 立即关闭");
    dispatch_async(dispatch_get_main_queue(), ^{
        call_void(self, @"splashAdDidClose");
    });
}

// 不再让融合 SDK 创建开屏视图
static void hook_wm_splash_loadShow(id self, SEL _cmd) {
    nlog(@"WindMillSplashAd.loadAdAndShow -> 拦截");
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
        nlog(@"===== NoAd v4 loaded =====");

        BOOL ok = patch_gate();
        nlog(@"门槛补丁结果：%@", ok ? @"已生效" : @"未生效（见上方原因）");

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

        nlog(@"===== NoAd v4 ready =====");
    }
}
