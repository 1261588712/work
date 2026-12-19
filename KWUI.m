//
//  KWUI.m
//

#import "KWUI.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "KWDiag.h"

#pragma mark - 颜色 / 头像

UIColor *KWColorAccent(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle == UIUserInterfaceStyleDark)
            return [UIColor colorWithRed:0.04 green:0.52 blue:1.00 alpha:1];   // #0A84FF
        return [UIColor colorWithRed:0.00 green:0.48 blue:1.00 alpha:1];       // #007AFF
    }];
}
UIColor *KWColorOK(void)   { return [UIColor systemGreenColor]; }
UIColor *KWColorWarn(void) { return [UIColor systemOrangeColor]; }
UIColor *KWColorBad(void)  { return [UIColor systemRedColor]; }

static NSUInteger KWStableHash(NSString *s) {
    NSUInteger h = 5381;
    for (NSUInteger i = 0; i < s.length; i++) h = h * 33 + [s characterAtIndex:i];
    return h;
}

static NSArray<UIColor *> *KWAvatarPalette(BOOL isGroup) {
    static NSArray<UIColor *> *cool, *warm;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cool = @[[UIColor systemBlueColor], [UIColor systemIndigoColor], [UIColor systemTealColor],
                 [UIColor systemPurpleColor], [UIColor systemBlueColor], [UIColor systemIndigoColor]];
        warm = @[[UIColor systemOrangeColor], [UIColor systemPurpleColor], [UIColor systemPinkColor],
                 [UIColor systemIndigoColor], [UIColor systemTealColor], [UIColor systemBlueColor]];
    });
    return isGroup ? warm : cool;
}

UIImage *KWAvatarImage(NSString *text, NSString *seed, BOOL isGroup) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 800;
    });

    NSString *ch = @"?";
    if ([text isKindOfClass:[NSString class]] && text.length) {
        NSRange r = [text rangeOfComposedCharacterSequenceAtIndex:0];
        ch = [[text substringWithRange:r] uppercaseString];
    }
    NSString *sd = seed.length ? seed : (text ?: @"");
    NSString *key = [NSString stringWithFormat:@"%d|%@|%@", isGroup ? 1 : 0, sd, ch];
    UIImage *img = [cache objectForKey:key];
    if (img) return img;

    const CGFloat side = 28;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    img = [ren imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        NSArray<UIColor *> *pal = KWAvatarPalette(isGroup);
        UIColor *bg = pal[KWStableHash(sd) % pal.count];
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:7];
        [bg setFill];
        [p fill];

        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: [UIColor whiteColor]};
        CGSize ts = [ch sizeWithAttributes:attrs];
        [ch drawAtPoint:CGPointMake((side - ts.width) / 2.0, (side - ts.height) / 2.0) withAttributes:attrs];
    }];
    if (img) [cache setObject:img forKey:key];
    return img;
}

UIViewController *KWTopMostVC(void) {
    UIWindow *key = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.isKeyWindow) { key = w; break; }
    }
    if (!key) key = UIApplication.sharedApplication.windows.firstObject;
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - 附件对齐（开关 / 箭头离卡片右边缘 14pt）

static UIImageView *KWChevronView(void) {
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    iv.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:14
                                                                                    weight:UIImageSymbolWeightSemibold];
    iv.tintColor = [UIColor tertiaryLabelColor];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    [iv sizeToFit];
    return iv;
}

static void KWAlignAccessory(UITableViewCell *cell) {
    UIView *av = cell.accessoryView;
    if (!av) return;
    CGRect cv = cell.contentView.frame;
    CGRect b  = cell.bounds;
    // 卡片右沿：与 contentView 宽度一致（分段卡片占满 contentView）
    CGFloat x1 = CGRectGetMaxX(cv) < b.size.width - 2.0 ? CGRectGetMaxX(cv) : b.size.width - 16.0;
    CGRect f = av.frame;
    if (f.size.width < 1.0) return;
    f.origin.x = x1 - 14.0 - f.size.width;
    av.frame = f;
}

#pragma mark - KWValueCell

@interface KWValueCell ()
@property (nonatomic, strong) UIView      *iconBox;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel     *titleLbl;
@property (nonatomic, strong) UILabel     *valueLbl;
@property (nonatomic, strong) UILabel     *subLbl;
@end

@implementation KWValueCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        _iconBox = [[UIView alloc] init];
        _iconBox.layer.cornerRadius = 8;
        _iconBox.backgroundColor = [UIColor systemGrayColor];
        [self.contentView addSubview:_iconBox];

        _iconView = [[UIImageView alloc] init];
        _iconView.tintColor = [UIColor whiteColor];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [_iconBox addSubview:_iconView];

        _titleLbl = [[UILabel alloc] init];
        _titleLbl.font = [UIFont systemFontOfSize:16];
        _titleLbl.textColor = [UIColor labelColor];
        _titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLbl];

        _valueLbl = [[UILabel alloc] init];
        _valueLbl.font = [UIFont systemFontOfSize:15];
        _valueLbl.textColor = [UIColor secondaryLabelColor];
        _valueLbl.textAlignment = NSTextAlignmentRight;
        _valueLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        _valueLbl.hidden = YES;
        [self.contentView addSubview:_valueLbl];

        _subLbl = [[UILabel alloc] init];
        _subLbl.font = [UIFont systemFontOfSize:12.5];
        _subLbl.textColor = [UIColor secondaryLabelColor];
        _subLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        _subLbl.hidden = YES;
        [self.contentView addSubview:_subLbl];
    }
    return self;
}

- (void)setIconSymbol:(NSString *)s {
    _iconSymbol = [s copy];
    UIImage *img = (s.length ? [UIImage systemImageNamed:s] : nil) ?: [UIImage systemImageNamed:@"ellipsis"];
    self.iconView.image = img;
}

- (void)setIconColor:(UIColor *)c {
    _iconColor = c;
    self.iconBox.backgroundColor = c ?: [UIColor systemGrayColor];
}

- (void)setTitleText:(NSString *)t {
    _titleText = [t copy];
    self.titleLbl.text = t;
    [self setNeedsLayout];
}

