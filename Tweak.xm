//
//  Tweak.xm
//  关键词自动回复 —— 注入与 hook
//

#import <substrate.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "KWEngine.h"
#import "KWStore.h"
#import "KWSettingVC.h"

#pragma mark - hook: 消息入口

static void (*kw_orig_preAddMsg)(id, SEL, id, id) = NULL;
static BOOL (*kw_orig_addMsg)(id, SEL, id, id)    = NULL;

static void kw_hook_preAddMsg(id self, SEL _cmd, id arg1, id wrap) {
    if (kw_orig_preAddMsg) kw_orig_preAddMsg(self, _cmd, arg1, wrap);
    @autoreleasepool {
        [KWEngine handleWrap:wrap];
    }
}

static BOOL kw_hook_addMsg(id self, SEL _cmd, id toUser, id wrap) {
    BOOL r = kw_orig_addMsg ? kw_orig_addMsg(self, _cmd, toUser, wrap) : NO;
    @autoreleasepool {
        [KWEngine handleWrap:wrap];
    }
    return r;
}

static void KWSetupHooks(void) {
    Class mgr = objc_getClass("CMessageMgr");
    if (!mgr) return;

    SEL pre = @selector(AsyncOnPreAddMsg:MsgWrap:);
    if (class_getInstanceMethod(mgr, pre)) {
        MSHookMessageEx(mgr, pre, (IMP)kw_hook_preAddMsg, (IMP *)&kw_orig_preAddMsg);
        NSLog(@"[KWReply] hooked AsyncOnPreAddMsg:MsgWrap:");
        return;
    }

    SEL add = @selector(AddMsg:MsgWrap:);
    if (class_getInstanceMethod(mgr, add)) {
        MSHookMessageEx(mgr, add, (IMP)kw_hook_addMsg, (IMP *)&kw_orig_addMsg);
        NSLog(@"[KWReply] hooked AddMsg:MsgWrap: (fallback)");
    }
}

#pragma mark - 入口注册

static void KWRegisterEntry(void) {
    Class pm = objc_getClass("WCPluginsMgr");
    if (!pm) return;
    @try {
        id shared = ((id (*)(id, SEL))objc_msgSend)((id)pm, @selector(sharedInstance));
        if (![shared respondsToSelector:@selector(registerControllerWithTitle:version:controller:)]) return;
        NSMethodSignature *sig = [shared methodSignatureForSelector:@selector(registerControllerWithTitle:version:controller:)];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = shared;
        inv.selector = @selector(registerControllerWithTitle:version:controller:);
        NSString *title = @"关键词回复";
        NSString *ver   = @"1.2.0";
        NSString *cls   = @"KWSettingVC";
        void *p1 = (__bridge void *)title;
        void *p2 = (__bridge void *)ver;
        void *p3 = (__bridge void *)cls;
        [inv setArgument:&p1 atIndex:2];
        [inv setArgument:&p2 atIndex:3];
        [inv setArgument:&p3 atIndex:4];
        [inv invoke];
        NSLog(@"[KWReply] registered into WCPluginsMgr");
    } @catch (NSException *e) {
        NSLog(@"[KWReply] register failed: %@", e);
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
        });
    });
}
