// NoAd v15 —— 极简 + 崩溃步进记录（埋点修正版）
//
// v14 实测：启动正常、开屏正常关闭、needAd 短路生效，
// 但发现 PlayerViewController 没有自己的 viewDidAppear:（继承自 UIViewController），
// 那处埋点被安全校验主动跳过，导致「播放器是否上屏」失去观测点。
// v15 换成 controlPlayTime:totalTime: —— 播放进度回调，是「真的在播」的最强信号。
//
// 历史教训：
//   v13 编译失败（ARC 禁止 @selector(dealloc)），
//   且 v13 里 hook dealloc / NSURLSession 属于高危动作：
//   若目标类没有自己实现该方法，class_getInstanceMethod 会返回父类的 Method，
//   method_setImplementation 就会把 NSObject/UIViewController 的实现全局替换掉 ——
//   全进程所有对象都会走进我们的 hook，必崩。
//
// 当前版本做四件事：
//   1) patch needAd 判定分支（0x1001d3458 b.eq -> nop）
//   2) 开屏 SplashViewController 兜底关闭
//   3) 广告/播放链路埋点（全部带「方法归属」校验，绝不动父类）
//   4) 崩溃步进记录：把最后走到的一步写进 Documents/noad_step，
//      下次启动第一屏就能看到上次死在哪儿，不用再靠录屏猜。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <sys/mman.h>
#import <libkern/OSCacheControl.h>
#import <string.h>
#import <stdint.h>

#define LOG_TAG  @"[NoAd]"
#define NOAD_VER @"v15"

#pragma mark - 日志

static NSString *gLogPath = nil;
static NSLock   *gLogLock = nil;

static void nlog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSString *line = [NSString stringWithFormat:@"%@ %@\n", LOG_TAG, msg];
    NSLog(@"%@", line);

    if (!gLogLock) {
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        if (dirs.count) {
            gLogPath = [dirs[0] stringByAppendingPathComponent:@"NoAd.log"];
        }
        gLogLock = [[NSLock alloc] init];
    }
    if (!gLogPath) return;

    [gLogLock lock];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
    if (!fh) {
        [line writeToFile:gLogPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } else {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (__unused NSException *e) {}
        [fh closeFile];
    }
    [gLogLock unlock];
}

#pragma mark - 崩溃步进记录

static NSString *step_path(void) {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (!dirs.count) return nil;
    return [dirs[0] stringByAppendingPathComponent:@"noad_step"];
}

