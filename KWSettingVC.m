//
//  KWSettingVC.m
//  1.7.0：整体界面重做（图标卡片式设置项 / 头像列表 / 诊断页卡片 + 状态圆点 / 消息事件卡片）
//         指定对象等改为「搜索添加」：多关键词同时搜、多选、分组全选
//

#import "KWSettingVC.h"
#import "KWStore.h"
#import "KWRule.h"
#import "KWSelect.h"
#import "KWEngine.h"
#import "KWDiag.h"
#import "KWUI.h"
#import "KWPicker.h"
#import "KWKeepAlive.h"

#pragma mark - 小工具

static void KWAlert(UIViewController *vc, NSString *title, NSString *msg) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:ac animated:YES completion:nil];
}

static UISwitch *KWMakeSwitch(BOOL on, id target, SEL action, NSInteger tag) {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = on;
    sw.onTintColor = KWColorAccent();
    sw.tag = tag;
    if (target) [sw addTarget:target action:action forControlEvents:UIControlEventValueChanged];
    return sw;
}

/// 自适应高度的纯文本行（系统日志 / 占位提示用）
static UITableViewCell *KWMakeLineCell(NSString *text, UIFont *font, UIColor *color, BOOL selectable) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = selectable ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    UILabel *l = [[UILabel alloc] init];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = font ?: [UIFont systemFontOfSize:13];
    l.textColor = color ?: [UIColor secondaryLabelColor];
    l.numberOfLines = 0;
    l.text = text;
    [cell.contentView addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
        [l.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [l.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [l.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
    ]];
    return cell;
}

#pragma mark - 通用文本页（消息详情 / 规则自检共用）

@interface KWTextVC : UIViewController
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) NSString *bodyText;
@end

@implementation KWTextVC {
    UITextView *_tv;
    KWGlassBox *_card;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.titleText;
    KWInstallGlass(self);

    _card = [[KWGlassBox alloc] init];
    _card.glassRadius = 24;
    _card.strongGlass = NO;
    _card.glassShadow = YES;
    [self.view addSubview:_card];

    _tv = [[UITextView alloc] init];
    _tv.editable = NO;
    _tv.selectable = YES;
    _tv.alwaysBounceVertical = YES;
    _tv.backgroundColor = [UIColor clearColor];
    _tv.textContainerInset = UIEdgeInsetsMake(12, 10, 30, 10);
    _tv.attributedText = [self styledBody];
    [self.view addSubview:_tv];

    UIBarButtonItem *copy = [[UIBarButtonItem alloc] initWithTitle:@"复制"
                                                             style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(copyAll:)];
    self.navigationItem.rightBarButtonItem = copy;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.view setNeedsLayout];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat top = KWContentTop(self) + 8;
    CGFloat bottom = b.size.height - KWContentBottom(self) - 12;
    _card.frame = CGRectMake(12, top, b.size.width - 24, MAX(80, bottom - top));
    _tv.frame = CGRectInset(_card.frame, 4, 4);
}

- (NSAttributedString *)styledBody {
    NSString *body = self.bodyText ?: @"";
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 5;
    ps.paragraphSpacing = 2;

    UIFont *base = [UIFont systemFontOfSize:15];
    UIFont *bold = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    NSArray<NSString *> *lines = [body componentsSeparatedByString:@"\n"];

    for (NSString *line in lines) {
        NSString *trim = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSMutableDictionary *a = [@{NSFontAttributeName: base,
                                    NSForegroundColorAttributeName: [UIColor labelColor],
                                    NSParagraphStyleAttributeName: ps} mutableCopy];

        if ([trim hasPrefix:@"判定过程"] || [trim hasPrefix:@"每条规则"] || [trim hasPrefix:@"#"]) {
            a[NSFontAttributeName] = bold;
        } else if ([trim isKindOfClass:[NSString class]] && [trim rangeOfString:@"─"].location != NSNotFound) {
            a[NSForegroundColorAttributeName] = [UIColor separatorColor];
        } else if ([trim containsString:@"发送失败"] || [trim hasPrefix:@"✗"]) {
            a[NSForegroundColorAttributeName] = KWColorBad();
        } else if ([trim containsString:@"未回复"]) {
            a[NSForegroundColorAttributeName] = [UIColor secondaryLabelColor];
        } else if ([trim containsString:@"已回复"]) {
            a[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
            a[NSForegroundColorAttributeName] = KWColorOK();
        } else if ([trim containsString:@"⚠️"] || [trim containsString:@"没命中"] ||
                   [trim containsString:@"跳过"] || [trim containsString:@"只回"] ||
                   [trim containsString:@"查不到"] || [trim containsString:@"为空"]) {
            a[NSForegroundColorAttributeName] = KWColorWarn();
        } else if ([trim hasPrefix:@"·"] && ([trim containsString:@"✓"] || [trim containsString:@"命中"])) {
            a[NSForegroundColorAttributeName] = KWColorOK();
        } else if ([trim hasPrefix:@"·"]) {
            a[NSForegroundColorAttributeName] = [UIColor secondaryLabelColor];
        }

        [out appendAttributedString:[[NSAttributedString alloc]
            initWithString:[line stringByAppendingString:@"\n"] attributes:a]];
    }
    return out;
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
    KWInstallGlass(self);
    KWGlassTable(self.tableView);
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;

    UIBarButtonItem *refresh = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self action:@selector(refreshData)];
    UIImage *shareImg = [UIImage systemImageNamed:@"square.and.arrow.up"];
    UIBarButtonItem *more = shareImg
        ? [[UIBarButtonItem alloc] initWithImage:shareImg
                                          style:UIBarButtonItemStylePlain
                                         target:self action:@selector(moreTapped)]
        : [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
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

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        return ip.row >= (NSInteger)_status.count ? 48 : [KWStatusCell height];
    }
    if (ip.section == 1 && _events.count) {
        NSDictionary *ev = _events[ip.row];
        return MAX(48.0, [KWEventCell heightForEvent:ev cardWidth:tv.bounds.size.width - 32.0]);
    }
    return UITableViewAutomaticDimension;
}

