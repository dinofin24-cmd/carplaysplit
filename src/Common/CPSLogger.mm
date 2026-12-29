#import "CPSLogger.h"
#import "CPSCommon.h"
#import <os/log.h>
#include <sys/time.h>
#include <time.h>

static os_log_t CPSOSLog(void) {
    static os_log_t logger = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        logger = os_log_create("com.carplaysplit", "core");
    });
    return logger;
}

static dispatch_queue_t CPSLogQueue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        q = dispatch_queue_create("com.carplaysplit.logger", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static BOOL CPSIsSpringBoardProcess(void) {
    static BOOL isSB = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        isSB = [[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"];
    });
    return isSB;
}

void CPSLogAppendRawLine(NSString *line) {
    if (!line.length) return;
    dispatch_async(CPSLogQueue(), ^{
        NSString *path = kCPSLogFilePath;
        NSString *dir = [path stringByDeletingLastPathComponent];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

        // Cap log file size at ~256 KB so it never wastes flash storage
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs fileSize] > 256 * 1024) {
            NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            if (old.length > 128 * 1024) {
                NSString *tail = [old substringFromIndex:(old.length - 128 * 1024)];
                [tail writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        }

        NSString *entry = [line hasSuffix:@"\n"] ? line : [line stringByAppendingString:@"\n"];
        NSData *data = [entry dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm fileExistsAtPath:path]) {
            [data writeToFile:path atomically:YES];
        } else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) {
                @try {
                    [fh seekToEndOfFile];
                    [fh writeData:data];
                } @catch (__unused NSException *e) {}
                [fh closeFile];
            }
        }
    });
}

void CPSLogWrite(NSString *tag, NSString *format, ...) {
    if (!format) return;
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tmBuf;
    localtime_r(&tv.tv_sec, &tmBuf);
    char ts[24];
    snprintf(ts, sizeof(ts), "%02d:%02d:%02d.%03d",
             tmBuf.tm_hour, tmBuf.tm_min, tmBuf.tm_sec, (int)(tv.tv_usec / 1000));

    static NSString *sProcName = nil;
    static dispatch_once_t procOnce;
    dispatch_once(&procOnce, ^{
        sProcName = [[NSProcessInfo processInfo].processName copy] ?: @"proc";
    });
    NSString *line = [NSString stringWithFormat:@"[%s][%@][%@] %@", ts, sProcName, tag ?: @"CORE", msg];

    os_log(CPSOSLog(), "%{public}@", line);

    if (CPSIsSpringBoardProcess()) {
        CPSLogAppendRawLine(line);
    } else {
        // Forward from CarPlayApp / sandboxed User Apps to SpringBoard over localhost UDP
        NSString *clean = [line stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"LOG|%@", clean]);
    }
}

NSString *CPSLogReadAll(void) {
    NSString *content = [NSString stringWithContentsOfFile:kCPSLogFilePath encoding:NSUTF8StringEncoding error:nil];
    return content.length ? content : @"(Chưa có nhật ký CarPlaySplit.log)";
}

void CPSLogClear(void) {
    dispatch_sync(CPSLogQueue(), ^{
        [[NSFileManager defaultManager] removeItemAtPath:kCPSLogFilePath error:nil];
    });
}
