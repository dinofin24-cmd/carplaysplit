#pragma once

#import "CPSCommon.h"
#import "CPSPreferences.h"

@class CPSStandbyView;

@protocol CPSStandbyViewDelegate <NSObject>
@optional
- (void)standbyViewDidRequestToggleDock:(CPSStandbyView *)standbyView;
- (void)standbyView:(CPSStandbyView *)standbyView didChangeThemeIndex:(NSInteger)themeIndex;
- (void)standbyView:(CPSStandbyView *)standbyView didToggleLights:(BOOL)lightsEnabled;
- (void)standbyView:(CPSStandbyView *)standbyView didToggleMotion3D:(BOOL)motion3DEnabled;
- (void)standbyView:(CPSStandbyView *)standbyView didToggleCustomPhoto:(BOOL)useCustomPhoto;
- (void)standbyViewDidInteract:(CPSStandbyView *)standbyView;
@end

@interface CPSStandbyView : UIView

@property (nonatomic, weak) id<CPSStandbyViewDelegate> delegate;

/// Pure geometry helper returning the exact bottom-right Entertainment card frame in superview coordinates
/// without forcing a synchronous layoutIfNeeded pass during animated transitions.
+ (CGRect)rightBottomSlotFrameForStandbyFrame:(CGRect)standbyFrame;

/// Frame (in this view's superview coordinate space) reserved for the bottom-right Entertainment card
/// (either Music Now Playing widgetCardB or UI Phone bottomPane).
@property (nonatomic, assign, readonly) CGRect rightBottomSlotFrameInSuperview;

/// Starts/stops timers and lightweight 2.5D floating animation so hidden Standby consumes 0% CPU.
- (void)setActiveVisible:(BOOL)visible;
- (void)reloadFromPreferences;
- (void)refreshNow;
- (void)stopTimers;

@end
