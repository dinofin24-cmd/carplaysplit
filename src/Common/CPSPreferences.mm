#import "CPSPreferences.h"

@implementation CPSFavoritePreset

- (instancetype)init {
    self = [super init];
    if (self) {
        _presetID = [[NSUUID UUID] UUIDString];
        _name = @"Mẫu Bento";
        _style = CPSPresetLayoutStyleBento3;
        _splitRatio = 0.58;
        _bentoTopRatio = 0.53;
        _primaryOnRight = NO;
        _autoHideDock = YES;
        _slotPrimaryKind = CPSPresetSlotNativeApp;
        _primaryBundleID = @"com.google.Maps";
        _slotSecondaryKind = CPSPresetSlotInfoWidget;
        _secondaryBundleID = @"";
        _slotTertiaryKind = CPSPresetSlotMusicWidget;
        _tertiaryBundleID = @"";
        _infoFieldMask = kCPSInfoFieldMaskAll;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    CPSFavoritePreset *c = [[[self class] allocWithZone:zone] init];
    c.presetID = self.presetID;
    c.name = self.name;
    c.style = self.style;
    c.splitRatio = self.splitRatio;
    c.bentoTopRatio = self.bentoTopRatio;
    c.primaryOnRight = self.primaryOnRight;
    c.autoHideDock = self.autoHideDock;
    c.slotPrimaryKind = self.slotPrimaryKind;
    c.primaryBundleID = self.primaryBundleID;
    c.slotSecondaryKind = self.slotSecondaryKind;
    c.secondaryBundleID = self.secondaryBundleID;
    c.slotTertiaryKind = self.slotTertiaryKind;
    c.tertiaryBundleID = self.tertiaryBundleID;
    c.infoFieldMask = self.infoFieldMask;
    return c;
}

+ (instancetype)defaultBentoSamplePreset {
    CPSFavoritePreset *p = [[CPSFavoritePreset alloc] init];
    p.presetID = @"default-bento-1";
    p.name = @"Mẫu Bento";
    p.style = CPSPresetLayoutStyleBento3;
    p.splitRatio = 0.58;
    p.bentoTopRatio = 0.53;
    p.primaryOnRight = NO;
    p.autoHideDock = YES;
    p.slotPrimaryKind = CPSPresetSlotNativeApp;
    p.primaryBundleID = @"com.google.Maps";
    p.slotSecondaryKind = CPSPresetSlotInfoWidget;
    p.secondaryBundleID = @"";
    p.slotTertiaryKind = CPSPresetSlotMusicWidget;
    p.tertiaryBundleID = @"";
    p.infoFieldMask = kCPSInfoFieldMaskAll;
    return p;
}

+ (instancetype)newEmptyPresetWithIndex:(NSInteger)index {
    CPSFavoritePreset *p = [[CPSFavoritePreset alloc] init];
    p.presetID = [[NSUUID UUID] UUIDString];
    p.name = [NSString stringWithFormat:@"Mẫu %ld", (long)MAX(1, index)];
    p.style = CPSPresetLayoutStyleBento3;
    p.splitRatio = 0.58;
    p.bentoTopRatio = 0.53;
    p.primaryOnRight = NO;
    p.autoHideDock = YES;
    p.slotPrimaryKind = CPSPresetSlotNativeApp;
    p.primaryBundleID = @"com.google.Maps";
    p.slotSecondaryKind = CPSPresetSlotInfoWidget;
    p.secondaryBundleID = @"";
    p.slotTertiaryKind = CPSPresetSlotMusicWidget;
    p.tertiaryBundleID = @"";
    p.infoFieldMask = kCPSInfoFieldMaskAll;
    return p;
}

- (void)sanitizeInPlace {
    if (!self.presetID.length) self.presetID = [[NSUUID UUID] UUIDString];
    NSString *trimmed = [self.name ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) trimmed = @"Mẫu yêu thích";
    if (trimmed.length > 22) trimmed = [trimmed substringToIndex:22];
    self.name = trimmed;

    if (self.style < CPSPresetLayoutStyleHybrid || self.style > CPSPresetLayoutStyleBento3) {
        self.style = CPSPresetLayoutStyleBento3;
    }
    self.splitRatio = MIN(MAX(self.splitRatio, 0.35), 0.72);
    self.bentoTopRatio = MIN(MAX(self.bentoTopRatio, 0.35), 0.65);

    if (self.style == CPSPresetLayoutStyleBento3 || self.style == CPSPresetLayoutStyleHybrid) {
        self.slotPrimaryKind = CPSPresetSlotNativeApp;
    } else {
        // Dual split: no native CarPlay slot
        if (self.slotPrimaryKind == CPSPresetSlotNativeApp) {
            self.slotPrimaryKind = CPSPresetSlotUIPhoneApp;
        }
    }
    if (self.slotSecondaryKind == CPSPresetSlotNativeApp ||
        self.slotSecondaryKind > CPSPresetSlotMusicWidget) {
        self.slotSecondaryKind = CPSPresetSlotUIPhoneApp;
    }
    if (self.slotTertiaryKind == CPSPresetSlotNativeApp ||
        self.slotTertiaryKind > CPSPresetSlotMusicWidget) {
        self.slotTertiaryKind = CPSPresetSlotMusicWidget;
    }

    if (!self.primaryBundleID) self.primaryBundleID = @"";
    if (!self.secondaryBundleID) self.secondaryBundleID = @"";
    if (!self.tertiaryBundleID) self.tertiaryBundleID = @"";

    // Prevent hosting the exact same UI Phone app scene in two panes simultaneously
    if (self.style == CPSPresetLayoutStyleDual &&
        self.slotPrimaryKind == CPSPresetSlotUIPhoneApp &&
        self.slotSecondaryKind == CPSPresetSlotUIPhoneApp &&
        self.primaryBundleID.length > 0 &&
        [self.primaryBundleID.lowercaseString isEqualToString:self.secondaryBundleID.lowercaseString]) {
        self.secondaryBundleID = @"";
    }
    if (self.style == CPSPresetLayoutStyleBento3 &&
        self.slotSecondaryKind == CPSPresetSlotUIPhoneApp &&
        self.slotTertiaryKind == CPSPresetSlotUIPhoneApp &&
        self.secondaryBundleID.length > 0 &&
        [self.secondaryBundleID.lowercaseString isEqualToString:self.tertiaryBundleID.lowercaseString]) {
        self.tertiaryBundleID = @"";
    }

    self.infoFieldMask = (self.infoFieldMask & kCPSInfoFieldMaskAll);
}

+ (instancetype)presetFromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    CPSFavoritePreset *p = [[CPSFavoritePreset alloc] init];
    if ([dict[@"presetID"] isKindOfClass:[NSString class]]) p.presetID = dict[@"presetID"];
    if ([dict[@"name"] isKindOfClass:[NSString class]]) p.name = dict[@"name"];
    if (dict[@"style"] != nil) p.style = (CPSPresetLayoutStyle)[dict[@"style"] integerValue];
    if (dict[@"splitRatio"] != nil) p.splitRatio = [dict[@"splitRatio"] doubleValue];
    if (dict[@"bentoTopRatio"] != nil) p.bentoTopRatio = [dict[@"bentoTopRatio"] doubleValue];
    if (dict[@"primaryOnRight"] != nil) p.primaryOnRight = [dict[@"primaryOnRight"] boolValue];
    if (dict[@"autoHideDock"] != nil) p.autoHideDock = [dict[@"autoHideDock"] boolValue];
    if (dict[@"slotPrimaryKind"] != nil) p.slotPrimaryKind = (CPSPresetSlotKind)[dict[@"slotPrimaryKind"] integerValue];
    if ([dict[@"primaryBundleID"] isKindOfClass:[NSString class]]) p.primaryBundleID = dict[@"primaryBundleID"];
    if (dict[@"slotSecondaryKind"] != nil) p.slotSecondaryKind = (CPSPresetSlotKind)[dict[@"slotSecondaryKind"] integerValue];
    if ([dict[@"secondaryBundleID"] isKindOfClass:[NSString class]]) p.secondaryBundleID = dict[@"secondaryBundleID"];
    if (dict[@"slotTertiaryKind"] != nil) p.slotTertiaryKind = (CPSPresetSlotKind)[dict[@"slotTertiaryKind"] integerValue];
    if ([dict[@"tertiaryBundleID"] isKindOfClass:[NSString class]]) p.tertiaryBundleID = dict[@"tertiaryBundleID"];
    if (dict[@"infoFieldMask"] != nil) p.infoFieldMask = [dict[@"infoFieldMask"] unsignedIntValue];
    [p sanitizeInPlace];
    return p;
}

