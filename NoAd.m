// NoAd v17 —— 取证版
//
// 相比 v16 的改动，全部围绕「把未知变成日志里的一行」：
//
//  1) 重复注入检测：枚举所有已加载镜像，打印每个含 "NoAd" 的路径 + slide。
//     日志里出现两个 NoAd 镜像 = 旧 dylib 没删干净 → 两个 dylib 互相盖 IMP，
//     Swift 方法链断裂，一进详情页就崩。这是当前最可疑的崩溃元凶。
//
//  2) 补丁点取证：无论开关如何，先把 0x1001d3458 处的实际指令打出来。
//       0x54001d80 = 原始 b.eq   → 装的是 TrollFools 注入的原包
//       0xd503201f = nop         → 装的是 build_ipa.py 重打包的 IPA，补丁已在文件里
//     这条决定了 v16「关补丁还崩」那次对照是否成立（若是重打包包，则不成立）。
//
//  3) 崩溃现场回显：启动时若存在 Documents/noad_crash，直接把内容打进日志并改名。
//     不用再去翻文件，一次日志粘贴就够。
//
//  4) 心跳：后台线程每秒写 Documents/noad_beat 时间戳。
//     崩了但没有 noad_crash → 说明不是信号崩溃（被看门狗/watchdog 杀掉或 SIGKILL），
//     靠「上次最后心跳」和「本次启动」的时间差就能判定。
//
//  5) 面包屑：给 Player/WindMill 命名空间下的 UIViewController 子类挂
//     viewDidLoad / viewWillAppear: / viewDidAppear: 三种只读探针，
//     打印类名并写 noad_step。崩溃前最后一行就是崩在哪个页面。
//
//  6) NSException handler：Swift/ObjC 抛异常导致的崩溃，signal 抓不到，用这个抓。
//
// 开关（Documents 下建文件，重启生效）：
//   noad_bare   不装任何 swizzle，只保留崩溃记录 → 判定崩溃是否由本 dylib 引起
//   noad_nopatch 不打 needAd 补丁（默认打）
//
// 用法：
//   1. 卸载所有旧的注入，只装这一个 dylib
//   2. 启动 → 进影片页 → 让它崩（或退出）
//   3. 再启动一次 → 把日志里 [NoAd] 开头的行全部贴出来
//      第二次启动会把上次的崩溃现场自动打印出来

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
#import <pthread.h>
#import <time.h>

#define LOG_TAG  @"[NoAd]"
#define NOAD_VER @"v17"

#pragma mark - 路径

static char gDocDir[512];
static char gCrashPath[512];
static char gStepPath[512];
static char gBeatPath[512];

static void init_paths(void) {
    const char *home = getenv("HOME");
    if (!home) return;
    snprintf(gDocDir,    sizeof(gDocDir),    "%s/Documents", home);
    snprintf(gCrashPath, sizeof(gCrashPath), "%s/Documents/noad_crash", home);
    snprintf(gStepPath,  sizeof(gStepPath),  "%s/Documents/noad_step",  home);
    snprintf(gBeatPath,  sizeof(gBeatPath),  "%s/Documents/noad_beat",  home);
}

static BOOL flag_exists(const char *name) {
    if (!gDocDir[0]) return NO;
    char p[600];
    snprintf(p, sizeof(p), "%s/%s", gDocDir, name);
    return access(p, F_OK) == 0;
}

#pragma mark - 崩溃现场（signal handler，只用 C 接口）

