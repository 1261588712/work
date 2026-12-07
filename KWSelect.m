//
//  KWSelect.m
//  微信原生会话选择器（SessionSelectController）的桥接
//
//  调用序列来自 PKC 0.9-8 的 PKCDTSettingVC -selectUser（地址 0x1d6cbc）：
//    NSClassFromString(@"SessionSelectController")
//    setM_delegate: self
//    setM_commonSearchScene: 8
//    setMaxSelectionCount: N
//    setUseNewSearchBar: 1 / setM_bShowMultiSelectRightBtn: 1 / setM_bKeepCurViewAfterSelect: 1
//    [MMUINavigationController initWithRootViewController:] 后 present
//  回调为 -OnSelectSessions:SessionSelectController:，数组元素取 m_nsUsrName。
//

#import "KWSelect.h"
#import <objc/message.h>

#pragma mark - 安全调用

static void KWSetObj(id o, NSString *selName, id v) {
    if (!o || !selName) return;
    SEL s = NSSelectorFromString(selName);
    if (s && [o respondsToSelector:s]) {
        ((void (*)(id, SEL, id))objc_msgSend)(o, s, v);
    }
}

static void KWSetInt(id o, NSString *selName, long v) {
    if (!o || !selName) return;
    SEL s = NSSelectorFromString(selName);
    if (s && [o respondsToSelector:s]) {
        ((void (*)(id, SEL, long))objc_msgSend)(o, s, v);
    }
}

/// 依次尝试多个取值选择器，返回第一个非空字符串
static NSString *KWStrOf(id o, NSArray<NSString *> *sels) {
    if (!o) return nil;
    for (NSString *n in sels) {
        SEL s = NSSelectorFromString(n);
        if (!s || ![o respondsToSelector:s]) continue;
        id v = ((id (*)(id, SEL))objc_msgSend)(o, s);
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) return v;
    }
    return nil;
}

#pragma mark - 存活表

static NSMutableArray *KWLivePickers(void) {
    static NSMutableArray *arr;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ arr = [NSMutableArray array]; });
    return arr;
}

#pragma mark - KWSelect

@interface KWSelect ()
@property (nonatomic, copy)   KWSelectDone      done;
@property (nonatomic, weak)   UIViewController *host;
@property (nonatomic, assign) BOOL              finished;
@end

@implementation KWSelect

+ (BOOL)available {
    return NSClassFromString(@"SessionSelectController") != nil;
}

+ (void)presentFrom:(UIViewController *)host
          onlyGroup:(BOOL)onlyGroup
           maxCount:(NSInteger)maxCount
           selected:(NSArray<NSString *> *)selectedIds
             onDone:(KWSelectDone)done {

    Class cls = NSClassFromString(@"SessionSelectController");
    if (!cls || !host) {
        if (done) done(@[], @[]);
        return;
    }

    KWSelect *picker = [[KWSelect alloc] init];
    picker.done = done;
    picker.host = host;

    id vc = ((id (*)(id, SEL))objc_msgSend)(
                ((id (*)(id, SEL))objc_msgSend)((id)cls, @selector(alloc)), @selector(init));
    if (!vc) {
        if (done) done(@[], @[]);
        return;
    }

    KWSetObj(vc, @"setM_delegate:", picker);
    KWSetInt(vc, @"setM_commonSearchScene:", 8);
    KWSetInt(vc, @"setMaxSelectionCount:", maxCount > 0 ? maxCount : 200);
    KWSetInt(vc, @"setUseNewSearchBar:", 1);
    KWSetInt(vc, @"setM_bShowMultiSelectRightBtn:", 1);
    KWSetInt(vc, @"setM_bKeepCurViewAfterSelect:", 1);
    if (onlyGroup) KWSetInt(vc, @"setM_onlyChatRoom:", 1);

    // 预选：各版本字段名不一样，命中哪个算哪个
    if (selectedIds.count) {
        for (NSString *n in @[@"setM_arrSelectedSessions:",
                              @"setM_selectedSessions:",
                              @"setSelectedSessions:",
                              @"setM_arrSelectedContacts:"]) {
            if ([vc respondsToSelector:NSSelectorFromString(n)]) {
                KWSetObj(vc, n, selectedIds);
                break;
            }
        }
    }

    UINavigationController *nav;
    Class navCls = NSClassFromString(@"MMUINavigationController");
    if (navCls) {
        nav = ((id (*)(id, SEL, id))objc_msgSend)(
                  ((id (*)(id, SEL))objc_msgSend)((id)navCls, @selector(alloc)),
                  @selector(initWithRootViewController:), vc);
    } else {
        nav = [[UINavigationController alloc] initWithRootViewController:vc];
    }

    [KWLivePickers() addObject:picker];

    // 用户直接左滑关闭时不走回调，兜一个定时清理，避免 delegate 泄漏
    __weak KWSelect *weakSelf = picker;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(600 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        KWSelect *s = weakSelf;
        if (s && !s.finished) [s finishWith:@[] names:@[]];
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        [host presentViewController:nav animated:YES completion:nil];
    });
}

#pragma mark 回调（大小写两种都实现，不同版本调用不同）

- (void)OnSelectSessions:(NSArray *)sessions SessionSelectController:(id)controller {
    [self handleSessions:sessions];
}

- (void)onSelectSessions:(NSArray *)sessions SessionSelectController:(id)controller {
    [self handleSessions:sessions];
}

- (void)didMultiSelectContact:(NSArray *)contacts {
    [self handleSessions:contacts];
}

- (void)handleSessions:(NSArray *)sessions {
    NSMutableArray *ids   = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];

    for (id s in sessions) {
        NSString *uid = KWStrOf(s, @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"m_nsUserName"]);
        if ([uid isKindOfClass:[NSString class]] && uid.length == 0) uid = nil;
        if (!uid.length && [s isKindOfClass:[NSString class]]) uid = s;
        if (!uid.length) continue;

        NSString *nm = KWStrOf(s, @[@"m_nsRemark", @"m_nsNickName", @"nickName", @"m_nsRemarkName"]);
        [ids addObject:uid];
        [names addObject:(nm.length ? nm : uid)];
    }
    [self finishWith:ids names:names];
}

- (void)finishWith:(NSArray *)ids names:(NSArray *)names {
    if (self.finished) return;
    self.finished = YES;

    KWSelectDone cb = self.done;
    self.done = nil;

    UIViewController *h = self.host;
    [KWLivePickers() removeObject:self];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (h.presentedViewController) {
            [h dismissViewControllerAnimated:YES completion:nil];
        }
        if (cb) cb(ids ?: @[], names ?: @[]);
    });
}

@end