- (NSDictionary *)dictionaryRepresentation {
    [self sanitizeInPlace];
    return @{
        @"presetID": self.presetID ?: @"",
        @"name": self.name ?: @"Mẫu yêu thích",
        @"style": @(self.style),
        @"splitRatio": @(self.splitRatio),
        @"bentoTopRatio": @(self.bentoTopRatio),
        @"primaryOnRight": @(self.primaryOnRight),
        @"autoHideDock": @(self.autoHideDock),
        @"slotPrimaryKind": @(self.slotPrimaryKind),
        @"primaryBundleID": self.primaryBundleID ?: @"",
        @"slotSecondaryKind": @(self.slotSecondaryKind),
        @"secondaryBundleID": self.secondaryBundleID ?: @"",
        @"slotTertiaryKind": @(self.slotTertiaryKind),
        @"tertiaryBundleID": self.tertiaryBundleID ?: @"",
        @"infoFieldMask": @(self.infoFieldMask & kCPSInfoFieldMaskAll)
    };
}

- (NSString *)shortStyleTitle {
    switch (self.style) {
        case CPSPresetLayoutStyleHybrid: return @"Hybrid 2 Ô";
        case CPSPresetLayoutStyleDual:   return @"Chia đôi 2 Ô";
        case CPSPresetLayoutStyleBento3: return @"Bento 3 Ô";
    }
    return @"Bento 3 Ô";
}