- (void)setValueText:(NSString *)t {
    _valueText = [t copy];
    self.valueLbl.text = t;
    self.valueLbl.hidden = (t.length == 0);
    [self setNeedsLayout];
}

- (void)setSubtitleText:(NSString *)t {
    _subtitleText = [t copy];
    self.subLbl.text = t;
    self.subLbl.hidden = (t.length == 0);
    [self setNeedsLayout];
}

- (void)setShowChevron:(BOOL)v {
    _showChevron = v;
    self.accessoryType = UITableViewCellAccessoryNone;
    if (v) {
        self.accessoryView = KWChevronView();
    } else if ([self.accessoryView isKindOfClass:[UIImageView class]]) {
        self.accessoryView = nil;
    }
}

- (void)attachSwitch:(UISwitch *)sw {
    self.accessoryType = UITableViewCellAccessoryNone;
    self.accessoryView = sw;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
}

+ (CGFloat)heightWithSubtitle:(BOOL)hasSubtitle {
    return hasSubtitle ? 58 : 50;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat W = b.size.width, H = b.size.height;

    self.iconBox.frame = CGRectMake(16, (H - 28) / 2.0, 28, 28);
    self.iconView.frame = CGRectMake(6, 6, 16, 16);

    CGFloat left  = 16 + 28 + 12;
    CGFloat right = W - 24;                    // 卡片右沿在 W-10，文字再留 14
    if (self.accessoryView) {                  // 开关 / 箭头：给它让位
        right = MIN(right, W - 24 - self.accessoryView.bounds.size.width - 10);
    }

    if (self.valueLbl.hidden) {
        self.valueLbl.frame = CGRectZero;
    } else {
        CGFloat maxVW = MIN(W * 0.56, MAX(40.0, right - left - 30));
        CGSize vs = [self.valueLbl sizeThatFits:CGSizeMake(10000, 20)];
        CGFloat vw = MIN(ceil(vs.width), maxVW);
        self.valueLbl.frame = CGRectMake(right - vw, (H - 20) / 2.0, vw, 20);
        right -= (vw + 8);
    }

    if (!self.subLbl.hidden) {
        const CGFloat blockH = 21.0 + 18.0;
        CGFloat y0 = floor((H - blockH) / 2.0);
        self.titleLbl.frame = CGRectMake(left, y0, right - left, 21);
        self.subLbl.frame   = CGRectMake(left, y0 + 21, right - left, 18);
    } else {
        self.titleLbl.frame = CGRectMake(left, (H - 22) / 2.0, right - left, 22);
        self.subLbl.frame   = CGRectZero;
    }
    KWAlignAccessory(self);
}

@end

#pragma mark - KWAvatarCell

@interface KWAvatarCell ()
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel     *titleLbl;
@property (nonatomic, strong) UILabel     *subLbl;
@property (nonatomic, strong) UIImageView *tickView;
@property (nonatomic, strong) UILabel     *addedLbl;
@end

@implementation KWAvatarCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        _avatarView = [[UIImageView alloc] init];
        _avatarView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_avatarView];

        _titleLbl = [[UILabel alloc] init];
        _titleLbl.font = [UIFont systemFontOfSize:16];
        _titleLbl.textColor = [UIColor labelColor];
        _titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_titleLbl];

        _subLbl = [[UILabel alloc] init];
        _subLbl.font = [UIFont systemFontOfSize:12.5];
        _subLbl.textColor = [UIColor secondaryLabelColor];
        _subLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_subLbl];

        _tickView = [[UIImageView alloc] init];
        _tickView.contentMode = UIViewContentModeScaleAspectFit;
        _tickView.hidden = YES;
        [self.contentView addSubview:_tickView];

        _addedLbl = [[UILabel alloc] init];
        _addedLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _addedLbl.textColor = [UIColor secondaryLabelColor];
        _addedLbl.backgroundColor = [UIColor secondarySystemFillColor];
        _addedLbl.textAlignment = NSTextAlignmentCenter;
        _addedLbl.layer.cornerRadius = 5;
        _addedLbl.layer.masksToBounds = YES;
        _addedLbl.text = @"已添加";
        _addedLbl.hidden = YES;
        [self.contentView addSubview:_addedLbl];
    }
    return self;
}

+ (CGFloat)height { return 58; }

- (void)refreshAvatar {
    NSString *t = self.avatarText.length ? self.avatarText : self.titleText;
    NSString *sd = self.seed.length ? self.seed : self.titleText;
    self.avatarView.image = KWAvatarImage(t, sd, self.isGroup);
}

- (void)setTitleText:(NSString *)t {
    _titleText = [t copy];
    self.titleLbl.text = t;
    [self refreshAvatar];
    [self setNeedsLayout];
}

- (void)setTitleColor:(UIColor *)c {
    _titleColor = c;
    self.titleLbl.textColor = c ?: [UIColor labelColor];
}

- (void)setSubtitleText:(NSString *)t {
    _subtitleText = [t copy];
    self.subLbl.text = t;
    [self setNeedsLayout];
}

- (void)setSubtitleColor:(UIColor *)c {
    _subtitleColor = c;
    self.subLbl.textColor = c ?: [UIColor secondaryLabelColor];
}

- (void)setAvatarText:(NSString *)t {
    _avatarText = [t copy];
    [self refreshAvatar];
}

- (void)setSeed:(NSString *)s {
    _seed = [s copy];
    [self refreshAvatar];
}

- (void)setIsGroup:(BOOL)g {
    _isGroup = g;
    [self refreshAvatar];
}

- (void)setTick:(KWTickState)tick {
    _tick = tick;
    self.tickView.hidden = YES;
    self.addedLbl.hidden = YES;
    if (tick == KWTickOn) {
        self.tickView.hidden = NO;
        self.tickView.image = [UIImage systemImageNamed:@"checkmark.circle.fill"];
        self.tickView.tintColor = KWColorAccent();
    } else if (tick == KWTickCircle) {
        self.tickView.hidden = NO;
        self.tickView.image = [UIImage systemImageNamed:@"circle"];
        self.tickView.tintColor = [UIColor tertiaryLabelColor];
    } else if (tick == KWTickAdded) {
        self.addedLbl.hidden = NO;
    }
    [self setNeedsLayout];
}

