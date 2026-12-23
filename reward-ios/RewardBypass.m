// RewardBypass.m — iBox (com.super.tvbox) 2.5.1 激励视频/去广告特权 绕过 (v3)
//
// v4 变更: App 启动后后台自建一个 AdRemovalViewController 实例，直接把 3 次奖励回调跑完，
//           让服务端/本地状态在「打开 App」时就刷新为已解锁，不需要进页面、更不需要点击
//
// v3 变更（焊死去广告特权页）:
//   - 给 AdRemovalViewController 动态加 viewDidAppear:，页面一出现就自动把
//     watchNumber 补到 3（= 三张卡全部「已解锁」），不需要点任何按钮
//   - 手动点击按钮时若 watchNumber 已 >= 3 则忽略，避免触发 >=4 的「感谢您的支持」上限
//   - 自动补次数走的是 App 自己的 rewardedAdDidReward:/rewardedAdDidClose 回调，
//     卡片刷新、macAd 上报都由 App 自己的代码执行
//
// 已逆向确认的两条奖励判定链（arm64 基址 0x100000000）:
//
// (1) 视频播放激励视频  _TtC6Player20PlayerViewController
//   showRewardVideoAd            0x1005fe8ac -> 0x1005fe4f4
//   rewardedAdDidLoad:           0x1005fefa8 -> 0x1005ff1c4   adStartMill(iv@0x78) = nowMs()
//   rewardedAdDidReward:         0x1005feff8 -> 0x1005ff280
//        elapsed = nowMs() - adStartMill
//        adTotalMill(iv@0x80) += elapsed
//        sec = adTotalMill / 1000
//        if sec < 7  -> 再调 showRewardVideoAd 继续看
//        else        -> rewardSuccess(iv@0x70) = 1
//   阈值 7 = *(*(0x1040343a8)+0xd8)+0x118
//   rewardedAdDidClose           0x1005ff0c0 -> 0x1005ff020
//        rewardSuccess==1 -> 清 adTotal/rewardSuccess,
//                            sub_100c08a64() 写 KeyStore 解锁, playerControl.play()
//
// (2) 去广告特权页「观看视频」  _TtC6Player23AdRemovalViewController
//   按钮: -[AdPrivilegeCardView watchButtonTapped] (weak delegate @ ivar 0x08)
//   发起: 0x100237f2c  (加载聚合广告 SDK)
//   回调:
//     rewardedAdDidLoad:        0x100238958 -> 0x10023e030
//                                 isLoadAds(iv@0x92)=0; adStartMill(iv@0x98)=nowMs()
//     rewardedAdDidReward:      0x1002389a8 -> 0x10023e0cc
//                                 elapsed = nowMs() - adStartMill; adTotalMill(iv@0xa0)+=elapsed
//                                 sec = adTotalMill/1000; sec>=7 -> rewardSuccess(iv@0x90)=1
//     rewardedAdDidClose:       0x1002392a4 -> 0x1002389d0
//                                 rewardSuccess==1 ->
//                                   adTotalMill=0, rewardSuccess=0,
//                                   watchNumber(iv@0x60) += 1
//                                   watchNumber>=4 -> 弹「已经观看了X次广告,感谢您的支持」
//                                   上报: JSON {"action":"update","start":adStartMill,
//                                               "end":nowMs(),"unlock":watchNumber}
//                                         -> URL /proxy?do=macAd&data=...
//   注意: 服务端用 start/end 的差值核对观看时长，所以伪造时 adStartMill 必须是 now-7.2s
//         而不是 0，否则上报的 start 异常。
//
// 本库所有操作都只替换「发起广告」的入口，然后调用 App 自己的真实回调方法:
//   不加载/不展示任何广告 -> 不受广告 SDK「每天只有一次 / 广告展示频次达到每天上限」限制
//   奖励判定、解锁写入、上报全部由 App 自己的代码执行

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <mach/mach_time.h>
#import <dlfcn.h>
#import <stdarg.h>

