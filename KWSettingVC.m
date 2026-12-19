//
//  KWSettingVC.m
//  1.6.0：指定对象改成「可多个、可追加、可逐个删」的列表；
//         诊断页改成表格式列表：一行一条消息（谁 · 哪个群 · 说了什么 · 结果），点进去看完整判定
//

#import "KWSettingVC.h"
#import "KWStore.h"
#import "KWRule.h"
#import "KWSelect.h"
#import "KWEngine.h"
#import "KWDiag.h"

#pragma mark - 通用文本页（消息详情 / 规则自检共用）

@interface KWTextVC : UIViewController
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) NSString *bodyText;
@end

@implementation KWTextVC {
    UITextView *_tv;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.titleText;
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:self.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.selectable = YES;
    tv.alwaysBounceVertical = YES;
    tv.textContainerInset = UIEdgeInsetsMake(14, 14, 40, 14);
    tv.font = [UIFont systemFontOfSize:14];
    tv.textColor = [UIColor labelColor];
    tv.text = self.bodyText ?: @"";
    [self.view addSubview:tv];
    _tv = tv;

    UIBarButtonItem *copy = [[UIBarButtonItem alloc] initWithTitle:@"复制"
                                                             style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(copyAll:)];
    self.navigationItem.rightBarButtonItem = copy;
}

- (void)copyAll:(UIBarButtonItem *)item {
    UIPasteboard.generalPasteboard.string = self.bodyText ?: @"";
    item.title = @"已复制";
    __weak UIBarButtonItem *weakItem = item;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ weakItem.title = @"复制"; });
}

@end

#pragma mark - 诊断页（运行状态 + 消息列表 + 系统）

@interface KWLogVC : UITableViewController
@end

@implementation KWLogVC {
    NSArray<NSDictionary *> *_status;
    NSArray<NSDictionary *> *_events;   // 新 → 旧
    NSArray<NSString *> *_sys;          // 新 → 旧
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"诊断与日志";
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;

    UIBarButtonItem *refresh = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self action:@selector(refreshData)];
    UIBarButtonItem *more = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                             target:self action:@selector(moreTapped)];
    self.navigationItem.rightBarButtonItems = @[more, refresh];

    if (!self.navigationController || self.navigationController.viewControllers.count <= 1) {
        self.navigationItem.leftBarButtonItem =
            [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                             style:UIBarButtonItemStylePlain
                                            target:self action:@selector(closeSelf)];
    }
    [self refreshData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshData];
}

- (void)refreshData {
    _status = [KWEngine statusLines];

    NSMutableArray *rev = [NSMutableArray array];
    for (NSDictionary *ev in [[KWDiagMessageEvents() reverseObjectEnumerator] allObjects]) {
        [rev addObject:ev];
        if (rev.count >= 100) break;
    }
    _events = rev;

    NSMutableArray *sys = [NSMutableArray array];
    for (NSString *line in [[KWDiagSysLogs() reverseObjectEnumerator] allObjects]) {
        [sys addObject:line];
        if (sys.count >= 40) break;
    }
    _sys = sys;

    [self.tableView reloadData];
}

