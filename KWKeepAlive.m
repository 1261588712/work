//
//  KWKeepAlive.m
//  后台常驻（2.2.0）
//
//  微信退到后台后，系统通常几十秒到几分钟就把进程挂起（suspended），
//  注入的代码随之停摆，收不到消息也就没法自动回复。这里用三层手段保活，
//  哪层生效都能让进程继续跑，全部失败也不影响前台功能：
//
//  1) 静音音频：AVAudioSession(Playback+MixWithOthers) + AVAudioPlayer 循环播放 0.5s 静音 WAV。
//     微信自身带 audio 后台模式（语音/通话），所以后台播放能阻止进程被挂起，最可靠；
//     音量 0，混音不打断微信/其它 App 的声音。
//  2) 后台任务续期：beginBackgroundTaskWithName: 到期前自动换新，给进程多一点存活时间。
//  3) 进程断言：越狱设备上尝试 BKSProcessAssertion（PreventSuspend），私有框架运行时加载，
//     拿不到就跳过。
//
//  回到前台 / 关闭开关时三层全部释放，不常驻耗电。
//

#import "KWKeepAlive.h"
#import "KWStore.h"
#import "KWDiag.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>

static id                         sAssertion   = nil;
static AVAudioPlayer             *sPlayer      = nil;
static UIBackgroundTaskIdentifier sTask        = 0;   // 0 = 无（UIBackgroundTaskInvalid 不是编译期常量）
static NSString                  *sOrigCategory = nil;
static BOOL                       sBegan       = NO;   // 正在后台保活
static NSInteger                  sRound       = 0;    // 第几次进入后台

#pragma mark - 静音 WAV

static NSString *KWKeepAliveSilencePath(void) {
    NSString *dir = NSTemporaryDirectory();
    if (!dir.length) dir = @"/tmp";
    return [dir stringByAppendingPathComponent:@"kwreply_silence.wav"];
}

/// 8kHz / 16bit / 单声道 / 0.5 秒静音 WAV（44 字节头 + 16000 字节 0）
static BOOL KWKeepAliveEnsureSilenceFile(void) {
    NSString *path = KWKeepAliveSilencePath();
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return YES;

    const uint32_t sampleRate = 8000;
    const uint32_t dataSize   = 16000;
    const uint32_t chunkSize  = 36 + dataSize;
    const uint32_t fmtSize    = 16;
    const uint32_t byteRate   = sampleRate * 2;
    const uint16_t audioFmt   = 1, channels = 1, blockAlign = 2, bits = 16;

    NSMutableData *d = [NSMutableData dataWithCapacity:44 + dataSize];
    [d appendBytes:"RIFF" length:4];
    [d appendBytes:&chunkSize length:4];
    [d appendBytes:"WAVEfmt " length:8];
    [d appendBytes:&fmtSize length:4];
    [d appendBytes:&audioFmt length:2];
    [d appendBytes:&channels length:2];
    [d appendBytes:&sampleRate length:4];
    [d appendBytes:&byteRate length:4];
    [d appendBytes:&blockAlign length:2];
    [d appendBytes:&bits length:2];
    [d appendBytes:"data" length:4];
    [d appendBytes:&dataSize length:4];
    [d appendData:[NSMutableData dataWithLength:dataSize]];
    return [d writeToFile:path atomically:YES];
}

#pragma mark - 1) 静音音频

static void KWKeepAliveStartAudio(void) {
    if (sPlayer) return;
    if (!KWKeepAliveEnsureSilenceFile()) {
        KWDiagLog(@"后台保活：静音文件写入失败");
    }
    AVAudioSession *ses = [AVAudioSession sharedInstance];
    NSError *err = nil;
    @try {
        sOrigCategory = ses.category;
    } @catch (NSException *e) {}

    // Playback 才允许后台出声；MixWithOthers 避免打断微信语音/其它音乐
    if (![ses setCategory:AVAudioSessionCategoryPlayback
              withOptions:AVAudioSessionCategoryOptionMixWithOthers
                    error:&err]) {
        KWDiagLog(@"后台保活：音频会话切换失败 %@", err.localizedDescription ?: @"?");
    }
    [ses setActive:YES error:&err];

    err = nil;
    sPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:KWKeepAliveSilencePath()]
                                                    error:&err];
    if (!sPlayer) {
        KWDiagLog(@"后台保活：静音播放器创建失败 %@", err.localizedDescription ?: @"?");
        return;
    }
    sPlayer.numberOfLoops = -1;
    sPlayer.volume = 0.0;
    [sPlayer prepareToPlay];
    BOOL ok = [sPlayer play];
    KWDiagLog(@"后台保活：静音音频%@", ok ? @"已启动" : @"启动失败");
}

static void KWKeepAliveStopAudio(void) {
    if (sPlayer) {
        [sPlayer stop];
        sPlayer = nil;
    }
    AVAudioSession *ses = [AVAudioSession sharedInstance];
    if (sOrigCategory.length) {
        [ses setCategory:sOrigCategory error:NULL];
        sOrigCategory = nil;
    }
}

#pragma mark - 2) 后台任务续期

static void KWKeepAliveEndTask(void) {
    UIBackgroundTaskIdentifier t = sTask;
    sTask = 0;
    if (t == 0 || t == UIBackgroundTaskInvalid) return;
    @try {
        [[UIApplication sharedApplication] endBackgroundTask:t];
    } @catch (NSException *e) {}
}