- (void)attachSwitch:(UISwitch *)sw {
    self.accessoryView = sw;
    self.tick = KWTickNone;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat W = b.size.width, H = b.size.height;

    // 头像与设置项图标同大（28pt，left 对齐到 56pt），不再比上方图标大一圈
    const CGFloat av = 28.0;
    self.avatarView.frame = CGRectMake(16, (H - av) / 2.0, av, av);

    CGFloat left  = 16 + av + 12;
    CGFloat right = W - 24;

    if (!self.tickView.hidden) {
        self.tickView.frame = CGRectMake(right - 22, (H - 22) / 2.0, 22, 22);
        right -= (22 + 6);
    } else if (!self.addedLbl.hidden) {
        CGSize ts = [self.addedLbl sizeThatFits:CGSizeMake(200, 22)];
        CGFloat w = ceil(ts.width) + 14;
        self.addedLbl.frame = CGRectMake(right - w, (H - 22) / 2.0, w, 22);
        right -= (w + 8);
    }

    // 两行文字在行内垂直居中
    const CGFloat blockH = 21.0 + 17.0;
    CGFloat y0 = floor((H - blockH) / 2.0);
    self.titleLbl.frame = CGRectMake(left, y0, right - left, 21);
    self.subLbl.frame   = CGRectMake(left, y0 + 21, right - left, 17);
    KWAlignAccessory(self);
}

@end

#pragma mark - KWStatusCell

@interface KWStatusCell ()
@property (nonatomic, strong) UIView  *dot;
@property (nonatomic, strong) UILabel *titleLbl;
@property (nonatomic, strong) UILabel *valueLbl;
@end

@implementation KWStatusCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _dot = [[UIView alloc] init];
        _dot.layer.cornerRadius = 4;
        [self.contentView addSubview:_dot];

        _titleLbl = [[UILabel alloc] init];
        _titleLbl.font = [UIFont systemFontOfSize:15];
        _titleLbl.textColor = [UIColor labelColor];
        [self.contentView addSubview:_titleLbl];

        _valueLbl = [[UILabel alloc] init];
        _valueLbl.font = [UIFont systemFontOfSize:13];
        _valueLbl.textColor = [UIColor secondaryLabelColor];
        _valueLbl.textAlignment = NSTextAlignmentRight;
        _valueLbl.adjustsFontSizeToFitWidth = YES;
        _valueLbl.minimumScaleFactor = 0.75;
        _valueLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_valueLbl];
    }
    return self;
}

+ (CGFloat)height { return 46; }

- (void)configureTitle:(NSString *)title value:(NSString *)value level:(NSInteger)level {
    self.titleLbl.text = title;
    self.valueLbl.text = value;
    if (level >= 2) {
        self.dot.backgroundColor = KWColorBad();
        self.valueLbl.textColor = KWColorBad();
    } else if (level == 1) {
        self.dot.backgroundColor = KWColorWarn();
        self.valueLbl.textColor = KWColorWarn();
    } else {
        self.dot.backgroundColor = KWColorOK();
        self.valueLbl.textColor = [UIColor secondaryLabelColor];
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat W = b.size.width, H = b.size.height;

    self.dot.frame = CGRectMake(18, (H - 8) / 2.0, 8, 8);
    CGFloat titleW = 112;
    self.titleLbl.frame = CGRectMake(36, 0, titleW, H);
    CGFloat vx = 36 + titleW + 8;
    self.valueLbl.frame = CGRectMake(vx, 0, MAX(20, W - vx - 14), H);
}

@end

#pragma mark - KWEventCell

@interface KWEventCell ()
@property (nonatomic, strong) UILabel *senderLbl;
@property (nonatomic, strong) UILabel *contextLbl;
@property (nonatomic, strong) UILabel *timeLbl;
@property (nonatomic, strong) UILabel *contentLbl;
@property (nonatomic, strong) UIView  *dot;
@property (nonatomic, strong) UILabel *resultLbl;
@end

@implementation KWEventCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.accessoryType = UITableViewCellAccessoryNone;
        self.accessoryView = KWChevronView();

        _senderLbl = [[UILabel alloc] init];
        _senderLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        _senderLbl.textColor = [UIColor labelColor];
        _senderLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [_senderLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_senderLbl];

        _contextLbl = [[UILabel alloc] init];
        _contextLbl.font = [UIFont systemFontOfSize:13];
        _contextLbl.textColor = [UIColor secondaryLabelColor];
        _contextLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [_contextLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_contextLbl];

        _timeLbl = [[UILabel alloc] init];
        _timeLbl.font = [UIFont systemFontOfSize:11];
        _timeLbl.textColor = [UIColor tertiaryLabelColor];
        _timeLbl.textAlignment = NSTextAlignmentRight;
        [_timeLbl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_timeLbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_timeLbl];

        _contentLbl = [[UILabel alloc] init];
        _contentLbl.font = [UIFont systemFontOfSize:15];
        _contentLbl.textColor = [UIColor labelColor];
        _contentLbl.numberOfLines = 2;
        _contentLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_contentLbl];

        _dot = [[UIView alloc] init];
        _dot.layer.cornerRadius = 3;
        [_dot setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_dot];

        _resultLbl = [[UILabel alloc] init];
        _resultLbl.font = [UIFont systemFontOfSize:12.5];
        _resultLbl.textColor = [UIColor secondaryLabelColor];
        _resultLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_resultLbl];

        for (UIView *v in @[_senderLbl, _contextLbl, _timeLbl, _contentLbl, _dot, _resultLbl]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
        }

        [NSLayoutConstraint activateConstraints:@[
            [_senderLbl.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
            [_senderLbl.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],

            [_contextLbl.leadingAnchor constraintEqualToAnchor:_senderLbl.trailingAnchor constant:6],
            [_contextLbl.centerYAnchor constraintEqualToAnchor:_senderLbl.centerYAnchor],
            [_contextLbl.trailingAnchor constraintLessThanOrEqualToAnchor:_timeLbl.leadingAnchor constant:-8],

            [_timeLbl.centerYAnchor constraintEqualToAnchor:_senderLbl.centerYAnchor],
            [_timeLbl.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10],

            [_contentLbl.topAnchor constraintEqualToAnchor:_senderLbl.bottomAnchor constant:4],
            [_contentLbl.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_contentLbl.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-10],

            [_dot.topAnchor constraintEqualToAnchor:_contentLbl.bottomAnchor constant:9],
            [_dot.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_dot.widthAnchor constraintEqualToConstant:6],
            [_dot.heightAnchor constraintEqualToConstant:6],

            [_resultLbl.leadingAnchor constraintEqualToAnchor:_dot.trailingAnchor constant:6],
            [_resultLbl.centerYAnchor constraintEqualToAnchor:_dot.centerYAnchor],
            [_resultLbl.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor constant:-10],
            [_resultLbl.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
        ]];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    KWAlignAccessory(self);
}

- (void)configureWithEvent:(NSDictionary *)ev {
    static NSDateFormatter *df = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm:ss";
    });

    BOOL isGroup = [ev[@"isGroup"] boolValue];
    BOOL isSelf  = [ev[@"isSelf"] boolValue];

    NSString *sender = [ev[@"senderName"] length] ? ev[@"senderName"] : (ev[@"senderId"] ?: @"?");
    if (isSelf) sender = @"我";
    NSString *chat = [ev[@"chatName"] length] ? ev[@"chatName"] : (ev[@"chatId"] ?: @"?");

    self.senderLbl.text  = sender;
    self.contextLbl.text = isGroup ? [NSString stringWithFormat:@"群「%@」", chat] : @"私聊";

    NSTimeInterval ts = [ev[@"ts"] doubleValue];
    self.timeLbl.text = ts > 0 ? [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]] : @"";

    NSString *content = ev[@"content"] ?: @"";
    content = [content stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    content = [content stringByReplacingOccurrencesOfString:@"\n" withString:@"  "];
    self.contentLbl.text = content;

    BOOL replied = [ev[@"outcome"] isEqualToString:@"replied"];
    NSString *line = KWDiagEventResultLine(ev);
    line = [line stringByReplacingOccurrencesOfString:@"✓ " withString:@""];
    line = [line stringByReplacingOccurrencesOfString:@"✗ " withString:@""];
    self.resultLbl.text = line;

    UIColor *c;
    if (replied) {
        if (ev[@"sendOK"] && ![ev[@"sendOK"] boolValue]) c = KWColorBad();
        else c = KWColorOK();
    } else {
        c = [UIColor secondaryLabelColor];
    }
    self.resultLbl.textColor = c;
    self.dot.backgroundColor = c;
}

