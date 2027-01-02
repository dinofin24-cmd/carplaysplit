#pragma once

#import "CPSCommon.h"
#import "CPSQCVNSignRenderer.h"

#define kCPSMaxFavoritePresets 3

@interface CPSFavoritePreset : NSObject <NSCopying>

@property (nonatomic, copy) NSString *presetID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) CPSPresetLayoutStyle style;       // Hybrid / Dual / Bento3
@property (nonatomic, assign) CGFloat splitRatio;               // 0.35 .. 0.72 (default 0.58 for Bento3, 0.50 otherwise)
@property (nonatomic, assign) CGFloat bentoTopRatio;            // 0.35 .. 0.65 (default 0.53)
@property (nonatomic, assign) BOOL primaryOnRight;              // NO = Large/Left pane on Left, YES = on Right
@property (nonatomic, assign) BOOL autoHideDock;                // YES by default for Bento3

@property (nonatomic, assign) CPSPresetSlotKind slotPrimaryKind;
@property (nonatomic, copy) NSString *primaryBundleID;

@property (nonatomic, assign) CPSPresetSlotKind slotSecondaryKind;
@property (nonatomic, copy) NSString *secondaryBundleID;

@property (nonatomic, assign) CPSPresetSlotKind slotTertiaryKind;
@property (nonatomic, copy) NSString *tertiaryBundleID;

@property (nonatomic, assign) uint32_t infoFieldMask;           // CPSInfoFieldMask (default kCPSInfoFieldMaskAll)

+ (instancetype)defaultBentoSamplePreset;
+ (instancetype)newEmptyPresetWithIndex:(NSInteger)index;
+ (instancetype)presetFromDictionary:(NSDictionary *)dict;
- (NSDictionary *)dictionaryRepresentation;
- (void)sanitizeInPlace;
- (NSString *)shortStyleTitle;

@end

@interface CPSPreferences : NSObject

+ (instancetype)sharedInstance;
- (void)reload;
- (void)save;
- (void)updateValue:(id)value forKey:(NSString *)key;
- (BOOL)isHUDSignEnabled:(CPSHUDSignType)type;
- (void)setHUDSign:(CPSHUDSignType)type enabled:(BOOL)enabled;
- (void)setAllHUDSignsEnabled:(BOOL)enabled;
- (void)resetHUDPositionToDefault;

- (CGFloat)effectiveContentScaleForBundleID:(NSString *)bundleID;
- (BOOL)hasCustomContentScaleForBundleID:(NSString *)bundleID;
- (void)setCustomContentScale:(CGFloat)scale forBundleID:(NSString *)bundleID; // <= 0 clears custom override
- (void)resetAllPerAppContentScales;

// Favorite Presets (Up to 3 user-customizable presets: Hybrid / Dual / Bento 3-Pane)
@property (nonatomic, copy) NSArray<CPSFavoritePreset *> *favoritePresets;
@property (nonatomic, assign) NSInteger autoLaunchPresetIndex;       // -1 = Trang chủ, 0..2 = Mẫu 1..3
- (void)saveFavoritePresets:(NSArray<CPSFavoritePreset *> *)presets;

// Core Split & Layout (Optimized defaults for iPhone 11 / 11 Pro Max)
@property (nonatomic, assign) BOOL enabled;                          // YES
@property (nonatomic, assign) CPSLayoutMode defaultLayoutMode;       // HybridLeftNative (lightest RAM!)
@property (nonatomic, assign) CGFloat defaultSplitRatio;             // 0.50 (25%..75%)
@property (nonatomic, assign) CGFloat contentScale;                  // 0.50 .. 1.50 (default 1.00 = 100%)
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *perAppContentScales; // bundleID -> 0.50..1.50
@property (nonatomic, assign) BOOL preferNativeSceneResize;          // YES
@property (nonatomic, copy) NSString *defaultLeftBundleID;           // com.google.ios.youtube
@property (nonatomic, copy) NSString *defaultRightBundleID;          // com.google.Maps
@property (nonatomic, copy) NSString *preferredCinemaBundleID;       // com.google.ios.youtube

// iPhone 11 Pro Max (@3x OLED + 4GB RAM) Power & Thermal Optimizers
@property (nonatomic, assign) BOOL gpu3xThermalCapEnabled;           // YES (logicalH <= 680pt + 24/30 FPS cap)
@property (nonatomic, assign) BOOL deepMapFreezeEnabled;             // YES (0 FPS GPU + 0% GPS when map hidden)
@property (nonatomic, assign) BOOL oledPostLockGPUUnblank;           // YES (BKSDisplayServicesSetScreenBlanked(0) after 1.2s backlight OFF)
@property (nonatomic, assign) BOOL autoDimPhoneOnCarPlay;            // YES (auto dim after 15s)

