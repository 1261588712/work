//
//  KWSettingVC.m
//

#import "KWSettingVC.h"
#import "KWStore.h"
#import "KWRule.h"
#import "KWSelect.h"
#import "KWEngine.h"
#import "KWDiag.h"

#pragma mark - 诊断页

@interface KWLogVC : UIViewController
@property (nonatomic, strong) UITextView *tv;
@end

@implementation KWLogVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"诊断与自检";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.alwaysBounceVertical = YES;
    tv.textContainerInset = UIEdgeInsetsMake(12, 12, 40, 12);
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    [self.view addSubview:tv];
    self.tv = tv;

    UIBarButtonItem *refresh = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self action:@selector(refresh)];
    UIBarButtonItem *copy = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                             target:self action:@selector(share)];
    self.navigationItem.rightBarButtonItems = @[refresh, copy];

    if (!self.navigationController || self.navigationController.viewControllers.count <= 1) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                             style:UIBarButtonItemStylePlain
                                            target:self action:@selector(closeSelf)];
    }

    [self refresh];
}

- (NSString *)compose {
    return [NSString stringWithFormat:@"%@\n\n—— 事件（最近 400 条，发消息后回来点右上角刷新）——\n%@",
            [KWEngine selfCheck], KWDiagText()];
}

- (void)refresh {
    self.tv.text = [self compose];
}

- (void)share {
    UIActivityViewController *ac =
        [[UIActivityViewController alloc] initWithActivityItems:@[[self compose]] applicationActivities:nil];
    ac.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)closeSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - 编辑页

typedef NS_ENUM(NSInteger, KWFieldKind) {
    KWFieldText = 0,
    KWFieldLongText,
    KWFieldSwitch,
    KWFieldChoice,
    KWFieldNumber,
    KWFieldUser,        // 会话/联系人选择器
};

@interface KWField : NSObject
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *key;
@property (nonatomic, assign) KWFieldKind kind;
@property (nonatomic, strong) NSArray  *choices;
@property (nonatomic, copy)   NSString *hint;
@end

@implementation KWField
@end

@interface KWEditVC : UITableViewController
@property (nonatomic, strong) KWRule *rule;
@property (nonatomic, assign) BOOL isNew;
@property (nonatomic, copy) void (^onSave)(KWRule *rule);
@end

@implementation KWEditVC {
    NSArray<NSArray<KWField *> *> *_sections;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.isNew ? @"新建规则" : @"编辑规则";
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave
                                                      target:self
                                                      action:@selector(save)];

    KWField *f0 = [self f:@"规则名称" key:@"name" kind:KWFieldText hint:@"方便你自己记住"];
    KWField *f1 = [self f:@"关键词" key:@"keywords" kind:KWFieldLongText hint:@"多个用 | 分隔，如 你好|在吗"];
    KWField *f2 = [self f:@"匹配模式" key:@"searchMode" kind:KWFieldChoice
                  choices:@[@"精确", @"模糊", @"开头", @"结尾", @"任意关键词"]];
    KWField *f3 = [self f:@"区分大小写" key:@"caseSensitive" kind:KWFieldSwitch hint:nil];

    KWField *f4 = [self f:@"回复内容" key:@"replyText" kind:KWFieldLongText
                    hint:@"变量：[时间][年][月][日][时][分][秒][星期][网名][备注][关键词][原文]"];
    KWField *f5 = [self f:@"逐行回复" key:@"lineMode" kind:KWFieldSwitch hint:@"每触发一次发下一行，循环"];
    KWField *f6 = [self f:@"每个用户只回一次" key:@"oncePerUser" kind:KWFieldSwitch hint:nil];
    KWField *f7 = [self f:@"延时回复(秒)" key:@"delaySeconds" kind:KWFieldNumber hint:@"支持小数"];
    KWField *f8 = [self f:@"触发间隔(秒)" key:@"cooldown" kind:KWFieldNumber hint:@"同一人两次触发的冷却"];
    KWField *f9 = [self f:@"回复时@对方" key:@"atSender" kind:KWFieldSwitch hint:@"仅群聊生效"];

    KWField *f10 = [self f:@"作用范围" key:@"scope" kind:KWFieldChoice
                   choices:@[@"全局", @"指定的人/群", @"仅私聊", @"仅群聊"]];
    KWField *f11 = [self f:@"指定对象" key:@"includeUsers" kind:KWFieldUser
                     hint:@"点此从会话列表勾选"];
    KWField *f12 = [self f:@"排除对象" key:@"excludeUsers" kind:KWFieldUser
                     hint:@"点此从会话列表勾选"];
    KWField *f13 = [self f:@"允许自己触发" key:@"allowSelf" kind:KWFieldSwitch
                    hint:@"开着时，你自己在会话里发的关键词也会回"];

    KWField *f14 = [self f:@"限时段" key:@"timeMode" kind:KWFieldSwitch hint:@"关闭=全天"];
    KWField *f15 = [self f:@"时段" key:@"timeRange" kind:KWFieldText hint:@"格式 08:00-23:59"];

    KWField *f16 = [self f:@"群内身份" key:@"adminMode" kind:KWFieldChoice
                  choices:@[@"不限（任何人）", @"仅群主", @"群主 + 管理员"]];
    KWField *f18 = [self f:@"补充管理员" key:@"adminUsers" kind:KWFieldUser
                    hint:@"选填。勾选后这些人一律按管理员对待，群资料读不到时靠它兜底"];
    KWField *f17 = [self f:@"管理员专属回复" key:@"adminReplyText" kind:KWFieldLongText
                    hint:@"留空则用上面的回复内容；仅群聊生效"];

    _sections = @[@[f0, f1, f2, f3],
                  @[f4, f5, f6, f7, f8, f9],
                  @[f10, f11, f12, f13],
                  @[f16, f18, f17],
                  @[f14, f15]];
}