@end

#pragma mark - 玻璃拟态（悬浮）

static UIColor *KWGlassFill(UITraitCollection *tc, BOOL strong) {
    if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
        return [UIColor colorWithWhite:1.0 alpha:(strong ? 0.14 : 0.10)];
    }
    return [UIColor colorWithWhite:1.0 alpha:(strong ? 0.78 : 0.62)];
}

static UIColor *KWGlassStroke(UITraitCollection *tc) {
    if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
        return [UIColor colorWithWhite:1.0 alpha:0.15];
    }
    return [UIColor colorWithWhite:1.0 alpha:0.80];
}

static BOOL KWGlassDark(UITraitCollection *tc) {
    return tc.userInterfaceStyle == UIUserInterfaceStyleDark;
}

/// 柔和渐变壁纸：底色竖向渐变 + 几个大色团 + 中心柔光（半分辨率绘制，自带毛玻璃感）
static UIImage *KWGlassDrawWallpaper(CGSize size, BOOL dark) {
    if (size.width < 1 || size.height < 1) return nil;
    CGSize s = CGSizeMake(MAX(1.0, ceil(size.width * 0.5)), MAX(1.0, ceil(size.height * 0.5)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 1.0;
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:s format:fmt];
    return [ren imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef c = rc.CGContext;
        CGFloat W = s.width, H = s.height;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

        // 1) 底色：浅色 = 淡蓝 → 灰白 → 淡粉；深色 = 墨蓝 → 深紫黑
        NSArray *base;
        if (dark) {
            base = @[(__bridge id)[UIColor colorWithRed:0.043 green:0.055 blue:0.086 alpha:1].CGColor,
                     (__bridge id)[UIColor colorWithRed:0.059 green:0.071 blue:0.118 alpha:1].CGColor,
                     (__bridge id)[UIColor colorWithRed:0.082 green:0.063 blue:0.102 alpha:1].CGColor];
        } else {
            base = @[(__bridge id)[UIColor colorWithRed:0.875 green:0.925 blue:1.000 alpha:1].CGColor,
                     (__bridge id)[UIColor colorWithRed:0.952 green:0.953 blue:0.985 alpha:1].CGColor,
                     (__bridge id)[UIColor colorWithRed:0.995 green:0.933 blue:0.945 alpha:1].CGColor];
        }
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)base, NULL);
        CGContextDrawLinearGradient(c, g, CGPointMake(0, 0), CGPointMake(0, H), 0);
        CGGradientRelease(g);

        // 2) 色团：蓝（左上）/ 紫（右上）/ 玫红（左下）/ 天蓝（右下）—— 只走蓝紫粉色系，不再混出黄绿灰
        const CGFloat blobs[2][4][7] = {
            { // light
                { 0.06, -0.02, 0.95, 0.62, 0.45, 0.68, 1.00 },
                { 1.04,  0.30, 0.85, 0.46, 0.60, 0.50, 1.00 },
                { -0.02, 1.02, 0.90, 0.40, 1.00, 0.62, 0.72 },
                { 1.02,  1.02, 0.80, 0.30, 0.48, 0.82, 0.96 },
            },
            { // dark
                { 0.08, -0.02, 0.95, 0.55, 0.22, 0.34, 0.88 },
                { 1.04,  0.30, 0.85, 0.44, 0.46, 0.26, 0.72 },
                { -0.02, 1.02, 0.90, 0.40, 0.58, 0.22, 0.38 },
                { 1.02,  1.02, 0.80, 0.32, 0.12, 0.46, 0.58 },
            },
        };
        int di = dark ? 1 : 0;
        for (int i = 0; i < 4; i++) {
            const CGFloat *b = blobs[di][i];
            NSArray *cols = @[(__bridge id)[UIColor colorWithRed:b[4] green:b[5] blue:b[6] alpha:b[3]].CGColor,
                              (__bridge id)[UIColor colorWithRed:b[4] green:b[5] blue:b[6] alpha:0].CGColor];
            CGGradientRef rg = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, NULL);
            CGPoint ctr = CGPointMake(b[0] * W, b[1] * H);
            CGContextDrawRadialGradient(c, rg, ctr, 0, ctr, b[2] * MAX(W, H), kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(rg);
        }

        // 3) 中心柔光
        NSArray *glow = @[(__bridge id)[UIColor colorWithWhite:1 alpha:(dark ? 0.05 : 0.30)].CGColor,
                          (__bridge id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        CGGradientRef gg = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)glow, NULL);
        CGPoint gc = CGPointMake(0.5 * W, 0.42 * H);
        CGContextDrawRadialGradient(c, gg, gc, 0, gc, 0.75 * MAX(W, H), kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gg);

        CGColorSpaceRelease(cs);
    }];
}