- (void)closeSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)moreTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:nil
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"分享 / 复制全部记录" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self shareAll]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"清空记录" style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        KWDiagClear();
        [self refreshData];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)shareAll {
    UIActivityViewController *ac =
        [[UIActivityViewController alloc] initWithActivityItems:@[KWDiagPlainText()] applicationActivities:nil];
    ac.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:ac animated:YES completion:nil];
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

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return (NSInteger)_status.count + 1;         // 最后一行：规则自检
    if (s == 1) return _events.count ? (NSInteger)_events.count : 1;
    return _sys.count ? (NSInteger)_sys.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return @"运行状态";
    if (s == 1) return [NSString stringWithFormat:@"最近消息（%lu 条 · 新的在上）",
                        (unsigned long)_events.count];
    return [NSString stringWithFormat:@"系统（%lu 条）", (unsigned long)_sys.count];
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"只列关键状态；红字 = 会影响回复的问题。点最后一行看每条规则的对象、群主、管理员。";
    if (s == 1) return @"一行一条消息：谁、在哪个群/私聊、说了什么、最后回没回。点进去看这条消息的完整判定过程；发完消息回来点右上角刷新。";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        // 最后一行：规则自检入口
        if (ip.row >= (NSInteger)_status.count) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                             reuseIdentifier:nil];
            cell.textLabel.text = @"每条规则的详细自检";
            cell.textLabel.font = [UIFont systemFontOfSize:15];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }

        NSDictionary *st = _status[ip.row];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                         reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = st[@"title"];
        cell.textLabel.font = [UIFont systemFontOfSize:15];

        NSInteger level = [st[@"level"] integerValue];
        cell.detailTextLabel.text = st[@"value"];
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
        if (level >= 2) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
        } else if (level == 1) {
            cell.detailTextLabel.textColor = [UIColor systemOrangeColor];
        } else {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        }
        return cell;
    }

    if (ip.section == 1) {
        if (!_events.count) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                             reuseIdentifier:nil];
            cell.textLabel.text = @"还没有消息记录";
            cell.detailTextLabel.text = nil;
            cell.textLabel.textColor = [UIColor secondaryLabelColor];
            cell.textLabel.font = [UIFont systemFontOfSize:14];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }

        NSDictionary *ev = _events[ip.row];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                         reuseIdentifier:nil];
        cell.textLabel.text = KWDiagEventHeadline(ev);
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.numberOfLines = 2;

        cell.detailTextLabel.text = KWDiagEventResultLine(ev);
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];

        BOOL replied = [ev[@"outcome"] isEqualToString:@"replied"];
        if (replied && ev[@"sendOK"] && ![ev[@"sendOK"] boolValue]) {
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
        } else if (replied) {
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
        } else {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        }
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    // 系统
    if (!_sys.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                         reuseIdentifier:nil];
        cell.textLabel.text = @"暂无系统事件";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.textLabel.font = [UIFont systemFontOfSize:13];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                     reuseIdentifier:nil];
    cell.textLabel.text = _sys[ip.row];
    cell.textLabel.font = [UIFont systemFontOfSize:12];
    cell.textLabel.textColor = [UIColor secondaryLabelColor];
    cell.textLabel.numberOfLines = 2;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];

    if (ip.section == 0) {
        if (ip.row >= (NSInteger)_status.count) {
            KWTextVC *vc = [[KWTextVC alloc] init];
            vc.titleText = @"规则自检";
            vc.bodyText = [KWEngine selfCheck];
            [self kw_push:vc];
        }
        return;
    }
    if (ip.section == 1 && ip.row < (NSInteger)_events.count) {
        KWTextVC *vc = [[KWTextVC alloc] init];
        vc.titleText = @"消息详情";
        vc.bodyText = KWDiagEventDetailText(_events[ip.row]);
        [self kw_push:vc];
    }
}

@end

#pragma mark - 对象列表（指定对象 / 排除对象 / 补充管理员）

static NSArray<NSString *> *KWIdsFor(KWRule *r, NSString *key) {
    if ([key isEqualToString:@"includeUsers"]) return r.includeUsers ?: @[];
    if ([key isEqualToString:@"excludeUsers"]) return r.excludeUsers ?: @[];
    if ([key isEqualToString:@"adminUsers"])   return r.adminUsers ?: @[];
    return @[];
}

static NSArray<NSString *> *KWNamesFor(KWRule *r, NSString *key) {
    if ([key isEqualToString:@"includeUsers"]) return r.includeNames ?: @[];
    if ([key isEqualToString:@"excludeUsers"]) return r.excludeNames ?: @[];
    if ([key isEqualToString:@"adminUsers"])   return r.adminNames ?: @[];
    return @[];
}

static void KWSetIdsFor(KWRule *r, NSString *key, NSArray *ids, NSArray *names) {
    if ([key isEqualToString:@"includeUsers"]) {
        r.includeUsers = ids; r.includeNames = names;
    } else if ([key isEqualToString:@"excludeUsers"]) {
        r.excludeUsers = ids; r.excludeNames = names;
    } else {
        r.adminUsers = ids; r.adminNames = names;
    }
}

static NSString *KWTitleForKey(NSString *key) {
    if ([key isEqualToString:@"includeUsers"]) return @"指定对象";
    if ([key isEqualToString:@"excludeUsers"]) return @"排除对象";
    return @"补充管理员";
}

@interface KWUserListVC : UITableViewController
@property (nonatomic, strong) KWRule *rule;
@property (nonatomic, copy)   NSString *fieldKey;
@end

@implementation KWUserListVC

