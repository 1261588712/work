//
//  KWPicker.m
//  1.7.0：搜索添加（多个关键词同时搜 + 多选 + 分组全选）
//
//  搜索框里可以一次输入多个词（空格 / 逗号 / 顿号分隔）：
//    · 每个词单独作为一组结果，组标题写清「“词” · N 个匹配」
//    · 同一个对象只出现在第一个命中的词下面
//    · 组标题右边有「全选本组」，右上角「全选」覆盖全部结果
//  行尾：空心圆 → 可勾；绿勾 → 已选；「已添加」标签 → 已在对象列表里，不可再选。
//  底部固定栏显示已选数量 + 「添加 N 个」。
//

#import "KWPicker.h"
#import "KWContactSource.h"
#import "KWUI.h"
#import "KWSelect.h"

@interface KWPickerVC () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end

@implementation KWPickerVC {
    NSArray<KWContactItem *> *_all;
    NSArray<NSString *> *_terms;
    NSArray<NSArray<KWContactItem *> *> *_sections;
    NSArray<NSString *> *_sectionTitles;

    NSMutableSet<NSString *> *_selected;
    NSMutableDictionary<NSString *, NSString *> *_selectedNames;
    NSSet<NSString *> *_existing;

    UIView        *_header;
    UIView        *_searchBox;
    UIImageView   *_magnifier;
    UITextField   *_field;
    UILabel       *_countLbl;
    UITableView   *_table;
    UIView        *_bottomBar;
    UILabel       *_selLbl;
    UIButton      *_addBtn;
    UIBarButtonItem *_selAllItem;
    UIStackView   *_emptyStack;
    KWGlassBox    *_emptyCard;
    NSMutableArray<UIButton *> *_groupBtns;
    CGFloat        _kbHeight;
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"搜索添加";
    KWInstallGlass(self);
    self.extendedLayoutIncludesOpaqueBars = NO;

    _selected = [NSMutableSet set];
    _selectedNames = [NSMutableDictionary dictionary];
    _existing = [NSSet setWithArray:self.existingIds ?: @[]];
    _groupBtns = [NSMutableArray array];
    _sections = @[];
    _sectionTitles = @[];

    [self buildHeader];
    [self buildTable];
    [self buildBottomBar];
    [self buildEmptyState];

    _selAllItem = [[UIBarButtonItem alloc] initWithTitle:@"全选"
                                                  style:UIBarButtonItemStylePlain
                                                 target:self action:@selector(toggleSelectAll)];
    self.navigationItem.rightBarButtonItem = _selAllItem;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardChanged:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];

    [self rebuildResults];
}

- (void)keyboardChanged:(NSNotification *)note {
    CGRect kf = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:kf fromView:nil];
    CGFloat overlap = self.view.bounds.size.height - local.origin.y;
    _kbHeight = MAX(0, overlap);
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

    CGRect b = self.view.bounds;
    CGFloat W = b.size.width, H = b.size.height;
    CGFloat topInset = KWContentTop(self);          // 状态栏 + 导航栏（微信自绘导航栏也兜住）
    CGFloat safeBottom = KWContentBottom(self);

    CGFloat headerH = 100;
    _header.frame = CGRectMake(0, topInset, W, headerH);

    CGFloat boxH = 44;
    _searchBox.frame = CGRectMake(14, 6, W - 28, boxH);
    _magnifier.frame = CGRectMake(14, (boxH - 17) / 2.0, 17, 17);
    _field.frame = CGRectMake(40, 0, W - 28 - 40 - 30, boxH);
    _countLbl.frame = CGRectMake(22, 56, W - 44, 18);

    CGFloat barH = 54 + safeBottom;
    CGFloat barY = H - barH - _kbHeight;
    _bottomBar.frame = CGRectMake(0, barY, W, barH);
    CGFloat tableBottom = _bottomBar.hidden ? H : barY;
    CGFloat tableY = topInset + headerH;
    _table.frame = CGRectMake(0, tableY, W, MAX(0, tableBottom - tableY));

    _selLbl.frame = CGRectMake(22, 0, W - 22 - 118 - 52, 54);
    _addBtn.frame = CGRectMake(W - 16 - 108, (54 - 38) / 2.0, 108, 38);
}

