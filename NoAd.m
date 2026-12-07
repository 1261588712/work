// NoAd v16 —— 分诊版（最小改动 + 崩溃现场记录）
//
// 当前症状：点击进入影片详情页就闪退，到不了播放按钮。
//
// 已排除：
//   needAd 判定（0x1001d3458）只在播放函数 0x1001d30b8 内，
//   而详情页 viewDidAppear: (0x1001dad74) 只调 0x1001dac3c / 0x1001da494，
//   两者读的是字段表 0xbc8 槽，needAd 是 0xb38 槽 —— 详情页不走那段代码。
//
// 因此 v16 只保留三件事，用来隔离变量：
//   1) 开屏 SplashViewController 兜底关闭
//   2) 崩溃现场记录：signal handler 抓 SIGSEGV/SIGABRT/SIGBUS/SIGILL + backtrace
//      → 写 Documents/noad_crash，直接给出崩溃地址，可映射回函数
//   3) needAd 补丁改为开关式：只有 Documents/noad_patch 存在时才打
//      默认不打 —— 这样"进详情页是否还崩"就能判定补丁是不是元凶
//
// 用法：
//   先直接装（默认不打补丁）→ 进详情页
//     不崩 → 补丁是元凶，改用别的打法
//     崩   → 看 Documents/noad_crash
//   想启用补丁：在 Documents 下新建空文件 noad_patch，重启 App

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <sys/mman.h>
#import <libkern/OSCacheControl.h>
#import <signal.h>
#import <execinfo.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdlib.h>
#import <string.h>
#import <stdint.h>

#define LOG_TAG  @"[NoAd]"
#define NOAD_VER @"v16"

#pragma mark - 路径

static char gCrashPath[512];
static char gStepPath[512];

static void init_paths(void) {
    const char *home = getenv("HOME");
    if (!home) return;
    snprintf(gCrashPath, sizeof(gCrashPath), "%s/Documents/noad_crash", home);
    snprintf(gStepPath,  sizeof(gStepPath),  "%s/Documents/noad_step",  home);
}

#pragma mark - 崩溃现场（signal handler，只用 C 接口）

static void crash_handler(int sig, siginfo_t *info, void *uctx) {
    void *frames[48];
    int n = backtrace(frames, 48);

    char buf[2048];
    int len = 0;
    len += snprintf(buf + len, sizeof(buf) - len,
                    "=== NoAd %s crash ===\n"
                    "signal=%d  addr=%p  frames=%d\n",
                    NOAD_VER, sig, info ? info->si_addr : NULL, n);
    for (int i = 0; i < n && len < (int)sizeof(buf) - 40; i++) {
        len += snprintf(buf + len, sizeof(buf) - len, "  %p\n", frames[i]);
    }
    len += snprintf(buf + len, sizeof(buf) - len, "\n");

    int fd = open(gCrashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        write(fd, buf, len);
        close(fd);
    }

    signal(sig, SIG_DFL);
    raise(sig);
}

static void install_crash_handler(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = crash_handler;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGABRT, &sa, NULL);
    sigaction(SIGBUS,  &sa, NULL);
    sigaction(SIGILL,  &sa, NULL);
    sigaction(SIGFPE,  &sa, NULL);
    sigaction(SIGTRAP, &sa, NULL);
}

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

#pragma mark - 步进（POSIX 写，避免在定时器/线程里踩 Foundation）

static void step_write(const char *tag) {
    if (!gStepPath[0]) return;
    char buf[128];
    int len = snprintf(buf, sizeof(buf), "%s|%s", NOAD_VER, tag);
    int fd = open(gStepPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
        write(fd, buf, len);
        close(fd);
    }
}

static void step_report(void) {
    if (!gStepPath[0]) return;
    int fd = open(gStepPath, O_RDONLY);
    if (fd < 0) return;
    char buf[128] = {0};
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return;

    NSString *s = @(buf);
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *parts = [s componentsSeparatedByString:@"|"];
    if (parts.count < 2) return;
    if ([parts[0] isEqualToString:NOAD_VER]) {
        nlog(@"=== 上次运行停在: %@ ===", parts[1]);
    }
}

#pragma mark - 运行时二进制补丁（默认关闭）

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

#pragma mark - 安全 swizzle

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
    if (!cls) { nlog(@"x 类不存在: %s", note); return; }
    if (!method_owned_by(cls, sel)) {
        nlog(@"- %@ 未自定义 %@（继承自父类，跳过以免污染）",
             NSStringFromClass(cls), NSStringFromSelector(sel));
        return;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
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

#pragma mark - 开屏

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

#pragma mark - 安装

__attribute__((constructor))
static void noad_init(void) {
    @autoreleasepool {
        init_paths();
        install_crash_handler();

        nlog(@"===== NoAd %@ loaded =====", NOAD_VER);
        step_report();

        // 补丁开关：默认关闭，便于判定它是不是闪退原因
        BOOL enablePatch = NO;
        NSString *flag = nil;
        if (gStepPath[0]) {
            flag = [@(gStepPath) stringByDeletingLastPathComponent];
            flag = [flag stringByAppendingPathComponent:@"noad_patch"];
            enablePatch = [[NSFileManager defaultManager] fileExistsAtPath:flag];
        }
        if (enablePatch) {
            nlog(@"补丁开关：已开启");
            patch_need_ad();
        } else {
            nlog(@"补丁开关：未开启（本次不打 needAd，用于判定闪退原因）");
            nlog(@"  需要启用时，在 Documents 下新建空文件 noad_patch 后重启");
        }
        step_write("patched");

        Class splash = NSClassFromString(@"Player.SplashViewController");
        if (!splash) splash = find_class("SplashViewController");
        swizzle_own(splash, @selector(viewDidAppear:), (IMP)hook_splash_appear,
                    &g_splash_appear, "splash");

        nlog(@"===== NoAd %@ ready =====", NOAD_VER);
        step_write("ready");
    }
}