@end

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

    _favoritePresets = @[ [CPSFavoritePreset defaultBentoSamplePreset] ];
    _autoLaunchPresetIndex = -1;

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
    _carPlayHiddenBundleIDs = @[];
    _carPlayAppOrderBundleIDs = @[];
    _cachedNativeCarPlayBundleIDs = @[];
    _standbyGreetingName = @"Tucson 2025";
    _standbyThemeIndex = 0;
    _standbyLightsEnabled = YES;
    _standbyMotion3DEnabled = YES;
    _standbyUseCustomCarPhoto = NO;
    _standbyBottomKind = CPSPresetSlotMusicWidget;
    _standbyBottomBundleID = @"com.google.ios.youtube";
    _excludedBundleIDs = @[
        @"com.netflix.Netflix",
        @"com.hulu.plus",
        @"com.amazon.aiv.AIVApp",
        @"com.disney.disneyplus"
    ];
}

static NSArray<NSString *> *CPSSanitizeUniqueStringArray(id raw) {
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id item in (NSArray *)raw) {
        if ([item isKindOfClass:[NSString class]]) {
            NSString *s = (NSString *)item;
            if (s.length > 0 && ![seen containsObject:s]) {
                [seen addObject:s];
                [clean addObject:s];
            }
        }
    }
    return [clean copy];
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

        if ([d[@"favoritePresets"] isKindOfClass:[NSArray class]]) {
            NSMutableArray<CPSFavoritePreset *> *parsed = [NSMutableArray array];
            for (id item in (NSArray *)d[@"favoritePresets"]) {
                CPSFavoritePreset *p = [CPSFavoritePreset presetFromDictionary:item];
                if (p) {
                    [parsed addObject:p];
                    if (parsed.count >= kCPSMaxFavoritePresets) break;
                }
            }
            _favoritePresets = [parsed copy];
        } else {
            _favoritePresets = @[ [CPSFavoritePreset defaultBentoSamplePreset] ];
        }
        if (d[@"autoLaunchPresetIndex"] != nil) {
            NSInteger idx = [d[@"autoLaunchPresetIndex"] integerValue];
            if (idx == kCPSAutoLaunchStandbySentinel || (idx >= 0 && idx < (NSInteger)_favoritePresets.count)) {
                _autoLaunchPresetIndex = idx;
            } else {
                _autoLaunchPresetIndex = -1;
            }
        } else {
            _autoLaunchPresetIndex = -1;
        }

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

        if (d[@"carPlayHiddenBundleIDs"] != nil) {
            _carPlayHiddenBundleIDs = CPSSanitizeUniqueStringArray(d[@"carPlayHiddenBundleIDs"]);
        } else {
            _carPlayHiddenBundleIDs = @[];
        }
        if (d[@"carPlayAppOrderBundleIDs"] != nil) {
            _carPlayAppOrderBundleIDs = CPSSanitizeUniqueStringArray(d[@"carPlayAppOrderBundleIDs"]);
        } else {
            _carPlayAppOrderBundleIDs = @[];
        }
        if (d[@"cachedNativeCarPlayBundleIDs"] != nil) {
            _cachedNativeCarPlayBundleIDs = CPSSanitizeUniqueStringArray(d[@"cachedNativeCarPlayBundleIDs"]);
        } else {
            _cachedNativeCarPlayBundleIDs = @[];
        }

        if ([d[@"standbyGreetingName"] isKindOfClass:[NSString class]]) {
            NSString *g = [(NSString *)d[@"standbyGreetingName"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            _standbyGreetingName = g.length ? g : @"Tucson 2025";
        }
        if (d[@"standbyThemeIndex"] != nil) {
            NSInteger ti = [d[@"standbyThemeIndex"] integerValue];
            _standbyThemeIndex = (ti >= 0 && ti <= 3) ? ti : 0;
        }
        if (d[@"standbyLightsEnabled"] != nil) _standbyLightsEnabled = [d[@"standbyLightsEnabled"] boolValue];
        if (d[@"standbyMotion3DEnabled"] != nil) _standbyMotion3DEnabled = [d[@"standbyMotion3DEnabled"] boolValue];
        if (d[@"standbyUseCustomCarPhoto"] != nil) _standbyUseCustomCarPhoto = [d[@"standbyUseCustomCarPhoto"] boolValue];
        if (d[@"standbyBottomKind"] != nil) {
            NSInteger bk = [d[@"standbyBottomKind"] integerValue];
            if (bk == CPSPresetSlotUIPhoneApp || bk == CPSPresetSlotInfoWidget || bk == CPSPresetSlotMusicWidget) {
                _standbyBottomKind = (CPSPresetSlotKind)bk;
            } else {
                _standbyBottomKind = CPSPresetSlotMusicWidget;
            }
        }
        if ([d[@"standbyBottomBundleID"] isKindOfClass:[NSString class]]) {
            _standbyBottomBundleID = d[@"standbyBottomBundleID"];
        }

        if (d[@"debugOnMainScreen"] != nil) _debugOnMainScreen = [d[@"debugOnMainScreen"] boolValue];
        if ([d[@"excludedBundleIDs"] isKindOfClass:[NSArray class]]) _excludedBundleIDs = d[@"excludedBundleIDs"];
    }
}