- (KWField *)f:(NSString *)t key:(NSString *)k kind:(KWFieldKind)kind hint:(NSString *)hint {
    KWField *x = [[KWField alloc] init];
    x.title = t; x.key = k; x.kind = kind; x.hint = hint;
    return x;
}

- (KWField *)f:(NSString *)t key:(NSString *)k kind:(KWFieldKind)kind choices:(NSArray *)c {
    KWField *x = [self f:t key:k kind:kind hint:nil];
    x.choices = c;
    return x;
}

#pragma mark 取值 / 赋值

- (NSString *)valueStringFor:(KWField *)f {
    if ([f.key isEqualToString:@"keywords"])     return self.rule.keywords ?: @"";
    if ([f.key isEqualToString:@"name"])         return self.rule.name ?: @"";
    if ([f.key isEqualToString:@"replyText"])    return self.rule.replyText ?: @"";
    if ([f.key isEqualToString:@"adminReplyText"]) return self.rule.adminReplyText ?: @"";
    if ([f.key isEqualToString:@"includeUsers"]) return [self.rule.includeUsers componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"excludeUsers"]) return [self.rule.excludeUsers componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"adminUsers"])   return [self.rule.adminUsers componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"delaySeconds"]) return [NSString stringWithFormat:@"%.2f", self.rule.delaySeconds];
    if ([f.key isEqualToString:@"cooldown"])     return [NSString stringWithFormat:@"%ld", (long)self.rule.cooldown];
    if ([f.key isEqualToString:@"timeRange"]) {
        return [NSString stringWithFormat:@"%02ld:%02ld-%02ld:%02ld",
                (long)self.rule.hour1, (long)self.rule.min1,
                (long)self.rule.hour2, (long)self.rule.min2];
    }
    return @"";
}

- (BOOL)switchValueFor:(KWField *)f {
    if ([f.key isEqualToString:@"caseSensitive"]) return self.rule.caseSensitive;
    if ([f.key isEqualToString:@"lineMode"])      return self.rule.lineMode;
    if ([f.key isEqualToString:@"oncePerUser"])   return self.rule.oncePerUser;
    if ([f.key isEqualToString:@"atSender"])      return self.rule.atSender;
    if ([f.key isEqualToString:@"allowSelf"])     return self.rule.allowSelf;
    if ([f.key isEqualToString:@"timeMode"])      return self.rule.timeMode == 1;
    return NO;
}

- (NSArray *)idsFor:(KWField *)f {
    if ([f.key isEqualToString:@"includeUsers"]) return self.rule.includeUsers;
    if ([f.key isEqualToString:@"excludeUsers"]) return self.rule.excludeUsers;
    return self.rule.adminUsers;
}

- (NSArray *)namesFor:(KWField *)f {
    if ([f.key isEqualToString:@"includeUsers"]) return self.rule.includeNames;
    if ([f.key isEqualToString:@"excludeUsers"]) return self.rule.excludeNames;
    return self.rule.adminNames;
}

