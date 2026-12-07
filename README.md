# KWReply — 微信关键词自动回复（独立实现）

从 `PKC_无根_0.9-8.deb` 逆向出接口后重写的一套独立插件。不依赖原 deb，不共用它的类、配置域或二进制。

## 编译

需要 Theos（Linux / macOS / WSL 均可，Windows 本机用 GitHub Actions 也行）。

```bash
cd KWReply
make package
```

产物：`packages/com.yg.kwreply_1.5.0_iphoneos-arm64.deb`

rootless 越狱（Dopamine / palera1n）直接用。想回到有根环境，把 `Makefile` 里的
`THEOS_PACKAGE_SCHEME = rootless` 删掉。

## 安装

```bash
make install          # 需要 ssh 到设备
# 或
dpkg -i com.yg.kwreply_1.5.0_iphoneos-arm64.deb
killall -9 WeChat
```

## 入口

微信 → 我 → 设置 → 插件 → 关键词回复。

入口靠 `WCPluginsMgr -registerControllerWithTitle:version:controller:` 注册，微信带插件管理的版本都有这个入口。如果某个版本没出现，配置仍然生效，可以直接改 plist：

```
/var/mobile/Library/Preferences/com.yg.kwreply.plist
```

## 配置结构

```plist
{
  global = {
    enable        = 1;      // 总开关
    timeoutEnable = 0;      // 1 = 不限时间（默认只回 5 分钟内的）
    hitAll        = 0;      // 1 = 命中全部规则都回，0 = 只回第一条
  };
  rules = (
    {
      ruleId        = "...";
      name          = "群欢迎";
      enabled       = 1;
      keywords      = "你好|在吗|halo";   // | 分隔
      searchMode    = 1;                  // 0 精确 / 1 模糊 / 2 开头 / 3 结尾 / 4 任意
      caseSensitive = 0;
      replyText     = "[网名] 你好，现在是 [时间]，你说了 [原文]";
      scope         = 0;                  // 0 全局 / 1 指定 / 2 仅私聊 / 3 仅群聊
      includeUsers  = ();                 // wxid 或群 id
      excludeUsers  = ();
      adminMode       = 0;                // 0 不限 / 1 仅群主 / 2 群主 + 管理员
      adminReplyText  = "";               // 管理员命中时的专属话术，空则用 replyText
      allowSelf     = 1;                  // 允许自己发的消息触发（1.4.0 起默认 1）
      timeMode      = 0;                  // 1 = 限时段
      hour1 = 8; min1 = 0; hour2 = 23; min2 = 59;
      delaySeconds  = 0;                  // 延时回复
      cooldown      = 0;                  // 同一人两次触发最小间隔
      atSender      = 0;                  // 群里回复时 @ 对方
      lineMode      = 0;                  // 逐行回复：每次发下一行
      lineCursor    = 0;
      oncePerUser   = 0;                  // 每个用户只回一次
    }
  );
  runtime = {
    lastHit = { "wxid_xxx_你好_1" = 1796000000; };
    once    = { "ruleId_wxid_你好" = 1; };
  };
}
```

### 回复内容支持变量

| 变量 | 含义 |
|---|---|
| `[时间]` | `2026-12-07 15:02:22` |
| `[年]` `[月]` `[日]` `[时]` `[分]` `[秒]` `[星期]` | 分项 |
| `[网名]` | 发言人昵称（有备注取备注） |
| `[备注]` | 同上 |
| `[关键词]` | 命中的那个词 |
| `[原文]` | 收到的消息全文 |

变量替换是先长后短：`[时间]` 先替换，不会被 `[时]` 吃掉。

## 群管理员过滤

指定群聊之后，再限定"只有群主/管理员说话才回"，规则里两个字段：

| 字段 | 取值 | 说明 |
|---|---|---|
| `adminMode` | 0 / 1 / 2 | 0 不限（任何人）；1 仅群主；2 群主 + 管理员 |
| `adminReplyText` | 文本 | 管理员命中时用这段替代 `replyText`，留空则沿用 `replyText` |
| `adminUsers` | wxid 数组 | 手动补充名单，选填。里面的人一律按管理员对待 |

