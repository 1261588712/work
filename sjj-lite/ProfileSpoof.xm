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

// 当前正在浏览的他人主页资料（内存留一份，菜单按钮点一下就能用）
static NSDictionary *gCurrentProfileUser;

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

// ── 替换判定：两个入口
//   ①「我的」主页（AWEUserDetailViewControllerV2 系）整页替换成目标资料
//      —— 这是主页伪装的主用法：假截图就是自己的主页长得像别人
//   ② 模型本身就是目标（从别人主页跳到详情、评论区等），按 uid 命中
//
// 早期版本只有 ②，而自己的主页上模型永远是「我」，uid 永远不等于目标，
// 于是「已开启 / 未设置」之外永远没有任何效果。
static volatile BOOL gInMyProfile = NO;

BOOL PSInMyProfile(void) { return gInMyProfile; }

static BOOL PSShouldSpoofUser(id user) {
    if (!gActive) return NO;
    if (gInMyProfile) return YES;
    return PSIsTargetUser(user);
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
    if (PSShouldSpoofUser(self) && gPersona.nickname.length) return gPersona.nickname;
    return o;
}

- (NSString *)signature {
    PSTRACE("signature_L126");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.signature.length) return gPersona.signature;
    return o;
}

- (NSString *)shortID {
    PSTRACE("shortID_L132");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueID {
    PSTRACE("uniqueID_L138");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)uniqueIDForShow {
    PSTRACE("uniqueIDForShow_L144");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.handle.length) return gPersona.handle;
    return o;
}

- (NSString *)avatarMedium {
    PSTRACE("avatarMedium_L150");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarThumb {
    PSTRACE("avatarThumb_L156");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatarLarger {
    PSTRACE("avatarLarger_L162");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar300 {
    PSTRACE("avatar300_L168");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSString *)avatar168 {
    PSTRACE("avatar168_L174");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.avatarURL.length) return gPersona.avatarURL;
    return o;
}

- (NSArray *)avatarURLs {
    PSTRACE("avatarURLs_L180");
    // 不替换：这个属性内部装的是 URL model 对象，塞字符串会在头像渲染处崩。
    // 头像走 avatarLarger / avatarMedium / avatarThumb 三个字符串 getter。
    return %orig;
}

- (NSString *)profileCover {
    PSTRACE("profileCover_L186");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (NSString *)whiteProfileCover {
    PSTRACE("whiteProfileCover_L192");
    NSString *o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.coverURL.length) return gPersona.coverURL;
    return o;
}

- (long long)followerCount {
    PSTRACE("followerCount_L198");
    long long o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.followerCount > 0) return gPersona.followerCount;
    return o;
}

- (long long)followingCount {
    PSTRACE("followingCount_L204");
    long long o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.followingCount > 0) return gPersona.followingCount;
    return o;
}

- (long long)favoritedCount {
    PSTRACE("favoritedCount_L210");
    long long o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.likesCount > 0) return gPersona.likesCount;
    return o;
}

