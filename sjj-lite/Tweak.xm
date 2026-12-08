// Tweak.xm — 入口（打点版 + 主线程初始化）
//
// 分层原则：
//   1. %ctor 在 dyld 初始化阶段（main 之前）跑，此处只做最小工作
//   2. 主页伪装的 persona 装载与通知注册走 PSProfileSpoofInit()，只做一次
//   3. hook 热路径只读 gActive（volatile BOOL），零锁零 IO
//
// 心跳：
//   bg-beat    后台队列，不经过主线程
//   main-beat  dispatch_source 绑主队列，主线程一卡就停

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

        // 装载 persona 缓存 + 注册配置监听（只在这一次做）
        PSProfileSpoofInit();
        PSPersona *pp = [PSPersona current];
        PSLog(@"persona init: active=%d uid=%@ nick=%@ bg=%d", PSProfileActive(),
              pp.uid ?: @"-", pp.nickname ?: @"-", PSPrefBool(kPSProfileEnabled, NO));

        // App 内悬浮入口：零 hook，只挂窗口通知
        PSHUDStart();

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
            if (bgN >= 25) dispatch_source_cancel(bg);
        });
        dispatch_resume(bg);

        // ── 主线程心跳：dispatch_source 绑到 main queue，
        //    主线程一旦被阻塞，handler 就不再执行，日志自然停住
        dispatch_source_t mn = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
            dispatch_get_main_queue());
        dispatch_source_set_timer(mn,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
            (uint64_t)(1 * NSEC_PER_SEC),
            (uint64_t)(200 * NSEC_PER_MSEC));
        __block int mgN = 0;
        dispatch_source_set_event_handler(mn, ^{
            mgN++;
            PSLog(@"main-beat %d", mgN);
            if (mgN >= 25) dispatch_source_cancel(mn);
        });
        dispatch_resume(mn);

        PSLog(@"probe armed: bg + main heartbeat, 25 ticks each");
    }
}
