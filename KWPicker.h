//
//  KWPicker.h
//  搜索添加对象：多关键词（空格分隔，任一命中）+ 多选 + 分组「全选本组」
//

#import <UIKit/UIKit.h>

typedef void (^KWPickDone)(NSArray<NSString *> *ids, NSArray<NSString *> *names);

@interface KWPickerVC : UIViewController

/// 已经在列表里的 id（结果里标「已添加」，不可重复勾选）
@property (nonatomic, copy) NSArray<NSString *> *existingIds;

/// 点「添加 N 个」回调；取消则不回调
@property (nonatomic, copy) KWPickDone onPick;

@end
