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
    _contentScale = 1.00;
    _perAppContentScales = @{};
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

    // Customizable 4-Position Dock (Default: Left vertical + 4 popular driving apps)
    _dockEnabled = YES;
    _dockAutoHideEnabled = NO;
    _dockPosition = CPSDockPositionLeft;
    _dockBundleIDs = @[
        @"vn.vietmap.live",
        @"com.google.ios.youtube",
        @"com.google.Maps",
        @"com.waze.iphone"
    ];

    // Glass-Pill Traffic Alert HUD (Vietmap LIVE / GOFA / Waze)
    _hudEnabled = YES;
    _hudSource = CPSHUDSourceAuto;
    _hudPosX = 0.50;
    _hudPosY = 0.08;
    _hudScale = 1.00;
    _hudDistanceOffsetMeters = -20;
    _hudDebugLogEnabled = NO;
    _hudEnabledSignMask = kCPSHUDSignMaskAll;
    _hudLaneGuidanceEnabled = YES;
    _hudOverspeedFlashEnabled = YES;

    // Optional features OFF by default for 4GB RAM efficiency
    _youtubeIPad2ColEnabled = NO;
    _speedBubbleEnabled = YES;

    _debugOnMainScreen = NO;
    _excludedBundleIDs = @[
        @"com.netflix.Netflix",
        @"com.hulu.plus",
        @"com.amazon.aiv.AIVApp",
        @"com.disney.disneyplus"
    ];
}

- (void)reload {
    @synchronized (self) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kCPSPreferencesPath];
        if (![d isKindOfClass:[NSDictionary class]]) return;

        if (d[@"enabled"] != nil) _enabled = [d[@"enabled"] boolValue];
        if (d[@"defaultLayoutMode"] != nil) _defaultLayoutMode = (CPSLayoutMode)[d[@"defaultLayoutMode"] integerValue];
        if (d[@"defaultSplitRatio"] != nil) _defaultSplitRatio = MIN(MAX([d[@"defaultSplitRatio"] doubleValue], 0.25), 0.75);
        if (d[@"contentScale"] != nil) _contentScale = MIN(MAX([d[@"contentScale"] doubleValue], 0.50), 1.50);
        if ([d[@"perAppContentScales"] isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary<NSString *, NSNumber *> *clean = [NSMutableDictionary dictionary];
            [(NSDictionary *)d[@"perAppContentScales"] enumerateKeysAndObjectsUsingBlock:^(id k, id v, __unused BOOL *stop) {
                if ([k isKindOfClass:[NSString class]] && [(NSString *)k length] > 0 && [v respondsToSelector:@selector(doubleValue)]) {
                    CGFloat sc = MIN(MAX([v doubleValue], 0.50), 1.50);
                    clean[(NSString *)k] = @(sc);
                }
            }];
            _perAppContentScales = [clean copy];
        } else {
            _perAppContentScales = @{};
        }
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

        if (d[@"dockEnabled"] != nil) _dockEnabled = [d[@"dockEnabled"] boolValue];
        if (d[@"dockAutoHideEnabled"] != nil) _dockAutoHideEnabled = [d[@"dockAutoHideEnabled"] boolValue];
        if (d[@"dockPosition"] != nil) {
            NSInteger pos = [d[@"dockPosition"] integerValue];
            _dockPosition = (pos >= 0 && pos <= 3) ? (CPSDockPosition)pos : CPSDockPositionLeft;
        }
        if ([d[@"dockBundleIDs"] isKindOfClass:[NSArray class]]) {
            NSMutableArray<NSString *> *clean = [NSMutableArray array];
            for (id item in (NSArray *)d[@"dockBundleIDs"]) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
                    [clean addObject:item];
                    if (clean.count == 4) break;
                }
            }
            if (clean.count > 0) _dockBundleIDs = clean;
        }

        if (d[@"hudEnabled"] != nil) {
            _hudEnabled = [d[@"hudEnabled"] boolValue];
            _speedBubbleEnabled = _hudEnabled;
        } else if (d[@"speedBubbleEnabled"] != nil) {
            _speedBubbleEnabled = [d[@"speedBubbleEnabled"] boolValue];
            _hudEnabled = _speedBubbleEnabled;
        }
        if (d[@"hudSource"] != nil) {
            NSInteger src = [d[@"hudSource"] integerValue];
            _hudSource = (src >= 0 && src <= 3) ? (CPSHUDSource)src : CPSHUDSourceAuto;
        }
        if (d[@"hudPosX"] != nil) _hudPosX = MIN(MAX([d[@"hudPosX"] doubleValue], 0.05), 0.95);
        if (d[@"hudPosY"] != nil) _hudPosY = MIN(MAX([d[@"hudPosY"] doubleValue], 0.04), 0.94);
        if (d[@"hudScale"] != nil) _hudScale = MIN(MAX([d[@"hudScale"] doubleValue], 0.50), 2.00);
        if (d[@"hudDistanceOffsetMeters"] != nil) {
            NSInteger off = [d[@"hudDistanceOffsetMeters"] integerValue];
            _hudDistanceOffsetMeters = MIN(MAX(off, -50), 50);
        }
        if (d[@"hudDebugLogEnabled"] != nil) _hudDebugLogEnabled = [d[@"hudDebugLogEnabled"] boolValue];
        if (d[@"hudEnabledSignMask"] != nil) {
            _hudEnabledSignMask = ([d[@"hudEnabledSignMask"] unsignedIntValue] & kCPSHUDSignMaskAll);
        } else {
            _hudEnabledSignMask = kCPSHUDSignMaskAll;
        }
        if (d[@"hudLaneGuidanceEnabled"] != nil) _hudLaneGuidanceEnabled = [d[@"hudLaneGuidanceEnabled"] boolValue];
        if (d[@"hudOverspeedFlashEnabled"] != nil) _hudOverspeedFlashEnabled = [d[@"hudOverspeedFlashEnabled"] boolValue];

        if (d[@"youtubeIPad2ColEnabled"] != nil) _youtubeIPad2ColEnabled = [d[@"youtubeIPad2ColEnabled"] boolValue];

        if (d[@"debugOnMainScreen"] != nil) _debugOnMainScreen = [d[@"debugOnMainScreen"] boolValue];
        if ([d[@"excludedBundleIDs"] isKindOfClass:[NSArray class]]) _excludedBundleIDs = d[@"excludedBundleIDs"];
    }
}

