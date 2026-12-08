// PSHUD.m — App 内悬浮入口
//
// 设计原则：不注册任何 hook。
// 卡屏的教训是：只要在抖音的启动路径上多挂一个 hook，就可能改变它的初始化时序。
// 悬浮球完全靠 NSNotification 挂载，零 hook、零 swizzling，不可能阻塞启动。
//
// 入口形态：一个可拖动的圆形小球，点击弹出配置菜单。

#import "PSConfig.h"
#import <UIKit/UIKit.h>

static const NSInteger kPSBallTag = 0x50534242; // 'PSBB'

#pragma mark - 窗口与控制器

static UIWindow *PSKeyWindow(void) {
    UIWindow *found = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            if (s.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                if (w.isKeyWindow) { found = w; break; }
            }
            if (found) break;
        }
    }
    if (!found) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (w.isKeyWindow) { found = w; break; }
        }
    }
    return found;
}

static UIViewController *PSTopVC(void) {
    UIWindow *win = PSKeyWindow();
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]]) {
        UIViewController *t = [(UINavigationController *)vc topViewController];
        if (t) vc = t;
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        UIViewController *t = [(UITabBarController *)vc selectedViewController];
        if (t) vc = t;
    }
    return vc;
}

#pragma mark - 提示

static void PSShowToast(NSString *text) {
    if (!text.length) return;
    UIViewController *host = PSTopVC();
    if (!host || host.presentedViewController) return;

    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil
                                                              message:text
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [host presentViewController:a animated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [a dismissViewControllerAnimated:YES completion:nil];
    });
}

#pragma mark - 菜单

static void PSPresentMenu(void) {
    UIViewController *host = PSTopVC();
    if (!host) return;
    if (host.presentedViewController) return; // 已经有弹窗，别叠

    PSPersona *p = [PSPersona current];
    BOOL on = PSPrefBool(kPSProfileEnabled, NO);
    NSString *target = p.uid.length
        ? [NSString stringWithFormat:@"%@ (%@)", p.nickname ?: @"?", p.uid]
        : @"未设置";
    NSString *last = PSLastProfileSummary() ?: @"无";

    NSString *msg = [NSString stringWithFormat:
                     @"主页伪装：%@\n当前目标：%@\n最近浏览：%@\n\n用法：先翻一下对方主页，回来点第二项；之后打开「我的」页就是对方资料。",
                     on ? @"已开启" : @"已关闭", target, last];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"SJJ Lite"
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleActionSheet];

    BOOL cur = on;
    [sheet addAction:[UIAlertAction actionWithTitle:(cur ? @"关闭主页伪装" : @"开启主页伪装")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        BOOL next = !cur;
        PSPrefSetBool(kPSProfileEnabled, next);
        [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
        PSShowToast(next ? @"主页伪装已开启" : @"主页伪装已关闭");
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"从最近浏览的主页伪装"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        BOOL ok = PSApplySpoofFromLastProfile();
        PSShowToast(ok ? @"已应用最近浏览的主页" : @"还没有可用数据，先去翻一下对方主页");
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"清除伪装"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *act) {
        PSClearSpoof();
        PSShowToast(@"伪装已清除");
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    // iPad / 非全屏场景需要 popover 锚点，否则 present 会 exception
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        pop.sourceView = host.view;
        pop.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds),
                                    CGRectGetMidY(host.view.bounds), 1, 1);
        pop.permittedArrowDirections = (UIPopoverArrowDirection)0;
    }

    [host presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - 悬浮球

@interface PSFloatBall : UIButton
@end

@implementation PSFloatBall

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.66];
        self.layer.cornerRadius = frame.size.width / 2.0;
        self.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
        self.clipsToBounds = YES;
        self.titleLabel.font = [UIFont boldSystemFontOfSize:11];
        [self setTitle:@"SJJ" forState:UIControlStateNormal];
        [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self addTarget:self action:@selector(ps_tap) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)ps_tap {
    PSPresentMenu();
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t = [touches anyObject];
    CGPoint p = [t locationInView:self.superview];
    CGRect b = self.superview.bounds;
    CGFloat half = self.bounds.size.width / 2.0;
    if (b.size.width <= 0 || b.size.height <= 0) return;
    p.x = MAX(half, MIN(b.size.width - half, p.x));
    p.y = MAX(half, MIN(b.size.height - half, p.y));
    self.center = p;
}

@end

#pragma mark - 安装

static void PSInstallBall(UIWindow *w) {
    if (!w || !w.isKeyWindow) return;

    // 换 keyWindow 时把旧球摘掉，避免一屏多个
    for (UIWindow *other in [UIApplication sharedApplication].windows) {
        if (other == w) continue;
        UIView *old = [other viewWithTag:kPSBallTag];
        if (old) [old removeFromSuperview];
    }
    if ([w viewWithTag:kPSBallTag]) return;

    CGRect b = w.bounds;
    if (b.size.width < 80 || b.size.height < 80) return; // 启动早期的 0 尺寸窗口跳过

    CGFloat side = 44;
    PSFloatBall *ball = [[PSFloatBall alloc] initWithFrame:CGRectMake(b.size.width - side - 8,
                                                                     b.size.height * 0.60,
                                                                     side, side)];
    ball.tag = kPSBallTag;
    ball.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [w addSubview:ball];
    PSLog(@"hud ball installed on %.0fx%.0f", b.size.width, b.size.height);
}

void PSHUDStart(void) {
    static BOOL started = NO;
    if (started) return;
    started = YES;

    [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeVisibleNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        id obj = n.object;
        if (![obj isKindOfClass:[UIWindow class]]) return;
        PSInstallBall((UIWindow *)obj);
    }];

    // 通知可能早于 dylib 加载，补装一次
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        PSInstallBall(PSKeyWindow());
    });

    PSLog(@"hud started");
}
