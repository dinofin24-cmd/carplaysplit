#import "CPSPreferences.h"

@implementation CPSPreferences

+ (instancetype)sharedInstance {
    static CPSPreferences *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CPSPreferences alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self applyDefaults];
        [self reload];
    }
    return self;
}

- (void)applyDefaults {
    _enabled = YES;
    _defaultLayoutMode = CPSLayoutModeHybridLeftNative;
    _defaultSplitRatio = 0.50;
    _contentScale = 0.85;
    _preferNativeSceneResize = YES;
    _defaultLeftBundleID = @"com.google.ios.youtube";
    _defaultRightBundleID = @"com.google.Maps";
    _preferredCinemaBundleID = @"com.google.ios.youtube";

    // iPhone 11 Pro Max (@3x OLED + 4GB RAM) recommended defaults
    _gpu3xThermalCapEnabled = YES;
    _deepMapFreezeEnabled = YES;
    _oledPostLockGPUUnblank = YES;
    _autoDimPhoneOnCarPlay = YES;

    _smartAudioMixEnabled = YES;
    _wirelessAndCameraFixEnabled = YES;
    _onCarKeyboardEnabled = YES;
    _cinemaFullscreenEnabled = YES;

    // Optional features OFF by default for 4GB RAM efficiency
    _youtubeIPad2ColEnabled = NO;
    _speedBubbleEnabled = NO;

    _debugOnMainScreen = NO;
    _excludedBundleIDs = @[
        @"com.netflix.Netflix",
        @"com.hulu.plus",
        @"com.amazon.aiv.AIVApp",
        @"com.disney.disneyplus"
    ];
}

- (void)reload {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kCPSPreferencesPath];
    if (![d isKindOfClass:[NSDictionary class]]) return;

    if (d[@"enabled"] != nil) _enabled = [d[@"enabled"] boolValue];
    if (d[@"defaultLayoutMode"] != nil) _defaultLayoutMode = (CPSLayoutMode)[d[@"defaultLayoutMode"] integerValue];
    if (d[@"defaultSplitRatio"] != nil) _defaultSplitRatio = MIN(MAX([d[@"defaultSplitRatio"] doubleValue], 0.25), 0.75);
    if (d[@"contentScale"] != nil) _contentScale = MIN(MAX([d[@"contentScale"] doubleValue], 0.65), 1.15);
    if (d[@"preferNativeSceneResize"] != nil) _preferNativeSceneResize = [d[@"preferNativeSceneResize"] boolValue];
    if ([d[@"defaultLeftBundleID"] isKindOfClass:[NSString class]]) _defaultLeftBundleID = d[@"defaultLeftBundleID"];
    if ([d[@"defaultRightBundleID"] isKindOfClass:[NSString class]]) _defaultRightBundleID = d[@"defaultRightBundleID"];
    if ([d[@"preferredCinemaBundleID"] isKindOfClass:[NSString class]]) _preferredCinemaBundleID = d[@"preferredCinemaBundleID"];

    if (d[@"gpu3xThermalCapEnabled"] != nil) _gpu3xThermalCapEnabled = [d[@"gpu3xThermalCapEnabled"] boolValue];
    if (d[@"deepMapFreezeEnabled"] != nil) _deepMapFreezeEnabled = [d[@"deepMapFreezeEnabled"] boolValue];
    if (d[@"oledPostLockGPUUnblank"] != nil) _oledPostLockGPUUnblank = [d[@"oledPostLockGPUUnblank"] boolValue];
    if (d[@"autoDimPhoneOnCarPlay"] != nil) _autoDimPhoneOnCarPlay = [d[@"autoDimPhoneOnCarPlay"] boolValue];

    if (d[@"smartAudioMixEnabled"] != nil) _smartAudioMixEnabled = [d[@"smartAudioMixEnabled"] boolValue];
    if (d[@"wirelessAndCameraFixEnabled"] != nil) _wirelessAndCameraFixEnabled = [d[@"wirelessAndCameraFixEnabled"] boolValue];
    if (d[@"onCarKeyboardEnabled"] != nil) _onCarKeyboardEnabled = [d[@"onCarKeyboardEnabled"] boolValue];
    if (d[@"cinemaFullscreenEnabled"] != nil) _cinemaFullscreenEnabled = [d[@"cinemaFullscreenEnabled"] boolValue];

    if (d[@"youtubeIPad2ColEnabled"] != nil) _youtubeIPad2ColEnabled = [d[@"youtubeIPad2ColEnabled"] boolValue];
    if (d[@"speedBubbleEnabled"] != nil) _speedBubbleEnabled = [d[@"speedBubbleEnabled"] boolValue];

    if (d[@"debugOnMainScreen"] != nil) _debugOnMainScreen = [d[@"debugOnMainScreen"] boolValue];
    if ([d[@"excludedBundleIDs"] isKindOfClass:[NSArray class]]) _excludedBundleIDs = d[@"excludedBundleIDs"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"enabled": @(self.enabled),
        @"defaultLayoutMode": @(self.defaultLayoutMode),
        @"defaultSplitRatio": @(self.defaultSplitRatio),
        @"contentScale": @(self.contentScale),
        @"preferNativeSceneResize": @(self.preferNativeSceneResize),
        @"defaultLeftBundleID": self.defaultLeftBundleID ?: @"com.google.ios.youtube",
        @"defaultRightBundleID": self.defaultRightBundleID ?: @"com.google.Maps",
        @"preferredCinemaBundleID": self.preferredCinemaBundleID ?: @"com.google.ios.youtube",
        @"gpu3xThermalCapEnabled": @(self.gpu3xThermalCapEnabled),
        @"deepMapFreezeEnabled": @(self.deepMapFreezeEnabled),
        @"oledPostLockGPUUnblank": @(self.oledPostLockGPUUnblank),
        @"autoDimPhoneOnCarPlay": @(self.autoDimPhoneOnCarPlay),
        @"smartAudioMixEnabled": @(self.smartAudioMixEnabled),
        @"wirelessAndCameraFixEnabled": @(self.wirelessAndCameraFixEnabled),
        @"onCarKeyboardEnabled": @(self.onCarKeyboardEnabled),
        @"cinemaFullscreenEnabled": @(self.cinemaFullscreenEnabled),
        @"youtubeIPad2ColEnabled": @(self.youtubeIPad2ColEnabled),
        @"speedBubbleEnabled": @(self.speedBubbleEnabled),
        @"debugOnMainScreen": @(self.debugOnMainScreen),
        @"excludedBundleIDs": self.excludedBundleIDs ?: @[]
    };
}

- (void)save {
    NSString *dir = [kCPSPreferencesPath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    [[self dictionaryRepresentation] writeToFile:kCPSPreferencesPath atomically:YES];
    notify_post(kCPSDarwinPrefsChanged);
}

- (void)updateValue:(id)value forKey:(NSString *)key {
    if (!key.length) return;
    NSMutableDictionary *d = [[self dictionaryRepresentation] mutableCopy];
    if (value) d[key] = value;
    else [d removeObjectForKey:key];
    NSString *dir = [kCPSPreferencesPath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    [d writeToFile:kCPSPreferencesPath atomically:YES];
    [self reload];
    notify_post(kCPSDarwinPrefsChanged);
}

@end
