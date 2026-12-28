#pragma once

#import "CPSCommon.h"

@class CPSTrafficHUDView;

@protocol CPSTrafficHUDViewDelegate <NSObject>
- (void)trafficHUDView:(CPSTrafficHUDView *)hud didMoveToNormalizedPoint:(CGPoint)normCenter;
- (void)trafficHUDViewDidRequestCycleSource:(CPSTrafficHUDView *)hud;
@end

@interface CPSTrafficHUDView : UIView

@property (nonatomic, weak) id<CPSTrafficHUDViewDelegate> delegate;
@property (nonatomic, assign) CPSHUDSource configuredSource;
@property (nonatomic, assign) BOOL compactMode;

/// Updates live speed (km/h, <0 means no GPS lock), QCVN speed limit (0 means none),
/// alert type/title, distance in meters (0 means none), and short source tag ("VM", "GF", "WZ", "GPS").
- (void)updateSpeedKmh:(NSInteger)speedKmh
            speedLimit:(NSInteger)speedLimit
             alertCode:(NSString *)alertCode
            alertTitle:(NSString *)alertTitle
        distanceMeters:(NSInteger)distanceMeters
             sourceTag:(NSString *)sourceTag;

/// Shows a short 2.2s status pill notice (e.g. when cycling HUD source on screen).
- (void)showTemporaryNotice:(NSString *)notice sourceTag:(NSString *)sourceTag;

/// Runs a 10-second realistic traffic alert preview (Vietmap QCVN 60 + Speed/Red-Light Camera + Overspeed flash).
- (void)runDemoPreview;

/// Computes ideal pill size for current content and bounds.
- (CGSize)preferredPillSizeForContainerBounds:(CGRect)containerBounds;

- (void)stopTimers;

@end