身份来源：`CContact` 的 `m_nsOwner`（群主）和 `admins`（管理员列表）——原包的 `isAdmin:by:` 用的也是这两个，
不是自己维护的名单。判定结果按 `群id|wxid` 缓存 60 秒，管理员变动一分钟内自动跟上。

典型配置：两个群、只回管理员、管理员看到另一段话。

```plist
{
  keywords       = "报名|签到";
  scope          = 1;
  includeUsers   = ("12345678@chatroom", "87654321@chatroom");  // 只放群 id
  adminMode      = 2;
  replyText      = "收到，我统计一下";
  adminReplyText = "已记录，稍后同步到群公告";
}
```

两个注意点：

- `scope=1` 时 `includeUsers` 里只放群 id。把成员 wxid 也放进去的话，那个人在任何群都会触发规则。
- `adminMode` 非 0 的规则遇到私聊消息直接跳过，避免"仅群主"这种条件在私聊里被误判为通过。

界面上对应"群管理员"这一节：`群内身份` + `补充管理员` + `管理员专属回复`。

### 1.5.0 修「指定群 + 只回群主管理员」不生效

1.4.0 在群资料读不到时选择"放行"，于是"只回管理员"退化成"群里所有人都回"。
这一版把判定改成一次就把话说死：

| 情况 | 1.4.0 | 1.5.0 |
|---|---|---|
| 群资料读得到 | 按群主/管理员名单判定 | 同左，另把「群主 / 管理员 3 人 / 普通成员」写进日志 |
| 群资料读不到 | 当成群主放行 → 全员都回 | **跳过**，日志给出补救办法；规则里手动指定名单即可恢复 |
| 群标记取错 | `isGroup=NO` → 身份过滤误判成私聊跳过 | 会话 id 以 `@chatroom` 结尾就补判成群 |
| 管理员名单形态 | 只认 NSArray | 字符串 / NSSet / CContact 数组统一归一成 wxid |

`adminUsers` 是这一版加的兜底：某个版本取不到 `admins` 时，在规则里手动勾选群主和管理员，
他们照样按管理员走，不用等微信版本适配。


### 1.4.0 修「规则建好了但不回」

1.3.0 装完如果没手动打开顶部的「启用关键词回复」，引擎第一行就 return 了 —— 而那个开关默认是关的。
这一版把默认值翻了过来（没设置过 = 开），另外顺手修了几个同样会导致彻底静默的点：

| 问题 | 1.3.0 | 1.4.0 |
|---|---|---|
| 全局开关 | 默认关，规则再多也不回 | 默认开 |
| 自己发的消息 | `allowSelf` 默认 0，自己测永远不回 | 默认 1，旧规则自动迁移 |
| 会话 id | 按收发方向猜 `toUsr`/`fromUsr` | 优先 `GetChatName`，并把 4 个候选字段都拿去比对 |
| 消息时间 | 超过 60 秒直接丢，无提示 | 放宽到 300 秒，丢的时候写日志 |
| hook | 只挂 `AsyncOnPreAddMsg`，找不到就退到 `AddMsg` | 两个都挂 + 去重 |
| 取字段 | `@try` 失败就静默 return | 统一 `respondsToSelector`，失败写日志 |
| 群资料读不到 | 身份过滤直接判成「不是管理员」，永远不回 | 放行 + 日志提示 |

同时加了 **诊断与自检**（设置页第一屏最后一行）：上半部分列环境（钩子是否装上、本机 wxid、
全局开关、每条规则的会话 id 能不能在联系人里查到、群主是谁、管理员几人），
下半部分是实时事件流 —— 每条消息被哪条规则、因为什么原因跳过，一行一条。出问题先看这里。

### 1.3.0 修复规则保存不住

1.2.0 及以前把配置直接 `writeToFile:` 到 `/var/mobile/Library/Preferences/com.yg.kwreply.plist`。
微信进程带着 app 沙盒，这个目录写不进去（EPERM），而返回值被忽略了 ——
结果是规则只活在内存里：加完当场能看到，退出设置页再进（`viewDidLoad` 里会 `reload`）就全空。

现在改成：