@interface KWGlassBackdropView : UIImageView
@end

@implementation KWGlassBackdropView {
    CGSize _lastSize;
    BOOL   _lastDark;
    BOOL   _drawn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentMode = UIViewContentModeScaleToFill;
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor clearColor];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self kw_refresh];
}

- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    [self kw_refresh];
}

- (void)kw_refresh {
    CGSize s = self.bounds.size;
    if (s.width < 1 || s.height < 1) return;
    BOOL dark = KWGlassDark(self.traitCollection);
    if (_drawn && CGSizeEqualToSize(s, _lastSize) && dark == _lastDark) return;
    _drawn = YES; _lastSize = s; _lastDark = dark;
    self.image = KWGlassDrawWallpaper(s, dark);
}

@end

UIView *KWGlassBackdrop(CGRect frame) {
    KWGlassBackdropView *v = [[KWGlassBackdropView alloc] initWithFrame:frame];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    return v;
}

void KWGlassRestyleNav(UIViewController *vc) {
    if (!vc) return;
    UINavigationController *nav = vc.navigationController;
    {
        UINavigationBarAppearance *ap = [[UINavigationBarAppearance alloc] init];
        [ap configureWithTransparentBackground];
        ap.backgroundColor = [UIColor clearColor];
        ap.shadowColor = [UIColor clearColor];
        ap.titleTextAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold],
                                   NSForegroundColorAttributeName: [UIColor labelColor]};
        UIBarButtonItemAppearance *btn = [[UIBarButtonItemAppearance alloc] init];
        btn.normal.titleTextAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightMedium],
                                           NSForegroundColorAttributeName: KWColorAccent()};
        btn.highlighted.titleTextAttributes = @{NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightMedium],
                                                NSForegroundColorAttributeName: [KWColorAccent() colorWithAlphaComponent:0.45]};
        ap.buttonAppearance = btn;
        ap.doneButtonAppearance = btn;
        ap.backButtonAppearance = btn;
        vc.navigationItem.standardAppearance = ap;
        vc.navigationItem.scrollEdgeAppearance = ap;
        vc.navigationItem.compactAppearance = ap;
    }
    if (nav) {
        nav.navigationBar.tintColor = KWColorAccent();
        nav.navigationBar.translucent = YES;
    }
}

void KWInstallSwipeBack(UIViewController *vc);

void KWInstallGlass(UIViewController *vc) {
    if (!vc.view) return;
    UIView *bg = KWGlassBackdrop(vc.view.bounds);
    if ([vc isKindOfClass:[UITableViewController class]]) {
        UITableViewController *tvc = (UITableViewController *)vc;
        tvc.tableView.backgroundColor = [UIColor clearColor];
        if (![tvc.tableView.backgroundView isKindOfClass:[KWGlassBackdropView class]]) {
            tvc.tableView.backgroundView = bg;
        }
    } else {        // 普通页面：壁纸插到最底层
        if (!(vc.view.subviews.firstObject && [vc.view.subviews.firstObject isKindOfClass:[KWGlassBackdropView class]])) {
            [vc.view insertSubview:bg atIndex:0];
        }
    }
    KWGlassRestyleNav(vc);
    KWInstallSwipeBack(vc);
}

#pragma mark 分段玻璃卡片（一组一个框：首行到末行共用一张卡，无组内分割线）

static const void *kKWGlassGroupsKey = &kKWGlassGroupsKey;
static const void *kKWGlassOnKey = &kKWGlassOnKey;
static const void *kKWGlassSyncingKey = &kKWGlassSyncingKey;

static void KWGlassSync(UITableView *tv);
static void KWInstallGlassLayoutHook(void);
@class KWGlassGroupView;
static NSMutableDictionary<NSNumber *, KWGlassGroupView *> *KWGlassGroupsOf(UITableView *tv);

void KWGlassTable(UITableView *tv) {
    if (!tv) return;
    tv.backgroundColor = [UIColor clearColor];
    tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    // iOS 15 的 sectionHeaderTopPadding 走运行时调用，避免 @available 生成弱链接符号
    SEL shp = NSSelectorFromString(@"setSectionHeaderTopPadding:");
    if ([tv respondsToSelector:shp]) {
        ((void (*)(id, SEL, double))objc_msgSend)(tv, shp, 0.0);
    }
    objc_setAssociatedObject(tv, kKWGlassOnKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    KWGlassGroupsOf(tv);
    KWInstallGlassLayoutHook();
}

// 在表格自己的 layoutSubviews 之后统一重算所有分段的卡片位置：
// 避免在 willDisplayCell 里取的 rect 来自过渡布局（宽度/头部高度未定稿）导致卡片错位、变形
static void (*kKWGlassOrigLayout)(id, SEL) = NULL;

static void KWGlassLayoutSwiz(id self, SEL _cmd) {
    if (kKWGlassOrigLayout) kKWGlassOrigLayout(self, _cmd);
    UITableView *tv = (UITableView *)self;
    if (!objc_getAssociatedObject(tv, kKWGlassOnKey)) return;
    KWGlassSync(tv);
}

static void KWInstallGlassLayoutHook(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = [UITableView class];
        SEL sel = @selector(layoutSubviews);
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) return;
        IMP orig = method_getImplementation(m);
        const char *types = method_getTypeEncoding(m);
        if (!class_addMethod(cls, sel, (IMP)KWGlassLayoutSwiz, types)) {
            orig = method_setImplementation(m, (IMP)KWGlassLayoutSwiz);
        }
        kKWGlassOrigLayout = (void (*)(id, SEL))orig;
    });
}

