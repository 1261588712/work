// PSConfig.h — 配置与共享模型
// 键名与原插件 siwenjiajia 保持一致，配置可直接沿用

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 主页伪装

extern NSString *const kPSProfileEnabled;        // sjj_spoof_account_enabled_v1
extern NSString *const kPSProfileTargetUid;      // sjj_spoof_account_target_uid_v1
extern NSString *const kPSProfileTargetSecUid;   // sjj_spoof_account_target_sec_uid_v1
extern NSString *const kPSProfileNickname;       // sjj_spoof_account_nickname_v1
extern NSString *const kPSProfileHandle;         // sjj_spoof_account_handle_v1
extern NSString *const kPSProfileSignature;      // sjj_spoof_account_signature_v1
extern NSString *const kPSProfileAvatar;         // sjj_spoof_account_avatar_v1
extern NSString *const kPSProfileCover;          // sjj_spoof_account_cover_v1
extern NSString *const kPSProfileFollowerCount;  // sjj_spoof_account_follower_count_v1
extern NSString *const kPSProfileFollowingCount; // sjj_spoof_account_following_count_v1
extern NSString *const kPSProfileLikesCount;     // sjj_spoof_account_likes_count_v1
extern NSString *const kPSProfileFriendsCount;   // sjj_spoof_account_friends_count_v1
extern NSString *const kPSProfileButtonEnabled;  // sjj_spoof_account_profile_button_enabled_v1
extern NSString *const kPSProfileWatermark;      // sjj_spoof_account_home_watermark_enabled_v1
extern NSString *const kPSProfileFrozenUntil;    // 冻结到期时间戳

#pragma mark - 直播礼物伪装（键名逐字节对齐二进制 CFString）

extern NSString *const kPSGiftEnabled;           // sjj_live_gift_toggle
extern NSString *const kPSGiftLocalConfig;       // sjj_native_live_gift_local_config
extern NSString *const kPSGiftWatermark;         // sjj_live_gift_watermark
extern NSString *const kPSGiftHideWatermark;     // sjj_native_live_gift_hide_watermark
extern NSString *const kPSGiftWatermarkUsage;    // com.sjj.live-gift-watermark.usage
extern NSString *const kPSGiftDiamonds;          // sjj_live_gift_diamonds
extern NSString *const kPSGiftWealthLevel;       // sjj_live_gift_wealth_level
extern NSString *const kPSGiftEntryEnabled;      // sjj_live_gift_entry_enabled
extern NSString *const kPSGiftBanner;            // sjj_live_gift_entry_banner
extern NSString *const kPSGiftComboEnabled;      // sjj_live_gift_combo_enabled
extern NSString *const kPSGiftComboMax;          // sjj_live_gift_combo_max
extern NSString *const kPSGiftComboWindow;       // sjj_live_gift_combo_window_ms
extern NSString *const kPSGiftComboStep;         // sjj_live_gift_combo_step

/// 通知：伪装状态变更 / 送出一次模拟礼物
extern NSString *const kPSGiftNotifyState;       // PSGiftLocalStateDidChange
extern NSString *const kPSGiftNotifyRecorded;    // PSGiftRecorded

#pragma mark - 模型

@interface PSPersona : NSObject
@property (copy) NSString *uid;
@property (copy) NSString *secUid;
@property (copy) NSString *nickname;
@property (copy) NSString *handle;
@property (copy) NSString *signature;
@property (copy) NSString *avatarURL;
@property (copy) NSString *coverURL;
@property (assign) long long followerCount;
@property (assign) long long followingCount;
@property (assign) long long likesCount;
@property (assign) long long friendsCount;

+ (instancetype)current;
+ (void)save:(PSPersona *)p;
+ (void)clear;
- (BOOL)isActive;               // 开关开启 + 有目标 + 未冻结
- (BOOL)matchesUser:(id)user;   // 该 AWEUserModel 是否为伪装目标
@end

#pragma mark - 工具

// .xm（Logos→Objective-C++）与 .m（Objective-C）混编时，
// 这些 C 函数必须用 extern "C" 声明，否则 C++ mangling 会导致链接符号不匹配。
#ifdef __cplusplus
extern "C" {
#endif

BOOL PSPrefBool(NSString *key, BOOL fallback);
NSInteger PSPrefInt(NSString *key, NSInteger fallback);
void PSPrefSetBool(NSString *key, BOOL v);
void PSPrefSetInt(NSString *key, NSInteger v);
NSString *PSPrefString(NSString *key);

/// 当前进程是否为宿主 App（抖音）。
/// 同一个 dylib 也会注入设置 App，UI 注入一律先过这一层。
BOOL PSInHostApp(void);

id PSValue(id obj, NSString *key);
id PSFirst(id obj, NSArray<NSString *> *keys);
BOOL PSResponds(id obj, NSString *sel);
void PSSend(id obj, NSString *sel, id arg);

/// 数字转抖音风格："1.2万" / "3.4亿"
NSString *PSFormatCount(long long n);

/// 主页伪装对外 API
BOOL PSApplySpoofFromUser(id user);          // 接受 JSON 字典或 AWEUserModel 实例
NSString *PSLastProfileSummary(void);       // "昵称 (uid)"，没有则返回 nil
BOOL PSApplySpoofFromLastProfile(void);
void PSClearSpoof(void);
BOOL PSProfileActive(void);
BOOL PSIsTargetUser(id user);

/// 主页伪装热路径初始化：只在主线程调一次。
/// 负责装载 persona 缓存并注册配置变更监听。
/// hook 函数本身绝不做这些事——启动早期并发调用会死锁。
void PSProfileSpoofInit(void);

/// 在别人主页的「更多」面板里贴一个「伪装主页」按钮（幂等，任意时机可调）。
void PSHUDAttachSpoofButton(void);

/// 当前是否停在「我的」主页（替换窗口开着）。
BOOL PSInMyProfile(void);

/// 当前正在浏览的他人主页资料（没有则 nil）。
id PSCurrentProfileUser(void);

/// 用「当前正在浏览的主页」作为伪装目标。
BOOL PSApplySpoofFromCurrentProfile(void);

/// App 内悬浮入口：注册窗口可见通知，在 keyWindow 上挂一个可拖动小球。
/// 不注册任何 hook，所以不会影响抖音的启动时序。
void PSHUDStart(void);

/// 直播礼物伪装对外 API
BOOL PSGiftActive(void);              // 开关开 + 处于直播间
void PSGiftSetEnabled(BOOL on);
BOOL PSGiftPlayCurrentSelection(id panelModel, id anchor, NSInteger combo);
long long PSGiftFakeBalance(void);    // 面板展示用的伪装余额

/// 连击状态：返回当前累计次数（未开始返回 0），first=YES 开新一轮
NSInteger PSGiftComboTick(BOOL first, NSInteger delta);
NSInteger PSGiftComboCurrent(void);
void PSGiftComboReset(void);
BOOL PSGiftComboEnabled(void);

/// 在沙盒里写一行日志（/var/mobile/Library/Preferences/sjj-lite.log）
void PSLog(NSString *fmt, ...);

#ifdef __cplusplus
} // extern "C"
#endif

NS_ASSUME_NONNULL_END
