// NoAd v12 —— 静态补丁 + 运行时双保险
//
// 核心变更（v12）：放弃伪造 bridge 回调。
//   v9/v10/v11 证明 bridge 的每个回调内部都会解包真实播放器状态，
//   伪造场景下该状态不存在，崩在哪个回调纯属随机。
//
// 改为直接打掉播放主体里的 needAd 判定分支：
//
//   0x1001d3450:  ldrb  w8, [x19, x8]      ; w8 = self.needAd
//   0x1001d3454:  cmp   w8, #1
//   0x1001d3458:  b.eq  #0x1001d3808       ; needAd==1 -> mov w0,#1 / bl 广告 / ret
//   0x1001d345c:  ...                       ; 正常播放路径
//
//   把 b.eq 改成 nop，needAd==1 时也直接走正常播放。
//   广告流程 0x1001d4338 的 4 个调用点全部是 "调用后立即 return"，
//   所以只要不走这个分支，就不会有任何广告对象被创建。
//
// IPA 里已经静态改好；dylib 启动时再改一次，防止静态补丁没生效（双保险）。
// 开屏广告仍由 SplashViewController 的 viewDidAppear 兜底关闭。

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
#define NOAD_VER @"v13"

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

#pragma mark - 开屏广告

static IMP g_splash_appear = NULL;

static void hook_splash_appear(id self, SEL _cmd, BOOL animated) {
    nlog(@"> SplashViewController.viewDidAppear -> 0.15s 后关闭");

    if (g_splash_appear) {
        ((void (*)(id, SEL, BOOL))g_splash_appear)(self, _cmd, animated);
    }

    __weak id ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id s = ws;
        if (!s) return;
        SEL closeSel = NSSelectorFromString(@"splashAdDidClose");
        if ([s respondsToSelector:closeSel]) {
            ((void (*)(id, SEL))objc_msgSend)(s, closeSel);
            nlog(@"   已调用 splashAdDidClose");
        } else {
            nlog(@"   !! SplashViewController 不响应 splashAdDidClose");
        }
    });
}

#pragma mark - 激励视频诊断（只记录，不拦截）

static IMP g_wind_show = NULL;

static void hook_wind_show(id self, SEL _cmd, id vc, id opts) {
    nlog(@"> 激励视频仍被触发 %@ —— 说明还有别的入口没堵住",
         NSStringFromClass([self class]));
    if (g_wind_show) {
        ((void (*)(id, SEL, id, id))g_wind_show)(self, _cmd, vc, opts);
    }
}

#pragma mark - 播放链路诊断

// 详情页播放按钮
static IMP g_play_tapped = NULL;

static void hook_play_tapped(id self, SEL _cmd) {
    nlog(@"> playTapped 被点击（详情页）");
    if (g_play_tapped) ((void (*)(id, SEL))g_play_tapped)(self, _cmd);
}

// 播放器控制器出现 = 播放链路真正走通
static IMP g_player_viewdidload = NULL;

static void hook_player_viewdidload(id self, SEL _cmd) {
    nlog(@"> PlayerViewController.viewDidLoad  —— 播放器已创建");
    if (g_player_viewdidload) ((void (*)(id, SEL))g_player_viewdidload)(self, _cmd);
}

static IMP g_player_appear = NULL;

static void hook_player_appear(id self, SEL _cmd, BOOL animated) {
    nlog(@"> PlayerViewController.viewDidAppear  —— 播放器已上屏");
    if (g_player_appear) ((void (*)(id, SEL, BOOL))g_player_appear)(self, _cmd, animated);
}

static IMP g_player_dealloc = NULL;

static void hook_player_dealloc(id self, SEL _cmd) {
    nlog(@"> PlayerViewController.dealloc  —— 播放器已销毁");
    if (g_player_dealloc) ((void (*)(id, SEL))g_player_dealloc)(self, _cmd);
}

// 网络请求：只记 /resolve 与广告相关的
static IMP g_task_request = NULL;

static void hook_task_request(id self, SEL _cmd, NSURLRequest *req) {
    @try {
        NSString *u = req.URL.absoluteString ?: @"";
        if ([u containsString:@"/resolve"] || [u containsString:@"/ad"] ||
            [u containsString:@"reward"] || [u containsString:@"unlock"]) {
            nlog(@"> 请求 %@ %@", req.HTTPMethod ?: @"GET", u);
        }
    } @catch (__unused NSException *e) {}
    if (g_task_request) ((id (*)(id, SEL, NSURLRequest *))g_task_request)(self, _cmd, req);
}

