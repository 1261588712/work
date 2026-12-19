//
//  KWKeepAlive.h
//  后台常驻：微信退到后台后保持进程活跃，继续监听消息并自动回复。
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 注册后台/前台通知（启动时调用一次，幂等）
void KWKeepAliveSetup(void);

/// 开关状态变化后调用：开启且当前在后台会立刻保活，关闭会立刻释放
void KWKeepAliveSetEnabled(BOOL enabled);

/// 当前是否正在后台保活中
BOOL KWKeepAliveActive(void);

/// 诊断页展示用状态文案
NSString *KWKeepAliveStateText(void);

#ifdef __cplusplus
}
#endif
