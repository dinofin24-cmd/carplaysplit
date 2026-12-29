#pragma once

#import "CPSCommon.h"

@class CPSSceneHost;

@protocol CPSSceneHostDelegate <NSObject>
@optional
- (void)sceneHostDidBecomeReady:(CPSSceneHost *)host;
- (void)sceneHostDidInvalidate:(CPSSceneHost *)host;
@end

/**
 * CPSSceneHost hosts an iOS app's phone FBScene inside a CarPlay pane via UIScenePresenter.
 * Engineered specifically for iPhone 11 / 11 Pro Max (A13 @3x, 4GB RAM) & iOS 15–26:
 *   - Supports both iOS 17–26 -[FBScene performUpdate:] and iOS 15–16 -[FBScene updateSettingsWithBlock:]
 *   - Cold-launches apps via FBApplicationUpdateScenesTransaction + FBSOpenApplicationService fallback
 *   - Picks GPU-layer-active FBScene (layerManager.layers.count > 0) for multi-scene apps like Waze
 *   - Enforces @3x VRAM logicalH <= 680pt ceiling to cut Metal GPU load ~48% & prevent Jetsam kills
 *   - Supports 1-Screen Cinema Full-Screen zoom modes + optional YouTube iPad 2-Column mode
 */
@interface CPSSceneHost : NSObject

@property (nonatomic, copy, readonly) NSString *bundleIdentifier;
@property (nonatomic, copy, readonly) NSString *presenterIdentifier;
@property (nonatomic, weak) id<CPSSceneHostDelegate> delegate;

@property (nonatomic, strong, readonly) UIView *hostedView;
@property (nonatomic, strong, readonly) id scene;
@property (nonatomic, strong, readonly) id scenePresenter;
@property (nonatomic, assign, readonly) BOOL isActive;

@property (nonatomic, assign) CPSScalingMode scalingMode;
@property (nonatomic, assign) UIInterfaceOrientation orientation;
@property (nonatomic, assign) CGFloat zoomScale;
@property (nonatomic, assign) BOOL cinemaFullscreen;
@property (nonatomic, assign) CPSCinemaZoomMode cinemaZoomMode;
@property (nonatomic, assign) BOOL youtubeIPad2ColMode;
@property (nonatomic, assign) BOOL dualSplitPane;
@property (nonatomic, assign) BOOL singleScreenPane;
@property (nonatomic, assign) NSInteger youtubeWatchMode;       // 0=Home/Browse, 1=Watch 2-Col Top-Fit, 2=Video Fullscreen
@property (nonatomic, assign) CGSize youtubeWatchWinSize;
@property (nonatomic, assign) CGRect youtubeWatchPlayerRect;
@property (nonatomic, assign) BOOL deferSceneMutation;

// Shared thread-safe helpers for SpringBoard FBScene hooks
+ (BOOL)isSceneRegisteredAsActive:(id)scene;
+ (void)applyRegisteredOverrideForScene:(id)scene mutableSettings:(id)mutableSettings;
+ (void)applyProtectedSettings:(id)mutableSettings
                   targetFrame:(CGRect)targetFrame
                   orientation:(UIInterfaceOrientation)orientation;

- (instancetype)initWithBundleIdentifier:(NSString *)bundleID
                     presenterIdentifier:(NSString *)presenterID;

- (BOOL)attachToContainerView:(UIView *)containerView targetFrame:(CGRect)targetFrame;
- (void)updateLayoutForTargetFrame:(CGRect)targetFrame
                       orientation:(UIInterfaceOrientation)orientation
                         zoomScale:(CGFloat)zoomScale
                       scalingMode:(CPSScalingMode)scalingMode;
- (void)refreshPresenterAfterScreenReturn;
- (void)setSceneFocused:(BOOL)focused;
- (void)invalidateAndRestoreToPhone:(BOOL)sendToBackgroundIfNotFrontmost;

- (CGRect)currentLogicalFrame;

@end
