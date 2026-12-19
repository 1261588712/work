//
//  Tweak.xm
//  关键词自动回复 —— 注入与 hook
//
//  1.4.0：两个消息入口都挂，谁先到谁处理，引擎内按「会话+发送人+内容」4 秒去重。
//

#import <substrate.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "KWEngine.h"
#import "KWStore.h"
#import "KWSettingVC.h"
#import "KWDiag.h"
#import "KWKeepAlive.h"

#pragma mark - hook: 消息入口

static void (*kw_orig_preAddMsg)(id, SEL, id, id) = NULL;
static BOOL (*kw_orig_addMsg)(id, SEL, id, id)    = NULL;

static void kw_hook_preAddMsg(id self, SEL _cmd, id arg1, id wrap) {
    if (kw_orig_preAddMsg) kw_orig_preAddMsg(self, _cmd, arg1, wrap);
    @autoreleasepool {
        [KWEngine handleWrap:wrap context:arg1];
    }
}

static BOOL kw_hook_addMsg(id self, SEL _cmd, id toUser, id wrap) {
    BOOL r = kw_orig_addMsg ? kw_orig_addMsg(self, _cmd, toUser, wrap) : NO;
    @autoreleasepool {
        [KWEngine handleWrap:wrap context:toUser];
    }
    return r;
}

static BOOL KWPreHooked = NO;
static BOOL KWAddHooked = NO;
static NSInteger KWRetry = 0;

static BOOL KWInstallHook(Class cls, SEL sel, IMP imp, IMP *orig) {
    if (!cls || !class_getInstanceMethod(cls, sel)) return NO;
    MSHookMessageEx(cls, sel, imp, orig);
    return YES;
}

static void KWSetupHooks(void) {
    Class mgr = objc_getClass("CMessageMgr");
    if (!mgr) {
        KWDiagSetHookState(@"CMessageMgr 不存在");
        KWDiagLog(@"[hook] CMessageMgr 还没注册，1 秒后重试");
        if (KWRetry++ < 8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ KWSetupHooks(); });
        }
        return;
    }

    if (!KWPreHooked) {
        KWPreHooked = KWInstallHook(mgr, @selector(AsyncOnPreAddMsg:MsgWrap:),
                                    (IMP)kw_hook_preAddMsg, (IMP *)&kw_orig_preAddMsg);
    }
    if (!KWAddHooked) {
        KWAddHooked = KWInstallHook(mgr, @selector(AddMsg:MsgWrap:),
                                    (IMP)kw_hook_addMsg, (IMP *)&kw_orig_addMsg);
    }

    NSMutableArray *parts = [NSMutableArray array];
    if (KWPreHooked) [parts addObject:@"AsyncOnPreAddMsg ✓"];
    if (KWAddHooked) [parts addObject:@"AddMsg ✓"];
    NSString *state = parts.count ? [parts componentsJoinedByString:@"  "] : @"两个入口都没找到 ✗";

    KWDiagSetHookState(state);
    KWDiagLog(@"[hook] %@", state);

    if (!parts.count && KWRetry++ < 8) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ KWSetupHooks(); });
    }
}

#pragma mark - 入口注册

static void KWRegisterEntry(void) {
    Class pm = objc_getClass("WCPluginsMgr");
    if (!pm) {
        KWDiagLog(@"[entry] WCPluginsMgr 不存在，设置入口没注册");
        return;
    }
    @try {
        id shared = ((id (*)(id, SEL))objc_msgSend)((id)pm, @selector(sharedInstance));
        SEL reg = @selector(registerControllerWithTitle:version:controller:);
        if (![shared respondsToSelector:reg]) {
            KWDiagLog(@"[entry] 没有 registerControllerWithTitle:version:controller:");
            return;
        }
        NSMethodSignature *sig = [shared methodSignatureForSelector:reg];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = shared;
        inv.selector = reg;
        NSString *title = @"关键词回复";
        NSString *ver   = @"2.2.0";
        NSString *cls   = @"KWSettingVC";
        void *p1 = (__bridge void *)title;
        void *p2 = (__bridge void *)ver;
        void *p3 = (__bridge void *)cls;
        [inv setArgument:&p1 atIndex:2];
        [inv setArgument:&p2 atIndex:3];
        [inv setArgument:&p3 atIndex:4];
        [inv invoke];
        KWDiagLog(@"[entry] 已注册进 WCPluginsMgr");
    } @catch (NSException *e) {
        KWDiagLog(@"[entry] 注册失败: %@", e.reason ?: e.name);
    }
}

#pragma mark - 启动

__attribute__((constructor)) static void KWReplyInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 延迟到主 runloop，确保 Foundation 与 WeChat 的类都已就绪
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool {
                [KWEngine bootstrap];
            }
            KWSetupHooks();
            KWRegisterEntry();
            KWKeepAliveSetup();
        });
    });
}
