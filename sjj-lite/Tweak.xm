// Tweak.xm — 入口
// sjj-lite：只保留「主页伪装」与「直播礼物伪装」两个功能
// 还原自 siwenjiajia.dylib（抖音 41.4.2）

#import "PSConfig.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 「伪装此人」按钮

static const NSInteger kPSSpoofBtnTag = 0x50534254; // 'PSBT'

@interface PSProfileActionButton : UIButton
@end

@implementation PSProfileActionButton

- (void)ps_tapped {
    // 优先用最近浏览的主页用户
    if (PSApplySpoofFromLastProfile()) {
        [self ps_flash:@"已伪装" ok:YES];
        return;
    }
    // 退而求其次：从响应链里找承载它的 VC，取其 user 对象
    UIResponder *r = self.nextResponder;
    int depth = 0;
    while (r && depth++ < 12) {
        if ([r isKindOfClass:[UIViewController class]]) {
            id user = PSValue(r, @"user") ?: PSValue(r, @"userModel");
            if (user && PSApplySpoofFromUser(user)) {
                [self ps_flash:@"已伪装" ok:YES];
                return;
            }
        }
        r = r.nextResponder;
    }
    [self ps_flash:@"无可伪装对象" ok:NO];
}

- (void)ps_flash:(NSString *)text ok:(BOOL)ok {
    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 160, 30)];
    tip.text = text;
    tip.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    tip.textColor = [UIColor whiteColor];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.backgroundColor = ok ? [UIColor colorWithRed:0.15 green:0.72 blue:0.44 alpha:0.95]
                             : [UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:0.95];
    tip.layer.cornerRadius = 15;
    tip.clipsToBounds = YES;
    tip.center = CGPointMake(self.superview.bounds.size.width / 2, self.frame.origin.y + 60);
    [self.superview addSubview:tip];
    [UIView animateWithDuration:0.3 delay:1.2 options:0 animations:^{
        tip.alpha = 0;
    } completion:^(__unused BOOL done) {
        [tip removeFromSuperview];
    }];
}

@end

static void PSInstallProfileButton(UIViewController *vc) {
    if (!vc || !PSPrefBool(kPSProfileButtonEnabled, YES)) return;
    UIView *stage = vc.view;
    if (!stage) return;
    if ([stage viewWithTag:kPSSpoofBtnTag]) return;

    PSProfileActionButton *btn = [PSProfileActionButton buttonWithType:UIButtonTypeCustom];
    btn.tag = kPSSpoofBtnTag;
    btn.frame = CGRectMake(stage.bounds.size.width - 58, 108, 42, 42);
    btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    btn.layer.cornerRadius = 21;
    btn.titleLabel.font = [UIFont systemFontOfSize:17];
    [btn setTitle:@"🎭" forState:UIControlStateNormal];
    [btn addTarget:btn action:@selector(ps_tapped) forControlEvents:UIControlEventTouchUpInside];
    [stage addSubview:btn];
}

%hook UIViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!PSInHostApp()) return;

    // 启动链路观测：记录前 25 个出现的 VC。
    // 若再次卡屏，日志最后一条就是卡住的位置。
    static int psVA = 0;
    if (psVA < 25) {
        PSLog(@"vda[%d] %@", psVA, NSStringFromClass([self class]));
        psVA++;
    }

    if (!PSPrefBool(kPSProfileButtonEnabled, YES)) return;

    NSString *n = NSStringFromClass([self class]);
    if (![n containsString:@"Profile"] && ![n containsString:@"User"]) return;
    PSInstallProfileButton(self);
}

%end

#pragma mark - 启动

%ctor {
    // 修复 rootless 下卡开屏：把初始化延后到主队列空闲时，
    // 避免在 App 启动关键路径上做 IO / 通知注册。
    dispatch_async(dispatch_get_main_queue(), ^{
    @autoreleasepool {
        NSBundle *main = [NSBundle mainBundle];
        NSString *bid = main.bundleIdentifier ?: @"";

        // 同一个 dylib 会注入 Aweme 和 设置 App 两个进程，
        // 只有主进程才需要初始化配置与 hook 逻辑
        BOOL inAweme = [bid isEqualToString:@"com.ss.iphone.ugc.Aweme"];
        BOOL inSettings = [bid isEqualToString:@"com.apple.Preferences"];
        PSLog(@"=== ctor enter: bid=%@ inAweme=%d inSettings=%d ===", bid, inAweme, inSettings);

        // 设置面板写的是 Aweme 的偏好域，App 侧的 NSUserDefaults 有缓存，
        // 每次回到前台同步一次，改了设置不用重启抖音
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *n) {
            [[NSUserDefaults standardUserDefaults] synchronize];
        }];

        if (!inAweme) return;

        // 首次安装写默认值；已有配置不动，与原插件共用同一批键
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

        if (![d objectForKey:kPSProfileWatermark])
            [d setBool:YES forKey:kPSProfileWatermark];
        if (![d objectForKey:kPSProfileButtonEnabled])
            [d setBool:YES forKey:kPSProfileButtonEnabled];

        if (![d objectForKey:kPSGiftWatermark])
            [d setBool:YES forKey:kPSGiftWatermark];
        if (![d objectForKey:kPSGiftEntryEnabled])
            [d setBool:YES forKey:kPSGiftEntryEnabled];
        if (![d objectForKey:kPSGiftDiamonds])
            [d setInteger:8888888 forKey:kPSGiftDiamonds];

        // 连击默认值：开 / 上限 99 / 窗口 3s / 每次 +1
        if (![d objectForKey:kPSGiftComboEnabled])
            [d setBool:YES forKey:kPSGiftComboEnabled];
        if (![d objectForKey:kPSGiftComboMax])
            [d setInteger:99 forKey:kPSGiftComboMax];
        if (![d objectForKey:kPSGiftComboWindow])
            [d setInteger:3000 forKey:kPSGiftComboWindow];
        if (![d objectForKey:kPSGiftComboStep])
            [d setInteger:1 forKey:kPSGiftComboStep];

        PSLog(@"=== ctor defaults ready, synchronizing ===");
        [d synchronize];
        PSLog(@"=== ctor done ===");

        // 设置面板改完立刻生效：把 defaults 变更转成业务通知
        [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *n) {
            [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
        }];
    }
    });
}