#pragma mark - 搭界面

- (void)buildHeader {
    _header = [[UIView alloc] init];
    _header.backgroundColor = [UIColor clearColor];

    KWGlassBox *box = [[KWGlassBox alloc] init];
    box.glassRadius = 22;
    box.strongGlass = YES;
    box.glassShadow = YES;
    _searchBox = box;
    [_header addSubview:_searchBox];

    _magnifier = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
    _magnifier.tintColor = [UIColor secondaryLabelColor];
    _magnifier.contentMode = UIViewContentModeScaleAspectFit;
    [_searchBox addSubview:_magnifier];

    _field = [[UITextField alloc] init];
    _field.font = [UIFont systemFontOfSize:16];
    _field.textColor = [UIColor labelColor];
    _field.tintColor = KWColorAccent();
    _field.returnKeyType = UIReturnKeySearch;
    _field.autocorrectionType = UITextAutocorrectionTypeNo;
    _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _field.clearButtonMode = UITextFieldViewModeWhileEditing;
    _field.attributedPlaceholder = [[NSAttributedString alloc]
        initWithString:@"名字 / wxid，多个词用空格隔开"
            attributes:@{NSForegroundColorAttributeName: [UIColor placeholderTextColor],
                         NSFontAttributeName: [UIFont systemFontOfSize:15]}];
    _field.delegate = self;
    [_field addTarget:self action:@selector(fieldChanged) forControlEvents:UIControlEventEditingChanged];
    [_searchBox addSubview:_field];

    _countLbl = [[UILabel alloc] init];
    _countLbl.font = [UIFont systemFontOfSize:12];
    _countLbl.textColor = [UIColor secondaryLabelColor];
    _countLbl.textAlignment = NSTextAlignmentLeft;
    [_header addSubview:_countLbl];

    [self.view addSubview:_header];
}

- (void)buildTable {
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = [KWAvatarCell height];
    _table.tableFooterView = [[UIView alloc] init];
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    KWGlassTable(_table);
    [self.view addSubview:_table];
}

- (void)buildBottomBar {
    _bottomBar = [[UIView alloc] init];
    _bottomBar.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_bottomBar];

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:
                                [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    blur.frame = _bottomBar.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blur.userInteractionEnabled = NO;
    [_bottomBar addSubview:blur];

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 400, 1.0 / UIScreen.mainScreen.scale)];
    line.backgroundColor = [UIColor separatorColor];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_bottomBar addSubview:line];

    _selLbl = [[UILabel alloc] init];
    _selLbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    _selLbl.textColor = [UIColor secondaryLabelColor];
    _selLbl.text = @"已选 0 个";
    [_bottomBar addSubview:_selLbl];

    _addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _addBtn.backgroundColor = KWColorAccent();
    [_addBtn setTitle:@"添加" forState:UIControlStateNormal];
    [_addBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_addBtn setTitleColor:[[UIColor whiteColor] colorWithAlphaComponent:0.85] forState:UIControlStateDisabled];
    _addBtn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _addBtn.layer.cornerRadius = 19;
    _addBtn.layer.shadowColor = [UIColor blackColor].CGColor;
    _addBtn.layer.shadowOpacity = 0.16;
    _addBtn.layer.shadowRadius = 8;
    _addBtn.layer.shadowOffset = CGSizeMake(0, 4);
    _addBtn.enabled = NO;
    _addBtn.alpha = 0.35;
    [_addBtn addTarget:self action:@selector(confirmTapped) forControlEvents:UIControlEventTouchUpInside];
    [_bottomBar addSubview:_addBtn];
}