// ------------------------------------------------------------------ 日志
static NSString *RBLogPath(void) {
    static NSString *p = nil;
    if (!p) {
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        p = [[dirs firstObject] stringByAppendingPathComponent:@"iBoxReward.log"];
    }
    return p;
}

static void RBLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSLog(@"[iBoxReward] %@", msg);

    @try {
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm fileExistsAtPath:RBLogPath()]) {
            [fm createFileAtPath:RBLogPath() contents:data attributes:nil];
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:RBLogPath()];
        if (fh) {
            [fh seekToEndOfFile];
            [fh writeData:data];
            [fh closeFile];
        }
    } @catch (NSException *e) {
        // 日志失败不影响钩子
    }
}

// ------------------------------------------------------------------ 运行时工具
// 主可执行映像 0x100000000 对应的运行时地址
static uintptr_t RBMainBase(void) {
    static uintptr_t base = 0;
    if (!base) {
        const struct mach_header *hdr = _dyld_get_image_header(0);
        base = (uintptr_t)hdr;
    }
    return base;
}

// App 自己的毫秒时钟 0x100c05914 (getLaunchTime + 单调时钟 - 基准)
static uint64_t RBAppNowMs(void) {
    static uint64_t (*fn)(void) = NULL;
    static int tried = 0;
    if (!tried) {
        tried = 1;
        uintptr_t addr = RBMainBase() + (0x100c05914ULL - 0x100000000ULL);
        if (addr && *(uint32_t *)addr == 0x6dbc23e9u) {
            fn = (uint64_t (*)(void))addr;
        }
    }
    if (fn) return fn();

    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    uint64_t t = mach_absolute_time();
    return (t * tb.numer) / tb.denom / 1000000ULL;
}

static Class RBClass(const char *mangled, const char *swiftName) {
    Class c = NSClassFromString([NSString stringWithUTF8String:mangled]);
    if (!c) c = NSClassFromString([NSString stringWithUTF8String:swiftName]);
    return c;
}

static ptrdiff_t RBIVarOffset(Class cls, const char *name, ptrdiff_t fallback) {
    if (cls) {
        Ivar iv = class_getInstanceVariable(cls, name);
        if (iv) return ivar_getOffset(iv);
    }
    return fallback;
}

// 只认类自己 method list 里定义的方法，避免 method_setImplementation 打到父类上
static BOOL RBOwnsMethod(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    BOOL found = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == sel) { found = YES; break; }
    }
    if (list) free(list);
    return found;
}

// Swift weak 变量读取（返回 +0 的非持有引用）
static id RBWeakLoad(void *slot) {
    static void *(*fn)(void *) = NULL;
    static int tried = 0;
    if (!tried) {
        tried = 1;
        fn = (void *(*)(void *))dlsym(RTLD_DEFAULT, "swift_unknownObjectWeakLoadStrong");
    }
    if (!fn) return nil;
    void *raw = fn(slot);
    if (!raw) return nil;
    return (__bridge id)raw;
}

// ================================================================== 1. 视频激励视频 奖励绕过
static IMP g_orig_showReward = NULL;