// 只写当前这一步，不 append —— 覆盖写，内容永远是最新落点
static void step_write(const char *tag) {
    NSString *p = step_path();
    if (!p) return;
    NSString *s = [NSString stringWithFormat:@"%@|%s", NOAD_VER, tag];
    [s writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static void step_report_and_reset(void) {
    NSString *p = step_path();
    if (!p) return;
    NSString *prev = [NSString stringWithContentsOfFile:p
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    prev = [prev stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (prev.length) {
        NSArray *parts = [prev componentsSeparatedByString:@"|"];
        NSString *ver = parts.count > 0 ? parts[0] : @"?";
        NSString *tag = parts.count > 1 ? parts[1] : @"?";
        if ([ver isEqualToString:NOAD_VER]) {
            nlog(@"=== 上次运行停在: %@   (如果这不是你主动退出，说明崩在这一步之后) ===", tag);
        } else {
            nlog(@"=== 旧版本(%@)留下的步进: %@，忽略 ===", ver, tag);
        }
    }
    step_write("loaded");
}

#pragma mark - 运行时二进制补丁

#define PATCH_VA   0x1001d3458ULL
#define PATCH_WANT 0x54001D80u
#define PATCH_NEW  0xD503201Fu

static uintptr_t find_main_base(void) {
    uint32_t cnt = _dyld_image_count();
    for (uint32_t i = 0; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        NSString *s = @(nm);
        if ([s hasSuffix:@"/Player"] && ![s containsString:@"/Frameworks/"]) {
            return (uintptr_t)_dyld_get_image_vmaddr_slide(i);
        }
    }
    return cnt ? (uintptr_t)_dyld_get_image_vmaddr_slide(0) : 0;
}

static void patch_need_ad(void) {
    uintptr_t base = find_main_base();
    if (!base) {
        nlog(@"x 找不到主镜像基址，跳过运行时 patch");
        return;
    }

    uint32_t *p = (uint32_t *)(base + PATCH_VA);
    uint32_t cur = *p;

    if (cur == PATCH_NEW) {
        nlog(@"+ 0x%llx 已是 nop（静态补丁已生效）", PATCH_VA);
        return;
    }
    if (cur != PATCH_WANT) {
        nlog(@"x 0x%llx 实际 0x%08x，不是预期的 b.eq，跳过", PATCH_VA, cur);
        return;
    }

    kern_return_t kr = vm_protect(mach_task_self(),
                                  (vm_address_t)p,
                                  4, false,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        nlog(@"x vm_protect 失败（%d），无法运行时 patch", kr);
        return;
    }

    *p = PATCH_NEW;
    sys_icache_invalidate(p, 4);

    nlog(@"+ 0x%llx 0x%08x -> 0x%08x  needAd 判定已短路", PATCH_VA, cur, *p);
}

#pragma mark - 安全 swizzle（禁止污染父类）

// 只有方法真正定义在该类自己的方法列表里才允许替换。
// 否则 class_getInstanceMethod 拿到的是父类 Method，一改就影响全进程。
static BOOL method_owned_by(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    BOOL found = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == sel) { found = YES; break; }
    }
    if (list) free(list);
    return found;
}

static void swizzle_own(Class cls, SEL sel, IMP newImp, IMP *origOut, const char *note) {
    if (!cls) {
        nlog(@"x 类不存在: %s", note);
        return;
    }
    if (!method_owned_by(cls, sel)) {
        nlog(@"- %@ 未自定义 %@（继承自父类，跳过以免污染）",
             NSStringFromClass(cls), NSStringFromSelector(sel));
        return;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        nlog(@"x %@ 没有方法 %@", NSStringFromClass(cls), NSStringFromSelector(sel));
        return;
    }
    if (origOut) *origOut = method_getImplementation(m);
    method_setImplementation(m, newImp);
    nlog(@"+ %@ %@", NSStringFromClass(cls), NSStringFromSelector(sel));
}

static Class find_class(const char *needle) {
    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    Class found = Nil;
    for (unsigned int i = 0; i < n; i++) {
        const char *nm = class_getName(all[i]);
        if (nm && strstr(nm, needle)) { found = all[i]; break; }
    }
    if (all) free(all);
    return found;
}

#pragma mark - 埋点

static IMP g_splash_appear = NULL;

static void hook_splash_appear(id self, SEL _cmd, BOOL animated) {
    step_write("splashAppear");
    nlog(@"> SplashViewController.viewDidAppear -> 0.15s 后关闭");
    if (g_splash_appear) ((void (*)(id, SEL, BOOL))g_splash_appear)(self, _cmd, animated);

    __weak id ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id s = ws;
        if (!s) return;
        SEL closeSel = NSSelectorFromString(@"splashAdDidClose");
        if ([s respondsToSelector:closeSel]) {
            ((void (*)(id, SEL))objc_msgSend)(s, closeSel);
            nlog(@"   已调用 splashAdDidClose");
        }
    });
}

static IMP g_wind_show = NULL;

static void hook_wind_show(id self, SEL _cmd, id vc, id opts) {
    step_write("windShow");
    nlog(@"> 激励视频仍被触发 %@ —— 还有入口没堵住", NSStringFromClass([self class]));
    if (g_wind_show) ((void (*)(id, SEL, id, id))g_wind_show)(self, _cmd, vc, opts);
}

static IMP g_play_tapped = NULL;

