# SJJ Lite

从 `siwenjiajia.dylib`（抖音 41.4.2 插件，21.4 MB / arm64）里**只拆出两个功能**重写的精简版：

1. **主页伪装** —— 把自己主页的资料换成本机缓存的目标账号
2. **直播礼物伪装** —— 在直播间送出「只在本机发生」的礼物

原插件有 2516 处 hook / 664 个类，这里只保留 87 处，体积从 21 MB 降到 < 100 KB。

## 编译

本机没有 Mac，走 GitHub Actions：

```bash
git init
git add .
git commit -m "init"
git remote add origin git@github.com:<你>/sjj-lite.git
git push -u origin main
```

推上去后 Actions 自动跑，用 `ghcr.io/theos/theos` 镜像编译，产物在 Artifacts：

- `sjjlite-deb` —— `com.sjj.lite_1.0.0_iphoneos-arm64.deb`
- `sjjlite-dylib` —— 裸 dylib，可手动塞进 `/var/jb/Library/MobileSubstrate/DynamicLibraries/`

手动触发：仓库页面 → Actions → Build Tweak → Run workflow。

## 安装

```bash
# 越狱设备（无根）
dpkg -i com.sjj.lite_1.0.0_iphoneos-arm64.deb
killall -9 Aweme

# 设置入口
设置 → SJJ Lite
```

## 功能一：主页伪装

### 原理

抖音的 `AWEUserModel` 是主页所有资料字段的唯一来源。把它的 getter 拦住，
判断「当前这个 user 是不是伪装目标」，是就返回本地缓存值。

二进制里是 `0x7aa660`：

```objc
- (NSString *)nickname {
    NSString *orig = %orig;
    if (PSActive() && [self isSpoofTarget] && PSConnected() && PSNotFrozen())
        return [PSStore current].nickname;
    return orig;
}
```

### hook 清单（81 处）

| 类 | selector | 数量 |
|---|---|---|
| `AWEUserModel` | nickname / signature / shortID / uniqueID / uniqueIDForShow / avatarMedium / avatarThumb / avatarLarger / avatar300 / avatar168 / avatarURLs / profileCover / whiteProfileCover / followerCount / followingCount / favoritedCount / friendsCount / friendCount / followerCountStr / totalFavoriteStr | 21 |
| `AWENetworkService` | `getWithURLString:params:*` / `postWithURLString:params:*` | 15 |
| `AWEPostWorkDataCenter` | fetchData / refreshData / loadMoreData / executeDataFlow | 4 |
| `AWEUserPostsDataManager` | initFetch / refresh / weakRefresh / p_cache* / handleRefreshResponse | 18 |
| `AWEProfilePreloadPost` | preloaderWithUserID:… | 3 |
| `AWEProfileHeaderIdContentComponent_NEWAPI` / `Context` / `Configuration` | idStr | 3 |
| `AWEUserWorkCellContext` | blCountLableText / bCountLableText | 2 |
| `AWEProfileSocialStatistic{Fans,Praise,Follow,Friend,Mutual}Component` | configCell:index:model: | 5 |
| `AWEProfileAvatarSectionControllerV2` | configCell:index:model: | 1 |
| `AWEProfileHeaderContainerView` / `ContainerViewController` | configWithContext: / configWithUser:* | 6 |

### 用法

1. 去翻一下目标账号的主页（触发一次网络请求，插件会旁路缓存）
2. 回到自己主页，右上角出现 🎭 按钮
3. 点一下 → 资料即时替换

或者 设置 → SJJ Lite → 从最近浏览的主页伪装。

### 水印

默认在主页顶部显示「本机模拟资料 · 非真实账号」。
可在设置里关掉（`sjj_spoof_account_home_watermark_enabled_v1`）。

## 功能二：直播礼物伪装

### 原理

这个功能比名字听起来简单：**它完全不碰服务端，也没有任何加密。**

抖音客户端内部本来就有一套「假礼物预览」接口 ——
`IESLiveCreateFakeGiftViewMethodImpl` / `IESLiveCreateFakeGiftViewParamModel`，
原本是给官方活动演示和审核预览用的。插件做的事，是把你的送礼动作**重定向**到这套接口上：