static void crash_handler(int sig, siginfo_t *info, void *uctx) {
    void *frames[48];
    int n = backtrace(frames, 48);

    char buf[2048];
    int len = 0;
    len += snprintf(buf + len, sizeof(buf) - len,
                    "=== NoAd %s 信号崩溃 ===\n"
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

// Swift/ObjC 未捕获异常：signal 完全不经过，只能靠这个
static void exception_handler(NSException *e) {
    NSString *s = [NSString stringWithFormat:
        @"=== NoAd %s 异常崩溃 ===\nname=%@\nreason=%@\n%@\n\n",
        NOAD_VER,
        e.name ?: @"?",
        e.reason ?: @"?",
        [e.callStackSymbols componentsJoinedByString:@"\n"]];
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    int fd = open(gCrashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        write(fd, d.bytes, d.length);
        close(fd);
    }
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
    NSSetUncaughtExceptionHandler(exception_handler);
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

#pragma mark - 步进 / 心跳（POSIX 写，避免在探针里踩 Foundation 锁）

static void step_write(const char *tag) {
    if (!gStepPath[0]) return;
    char buf[192];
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
    char buf[192] = {0};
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

static void *beat_thread(void *arg) {
    (void)arg;
    for (;;) {
        char buf[32];
        int len = snprintf(buf, sizeof(buf), "%llu", (unsigned long long)time(NULL));
        int fd = open(gBeatPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) {
            write(fd, buf, len);
            close(fd);
        }
        sleep(1);
    }
    return NULL;
}

static void start_beat(void) {
    // 先读上一次的最后一拍，判断上次是「崩了」还是「无信号死亡」
    long long last = 0;
    int fd = open(gBeatPath, O_RDONLY);
    if (fd >= 0) {
        char buf[32] = {0};
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n > 0) last = atoll(buf);
    }
    long long now = (long long)time(NULL);
    if (last > 0) {
        long long gap = now - last;
        nlog(@"上次最后一拍 %lld 秒前", gap);
        if (gap > 0 && gap < 120) {
            nlog(@"  → 间隔很短，若上面没有崩溃现场，说明不是信号崩溃（被 SIGKILL / 看门狗杀掉）");
        }
    } else {
        nlog(@"首次运行（无心跳记录）");
    }

    pthread_t th;
    if (pthread_create(&th, NULL, beat_thread, NULL) == 0) {
        pthread_detach(th);
    }
}

#pragma mark - 镜像取证

static uintptr_t gMainSlide = 0;

static void report_images(void) {
    uint32_t cnt = _dyld_image_count();
    int hits = 0;

    for (uint32_t i = 0; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        NSString *s = @(nm);
        if ([s containsString:@"NoAd"]) {
            hits++;
            nlog(@"  镜像[%u] slide=0x%llx  %@",
                 i, (unsigned long long)_dyld_get_image_vmaddr_slide(i), s);
        }
    }

    if (hits >= 2) {
        nlog(@"!!! 同时加载了 %d 个 NoAd 镜像 —— 旧版本没删干净", hits);
        nlog(@"!!! 两个 dylib 会互相盖 IMP，Swift 方法链断裂，这正是进详情页闪退的典型成因");
        nlog(@"!!! 去注入工具里删掉所有旧的，只留一个再测");
    } else if (hits == 1) {
        nlog(@"注入干净：只有 1 个 NoAd 镜像");
    } else {
        nlog(@"没找到自己的镜像（异常）");
    }

    uintptr_t base = 0;
    for (uint32_t i = 0; i < cnt; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        NSString *s = @(nm);
        if ([s hasSuffix:@"/Player"] && ![s containsString:@"/Frameworks/"]) {
            base = (uintptr_t)_dyld_get_image_vmaddr_slide(i);
            nlog(@"主镜像 Player slide=0x%llx  %@", (unsigned long long)base, s);
            break;
        }
    }
    gMainSlide = base;
    nlog(@"崩溃帧换算：文件内 VA = 帧地址 - 0x%llx", (unsigned long long)base);
}

#pragma mark - 崩溃现场回显

static void echo_crash(void) {
    if (!gCrashPath[0]) return;
    NSString *p = @(gCrashPath);
    if (![[NSFileManager defaultManager] fileExistsAtPath:p]) {
        nlog(@"无历史崩溃记录");
        return;
    }
    NSString *txt = [NSString stringWithContentsOfFile:p
                                              encoding:NSUTF8StringEncoding
                                                 error:NULL];
    nlog(@"--------- 上次崩溃现场 ---------\n%@--------- 现场结束 ---------",
         txt.length ? txt : @"(读不出，可能不是 UTF8)\n");
    NSString *bak = [p stringByAppendingString:@".old"];
    [[NSFileManager defaultManager] removeItemAtPath:bak error:NULL];
    [[NSFileManager defaultManager] moveItemAtPath:p toPath:bak error:NULL];
}

#pragma mark - 补丁点

#define PATCH_VA   0x1001d3458ULL
#define PATCH_WANT 0x54001D80u
#define PATCH_NEW  0xD503201Fu

static uint32_t *patch_slot(void) {
    if (!gMainSlide) return NULL;
    return (uint32_t *)(gMainSlide + PATCH_VA);
}

static void probe_patch(void) {
    uint32_t *p = patch_slot();
    if (!p) {
        nlog(@"x 找不到主镜像，无法读取补丁点");
        return;
    }
    uint32_t cur = *p;
    if (cur == PATCH_NEW) {
        nlog(@"? 0x%llx = 0xd503201f  → 静态补丁已写进二进制");
        nlog(@"  说明你装的是 build_ipa.py 重打包的 IPA，运行时开关对它无效");
        nlog(@"  v16「关补丁还崩」的对照因此不成立，补丁仍是嫌疑人");
    } else if (cur == PATCH_WANT) {
        nlog(@"? 0x%llx = 0x54001d80  → 原始 b.eq，二进制没被动过");
        nlog(@"  说明是 TrollFools 注入原包，补丁确实来自运行时");
    } else {
        nlog(@"? 0x%llx = 0x%08x  → 既非原始也非 nop（第三方改过？）", PATCH_VA, cur);
    }
}

static void patch_need_ad(void) {
    uint32_t *p = patch_slot();
    if (!p) return;

    uint32_t cur = *p;
    if (cur == PATCH_NEW) {
        nlog(@"+ 已是 nop，无需再打");
        return;
    }
    if (cur != PATCH_WANT) {
        nlog(@"x 实际 0x%08x，不是预期的 b.eq，跳过", cur);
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
        nlog(@"- %@ 未自定义 %@（继承自父类，跳过）",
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

#pragma mark - 面包屑（只读探针）

#define ENT_MAX 512

typedef struct {
    Class cls;
    SEL   sel;
    IMP   orig;
    IMP   hook;
} Ent;

static Ent gEnt[ENT_MAX];
static int gEntN = 0;

static IMP resolve_orig(Class c, SEL sel, IMP hook) {
    for (Class k = c; k; k = class_getSuperclass(k)) {
        for (int i = 0; i < gEntN; i++) {
            if (gEnt[i].cls != k || gEnt[i].sel != sel) continue;
            Method m = class_getInstanceMethod(k, sel);
            if (m && method_getImplementation(m) == hook) return gEnt[i].orig;
            return NULL;
        }
    }
    return NULL;
}

static int hook_one(Class cls, SEL sel, IMP hook) {
    if (gEntN >= ENT_MAX) return 0;
    for (int i = 0; i < gEntN; i++) {
        if (gEnt[i].cls == cls && gEnt[i].sel == sel) return 0;  // 已挂，别重复
    }
    if (!method_owned_by(cls, sel)) return 0;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return 0;
    IMP orig = method_getImplementation(m);
    if (orig == hook) return 0;

    gEnt[gEntN].cls  = cls;
    gEnt[gEntN].sel  = sel;
    gEnt[gEntN].orig = orig;
    gEnt[gEntN].hook = hook;
    gEntN++;

    method_setImplementation(m, hook);
    return 1;
}

static void crumb_trace(id self, const char *phase) {
    const char *nm = class_getName(object_getClass(self));
    if (!nm) return;
    char tag[192];
    snprintf(tag, sizeof(tag), "%s.%s", nm, phase);
    step_write(tag);
    nlog(@">> %s", tag);
}

static void crumb_didLoad(id self, SEL _cmd) {
    IMP o = resolve_orig(object_getClass(self), _cmd, (IMP)crumb_didLoad);
    crumb_trace(self, "load");
    if (o) ((void (*)(id, SEL))o)(self, _cmd);
}

static void crumb_willAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = resolve_orig(object_getClass(self), _cmd, (IMP)crumb_willAppear);
    crumb_trace(self, "willAppear");
    if (o) ((void (*)(id, SEL, BOOL))o)(self, _cmd, animated);
}

static void crumb_didAppear(id self, SEL _cmd, BOOL animated) {
    IMP o = resolve_orig(object_getClass(self), _cmd, (IMP)crumb_didAppear);
    crumb_trace(self, "didAppear");
    if (o) ((void (*)(id, SEL, BOOL))o)(self, _cmd, animated);
}

static BOOL name_like(const char *nm) {
    if (!nm) return NO;
    return strstr(nm, "Player") || strstr(nm, "WindMill") ||
           strstr(nm, "Poster") || strstr(nm, "Bazy") ||
           strstr(nm, "IBox")   || strstr(nm, "iBox");
}

static int install_crumbs(void) {
    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    int cnt = 0;
    for (unsigned int i = 0; i < n; i++) {
        Class c = all[i];
        if (!name_like(class_getName(c))) continue;
        if (![c isSubclassOfClass:[UIViewController class]]) continue;
        cnt += hook_one(c, @selector(viewDidLoad),      (IMP)crumb_didLoad);
        cnt += hook_one(c, @selector(viewWillAppear:),  (IMP)crumb_willAppear);
        cnt += hook_one(c, @selector(viewDidAppear:),   (IMP)crumb_didAppear);
    }
    if (all) free(all);
    return cnt;
}

static void dump_crumb_scope(void) {
    for (int i = 0; i < gEntN; i++) {
        if (gEnt[i].sel == @selector(viewDidAppear:)) {
            nlog(@"  探针: %s", class_getName(gEnt[i].cls));
        }
    }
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
            step_write("splashClosed");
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
        report_images();
        echo_crash();
        start_beat();
        step_report();
        probe_patch();

        BOOL bare = flag_exists("noad_bare");
        BOOL noPatch = flag_exists("noad_nopatch");

        if (bare) {
            nlog(@"BARE 模式：不装任何 swizzle，只留崩溃记录");
            nlog(@"  如果这个模式下进详情页仍然闪退 → 崩溃与本 dylib 无关");
            nlog(@"  那么嫌疑人只剩：重打包 IPA 的资源缺失、或旧 dylib 仍在");
            step_write("bare");
        } else {
            if (noPatch) {
                nlog(@"补丁开关：noad_nopatch 存在，本次不打补丁");
            } else {
                nlog(@"补丁开关：默认开启");
                patch_need_ad();
            }
            step_write("patched");

            Class splash = NSClassFromString(@"Player.SplashViewController");
            if (!splash) splash = find_class("SplashViewController");
            swizzle_own(splash, @selector(viewDidAppear:), (IMP)hook_splash_appear,
                        &g_splash_appear, "splash");

            int c = install_crumbs();
            nlog(@"+ 面包屑 %d 个方法（%d 个 viewDidAppear 探针）", c, (c / 3) + ((c % 3) ? 1 : 0));
            dump_crumb_scope();
            step_write("hooked");
        }

        nlog(@"===== NoAd %@ ready =====", NOAD_VER);
        step_write("ready");
    }
}
