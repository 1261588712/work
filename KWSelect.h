//
//  KWSelect.h
//  调起微信原生的「选择指定生效的对象」多选面板
//

#import <UIKit/UIKit.h>

typedef void (^KWSelectDone)(NSArray<NSString *> *ids, NSArray<NSString *> *names);

@interface KWSelect : NSObject

/// 当前微信版本是否有原生会话选择器
+ (BOOL)available;

/// 弹出原生选择器。onlyGroup=YES 时只列群聊。
+ (void)presentFrom:(UIViewController *)host
          onlyGroup:(BOOL)onlyGroup
           maxCount:(NSInteger)maxCount
           selected:(NSArray<NSString *> *)selectedIds
             onDone:(KWSelectDone)done;

@end
