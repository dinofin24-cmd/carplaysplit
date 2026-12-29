#pragma once

#import "CPSCommon.h"
#import "CPSQCVNSignRenderer.h"

@class CPSTrafficHUDView;

@protocol CPSTrafficHUDViewDelegate <NSObject>
- (void)trafficHUDView:(CPSTrafficHUDView *)hud didMoveToNormalizedPoint:(CGPoint)normCenter;
- (void)trafficHUDViewDidRequestCycleSource:(CPSTrafficHUDView *)hud;
@end

@interface CPSTrafficHUDView : UIView

@property (nonatomic, weak) id<CPSTrafficHUDViewDelegate> delegate;
@property (nonatomic, assign) CPSHUDSource configuredSource;
@property (nonatomic, assign) uint32_t enabledSignMask;
@property (nonatomic, assign) BOOL laneGuidanceEnabled;
@property (nonatomic, assign) BOOL overspeedFlashEnabled;
@property (nonatomic, assign) CGFloat hudScale;
@property (nonatomic, assign) NSInteger distanceOffsetMeters;
@property (nonatomic, assign) BOOL compactMode;

/// Updates live speed (km/h, <0 means no GPS lock), QCVN speed limit (0 unchanged, <0 clear),
/// upcoming traffic alert (code, optional numeric badgeValue e.g. 80 for next_speed, distanceMeters),
/// and short source tag ("VM", "GF", "WZ", "GPS").
- (void)updateSpeedKmh:(NSInteger)speedKmh
            speedLimit:(NSInteger)speedLimit
             alertCode:(NSString *)alertCode
            alertTitle:(NSString *)alertTitle
        distanceMeters:(NSInteger)distanceMeters
            badgeValue:(NSInteger)badgeValue
             sourceTag:(NSString *)sourceTag;

/// Clears an active alert category immediately (e.g. when car has passed a camera or speed zone).
- (void)clearAlertCode:(NSString *)alertCode;

/// Atomically synchronizes speed, speed limit, and the exact current list of active alerts
/// (`code:dist:badge:sticky;...`; empty string clears all signs immediately without waiting for TTL).
- (void)syncSpeedKmh:(NSInteger)speedKmh
          speedLimit:(NSInteger)speedLimit
          alertsSpec:(NSString *)alertsSpec
           sourceTag:(NSString *)sourceTag;

/// Updates optional bottom R411 lane guidance pill (e.g. "SL:1,S:1,SR:1"; empty/nil clears it).
- (void)updateLaneGuidanceSpec:(NSString *)laneSpec;

/// Shows a short 2.2s status pill notice (e.g. when cycling HUD source on screen).
- (void)showTemporaryNotice:(NSString *)notice sourceTag:(NSString *)sourceTag;

/// Runs an 11-second showcase demo matching the frosted-glass QCVN multi-sign + R411 lane guidance HUD.
- (void)runDemoPreview;

/// Computes ideal bounding size (main frosted pill + optional bottom R411 lane pill) for containerBounds.
- (CGSize)preferredPillSizeForContainerBounds:(CGRect)containerBounds;

- (void)applyPreferencesSource:(CPSHUDSource)source
               enabledSignMask:(uint32_t)mask
                  laneGuidance:(BOOL)lanes
                overspeedFlash:(BOOL)flash
                      hudScale:(CGFloat)scale;

/// Thread-safe background-friendly ImageIO downsampler (<=140px) & bounded NSCache for authentic VietMap Live PNG icons.
+ (BOOL)storeOriginalPNGData:(NSData *)pngData forIconKey:(NSString *)iconKey;
+ (UIImage *)cachedOriginalIconForKey:(NSString *)iconKey;
+ (void)purgeOriginalIconCache;

/// Refreshes any visible alert slot matching iconKey once its authentic PNG finishes decoding.
- (void)refreshIconIfShowingKey:(NSString *)iconKey;

- (void)clearSignImageCache;
- (void)stopTimers;

@end