- 主存储走 **CFPreferences（域 `com.yg.kwreply`）**，由 cfprefsd 代写，不受 app 沙盒限制；
- 每次改规则同时写一份 **app 沙盒内副本**（`NSHomeDirectory()/Library/Preferences/`）兜底；
- 写盘后读回 `__ts` 校验，确认真的进了 cfprefsd；
- 序列化前做 `CFPropertyListCreateDeepCopy`，规则里混进非 plist 对象会在写盘前被拦下并打日志；
- 写盘失败会弹窗告知（规则只在本次运行内有效），不会静默丢；
- 旧版遗留文件在启动时读一次并迁移到新域；
- 磁盘读不到但内存里还有本轮新增的规则时，`reload` 不清空。

### 1.2.0 指定对象改用原生选择器

以前「指定对象 / 排除对象」是个文本框，要手打 wxid。现在点进去直接弹出微信自己的会话多选面板（和转发时选聊天是同一个 `SessionSelectController`），带搜索、带头像、显示群人数，勾完点「下一步」回填。

- 选中项以 `includeUsers` + `includeNames` 双数组保存，前者是 wxid/群 id 参与匹配，后者只用于界面显示；
- 再点一次该行，可选「重新选择 / 清空」；
- 老版本微信取不到 `SessionSelectController` 时自动退回原来的文本框，不会崩。

## 实现要点

**hook 点**：`CMessageMgr -AsyncOnPreAddMsg:MsgWrap:` 与 `-AddMsg:MsgWrap:` 同时挂，
哪个先到就在哪个里处理，引擎按「会话 + 发送人 + 内容」4 秒去重，不会一条消息回两次。

**发送**：构造 `CMessageWrap`，type=1、status=4、`m_uiCreateTime` 填当前时间，然后 `[CMessageMgr AddMsg:toUser MsgWrap:wrap]`。这是与原包一致的路径，微信自己负责入库和投递。

**防自触发**：刚发出去的文本记 5 秒，这期间同一文本不再参与匹配。`allowSelf=1` 也不会打转。

**时间窗**：默认只回 5 分钟内收到的消息（1.4.0 从 60 秒放宽到 300 秒，减少推送延迟导致的漏回），
可以在全局设置里关掉。被这条挡掉时诊断日志里会写明「消息已过 N 秒」。

## 与原包（PKC 0.9-8）的差别

| | PKC | KWReply |
|---|---|---|
| 依赖 | 自己的 75 个类、混淆名、加密配置 | 无，全部重写 |
| 时间窗 | 60 秒（文案写 5 分钟） | 300 秒，可关 |
| 规则存储 | `pkcConfig[@"PKCAutoTextData"]` | 独立 plist |
| 敏感词拦截 | 内置身份证/手机号/轰炸黑名单 | 无（那是作者自己的限制） |
| 配置导出 | 有 | 无 |
| 图片/视频/邀群回复 | 有 | 无（只做文本） |
| 引用回复 | 有 | 无（`atSender` 用 `@昵称\u2005` 前缀代替） |
| 群管理员过滤 | 有（含自己维护的"子管理员"名单） | 有（只认微信原生群主 + 管理员） |

## 已知限制

- 只处理文本消息。图片/视频/红包/拍一拍对应的规则字段留着但引擎不判断。
- `[备注]` 与 `[网名]` 都走全局联系人备注，不区分群内昵称。
- 群聊 @ 用的是文本前缀，不写 `m_uiAtFlag`，红点提示可能不出现，但对方能收到。
- 逐行回复的游标在每次命中时落盘一次，高频场景会有 IO，需要的话改成内存缓存批量刷。
- 管理员判定读的是微信本地群资料。如果某个群从没在设备上打开过资料页，`admins` 可能为空，
  表现为"管理员说话也不回"。进群一次再试即可；Console 里会打 `[KWReply] 未识别为群主/管理员`。

## 文件

```
KWRule.h/m        规则模型 + 序列化
KWStore.h/m       plist 读写、冷却与一次性状态
KWEngine.h/m      匹配、变量替换、发送
KWSettingVC.h/m   列表 + 编辑界面 + 诊断页
KWDiag.h/m        进程内诊断日志（环形缓冲）
Tweak.xm          hook 与入口注册
Makefile / control / KWReply.plist
```