- (void)buildEmptyState {
    KWGlassBox *card = [[KWGlassBox alloc] init];
    card.glassRadius = 26;
    card.strongGlass = YES;
    card.glassShadow = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.hidden = YES;
    _emptyCard = card;
    [self.view addSubview:card];

    UIImageView *icon = [[UIImageView alloc] initWithImage:
                          [UIImage systemImageNamed:@"person.crop.circle.badge.questionmark"]
                                        ?: [UIImage systemImageNamed:@"person.2.fill"]];
    icon.tintColor = [UIColor tertiaryLabelColor];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:48].active = YES;
    [icon.heightAnchor constraintEqualToConstant:48].active = YES;

    UILabel *title = [[UILabel alloc] init];
    title.text = @"读不到联系人列表";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    title.textColor = [UIColor labelColor];
    title.textAlignment = NSTextAlignmentCenter;

    UILabel *sub = [[UILabel alloc] init];
    sub.font = [UIFont systemFontOfSize:12.5];
    sub.textColor = [UIColor secondaryLabelColor];
    sub.numberOfLines = 0;
    sub.textAlignment = NSTextAlignmentCenter;
    sub.translatesAutoresizingMaskIntoConstraints = NO;
    [sub.widthAnchor constraintEqualToConstant:232].active = YES;
    NSString *sum = [KWContactSource sourceSummary];
    sub.text = [NSString stringWithFormat:@"这个微信版本没有返回联系人或会话列表。\n%@\n可以先用下面的方式添加。", sum.length ? sum : @""];

    UIButton *native = [UIButton buttonWithType:UIButtonTypeSystem];
    native.backgroundColor = KWColorAccent();
    [native setTitle:@"用微信原生会话选择器" forState:UIControlStateNormal];
    [native setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    native.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    native.layer.cornerRadius = 19;
    [native addTarget:self action:@selector(nativePick) forControlEvents:UIControlEventTouchUpInside];
    [native.widthAnchor constraintEqualToConstant:232].active = YES;
    [native.heightAnchor constraintEqualToConstant:40].active = YES;

    UIButton *manual = [UIButton buttonWithType:UIButtonTypeSystem];
    manual.backgroundColor = [KWColorAccent() colorWithAlphaComponent:0.14];
    [manual setTitle:@"手动输入 wxid / 群 id" forState:UIControlStateNormal];
    [manual setTitleColor:KWColorAccent() forState:UIControlStateNormal];
    manual.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    manual.layer.cornerRadius = 19;
    [manual addTarget:self action:@selector(manualInput) forControlEvents:UIControlEventTouchUpInside];
    [manual.widthAnchor constraintEqualToConstant:232].active = YES;
    [manual.heightAnchor constraintEqualToConstant:40].active = YES;

    _emptyStack = [[UIStackView alloc] initWithArrangedSubviews:@[icon, title, sub, native, manual]];
    _emptyStack.axis = UILayoutConstraintAxisVertical;
    _emptyStack.alignment = UIStackViewAlignmentCenter;
    _emptyStack.spacing = 10;
    [_emptyStack setCustomSpacing:4 afterView:icon];
    [_emptyStack setCustomSpacing:16 afterView:sub];
    _emptyStack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:_emptyStack];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerYAnchor constant:-10],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:26],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-26],
        [_emptyStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:22],
        [_emptyStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-22],
        [_emptyStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:22],
        [_emptyStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-22],
    ]];
}

#pragma mark - 搜索与分组

- (void)fieldChanged {
    [self rebuildResults];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    return YES;
}