@interface KWGlassGroupView : UIView
@end

@implementation KWGlassGroupView {
    UIView *_card;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.clipsToBounds = NO;

        _card = [[UIView alloc] initWithFrame:self.bounds];
        _card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _card.userInteractionEnabled = NO;
        _card.layer.cornerRadius = 15.0;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        _card.layer.borderWidth = 0.8;
        _card.layer.masksToBounds = NO;
        _card.layer.shadowColor = [UIColor blackColor].CGColor;
        _card.layer.shadowRadius = 8;
        _card.layer.shadowOffset = CGSizeMake(0, 2);
        [self addSubview:_card];

        [self kw_applyColors];
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    [self kw_applyColors];
    [self setNeedsLayout];
}

- (void)kw_applyColors {
    UITraitCollection *tc = self.traitCollection;
    BOOL dark = KWGlassDark(tc);
    _card.layer.backgroundColor = KWGlassFill(tc, NO).CGColor;
    _card.layer.borderColor = KWGlassStroke(tc).CGColor;
    _card.layer.shadowOpacity = dark ? 0.28 : 0.06;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _card.frame = self.bounds;
    _card.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_card.bounds cornerRadius:15.0].CGPath;
}

@end

@interface KWGlassSelView : UIView
@property (nonatomic, assign) BOOL topRounded;
@property (nonatomic, assign) BOOL bottomRounded;
@end

@implementation KWGlassSelView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.layer.cornerRadius = 15.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        [self kw_apply];
    }
    return self;
}

- (void)setTopRounded:(BOOL)v    { _topRounded = v;    [self kw_apply]; }
- (void)setBottomRounded:(BOOL)v { _bottomRounded = v; [self kw_apply]; }

- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    [self kw_apply];
}