```
用户点送礼
  → IESLiveSendGiftAPIImpl sendGiftWithGiftId:...    ← 唯一真实出口，被拦
  → IESLiveGiveGiftStore sendWithConfig:...          ← 组合礼物路径，被拦
  → 构造 IESLiveCreateFakeGiftViewParamModel（10 个 setter）
  → IESLiveCreateFakeGiftViewMethodImpl callWithParamModel:completion:
      （impl 为空时回落 dispatchFakeGiftViewWithModel:）
  → 礼物动画：客户端渲染，真的
  → 公屏消息：本地塞 HTSLiveGiftMessage，也是真的
  → 网络请求：从未发出
  → 主播收不到，服务端无感知，账户不扣钻石
```

`isFakedBigGift` / `isFakedNormalGift` / `isFakedInteractiveGift` 这三个字段是
**抖音自己定义的**，不是插件造的 —— 官方客户端本就留了假礼物通道，只是没开放给用户。

### hook 清单（10 个方法 / 6 个类）

| 类 | selector | 还原行为 |
|---|---|---|
| `IESLiveGiftPanelViewModelSendGiftHelper` | `hasPlentyDiamand:` | 恒 YES |
| 同上 | `p_shouldSkipDiamondCheck` | 恒 YES |
| 同上 | `showLackOfBanlance:` | 空实现，吞掉余额不足弹窗 |
| 同上 | `realToConsumeDiamond` | 恒 0，不扣钻石 |
| `IESLiveSendGiftAPIImpl` | `sendGiftWithGiftId:config:count:sendType:sendScene:extra:callback:` | **唯一真实出口**，改本地派发 + 伪造成功回调 |
| `IESLiveGiveGiftStore` | `sendWithConfig:params:isFirstCombo:callback:` | 同上；`isFirstCombo=YES` 开一轮新连击，并写 combo 上下文 |
| `IESLiveFantasticGiftGroupSelectionListItem` | `sendGiftWithGroupCount:interceptTracker:` | **群连击独立通道**，一次送出 N 个累加成 xN |
| 同上 | `pr_showCardGroupConsumeAlertWithName:groupCount:actionBlock:cancelBlock:` | 跳过卡组二次确认，直接执行 actionBlock(YES) |
| 同上 | `hasPlentyDiamand:` / `showLackOfBanlance:` / `realToConsumeDiamond` | 卡组礼物也跳过钻石校验 |
| `IESLivePublicScreenDataFlowManager` | `jointAttributedString:withMessage:` | 公屏尾部「·本机模拟 xN」，连击数合并显示 |
| `IESLiveRebornGiftAnimationStore` | `fakeNodeWithParamModel:` | 动画节点 + 叠水印 + 同步 comboCount |
| `IESLiveRebornGiftAnimationNodeFactory` | `fakeNodeWithParamModel:` / `nodeWithMessage:` | 连击动画节点同步 comboCount |
| `UIViewController` | `viewDidAppear:` | 直播间内注入 🎁 浮标 |

### 派发顺序（对应二进制 0x4aa330 ~ 0x4aa608）

ParamModel 的 setter 顺序是逐个从 CFString 对应出来的，不能乱：

```
giftID → comboCount → title → describe → giftPrice → type → userID → secUserID
```

`type`：`1` = 普通礼物，`2` = 大礼物 / 特效礼物（由 `isBigGift` / `hasEffects` / `isLynxGift` / `isInteractiveGift` 任一为真决定）。

### 连击机制（对应二进制 0x4a8cb4 / 0x4a8db8 / 0x4a7f4c）

原插件用 `objc_setAssociatedObject(config, 0x14017ca, comboContext)` 在
`isFirstCombo` 阶段写入连击上下文，送礼出口再取出。这里用等价的进程级状态机：

```
连续点同一礼物 → isFirstCombo=YES 开新一轮 / NO 累加
  窗口内(默认3s)点击 → combo += step（默认+1），上限 99
  群连击 sendGiftWithGroupCount:N → combo += N，跳过卡组确认弹窗
  动画节点 / 公屏消息同步 comboCount → 显示 xN
  派发失败 → 状态归零并回退真实实现，不留脏计数
```