static void rb_showRewardVideoAd(id self, SEL _cmd) {
    static __thread int depth = 0;
    if (depth > 0) {
        RBLog(@"[Player] showRewardVideoAd 重入 → 忽略");
        return;
    }
    depth++;

    Class cls = object_getClass(self);
    ptrdiff_t offStart   = RBIVarOffset(cls, "adStartMill",   0x78);
    ptrdiff_t offTotal   = RBIVarOffset(cls, "adTotalMill",   0x80);
    ptrdiff_t offSuccess = RBIVarOffset(cls, "rewardSuccess", 0x70);
    uint8_t *p = (uint8_t *)(__bridge void *)self;

    uint64_t now = RBAppNowMs();
    uint64_t fakeStart = now - 7200ULL;
    *(uint64_t *)(p + offStart) = fakeStart;
    *(uint64_t *)(p + offTotal) = 0;
    *(uint8_t  *)(p + offSuccess) = 0;

    RBLog(@"[Player] showRewardVideoAd 模拟: adStart=%llu adTotal=0 now=%llu (elapsed≈7200ms)",
          (unsigned long long)fakeStart, (unsigned long long)now);

    SEL selReward = sel_registerName("rewardedAdDidReward:");
    SEL selClose  = sel_registerName("rewardedAdDidClose");

    if ([self respondsToSelector:selReward]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, selReward, nil);
    } else {
        RBLog(@"[Player] miss -[PlayerViewController rewardedAdDidReward:]");
    }
    RBLog(@"[Player] 判定: rewardSuccess=%u (sec=%llu, threshold=7)",
          *(uint8_t *)(p + offSuccess),
          (unsigned long long)((*(uint64_t *)(p + offTotal)) / 1000ULL));

    if (*(uint8_t *)(p + offSuccess) == 0) {
        *(uint8_t *)(p + offSuccess) = 1;
        RBLog(@"[Player] 阈值未达成(配置阈值可能>7s)，强制 rewardSuccess=1");
    }

    if ([self respondsToSelector:selClose]) {
        ((void (*)(id, SEL))objc_msgSend)(self, selClose);
        RBLog(@"[Player] rewardedAdDidClose 完成");
    } else {
        RBLog(@"[Player] miss -[PlayerViewController rewardedAdDidClose]");
    }

    depth--;
}

// ================================================================== 2. 去广告特权页 观看视频 奖励绕过
static IMP g_orig_watchTapped = NULL;

static id RBFindAdRemovalVC(void) {
    Class want = RBClass("_TtC6Player23AdRemovalViewController", "Player.AdRemovalViewController");
    if (!want) return nil;
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *key = nil;
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow) { key = w; break; }
    }
    if (!key) key = [app.windows firstObject];
    UIViewController *vc = key.rootViewController;
    int guard = 0;
    while (vc && guard++ < 32) {
        if ([vc isKindOfClass:want]) return vc;
        UIViewController *next = vc.presentedViewController;
        if (!next && [vc isKindOfClass:[UINavigationController class]]) {
            next = [(UINavigationController *)vc topViewController];
        }
        if (!next && [vc isKindOfClass:[UITabBarController class]]) {
            next = [(UITabBarController *)vc selectedViewController];
        }
        vc = next;
    }
    return nil;
}

static void rb_simulateAdRemovalReward(id vc, const char *why) {
    Class cls = object_getClass(vc);
    ptrdiff_t offWatch = RBIVarOffset(cls, "watchNumber",   0x60);
    ptrdiff_t offSucc  = RBIVarOffset(cls, "rewardSuccess", 0x90);
    ptrdiff_t offShow  = RBIVarOffset(cls, "rewardShow",    0x91);
    ptrdiff_t offLoad  = RBIVarOffset(cls, "isLoadAds",     0x92);
    ptrdiff_t offStart = RBIVarOffset(cls, "adStartMill",   0x98);
    ptrdiff_t offTotal = RBIVarOffset(cls, "adTotalMill",   0xa0);
    uint8_t *p = (uint8_t *)(__bridge void *)vc;

    uint64_t now = RBAppNowMs();
    uint64_t fakeStart = now - 7300ULL;   // 7.3s：本地 sec>=7 通过；上报 start/end 也合法

    uint64_t before = *(uint64_t *)(p + offWatch);
    *(uint64_t *)(p + offStart) = fakeStart;
    *(uint64_t *)(p + offTotal) = 0;
    *(uint8_t  *)(p + offSucc)  = 0;
    *(uint8_t  *)(p + offShow)  = 0;
    *(uint8_t  *)(p + offLoad)  = 0;

    RBLog(@"[AdRemoval] %s -> 模拟: class=%s watchNumber=%llu adStart=%llu now=%llu",
          why, object_getClassName(vc),
          (unsigned long long)before,
          (unsigned long long)fakeStart,
          (unsigned long long)now);

    SEL selReward = sel_registerName("rewardedAdDidReward:");
    SEL selClose  = sel_registerName("rewardedAdDidClose");

    if ([vc respondsToSelector:selReward]) {
        ((void (*)(id, SEL, id))objc_msgSend)(vc, selReward, nil);
        RBLog(@"[AdRemoval] rewardedAdDidReward 判定: rewardSuccess=%u (sec=%llu, threshold=7)",
              *(uint8_t *)(p + offSucc),
              (unsigned long long)((*(uint64_t *)(p + offTotal)) / 1000ULL));
    } else {
        RBLog(@"[AdRemoval] miss -[AdRemovalViewController rewardedAdDidReward:]");
    }

    if (*(uint8_t *)(p + offSucc) == 0) {
        *(uint8_t *)(p + offSucc) = 1;
        RBLog(@"[AdRemoval] 阈值未达成(配置阈值可能>7s)，强制 rewardSuccess=1");
    }

    if ([vc respondsToSelector:selClose]) {
        ((void (*)(id, SEL))objc_msgSend)(vc, selClose);
        RBLog(@"[AdRemoval] rewardedAdDidClose 完成: watchNumber %llu -> %llu",
              (unsigned long long)before,
              (unsigned long long)(*(uint64_t *)(p + offWatch)));
    } else {
        RBLog(@"[AdRemoval] miss -[AdRemovalViewController rewardedAdDidClose]");
    }
}

