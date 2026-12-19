//
//  KWDiag.h
//  诊断与日志 —— 结构化消息事件 + 系统日志（进程内环形缓冲）
//
//  1.6.0：不再是「一行行原始日志」，而是一条消息一个事件：
//  谁、在哪个群/私聊、发了什么、结果如何、每条规则为什么没中，全部结构化存下来，
//  列表页直接一行一条，点进去看完整判定过程。
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 系统事件（钩子安装、入口注册、发送失败等），进「系统」区
void KWDiagLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// 清空消息事件与系统日志
void KWDiagClear(void);

/// 消息事件总数
NSUInteger KWDiagCount(void);

/// 引擎每处理一条文本消息建一个可变字典，加进缓冲；后续可就地回填发送结果。
/// 字段约定：
///   ts         NSNumber  timeIntervalSince1970
///   chatId     NSString  会话 id
///   chatName   NSString  会话显示名（群名 / 对方备注或昵称）
///   isGroup    NSNumber  BOOL
///   senderId   NSString  发送人 wxid
///   senderName NSString  发送人显示名（自己 = 我）
///   isSelf     NSNumber  BOOL
///   content    NSString  消息原文（已剥掉群前缀）
///   outcome    NSString  replied / skipped
///   reason     NSString  一句话原因（未回复时）
///   ruleName   NSString  回复所用规则名（多条用、连接）
///   keyword    NSString  命中的关键词
///   reply      NSString  实际发出的文本（多条用 --- 分隔）
///   replyCount NSNumber  回了几条
///   sendOK     NSNumber  BOOL，发送完成后回填
///   delay      NSNumber  延时秒数
///   steps      NSMutableArray<NSString *>  每条规则的判定过程
void KWDiagAddMessageEvent(NSMutableDictionary *ev);

NSArray<NSDictionary *> *KWDiagMessageEvents(void);   // 旧 → 新
NSArray<NSString *> *KWDiagSysLogs(void);             // 旧 → 新

/// 列表页展示
NSString *KWDiagEventHeadline(NSDictionary *ev);      // 「群「XX群」张三：你好」
NSString *KWDiagEventResultLine(NSDictionary *ev);    // 「✓ 已回复 · 规则「群欢迎」」
/// 详情页整段文本
NSString *KWDiagEventDetailText(NSDictionary *ev);
/// 复制/分享用的汇总文本（消息事件 + 系统日志）
NSString *KWDiagPlainText(void);

/// 记录 hook 安装状态，供自检页显示
void KWDiagSetHookState(NSString *state);
NSString *KWDiagHookState(void);

#ifdef __cplusplus
}
#endif
