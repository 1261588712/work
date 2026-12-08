// Tweak.xm — 零 hook 探针版
//
// 目的：把「卡开屏」的归属钉死。
// 本版本不注册任何 hook，只做三路观测：
//
//   probe ctor   dylib 加载阶段是否正常
//   bg-beat      后台队列心跳（GCD global queue，不经过主线程）
//   main-beat    主队列心跳（dispatch_after 递归）
//
// 日志判读：
//   bg 继续 + main 停  → 主线程被阻塞（死锁/长任务），看 main-beat 断点时刻
//   bg 停   + main 停  → 进程被 suspend 或被杀，跟 hook 无关
//   bg 继续 + main 继续 + 无 UI → 抖音自己在等外部条件（网络/配置/风控）

#import "PSConfig.h"
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>

%ctor {
    @autoreleasepool {
        NSBundle *bundle = [NSBundle mainBundle];
        NSString *bid = bundle.bundleIdentifier ?: @"";
        BOOL inAweme = [bid isEqualToString:@"com.ss.iphone.ugc.Aweme"];

        PSLog(@"===== PROBE RUN =====");
        PSLog(@"probe ctor: bid=%@ inAweme=%d", bid, inAweme);

        if (!inAweme) return;

        // ── 后台心跳：GCD global queue，完全不依赖主线程
        dispatch_source_t bg = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
            dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0));
        dispatch_source_set_timer(bg,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
            (uint64_t)(1 * NSEC_PER_SEC),
            (uint64_t)(200 * NSEC_PER_MSEC));
        __block int bgN = 0;
        dispatch_source_set_event_handler(bg, ^{
            bgN++;
            PSLog(@"bg-beat %d", bgN);
            if (bgN >= 45) dispatch_source_cancel(bg);
        });
        dispatch_resume(bg);

        // ── 主线程心跳：dispatch_after 递归，主线程一卡就停
        __block void (^tick)(void) = nil;
        tick = ^{
            static int mgN = 0;
            mgN++;
            PSLog(@"main-beat %d", mgN);
            if (mgN < 45) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), tick);
            }
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), tick);

        PSLog(@"probe armed: bg + main heartbeat, 45 ticks each");
    }
}