- (NSArray<NSString *> *)ids   { return KWIdsFor(self.rule, self.fieldKey); }
- (NSArray<NSString *> *)names { return KWNamesFor(self.rule, self.fieldKey); }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = KWTitleForKey(self.fieldKey);
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self action:@selector(addTapped)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.ids.count ? (NSInteger)self.ids.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (!self.ids.count) return @"还没有选择";
    return [NSString stringWithFormat:@"已选 %lu 个", (unsigned long)self.ids.count];
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return @"可以加多个：点右上角 ＋ 从微信会话列表选人/选群，每选完一次都会追加进来，再点 ＋ 继续加；"
           @"也可以在 ＋ 里手动粘贴多个 wxid（逗号、空格或换行分隔）。\n"
           @"加错了在列表里左滑删除单个。";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!self.ids.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                         reuseIdentifier:nil];
        cell.textLabel.text = @"还没有选择，点右上角 ＋ 添加";
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSArray<NSString *> *ids   = self.ids;
    NSArray<NSString *> *names = self.names;
    NSString *uid = ids[ip.row];
    NSString *nm  = (ip.row < (NSInteger)names.count && names[ip.row].length) ? names[ip.row] : uid;

    BOOL isRoom = [uid hasSuffix:@"@chatroom"];
    BOOL known  = KWContactKnown(uid);
    if ([nm isEqualToString:uid] && known) nm = KWResolveName(uid);

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                     reuseIdentifier:nil];
    cell.textLabel.text = nm;
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@%@",
                                 uid, isRoom ? @"群聊" : @"联系人",
                                 known ? @"" : @"（联系人里查不到）"];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.textColor = known ? [UIColor secondaryLabelColor] : [UIColor systemOrangeColor];
    return cell;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSMutableArray *ids   = [NSMutableArray arrayWithArray:self.ids];
    NSMutableArray *names = [NSMutableArray arrayWithArray:self.names];
    while (names.count < ids.count) [names addObject:ids[names.count]];
    if (ip.row >= (NSInteger)ids.count) return;

    [ids removeObjectAtIndex:ip.row];
    [names removeObjectAtIndex:ip.row];
    KWSetIdsFor(self.rule, self.fieldKey, ids, names);
    [tv reloadData];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!self.ids.count) [self addTapped];
}

#pragma mark 添加 / 合并