- (void)rebuildResults {
    _all = [KWContactSource items];

    if (!_all.count) {
        _terms = @[];
        _sections = @[];
        _sectionTitles = @[];
        _table.hidden = YES;
        _bottomBar.hidden = YES;
        _emptyCard.hidden = NO;
        _selAllItem.enabled = NO;
        [_table reloadData];
        [self updateUI];
        [self.view setNeedsLayout];
        return;
    }

    _emptyCard.hidden = YES;
    _table.hidden = NO;
    _bottomBar.hidden = NO;

    NSString *raw = _field.text ?: @"";
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@" \t\n,，;；、"];
    NSMutableArray<NSString *> *terms = [NSMutableArray array];
    for (NSString *p in [raw componentsSeparatedByCharactersInSet:sep]) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!t.length) continue;
        if (![terms containsObject:t]) [terms addObject:t];
    }
    _terms = terms;

    if (!terms.count) {
        _sections = @[_all];
        _sectionTitles = @[[NSString stringWithFormat:@"全部 · %lu 个", (unsigned long)_all.count]];
    } else {
        NSMutableArray *secs = [NSMutableArray array];
        NSMutableArray *titles = [NSMutableArray array];
        NSMutableSet *used = [NSMutableSet set];
        for (NSString *t in terms) {
            NSMutableArray *hit = [NSMutableArray array];
            for (KWContactItem *it in _all) {
                if ([used containsObject:it.wxid]) continue;
                if ([it matchesTerm:t]) [hit addObject:it];
            }
            for (KWContactItem *it in hit) [used addObject:it.wxid];
            [secs addObject:hit];
            if (hit.count) {
                [titles addObject:[NSString stringWithFormat:@"“%@” · %lu 个匹配", t, (unsigned long)hit.count]];
            } else {
                [titles addObject:[NSString stringWithFormat:@"“%@” · 没有匹配", t]];
            }
        }
        _sections = secs;
        _sectionTitles = titles;
    }

    [_groupBtns removeAllObjects];
    [_table reloadData];
    if (_table.numberOfSections > 0) [_table setContentOffset:CGPointZero animated:NO];
    [self updateUI];
    [self.view setNeedsLayout];
}

#pragma mark - 选中状态

- (BOOL)isSelectable:(KWContactItem *)it {
    return it && ![_existing containsObject:it.wxid];
}

- (void)setItem:(KWContactItem *)it selected:(BOOL)on {
    if (![self isSelectable:it]) return;
    if (on) {
        [_selected addObject:it.wxid];
        _selectedNames[it.wxid] = it.name.length ? it.name : it.wxid;
    } else {
        [_selected removeObject:it.wxid];
        [_selectedNames removeObjectForKey:it.wxid];
    }
}

