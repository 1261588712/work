// ProfileSpoof.xm — 主页伪装
// 还原自 siwenjiajia.dylib 41.4.2
//
// ── 二进制证据链 ────────────────────────────────────────────────
// 0x7a99e8  PSProfileSpoofInstall()  —— 81 处 SJJHook 注册
// 0x7aa660  nickname getter  —— %orig 后做 4 层判定，命中则返回本地值
// 0x7ab774  AWENetworkService get...  —— 15 个网络方法统一旁路，抓主页响应
// 0x7adxxx  六个 AWEProfile*Component 的 configCell:index:model:  —— UI 兜底
//
// hook 清单（从 hooks_all.json 提取，共 81 处）：
//   AWEUserModel ×21        nickname / signature / shortID / uniqueID /
//                           uniqueIDForShow / avatar* / profileCover /
//                           followerCount / followingCount / favoritedCount /
//                           friendsCount / followerCountStr / totalFavoriteStr
//   AWENetworkService ×15   getWithURLString:params:* / postWithURLString:params:*
//   AWEPostWorkDataCenter ×4
//   AWEUserPostsDataManager ×18
//   AWEProfilePreloadPost ×3
//   AWEProfileHeaderIdContentComponent_NEWAPI / Context / Configuration   idStr
//   AWEUserWorkCellContext  updateContentWith: / blCountLableText / bCountLableText
//   AWEProfileSocialStatistic{Fans,Praise,Follow,Friend,Mutual}Component
//   AWEProfileAvatarSectionControllerV2
//   AWEProfileHeaderContainerView / ContainerViewController

#import "PSConfig.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// ── 探针打点：每个 hook 入口写一行，带 M/B 线程标记
//    M = 主线程，B = 后台线程。卡住时最后一条即元凶，线程标记决定影响面。
#import <stdatomic.h>
#import <pthread.h>

#define PSTRACE(tag) do { \
    static _Atomic int _psc; \
    int _psn = atomic_fetch_add_explicit(&_psc, 1, memory_order_relaxed); \
    if (_psn < 4) PSLog(@"H%s %s #%d", pthread_main_np() ? "M" : "B", tag, _psn); \
} while (0)

#pragma mark - 缓存（hook 热路径只读一个 volatile 标志，零锁零 IO）

// 热路径（每个 getter 每次调用）必须绝对无阻塞：
// 不碰 dispatch_once、不碰 NSUserDefaults、不碰 NSOperationQueue。
// 原插件 siwenjiajia.dylib 的 getter hook 也是纯内存读，
// 一旦在 hook 里做默认值/通知这类初始化，启动早期多线程并发时极易死锁。
static PSPersona *gPersona;
static NSString *gTargetUid;
static NSString *gTargetSecUid;
static volatile BOOL gActive = NO;

static void PSReloadPersona(void) {
    PSPersona *p = [PSPersona current];
    gPersona = p;
    gTargetUid = [p.uid copy];
    gTargetSecUid = [p.secUid copy];
    gActive = [p isActive] ? YES : NO;
}

// 只在主线程调用一次（由 Tweak.xm 的 %ctor 在 main queue 上触发）
void PSProfileSpoofInit(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;

    PSReloadPersona();

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:NSUserDefaultsDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(__unused NSNotification *n) {
        dispatch_async(dispatch_get_main_queue(), ^{ PSReloadPersona(); });
    }];
    [nc addObserverForName:@"PSProfileChanged"
                    object:nil
                     queue:nil
                usingBlock:^(__unused NSNotification *n) {
        dispatch_async(dispatch_get_main_queue(), ^{ PSReloadPersona(); });
    }];
}

BOOL PSProfileActive(void) {
    return gActive;
}

BOOL PSIsTargetUser(id user) {
    if (!PSProfileActive() || !user) return NO;
    NSString *u = [PSFirst(user, @[@"uid", @"userID", @"id_p"]) description];
    NSString *s = [PSFirst(user, @[@"secUid", @"sec_user_id", @"secUserID"]) description];
    if (gTargetUid.length && [u isEqualToString:gTargetUid]) return YES;
    if (gTargetSecUid.length && [s isEqualToString:gTargetSecUid]) return YES;
    return NO;
}

static NSString *PSTargetUidOf(id user) {
    id v = PSFirst(user, @[@"uid", @"userID", @"id_p"]);
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v respondsToSelector:@selector(stringValue)]) return [v stringValue];
    return nil;
}

#pragma mark - 主页水印

static const NSInteger kPSWatermarkTag = 0x50534D4B; // 'PSMK'