- (long long)friendsCount {
    PSTRACE("friendsCount_L216");
    long long o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (long long)friendCount {
    PSTRACE("friendCount_L222");
    long long o = %orig;
    if (PSShouldSpoofUser(self) && gPersona.friendsCount > 0) return gPersona.friendsCount;
    return o;
}

- (NSString *)followerCountStr {
    PSTRACE("followerCountStr_L228");
    NSString *o = %orig;
    if (!PSShouldSpoofUser(self) || gPersona.followerCount <= 0) return o;
    return PSFormatCount(gPersona.followerCount);
}

- (NSString *)totalFavoriteStr {
    PSTRACE("totalFavoriteStr_L234");
    NSString *o = %orig;
    if (!PSShouldSpoofUser(self) || gPersona.likesCount <= 0) return o;
    return PSFormatCount(gPersona.likesCount);
}

%end

#pragma mark - 目标采集（「最近浏览的主页」）

// AWEUserModel 实例 / 原始 JSON 字典 → 统一字典。
// 两条采集路径（网络响应、主页 VC）最后都走这里，应用侧只认一种形状。
static NSDictionary *PSUserDictFrom(id user) {
    if (!user) return nil;
    if ([user isKindOfClass:[NSDictionary class]]) return (NSDictionary *)user;

    NSMutableDictionary *d = [NSMutableDictionary dictionary];

    id uid = PSFirst(user, @[@"uid", @"userID", @"id_p"]);
    if (uid) d[@"uid"] = [uid description];
    id sec = PSFirst(user, @[@"secUid", @"sec_uid"]);
    if (sec) d[@"sec_uid"] = [sec description];

    id nick = PSFirst(user, @[@"nickname", @"nickName"]);
    if (nick) d[@"nickname"] = nick;
    id handle = PSFirst(user, @[@"uniqueID", @"unique_id", @"shortID"]);
    if (handle) d[@"unique_id"] = handle;
    id sig = PSFirst(user, @[@"signature"]);
    if (sig) d[@"signature"] = sig;

    // 头像：优先 URL 数组，其次单个字符串
    id avs = PSFirst(user, @[@"avatarURLs"]);
    if ([avs isKindOfClass:[NSArray class]] && [(NSArray *)avs count])
        d[@"avatar_larger"] = @{ @"url_list": avs };
    else {
        id av = PSFirst(user, @[@"avatarLarger", @"avatarMedium", @"avatarThumb"]);
        if ([av isKindOfClass:[NSString class]] && [(NSString *)av length]) {
            d[@"avatar"] = av;
            d[@"avatar_larger"] = @{ @"url_list": @[av] };
        }
    }

    id cover = PSFirst(user, @[@"profileCover", @"whiteProfileCover", @"cover"]);
    if ([cover isKindOfClass:[NSString class]] && [(NSString *)cover length])
        d[@"cover"] = @[cover];
    else if ([cover isKindOfClass:[NSArray class]])
        d[@"cover"] = cover;

    NSArray *countPairs = @[
        @[@"follower_count", @"followerCount"],
        @[@"following_count", @"followingCount"],
        @[@"total_favorited", @"favoritedCount"],
        @[@"friend_count", @"friendCount", @"friendsCount"],
    ];
    for (NSArray *pair in countPairs) {
        id v = PSFirst(user, [pair subarrayWithRange:NSMakeRange(1, pair.count - 1)]);
        if (v && v != [NSNull null]) d[pair[0]] = @([v longLongValue]);
    }
    return d;
}

static void PSStoreLastProfile(id user) {
    NSDictionary *d = PSUserDictFrom(user);
    if (![d isKindOfClass:[NSDictionary class]]) return;
    NSString *uid = PSTargetUidOf(d);
    if (!uid.length) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:d forKey:@"ps_last_profile_user"];
    [ud setObject:uid forKey:@"ps_last_profile_uid"];
    PSLog(@"last profile captured: uid=%@ nick=%@", uid, d[@"nickname"] ?: @"?");
}

NSString *PSLastProfileSummary(void) {
    NSDictionary *d = [[NSUserDefaults standardUserDefaults] objectForKey:@"ps_last_profile_user"];
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    NSString *uid = PSTargetUidOf(d);
    if (!uid.length) return nil;
    NSString *nick = [d[@"nickname"] description] ?: @"?";
    return [NSString stringWithFormat:@"%@ (%@)", nick, uid];
}

#pragma mark - 当前页面判定（不依赖任何 VC 类名）

// 这一版彻底放弃按类名认页面：
//   AWEUserDetailViewControllerV2 / AWEProfileTabContainerViewController 这两个 hook 在 1.0.7 上
//   既没抓到数据，又让「我的」页闪退。类名、继承关系都可能随版本变化，只有 UI 上的字最稳。
//   「我的」页头部按钮是「编辑资料」，别人主页是「关注」。用这个判，零假设。

static BOOL PSViewHasText(UIView *root, NSString *needle, NSInteger depth) {
    if (!root || !needle.length || depth > 8) return NO;
    if (root.subviews.count > 120) return NO;

    NSString *t = nil;
    if ([root isKindOfClass:[UILabel class]]) t = [(UILabel *)root text];
    else if ([root isKindOfClass:[UIButton class]]) t = [[(UIButton *)root titleLabel] text];
    if (t.length && [t containsString:needle]) return YES;

    for (UIView *sub in root.subviews) {
        if (PSViewHasText(sub, needle, depth + 1)) return YES;
    }
    return NO;
}

// 抖音主页头部容器里塞的是 AWEUserModel；uid 变了才重新判定，滚动时零开销。
static NSString *gPageUid;

static void PSUpdateHeaderPage(id user, UIView *header) {
    NSDictionary *d = PSUserDictFrom(user);
    NSString *uid = PSTargetUidOf(d);
    if (!uid.length) return;
    if (gPageUid && [gPageUid isEqualToString:uid]) return;   // 同一页，跳过

    gPageUid = [uid copy];
    BOOL mine = PSViewHasText(header, @"编辑资料", 0) || PSViewHasText(header, @"编辑主页", 0);
    gInMyProfile = mine;

    if (!mine) {
        gCurrentProfileUser = d;
        PSStoreLastProfile(d);
    }
    PSLog(@"page uid=%@ mine=%d nick=%@", uid, mine, d[@"nickname"] ?: @"?");
}