- (void)configureTickForCell:(KWAvatarCell *)cell item:(KWContactItem *)it {
    if ([_existing containsObject:it.wxid]) {
        cell.tick = KWTickAdded;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([_selected containsObject:it.wxid]) {
        cell.tick = KWTickOn;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else {
        cell.tick = KWTickCircle;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
}

/// 只刷新可见行的勾，不整表 reload（保持滚动位置，输入时不闪）
- (void)refreshVisibleTicks {
    for (NSIndexPath *ip in [_table indexPathsForVisibleRows]) {
        if (ip.section < 0 || ip.section >= (NSInteger)_sections.count) continue;
        NSArray<KWContactItem *> *sec = _sections[ip.section];
        if (ip.row < 0 || ip.row >= (NSInteger)sec.count) continue;
        UITableViewCell *c = [_table cellForRowAtIndexPath:ip];
        if ([c isKindOfClass:[KWAvatarCell class]]) {
            [self configureTickForCell:(KWAvatarCell *)c item:sec[ip.row]];
        }
    }
}

/// 当前所有分组里（去重后）可勾选的项
- (NSArray<KWContactItem *> *)selectableItems {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray<KWContactItem *> *sec in _sections) {
        for (KWContactItem *it in sec) {
            if ([seen containsObject:it.wxid]) continue;
            [seen addObject:it.wxid];
            if ([self isSelectable:it]) [out addObject:it];
        }
    }
    return out;
}

- (NSInteger)matchCount {
    NSInteger n = 0;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray<KWContactItem *> *sec in _sections) {
        for (KWContactItem *it in sec) {
            if ([seen containsObject:it.wxid]) continue;
            [seen addObject:it.wxid];
            n++;
        }
    }
    return n;
}

- (void)updateUI {
    NSUInteger selN = _selected.count;
    _selLbl.text = [NSString stringWithFormat:@"已选 %lu 个", (unsigned long)selN];
    _selLbl.textColor = selN ? KWColorAccent() : [UIColor secondaryLabelColor];

    [_addBtn setTitle:(selN ? [NSString stringWithFormat:@"添加 %lu 个", (unsigned long)selN] : @"添加")
             forState:UIControlStateNormal];
    _addBtn.enabled = (selN > 0);
    _addBtn.alpha = (selN > 0) ? 1.0 : 0.35;

    if (!_all.count) {
        _countLbl.text = @"";
    } else if (_terms.count) {
        _countLbl.text = [NSString stringWithFormat:@"共 %lu 个 · 命中 %ld 个 · 已选 %lu 个",
                          (unsigned long)_all.count, (long)[self matchCount], (unsigned long)selN];
    } else {
        _countLbl.text = [NSString stringWithFormat:@"共 %lu 个 · 已选 %lu 个",
                          (unsigned long)_all.count, (unsigned long)selN];
    }

    NSArray<KWContactItem *> *can = [self selectableItems];
    BOOL allOn = can.count > 0;
    for (KWContactItem *it in can) {
        if (![_selected containsObject:it.wxid]) { allOn = NO; break; }
    }
    _selAllItem.enabled = (can.count > 0);
    _selAllItem.title = (!can.count) ? @"全选" : (allOn ? @"取消全选" : @"全选");

    for (UIButton *b in _groupBtns) {
        NSInteger s = b.tag;
        if (s < 0 || s >= (NSInteger)_sections.count) continue;
        NSArray<KWContactItem *> *sec = _sections[s];
        BOOL any = NO, on = YES;
        for (KWContactItem *it in sec) {
            if (![self isSelectable:it]) continue;
            any = YES;
            if (![_selected containsObject:it.wxid]) { on = NO; break; }
        }
        NSString *t = !any ? @"全选本组" : (on ? @"取消本组" : @"全选本组");
        [b setTitle:t forState:UIControlStateNormal];
        b.enabled = any;
        b.alpha = any ? 1.0 : 0.35;
    }
}

#pragma mark - 动作

- (void)toggleSelectAll {
    NSArray<KWContactItem *> *can = [self selectableItems];
    if (!can.count) return;
    BOOL allOn = YES;
    for (KWContactItem *it in can) {
        if (![_selected containsObject:it.wxid]) { allOn = NO; break; }
    }
    for (KWContactItem *it in can) [self setItem:it selected:!allOn];
    [self refreshVisibleTicks];
    [self updateUI];
}

- (void)groupSelectTapped:(UIButton *)b {
    NSInteger s = b.tag;
    if (s < 0 || s >= (NSInteger)_sections.count) return;
    NSArray<KWContactItem *> *sec = _sections[s];
    BOOL any = NO, allOn = YES;
    for (KWContactItem *it in sec) {
        if (![self isSelectable:it]) continue;
        any = YES;
        if (![_selected containsObject:it.wxid]) { allOn = NO; break; }
    }
    if (!any) return;
    for (KWContactItem *it in sec) [self setItem:it selected:!allOn];
    [self refreshVisibleTicks];
    [self updateUI];
}

- (void)confirmTapped {
    if (!_selected.count) return;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray<KWContactItem *> *sec in _sections) {
        for (KWContactItem *it in sec) {
            if ([seen containsObject:it.wxid]) continue;
            [seen addObject:it.wxid];
            if ([_selected containsObject:it.wxid]) {
                [ids addObject:it.wxid];
                [names addObject:_selectedNames[it.wxid] ?: (it.name ?: it.wxid)];
            }
        }
    }
    if (!ids.count) return;
    [self finishWithIds:ids names:names];
}

