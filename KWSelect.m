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
//  1.6.0：多选加固
//    · 「最多可选数量」「多选开关」两个属性的 setter 名字各版本不一致，
//      这里把所有常见命名都设一遍，命中哪个算哪个；再叠一层 KVC 兜底
//    · 回调既认复数（多选）也认单数（单选），单个选中照样返回数组
//    · 上层改成「追加」语义：哪怕这个版本的微信选择器一次只回一个，
//      选几次就攒几个，结果同样是多个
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

#pragma mark - 多选开关

/// 把「最多可选 N 个」「多选模式」这两个意图用各种可能的属性名设一遍
static void KWEnableMultiSelect(id vc, NSInteger maxCount) {
    NSInteger cap = maxCount > 0 ? maxCount : 200;

    NSArray<NSString *> *countSels = @[@"setMaxSelectionCount:",
                                       @"setM_uiMaxSelectCount:",
                                       @"setM_maxSelectCount:",
                                       @"setMaxSelectCount:",
                                       @"setM_nMaxSelectCount:",
                                       @"setM_uMaxSelectCount:",
                                       @"setM_iMaxSelectCount:",
                                       @"setM_uiMaxSelectionCount:",
                                       @"setMaxCount:"];
    for (NSString *n in countSels) KWSetInt(vc, n, cap);

    NSArray<NSString *> *multiSels = @[@"setM_bShowMultiSelectRightBtn:",
                                      @"setM_bShowMultiSelectBtn:",
                                      @"setM_bMultiSelect:",
                                      @"setM_bMutilSelect:",
                                      @"setM_bEnableMultiSelect:",
                                      @"setM_bSupportMultiSelect:",
                                      @"setM_bCanMultiSelect:",
                                      @"setM_bSelectionModeMulti:",
                                      @"setBMultiSelect:"];
    for (NSString *n in multiSels) KWSetInt(vc, n, 1);

    // KVC 兜底：属性在，但 setter 名字不在上面列表里
    for (NSString *k in @[@"m_uiMaxSelectCount", @"m_maxSelectCount", @"maxSelectCount",
                          @"m_uiMaxSelectionCount", @"m_bMultiSelect", @"m_bMutilSelect",
                          @"m_bEnableMultiSelect", @"m_bShowMultiSelectRightBtn"]) {
        @try {
            id old = [vc valueForKey:k];
            if ([old isKindOfClass:[NSNumber class]]) {
                [vc setValue:@(cap) forKey:k];
            }
        } @catch (NSException *e) {}
    }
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
    KWEnableMultiSelect(vc, maxCount);
    KWSetInt(vc, @"setUseNewSearchBar:", 1);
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

#pragma mark 回调（大小写、单复数、无 controller 版都实现，不同版本调用不同）

- (void)OnSelectSessions:(NSArray *)sessions SessionSelectController:(id)controller {
    [self handleSessions:sessions];
}

- (void)onSelectSessions:(NSArray *)sessions SessionSelectController:(id)controller {
    [self handleSessions:sessions];
}

- (void)OnSelectSessions:(NSArray *)sessions {
    [self handleSessions:sessions];
}

- (void)onSelectSessions:(NSArray *)sessions {
    [self handleSessions:sessions];
}

// 单选版本：只回一个会话对象
- (void)OnSelectSession:(id)session SessionSelectController:(id)controller {
    [self handleSessions:session ? @[session] : @[]];
}

- (void)onSelectSession:(id)session SessionSelectController:(id)controller {
    [self handleSessions:session ? @[session] : @[]];
}

- (void)OnSelectSession:(id)session SessionSelectController:(id)controller confirmed:(BOOL)confirmed {
    [self handleSessions:session ? @[session] : @[]];
}

- (void)didMultiSelectContact:(NSArray *)contacts {
    [self handleSessions:contacts];
}

- (void)OnSelectContacts:(NSArray *)contacts SessionSelectController:(id)controller {
    [self handleSessions:contacts];
}

- (void)handleSessions:(NSArray *)sessions {
    if (![sessions isKindOfClass:[NSArray class]]) {
        if (sessions) sessions = @[sessions];
        else sessions = @[];
    }

    NSMutableArray *ids   = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];

    for (id s in sessions) {
        NSString *uid = nil;
        if ([s isKindOfClass:[NSString class]]) {
            uid = (NSString *)s;
        } else {
            uid = KWStrOf(s, @[@"m_nsUsrName", @"m_nsUserName", @"userName", @"m_nsUserName"]);
            if (!uid.length) {
                // 有些版本回的是包装对象，真正的联系人挂在 m_contact 上
                id c = nil;
                @try { c = [s valueForKey:@"m_contact"]; } @catch (NSException *e) {}
                if (c && ![c isKindOfClass:[NSString class]]) {
                    uid = KWStrOf(c, @[@"m_nsUsrName", @"m_nsUserName", @"userName"]);
                }
            }
        }
        if (!uid.length || ![uid isKindOfClass:[NSString class]]) continue;
        if ([ids containsObject:uid]) continue;

        NSString *nm = nil;
        if (![s isKindOfClass:[NSString class]]) {
            nm = KWStrOf(s, @[@"m_nsRemark", @"m_nsNickName", @"nickName", @"m_nsRemarkName"]);
            if (!nm.length) {
                id c = nil;
                @try { c = [s valueForKey:@"m_contact"]; } @catch (NSException *e) {}
                if (c && ![c isKindOfClass:[NSString class]]) {
                    nm = KWStrOf(c, @[@"m_nsRemark", @"m_nsNickName", @"nickName"]);
                }
            }
        }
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