- (NSString *)kw_headerTextForSection:(NSInteger)s {
    if (s == 0) return @"运行状态";
    if (s == 1) return [NSString stringWithFormat:@"最近消息（%lu 条 · 新的在上）",
                        (unsigned long)_events.count];
    return [NSString stringWithFormat:@"系统（%lu 条）", (unsigned long)_sys.count];
}

- (NSString *)kw_footerTextForSection:(NSInteger)s {
    if (s == 0) return @"红字 = 会影响回复的问题，橙字 = 需要注意。点最后一行看每条规则的详细自检。";
    if (s == 1) return @"一行一条消息：谁、在哪个群/私聊、说了什么、最后回没回。点进去看完整判定过程。";
    return @"";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return KWGlassHeaderHeight([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    return KWGlassSectionHeader([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s {
    return KWGlassFooterHeight([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)s {
    return KWGlassSectionFooter([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    KWGlassCell(cell, tv, ip);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        if (ip.row >= (NSInteger)_status.count) {
            KWValueCell *cell = [[KWValueCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.iconSymbol = @"checklist";
            cell.iconColor = [UIColor systemBlueColor];
            cell.titleText = @"每条规则的详细自检";
            cell.showChevron = YES;
            return cell;
        }
        NSDictionary *st = _status[ip.row];
        KWStatusCell *cell = [[KWStatusCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        [cell configureTitle:st[@"title"] ?: @"" value:st[@"value"] ?: @"" level:[st[@"level"] integerValue]];
        return cell;
    }

    if (ip.section == 1) {
        if (!_events.count) {
            return KWMakeLineCell(@"还没有消息记录 —— 在会话里发一条消息，然后点右上角刷新。",
                                  [UIFont systemFontOfSize:14], [UIColor secondaryLabelColor], NO);
        }
        NSDictionary *ev = _events[ip.row];
        KWEventCell *cell = [[KWEventCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        [cell configureWithEvent:ev];
        return cell;
    }

    if (!_sys.count) {
        return KWMakeLineCell(@"暂无系统事件", [UIFont systemFontOfSize:13], [UIColor secondaryLabelColor], NO);
    }
    return KWMakeLineCell(_sys[ip.row],
                          [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular],
                          [UIColor secondaryLabelColor], NO);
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

#pragma mark - 多行文本编辑页（关键词 / 回复内容 / 管理员专属回复）

@interface KWTextEditorVC : UIViewController <UITextViewDelegate>
@property (nonatomic, copy) NSString *fieldTitle;
@property (nonatomic, copy) NSString *hint;
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, copy) void (^onChange)(NSString *text);
@end

@implementation KWTextEditorVC {
    UILabel    *_hintLbl;
    KWGlassBox *_card;
    UITextView *_tv;
    BOOL        _reported;
    CGFloat     _kbHeight;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.fieldTitle;
    KWInstallGlass(self);

    _hintLbl = [[UILabel alloc] init];
    _hintLbl.numberOfLines = 0;
    _hintLbl.backgroundColor = [UIColor clearColor];
    if (self.hint.length) {
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineSpacing = 2.5;
        ps.lineBreakMode = NSLineBreakByWordWrapping;
        _hintLbl.attributedText = [[NSAttributedString alloc]
            initWithString:self.hint
                attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12.5],
                             NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
                             NSParagraphStyleAttributeName: ps}];
    }
    _hintLbl.textAlignment = NSTextAlignmentLeft;
    _hintLbl.hidden = (self.hint.length == 0);
    [self.view addSubview:_hintLbl];

    _card = [[KWGlassBox alloc] init];
    _card.glassRadius = 22;
    _card.strongGlass = YES;
    _card.glassShadow = YES;
    [self.view addSubview:_card];

    _tv = [[UITextView alloc] init];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.font = [UIFont systemFontOfSize:16];
    _tv.textColor = [UIColor labelColor];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.textContainerInset = UIEdgeInsetsMake(12, 8, 16, 8);
    _tv.alwaysBounceVertical = YES;
    _tv.text = self.initialText ?: @"";
    _tv.autocorrectionType = UITextAutocorrectionTypeNo;
    _tv.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _tv.smartQuotesType = UITextSmartQuotesTypeNo;
    _tv.smartDashesType = UITextSmartDashesTypeNo;
    _tv.delegate = self;
    [self.view addSubview:_tv];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                         style:UIBarButtonItemStyleDone
                                        target:self action:@selector(doneTapped)];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(kbChanged:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
}

- (void)kbChanged:(NSNotification *)note {
    CGRect kf = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:kf fromView:nil];
    _kbHeight = MAX(0.0, self.view.bounds.size.height - local.origin.y);
    [self.view setNeedsLayout];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.view setNeedsLayout];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height;
    // 顶部：让开状态栏 + 导航栏（微信自绘导航栏时不依赖 view.safeAreaInsets）
    CGFloat top = KWContentTop(self) + 10;

    CGFloat hintW = MAX(120.0, W - 44);
    if (!_hintLbl.hidden) {
        CGSize hs = [_hintLbl sizeThatFits:CGSizeMake(hintW, 1000)];
        CGFloat hh = ceil(hs.height);
        _hintLbl.frame = CGRectMake(22, top, hintW, hh);
        top += hh + 10;
    }

    // 底部：键盘弹出时贴着键盘上沿，否则让开 Home 指示条
    CGFloat bottom = H - KWContentBottom(self) - 12;
    if (_kbHeight > 0) bottom = MIN(bottom, H - _kbHeight - 10);
    if (bottom < top + 120) bottom = MIN(H - 12, top + 120);

    CGRect card = CGRectMake(12, top, W - 24, MAX(120, bottom - top));
    _card.frame = card;
    _tv.frame = CGRectInset(card, 5, 5);
}

- (void)doneTapped {
    [_tv resignFirstResponder];
    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (_reported) return;
    _reported = YES;
    NSString *txt = _tv.text ?: @"";
    if (![txt isEqualToString:self.initialText ?: @""] && self.onChange) {
        self.onChange(txt);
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

@implementation KWUserListVC {
    UIView     *_emptyView;
    KWGlassBox *_emptyCard;
}

- (NSArray<NSString *> *)ids   { return KWIdsFor(self.rule, self.fieldKey); }
- (NSArray<NSString *> *)names { return KWNamesFor(self.rule, self.fieldKey); }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = KWTitleForKey(self.fieldKey);
    KWInstallGlass(self);
    KWGlassTable(self.tableView);
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.rowHeight = [KWAvatarCell height];
    [self buildEmptyView];
    [self setupMenu];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshAll];
}

- (void)buildEmptyView {
    // 容器同时承担壁纸与空态卡片：容器常驻，只切换里面的玻璃卡片
    UIView *container = [[UIView alloc] init];
    [container addSubview:KWGlassBackdrop(container.bounds)];

    KWGlassBox *card = [[KWGlassBox alloc] init];
    card.glassRadius = 26;
    card.strongGlass = YES;
    card.glassShadow = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:card];
    _emptyCard = card;

    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person.2.fill"]];
    iv.tintColor = [UIColor tertiaryLabelColor];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    [iv.widthAnchor constraintEqualToConstant:48].active = YES;
    [iv.heightAnchor constraintEqualToConstant:48].active = YES;

    UILabel *t = [[UILabel alloc] init];
    t.text = @"还没有选择对象";
    t.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    t.textColor = [UIColor labelColor];
    t.textAlignment = NSTextAlignmentCenter;

    UILabel *s = [[UILabel alloc] init];
    s.text = @"点右上角 ＋ 搜索名字或群名\n多个词用空格隔开，可多选、可全选本组";
    s.font = [UIFont systemFontOfSize:13];
    s.textColor = [UIColor secondaryLabelColor];
    s.numberOfLines = 0;
    s.textAlignment = NSTextAlignmentCenter;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [s.widthAnchor constraintEqualToConstant:228].active = YES;

    UIStackView *sv = [[UIStackView alloc] initWithArrangedSubviews:@[iv, t, s]];
    sv.axis = UILayoutConstraintAxisVertical;
    sv.alignment = UIStackViewAlignmentCenter;
    sv.spacing = 10;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:sv];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:container.centerYAnchor constant:-14],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:container.leadingAnchor constant:28],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:container.trailingAnchor constant:-28],
        [sv.topAnchor constraintEqualToAnchor:card.topAnchor constant:24],
        [sv.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-24],
        [sv.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:24],
        [sv.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-24],
    ]];

    _emptyView = container;
    self.tableView.backgroundView = container;
}

- (void)refreshAll {
    BOOL empty = (self.ids.count == 0);
    _emptyView.hidden = NO;
    _emptyCard.hidden = !empty;
    [self.tableView reloadData];
    [self setupMenu];
}

#pragma mark 右上角 ＋ 菜单

- (void)setupMenu {
    __weak KWUserListVC *ws = self;

    UIAction *a1 = [UIAction actionWithTitle:@"搜索添加（可搜多个词）"
                                       image:[UIImage systemImageNamed:@"magnifyingglass"]
                                  identifier:nil
                                     handler:^(UIAction *a) { [ws openPicker]; }];
    UIAction *a2 = [UIAction actionWithTitle:@"从微信会话列表选择"
                                       image:[UIImage systemImageNamed:@"person.2"]
                                  identifier:nil
                                     handler:^(UIAction *a) { [ws pickNative]; }];
    UIAction *a3 = [UIAction actionWithTitle:@"手动输入 wxid / 群 id"
                                       image:[UIImage systemImageNamed:@"keyboard"]
                                  identifier:nil
                                     handler:^(UIAction *a) { [ws inputManual]; }];
    NSMutableArray<UIMenuElement *> *acts = [NSMutableArray arrayWithObjects:a1, a2, a3, nil];

    if (self.ids.count) {
        UIAction *a4 = [UIAction actionWithTitle:@"清空已选"
                                           image:[UIImage systemImageNamed:@"trash"]
                                      identifier:nil
                                         handler:^(UIAction *a) { [ws clearAll]; }];
        a4.attributes = UIMenuElementAttributesDestructive;
        [acts addObject:a4];
    }

    UIBarButtonItem *plus = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"]
                                                              style:UIBarButtonItemStylePlain
                                                             target:nil action:nil];
    plus.menu = [UIMenu menuWithChildren:acts];
    self.navigationItem.rightBarButtonItem = plus;
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)self.ids.count;
}

- (NSString *)kw_headerTextForSection:(NSInteger)s {
    if (!self.ids.count) return @"";
    return [NSString stringWithFormat:@"已选 %lu 个", (unsigned long)self.ids.count];
}

- (NSString *)kw_footerTextForSection:(NSInteger)s {
    if (!self.ids.count) return @"";
    return @"左滑一行可删除。「＋」里可以：搜索添加（多个词、多选、全选本组）、从微信会话列表选、手动输入。";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return KWGlassHeaderHeight([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    return KWGlassSectionHeader([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s {
    return KWGlassFooterHeight([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)s {
    return KWGlassSectionFooter([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    KWGlassCell(cell, tv, ip);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray<NSString *> *ids   = self.ids;
    NSArray<NSString *> *names = self.names;
    if (ip.row >= (NSInteger)ids.count) {
        return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    }
    NSString *uid = ids[ip.row];
    NSString *nm  = (ip.row < (NSInteger)names.count && names[ip.row].length) ? names[ip.row] : uid;
    BOOL isRoom = [uid hasSuffix:@"@chatroom"];
    BOOL known  = KWContactKnown(uid);
    if ([nm isEqualToString:uid] && known) {
        NSString *r = KWResolveName(uid);
        if (r.length && ![r isEqualToString:uid]) nm = r;
    }

    KWAvatarCell *cell = [[KWAvatarCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.titleText = nm;
    cell.seed = uid;
    cell.isGroup = isRoom;
    cell.subtitleText = [NSString stringWithFormat:@"%@ · %@%@",
                         uid, isRoom ? @"群聊" : @"联系人",
                         known ? @"" : @" · 联系人里查不到"];
    cell.subtitleColor = known ? [UIColor secondaryLabelColor] : KWColorWarn();
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
}

#pragma mark 删除

- (void)deleteRowAt:(NSInteger)row {
    NSMutableArray *ids   = [NSMutableArray arrayWithArray:self.ids];
    NSMutableArray *names = [NSMutableArray arrayWithArray:self.names];
    while (names.count < ids.count) [names addObject:ids[names.count]];
    if (names.count > ids.count) [names removeObjectsInRange:NSMakeRange(ids.count, names.count - ids.count)];
    if (row < 0 || row >= (NSInteger)ids.count) return;

    [ids removeObjectAtIndex:row];
    [names removeObjectAtIndex:row];
    KWSetIdsFor(self.rule, self.fieldKey, ids, names);
    [self refreshAll];
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
forRowAtIndexPath:(NSIndexPath *)ip {
    if (style == UITableViewCellEditingStyleDelete) [self deleteRowAt:ip.row];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv
        trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    __weak KWUserListVC *ws = self;
    UIContextualAction *del =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *action, UIView *src, void (^done)(BOOL)) {
        [ws deleteRowAt:ip.row];
        done(YES);
    }];
    del.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

#pragma mark 添加

- (void)openPicker {
    KWPickerVC *vc = [[KWPickerVC alloc] init];
    vc.existingIds = self.ids;
    __weak KWUserListVC *ws = self;
    vc.onPick = ^(NSArray<NSString *> *ids, NSArray<NSString *> *names) {
        [ws mergeIds:ids names:names];
    };
    [self kw_push:vc];
}

- (void)pickNative {
    if (![KWSelect available]) {
        KWAlert(self, @"当前微信版本没有原生会话选择器", @"请用“搜索添加”或“手动输入 wxid / 群 id”。");
        return;
    }
    __weak KWUserListVC *ws = self;
    [KWSelect presentFrom:self
                onlyGroup:NO
                 maxCount:200
                 selected:nil
                   onDone:^(NSArray<NSString *> *ids, NSArray<NSString *> *names) {
        KWUserListVC *s = ws;
        if (!s) return;
        [s mergeIds:ids names:names];
    }];
}

- (void)inputManual {
    __weak KWUserListVC *ws = self;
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
        KWUserListVC *s = ws;
        if (!s) return;
        NSString *v = ac.textFields.firstObject.text ?: @"";
        NSMutableArray *ids = [NSMutableArray array];
        NSMutableArray *names = [NSMutableArray array];
        for (NSString *p in [v componentsSeparatedByCharactersInSet:
                             [NSCharacterSet characterSetWithCharactersInString:@",，、;； \n\t"]]) {
            NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length && ![ids containsObject:t]) { [ids addObject:t]; [names addObject:t]; }
        }
        [s mergeIds:ids names:names];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)clearAll {
    KWSetIdsFor(self.rule, self.fieldKey, @[], @[]);
    [self refreshAll];
}

/// 追加合并：已有的保留，新的按 id 去重后接在后面
- (void)mergeIds:(NSArray *)newIds names:(NSArray *)newNames {
    if (!newIds.count) return;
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
            if (resolved.length && ![resolved isEqualToString:uid]) nm = resolved;
        }
        if (!nm.length) nm = uid;

        [ids addObject:uid];
        [names addObject:nm];
    }

    KWSetIdsFor(self.rule, self.fieldKey, ids, names);
    [self refreshAll];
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
@property (nonatomic, copy)   NSString *symbol;
@property (nonatomic, strong) UIColor  *color;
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
    KWInstallGlass(self);
    KWGlassTable(self.tableView);
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                         style:UIBarButtonItemStyleDone
                                        target:self action:@selector(save)];

    KWField *f0  = [self f:@"规则名称" key:@"name" kind:KWFieldText hint:@"方便你自己记住" symbol:@"tag.fill" color:[UIColor systemBlueColor]];
    KWField *f1  = [self f:@"关键词" key:@"keywords" kind:KWFieldLongText hint:@"多个用 | 分隔，如 你好|在吗|在不在" symbol:@"magnifyingglass" color:[UIColor systemOrangeColor]];
    KWField *f2  = [self f:@"匹配模式" key:@"searchMode" kind:KWFieldChoice choices:@[@"精确", @"模糊", @"开头", @"结尾", @"任意关键词"] symbol:@"slider.horizontal.3" color:[UIColor systemIndigoColor]];
    KWField *f3  = [self f:@"区分大小写" key:@"caseSensitive" kind:KWFieldSwitch hint:nil symbol:@"textformat.size" color:[UIColor systemTealColor]];

    KWField *f4  = [self f:@"回复内容" key:@"replyText" kind:KWFieldLongText hint:@"支持变量：[时间][年][月][日][时][分][秒][星期][网名][备注][关键词][原文]" symbol:@"bubble.left.fill" color:[UIColor systemGreenColor]];
    KWField *f5  = [self f:@"逐行回复" key:@"lineMode" kind:KWFieldSwitch hint:@"每触发一次发下一行，循环" symbol:@"list.bullet" color:[UIColor systemBlueColor]];
    KWField *f6  = [self f:@"每个用户只回一次" key:@"oncePerUser" kind:KWFieldSwitch hint:@"同一个人只回一次" symbol:@"1.circle.fill" color:[UIColor systemPurpleColor]];
    KWField *f7  = [self f:@"延时回复(秒)" key:@"delaySeconds" kind:KWFieldNumber hint:@"支持小数，如 1.5" symbol:@"hourglass" color:[UIColor systemOrangeColor]];
    KWField *f8  = [self f:@"触发间隔(秒)" key:@"cooldown" kind:KWFieldNumber hint:@"同一人两次触发的最小间隔" symbol:@"timer" color:[UIColor systemIndigoColor]];
    KWField *f9  = [self f:@"回复时@对方" key:@"atSender" kind:KWFieldSwitch hint:@"仅群聊生效" symbol:@"at.circle.fill" color:[UIColor systemTealColor]];

    KWField *f10 = [self f:@"作用范围" key:@"scope" kind:KWFieldChoice choices:@[@"全局", @"指定的人/群", @"仅私聊", @"仅群聊"] symbol:@"globe" color:[UIColor systemBlueColor]];
    KWField *f11 = [self f:@"指定对象" key:@"includeUsers" kind:KWFieldUser hint:@"可加多个：人和群都行" symbol:@"person.2.fill" color:[UIColor systemGreenColor]];
    KWField *f12 = [self f:@"排除对象" key:@"excludeUsers" kind:KWFieldUser hint:@"可加多个，命中就不回" symbol:@"person.crop.circle.badge.minus" color:[UIColor systemRedColor]];
    KWField *f13 = [self f:@"允许自己触发" key:@"allowSelf" kind:KWFieldSwitch hint:@"自己发的关键词也会回" symbol:@"person.fill.checkmark" color:[UIColor systemIndigoColor]];

    KWField *f16 = [self f:@"群内身份" key:@"adminMode" kind:KWFieldChoice choices:@[@"不限（任何人）", @"仅群主", @"群主 + 管理员"] symbol:@"crown.fill" color:[UIColor systemOrangeColor]];
    KWField *f18 = [self f:@"补充管理员" key:@"adminUsers" kind:KWFieldUser hint:@"选填。可加多个" symbol:@"person.badge.plus" color:[UIColor systemBlueColor]];
    KWField *f17 = [self f:@"管理员专属回复" key:@"adminReplyText" kind:KWFieldLongText hint:@"留空则用上面的回复内容；仅群聊生效" symbol:@"bubble.left.and.bubble.right.fill" color:[UIColor systemPurpleColor]];

    KWField *f14 = [self f:@"限时段" key:@"timeMode" kind:KWFieldSwitch hint:@"关 = 全天" symbol:@"clock.fill" color:[UIColor systemOrangeColor]];
    KWField *f15 = [self f:@"时段" key:@"timeRange" kind:KWFieldText hint:@"格式 08:00-23:59" symbol:@"calendar" color:[UIColor systemRedColor]];

    _sections = @[@[f0, f1, f2, f3],
                  @[f4, f5, f6, f7, f8, f9],
                  @[f10, f11, f12, f13],
                  @[f16, f18, f17],
                  @[f14, f15]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];      // 从对象列表页 / 编辑页返回后刷新
}

- (KWField *)f:(NSString *)t key:(NSString *)k kind:(KWFieldKind)kind hint:(NSString *)hint
        symbol:(NSString *)sym color:(UIColor *)color {
    KWField *x = [[KWField alloc] init];
    x.title = t; x.key = k; x.kind = kind; x.hint = hint; x.symbol = sym; x.color = color;
    return x;
}

- (KWField *)f:(NSString *)t key:(NSString *)k kind:(KWFieldKind)kind choices:(NSArray *)c
        symbol:(NSString *)sym color:(UIColor *)color {
    KWField *x = [self f:t key:k kind:kind hint:nil symbol:sym color:color];
    x.choices = c;
    return x;
}

#pragma mark 取值 / 赋值

- (NSString *)valueStringFor:(KWField *)f {
    if ([f.key isEqualToString:@"keywords"])       return self.rule.keywords ?: @"";
    if ([f.key isEqualToString:@"name"])           return self.rule.name ?: @"";
    if ([f.key isEqualToString:@"replyText"])      return self.rule.replyText ?: @"";
    if ([f.key isEqualToString:@"adminReplyText"]) return self.rule.adminReplyText ?: @"";
    if ([f.key isEqualToString:@"includeUsers"])   return [[self idsFor:f] componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"excludeUsers"])   return [[self idsFor:f] componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"adminUsers"])     return [[self idsFor:f] componentsJoinedByString:@","];
    if ([f.key isEqualToString:@"delaySeconds"]) {
        double d = self.rule.delaySeconds;
        return (d == floor(d)) ? [NSString stringWithFormat:@"%.0f", d]
                               : [NSString stringWithFormat:@"%.2f", d];
    }
    if ([f.key isEqualToString:@"cooldown"])       return [NSString stringWithFormat:@"%ld", (long)self.rule.cooldown];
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

- (NSString *)userSummaryFor:(KWField *)f {
    NSArray *ids = [self idsFor:f], *names = [self namesFor:f];
    if (!ids.count) return @"未选择";
    NSMutableArray<NSString *> *disp = [NSMutableArray array];
    NSUInteger n = MIN(ids.count, (NSUInteger)6);
    for (NSUInteger i = 0; i < n; i++) {
        NSString *uid = ids[i];
        if (![uid isKindOfClass:[NSString class]] || !uid.length) continue;
        NSString *nm = (i < names.count && [names[i] isKindOfClass:[NSString class]]) ? names[i] : @"";
        if (!nm.length || [nm isEqualToString:uid]) {
            NSString *r = KWResolveName(uid);
            if (r.length && ![r isEqualToString:uid]) nm = r;
        }
        [disp addObject:nm.length ? nm : uid];
    }
    NSString *joined = [disp componentsJoinedByString:@"、"];
    if (ids.count > n) joined = [joined stringByAppendingString:@"…"];
    return [NSString stringWithFormat:@"%lu 个 · %@", (unsigned long)ids.count, joined];
}

- (NSInteger)currentChoiceFor:(KWField *)f {
    if ([f.key isEqualToString:@"searchMode"]) return self.rule.searchMode;
    if ([f.key isEqualToString:@"scope"])      return self.rule.scope;
    if ([f.key isEqualToString:@"adminMode"])  return self.rule.adminMode;
    return 0;
}

- (NSString *)detailFor:(KWField *)f {
    if (f.kind == KWFieldUser) return [self userSummaryFor:f];
    if (f.kind == KWFieldChoice) {
        NSInteger idx = [self currentChoiceFor:f];
        if (idx >= 0 && idx < (NSInteger)f.choices.count) return f.choices[idx];
        return @"";
    }
    return [self valueStringFor:f];
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return (NSInteger)_sections.count; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)_sections[s].count;
}

- (NSString *)kw_headerTextForSection:(NSInteger)s {
    NSArray *t = @[@"基本信息", @"回复行为", @"生效范围", @"群管理员", @"时间"];
    return (s < (NSInteger)t.count) ? t[s] : @"";
}

- (NSString *)kw_footerTextForSection:(NSInteger)s {
    if (s == 0) return @"关键词多个用 | 分隔；匹配模式决定怎么比对（任意关键词 = 收到文本就回）。";
    if (s == 1) return @"回复内容支持变量：[时间][年][月][日][时][分][秒][星期][网名][备注][关键词][原文]";
    if (s == 2) return @"指定对象 / 排除对象都可以加多个，点进去用列表管理：右上角 ＋ 有搜索添加（可搜多个词、多选、全选本组）、从微信会话列表选、手动输入。\n写人 = 对他/她的私聊和他的群消息生效；写群（@chatroom 结尾）= 只对那个群生效。";
    if (s == 3) return @"作用范围选“指定的人/群”，把群加进“指定对象”，身份选“群主 + 管理员”，这些群就只回群主和管理员。\n身份取自群资料；读不到群资料时会跳过该群，这时在“补充管理员”里手动加人即可。";
    return @"";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return KWGlassHeaderHeight([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    return KWGlassSectionHeader([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s {
    return KWGlassFooterHeight([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)s {
    return KWGlassSectionFooter([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    KWGlassCell(cell, tv, ip);
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    KWField *f = _sections[ip.section][ip.row];
    if (f.kind == KWFieldSwitch) return [KWValueCell heightWithSubtitle:f.hint.length > 0];
    if (f.kind == KWFieldUser)   return [KWValueCell heightWithSubtitle:[self idsFor:f].count > 0];
    return [KWValueCell heightWithSubtitle:NO];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    KWField *f = _sections[ip.section][ip.row];

    KWValueCell *cell = [[KWValueCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.iconSymbol = f.symbol;
    cell.iconColor = f.color;
    cell.titleText = f.title;

    if (f.kind == KWFieldSwitch) {
        if (f.hint.length) cell.subtitleText = f.hint;
        UISwitch *sw = KWMakeSwitch([self switchValueFor:f], self, @selector(switchChanged:), ip.section * 1000 + ip.row);
        [cell attachSwitch:sw];
    } else if (f.kind == KWFieldUser) {
        NSArray *ids = [self idsFor:f];
        if (ids.count) cell.subtitleText = [self detailFor:f];
        else cell.valueText = @"未选择";
        cell.showChevron = YES;
    } else if (f.kind == KWFieldChoice) {
        cell.valueText = [self detailFor:f];
        cell.showChevron = YES;
    } else {
        NSString *v = [self valueStringFor:f];
        v = [v stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "];
        cell.valueText = v.length ? v : @"未设置";
        cell.showChevron = YES;
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    NSInteger s = sw.tag / 1000, r = sw.tag % 1000;
    if (s < 0 || s >= (NSInteger)_sections.count || r >= (NSInteger)_sections[s].count) return;
    KWField *f = _sections[s][r];
    if ([f.key isEqualToString:@"caseSensitive"]) self.rule.caseSensitive = sw.on;
    if ([f.key isEqualToString:@"lineMode"])      self.rule.lineMode = sw.on;
    if ([f.key isEqualToString:@"oncePerUser"])   self.rule.oncePerUser = sw.on;
    if ([f.key isEqualToString:@"atSender"])      self.rule.atSender = sw.on;
    if ([f.key isEqualToString:@"allowSelf"])     self.rule.allowSelf = sw.on;
    if ([f.key isEqualToString:@"timeMode"])      self.rule.timeMode = sw.on ? 1 : 0;
}

- (void)applyChoiceIndex:(NSInteger)i forField:(KWField *)f {
    if ([f.key isEqualToString:@"searchMode"]) self.rule.searchMode = i;
    if ([f.key isEqualToString:@"scope"])      self.rule.scope = i;
    if ([f.key isEqualToString:@"adminMode"])  self.rule.adminMode = i;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    KWField *f = _sections[ip.section][ip.row];
    if (f.kind == KWFieldSwitch) return;

    // 指定/排除对象、补充管理员：进列表页（搜索多个词 / 多选 / 追加）
    if (f.kind == KWFieldUser) {
        KWUserListVC *vc = [[KWUserListVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
        vc.rule = self.rule;
        vc.fieldKey = f.key;
        [self kw_push:vc];
        return;
    }

    if (f.kind == KWFieldChoice) {
        NSInteger cur = [self currentChoiceFor:f];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:f.title
                                                                    message:nil
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSInteger i = 0; i < (NSInteger)f.choices.count; i++) {
            NSString *name = f.choices[i];
            NSString *title = (i == cur) ? [NSString stringWithFormat:@"✓ %@", name] : name;
            [ac addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
                [self applyChoiceIndex:i forField:f];
                [self.tableView reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = tv;
        ac.popoverPresentationController.sourceRect = [tv rectForRowAtIndexPath:ip];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    // 长文本：多行编辑页（关键词 / 回复内容 / 管理员专属回复）
    if (f.kind == KWFieldLongText) {
        KWTextEditorVC *vc = [[KWTextEditorVC alloc] init];
        vc.fieldTitle = f.title;
        vc.hint = f.hint;
        vc.initialText = [self valueStringFor:f];
        __weak KWEditVC *ws = self;
        vc.onChange = ^(NSString *text) {
            KWEditVC *s = ws;
            if (!s) return;
            [s applyValue:text forField:f];
        };
        [self kw_push:vc];
        return;
    }

    // 单行文本 / 数字
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:f.title
                                                                message:f.hint
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [self valueStringFor:f];
        tf.placeholder = f.hint;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        if ([f.key isEqualToString:@"delaySeconds"] || [f.key isEqualToString:@"cooldown"]) {
            tf.keyboardType = UIKeyboardTypeDecimalPad;
        }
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
    if ([f.key isEqualToString:@"name"])           self.rule.name = v;
    if ([f.key isEqualToString:@"keywords"])       self.rule.keywords = v;
    if ([f.key isEqualToString:@"replyText"])      self.rule.replyText = v;
    if ([f.key isEqualToString:@"adminReplyText"]) self.rule.adminReplyText = v;
    if ([f.key isEqualToString:@"delaySeconds"])   self.rule.delaySeconds = [v doubleValue];
    if ([f.key isEqualToString:@"cooldown"])       self.rule.cooldown = [v integerValue];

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
        KWAlert(self, @"关键词不能为空", @"请先填写关键词，或把匹配模式改成“任意关键词”。");
        return;
    }
    // 循环回复防护
    if (self.rule.replyText.length && [self.rule.replyText containsString:@"[关键词]"]) {
        BOOL kwInReply = NO;
        for (NSString *kw in [self.rule keywordList]) {
            if (kw.length && [self.rule.replyText containsString:kw]) { kwInReply = YES; break; }
        }
        if (kwInReply) {
            KWAlert(self, @"容易造成循环回复",
                    @"回复内容里出现了关键词本身，开启“允许自己触发”时会自我循环。请调整。");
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

#pragma mark - 列表页

@implementation KWSettingVC {
    NSArray<KWRule *> *_rules;
}

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"关键词回复";
    KWInstallGlass(self);
    KWGlassTable(self.tableView);
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(addRule)];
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
    if (s == 0) return 5;
    return _rules.count ? (NSInteger)_rules.count : 1;
}

- (NSString *)kw_headerTextForSection:(NSInteger)s {
    return s == 0 ? @"全局" : @"规则";
}

- (NSString *)kw_footerTextForSection:(NSInteger)s {
    if (s == 0) return @"规则默认只回 5 分钟内的消息，并且自己发消息也会触发（方便测试）。";
    return @"点一条规则进编辑；左滑删除；开关单独控制每条规则。发消息后进「诊断与日志」看谁发了什么、为什么回/没回。";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return KWGlassHeaderHeight([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    return KWGlassSectionHeader([self kw_headerTextForSection:s], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s {
    return KWGlassFooterHeight([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)s {
    return KWGlassSectionFooter([self kw_footerTextForSection:s], tv.bounds.size.width);
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    KWGlassCell(cell, tv, ip);
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        if (ip.row == 1) return [KWValueCell heightWithSubtitle:YES];   // 忽略消息时间限制（带副标题）
        if (ip.row == 2) return [KWValueCell heightWithSubtitle:YES];   // 后台常驻（带副标题）
        if (ip.row == 4) return [KWValueCell heightWithSubtitle:YES];   // 诊断与日志（带副标题）
        return [KWValueCell heightWithSubtitle:NO];
    }
    if (_rules.count && ip.row < (NSInteger)_rules.count) {
        KWRule *r = _rules[ip.row];
        return [KWAvatarCell heightForSubtitle:[r displaySubtitle]
                                    tableWidth:tv.bounds.size.width
                                  hasAccessory:YES];
    }
    return [KWValueCell heightWithSubtitle:NO];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        KWValueCell *cell = [[KWValueCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        if (ip.row == 0) {
            cell.iconSymbol = @"bolt.fill";
            cell.iconColor = [UIColor systemGreenColor];
            cell.titleText = @"启用关键词回复";
            [cell attachSwitch:KWMakeSwitch([KWStore shared].globalEnable, self, @selector(toggleGlobal:), 0)];
        } else if (ip.row == 1) {
            cell.iconSymbol = @"clock.fill";
            cell.iconColor = [UIColor systemOrangeColor];
            cell.titleText = @"忽略消息时间限制";
            cell.subtitleText = @"关时只回 5 分钟内收到的消息";
            [cell attachSwitch:KWMakeSwitch([KWStore shared].timeoutEnable, self, @selector(toggleTimeout:), 1)];
        } else if (ip.row == 2) {
            cell.iconSymbol = @"infinity";
            cell.iconColor = [UIColor systemTealColor];
            cell.titleText = @"后台常驻";
            cell.subtitleText = @"退到后台也继续监听并回复（耗电略增）";
            [cell attachSwitch:KWMakeSwitch([KWStore shared].keepAlive, self, @selector(toggleKeepAlive:), 2)];
        } else if (ip.row == 3) {
            cell.iconSymbol = @"arrow.triangle.branch";
            cell.iconColor = [UIColor systemIndigoColor];
            cell.titleText = @"规则命中模式";
            cell.valueText = [KWStore shared].hitAll ? @"全部命中都回" : @"只回第一条";
            cell.showChevron = YES;
        } else {
            cell.iconSymbol = @"waveform.path.ecg";
            cell.iconColor = [UIColor systemRedColor];
            cell.titleText = @"诊断与日志";
            cell.subtitleText = @"谁发了什么、回没回、为什么";
            cell.showChevron = YES;
        }
        return cell;
    }

    if (!_rules.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"还没有规则 —— 点这里或右上角 ＋ 新建";
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        return cell;
    }

    KWRule *r = _rules[ip.row];
    KWAvatarCell *cell = [[KWAvatarCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.titleText = r.name.length ? r.name : @"未命名规则";
    cell.titleColor = r.enabled ? nil : [UIColor secondaryLabelColor];
    cell.avatarText = r.name.length ? r.name : @"规";
    cell.seed = r.ruleId.length ? r.ruleId : r.name;
    cell.isGroup = NO;
    cell.subtitleText = [r displaySubtitle];
    cell.allowsTwoLineSubtitle = YES;          // 副标题长：先缩字号，仍放不下换两行
    [cell attachSwitch:KWMakeSwitch(r.enabled, self, @selector(toggleRule:), ip.row)];
    return cell;
}

- (void)toggleGlobal:(UISwitch *)sw  { [KWStore shared].globalEnable  = sw.on; }
- (void)toggleTimeout:(UISwitch *)sw { [KWStore shared].timeoutEnable = sw.on; }

- (void)toggleKeepAlive:(UISwitch *)sw {
    [KWStore shared].keepAlive = sw.on;
    KWKeepAliveSetEnabled(sw.on);
}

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

    if (ip.section == 0) {
        if (ip.row == 4) {
            KWLogVC *vc = [[KWLogVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
            [self kw_push:vc];
            return;
        }
        if (ip.row == 3) {
            BOOL cur = [KWStore shared].hitAll;
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"规则命中模式"
                                                                        message:@"一条消息同时命中多条规则时"
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
            NSArray *opts = @[@"只回第一条", @"全部命中都回"];
            for (NSInteger i = 0; i < 2; i++) {
                BOOL isCur = (i == 1) == cur;
                NSString *t = isCur ? [NSString stringWithFormat:@"✓ %@", opts[i]] : opts[i];
                [ac addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *a) {
                    [KWStore shared].hitAll = (i == 1);
                    [self.tableView reloadData];
                }]];
            }
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            ac.popoverPresentationController.sourceView = tv;
            ac.popoverPresentationController.sourceRect = [tv rectForRowAtIndexPath:ip];
            [self presentViewController:ac animated:YES completion:nil];
        }
        return;
    }

    if (!_rules.count) {
        [self addRule];
        return;
    }
    [self editRuleAtIndex:ip.row];
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 1) return;
    if (ip.row >= (NSInteger)_rules.count) return;
    [[KWStore shared] removeRuleAtIndex:ip.row];
    _rules = [[KWStore shared] rules];
    [self.tableView reloadData];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv
        trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || ip.row >= (NSInteger)_rules.count) return nil;
    __weak KWSettingVC *ws = self;
    UIContextualAction *del =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *action, UIView *src, void (^done)(BOOL)) {
        KWSettingVC *s = ws;
        if (!s) { done(NO); return; }
        [[KWStore shared] removeRuleAtIndex:ip.row];
        s->_rules = [[KWStore shared] rules];
        [s.tableView reloadData];
        done(YES);
    }];
    del.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

- (void)warnSaveFailed {
    KWAlert(self, @"规则没能写入磁盘",
            @"这次修改只在微信本次运行内有效，重启后会丢失。\n通常是偏好域被系统拒绝，Console 里搜 [KWReply] 可以看到具体原因。");
}

- (void)addRule {
    KWEditVC *vc = [[KWEditVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    vc.isNew = YES;
    vc.rule = [[KWRule alloc] init];
    __weak KWSettingVC *ws = self;
    vc.onSave = ^(KWRule *r) {
        KWSettingVC *s = ws;
        if (!s) return;
        [[KWStore shared] addRule:r];
        s->_rules = [[KWStore shared] rules];
        [s.tableView reloadData];
        if (![KWStore shared].lastSaveOK) [s warnSaveFailed];
    };
    [self kw_push:vc];
}

- (void)editRuleAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_rules.count) return;
    KWRule *r = _rules[index];
    KWEditVC *vc = [[KWEditVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    vc.isNew = NO;
    vc.rule = r;
    __weak KWSettingVC *ws = self;
    vc.onSave = ^(KWRule *nr) {
        KWSettingVC *s = ws;
        if (!s) return;
        [[KWStore shared] replaceRuleAtIndex:(NSUInteger)index with:nr];
        s->_rules = [[KWStore shared] rules];
        [s.tableView reloadData];
        if (![KWStore shared].lastSaveOK) [s warnSaveFailed];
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
