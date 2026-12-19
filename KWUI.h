//
//  KWUI.h
//  统一的视觉与可复用单元格（设置列表 / 编辑页 / 对象列表 / 选择器 / 诊断页共用）
//

#import <UIKit/UIKit.h>

/// 强调色（微信绿）、警告色、错误色
UIColor *KWColorAccent(void);
UIColor *KWColorWarn(void);
UIColor *KWColorBad(void);

/// 生成首字头像（圆角方块 + 首字，按 seed 稳定取色）。text 为空用 "?"。
UIImage *KWAvatarImage(NSString *text, NSString *seed, BOOL isGroup);

/// 勾选状态
typedef NS_ENUM(NSInteger, KWTickState) {
    KWTickNone = 0,
    KWTickCircle,      // 空心圆：可勾选
    KWTickOn,          // 实心绿勾：已选
    KWTickAdded,       // 小标签「已添加」
};

#pragma mark - 设置项（图标 + 标题 + 右侧值/副标题 + 开关）

@interface KWValueCell : UITableViewCell
@property (nonatomic, copy)   NSString *iconSymbol;    // SF Symbol 名
@property (nonatomic, strong) UIColor  *iconColor;     // 图标底色
@property (nonatomic, copy)   NSString *titleText;
@property (nonatomic, copy)   NSString *valueText;     // 右侧灰字（可空）
@property (nonatomic, copy)   NSString *subtitleText;  // 标题下方小灰字（可空，单行）
@property (nonatomic, assign) BOOL      showChevron;
+ (CGFloat)heightWithSubtitle:(BOOL)hasSubtitle;
- (void)attachSwitch:(UISwitch *)sw;
@end

#pragma mark - 头像列表项（对象列表 / 选择器）

@interface KWAvatarCell : UITableViewCell
@property (nonatomic, copy)   NSString *titleText;
@property (nonatomic, strong) UIColor  *titleColor;    // 默认 labelColor
@property (nonatomic, copy)   NSString *subtitleText;
@property (nonatomic, strong) UIColor  *subtitleColor; // 默认 secondaryLabel
@property (nonatomic, copy)   NSString *avatarText;    // 头像上的字（默认取标题首字）
@property (nonatomic, copy)   NSString *seed;          // 取色种子（默认取标题）
@property (nonatomic, assign) BOOL      isGroup;       // 群用暖色
@property (nonatomic, assign) KWTickState tick;
+ (CGFloat)height;
- (void)attachSwitch:(UISwitch *)sw;
@end

#pragma mark - 诊断页状态行（圆点 + 标题 + 右侧值）

@interface KWStatusCell : UITableViewCell
+ (CGFloat)height;
- (void)configureTitle:(NSString *)title value:(NSString *)value level:(NSInteger)level;
@end

#pragma mark - 诊断页消息事件（自适应高度，配合 automaticDimension）

@interface KWEventCell : UITableViewCell
- (void)configureWithEvent:(NSDictionary *)ev;
@end

#pragma mark - 小工具

/// 读取 cell 复用前请用一次性 cell：本项目的表格都没有用 reuseIdentifier，直接新建即可
UIViewController *KWTopMostVC(void);
