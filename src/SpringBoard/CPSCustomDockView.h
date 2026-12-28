#pragma once

#import "CPSCommon.h"

@class CPSCustomDockView;

@protocol CPSCustomDockViewDelegate <NSObject>
- (void)dockView:(CPSCustomDockView *)dock didTapAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName;
- (void)dockView:(CPSCustomDockView *)dock didLongPressAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName;
- (void)dockViewDidTapHome:(CPSCustomDockView *)dock;
- (void)dockViewDidLongPressHome:(CPSCustomDockView *)dock;
@end

@interface CPSCustomDockView : UIView

@property (nonatomic, weak) id<CPSCustomDockViewDelegate> delegate;
@property (nonatomic, assign) CPSDockPosition dockPosition;

/// Preferred bar thickness (width for Left/Right, height for Top/Bottom) for the given container bounds.
+ (CGFloat)preferredThicknessForPosition:(CPSDockPosition)pos containerBounds:(CGRect)bounds;

- (void)reloadPinnedAppsFromPreferences;
- (void)updateActiveHostedBundleIDs:(NSSet<NSString *> *)activeBundleIDs splitVisible:(BOOL)splitVisible;
- (void)refreshClockAndThermal;
- (void)stopTimers;

@end