// Driving Experience
@property (nonatomic, assign) BOOL smartAudioMixEnabled;             // YES (Mix+Duck ONLY on Nav apps -> preserves steering wheel controls!)
@property (nonatomic, assign) BOOL wirelessAndCameraFixEnabled;      // YES (isCaptured=NO, AirPlay fix, 360/Reverse cam auto-resume)
@property (nonatomic, assign) BOOL onCarKeyboardEnabled;             // YES (touch keyboard on car screen)
@property (nonatomic, assign) BOOL cinemaFullscreenEnabled;          // YES (1-screen Full-Screen + ← Return button)

// Customizable 4-Position Dock (Default: Left vertical)
@property (nonatomic, assign) BOOL dockEnabled;                        // YES
@property (nonatomic, assign) BOOL dockAutoHideEnabled;                // NO (swipe from dock edge to reveal, screen fills space when hidden)
@property (nonatomic, assign) CPSDockPosition dockPosition;            // CPSDockPositionLeft
@property (nonatomic, copy) NSArray<NSString *> *dockBundleIDs;        // 4 user-chosen pinned apps

// Glass-Pill Traffic Alert HUD (Vietmap LIVE / GOFA / Waze)
@property (nonatomic, assign) BOOL hudEnabled;                         // YES (synced with speedBubbleEnabled)
@property (nonatomic, assign) CPSHUDSource hudSource;                  // CPSHUDSourceAuto
@property (nonatomic, assign) CGFloat hudPosX;                         // 0.0 .. 1.0 (default 0.50)
@property (nonatomic, assign) CGFloat hudPosY;                         // 0.0 .. 1.0 (default 0.08)
@property (nonatomic, assign) CGFloat hudScale;                        // 0.50 .. 2.00 (50% .. 200%, default 1.00)
@property (nonatomic, assign) NSInteger hudDistanceOffsetMeters;       // -50 .. +50m (default -20m to compensate VietMap GPS lag)
@property (nonatomic, assign) BOOL hudDebugLogEnabled;                 // NO (diagnostic log for Vietmap/GOFA/Waze)
@property (nonatomic, assign) uint32_t hudEnabledSignMask;             // 0xFFFF (all 16 QCVN signs ON by default)
@property (nonatomic, assign) BOOL hudLaneGuidanceEnabled;             // YES (R411 lane bar below HUD)
@property (nonatomic, assign) BOOL hudOverspeedFlashEnabled;           // YES (red border flash when overspeeding)

// Optional (Default OFF to save RAM/battery on 4GB A13)
@property (nonatomic, assign) BOOL youtubeIPad2ColEnabled;             // NO (default OFF)
@property (nonatomic, assign) BOOL speedBubbleEnabled;                 // Alias for hudEnabled

// CarPlay Home & App Picker Manager (Show/Hide + Drag-to-Reorder)
@property (nonatomic, copy) NSArray<NSString *> *carPlayHiddenBundleIDs;       // Hidden from Unified Home & in-car App Picker
@property (nonatomic, copy) NSArray<NSString *> *carPlayAppOrderBundleIDs;     // Custom user order (0..7 = Page 1, 8..15 = Page 2...)
@property (nonatomic, copy) NSArray<NSString *> *cachedNativeCarPlayBundleIDs; // Last native CarPlay bundle IDs reported by CarPlayApp

// 3D Standby Screen (Tucson 2025 White + Weather/AQI + Entertainment Slot)
@property (nonatomic, copy) NSString *standbyGreetingName;                     // Default: @"Tucson 2025"
@property (nonatomic, assign) NSInteger standbyThemeIndex;                     // 0=Midnight Sapphire, 1=Aurora Violet, 2=OLED Titanium, 3=Sunset Amber
@property (nonatomic, assign) BOOL standbyLightsEnabled;                       // YES (glowing LED DRLs + floor underglow)
@property (nonatomic, assign) BOOL standbyMotion3DEnabled;                     // YES (subtle 2.5D floating & ambient sheen)
@property (nonatomic, assign) BOOL standbyUseCustomCarPhoto;                   // NO (uses built-in 2025 Tucson White 3D PNG)
@property (nonatomic, assign) CPSPresetSlotKind standbyBottomKind;             // CPSPresetSlotMusicWidget or CPSPresetSlotUIPhoneApp
@property (nonatomic, copy) NSString *standbyBottomBundleID;                   // Default: @"com.google.ios.youtube"

// Testing & Diagnostics
@property (nonatomic, assign) BOOL debugOnMainScreen;                  // NO (Desk Simulator)
@property (nonatomic, copy) NSArray<NSString *> *excludedBundleIDs;    // DRM apps (Netflix/AppleTV+/Disney+)

- (void)saveCarPlayAppVisibilityHidden:(NSArray<NSString *> *)hiddenIDs
                                 order:(NSArray<NSString *> *)orderedIDs;
- (void)updateCachedNativeCarPlayBundleIDsSilently:(NSSet<NSString *> *)bundleIDs;

@end

UIImage *CPSCachedAppIconForBundleID(NSString *bundleID);
void CPSPurgeCachedAppIcons(void);
