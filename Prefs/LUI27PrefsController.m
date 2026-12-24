#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>

@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController : UIViewController
- (NSMutableArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (void)reloadSpecifiers;
@end

@interface LUI27PrefsController : PSListController
@end

static NSString *const kLUI27Domain = @"com.ning.liquidui27";
static CFStringRef const kLUI27Changed = CFSTR("com.ning.liquidui27/changed");

@implementation LUI27PrefsController

- (NSArray *)specifiers {
    NSMutableArray *specifiers = [self valueForKey:@"_specifiers"];
    if (!specifiers) {
        specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        [self setValue:specifiers forKey:@"_specifiers"];
    }
    return specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length) {
        CFPropertyListRef val = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kLUI27Domain);
        if (val) {
            return CFBridgingRelease(val);
        }
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kLUI27Domain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kLUI27Domain);
    }
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kLUI27Changed,
        NULL,
        NULL,
        true
    );
}

- (void)resetDefaults:(PSSpecifier *)specifier {
    (void)specifier;
    NSArray<NSString *> *keys = @[
        @"Enabled", @"MaterialMode", @"AppearanceMode", @"FingerGlowEnabled",
        @"TabBarEnabled", @"SwitchEnabled", @"SliderEnabled", @"SegmentedEnabled",
        @"ButtonToolbarEnabled", @"MenuEnabled", @"SurfaceEnabled",
        @"ProgressiveBlurEnabled", @"ColorPickerEnabled"
    ];
    for (NSString *k in keys) {
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kLUI27Domain);
    }
    CFPreferencesAppSynchronize((__bridge CFStringRef)kLUI27Domain);
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kLUI27Changed,
        NULL,
        NULL,
        true
    );
    [self reloadSpecifiers];
}

@end