- (void)finishWithIds:(NSArray<NSString *> *)ids names:(NSArray<NSString *> *)names {
    KWPickDone cb = self.onPick;
    self.onPick = nil;
    if (cb) cb(ids ?: @[], names ?: @[]);
    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - 空态兜底

- (void)manualInput {
    __weak KWPickerVC *ws = self;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"手动输入"
                                                                message:@"多个 wxid / 群 id 用逗号、空格或换行分开。群 id 以 @chatroom 结尾。"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"wxid_xxx, 12345678@chatroom";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *v = ac.textFields.firstObject.text ?: @"";
        NSMutableArray *ids = [NSMutableArray array], *names = [NSMutableArray array];
        for (NSString *p in [v componentsSeparatedByCharactersInSet:
                             [NSCharacterSet characterSetWithCharactersInString:@",，、;； \n\t"]]) {
            NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (!t.length || [ids containsObject:t]) continue;
            [ids addObject:t];
            [names addObject:t];
        }
        if (ids.count) [ws finishWithIds:ids names:names];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)nativePick {
    if (![KWSelect available]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"当前微信版本没有原生会话选择器"
                                                                    message:@"请用“手动输入 wxid / 群 id”。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    __weak KWPickerVC *ws = self;
    [KWSelect presentFrom:self onlyGroup:NO maxCount:200 selected:nil
                   onDone:^(NSArray<NSString *> *ids, NSArray<NSString *> *names) {
        if (!ids.count) return;
        [ws finishWithIds:ids names:names];
    }];
}

#pragma mark - 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s < 0 || s >= (NSInteger)_sections.count) return 0;
    NSArray *sec = _sections[s];
    return sec.count ? (NSInteger)sec.count : 1;
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    return 36;
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 36)];
    v.backgroundColor = [UIColor clearColor];

    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(24, 10, tv.bounds.size.width - 136, 20)];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    l.textColor = [UIColor secondaryLabelColor];
    l.text = (s >= 0 && s < (NSInteger)_sectionTitles.count) ? _sectionTitles[s] : @"";
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [v addSubview:l];

    // 「全选本组」只在按词分组时出现；空查询（全部）用右上角全选就够
    if (_terms.count && s >= 0 && s < (NSInteger)_sections.count) {
        BOOL any = NO;
        for (KWContactItem *it in _sections[s]) {
            if ([self isSelectable:it]) { any = YES; break; }
        }
        if (any) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.tag = s;
            b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
            [b setTitleColor:KWColorAccent() forState:UIControlStateNormal];
            [b setTitle:@"全选本组" forState:UIControlStateNormal];
            b.frame = CGRectMake(tv.bounds.size.width - 24 - 96, 7, 96, 26);
            b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
            [b addTarget:self action:@selector(groupSelectTapped:) forControlEvents:UIControlEventTouchUpInside];
            [v addSubview:b];
            [_groupBtns addObject:b];
        }
    }
    return v;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section < 0 || ip.section >= (NSInteger)_sections.count) {
        return [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    }
    NSArray<KWContactItem *> *sec = _sections[ip.section];

    if (!sec.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"没有匹配的对象";
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    KWContactItem *it = sec[ip.row];
    KWAvatarCell *cell = [[KWAvatarCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.titleText = it.name.length ? it.name : it.wxid;
    cell.seed = it.wxid;
    cell.avatarText = nil;
    cell.isGroup = it.isGroup;
    cell.subtitleColor = [UIColor secondaryLabelColor];
    cell.subtitleText = [NSString stringWithFormat:@"%@ · %@", it.wxid, it.isGroup ? @"群聊" : @"联系人"];
    [self configureTickForCell:cell item:it];
    return cell;
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    KWGlassCell(cell, tv, ip);
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section < 0 || ip.section >= (NSInteger)_sections.count) return;
    NSArray<KWContactItem *> *sec = _sections[ip.section];
    if (ip.row < 0 || ip.row >= (NSInteger)sec.count) return;

    KWContactItem *it = sec[ip.row];
    if (![self isSelectable:it]) return;

    [self setItem:it selected:![_selected containsObject:it.wxid]];
    UITableViewCell *c = [tv cellForRowAtIndexPath:ip];
    if ([c isKindOfClass:[KWAvatarCell class]]) [self configureTickForCell:(KWAvatarCell *)c item:it];
    [self updateUI];
}

@end