// 播放地址解析结果（POST 响应体不含明文，只记状态码）
static IMP g_task_request_cb = NULL;

static id hook_task_request_cb(id self, SEL _cmd, NSURLRequest *req, id handler) {
    @try {
        NSString *u = req.URL.absoluteString ?: @"";
        if ([u containsString:@"/resolve"] || [u containsString:@"/ad"] ||
            [u containsString:@"reward"] || [u containsString:@"unlock"]) {
            nlog(@"> 请求(cb) %@ %@", req.HTTPMethod ?: @"GET", u);
        }
    } @catch (__unused NSException *e) {}
    if (g_task_request_cb) {
        return ((id (*)(id, SEL, NSURLRequest *, id))g_task_request_cb)(self, _cmd, req, handler);
    }
    return nil;
}

#pragma mark - 安装

static void swizzle(Class cls, SEL sel, IMP newImp, IMP *origOut) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        nlog(@"x %@ 没有方法 %@", NSStringFromClass(cls), NSStringFromSelector(sel));
        return;
    }
    if (origOut) *origOut = method_getImplementation(m);
    method_setImplementation(m, newImp);
    nlog(@"+ %@ %@", NSStringFromClass(cls), NSStringFromSelector(sel));
}

__attribute__((constructor))
static void noad_init(void) {
    @autoreleasepool {
        nlog(@"===== NoAd %@ loaded =====", NOAD_VER);

        patch_need_ad();

        // 开屏
        Class splash = NSClassFromString(@"Player.SplashViewController");
        if (!splash) {
            unsigned int n = 0;
            Class *all = objc_copyClassList(&n);
            for (unsigned int i = 0; i < n; i++) {
                const char *nm = class_getName(all[i]);
                if (nm && strstr(nm, "SplashViewController")) {
                    splash = all[i];
                    break;
                }
            }
            if (all) free(all);
        }
        swizzle(splash, @selector(viewDidAppear:), (IMP)hook_splash_appear, &g_splash_appear);

        // 诊断
        Class wm = NSClassFromString(@"_TtC11WindMillSDK21WindMillRewardVideoAd");
        swizzle(wm, @selector(showAdFromRootViewController:options:), (IMP)hook_wind_show, &g_wind_show);

        // 播放链路
        Class poster = NSClassFromString(@"_TtC6Player29PosterVideoInfoViewController");
        if (!poster) {
            unsigned int n = 0;
            Class *all = objc_copyClassList(&n);
            for (unsigned int i = 0; i < n; i++) {
                const char *nm = class_getName(all[i]);
                if (nm && strstr(nm, "PosterVideoInfoViewController")) { poster = all[i]; break; }
            }
            if (all) free(all);
        }
        swizzle(poster, NSSelectorFromString(@"playTapped"), (IMP)hook_play_tapped, &g_play_tapped);

        Class player = NSClassFromString(@"_TtC6Player20PlayerViewController");
        if (!player) {
            unsigned int n = 0;
            Class *all = objc_copyClassList(&n);
            for (unsigned int i = 0; i < n; i++) {
                const char *nm = class_getName(all[i]);
                if (nm && strstr(nm, "PlayerViewController")) { player = all[i]; break; }
            }
            if (all) free(all);
        }
        swizzle(player, @selector(viewDidLoad), (IMP)hook_player_viewdidload, &g_player_viewdidload);
        swizzle(player, @selector(viewDidAppear:), (IMP)hook_player_appear, &g_player_appear);
        swizzle(player, @selector(dealloc), (IMP)hook_player_dealloc, &g_player_dealloc);

        // 网络
        Class sess = NSClassFromString(@"NSURLSession");
        if (sess) {
            Method m1 = class_getInstanceMethod(sess, @selector(dataTaskWithRequest:completionHandler:));
            if (m1) {
                g_task_request_cb = method_getImplementation(m1);
                method_setImplementation(m1, (IMP)hook_task_request_cb);
                nlog(@"+ NSURLSession dataTaskWithRequest:completionHandler:");
            }
            Method m2 = class_getInstanceMethod(sess, @selector(dataTaskWithRequest:));
            if (m2) {
                g_task_request = method_getImplementation(m2);
                method_setImplementation(m2, (IMP)hook_task_request);
                nlog(@"+ NSURLSession dataTaskWithRequest:");
            }
        }

        nlog(@"===== NoAd %@ ready =====", NOAD_VER);
    }
}