static void hook_play_tapped(id self, SEL _cmd) {
    step_write("playTapped");
    nlog(@"> playTapped 被点击（详情页播放按钮）");
    if (g_play_tapped) ((void (*)(id, SEL))g_play_tapped)(self, _cmd);
}

// PlayerViewController 自己没有 viewDidAppear:（继承自 UIViewController），
// 真正能证明「在播」的是 controlPlayTime:totalTime: —— 反汇编确认参数走 x2/x3
// （`mov x19, x2`），是整数/指针而非 double，转发安全。
static IMP g_play_time = NULL;
static int     g_play_time_hits = 0;

static void hook_play_time(id self, SEL _cmd, long t, long total) {
    g_play_time_hits++;
    if (g_play_time_hits == 1) {
        step_write("playing");
        nlog(@"> 播放开始！controlPlayTime t=%ld total=%ld（第 1 次回调）", t, total);
    } else {
        static NSTimeInterval last = 0;
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - last >= 5.0) {
            last = now;
            nlog(@"  ... 播放中 t=%ld total=%ld（第 %d 次）", t, total, g_play_time_hits);
        }
    }
    if (g_play_time) ((void (*)(id, SEL, long, long))g_play_time)(self, _cmd, t, total);
}

// 详情页重新回到前台 = 广告/播放器已经收尾
static IMP g_detail_appear = NULL;

static void hook_detail_appear(id self, SEL _cmd, BOOL animated) {
    step_write("detailAppear");
    nlog(@"> PosterVideoInfoViewController.viewDidAppear —— 回到详情页");
    if (g_detail_appear) ((void (*)(id, SEL, BOOL))g_detail_appear)(self, _cmd, animated);
}

static IMP g_avplay = NULL;

static void hook_avplay(id self, SEL _cmd) {
    step_write("avplayerPlay");
    nlog(@"> AVPlayer.play —— 开始播放");
    if (g_avplay) ((void (*)(id, SEL))g_avplay)(self, _cmd);
}

#pragma mark - 安装

__attribute__((constructor))
static void noad_init(void) {
    @autoreleasepool {
        nlog(@"===== NoAd %@ loaded =====", NOAD_VER);

        step_report_and_reset();

        patch_need_ad();
        step_write("patched");

        Class splash = NSClassFromString(@"Player.SplashViewController");
        if (!splash) splash = find_class("SplashViewController");
        swizzle_own(splash, @selector(viewDidAppear:), (IMP)hook_splash_appear,
                    &g_splash_appear, "splash");

        Class wm = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
        if (!wm) wm = find_class("WindMillRewardVideoAd");
        swizzle_own(wm, @selector(showAdFromRootViewController:options:), (IMP)hook_wind_show,
                    &g_wind_show, "rewardAd");

        Class poster = NSClassFromString(@"_TtC6Player29PosterVideoInfoViewController");
        if (!poster) poster = find_class("PosterVideoInfoViewController");
        swizzle_own(poster, NSSelectorFromString(@"playTapped"), (IMP)hook_play_tapped,
                    &g_play_tapped, "poster");

        Class player = NSClassFromString(@"_TtC6Player20PlayerViewController");
        if (!player) player = find_class("PlayerViewController");
        swizzle_own(player, NSSelectorFromString(@"controlPlayTime:totalTime:"),
                    (IMP)hook_play_time, &g_play_time, "playTime");

        swizzle_own(poster, @selector(viewDidAppear:), (IMP)hook_detail_appear,
                    &g_detail_appear, "detail");

        // AVFoundation 未参与链接，用运行时取类，避免 _OBJC_CLASS_$_AVPlayer 未定义
        Class avp = NSClassFromString(@"AVPlayer");
        swizzle_own(avp, NSSelectorFromString(@"play"), (IMP)hook_avplay, &g_avplay, "avplay");

        nlog(@"===== NoAd %@ ready =====", NOAD_VER);
        step_write("ready");
    }
}