static void rb_watchButtonTapped(id self, SEL _cmd) {
    static __thread int depth = 0;
    if (depth > 0) {
        RBLog(@"[AdRemoval] watchButtonTapped 重入 → 忽略");
        return;
    }
    depth++;

    @autoreleasepool {
        Class cardCls = object_getClass(self);
        ptrdiff_t offDel = RBIVarOffset(cardCls, "delegate", 0x08);
        id vc = RBWeakLoad((uint8_t *)(__bridge void *)self + offDel);
        RBLog(@"[AdRemoval] watchButtonTapped: self=%s delegate=%s",
              object_getClassName(self), vc ? object_getClassName(vc) : "(nil)");

        if (!vc) vc = RBFindAdRemovalVC();

        if (vc) {
            ptrdiff_t offWatch = RBIVarOffset(object_getClass(vc), "watchNumber", 0x60);
            uint64_t wn = *(uint64_t *)((uint8_t *)(__bridge void *)vc + offWatch);
            if (wn >= 3) {
                RBLog(@"[AdRemoval] watchNumber=%llu 已满3(焊死)，忽略点击", (unsigned long long)wn);
                depth--;
                return;
            }
        }

        if (vc && [vc respondsToSelector:sel_registerName("rewardedAdDidReward:")]) {
            rb_simulateAdRemovalReward(vc, "card-tap");
        } else if (vc && [vc respondsToSelector:sel_registerName("rewardedAdDidClose")]) {
            rb_simulateAdRemovalReward(vc, "card-tap");
        } else {
            RBLog(@"[AdRemoval] 找不到 AdRemovalViewController，回退原始实现");
            if (g_orig_watchTapped) {
                ((void (*)(id, SEL))g_orig_watchTapped)(self, _cmd);
            }
        }
    }

    depth--;
}

// ------------------------------------------------------------------ v3: 页面一出现自动补满 3 次
static IMP g_orig_adRemovalVDA = NULL;

static void rb_ensureThreeUnlocked(id vc) {
    if (!vc) return;
    Class cls = object_getClass(vc);
    ptrdiff_t offWatch = RBIVarOffset(cls, "watchNumber", 0x60);
    uint8_t *p = (uint8_t *)(__bridge void *)vc;
    uint64_t wn = *(uint64_t *)(p + offWatch);
    if (wn >= 3) {
        RBLog(@"[AdRemoval] auto: watchNumber=%llu 已是3，保持焊死", (unsigned long long)wn);
        return;
    }
    RBLog(@"[AdRemoval] auto: watchNumber=%llu → 自动补到3(无需点击)", (unsigned long long)wn);
    for (uint64_t i = wn; i < 3; i++) {
        rb_simulateAdRemovalReward(vc, "auto");
    }
    uint64_t after = *(uint64_t *)(p + offWatch);
    RBLog(@"[AdRemoval] auto 完成: watchNumber=%llu", (unsigned long long)after);
}

