//
//  KWUI.m
//

#import "KWUI.h"
#import "KWDiag.h"

#pragma mark - 颜色 / 头像

static UIColor *KWAdaptive(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithRed:MIN(1.0, r + 0.08) green:MIN(1.0, g + 0.06) blue:MIN(1.0, b + 0.08) alpha:1];
        }
        return [UIColor colorWithRed:r green:g blue:b alpha:1];
    }];
}

UIColor *KWColorAccent(void) { return KWAdaptive(0.03, 0.70, 0.38); }
UIColor *KWColorWarn(void)   { return [UIColor systemOrangeColor]; }
UIColor *KWColorBad(void)    { return [UIColor systemRedColor]; }

static NSUInteger KWStableHash(NSString *s) {
    NSUInteger h = 5381;
    for (NSUInteger i = 0; i < s.length; i++) h = h * 33 + [s characterAtIndex:i];
    return h;
}

static NSArray<UIColor *> *KWAvatarPalette(BOOL isGroup) {
    static NSArray<UIColor *> *cool, *warm;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cool = @[[UIColor systemBlueColor], [UIColor systemTealColor], [UIColor systemIndigoColor],
                 [UIColor systemGreenColor], [UIColor systemCyanColor], [UIColor systemPurpleColor]];
        warm = @[[UIColor systemOrangeColor], [UIColor systemPinkColor], [UIColor systemRedColor],
                 [UIColor systemPurpleColor], [UIColor systemIndigoColor], [UIColor systemTealColor]];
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

    const CGFloat side = 40;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    img = [ren imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        NSArray<UIColor *> *pal = KWAvatarPalette(isGroup);
        UIColor *bg = pal[KWStableHash(sd) % pal.count];
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side) cornerRadius:10];
        [bg setFill];
        [p fill];

        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold],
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
        _iconBox.layer.cornerRadius = 7;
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
    self.accessoryType = v ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
}

- (void)attachSwitch:(UISwitch *)sw {
    self.accessoryView = sw;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
}

+ (CGFloat)heightWithSubtitle:(BOOL)hasSubtitle {
    return hasSubtitle ? 56 : 48;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat W = b.size.width, H = b.size.height;

    self.iconBox.frame = CGRectMake(16, (H - 28) / 2.0, 28, 28);
    self.iconView.frame = CGRectMake(6, 6, 16, 16);

    CGFloat left  = 16 + 28 + 12;
    CGFloat right = W - 12;

    if (self.valueLbl.hidden) {
        self.valueLbl.frame = CGRectZero;
    } else {
        CGFloat maxVW = W * 0.56;
        CGSize vs = [self.valueLbl sizeThatFits:CGSizeMake(10000, 20)];
        CGFloat vw = MIN(ceil(vs.width), maxVW);
        self.valueLbl.frame = CGRectMake(right - vw, (H - 20) / 2.0, vw, 20);
        right -= (vw + 8);
    }

    if (!self.subLbl.hidden) {
        self.titleLbl.frame = CGRectMake(left, 8, right - left, 22);
        self.subLbl.frame   = CGRectMake(left, 30, W - left - 12, 17);
    } else {
        self.titleLbl.frame = CGRectMake(left, (H - 22) / 2.0, right - left, 22);
        self.subLbl.frame   = CGRectZero;
    }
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

+ (CGFloat)height { return 64; }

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

    self.avatarView.frame = CGRectMake(16, (H - 40) / 2.0, 40, 40);

    CGFloat left  = 16 + 40 + 12;
    CGFloat right = W - 12;

    if (!self.tickView.hidden) {
        self.tickView.frame = CGRectMake(right - 24, (H - 24) / 2.0, 24, 24);
        right -= (24 + 6);
    } else if (!self.addedLbl.hidden) {
        CGSize ts = [self.addedLbl sizeThatFits:CGSizeMake(200, 22)];
        CGFloat w = ceil(ts.width) + 14;
        self.addedLbl.frame = CGRectMake(right - w, (H - 22) / 2.0, w, 22);
        right -= (w + 8);
    }

    self.titleLbl.frame = CGRectMake(left, 10, right - left, 21);
    self.subLbl.frame   = CGRectMake(left, 32, right - left, 17);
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
        self.dot.backgroundColor = KWColorAccent();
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
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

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
        else c = KWColorAccent();
    } else {
        c = [UIColor secondaryLabelColor];
    }
    self.resultLbl.textColor = c;
    self.dot.backgroundColor = c;
}

@end
