//
//  KWDiag.h
//  进程内诊断日志（环形缓冲，最多 400 条）
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

void KWDiagLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
void KWDiagClear(void);
NSString *KWDiagText(void);
NSUInteger KWDiagCount(void);

/// 记录 hook 安装状态，供自检页显示
void KWDiagSetHookState(NSString *state);
NSString *KWDiagHookState(void);

#ifdef __cplusplus
}
#endif
