//
//  KWDiag.m
//

#import "KWDiag.h"

static NSMutableArray<NSString *> *KWDiagBuf(void) {
    static NSMutableArray *a = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ a = [NSMutableArray arrayWithCapacity:64]; });
    return a;
}

static NSString *KWDiagHook = @"未安装";

void KWDiagSetHookState(NSString *state) {
    @synchronized (KWDiagBuf()) {
        KWDiagHook = [state copy] ?: @"未安装";
    }
}

NSString *KWDiagHookState(void) {
    NSString *s;
    @synchronized (KWDiagBuf()) { s = KWDiagHook; }
    return s ?: @"未安装";
}

void KWDiagLog(NSString *fmt, ...) {
    if (!fmt) return;
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!body) return;

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString *line = [NSString stringWithFormat:@"%@  %@", [df stringFromDate:[NSDate date]], body];

    NSMutableArray *buf = KWDiagBuf();
    @synchronized (buf) {
        [buf addObject:line];
        while (buf.count > 400) [buf removeObjectAtIndex:0];
    }
    NSLog(@"[KWReply] %@", body);
}

void KWDiagClear(void) {
    NSMutableArray *buf = KWDiagBuf();
    @synchronized (buf) { [buf removeAllObjects]; }
}

NSUInteger KWDiagCount(void) {
    NSMutableArray *buf = KWDiagBuf();
    NSUInteger n;
    @synchronized (buf) { n = buf.count; }
    return n;
}

NSString *KWDiagText(void) {
    NSMutableArray *buf = KWDiagBuf();
    NSArray *copy;
    @synchronized (buf) { copy = [buf copy]; }
    if (!copy.count) return @"（还没有事件。装上后在会话里发一条消息，再回来点刷新）";
    return [copy componentsJoinedByString:@"\n"];
}
