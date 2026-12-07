// PSSettings.m — 设置面板
#import "PSConfig.h"
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

@interface PSSettingsController : PSListController
@end

@implementation PSSettingsController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"PSSettings" target:self];
    }
    return _specifiers;
}

#pragma mark - 主页伪装

- (void)setProfileEnabled:(id)value specifier:(PSSpecifier *)spec {
    PSPrefSetBool(kPSProfileEnabled, value ? [value boolValue] : NO);
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
}

- (id)getProfileEnabled:(PSSpecifier *)spec {
    return @(PSPrefBool(kPSProfileEnabled, NO));
}

- (void)applyFromLastProfile:(PSSpecifier *)spec {
    if (PSApplySpoofFromLastProfile()) {
        [self ps_toast:@"已从最近浏览的主页应用伪装"];
        [self reloadSpecifiers];
    } else {
        [self ps_toast:@"还没有可用的主页数据，先去翻一下对方主页"];
    }
}

- (void)clearSpoof:(PSSpecifier *)spec {
    PSClearSpoof();
    [self ps_toast:@"伪装已清除"];
    [self reloadSpecifiers];
}

- (id)currentTarget:(PSSpecifier *)spec {
    PSPersona *p = [PSPersona current];
    if (!p.uid.length) return @"未设置";
    return [NSString stringWithFormat:@"%@ (%@)", p.nickname ?: @"?", p.uid];
}

#pragma mark - 直播礼物伪装

- (void)setGiftEnabled:(id)value specifier:(PSSpecifier *)spec {
    BOOL on = value ? [value boolValue] : NO;
    PSGiftSetEnabled(on);
    [[NSNotificationCenter defaultCenter] postNotificationName:kPSGiftNotifyState
                                                        object:nil
                                                      userInfo:@{ @"enabled": @(on) }];
}

- (id)getGiftEnabled:(PSSpecifier *)spec {
    return @(PSPrefBool(kPSGiftEnabled, NO));
}

- (void)resetWatermarkQuota:(PSSpecifier *)spec {
    PSPrefSetInt(kPSGiftWatermarkUsage, 5);
    [self ps_toast:@"水印隐藏额度已重置为 5 次"];
    [self reloadSpecifiers];
}

- (id)watermarkQuota:(PSSpecifier *)spec {
    return [NSString stringWithFormat:@"剩余 %ld 次", (long)PSPrefInt(kPSGiftWatermarkUsage, 0)];
}

- (id)giftState:(PSSpecifier *)spec {
    if (!PSPrefBool(kPSGiftEnabled, NO)) return @"已关闭";
    return PSGiftActive() ? @"生效中（直播间内）" : @"等待进入直播间";
}

- (id)fakeBalance:(PSSpecifier *)spec {
    return PSFormatCount(PSGiftFakeBalance());
}

- (id)localConfigState:(PSSpecifier *)spec {
    BOOL on = PSPrefBool(kPSGiftLocalConfig, NO);
    return on ? @"浮标已展开" : @"浮标未展开";
}

#pragma mark - 连击

- (void)resetCombo:(PSSpecifier *)spec {
    PSGiftComboReset();
    [self ps_toast:@"连击计数已归零"];
    [self reloadSpecifiers];
}

- (id)comboState:(PSSpecifier *)spec {
    if (!PSGiftComboEnabled()) return @"未启用";
    NSInteger n = PSGiftComboCurrent();
    return n > 0 ? [NSString stringWithFormat:@"x%ld", (long)n] : @"等待连击";
}

- (void)ps_toast:(NSString *)text {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil
                                                              message:text
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:a animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [a dismissViewControllerAnimated:YES completion:nil]; });
    }];
}

@end

#pragma mark - 礼物细节
// 继承主面板控制器：水印额度 / 本地配置位这些 getter 与 action 都定义在上面，
// 子面板如果不继承，点击会 unrecognized selector。

@interface PSGiftDetailController : PSSettingsController
@end

@implementation PSGiftDetailController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"PSGift" target:self];
    }
    return _specifiers;
}

@end
