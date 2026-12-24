#import "LUI27Host.h"
#import <objc/runtime.h>
#import <objc/message.h>

// Forward-declared Swift @objc entry point
@interface LUI27Bootstrap : NSObject
+ (void)installAllHooks;
@end

void LUI27Note(NSString *tag, id _Nullable obj) {
    (void)tag;
    (void)obj;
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
        return;
    }

    Class cls = objc_getClass("LUI27Bootstrap");
    if (cls && [cls respondsToSelector:@selector(installAllHooks)]) {
        ((void (*)(id, SEL))objc_msgSend)(cls, @selector(installAllHooks));
    }
}

__attribute__((constructor))
static void LUI27Constructor(void) {
    @autoreleasepool {
        LUI27InstallHooks();
    }
}