- (void)kw_apply {
    UITraitCollection *tc = self.traitCollection;
    BOOL dark = KWGlassDark(tc);
    UIColor *a = KWColorAccent();
    self.backgroundColor = [a colorWithAlphaComponent:(dark ? 0.24 : 0.13)];
    CACornerMask m = 0;
    if (self.topRounded)    m |= (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    if (self.bottomRounded) m |= (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner);
    self.layer.maskedCorners = m;
    self.layer.cornerRadius = (m == 0) ? 0.0 : 15.0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // selectedBackgroundView 默认可能被拉伸到 cell 外：固定成内容区大小
    self.frame = self.superview.bounds;
    [self kw_apply];
}

@end

static NSMutableDictionary<NSNumber *, KWGlassGroupView *> *KWGlassGroupsOf(UITableView *tv) {
    NSMutableDictionary *d = objc_getAssociatedObject(tv, kKWGlassGroupsKey);
    if (!d) {
        d = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(tv, kKWGlassGroupsKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return d;
}

// 统一按表格当前布局重算每一段的卡片矩形。
// 之前是在 willDisplayCell 里取 rect：那时表格可能还在过渡布局（宽度/头尾高度未定稿），
// rect 与实际最终位置不一致，卡片就歪了/错位/宽度不对；且之后没有新 cell 显示就不会再算。
static void KWGlassSync(UITableView *tv) {
    if (!tv) return;
    NSMutableDictionary<NSNumber *, KWGlassGroupView *> *groups = KWGlassGroupsOf(tv);
    if (!groups) return;
    if (objc_getAssociatedObject(tv, kKWGlassSyncingKey)) return;
    objc_setAssociatedObject(tv, kKWGlassSyncingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSInteger ns = (NSInteger)[tv numberOfSections];
    CGFloat tvW = tv.bounds.size.width;
    if (tvW < 1.0) tvW = tv.frame.size.width;
    if (tvW < 1.0) { objc_setAssociatedObject(tv, kKWGlassSyncingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }

    for (NSNumber *k in groups.allKeys) {
        if (k.integerValue < 0 || k.integerValue >= ns) groups[k].hidden = YES;
    }
    for (NSInteger s = 0; s < ns; s++) {
        NSInteger rows = [tv numberOfRowsInSection:s];
        KWGlassGroupView *g = groups[@(s)];
        if (rows <= 0) { g.hidden = YES; continue; }
        if (!g) {
            g = [[KWGlassGroupView alloc] initWithFrame:CGRectZero];
            groups[@(s)] = g;
        }
        if (g.superview != tv) [tv insertSubview:g atIndex:0];

        NSIndexPath *ip0 = [NSIndexPath indexPathForRow:0 inSection:s];
        NSIndexPath *ip1 = [NSIndexPath indexPathForRow:rows - 1 inSection:s];
        CGRect r0 = [tv rectForRowAtIndexPath:ip0];
        CGRect r1 = [tv rectForRowAtIndexPath:ip1];
        if (r0.size.height < 1.0 && r1.size.height < 1.0) { g.hidden = YES; continue; }

        CGFloat x = r0.origin.x, w = r0.size.width;
        UITableViewCell *c0 = [tv cellForRowAtIndexPath:ip0];
        if (c0 && c0.contentView) {
            CGRect cv = [c0.contentView convertRect:c0.contentView.bounds toView:tv];
            if (cv.size.width >= 40.0 && cv.size.width < tvW - 2.0) { x = cv.origin.x; w = cv.size.width; }
        }
        if (w >= tvW - 2.0 || w < 40.0) {          // cell/contentView 铺满全宽：退回 16pt 边距
            x = 16.0;
            w = MAX(1.0, tvW - 32.0);
        }
        CGFloat top = r0.origin.y;
        CGFloat bottom = CGRectGetMaxY(r1);
        g.frame = CGRectMake(x, top, w, MAX(1.0, bottom - top));
        [g setNeedsLayout];
        g.hidden = NO;
        [tv sendSubviewToBack:g];
    }

    objc_setAssociatedObject(tv, kKWGlassSyncingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void KWGlassCell(UITableViewCell *cell, UITableView *tv, NSIndexPath *ip) {
    if (!cell) return;
    cell.backgroundConfiguration = nil;
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
    cell.backgroundView = nil;

    if (!tv || !ip) { cell.selectedBackgroundView = nil; return; }
    objc_setAssociatedObject(tv, kKWGlassOnKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    KWInstallGlassLayoutHook();
    KWGlassGroupsOf(tv);

    NSInteger rows = [tv numberOfRowsInSection:ip.section];
    if (rows <= 0) { cell.selectedBackgroundView = nil; return; }

    // 卡片位置等表格完成本轮布局后在 layoutSubviews 里统一重算；这里先同步一次当前最佳值
    KWGlassSync(tv);

    // 选中高亮：圆角跟着行在组里的位置（首行圆上、末行圆下）
    if (cell.selectionStyle != UITableViewCellSelectionStyleNone) {
        KWGlassSelView *sel = (KWGlassSelView *)cell.selectedBackgroundView;
        if (![sel isKindOfClass:[KWGlassSelView class]]) {
            sel = [[KWGlassSelView alloc] init];
            cell.selectedBackgroundView = sel;
        }
        sel.topRounded = (ip.row == 0);
        sel.bottomRounded = (ip.row == rows - 1);
        [sel kw_apply];
    } else {
        cell.selectedBackgroundView = nil;
    }
}

#pragma mark 玻璃容器

@implementation KWGlassBox

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _glassRadius = 20;
        self.backgroundColor = [UIColor clearColor];
        self.layer.cornerRadius = _glassRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.0;
        [self kw_apply];
    }
    return self;
}

- (void)setGlassRadius:(CGFloat)r {
    _glassRadius = r;
    self.layer.cornerRadius = r;
    [self setNeedsLayout];
}

- (void)setStrongGlass:(BOOL)b { _strongGlass = b; [self kw_apply]; }
- (void)setGlassShadow:(BOOL)b { _glassShadow = b; [self kw_apply]; }

- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    [self kw_apply];
}

- (void)kw_apply {
    UITraitCollection *tc = self.traitCollection;
    self.layer.cornerRadius = self.glassRadius;
    self.layer.backgroundColor = KWGlassFill(tc, self.strongGlass).CGColor;
    self.layer.borderColor = KWGlassStroke(tc).CGColor;
    if (self.glassShadow) {
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = KWGlassDark(tc) ? 0.32 : 0.08;
        self.layer.shadowRadius = 12;
        self.layer.shadowOffset = CGSizeMake(0, 4);
    } else {
        self.layer.shadowOpacity = 0;
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.glassShadow) {
        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                           cornerRadius:self.glassRadius].CGPath;
    }
}

@end

#pragma mark 分区标题 / 说明

static UIFont *KWGlassHeaderFont(void) { return [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; }
static UIFont *KWGlassFooterFont(void) { return [UIFont systemFontOfSize:12.5]; }

static CGFloat KWGlyphHeight(NSString *text, CGFloat width, UIFont *font, CGFloat padX, CGFloat extra) {
    if (![text isKindOfClass:[NSString class]] || !text.length) return 0;
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 2.5;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    CGRect r = [text boundingRectWithSize:CGSizeMake(MAX(40.0, width - padX * 2), 400)
                                  options:NSStringDrawingUsesLineFragmentOrigin
                               attributes:@{NSFontAttributeName: font, NSParagraphStyleAttributeName: ps}
                                  context:nil];
    return ceil(r.size.height) + extra;
}

CGFloat KWGlassHeaderHeight(NSString *text, CGFloat width) {
    return KWGlyphHeight(text, width, KWGlassHeaderFont(), 30, 22);
}

CGFloat KWGlassFooterHeight(NSString *text, CGFloat width) {
    return KWGlyphHeight(text, width, KWGlassFooterFont(), 30, 28);
}

static UIView *KWGlassLabelView(NSString *text, CGFloat width, UIFont *font, CGFloat top, CGFloat extra, UIColor *color) {
    CGFloat h = KWGlyphHeight(text, width, font, 30, extra);
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, h)];
    v.backgroundColor = [UIColor clearColor];
    if (![text isKindOfClass:[NSString class]] || !text.length) return v;

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineSpacing = 2.5;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(30, top, MAX(40.0, width - 60), MAX(1.0, h - extra + 4))];
    l.numberOfLines = 0;
    l.font = font;
    l.textColor = color;
    l.attributedText = [[NSAttributedString alloc] initWithString:text
                                                        attributes:@{NSFontAttributeName: font,
                                                                     NSForegroundColorAttributeName: color,
                                                                     NSParagraphStyleAttributeName: ps}];
    [v addSubview:l];
    return v;
}

UIView *KWGlassSectionHeader(NSString *text, CGFloat width) {
    return KWGlassLabelView(text, width, KWGlassHeaderFont(), 12, 22, [UIColor secondaryLabelColor]);
}

UIView *KWGlassSectionFooter(NSString *text, CGFloat width) {
    return KWGlassLabelView(text, width, KWGlassFooterFont(), 6, 28, [UIColor secondaryLabelColor]);
}


#pragma mark - 可用区域（兼容微信自绘导航栏）

CGFloat KWContentTop(UIViewController *vc) {
    if (!vc || !vc.view) return 0;
    UIView *v = vc.view;
    UIWindow *w = v.window;
    CGFloat status = w ? w.safeAreaInsets.top : 0;
    CGFloat top = v.safeAreaInsets.top;
    if (status <= 0) {
        status = MIN(MAX(top, 0.0), 64.0);   // 窗口还没挂上时，退而用 view 自身的安全区
    }
    // 系统导航栏可见：直接取它的下沿
    UINavigationController *nav = vc.navigationController;
    UINavigationBar *bar = nav.navigationBar;
    if (bar && !nav.navigationBarHidden && !bar.hidden && bar.alpha > 0.01) {
        CGRect f = [bar convertRect:bar.bounds toView:v];
        if (f.size.height > 4.0 && f.origin.y > -v.bounds.size.height) {
            top = MAX(top, CGRectGetMaxY(f));
        }
    }
    // 微信自绘导航栏时 view.safeAreaInsets 可能为 0：状态栏高 + 44 兜底
    top = MAX(top, status + 44.0);
    return top;
}

CGFloat KWContentBottom(UIViewController *vc) {
    if (!vc || !vc.view) return 0;
    CGFloat b = vc.view.safeAreaInsets.bottom;
    UIWindow *w = vc.view.window;
    if (w && w.safeAreaInsets.bottom > b) b = w.safeAreaInsets.bottom;
    if (b <= 0.5) {
        CGSize sc = UIScreen.mainScreen.bounds.size;
        if (sc.height >= 812.0) b = 34.0;    // 全面屏 Home 指示条兜底
    }
    return b;
}

#pragma mark - 左缘右滑返回（接管 interactivePopGestureRecognizer）

static const void *kKWSwipeProxyKey = &kKWSwipeProxyKey;

@interface KWSwipeBackProxy : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak)   UIViewController *host;
@property (nonatomic, weak)   UIGestureRecognizer *sysGesture;
@property (nonatomic, weak)   id savedDelegate;
@property (nonatomic, assign) BOOL savedEnabled;
@property (nonatomic, assign) BOOL hasSaved;
@end

@implementation KWSwipeBackProxy

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    UIViewController *h = self.host;
    if (!h) return NO;
    UINavigationController *nav = h.navigationController;
    if (!nav || nav.viewControllers.count <= 1) return NO;
    if (nav.transitionCoordinator) return NO;      // 正在转场不重复触发
    if (h.presentedViewController) return NO;      // 有弹窗时让给弹窗
    return YES;
}

