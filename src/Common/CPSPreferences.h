#pragma once

#import "CPSCommon.h"
#import "CPSQCVNSignRenderer.h"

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

// Testing & Diagnostics
@property (nonatomic, assign) BOOL debugOnMainScreen;                  // NO (Desk Simulator)
@property (nonatomic, copy) NSArray<NSString *> *excludedBundleIDs;    // DRM apps (Netflix/AppleTV+/Disney+)

@end
