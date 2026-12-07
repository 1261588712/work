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

#pragma mark - 缓存（避免每次 getter 都读 NSUserDefaults）

static PSPersona *gPersona;
static NSString *gTargetUid;
static NSString *gTargetSecUid;
static BOOL gActive;
static dispatch_once_t gOnce;

static void PSReloadPersona(void) {
    gPersona = [PSPersona current];
    gTargetUid = [gPersona.uid copy];
    gTargetSecUid = [gPersona.secUid copy];
    gActive = [gPersona isActive];
}

BOOL PSProfileActive(void) {
    dispatch_once(&gOnce, ^{
        PSReloadPersona();
        [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *n) {
            PSReloadPersona();
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:@"PSProfileChanged"
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *n) {
            PSReloadPersona();
        }];
    });
    return gActive && gPersona != nil;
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
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.nickname.length) return gPersona.nickname;
    return o;
}

- (NSString *)signature {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.signature.length) return gPersona.signature;
    return o;
}

- (NSString *)shortID {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueID {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueIDForShow {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)avatarMedium {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarThumb {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarLarger {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar300 {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar168 {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSArray *)avatarURLs {
    NSArray *o = %orig;
    if (PSIsTargetUser(self) && gPersona.avatarURL.length) return @[gPersona.avatarURL];
    return o;
}

- (NSString *)profileCover {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (NSString *)whiteProfileCover {
    NSString *o = %orig;
    if (PSIsTargetUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (long long)followerCount {
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.followerCount > 0) return gPersona.followerCount;
    return o;
}

- (long long)followingCount {
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.followingCount > 0) return gPersona.followingCount;
    return o;
}

- (long long)favoritedCount {
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.likesCount > 0) return gPersona.likesCount;
    return o;
}

- (long long)friendsCount {
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (long long)friendCount {
    long long o = %orig;
    if (PSIsTargetUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (NSString *)followerCountStr {
    NSString *o = %orig;
    if (!PSIsTargetUser(self) || gPersona.followerCount <= 0) return o;
    return PSFormatCount(gPersona.followerCount);
}

- (NSString *)totalFavoriteStr {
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
    %orig;
    if (PSProfileActive()) PSAttachProfileWatermark((UIView *)self);
}

%end

%hook AWEProfileHeaderContainerViewController

- (void)viewDidLayoutSubviews {
    %orig;
    if (!PSProfileActive()) return;
    id user = PSValue(self, @"user");
    UIView *hostView = PSValue(self, @"view");
    if (PSIsTargetUser(user)) PSAttachProfileWatermark(hostView);
}

%end

%hook AWEProfileSocialStatisticFansComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
    %orig;
    if (!PSProfileActive() || gPersona.followerCount <= 0) return;
    UILabel *lab = PSValue(cell, @"countLabel") ?: PSValue(cell, @"titleLabel");
    if ([lab isKindOfClass:[UILabel class]])
        lab.text = PSFormatCount(gPersona.followerCount);
}

%end

%hook AWEProfileSocialStatisticPraiseComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
    %orig;
    if (!PSProfileActive() || gPersona.likesCount <= 0) return;
    UILabel *lab = PSValue(cell, @"countLabel") ?: PSValue(cell, @"titleLabel");
    if ([lab isKindOfClass:[UILabel class]])
        lab.text = PSFormatCount(gPersona.likesCount);
}

%end

%hook AWEProfileSocialStatisticFollowComponent

- (void)configCell:(id)cell index:(NSInteger)idx model:(id)model {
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
