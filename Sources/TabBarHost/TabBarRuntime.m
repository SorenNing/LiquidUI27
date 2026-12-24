#import "TabBarRuntime.h"
#import "Host.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>

@interface NGSystemTabsBridge : NSObject
+ (void)update:(UITabBar *)bar;
+ (void)detachAll;
+ (void)refreshVisible;
@end

static BOOL gNeedsCaptureReconcile = NO;

static id LUI27SharedConfig(void) {
    Class cls = objc_getClass("_TtC10LiquidUI2711LUI27Config");
    if (!cls) cls = NSClassFromString(@"LiquidUI27.LUI27Config");
    if (!cls) cls = objc_getClass("LUI27Config");
    if (!cls) return nil;
    SEL sharedSel = @selector(shared);
    if (![cls respondsToSelector:sharedSel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sharedSel);
}

static BOOL LUI27ConfigBool(SEL sel, BOOL fallback) {
    id cfg = LUI27SharedConfig();
    if (!cfg || ![cfg respondsToSelector:sel]) return fallback;
    return ((BOOL (*)(id, SEL))objc_msgSend)(cfg, sel);
}

static NSInteger LUI27ConfigInt(SEL sel, NSInteger fallback) {
    id cfg = LUI27SharedConfig();
    if (!cfg || ![cfg respondsToSelector:sel]) return fallback;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(cfg, sel);
}

BOOL NG27TBIsEnabled(void) {
    return LUI27ConfigBool(@selector(enabled), YES) &&
           LUI27ConfigBool(@selector(tabBarEnabled), YES);
}

BOOL NG27TBStandaloneSearchEnabled(void) {
    return NG27TBIsEnabled() && LUI27ConfigBool(@selector(tabBarStandaloneSearch), YES);
}

BOOL NG27TBAdaptiveWidthEnabled(void) {
    return NG27TBIsEnabled() && LUI27ConfigBool(@selector(tabBarAdaptiveWidth), NO);
}

NSInteger NG27TBMaterialMode(void) {
    return LUI27ConfigInt(@selector(materialMode), 0);
}

NSInteger NG27TBAppearanceMode(void) {
    return LUI27ConfigInt(@selector(appearanceMode), 0);
}

BOOL NG27TBFingerGlowEnabled(void) {
    return LUI27ConfigBool(@selector(fingerGlowEnabled), YES);
}

void NG27TBReloadPreferences(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ NG27TBReloadPreferences(); });
        return;
    }
    if (NGSystemTabIsCapturing()) {
        NG27TBDeferUntilCaptureEnds();
        return;
    }
    gNeedsCaptureReconcile = NO;
    if (!NG27TBIsEnabled()) {
        [NGSystemTabsBridge detachAll];
    } else {
        NG27TBInstallHostHooks();
        [NGSystemTabsBridge refreshVisible];
    }
}

void NG27TBDeferUntilCaptureEnds(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ NG27TBDeferUntilCaptureEnds(); });
        return;
    }
    gNeedsCaptureReconcile = YES;
    if (!NGSystemTabIsCapturing()) NG27TBReconcileAfterCapture();
}

void NG27TBReconcileAfterCapture(void) {
    if (!NSThread.isMainThread || NGSystemTabIsCapturing() || !gNeedsCaptureReconcile) return;
    gNeedsCaptureReconcile = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!NG27TBIsEnabled()) [NGSystemTabsBridge detachAll];
        else [NGSystemTabsBridge refreshVisible];
    });
}