static void rb_adRemovalViewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (g_orig_adRemovalVDA) {
        ((void (*)(id, SEL, BOOL))g_orig_adRemovalVDA)(self, _cmd, animated);
    } else {
        Class sup = class_getSuperclass(object_getClass(self));
        IMP supImp = sup ? class_getMethodImplementation(sup, _cmd) : NULL;
        if (supImp) ((void (*)(id, SEL, BOOL))supImp)(self, _cmd, animated);
    }

    __weak id ws = self;
    // 两次兜底：页面出现后 0.15s 补一次；若 App 自己的加载逻辑晚到把计数冲掉，0.75s 再补一次
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id vc = ws;
        if (vc) rb_ensureThreeUnlocked(vc);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id vc = ws;
        if (vc) rb_ensureThreeUnlocked(vc);
    });
}

// ------------------------------------------------------------------ v4: 启动时后台自动解锁
static void rb_autoUnlockAtLaunch(void) {
    static int started = 0;
    if (started) return;
    started = 1;

    Class removal = RBClass("_TtC6Player23AdRemovalViewController", "Player.AdRemovalViewController");
    if (!removal) {
        RBLog(@"[AdRemoval] launch-auto: 类未找到");
        return;
    }

    @try {
        UIViewController *vc = [[removal alloc] init];
        if (!vc) {
            RBLog(@"[AdRemoval] launch-auto: 实例创建失败");
            return;
        }
        RBLog(@"[AdRemoval] launch-auto: 已创建后台实例 %s，开始加载视图", object_getClassName(vc));
        // 触发 viewDidLoad：让页面自己建好 privilegeCards / 上报回调
        UIView *v = vc.view;
        RBLog(@"[AdRemoval] launch-auto: 视图已加载 view=%p", (__bridge void *)v);

        __weak UIViewController *wvc = vc;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIViewController *strongVC = wvc;
            if (!strongVC) return;
            rb_ensureThreeUnlocked(strongVC);
            ptrdiff_t offWatch = RBIVarOffset(object_getClass(strongVC), "watchNumber", 0x60);
            uint64_t wn = *(uint64_t *)((uint8_t *)(__bridge void *)strongVC + offWatch);
            RBLog(@"[AdRemoval] launch-auto 完成: watchNumber=%llu", (unsigned long long)wn);
        });
    } @catch (NSException *e) {
        RBLog(@"[AdRemoval] launch-auto 异常: %@", e);
    }
}

// ================================================================== 3. 开屏关闭
static IMP g_orig_splashAppear = NULL;

static void rb_splashViewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (g_orig_splashAppear) {
        ((void (*)(id, SEL, BOOL))g_orig_splashAppear)(self, _cmd, animated);
    }
    __weak id ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id s = ws;
        if (!s) return;
        SEL closeSel = sel_registerName("splashAdDidClose");
        if ([s respondsToSelector:closeSel]) {
            ((void (*)(id, SEL))objc_msgSend)(s, closeSel);
        }
    });
}

