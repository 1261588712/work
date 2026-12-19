//
//  KWUI.h
//  统一的视觉与可复用单元格（设置列表 / 编辑页 / 对象列表 / 选择器 / 诊断页共用）
//

#import <UIKit/UIKit.h>

/// 强调色（系统蓝）、成功绿、警告橙、错误红
UIColor *KWColorAccent(void);
UIColor *KWColorOK(void);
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
/// 副标题过长时是否允许换成两行（配合 heightForSubtitle:tableWidth:hasAccessory: 动态行高）；
/// 默认 NO 只做单行缩字号 + 尾部省略。
@property (nonatomic, assign) BOOL      allowsTwoLineSubtitle;
+ (CGFloat)height;
/// 行高：副标题单行优先自动缩字号（最小 0.8 倍）；仍放不下且允许两行时返回两行行高
+ (CGFloat)heightForSubtitle:(NSString *)subtitle tableWidth:(CGFloat)tableWidth hasAccessory:(BOOL)hasAccessory;
- (void)attachSwitch:(UISwitch *)sw;
@end

#pragma mark - 诊断页状态行（圆点 + 标题 + 右侧值）

@interface KWStatusCell : UITableViewCell
+ (CGFloat)height;
- (void)configureTitle:(NSString *)title value:(NSString *)value level:(NSInteger)level;
@end

#pragma mark - 诊断页消息事件（自适应高度，配合 automaticDimension）

@interface KWEventCell : UITableViewCell
+ (CGFloat)heightForEvent:(NSDictionary *)ev cardWidth:(CGFloat)cardWidth;
- (void)configureWithEvent:(NSDictionary *)ev;
@end

#pragma mark - 小工具

/// 读取 cell 复用前请用一次性 cell：本项目的表格都没有用 reuseIdentifier，直接新建即可
UIViewController *KWTopMostVC(void);

#pragma mark - 玻璃拟态（悬浮）

/// 页面可用区域的上下沿：顶部 = 状态栏 + 导航栏下沿（微信自绘导航栏时 view.safeAreaInsets 可能为 0，这里兜底）
CGFloat KWContentTop(UIViewController *vc);
CGFloat KWContentBottom(UIViewController *vc);

/// 页面整体：柔和渐变壁纸 + 透明导航栏 + 左缘右滑返回（在 viewDidLoad 调用一次即可；表格页会顺带清掉系统底色）
void KWInstallGlass(UIViewController *vc);
/// 透明表格（去掉系统底色与分割线，配合 KWGlassCell 使用）
void KWGlassTable(UITableView *tv);
/// 分段玻璃卡片：一段共用一个框（首行到末行），组内细线分隔；在 tableView:willDisplayCell:forRowAtIndexPath: 里调用
void KWGlassCell(UITableViewCell *cell, UITableView *tv, NSIndexPath *ip);

/// 独立壁纸视图（铺满父视图，尺寸/深浅色变化自动重绘）
UIView *KWGlassBackdrop(CGRect frame);

/// 半透明玻璃容器（圆角 + 细描边 + 可选投影），深浅色自动适配
@interface KWGlassBox : UIView
@property (nonatomic, assign) CGFloat glassRadius;   // 默认 20
@property (nonatomic, assign) BOOL    strongGlass;   // YES = 更实一些的填充
@property (nonatomic, assign) BOOL    glassShadow;   // YES = 带柔和投影
@end

/// 分区标题 / 分区说明（悬浮风格，直接用于 heightForHeader / viewForHeader / heightForFooter / viewForFooter）
CGFloat KWGlassHeaderHeight(NSString *text, CGFloat width);
CGFloat KWGlassFooterHeight(NSString *text, CGFloat width);
UIView *KWGlassSectionHeader(NSString *text, CGFloat width);
UIView *KWGlassSectionFooter(NSString *text, CGFloat width);