#pragma mark - HOOK: 更多菜单（把「伪装主页」塞进别人主页的分享面板）

// 三个挂点命中一个即可：ViewModel 构建、横排按钮 cell、竖排列表 cell。
// 都只做一次 dispatch_async 去贴按钮，本身不碰布局，不参与数据源。
%hook AWEProfileMoreMenuViewModel

- (void)setupViewModel {
    %orig;
    // 这个面板渲染的就是当前主页那个人，ViewModel 里一定握着他的 model。
    // 比任何 VC 类名都可靠：我们本来就在「他的」菜单里。
    id u = PSFirst(self, @[@"user", @"userModel", @"author", @"model"]);
    NSDictionary *d = PSUserDictFrom(u);
    NSString *uid = PSTargetUidOf(d);
    if (uid.length && !PSInMyProfile()) {
        gCurrentProfileUser = d;
        PSStoreLastProfile(d);
        PSLog(@"menu vm user uid=%@ nick=%@", uid, d[@"nickname"] ?: @"?");
    }
    PSHUDAttachSpoofButton();
}

- (void)setCardModels:(id)models {
    %orig;
    PSHUDAttachSpoofButton();
}

- (void)setBarSectionsModels:(id)models {
    %orig;
    PSHUDAttachSpoofButton();
}

%end

%hook AWEProfileMenuHorizontalContainerCell

- (void)setModels:(id)models {
    %orig;
    PSHUDAttachSpoofButton();
}

%end

%hook AWEProfileMenuVerticalContainerCell

- (void)setModels:(id)models {
    %orig;
    PSHUDAttachSpoofButton();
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
    if (!user) return;
    PSStoreLastProfile(user);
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
    // uid 没变就是同一个页面，PSUpdateHeaderPage 内部会直接返回
    id user = PSValue(self, @"user") ?: PSValue(self, @"userModel");
    UIView *hostView = PSValue(self, @"view");
    PSUpdateHeaderPage(user, hostView);

    if (!PSProfileActive()) return;
    if (PSShouldSpoofUser(user)) PSAttachProfileWatermark(hostView);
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

BOOL PSApplySpoofFromUser(id user) {
    NSDictionary *d = PSUserDictFrom(user);
    if (![d isKindOfClass:[NSDictionary class]]) return NO;

    PSPersona *p = [PSPersona new];
    p.uid       = PSTargetUidOf(d);
    p.secUid    = [PSFirst(d, @[@"sec_uid", @"secUid"]) description];
    p.nickname  = PSFirst(d, @[@"nickname", @"nickName"]);
    p.handle    = PSFirst(d, @[@"unique_id", @"shortId", @"uniqueId"]);
    p.signature = PSFirst(d, @[@"signature"]);

    id av = PSFirst(d, @[@"avatar_larger", @"avatar_medium", @"avatar_thumb", @"avatar"]);
    id avURLs = PSFirst(av, @[@"url_list", @"urlList"]);
    if ([avURLs isKindOfClass:[NSArray class]] && [(NSArray *)avURLs count])
        p.avatarURL = [(NSArray *)avURLs firstObject];
    else if ([av isKindOfClass:[NSString class]])
        p.avatarURL = av;

    id cover = PSFirst(d, @[@"cover_url", @"coverUrl", @"cover"]);
    if ([cover isKindOfClass:[NSArray class]] && [(NSArray *)cover count])
        p.coverURL = [(NSArray *)cover firstObject];
    else if ([cover isKindOfClass:[NSString class]])
        p.coverURL = cover;

    p.followerCount  = [PSFirst(d, @[@"follower_count", @"followerCount"]) longLongValue];
    p.followingCount = [PSFirst(d, @[@"following_count", @"followingCount"]) longLongValue];
    p.likesCount     = [PSFirst(d, @[@"total_favorited", @"favoriting_count"]) longLongValue];
    p.friendsCount   = [PSFirst(d, @[@"friend_count", @"friends_count", @"friendCount"]) longLongValue];

    if (!p.uid.length && !p.secUid.length) return NO;

    [PSPersona save:p];
    PSPrefSetBool(kPSProfileEnabled, YES);
    PSReloadPersona();

    [[NSNotificationCenter defaultCenter] postNotificationName:@"PSProfileChanged" object:nil];
    PSLog(@"profile spoof applied: uid=%@ nick=%@", p.uid, p.nickname);
    return YES;
}

id PSCurrentProfileUser(void) {
    return gCurrentProfileUser;
}

BOOL PSApplySpoofFromCurrentProfile(void) {
    NSDictionary *d = gCurrentProfileUser;
    if (!d) return NO;
    BOOL ok = PSApplySpoofFromUser(d);
    if (ok) PSLog(@"spoof applied from current profile");
    return ok;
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