// ================================================================== 装配
__attribute__((constructor))
static void rb_init(void) {
    @autoreleasepool {
        RBLog(@"===== iBoxReward v4 loaded (mainBase=%p nowMs=%llu) =====",
              (void *)RBMainBase(), (unsigned long long)RBAppNowMs());

        // 1) 视频播放激励视频
        Class vc = RBClass("_TtC6Player20PlayerViewController", "Player.PlayerViewController");
        if (vc) {
            SEL sel = sel_registerName("showRewardVideoAd");
            Method m = class_getInstanceMethod(vc, sel);
            if (m) {
                g_orig_showReward = method_getImplementation(m);
                method_setImplementation(m, (IMP)rb_showRewardVideoAd);
                RBLog(@"hook -[%@ showRewardVideoAd] imp=%p", NSStringFromClass(vc), (void *)g_orig_showReward);
            } else {
                RBLog(@"miss -[%@ showRewardVideoAd]", NSStringFromClass(vc));
            }
        } else {
            RBLog(@"class PlayerViewController 未找到");
        }

        // 2) 去广告特权页 观看视频
        Class card = RBClass("_TtC6Player19AdPrivilegeCardView", "Player.AdPrivilegeCardView");
        if (card) {
            SEL sel = sel_registerName("watchButtonTapped");
            Method m = class_getInstanceMethod(card, sel);
            if (m) {
                g_orig_watchTapped = method_getImplementation(m);
                method_setImplementation(m, (IMP)rb_watchButtonTapped);
                RBLog(@"hook -[%@ watchButtonTapped] imp=%p", NSStringFromClass(card), (void *)g_orig_watchTapped);
            } else {
                RBLog(@"miss -[%@ watchButtonTapped]", NSStringFromClass(card));
            }
        } else {
            RBLog(@"class AdPrivilegeCardView 未找到");
        }

        Class removal = RBClass("_TtC6Player23AdRemovalViewController", "Player.AdRemovalViewController");
        if (removal) {
            RBLog(@"AdRemovalVC ivars: watch=%td rewardSuccess=%td rewardShow=%td isLoadAds=%td adStart=%td adTotal=%td",
                  RBIVarOffset(removal, "watchNumber", 0x60),
                  RBIVarOffset(removal, "rewardSuccess", 0x90),
                  RBIVarOffset(removal, "rewardShow", 0x91),
                  RBIVarOffset(removal, "isLoadAds", 0x92),
                  RBIVarOffset(removal, "adStartMill", 0x98),
                  RBIVarOffset(removal, "adTotalMill", 0xa0));

            // v3: 给页面加 viewDidAppear:，一出现就自动补满3次
            SEL vda = sel_registerName("viewDidAppear:");
            Method supM = class_getInstanceMethod(removal, vda);
            const char *vdaTypes = supM ? method_getTypeEncoding(supM) : "v@:B";
            if (class_addMethod(removal, vda, (IMP)rb_adRemovalViewDidAppear, vdaTypes)) {
                RBLog(@"hook(add) -[%@ viewDidAppear:] (auto 3x)", NSStringFromClass(removal));
            } else {
                Method own = class_getInstanceMethod(removal, vda);
                g_orig_adRemovalVDA = method_getImplementation(own);
                method_setImplementation(own, (IMP)rb_adRemovalViewDidAppear);
                RBLog(@"hook(set) -[%@ viewDidAppear:] (auto 3x) imp=%p",
                      NSStringFromClass(removal), (void *)g_orig_adRemovalVDA);
            }
        } else {
            RBLog(@"class AdRemovalViewController 未找到");
        }

        // 3) 开屏
        Class splash = RBClass("_TtC6Player20SplashViewController", "Player.SplashViewController");
        if (splash) {
            SEL sel = sel_registerName("viewDidAppear:");
            if (RBOwnsMethod(splash, sel)) {
                Method m = class_getInstanceMethod(splash, sel);
                if (m) {
                    g_orig_splashAppear = method_getImplementation(m);
                    method_setImplementation(m, (IMP)rb_splashViewDidAppear);
                    RBLog(@"hook -[%@ viewDidAppear:] (splash)", NSStringFromClass(splash));
                }
            } else {
                RBLog(@"SplashViewController 未自定义 viewDidAppear:，跳过开屏 hook");
            }
        } else {
            RBLog(@"SplashViewController 未找到，跳过开屏 hook");
        }

        RBLog(@"===== iBoxReward v4 ready =====");

        // 4) 启动 1.2s 后后台自动跑完 3 次解锁，不依赖用户进页面/点击
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            rb_autoUnlockAtLaunch();
        });
    }
}