- (void)addTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"添加对象"
                                                                message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"从微信会话列表选择（追加）" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self pickNative]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"手动输入 wxid / 群 id（可多个）" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self inputManual]; }]];
    if (self.ids.count) {
        [ac addAction:[UIAlertAction actionWithTitle:@"清空已选" style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *a) {
            KWSetIdsFor(self.rule, self.fieldKey, @[], @[]);
            [self.tableView reloadData];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickNative {
    if (![KWSelect available]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"当前微信版本没有原生会话选择器"
                                                                    message:@"请用“手动输入 wxid / 群 id”添加，可一次粘贴多个。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    __weak KWUserListVC *weakSelf = self;
    [KWSelect presentFrom:self
                onlyGroup:NO
                 maxCount:200
                 selected:nil
                   onDone:^(NSArray<NSString *> *ids, NSArray<NSString *> *names) {
        KWUserListVC *s = weakSelf;
        if (!s) return;
        [s mergeIds:ids names:names];
    }];
}

- (void)inputManual {
    __weak KWUserListVC *weakSelf = self;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"手动添加"
                                                                message:@"多个用逗号、空格或换行分开。群 id 以 @chatroom 结尾。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"wxid_xxx, 12345678@chatroom";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        KWUserListVC *s = weakSelf;
        if (!s) return;
        NSString *v = ac.textFields.firstObject.text ?: @"";
        NSArray *parts = [v componentsSeparatedByCharactersInSet:
                          [NSCharacterSet characterSetWithCharactersInString:@",，、;； \n\t"]];
        NSMutableArray *ids = [NSMutableArray array];
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *p in parts) {
            NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length) { [ids addObject:t]; [names addObject:t]; }
        }
        [s mergeIds:ids names:names];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

/// 追加合并：已有的保留，新的按 id 去重后接在后面
- (void)mergeIds:(NSArray *)newIds names:(NSArray *)newNames {
    NSMutableArray *ids   = [NSMutableArray arrayWithArray:self.ids];
    NSMutableArray *names = [NSMutableArray arrayWithArray:self.names];
    while (names.count < ids.count) [names addObject:ids[names.count]];
    if (names.count > ids.count) {
        [names removeObjectsInRange:NSMakeRange(ids.count, names.count - ids.count)];
    }

    for (NSUInteger i = 0; i < newIds.count; i++) {
        id raw = newIds[i];
        if (![raw isKindOfClass:[NSString class]] || ![raw length]) continue;
        NSString *uid = raw;
        if ([ids containsObject:uid]) continue;

        NSString *nm = @"";
        if (i < newNames.count && [newNames[i] isKindOfClass:[NSString class]]) nm = newNames[i];
        if (!nm.length || [nm isEqualToString:uid]) {
            NSString *resolved = KWResolveName(uid);
            if (resolved.length) nm = resolved;
        }
        if (!nm.length) nm = uid;

        [ids addObject:uid];
        [names addObject:nm];
    }

    KWSetIdsFor(self.rule, self.fieldKey, ids, names);
    [self.tableView reloadData];
}

@end

#pragma mark - 编辑页

typedef NS_ENUM(NSInteger, KWFieldKind) {
    KWFieldText = 0,
    KWFieldLongText,
    KWFieldSwitch,
    KWFieldChoice,
    KWFieldNumber,
    KWFieldUser,        // 会话/联系人列表（可多个）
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
                     hint:@"可加多个：人和群都行，点进去管理"];
    KWField *f12 = [self f:@"排除对象" key:@"excludeUsers" kind:KWFieldUser
                     hint:@"可加多个，点进去管理"];
    KWField *f13 = [self f:@"允许自己触发" key:@"allowSelf" kind:KWFieldSwitch
                    hint:@"开着时，你自己在会话里发的关键词也会回"];

    KWField *f14 = [self f:@"限时段" key:@"timeMode" kind:KWFieldSwitch hint:@"关闭=全天"];
    KWField *f15 = [self f:@"时段" key:@"timeRange" kind:KWFieldText hint:@"格式 08:00-23:59"];

    KWField *f16 = [self f:@"群内身份" key:@"adminMode" kind:KWFieldChoice
                  choices:@[@"不限（任何人）", @"仅群主", @"群主 + 管理员"]];
    KWField *f18 = [self f:@"补充管理员" key:@"adminUsers" kind:KWFieldUser
                    hint:@"选填。可加多个；勾选后这些人一律按管理员对待，群资料读不到时靠它兜底"];
    KWField *f17 = [self f:@"管理员专属回复" key:@"adminReplyText" kind:KWFieldLongText
                    hint:@"留空则用上面的回复内容；仅群聊生效"];

    _sections = @[@[f0, f1, f2, f3],
                  @[f4, f5, f6, f7, f8, f9],
                  @[f10, f11, f12, f13],
                  @[f16, f18, f17],
                  @[f14, f15]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];      // 从对象列表页返回后刷新“N 个 · 名字”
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
    if ([f.key isEqualToString:@"includeUsers"]) return [[self idsFor:f] componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"excludeUsers"]) return [[self idsFor:f] componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"adminUsers"])   return [[self idsFor:f] componentsJoinedByString:@","];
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

- (NSArray *)idsFor:(KWField *)f   { return KWIdsFor(self.rule, f.key); }
- (NSArray *)namesFor:(KWField *)f { return KWNamesFor(self.rule, f.key); }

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
        return @"指定对象 / 排除对象都可以加多个：点进去改用列表管理，右上角 ＋ 可以一次次追加，也能一次粘贴多个 wxid。\n"
               @"指定对象里混着人和群时：写人就只对那个人的私聊和他的群消息生效，写群（@chatroom 结尾）就只对那个群生效。";
    }
    if (s == 3) {
        return @"用途：作用范围选“指定的人/群”、指定对象加进一个或多个群，身份选“群主 + 管理员”，"
               @"这些群就只回群主和管理员，其他人发什么都不回。\n"
               @"身份取自群资料的群主与管理员列表；读不到群资料时会跳过该群，"
               @"这时在“补充管理员”里手动加入谁能触发即可（可加多个）。";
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

    // 指定/排除对象、补充管理员：进列表页，可加多个、可删单个
    if (f.kind == KWFieldUser) {
        KWUserListVC *vc = [[KWUserListVC alloc] initWithStyle:UITableViewStyleGrouped];
        vc.rule = self.rule;
        vc.fieldKey = f.key;
        if (self.navigationController) {
            [self.navigationController pushViewController:vc animated:YES];
        } else {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            [self presentViewController:nav animated:YES completion:nil];
        }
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

- (void)save {
    if (!self.rule.keywords.length && self.rule.searchMode != 4) {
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
           @"发一条消息后进“诊断与日志”，能看到这条消息是谁在哪个群发的、被哪条规则回复/为什么没回。";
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
            cell.textLabel.text = @"诊断与日志";
            cell.detailTextLabel.text = @"看谁发了什么、为什么没回";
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
        KWLogVC *vc = [[KWLogVC alloc] initWithStyle:UITableViewStyleGrouped];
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