static void KWKeepAliveBeginTask(void) {
    KWKeepAliveEndTask();
    if (!sBegan) return;

    UIApplication *app = [UIApplication sharedApplication];
    __block UIBackgroundTaskIdentifier t = UIBackgroundTaskInvalid;
    t = [app beginBackgroundTaskWithName:@"KWReplyKeepAlive" expirationHandler:^{
        UIBackgroundTaskIdentifier cur = t;
        t = UIBackgroundTaskInvalid;
        if (cur != UIBackgroundTaskInvalid) {
            @try { [[UIApplication sharedApplication] endBackgroundTask:cur]; } @catch (NSException *e) {}
        }
        if (sTask == cur) sTask = 0;
        // 到期：再申请一个，尽量续上
        if (sBegan) KWKeepAliveBeginTask();
    }];
    sTask = (t == UIBackgroundTaskInvalid) ? 0 : t;
}

/// 每 20 秒换一个新的后台任务（旧任务在到期前主动结束）
static void KWKeepAliveScheduleRenew(void) {
    if (!sBegan) return;
    __block NSInteger round = sRound;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!sBegan || round != sRound) return;
        KWKeepAliveBeginTask();
        KWKeepAliveScheduleRenew();
    });
}

#pragma mark - 3) 进程断言（越狱专用，拿不到就跳过）

static void KWKeepAliveStartAssertion(void) {
    if (sAssertion) return;
    Class cls = NSClassFromString(@"BKSProcessAssertion");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        cls = NSClassFromString(@"BKSProcessAssertion");
    }
    if (!cls) {
        KWDiagLog(@"后台保活：BKSProcessAssertion 不可用，仅用音频/后台任务");
        return;
    }
    SEL initSel = NSSelectorFromString(@"initWithPID:flags:reason:name:");
    if (![cls instancesRespondToSelector:initSel]) {
        KWDiagLog(@"后台保活：BKSProcessAssertion 接口变化，跳过");
        return;
    }
    // 常见取值：flags 0x100 = PreventSuspend，reason 4 = 后台任务；创建失败换几组再试
    const unsigned int flagsTry[] = {0x100, 0x1, 0x10, 0x101};
    for (size_t i = 0; i < sizeof(flagsTry) / sizeof(flagsTry[0]); i++) {
        @try {
            id obj = ((id (*)(id, SEL, int, unsigned int, unsigned int, NSString *))objc_msgSend)(
                        [cls alloc], initSel, getpid(), flagsTry[i], 4, @"KWReplyKeepAlive");
            if (!obj) continue;
            SEL vd = NSSelectorFromString(@"setValidityDuration:");
            if ([obj respondsToSelector:vd]) {
                ((void (*)(id, SEL, double))objc_msgSend)(obj, vd, -1.0);
            }
            SEL acq = NSSelectorFromString(@"acquire");
            if ([obj respondsToSelector:acq]) {
                ((void (*)(id, SEL))objc_msgSend)(obj, acq);
            }
            sAssertion = obj;
            KWDiagLog(@"后台保活：进程断言已获取（flags=0x%x）", flagsTry[i]);
            break;
        } @catch (NSException *e) {
            KWDiagLog(@"后台保活：进程断言异常 %@", e.reason ?: e.name);
            break;
        }
    }
    if (!sAssertion) KWDiagLog(@"后台保活：进程断言未成功，仅用音频/后台任务");
}

static void KWKeepAliveStopAssertion(void) {
    if (!sAssertion) return;
    id obj = sAssertion;
    sAssertion = nil;
    @try {
        SEL inv = NSSelectorFromString(@"invalidate");
        if ([obj respondsToSelector:inv]) {
            ((void (*)(id, SEL))objc_msgSend)(obj, inv);
        }
    } @catch (NSException *e) {}
}

#pragma mark - 启停

static void KWKeepAliveBegin(void) {
    if (sBegan) return;
    sBegan = YES;
    sRound++;
    KWDiagLog(@"后台保活：进入后台，开始常驻（第 %ld 次）", (long)sRound);
    KWKeepAliveStartAudio();
    KWKeepAliveStartAssertion();
    KWKeepAliveBeginTask();
    KWKeepAliveScheduleRenew();
}

static void KWKeepAliveEnd(void) {
    if (!sBegan) return;
    sBegan = NO;
    KWDiagLog(@"后台保活：结束常驻");
    KWKeepAliveEndTask();
    KWKeepAliveStopAssertion();
    KWKeepAliveStopAudio();
}

#pragma mark - 对外接口

void KWKeepAliveSetup(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) {
            if ([KWStore shared].keepAlive) KWKeepAliveBegin();
        }];
        [nc addObserverForName:UIApplicationWillEnterForegroundNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) {
            KWKeepAliveEnd();
        }];
        [nc addObserverForName:UIApplicationWillTerminateNotification
                        object:nil queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) {
            KWKeepAliveEnd();
        }];

        // 兜底：插件加载时微信可能已在后台（例如被通话唤起）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if ([KWStore shared].keepAlive &&
                [UIApplication sharedApplication].applicationState == UIApplicationStateBackground) {
                KWKeepAliveBegin();
            }
        });
    });
}

void KWKeepAliveSetEnabled(BOOL enabled) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!enabled) {
            KWKeepAliveEnd();
            return;
        }
        if ([UIApplication sharedApplication].applicationState == UIApplicationStateBackground) {
            KWKeepAliveBegin();
        }
    });
}

BOOL KWKeepAliveActive(void) {
    return sBegan;
}

NSString *KWKeepAliveStateText(void) {
    if (![KWStore shared].keepAlive) return @"关（退后台可能被系统挂起）";
    return sBegan ? @"开 · 后台保活中" : @"开（切到后台自动保活）";
}
