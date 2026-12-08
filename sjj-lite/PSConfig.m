// PSConfig.m
#import "PSConfig.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

NSString *const kPSProfileEnabled        = @"sjj_spoof_account_enabled_v1";
NSString *const kPSProfileTargetUid      = @"sjj_spoof_account_target_uid_v1";
NSString *const kPSProfileTargetSecUid   = @"sjj_spoof_account_target_sec_uid_v1";
NSString *const kPSProfileNickname       = @"sjj_spoof_account_nickname_v1";
NSString *const kPSProfileHandle         = @"sjj_spoof_account_handle_v1";
NSString *const kPSProfileSignature      = @"sjj_spoof_account_signature_v1";
NSString *const kPSProfileAvatar         = @"sjj_spoof_account_avatar_v1";
NSString *const kPSProfileCover          = @"sjj_spoof_account_cover_v1";
NSString *const kPSProfileFollowerCount  = @"sjj_spoof_account_follower_count_v1";
NSString *const kPSProfileFollowingCount = @"sjj_spoof_account_following_count_v1";
NSString *const kPSProfileLikesCount     = @"sjj_spoof_account_likes_count_v1";
NSString *const kPSProfileFriendsCount   = @"sjj_spoof_account_friends_count_v1";
NSString *const kPSProfileButtonEnabled  = @"sjj_spoof_account_profile_button_enabled_v1";
NSString *const kPSProfileWatermark      = @"sjj_spoof_account_home_watermark_enabled_v1";
NSString *const kPSProfileFrozenUntil    = @"sjj_spoof_account_frozen_until_v1";

// 以下键名与 siwenjiajia.dylib 里的 CFString 逐字节一致：
//   0x4af924 开关判定读取 sjj_live_gift_toggle
//   0x4afdfc 水印策略读取 sjj_native_live_gift_hide_watermark + com.sjj.live-gift-watermark.usage
//   0x4be6c4 余额伪造读取 sjj_live_gift_diamonds
NSString *const kPSGiftEnabled        = @"sjj_live_gift_toggle";
NSString *const kPSGiftLocalConfig    = @"sjj_native_live_gift_local_config";
NSString *const kPSGiftWatermark      = @"sjj_live_gift_watermark";
NSString *const kPSGiftHideWatermark  = @"sjj_native_live_gift_hide_watermark";
NSString *const kPSGiftWatermarkUsage = @"com.sjj.live-gift-watermark.usage";
NSString *const kPSGiftDiamonds       = @"sjj_live_gift_diamonds";
NSString *const kPSGiftWealthLevel    = @"sjj_live_gift_wealth_level";
NSString *const kPSGiftEntryEnabled   = @"sjj_live_gift_entry_enabled";
NSString *const kPSGiftBanner         = @"sjj_live_gift_entry_banner";
NSString *const kPSGiftComboEnabled   = @"sjj_live_gift_combo_enabled";
NSString *const kPSGiftComboMax       = @"sjj_live_gift_combo_max";
NSString *const kPSGiftComboWindow    = @"sjj_live_gift_combo_window_ms";
NSString *const kPSGiftComboStep      = @"sjj_live_gift_combo_step";

NSString *const kPSGiftNotifyState    = @"PSGiftLocalStateDidChange";
NSString *const kPSGiftNotifyRecorded = @"PSGiftRecorded";

#pragma mark - 工具

BOOL PSInHostApp(void) {
    static BOOL v;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *b = [NSBundle mainBundle].bundleIdentifier;
        v = [b isEqualToString:@"com.ss.iphone.ugc.Aweme"];
    });
    return v;
}

// 配置统一落在抖音自己的 preferences 域。
//
// 之前用 [NSUserDefaults standardUserDefaults]，在两个进程里指向不同的文件：
//   - 抖音进程   → com.ss.iphone.ugc.Aweme   （正确）
//   - 设置面板   → com.apple.Preferences     （错，改完抖音读不到）
// 改成显式指定域的 CFPreferences，两个进程读写同一份数据。
static NSString *const kPSPrefDomain = @"com.ss.iphone.ugc.Aweme";

static id PSPrefObject(NSString *key) {
    if (!key.length) return nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                    (__bridge CFStringRef)kPSPrefDomain);
    return (__bridge_transfer id)v;
}

BOOL PSPrefBool(NSString *key, BOOL fallback) {
    id v = PSPrefObject(key);
    return v ? [v boolValue] : fallback;
}

NSInteger PSPrefInt(NSString *key, NSInteger fallback) {
    id v = PSPrefObject(key);
    return v ? [v integerValue] : fallback;
}

void PSPrefSetBool(NSString *key, BOOL v) {
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(v),
                             (__bridge CFStringRef)kPSPrefDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kPSPrefDomain);
}

void PSPrefSetInt(NSString *key, NSInteger v) {
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(v),
                             (__bridge CFStringRef)kPSPrefDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kPSPrefDomain);
}