- (void)attach {
    UIViewController *h = self.host;
    if (!h) return;
    UINavigationController *nav = h.navigationController;
    UIGestureRecognizer *sys = nav.interactivePopGestureRecognizer;
    if (!sys) return;
    if (self.hasSaved && self.sysGesture == sys && sys.delegate == self && sys.enabled) return;
    if (!self.hasSaved || self.sysGesture != sys) {
        if (sys.delegate != self) {                // 只记录真正的系统原值
            self.savedDelegate = sys.delegate;
            self.savedEnabled = sys.enabled;
        }
        self.hasSaved = YES;
        self.sysGesture = sys;
    }
    sys.delegate = self;
    sys.enabled = YES;
}

- (void)detach {
    UIGestureRecognizer *sys = self.sysGesture;
    if (sys && sys.delegate == self && self.hasSaved) {
        sys.delegate = self.savedDelegate;         // 还原微信 / 系统的原状态
        sys.enabled = self.savedEnabled;
    }
    self.hasSaved = NO;
    self.sysGesture = nil;
    self.savedDelegate = nil;
}

@end

void KWInstallSwipeBack(UIViewController *vc) {
    if (!vc) return;
    KWSwipeBackProxy *p = objc_getAssociatedObject(vc, kKWSwipeProxyKey);
    if (!p) {
        p = [[KWSwipeBackProxy alloc] init];
        p.host = vc;
        objc_setAssociatedObject(vc, kKWSwipeProxyKey, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [p attach];
}

static void KWSwizzleInstance(Class cls, SEL orig, SEL repl) {
    Method a = class_getInstanceMethod(cls, orig);
    Method b = class_getInstanceMethod(cls, repl);
    if (!a || !b) return;
    if (class_addMethod(cls, orig, method_getImplementation(b), method_getTypeEncoding(b))) {
        class_replaceMethod(cls, repl, method_getImplementation(a), method_getTypeEncoding(a));
    } else {
        method_exchangeImplementations(a, b);
    }
}

@interface UIViewController (KWSwipeBackHook)
- (void)kwsw_viewWillAppear:(BOOL)animated;
- (void)kwsw_viewDidAppear:(BOOL)animated;
- (void)kwsw_viewWillDisappear:(BOOL)animated;
@end

@implementation UIViewController (KWSwipeBackHook)

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class c = [UIViewController class];
        KWSwizzleInstance(c, @selector(viewWillAppear:), @selector(kwsw_viewWillAppear:));
        KWSwizzleInstance(c, @selector(viewDidAppear:), @selector(kwsw_viewDidAppear:));
        KWSwizzleInstance(c, @selector(viewWillDisappear:), @selector(kwsw_viewWillDisappear:));
    });
}

- (void)kwsw_viewWillAppear:(BOOL)animated {
    [self kwsw_viewWillAppear:animated];
    KWSwipeBackProxy *p = objc_getAssociatedObject(self, kKWSwipeProxyKey);
    if (p) {
        [p attach];
        KWGlassRestyleNav(self);
        [self.view setNeedsLayout];
    }
}

- (void)kwsw_viewDidAppear:(BOOL)animated {
    [self kwsw_viewDidAppear:animated];
    KWSwipeBackProxy *p = objc_getAssociatedObject(self, kKWSwipeProxyKey);
    if (!p) return;
    [p attach];
    // 微信容器可能在自己的 viewDidAppear 里再关一次手势，下一 runloop 再兜一层
    __weak UIViewController *ws = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *s = ws;
        if (!s) return;
        KWSwipeBackProxy *pp = objc_getAssociatedObject(s, kKWSwipeProxyKey);
        [pp attach];
    });
}

- (void)kwsw_viewWillDisappear:(BOOL)animated {
    KWSwipeBackProxy *p = objc_getAssociatedObject(self, kKWSwipeProxyKey);
    if (p) [p detach];
    [self kwsw_viewWillDisappear:animated];
}

@end