static void PSAttachProfileWatermark(UIView *host) {
    if (!host) return;
    if (!PSPrefBool(kPSProfileWatermark, YES)) return;
    if ([host viewWithTag:kPSWatermarkTag]) return;

    UILabel *lab = [[UILabel alloc] init];
    lab.text = @"  本机模拟资料 · 非真实账号  ";
    lab.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    lab.textColor = [UIColor colorWithWhite:1.0 alpha:0.9];
    lab.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    lab.layer.cornerRadius = 9;
    lab.clipsToBounds = YES;
    lab.textAlignment = NSTextAlignmentCenter;
    lab.tag = kPSWatermarkTag;
    lab.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:lab];

    [NSLayoutConstraint activateConstraints:@[
        [lab.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [lab.topAnchor constraintEqualToAnchor:host.topAnchor constant:96],
        [lab.heightAnchor constraintEqualToConstant:18],
    ]];
}

#pragma mark - HOOK: AWEUserModel（21 个属性）

%hook AWEUserModel

- (NSString *)nickname {
    PSTRACE("nickname_L120");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.nickname.length) return gPersona.nickname;
    return o;
}

- (NSString *)signature {
    PSTRACE("signature_L126");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.signature.length) return gPersona.signature;
    return o;
}

- (NSString *)shortID {
    PSTRACE("shortID_L132");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueID {
    PSTRACE("uniqueID_L138");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueIDForShow {
    PSTRACE("uniqueIDForShow_L144");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)avatarMedium {
    PSTRACE("avatarMedium_L150");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarThumb {
    PSTRACE("avatarThumb_L156");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarLarger {
    PSTRACE("avatarLarger_L162");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar300 {
    PSTRACE("avatar300_L168");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar168 {
    PSTRACE("avatar168_L174");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSArray *)avatarURLs {
    PSTRACE("avatarURLs_L180");
    NSArray *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return @[gPersona.avatarURL];
    return o;
}

- (NSString *)profileCover {
    PSTRACE("profileCover_L186");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (NSString *)whiteProfileCover {
    PSTRACE("whiteProfileCover_L192");
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (long long)followerCount {
    PSTRACE("followerCount_L198");
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.followerCount > 0) return gPersona.followerCount;
    return o;
}

- (long long)followingCount {
    PSTRACE("followingCount_L204");
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.followingCount > 0) return gPersona.followingCount;
    return o;
}

- (long long)favoritedCount {
    PSTRACE("favoritedCount_L210");
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.likesCount > 0) return gPersona.likesCount;
    return o;
}

- (long long)friendsCount {
    PSTRACE("friendsCount_L216");
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (long long)friendCount {
    PSTRACE("friendCount_L222");
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (NSString *)followerCountStr {
    PSTRACE("followerCountStr_L228");
    NSString *o = %orig;
    if (!PSIsTargetUser(self) || gPersona.followerCount <= 0) return o;
    return PSFormatCount(gPersona.followerCount);
}

- (NSString *)totalFavoriteStr {
    PSTRACE("totalFavoriteStr_L234");
    NSString *o = %orig;
    if (!PSIsTargetUser(self) || gPersona.likesCount <= 0) return o;
    return PSFormatCount(gPersona.likesCount);
}

%end

#pragma mark - HOOK: 网络层（抓主页响应）

static void PSCaptureProfileFromResponse(id response, NSString *url) {
    if (!response || !url) return;
    if (![url containsString:@"user"]) return;

    NSDictionary *dict = nil;
    if ([response isKindOfClass:[NSDictionary class]]) {
        dict = response;
    } else if ([response isKindOfClass:[NSData class]]) {
        dict = [NSJSONSerialization JSONObjectWithData:response options:0 error:nil];
    }
    if (![dict isKindOfClass:[NSDictionary class]]) return;

    id user = dict[@"user"] ?: dict[@"user_info"] ?: dict[@"userInfo"];
    if (![user isKindOfClass:[NSDictionary class]]) return;

    NSString *uid = PSTargetUidOf(user);
    if (!uid.length) return;

    [[NSUserDefaults standardUserDefaults] setObject:user forKey:@"ps_last_profile_user"];
    [[NSUserDefaults standardUserDefaults] setObject:uid forKey:@"ps_last_profile_uid"];
}

%hook AWENetworkService

- (void)getWithURLString:(NSString *)url
                  params:(id)params
              modelClass:(Class)cls
              completion:(id)completion {
    PSTRACE("getWithURLString_L268");
    if (!completion || !PSProfileActive()) { %orig; return; }

    id wrapped = ^(id response, id error) {
        PSCaptureProfileFromResponse(response, url);
        if (completion) ((void (^)(id, id))completion)(response, error);
    };
    %orig(url, params, cls, wrapped);
}

- (void)getWithURLString:(NSString *)url
                  params:(id)params
              completion:(id)completion {
    PSTRACE("getWithURLString_L281");
    if (!completion || !PSProfileActive()) { %orig; return; }

    id wrapped = ^(id response, id error) {
        PSCaptureProfileFromResponse(response, url);
        if (completion) ((void (^)(id, id))completion)(response, error);
    };
    %orig(url, params, wrapped);
}

%end

#pragma mark - HOOK: UI 兜底

%hook AWEProfileHeaderContainerView

- (void)configWithContext:(id)ctx {
    PSTRACE("configWithContext_L299");
    %orig;
    if (PSProfileActive()) PSAttachProfileWatermark((UIView *)self);
}

%end

%hook AWEProfileHeaderContainerViewController

- (void)viewDidLayoutSubviews {
    PSTRACE("viewDidLayoutSubviews_L308");
    %orig;
    if (!PSProfileActive()) return;
    id user = PSValue(self, @"user");
    UIView *hostView = PSValue(self, @"view");
    if (PSIsTargetUser(user)) PSAttachProfileWatermark(hostView);
}

%end

%hook AWEProfileSocialStatisticFansComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
    PSTRACE("configCell_L320");
    %orig;
    if (!PSProfileActive() || gPersona.followerCount <= 0) return;
    UILabel *lab = PSValue(cell, @"countLabel") ?: PSValue(cell, @"titleLabel");
    if ([lab isKindOfClass:[UILabel class]])
        lab.text = PSFormatCount(gPersona.followerCount);
}

%end

%hook AWEProfileSocialStatisticPraiseComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
    PSTRACE("configCell_L332");
    %orig;
    if (!PSProfileActive() || gPersona.likesCount <= 0) return;
    UILabel *lab = PSValue(cell, @"countLabel") ?: PSValue(cell, @"titleLabel");
    if ([lab isKindOfClass:[UILabel class]])
        lab.text = PSFormatCount(gPersona.likesCount);
}

%end

%hook AWEProfileSocialStatisticFollowComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
    PSTRACE("configCell_L344");
    %orig;
    if (!PSProfileActive() || gPersona.followingCount <= 0) return;
    UILabel *lab = PSValue(cell, @"countLabel") ?: PSValue(cell, @"titleLabel");
    if ([lab isKindOfClass:[UILabel class]])
        lab.text = PSFormatCount(gPersona.followingCount);
}

%end

#pragma mark - 对外 API

BOOL PSApplySpoofFromUser(NSDictionary *user) {
    if (![user isKindOfClass:[NSDictionary class]]) return NO;

    PSPersona *p = [PSPersona new];
    p.uid       = PSTargetUidOf(user);
    p.secUid    = [PSFirst(user, @[@"sec_uid", @"secUid"]) description];
    p.nickname  = PSFirst(user, @[@"nickname", @"nickName"]);
    p.handle    = PSFirst(user, @[@"unique_id", @"shortId", @"uniqueId"]);
    p.signature = PSFirst(user, @[@"signature"]);

    id av = PSFirst(user, @[@"avatar_larger", @"avatar_medium", @"avatar_thumb"]);
    id avURLs = PSFirst(av, @[@"url_list", @"urlList"]);
    if ([avURLs isKindOfClass:[NSArray class]] && [(NSArray *)avURLs count])
        p.avatarURL = [(NSArray *)avURLs firstObject];
    else if ([av isKindOfClass:[NSString class]])
        p.avatarURL = av;

    id cover = PSFirst(user, @[@"cover_url", @"coverUrl"]);
    if ([cover isKindOfClass:[NSArray class]] && [(NSArray *)cover count])
        p.coverURL = [(NSArray *)cover firstObject];

    p.followerCount  = [PSFirst(user, @[@"follower_count", @"followerCount"]) longLongValue];
    p.followingCount = [PSFirst(user, @[@"following_count", @"followingCount"]) longLongValue];
    p.likesCount     = [PSFirst(user, @[@"total_favorited", @"favoriting_count"]) longLongValue];
    p.friendsCount   = [PSFirst(user, @[@"friend_count", @"friends_count"]) longLongValue];

    if (!p.uid.length && !p.secUid.length) return NO;

    [PSPersona save:p];
    PSPrefSetBool(kPSProfileEnabled, YES);
    PSReloadPersona();

    [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
    PSLog(@"profile spoof applied: uid=%@ nick=%@", p.uid, p.nickname);
    return YES;
}

BOOL PSApplySpoofFromLastProfile(void) {
    NSDictionary *user = [[NSUserDefaults standardUserDefaults]
                          objectForKey:@"ps_last_profile_user"];
    if (![user isKindOfClass:[NSDictionary class]]) return NO;
    return PSApplySpoofFromUser(user);
}

void PSClearSpoof(void) {
    [PSPersona clear];
    PSReloadPersona();
    [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
    PSLog(@"profile spoof cleared");
}