NSString *PSPrefString(NSString *key) {
    id v = PSPrefObject(key);
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

id PSValue(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try {
        if ([obj isKindOfClass:[NSDictionary class]])
            return [(NSDictionary *)obj objectForKey:key];
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) { return nil; }
}

id PSFirst(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        id v = PSValue(obj, k);
        if (v && v != [NSNull null]) return v;
    }
    return nil;
}

BOOL PSResponds(id obj, NSString *sel) {
    return obj && [obj respondsToSelector:NSSelectorFromString(sel)];
}

void PSSend(id obj, NSString *sel, id arg) {
    if (!PSResponds(obj, sel)) return;
    ((void (*)(id, SEL, id))objc_msgSend)(obj, NSSelectorFromString(sel), arg);
}

NSString *PSFormatCount(long long n) {
    if (n < 10000) return [NSString stringWithFormat:@"%lld", n];
    if (n < 100000000) {
        double v = n / 10000.0;
        return (v >= 100) ? [NSString stringWithFormat:@"%.0f万", v]
                          : [NSString stringWithFormat:@"%.1f万", v];
    }
    return [NSString stringWithFormat:@"%.1f亿", n / 100000000.0];
}

void PSLog(NSString *fmt, ...) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // rootless 下 /var/mobile/Library/Preferences 未必可写，
        // 挑第一个可写目录，保证日志一定落盘，便于定位启动卡点。
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *cands = @[
            @"/var/mobile/Library/Preferences/sjj-lite.log",
            [NSTemporaryDirectory() stringByAppendingPathComponent:@"sjj-lite.log"],
            [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/sjj-lite.log"],
        ];
        for (NSString *c in cands) {
            NSString *dir = [c stringByDeletingLastPathComponent];
            if ([fm isWritableFileAtPath:dir]) { path = c; break; }
        }
        if (!path) path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"sjj-lite.log"];
    });
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [df stringFromDate:[NSDate date]], s];

    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } else {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

#pragma mark - PSPersona

@implementation PSPersona

+ (instancetype)current {
    PSPersona *p = [PSPersona new];
    p.uid            = PSPrefString(kPSProfileTargetUid);
    p.secUid         = PSPrefString(kPSProfileTargetSecUid);
    p.nickname       = PSPrefString(kPSProfileNickname);
    p.handle         = PSPrefString(kPSProfileHandle);
    p.signature      = PSPrefString(kPSProfileSignature);
    p.avatarURL      = PSPrefString(kPSProfileAvatar);
    p.coverURL       = PSPrefString(kPSProfileCover);
    p.followerCount  = PSPrefInt(kPSProfileFollowerCount, 0);
    p.followingCount = PSPrefInt(kPSProfileFollowingCount, 0);
    p.likesCount     = PSPrefInt(kPSProfileLikesCount, 0);
    p.friendsCount   = PSPrefInt(kPSProfileFriendsCount, 0);
    return p;
}

+ (void)save:(PSPersona *)p {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (p.uid)       [d setObject:p.uid       forKey:kPSProfileTargetUid];
    if (p.secUid)    [d setObject:p.secUid    forKey:kPSProfileTargetSecUid];
    if (p.nickname)  [d setObject:p.nickname  forKey:kPSProfileNickname];
    if (p.handle)    [d setObject:p.handle    forKey:kPSProfileHandle];
    if (p.signature) [d setObject:p.signature forKey:kPSProfileSignature];
    if (p.avatarURL) [d setObject:p.avatarURL forKey:kPSProfileAvatar];
    if (p.coverURL)  [d setObject:p.coverURL  forKey:kPSProfileCover];
    [d setInteger:p.followerCount  forKey:kPSProfileFollowerCount];
    [d setInteger:p.followingCount forKey:kPSProfileFollowingCount];
    [d setInteger:p.likesCount     forKey:kPSProfileLikesCount];
    [d setInteger:p.friendsCount   forKey:kPSProfileFriendsCount];
    [d synchronize];
}

+ (void)clear {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    for (NSString *k in @[kPSProfileTargetUid, kPSProfileTargetSecUid, kPSProfileNickname,
                          kPSProfileHandle, kPSProfileSignature, kPSProfileAvatar,
                          kPSProfileCover, kPSProfileFollowerCount, kPSProfileFollowingCount,
                          kPSProfileLikesCount, kPSProfileFriendsCount, kPSProfileFrozenUntil]) {
        [d removeObjectForKey:k];
    }
    [d synchronize];
}

- (BOOL)isActive {
    if (!PSPrefBool(kPSProfileEnabled, NO)) return NO;
    if (!self.uid.length && !self.secUid.length) return NO;

    NSTimeInterval frozen = [[NSUserDefaults standardUserDefaults]
                             doubleForKey:kPSProfileFrozenUntil];
    if (frozen > [[NSDate date] timeIntervalSince1970]) return NO;

    return YES;
}

- (BOOL)matchesUser:(id)user {
    if (!user || !self.isActive) return NO;
    NSString *u = [PSFirst(user, @[@"uid", @"userID", @"id_p"]) description];
    NSString *s = [PSFirst(user, @[@"secUid", @"sec_user_id", @"secUserID"]) description];

    if (self.uid.length && [u isEqualToString:self.uid]) return YES;
    if (self.secUid.length && [s isEqualToString:self.secUid]) return YES;
    return NO;
}

@end

#pragma mark - 连击状态机
// 对应二进制 0x4a8cb4 isFirstCombo 分支 + 0x14017ca 关联对象 key。
// 原插件把 combo context 用 associated object 挂在 config 上，送礼出口再取出。
// 这里做成进程级单例：first=YES 开新轮，first=NO 在窗口内累加。
//
// 窗口语义：抖音连击是「连续点击同一礼物」，间隔超过 comboWindow 就重新计数。
// 上限 comboMax 防止 UI 数字溢出；step 允许一次点击加多（群连击）。

typedef struct {
    NSInteger count;
    NSTimeInterval last;
    NSString *giftKey;
} PSComboState;

static PSComboState PSCombo;

BOOL PSGiftComboEnabled(void) {
    return PSPrefBool(kPSGiftComboEnabled, YES);
}

NSInteger PSGiftComboCurrent(void) {
    if (!PSGiftComboEnabled()) return 0;
    return PSCombo.count;
}

void PSGiftComboReset(void) {
    PSCombo.count = 0;
    PSCombo.last = 0;
    PSCombo.giftKey = nil;
}

NSInteger PSGiftComboTick(BOOL first, NSInteger delta) {
    if (!PSGiftComboEnabled()) return MAX(delta, 1);

    NSInteger mx = (NSInteger)PSPrefInt(kPSGiftComboMax, 99);
    NSInteger step = (NSInteger)PSPrefInt(kPSGiftComboStep, 1);
    NSInteger window = (NSInteger)PSPrefInt(kPSGiftComboWindow, 3000);
    if (mx < 1) mx = 99;
    if (step < 1) step = 1;
    if (window < 100) window = 3000;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    BOOL expired = (now - PSCombo.last) > (window / 1000.0);

    if (first || expired || PSCombo.count <= 0) {
        PSCombo.count = MAX(delta, step);
    } else {
        PSCombo.count += (delta > 0 ? delta : step);
    }
    if (PSCombo.count > mx) PSCombo.count = mx;

    PSCombo.last = now;
    return PSCombo.count;
}

#pragma mark - 礼物状态（纯状态判定，不涉及任何 hook）
//
// 这几个函数原先是定义在 GiftSpoof.xm 里的。为了让设置面板可以独立编译
// （礼物 hook 有独立的 %group，不编进 dylib 也不该影响面板），把它们挪到这里。
// 它们只读配置、遍历视图层级，零副作用。

/// 对应二进制 0x4af924 的第三层判定：当前是否处在直播间
static BOOL PSGiftInLiveRoom(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *wins = [NSMutableArray array];
    if (app.windows.count) [wins addObjectsFromArray:app.windows];
    for (UIScene *sc in app.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (![wins containsObject:w]) [wins addObject:w];
        }
    }

    for (UIWindow *w in wins) {
        UIViewController *vc = w.rootViewController;
        int depth = 0;
        while (vc && depth++ < 24) {
            NSString *n = NSStringFromClass([vc class]);
            if ([n containsString:@"LiveRoom"] || [n containsString:@"AWELive"] ||
                [n containsString:@"IESLive"]) return YES;
            if (vc.presentedViewController) vc = vc.presentedViewController;
            else if ([vc isKindOfClass:[UINavigationController class]])
                vc = [(UINavigationController *)vc topViewController];
            else if ([vc isKindOfClass:[UITabBarController class]])
                vc = [(UITabBarController *)vc selectedViewController];
            else break;
        }
    }
    return NO;
}

BOOL PSGiftActive(void) {
    if (!PSPrefBool(kPSGiftEnabled, NO)) return NO;
    return PSGiftInLiveRoom();
}

void PSGiftSetEnabled(BOOL on) {
    PSPrefSetBool(kPSGiftEnabled, on);
    [[NSNotificationCenter defaultCenter] postNotificationName:kPSGiftNotifyState
                                                        object:nil
                                                      userInfo:@{ @"enabled": @(on) }];
}

/// 伪装余额：面板上显示的钻石数（对应 0x4be6c4）
long long PSGiftFakeBalance(void) {
    id v = PSPrefObject(kPSGiftDiamonds);
    if (v) {
        long long n = [v longLongValue];
        if (n > 0) return n;
    }
    return 9999999;
}