- (void)setIds:(NSArray *)ids names:(NSArray *)names for:(KWField *)f {
    if ([f.key isEqualToString:@"includeUsers"]) {
        self.rule.includeUsers = ids; self.rule.includeNames = names;
    } else if ([f.key isEqualToString:@"excludeUsers"]) {
        self.rule.excludeUsers = ids; self.rule.excludeNames = names;
    } else {
        self.rule.adminUsers = ids; self.rule.adminNames = names;
    }
}

- (NSString *)detailFor:(KWField *)f {
    if (f.kind == KWFieldUser) {
        NSArray *ids   = [self idsFor:f];
        NSArray *names = [self namesFor:f];
        if (!ids.count) return @"未选择";
        NSString *joined = (names.count == ids.count)
                         ? [names componentsJoinedByString:@"、"]
                         : [ids componentsJoinedByString:@","];
        if (joined.length > 26) joined = [[joined substringToIndex:26] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"%lu 个 · %@", (unsigned long)ids.count, joined];
    }
    if (f.kind == KWFieldChoice) {
        NSInteger idx = 0;
        if ([f.key isEqualToString:@"searchMode"]) idx = self.rule.searchMode;
        if ([f.key isEqualToString:@"scope"])      idx = self.rule.scope;
        if ([f.key isEqualToString:@"adminMode"])  idx = self.rule.adminMode;
        if (idx >= 0 && idx < (NSInteger)f.choices.count) return f.choices[idx];
        return @"";
    }
    return [self valueStringFor:f];
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _sections.count; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return _sections[s].count;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    NSArray *t = @[@"基本信息", @"回复行为", @"生效范围", @"群管理员", @"时间"];
    return (s < (NSInteger)t.count) ? t[s] : nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) {
        return @"回复内容支持变量：[时间][年][月][日][时][分][秒][星期][网名][备注][关键词][原文]";
    }
    if (s == 2) {
        return @"指定/排除对象点进去即可从微信会话列表勾选，支持群聊与私聊；再点一次可重选或清空。";
    }
    if (s == 3) {
        return @"用途：作用范围选“指定的人/群”、指定对象勾选某个群，身份选“群主 + 管理员”，"
               @"这个群就只回群主和管理员，其他人发什么都不回。\n"
               @"身份取自群资料的群主与管理员列表；读不到群资料时会跳过该群，"
               @"这时在“补充管理员”里手动勾选谁能触发即可。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    KWField *f = _sections[ip.section][ip.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                                   reuseIdentifier:nil];
    cell.textLabel.text = f.title;

    if (f.kind == KWFieldSwitch) {
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [self switchValueFor:f];
        sw.tag = ip.section * 1000 + ip.row;
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        NSString *d = [self detailFor:f];
        cell.detailTextLabel.text = d.length > 30 ? [[d substringToIndex:30] stringByAppendingString:@"…"] : d;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    NSInteger s = sw.tag / 1000, r = sw.tag % 1000;
    KWField *f = _sections[s][r];
    if ([f.key isEqualToString:@"caseSensitive"]) self.rule.caseSensitive = sw.on;
    if ([f.key isEqualToString:@"lineMode"])      self.rule.lineMode = sw.on;
    if ([f.key isEqualToString:@"oncePerUser"])   self.rule.oncePerUser = sw.on;
    if ([f.key isEqualToString:@"atSender"])      self.rule.atSender = sw.on;
    if ([f.key isEqualToString:@"allowSelf"])     self.rule.allowSelf = sw.on;
    if ([f.key isEqualToString:@"timeMode"])      self.rule.timeMode = sw.on ? 1 : 0;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    KWField *f = _sections[ip.section][ip.row];
    if (f.kind == KWFieldSwitch) return;

    // 指定/排除对象：直接调微信原生的会话多选面板
    if (f.kind == KWFieldUser && [KWSelect available]) {
        [self pickUsersFor:f];
        return;
    }

    if (f.kind == KWFieldChoice) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:f.title
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = 0; i < (NSInteger)f.choices.count; i++) {
            NSString *name = f.choices[i];
            [ac addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
                if ([f.key isEqualToString:@"searchMode"]) self.rule.searchMode = i;
                if ([f.key isEqualToString:@"scope"])      self.rule.scope = i;
                if ([f.key isEqualToString:@"adminMode"])  self.rule.adminMode = i;
                [self.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    UIAlertController *ac =
        [UIAlertController alertControllerWithTitle:f.title
                                            message:f.hint
                                     preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [self valueStringFor:f];
        tf.placeholder = f.hint;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) {
        NSString *v = ac.textFields.firstObject.text ?: @"";
        [self applyValue:v forField:f];
        [self.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)applyValue:(NSString *)v forField:(KWField *)f {
    if ([f.key isEqualToString:@"name"])         self.rule.name = v;
    if ([f.key isEqualToString:@"keywords"])     self.rule.keywords = v;
    if ([f.key isEqualToString:@"replyText"])    self.rule.replyText = v;
    if ([f.key isEqualToString:@"adminReplyText"]) self.rule.adminReplyText = v;
    if ([f.key isEqualToString:@"delaySeconds"]) self.rule.delaySeconds = [v doubleValue];
    if ([f.key isEqualToString:@"cooldown"])     self.rule.cooldown = [v integerValue];

    if ([f.key isEqualToString:@"includeUsers"] ||
        [f.key isEqualToString:@"excludeUsers"] ||
        [f.key isEqualToString:@"adminUsers"]) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSString *s in [v componentsSeparatedByString:@","]) {
            NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (t.length) [arr addObject:t];
        }
        [self setIds:arr names:arr for:f];
    }

    if ([f.key isEqualToString:@"timeRange"]) {
        NSArray *parts = [v componentsSeparatedByString:@"-"];
        if (parts.count == 2) {
            NSArray *a = [parts[0] componentsSeparatedByString:@":"];
            NSArray *b = [parts[1] componentsSeparatedByString:@":"];
            if (a.count == 2) { self.rule.hour1 = [a[0] integerValue]; self.rule.min1 = [a[1] integerValue]; }
            if (b.count == 2) { self.rule.hour2 = [b[0] integerValue]; self.rule.min2 = [b[1] integerValue]; }
        }
    }
}

#pragma mark 对象选择

- (void)pickUsersFor:(KWField *)f {
    NSArray *curIds   = [self idsFor:f];
    NSArray *curNames = [self namesFor:f];

    if (!curIds.count) {
        [self openPickerFor:f];
        return;
    }

    NSString *msg = [NSString stringWithFormat:@"已选 %lu 个：%@",
                     (unsigned long)curIds.count,
                     (curNames.count == curIds.count ? [curNames componentsJoinedByString:@"、"]
                                                     : [curIds componentsJoinedByString:@","])];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:f.title
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"重新选择" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) { [self openPickerFor:f]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *a) {
        [self setIds:@[] names:@[] for:f];
        [self.tableView reloadData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)openPickerFor:(KWField *)f {
    BOOL isAdminList = [f.key isEqualToString:@"adminUsers"];
    __weak KWEditVC *weakSelf = self;
    [KWSelect presentFrom:self
                onlyGroup:NO
                 maxCount:isAdminList ? 50 : 200
                 selected:[self idsFor:f]
                   onDone:^(NSArray<NSString *> *ids, NSArray<NSString *> *names) {
        KWEditVC *s = weakSelf;
        if (!s) return;
        [s setIds:ids names:names for:f];
        [s.tableView reloadData];
    }];
}

- (void)save {
    if (!self.rule.keywords.length) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"关键词不能为空"
                                                                  message:@"请先填写关键词"
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    // 循环回复防护
    if (self.rule.replyText.length && [self.rule.replyText containsString:@"[关键词]"]) {
        BOOL kwInReply = NO;
        for (NSString *kw in [self.rule keywordList]) {
            if (kw.length && [self.rule.replyText containsString:kw]) { kwInReply = YES; break; }
        }
        if (kwInReply) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"容易造成循环回复"
                                                                      message:@"回复内容里出现了关键词本身，开启“允许自己触发”时会自我循环。请调整。"
                                                               preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
            return;
        }
    }
    if (self.onSave) self.onSave(self.rule);
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

@end

#pragma mark - 列表页

@implementation KWSettingVC {
    NSArray<KWRule *> *_rules;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"关键词回复";
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(addRule)];
    self.tableView.tableFooterView = [[UIView alloc] init];
    [[KWStore shared] reload];
    _rules = [[KWStore shared] rules];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _rules = [[KWStore shared] rules];
    [self.tableView reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    BOOL isRoot = (!self.navigationController || self.navigationController.viewControllers.count <= 1);
    if (isRoot && !self.navigationItem.leftBarButtonItem) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                             style:UIBarButtonItemStylePlain
                                            target:self
                                            action:@selector(closeSelf)];
    }
}

- (void)closeSelf {
    if (self.navigationController.presentingViewController) {
        [self.navigationController dismissViewControllerAnimated:YES completion:nil];
    } else if (self.presentingViewController) {
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 4 : _rules.count;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"全局" : @"规则";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s != 0) return nil;
    return @"规则默认回 5 分钟内收到的消息，并且自己也触发（方便测试）。\n"
           @"发一条消息后进“诊断与自检”，能看到它被哪条规则、因为什么原因跳过。";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                   reuseIdentifier:nil];
    if (ip.section == 0) {
        if (ip.row == 0) {
            cell.textLabel.text = @"启用关键词回复";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = [KWStore shared].globalEnable;
            [sw addTarget:self action:@selector(toggleGlobal:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (ip.row == 1) {
            cell.textLabel.text = @"忽略消息时间限制";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = [KWStore shared].timeoutEnable;
            [sw addTarget:self action:@selector(toggleTimeout:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (ip.row == 2) {
            cell.textLabel.text = @"规则命中模式";
            cell.detailTextLabel.text = [KWStore shared].hitAll ? @"全部命中" : @"仅第一条";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"诊断与自检";
            cell.detailTextLabel.text = @"看消息为什么没触发";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else {
        KWRule *r = _rules[ip.row];
        cell.textLabel.text = r.name.length ? r.name : @"未命名规则";
        cell.textLabel.textColor = r.enabled ? [UIColor labelColor] : [UIColor secondaryLabelColor];
        cell.detailTextLabel.text = [r displaySubtitle];
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = r.enabled;
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(toggleRule:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    }
    return cell;
}

- (void)toggleGlobal:(UISwitch *)sw  { [KWStore shared].globalEnable  = sw.on; }
- (void)toggleTimeout:(UISwitch *)sw { [KWStore shared].timeoutEnable = sw.on; }

- (void)toggleRule:(UISwitch *)sw {
    if (sw.tag < 0 || sw.tag >= (NSInteger)_rules.count) return;
    KWRule *r = _rules[sw.tag];
    r.enabled = sw.on;
    [[KWStore shared] replaceRuleAtIndex:sw.tag with:r];
    _rules = [[KWStore shared] rules];
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 3) {
        KWLogVC *vc = [[KWLogVC alloc] init];
        [self kw_push:vc];
        return;
    }
    if (ip.section == 0 && ip.row == 2) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"规则命中模式"
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
        [ac addAction:[UIAlertAction actionWithTitle:@"仅第一条" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
            [KWStore shared].hitAll = NO;
            [self.tableView reloadData];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"全部命中" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
            [KWStore shared].hitAll = YES;
            [self.tableView reloadData];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (ip.section == 1) [self editRuleAtIndex:ip.row];
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 1) return;
    [[KWStore shared] removeRuleAtIndex:ip.row];
    _rules = [[KWStore shared] rules];
    [tv deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationFade];
}

- (void)warnSaveFailed {
    UIAlertController *ac =
        [UIAlertController alertControllerWithTitle:@"规则没能写入磁盘"
                                            message:@"这次修改只在微信本次运行内有效，重启后会丢失。\n"
                                                     "通常是偏好域被系统拒绝，Console 里搜 [KWReply] 可以看到具体原因。"
                                     preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)addRule {
    KWEditVC *vc = [[KWEditVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.isNew = YES;
    vc.rule = [[KWRule alloc] init];
    vc.onSave = ^(KWRule *r) {
        [[KWStore shared] addRule:r];
        self->_rules = [[KWStore shared] rules];
        [self.tableView reloadData];
        if (![KWStore shared].lastSaveOK) [self warnSaveFailed];
    };
    [self kw_push:vc];
}

- (void)editRuleAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_rules.count) return;
    KWRule *r = _rules[index];
    KWEditVC *vc = [[KWEditVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.isNew = NO;
    vc.rule = r;
    vc.onSave = ^(KWRule *nr) {
        [[KWStore shared] replaceRuleAtIndex:index with:nr];
        self->_rules = [[KWStore shared] rules];
        [self.tableView reloadData];
        if (![KWStore shared].lastSaveOK) [self warnSaveFailed];
    };
    [self kw_push:vc];
}

- (void)kw_push:(UIViewController *)vc {
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [self presentViewController:nav animated:YES completion:nil];
    }
}

@end
