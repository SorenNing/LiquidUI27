#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#include <sys/stat.h>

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
static NSString *const kLUI27SnapshotPath = @"/var/mobile/Library/Accessibility/com.ning.liquidui27.plist";
static CFStringRef const kLUI27Changed = CFSTR("com.ning.liquidui27/changed");

static NSArray<NSString *> *LUI27AllKeys(void) {
    return @[
        @"Enabled", @"MaterialMode", @"AppearanceMode", @"FingerGlowEnabled",
        @"TabBarEnabled", @"TabBarStandaloneSearchEnabled", @"TabBarAdaptiveWidthEnabled",
        @"SwitchEnabled", @"SliderEnabled", @"SegmentedEnabled",
        @"ButtonToolbarEnabled", @"MenuEnabled", @"SurfaceEnabled",
        @"ProgressiveBlurEnabled", @"ColorPickerEnabled"
    ];
}

static void LUI27WriteSnapshotAndNotify(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kLUI27Domain);
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    NSDictionary *defaults = @{
        @"Enabled": @YES,
        @"MaterialMode": @0,
        @"AppearanceMode": @0,
        @"FingerGlowEnabled": @YES,
        @"TabBarEnabled": @YES,
        @"TabBarStandaloneSearchEnabled": @YES,
        @"TabBarAdaptiveWidthEnabled": @NO,
        @"SwitchEnabled": @YES,
        @"SliderEnabled": @YES,
        @"SegmentedEnabled": @YES,
        @"ButtonToolbarEnabled": @YES,
        @"MenuEnabled": @YES,
        @"SurfaceEnabled": @YES,
        @"ProgressiveBlurEnabled": @YES,
        @"ColorPickerEnabled": @YES
    };
    for (NSString *k in LUI27AllKeys()) {
        CFPropertyListRef val = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)kLUI27Domain);
        if (val) {
            dict[k] = CFBridgingRelease(val);
        } else if (defaults[k]) {
            dict[k] = defaults[k];
        }
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    if (data.length > 0) {
        NSString *dir = [kLUI27SnapshotPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        [data writeToFile:kLUI27SnapshotPath atomically:YES];
        chmod(kLUI27SnapshotPath.fileSystemRepresentation, 0644);
    }
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kLUI27Changed,
        NULL,
        NULL,
        true
    );
}

@implementation LUI27PrefsController

- (NSArray *)specifiers {
    NSMutableArray *specifiers = [self valueForKey:@"_specifiers"];
    if (!specifiers) {
        specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        [self setValue:specifiers forKey:@"_specifiers"];
    }
    return specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LUI27WriteSnapshotAndNotify();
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
    LUI27WriteSnapshotAndNotify();
}

- (void)resetDefaults:(PSSpecifier *)specifier {
    (void)specifier;
    for (NSString *k in LUI27AllKeys()) {
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kLUI27Domain);
    }
    CFPreferencesAppSynchronize((__bridge CFStringRef)kLUI27Domain);
    LUI27WriteSnapshotAndNotify();
    [self reloadSpecifiers];
}

@end
