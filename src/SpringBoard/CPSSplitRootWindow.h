#pragma once

#import "CPSCommon.h"
#import "CPSPaneController.h"
#import "CPSAppPickerView.h"
#import "CPSCinemaControlBarView.h"
#import "CPSOnCarKeyboardView.h"

@class CPSSplitRootWindow;

@protocol CPSSplitRootWindowDelegate <NSObject>
- (void)splitRootWindow:(CPSSplitRootWindow *)window didChangeSplitRatio:(CGFloat)ratio;
- (void)splitRootWindowDidRequestSwapPanes:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window
      didSelectBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target;
- (void)splitRootWindowDidRequestExitSplit:(CPSSplitRootWindow *)window;
- (void)splitRootWindowDidRequestKillBackgroundMaps:(CPSSplitRootWindow *)window;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSetCinemaFullscreen:(BOOL)fullscreen;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didRequestMediaCommand:(NSString *)command;
- (void)splitRootWindow:(CPSSplitRootWindow *)window didSendKeyboardCommand:(NSString *)cmd toBundleID:(NSString *)bundleID;
@end

@interface CPSSplitRootWindow : NSObject <CPSAppPickerViewDelegate>

@property (nonatomic, weak) id<CPSSplitRootWindowDelegate> delegate;
@property (nonatomic, strong, readonly) UIWindow *nativeWindow;
@property (nonatomic, assign, readonly) BOOL isDebugMainScreen;

@property (nonatomic, assign) CPSLayoutMode layoutMode;
@property (nonatomic, assign) BOOL cinemaFullscreenActive;
@property (nonatomic, assign) CPSCinemaZoomMode cinemaZoomMode;
@property (nonatomic, assign) CGFloat splitRatio;       // 0.25 .. 0.75
@property (nonatomic, assign) CGRect carContentFrame;   // exact CarPlay area excluding Dock
@property (nonatomic, assign) CGRect carFullBounds;     // full visible CarPlay area (used in Cinema Fullscreen)
@property (nonatomic, assign) BOOL dockOnRight;

@property (nonatomic, strong, readonly) CPSPaneController *leftPane;
@property (nonatomic, strong, readonly) CPSPaneController *rightPane;
@property (nonatomic, strong, readonly) CPSCinemaControlBarView *cinemaBar;
@property (nonatomic, strong, readonly) CPSOnCarKeyboardView *keyboardView;

- (instancetype)initWithDisplayConfiguration:(id)displayConfiguration
                           debugOnMainScreen:(BOOL)debugOnMainScreen;

- (void)show;
- (void)hideAndDestroy;
- (void)updateCarPlayMetricsContentFrame:(CGRect)contentFrame
                              fullBounds:(CGRect)fullBounds
                               dockRight:(BOOL)dockRight;
- (void)relayoutAnimated:(BOOL)animated;

- (void)presentAppPickerForTarget:(CPSPickerTarget)target;
- (void)dismissAppPicker;
- (void)setCinemaFullscreen:(BOOL)fullscreen animated:(BOOL)animated;
- (void)cycleCinemaZoomMode;

- (void)showKeyboardForBundleID:(NSString *)bundleID appName:(NSString *)appName previewText:(NSString *)text;
- (void)updateKeyboardPreviewForBundleID:(NSString *)bundleID text:(NSString *)text;
- (void)hideKeyboard;

@end
