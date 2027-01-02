#pragma once

#import "CPSCommon.h"
#import "CPSSplitRootWindow.h"
#import "CPSPaneController.h"
#import "CPSIPCBridge.h"

@interface CPSSplitManager : NSObject <CPSSplitRootWindowDelegate, CPSPaneControllerDelegate, CPSIPCBridgeDelegate>

+ (instancetype)sharedInstance;

- (void)startObservingSystemEvents;
- (void)handleCarPlayConnectionChanged;
- (void)toggleDebugMainScreenOverlay;
- (void)setDebugMainScreenOverlay:(BOOL)enabled;

- (BOOL)isBundleIDHostedOnCarPlay:(NSString *)bundleID;
- (BOOL)isBundleIDProtectedAsHUDSource:(NSString *)bundleID;
- (BOOL)isCarPlaySessionActive;
- (BOOL)isSceneActivelyHosted:(id)fbScene;
- (void)applyProtectedOverrideIfNeededForScene:(id)fbScene mutableSettings:(id)mutableSettings;
- (BOOL)hasAnyHostedApp;

- (void)releaseBundleIDBackToPhone:(NSString *)bundleID;
- (void)killBackgroundMapAppsNow;
- (void)exitSplitWorkspace;

@end
