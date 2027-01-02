#pragma once

#import "CPSCommon.h"
#import "CPSPaneController.h"
#import "CPSAppPickerView.h"
#import "CPSUnifiedHomeView.h"
#import "CPSCinemaControlBarView.h"
#import "CPSOnCarKeyboardView.h"
#import "CPSCustomDockView.h"
#import "CPSTrafficHUDView.h"
#import "CPSBentoWidgetCardView.h"
#import "CPSStandbyView.h"

@class CPSSplitRootWindow;

@protocol CPSSplitRootWindowDelegate <NSObject>
- (void)splitRootWindow:(CPSSplitRootWindow *)window didChangeSplitRatio:(CGFloat)ratio;
- (void)splitRootWindowDidRequestSwapPanes:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window
      didSelectBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target;
- (void)splitRootWindow:(CPSSplitRootWindow *)window
    didSelectWidgetKind:(CPSPresetSlotKind)widgetKind
                 target:(CPSPickerTarget)target;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSelectFavoritePresetAtIndex:(NSInteger)presetIndex;
- (void)splitRootWindowDidRequestExitSplit:(CPSSplitRootWindow *)window;
- (void)splitRootWindowDidRequestKillBackgroundMaps:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSetCinemaFullscreen:(BOOL)fullscreen;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didRequestMediaCommand:(NSString *)command;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSendKeyboardCommand:(NSString *)cmd toBundleID:(NSString *)bundleID;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didTapDockAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didLongPressDockAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName;
- (void)splitRootWindowDidTapDockHome:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didMoveHUDToNormalizedPoint:(CGPoint)normCenter;
- (void)splitRootWindowDidRequestCycleHUDSource:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSelectLayoutModeFromMenu:(CPSLayoutMode)mode;
- (void)splitRootWindow:(CPSSplitRootWindow *)window
didTapUnifiedHomeAppBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
        isNativeCarPlay:(BOOL)isNativeCarPlay;
- (void)splitRootWindow:(CPSSplitRootWindow *)window
didChooseUnifiedHomeTargetForBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target
           launchNative:(BOOL)launchNative;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didChangeCarPlayDockInsets:(UIEdgeInsets)insets;
@end

@interface CPSSplitRootWindow : NSObject <CPSAppPickerViewDelegate, CPSUnifiedHomeViewDelegate, CPSCustomDockViewDelegate, CPSTrafficHUDViewDelegate, CPSBentoWidgetCardViewDelegate, CPSStandbyViewDelegate>

@property (nonatomic, weak) id<CPSSplitRootWindowDelegate> delegate;
@property (nonatomic, strong, readonly) UIWindow *nativeWindow;
@property (nonatomic, assign, readonly) BOOL isDebugMainScreen;

@property (nonatomic, assign) CPSLayoutMode layoutMode;
@property (nonatomic, assign) BOOL hybridNativeOnRight; // NO: Native CarPlay Left + UI/Bento Right; YES: UI/Bento Left + Native CarPlay Right
@property (nonatomic, assign) BOOL nativeCarPlayShowingApp;
@property (nonatomic, assign) BOOL unifiedHomeVisible;
@property (nonatomic, assign, readonly) BOOL keyboardVisible;
@property (nonatomic, assign) BOOL cinemaFullscreenActive;
@property (nonatomic, assign) CPSCinemaZoomMode cinemaZoomMode;
@property (nonatomic, assign) CGFloat splitRatio;       // 0.25 .. 0.75
@property (nonatomic, assign) CGFloat bentoTopRatio;    // 0.35 .. 0.65 (default 0.53)
@property (nonatomic, assign) NSInteger activePresetIndex; // -1 = none, 0..2 = Mẫu 1..3
@property (nonatomic, assign) BOOL presetAutoHideDock;
@property (nonatomic, assign) CPSPresetSlotKind slotAKind; // BentoTop / Hybrid UI / Dual Left
@property (nonatomic, assign) CPSPresetSlotKind slotBKind; // BentoBottom / Dual Right / Standby Bottom
@property (nonatomic, assign) uint32_t activeInfoFieldMask;

@property (nonatomic, assign) CGRect carContentFrame;   // exact CarPlay area excluding native CarPlay Dock
@property (nonatomic, assign) CGRect carFullBounds;     // full visible CarPlay area (used in Cinema Fullscreen)
@property (nonatomic, assign) BOOL dockOnRight;

@property (nonatomic, strong, readonly) CPSPaneController *leftPane;
@property (nonatomic, strong, readonly) CPSPaneController *rightPane;
@property (nonatomic, strong, readonly) CPSPaneController *bottomPane;
@property (nonatomic, strong, readonly) CPSBentoWidgetCardView *widgetCardA;
@property (nonatomic, strong, readonly) CPSBentoWidgetCardView *widgetCardB;
@property (nonatomic, strong, readonly) CPSStandbyView *standbyView;
@property (nonatomic, strong, readonly) CPSUnifiedHomeView *unifiedHomeView;
@property (nonatomic, strong, readonly) CPSCinemaControlBarView *cinemaBar;
@property (nonatomic, strong, readonly) CPSOnCarKeyboardView *keyboardView;
@property (nonatomic, strong, readonly) CPSCustomDockView *dockView;
@property (nonatomic, strong, readonly) CPSTrafficHUDView *trafficHUDView;

- (instancetype)initWithDisplayConfiguration:(id)displayConfiguration
                           debugOnMainScreen:(BOOL)debugOnMainScreen;

- (void)show;
- (void)hideAndDestroy;
- (void)updateCarPlayMetricsContentFrame:(CGRect)contentFrame
                              fullBounds:(CGRect)fullBounds
                               dockRight:(BOOL)dockRight;
- (void)reloadDockAndHUDFromPreferences;
- (void)reloadUnifiedHomeAppsWithNativeBundleIDs:(NSSet<NSString *> *)nativeBundleIDs;
- (void)setUnifiedHomeVisible:(BOOL)visible animated:(BOOL)animated;
- (void)relayoutAnimated:(BOOL)animated;

- (void)presentAppPickerForTarget:(CPSPickerTarget)target;
- (void)dismissAppPicker;
- (void)dismissLayoutMenu;
- (void)setCinemaFullscreen:(BOOL)fullscreen animated:(BOOL)animated;
- (void)cycleCinemaZoomMode;

- (void)showKeyboardForBundleID:(NSString *)bundleID appName:(NSString *)appName previewText:(NSString *)text;
- (void)updateKeyboardPreviewForBundleID:(NSString *)bundleID text:(NSString *)text;
- (void)hideKeyboard;

@end
