// RewardBypass.m — iBox (com.super.tvbox) 2.5.1 激励视频"奖励回调"绕过
//
// 目标类: _TtC6Player20PlayerViewController (Swift, Player 模块)
//
// 逆向确认的判定链（arm64 基址 0x100000000）:
//   showRewardVideoAd            0x1005fe8ac → 0x1005fe4f4  创建聚合广告，rewardSuccess/rewardShow 清零
//   rewardedAdDidLoad:           0x1005fefa8 → 0x1005ff1c4  adStartMill = nowMs(); 开始展示
//   rewardedAdDidReward:         0x1005feff8 → 0x1005ff280  核心判定:
//        elapsed   = nowMs() - adStartMill(iv@0x78)
//        adTotal  += elapsed                            (iv@0x80)
//        seconds   = adTotal / 1000
//        if seconds < 7  -> 再调一次 showRewardVideoAd（继续看下一段）
//        else            -> rewardSuccess(iv@0x70) = 1
//   阈值 7 来自配置单例对象 *(*(0x1040343a8)+0xd8)+0x118 == 7
//   rewardedAdDidClose           0x1005ff0c0 → 0x1005ff020
//        rewardSuccess == 0 -> 再调 showRewardVideoAd
//        rewardSuccess == 1 -> adTotalMill = 0, rewardSuccess = 0,
//                              sub_100c08a64()  (KeyStore: setInt64:forKey: + setKey12:time: 写入解锁)
//                              playerControl.play() 0x100341060
//                                → if (sub_100C09290() > 0) 正常解析播放（JDPlayer）
//                                  else 回到广告分支
//
// 本库只替换 showRewardVideoAd：
//   不加载/不展示任何广告，把 adStartMill=0、adTotalMill=7000（=7s 阈值），
//   然后调用真实的 rewardedAdDidReward: 和 rewardedAdDidClose，
//   让 app 自己走"奖励成功 + 关闭" 成功" 分支去写解锁状态。
//   关键：解锁状态由 app 自己的 sub_100c08a64 走 KeyStore 写入，
//   而不是把 getKey1:now: 返回值强行改成功（那样本地代理侧状态不一致会拒绝播放）。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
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
        NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                          [NSDate date], msg];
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

// ------------------------------------------------------------------ 工具
static Class RBPlayerVCClass(void) {
    static Class c = Nil;
    if (!c) {
        c = NSClassFromString(@"_TtC6Player20PlayerViewController");
        if (!c) c = NSClassFromString(@"Player.PlayerViewController");
    }
    return c;
}

static ptrdiff_t RBIVarOffset(Class cls, const char *name, ptrdiff_t fallback) {
    Ivar iv = class_getInstanceVariable(cls, name);
    if (iv) return ivar_getOffset(iv);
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

// ================================================================== 1. 激励视频奖励绕过
static IMP g_orig_showReward = NULL;

static void rb_showRewardVideoAd(id self, SEL _cmd) {
    // 防重入：如果玩家流程又绕回来再调一次 showRewardVideoAd，直接忽略，
    // 避免 didReward→showRewardVideoAd→... 死循环。
    static __thread int depth = 0;
    if (depth > 0) {
        RBLog(@"showRewardVideoAd: 重入（未解锁循环）→ 忽略本次");
        return;
    }
    depth++;

    Class cls = object_getClass(self);
    ptrdiff_t offStart   = RBIVarOffset(cls, "adStartMill",   0x78);
    ptrdiff_t offTotal   = RBIVarOffset(cls, "adTotalMill",   0x80);
    ptrdiff_t offSuccess = RBIVarOffset(cls, "rewardSuccess", 0x70);

    uint8_t *p = (uint8_t *)self;
    *(uint64_t *)(p + offStart) = 0;      // elapsed = nowMs() - 0 = 开机毫秒数
    *(uint64_t *)(p + offTotal) = 7000;   // 预置 7s，配合 elapsed 必过阈值
    *(uint8_t  *)(p + offSuccess) = 0;

    SEL selReward = sel_registerName("rewardedAdDidReward:");
    SEL selClose  = sel_registerName("rewardedAdDidClose");

    if ([self respondsToSelector:selReward]) {
        RBLog(@"showRewardVideoAd → 模拟 rewardedAdDidReward: (adStart=0 adTotal=7000)");
        ((void (*)(id, SEL, id))objc_msgSend)(self, selReward, nil);
    } else {
        RBLog(@"showRewardVideoAd → 找不到 rewardedAdDidReward:，直接置 rewardSuccess=1");
    }

    if (*(uint8_t *)(p + offSuccess) == 0) {
        RBLog(@"rewardSuccess 仍为 0（阈值未达成或方法缺失），强制置位");
        *(uint8_t *)(p + offSuccess) = 1;
    } else {
        RBLog(@"rewardSuccess = 1（阈值判定通过）");
    }

    if ([self respondsToSelector:selClose]) {
        RBLog(@"showRewardVideoAd → 触发 rewardedAdDidClose（真实关闭成功分支）");
        ((void (*)(id, SEL))objc_msgSend)(self, selClose);
    }

    depth--;
}

// ================================================================== 2. 开屏（沿用旧版已生效做法）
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
            RBLog(@"splashAdDidClose → 开屏关闭");
        }
    });
}

// ================================================================== 装配
__attribute__((constructor))
static void rb_init(void) {
    @autoreleasepool {
        RBLog(@"===== iBoxReward loaded =====");

        Class vc = RBPlayerVCClass();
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
            RBLog(@"class PlayerViewController 未找到，激励视频 hook 未安装");
        }

        Class splash = NSClassFromString(@"Player.SplashViewController");
        if (!splash) splash = NSClassFromString(@"_TtC6Player20SplashViewController");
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

        RBLog(@"===== iBoxReward ready =====");
    }
}

// trigger: rebuild
