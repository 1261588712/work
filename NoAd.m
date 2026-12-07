// NoAd v18 —— 只去开屏
//
// 唯一动作：Player.SplashViewController 的 viewDidAppear: 之后 0.15 秒，
// 调一次 splashAdDidClose，把开屏广告收掉。
//
// 除此之外什么都不做：
//   不碰 needAd 判定、不碰激励视频、不碰播放器、不装任何额外的 swizzle、
//   不写 Documents 下任何标记文件。
//
// 装法：先删掉 Player 上所有旧的注入，只留这一个。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static IMP g_orig_appear = NULL;

static void on_splash_appear(id self, SEL _cmd, BOOL animated) {
    if (g_orig_appear) {
        ((void (*)(id, SEL, BOOL))g_orig_appear)(self, _cmd, animated);
    }

    __weak id ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id s = ws;
        if (!s) return;
        SEL closeSel = NSSelectorFromString(@"splashAdDidClose");
        if ([s respondsToSelector:closeSel]) {
            ((void (*)(id, SEL))objc_msgSend)(s, closeSel);
            NSLog(@"[NoAd] splash closed");
        }
    });
}

// 只改类自身实现的方法，避免 method_setImplementation 打到父类上去
static BOOL owns_method(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    BOOL found = NO;
    for (unsigned int i = 0; i < n; i++) {
        if (method_getName(list[i]) == sel) { found = YES; break; }
    }
    if (list) free(list);
    return found;
}

__attribute__((constructor))
static void noad_init(void) {
    @autoreleasepool {
        Class cls = NSClassFromString(@"Player.SplashViewController");
        if (!cls) {
            NSLog(@"[NoAd] SplashViewController 不存在，跳过");
            return;
        }
        SEL sel = @selector(viewDidAppear:);
        if (!owns_method(cls, sel)) {
            NSLog(@"[NoAd] SplashViewController 未自定义 viewDidAppear:，跳过");
            return;
        }
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) return;
        g_orig_appear = method_getImplementation(m);
        method_setImplementation(m, (IMP)on_splash_appear);
        NSLog(@"[NoAd] v18 ready (splash only)");
    }
}