- (NSDictionary *)dictionaryRepresentation {
    @synchronized (self) {
        return @{
            @"enabled": @(self.enabled),
            @"defaultLayoutMode": @(self.defaultLayoutMode),
            @"defaultSplitRatio": @(self.defaultSplitRatio),
            @"contentScale": @(self.contentScale),
            @"perAppContentScales": self.perAppContentScales ?: @{},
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
            @"dockEnabled": @(self.dockEnabled),
            @"dockAutoHideEnabled": @(self.dockAutoHideEnabled),
            @"dockPosition": @(self.dockPosition),
            @"dockBundleIDs": self.dockBundleIDs ?: @[],
            @"hudEnabled": @(self.hudEnabled),
            @"hudSource": @(self.hudSource),
            @"hudPosX": @(self.hudPosX),
            @"hudPosY": @(self.hudPosY),
            @"hudScale": @(self.hudScale),
            @"hudDistanceOffsetMeters": @(self.hudDistanceOffsetMeters),
            @"hudDebugLogEnabled": @(self.hudDebugLogEnabled),
            @"hudEnabledSignMask": @(self.hudEnabledSignMask & kCPSHUDSignMaskAll),
            @"hudLaneGuidanceEnabled": @(self.hudLaneGuidanceEnabled),
            @"hudOverspeedFlashEnabled": @(self.hudOverspeedFlashEnabled),
            @"youtubeIPad2ColEnabled": @(self.youtubeIPad2ColEnabled),
            @"speedBubbleEnabled": @(self.hudEnabled),
            @"debugOnMainScreen": @(self.debugOnMainScreen),
            @"excludedBundleIDs": self.excludedBundleIDs ?: @[]
        };
    }
}

- (void)save {
    @synchronized (self) {
        NSString *dir = [kCPSPreferencesPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        [[self dictionaryRepresentation] writeToFile:kCPSPreferencesPath atomically:YES];
    }
    notify_post(kCPSDarwinPrefsChanged);
}

- (void)updateValue:(id)value forKey:(NSString *)key {
    if (!key.length) return;
    @synchronized (self) {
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
    }
    notify_post(kCPSDarwinPrefsChanged);
}

- (BOOL)isHUDSignEnabled:(CPSHUDSignType)type {
    @synchronized (self) {
        return (self.hudEnabledSignMask & CPSHUDSignBit(type)) != 0;
    }
}

- (void)setHUDSign:(CPSHUDSignType)type enabled:(BOOL)enabled {
    uint32_t next = 0;
    @synchronized (self) {
        uint32_t bit = CPSHUDSignBit(type);
        next = enabled ? (self.hudEnabledSignMask | bit) : (self.hudEnabledSignMask & ~bit);
        next &= kCPSHUDSignMaskAll;
        self.hudEnabledSignMask = next;
    }
    [self updateValue:@(next) forKey:@"hudEnabledSignMask"];
}

- (void)setAllHUDSignsEnabled:(BOOL)enabled {
    uint32_t next = enabled ? kCPSHUDSignMaskAll : 0u;
    @synchronized (self) {
        self.hudEnabledSignMask = next;
    }
    [self updateValue:@(next) forKey:@"hudEnabledSignMask"];
}

- (void)resetHUDPositionToDefault {
    @synchronized (self) {
        self.hudPosX = 0.50;
        self.hudPosY = 0.08;
    }
    [self save];
}

- (CGFloat)effectiveContentScaleForBundleID:(NSString *)bundleID {
    @synchronized (self) {
        if (bundleID.length) {
            NSNumber *custom = self.perAppContentScales[bundleID];
            if (custom != nil) {
                return MIN(MAX([custom doubleValue], 0.50), 1.50);
            }
        }
        return MIN(MAX(self.contentScale, 0.50), 1.50);
    }
}

- (BOOL)hasCustomContentScaleForBundleID:(NSString *)bundleID {
    @synchronized (self) {
        return (bundleID.length && self.perAppContentScales[bundleID] != nil);
    }
}

- (void)setCustomContentScale:(CGFloat)scale forBundleID:(NSString *)bundleID {
    if (!bundleID.length) return;
    NSDictionary<NSString *, NSNumber *> *copyDict = nil;
    @synchronized (self) {
        NSMutableDictionary<NSString *, NSNumber *> *mut = [NSMutableDictionary dictionaryWithDictionary:self.perAppContentScales ?: @{}];
        if (scale <= 0.0) {
            [mut removeObjectForKey:bundleID];
        } else {
            mut[bundleID] = @(MIN(MAX(scale, 0.50), 1.50));
        }
        copyDict = [mut copy];
        self.perAppContentScales = copyDict;
    }
    [self updateValue:copyDict forKey:@"perAppContentScales"];
}

- (void)resetAllPerAppContentScales {
    @synchronized (self) {
        self.perAppContentScales = @{};
    }
    [self updateValue:@{} forKey:@"perAppContentScales"];
}

@end