设置面板「礼物细节 → 连击」里可调开关、上限、窗口、步长，并手动归零。

### 失败回退

`IESLiveCreateFakeGiftViewMethodImpl` 在某个版本里改名或改签名时，
`PSGiftDispatchFake` 会返回 NO，此时**回退到原实现**走真实送礼 ——
不会静默失效，也不会卡住 UI。日志里会留一行 `fake gift unavailable, falling back to orig`。

### 用法

1. 进直播间，左侧出现 🎁 浮标（可在设置关掉）
2. 正常打开礼物面板选礼物、点发送
3. 动画和公屏消息照常出现，钻石不扣，主播端无感知

### 配置键

键名与原插件**逐字节一致**，已有配置可直接沿用：

| 项 | 键 | 默认 |
|---|---|---|
| 总开关 | `sjj_live_gift_toggle` | 关 |
| 浮标按钮 | `sjj_live_gift_entry_enabled` | 开 |
| 模拟水印 | `sjj_live_gift_watermark` | 开 |
| 允许隐藏水印 | `sjj_native_live_gift_hide_watermark` | 关 |
| 隐藏额度 | `com.sjj.live-gift-watermark.usage` | 0 |
| 显示钻石数 | `sjj_live_gift_diamonds` | 8888888 |
| 浮标展开位 | `sjj_native_live_gift_local_config` | 关 |

## 目录

```
sjj-lite/
├── Makefile              # Theos 编译配置
├── control               # deb 元信息
├── sjjlite.plist         # Filter（注入 Aweme + 设置 App）
├── Tweak.xm              # 入口 + 伪装按钮注入
├── ProfileSpoof.xm       # 主页伪装（81 处 hook）
├── GiftSpoof.xm          # 直播礼物伪装（10 个方法 / 6 个类）
├── PSConfig.h/.m         # 配置、模型、工具
├── PSSettings.m          # 设置面板
├── Layout/Library/PreferenceLoader/Preferences/
│   ├── sjj-lite.plist    # 设置入口
│   ├── sjj-lite.png      # 入口图标
│   ├── PSSettings.plist  # 主面板
│   └── PSGift.plist      # 礼物细节
└── .github/workflows/build.yml
```

### 设置为什么能生效

设置面板由 Settings.app 加载，dylib 因此注入了两个进程（`com.ss.iphone.ugc.Aweme` 与
`com.apple.Preferences`）。为了让「改完立刻生效」成立，做了两件事：

1. 面板的 `defaults` 指向 `com.ss.iphone.ugc.Aweme`，与 tweak 读的
   `standardUserDefaults` 是同一个 plist，不存在第二份配置
2. 抖音回到前台时 `synchronize` 一次，跨进程改动立刻被读到，不需要重启 App

UI 注入一律先过 `PSInHostApp()`，所以在设置 App 里不会有浮标或伪装按钮跑出来。

## 限制

- **两个功能都不上传任何数据**。主页伪装别人看你还是真实资料；礼物伪装主播收不到。
- **作品列表不伪造**。原插件 hook 了 `AWEUserPostsDataManager` 18 处来替换作品流，本版没做 —— 那需要构造完整的 aweme 模型，工作量远大于资料字段。
- **礼物伪装依赖抖音自带的假礼物接口**。如果某个版本的 `IESLiveCreateFakeGiftViewMethodImpl` 被移除，这个功能会退化成真实送礼（有日志提示）。
- **类名是抖音 41.4.2 的**。跨版本升级时 `IESLiveSendGiftAPIImpl` 一类可能改名，需要重新跑 `hooks_all.json` 的提取。

## 日志

```bash
tail -f /var/mobile/Library/Preferences/sjj-lite.log
```

## 溯源

全部 hook 点从 `hooks_all.json`（2516 条记录，含 class / selector / IMP 地址）筛选而来，
该文件由 `hookscan3.py` 对原始 dylib 的 `bl 0x528a18`（插件自有 hook 函数）调用点回溯生成。
礼物模块的完整地址 → 语义对照表见 `GiftSpoof.xm` 顶部注释块。
