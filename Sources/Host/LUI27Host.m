#import "LUI27Host.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <unistd.h>

@interface LUI27Bootstrap : NSObject
+ (void)installAllHooks;
@end

static dispatch_queue_t LUI27LogQueue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.ning.liquidui27.log", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static void LUI27AppendLine(NSString *path, NSString *line) {
    if (!path.length || !line.length) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    if (attrs && [attrs[NSFileSize] unsignedLongLongValue] > 262144) {
        [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return;
    if (![fm fileExistsAtPath:path]) {
        [data writeToFile:path atomically:NO];
        return;
    }
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) return;
    @try {
        [fh seekToEndOfFile];
        [fh writeData:data];
    } @catch (__unused NSException *e) {
    } @finally {
        [fh closeFile];
    }
}

void LUI27Note(NSString *tag, id _Nullable obj) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
    NSString *detail = obj ? [obj description] : @"";
    pid_t pid = getpid();
    NSTimeInterval ts = [[NSDate date] timeIntervalSince1970];
    NSString *line = [NSString stringWithFormat:@"%.3f [%d %@] %@ %@\n", ts, (int)pid, bid, tag ?: @"", detail];
    dispatch_async(LUI27LogQueue(), ^{
        LUI27AppendLine(@"/var/mobile/Library/Caches/LiquidUI27.log", line);
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"LiquidUI27.log"];
        LUI27AppendLine(tmpPath, line);
    });
}

void LUI27InstallHooks(void) {
    static BOOL gInstalled = NO;
    if (gInstalled) return;
    gInstalled = YES;

    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
    // Keep SpringBoard & system daemons untouched so desktop/CC/lockscreen tweaks stay independent
    if ([bid isEqualToString:@"com.apple.springboard"] ||
        [bid isEqualToString:@"com.apple.backboardd"] ||
        [bid hasPrefix:@"com.apple.WebKit."]) {
        LUI27Note(@"ctor-skip", bid);
        return;
    }

    LUI27Note(@"ctor-enter", bid);
    Class cls = objc_getClass("LUI27Bootstrap");
    if (cls && [cls respondsToSelector:@selector(installAllHooks)]) {
        ((void (*)(id, SEL))objc_msgSend)(cls, @selector(installAllHooks));
        LUI27Note(@"bootstrap-ok", bid);
    } else {
        LUI27Note(@"bootstrap-miss", bid);
    }
}

__attribute__((constructor))
static void LUI27Constructor(void) {
    @autoreleasepool {
        LUI27InstallHooks();
    }
}
