#pragma once

#import "CPSCommon.h"
#import "CPSSceneHost.h"

@class CPSPaneController;

@protocol CPSPaneControllerDelegate <NSObject>
- (void)paneControllerDidRequestClose:(CPSPaneController *)pane;
- (void)paneControllerDidRequestSwitchApp:(CPSPaneController *)pane;
- (void)paneControllerDidRequestCinemaFullscreen:(CPSPaneController *)pane;
- (void)paneControllerDidRequestKeyboard:(CPSPaneController *)pane;
- (void)paneControllerDidReceiveFocus:(CPSPaneController *)pane;
@end

@interface CPSPaneController : NSObject <CPSSceneHostDelegate>

@property (nonatomic, assign, readonly) CPSPaneSide side;
@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, weak) id<CPSPaneControllerDelegate> delegate;

@property (nonatomic, strong, readonly) UIView *view;
@property (nonatomic, strong, readonly) CPSSceneHost *sceneHost;

@property (nonatomic, assign) UIInterfaceOrientation orientation;
@property (nonatomic, assign) CPSScalingMode scalingMode;
@property (nonatomic, assign) CGFloat zoomScale;
@property (nonatomic, assign) BOOL headerHidden;
@property (nonatomic, assign) BOOL chromeHidden;
@property (nonatomic, assign) BOOL showCinemaFullButton;
@property (nonatomic, assign) BOOL dualSplitMode;
@property (nonatomic, assign) BOOL singleScreenMode;
@property (nonatomic, assign) BOOL hybridMode;
@property (nonatomic, assign) BOOL hybridNativeRole;
@property (nonatomic, assign) BOOL bentoCardStyle;
@property (nonatomic, assign) BOOL liveDragPreview;
@property (nonatomic, assign) CGFloat topRightButtonExtraRightInset;

- (instancetype)initWithSide:(CPSPaneSide)side;
- (void)loadApplicationWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName;
- (void)updateFrame:(CGRect)frame;
- (void)updateYouTubeWatchMode:(NSInteger)mode windowSize:(CGSize)winSize playerRect:(CGRect)playerRect;
- (void)setChromeHidden:(BOOL)hidden animated:(BOOL)animated;
- (void)setCinemaFullscreen:(BOOL)fullscreen zoomMode:(CPSCinemaZoomMode)zoomMode;
- (void)toggleOrientation;
- (void)toggleScalingMode;
- (void)adjustZoomBy:(CGFloat)delta;
- (void)refreshAfterScreenReturn;
- (void)teardown;
- (void)teardownKeepingForeground:(BOOL)keepForeground;

@end