- (NSDictionary *)dictionaryRepresentation {
    @synchronized (self) {
        NSMutableArray<NSDictionary *> *presetDicts = [NSMutableArray array];
        for (CPSFavoritePreset *p in (self.favoritePresets ?: @[])) {
            if ([p isKindOfClass:[CPSFavoritePreset class]]) {
                [presetDicts addObject:[p dictionaryRepresentation]];
                if (presetDicts.count >= kCPSMaxFavoritePresets) break;
            }
        }
        NSInteger safeAutoIdx = (self.autoLaunchPresetIndex == kCPSAutoLaunchStandbySentinel ||
                                 (self.autoLaunchPresetIndex >= 0 && self.autoLaunchPresetIndex < (NSInteger)presetDicts.count))
                              ? self.autoLaunchPresetIndex : -1;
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
            @"favoritePresets": presetDicts,
            @"autoLaunchPresetIndex": @(safeAutoIdx),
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
            @"carPlayHiddenBundleIDs": self.carPlayHiddenBundleIDs ?: @[],
            @"carPlayAppOrderBundleIDs": self.carPlayAppOrderBundleIDs ?: @[],
            @"cachedNativeCarPlayBundleIDs": self.cachedNativeCarPlayBundleIDs ?: @[],
            @"standbyGreetingName": self.standbyGreetingName ?: @"Tucson 2025",
            @"standbyThemeIndex": @(self.standbyThemeIndex),
            @"standbyLightsEnabled": @(self.standbyLightsEnabled),
            @"standbyMotion3DEnabled": @(self.standbyMotion3DEnabled),
            @"standbyUseCustomCarPhoto": @(self.standbyUseCustomCarPhoto),
            @"standbyBottomKind": @(self.standbyBottomKind),
            @"standbyBottomBundleID": self.standbyBottomBundleID ?: @"",
            @"debugOnMainScreen": @(self.debugOnMainScreen),
            @"excludedBundleIDs": self.excludedBundleIDs ?: @[]
        };
    }
}

- (void)saveCarPlayAppVisibilityHidden:(NSArray<NSString *> *)hiddenIDs
                                 order:(NSArray<NSString *> *)orderedIDs {
    @synchronized (self) {
        self.carPlayHiddenBundleIDs = CPSSanitizeUniqueStringArray(hiddenIDs);
        self.carPlayAppOrderBundleIDs = CPSSanitizeUniqueStringArray(orderedIDs);
    }
    [self save];
}

- (void)updateCachedNativeCarPlayBundleIDsSilently:(NSSet<NSString *> *)bundleIDs {
    if (!bundleIDs.count) return;
    NSArray<NSString *> *sortedNew = [[bundleIDs allObjects] sortedArrayUsingSelector:@selector(compare:)];
    @synchronized (self) {
        NSArray<NSString *> *curSorted = [(self.cachedNativeCarPlayBundleIDs ?: @[]) sortedArrayUsingSelector:@selector(compare:)];
        if ([curSorted isEqualToArray:sortedNew]) return;
        self.cachedNativeCarPlayBundleIDs = sortedNew;
        NSString *dir = [kCPSPreferencesPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        [[self dictionaryRepresentation] writeToFile:kCPSPreferencesPath atomically:YES];
    }
}

- (void)saveFavoritePresets:(NSArray<CPSFavoritePreset *> *)presets {
    @synchronized (self) {
        NSMutableArray<CPSFavoritePreset *> *clean = [NSMutableArray array];
        for (CPSFavoritePreset *p in (presets ?: @[])) {
            if ([p isKindOfClass:[CPSFavoritePreset class]]) {
                CPSFavoritePreset *c = [p copy];
                [c sanitizeInPlace];
                [clean addObject:c];
                if (clean.count >= kCPSMaxFavoritePresets) break;
            }
        }
        self.favoritePresets = [clean copy];
        if (self.autoLaunchPresetIndex >= (NSInteger)clean.count) {
            self.autoLaunchPresetIndex = -1;
        }
    }
    [self save];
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

static NSCache<NSString *, UIImage *> *CPSAppIconCache(void) {
    static NSCache<NSString *, UIImage *> *sCache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sCache = [[NSCache alloc] init];
        sCache.countLimit = 48;
        sCache.totalCostLimit = 4 * 1024 * 1024;
    });
    return sCache;
}

UIImage *CPSCachedAppIconForBundleID(NSString *bundleID) {
    if (!bundleID.length) return nil;
    UIImage *cached = [CPSAppIconCache() objectForKey:bundleID];
    if (cached) return cached;

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([[UIImage class] respondsToSelector:iconSel]) {
        // Decode at @2x instead of @3x: cuts icon RAM by 55% while staying razor-sharp on CarPlay displays
        UIImage *icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(
            [UIImage class], iconSel, bundleID, 2, 2.0);
        if (icon) {
            NSUInteger cost = (NSUInteger)(icon.size.width * icon.scale * icon.size.height * icon.scale * 4.0);
            [CPSAppIconCache() setObject:icon forKey:bundleID cost:MAX((NSUInteger)8192, cost)];
            return icon;
        }
    }
    return nil;
}

void CPSPurgeCachedAppIcons(void) {
    [CPSAppIconCache() removeAllObjects];
}
