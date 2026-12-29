#pragma once

#import "CPSCommon.h"

@protocol CPSIPCBridgeDelegate <NSObject>
@optional
- (void)ipcBridgeDidReceiveCarPlayMetricsContentFrame:(CGRect)contentFrame
                                           fullBounds:(CGRect)fullBounds
                                            dockRight:(BOOL)dockRight
                                             wireless:(BOOL)wireless
                                             screenID:(NSString *)screenID;
- (void)ipcBridgeDidReceiveCarPlayScreenUnavailable;
- (void)ipcBridgeDidReceiveCarPlayScreenReturn;
- (void)ipcBridgeDidReceiveNativeCarPlayApps:(NSSet<NSString *> *)bundleIDs;
- (void)ipcBridgeDidReceiveNativeCarPlayShowingApp:(BOOL)showingApp;
- (void)ipcBridgeDidReceiveNativeLaunchFailureForBundleID:(NSString *)bundleID;
- (void)ipcBridgeDidReceiveKeyboardFocusForBundleID:(NSString *)bundleID previewText:(NSString *)text;
- (void)ipcBridgeDidReceiveKeyboardTextUpdateForBundleID:(NSString *)bundleID text:(NSString *)text;
- (void)ipcBridgeDidReceiveKeyboardBlurForBundleID:(NSString *)bundleID;
- (void)ipcBridgeDidReceiveMediaStateForBundleID:(NSString *)bundleID isPlaying:(BOOL)isPlaying title:(NSString *)title;
- (void)ipcBridgeDidReceiveYouTubeWatchState:(NSInteger)mode windowSize:(CGSize)winSize playerRect:(CGRect)playerRect;
- (void)ipcBridgeDidReceiveHUDDataFromBundleID:(NSString *)bundleID
                                      speedKmh:(NSInteger)speedKmh
                                    speedLimit:(NSInteger)speedLimit
                                     alertCode:(NSString *)alertCode
                                distanceMeters:(NSInteger)distanceMeters
                                    badgeValue:(NSInteger)badgeValue
                                    alertTitle:(NSString *)alertTitle;
- (void)ipcBridgeDidReceiveHUDLaneSpec:(NSString *)laneSpec fromBundleID:(NSString *)bundleID;
- (void)ipcBridgeDidReceiveHUDClearAlertCode:(NSString *)alertCode fromBundleID:(NSString *)bundleID;
- (void)ipcBridgeDidReceiveHUDSyncFromBundleID:(NSString *)bundleID
                                      speedKmh:(NSInteger)speedKmh
                                    speedLimit:(NSInteger)speedLimit
                                    alertsSpec:(NSString *)alertsSpec;
- (void)ipcBridgeDidReceiveHUDIconKey:(NSString *)iconKey;
- (BOOL)ipcBridgeIsBundleIDHosted:(NSString *)bundleID;
- (BOOL)ipcBridgeShouldFreezeNavBundleID:(NSString *)bundleID;
@end

@interface CPSIPCBridge : NSObject

+ (instancetype)sharedInstance;
@property (nonatomic, weak) id<CPSIPCBridgeDelegate> delegate;

- (void)start;
- (void)sendCommand:(NSString *)cmd toBundleID:(NSString *)bundleID;
- (void)broadcastCommandToAllClients:(NSString *)cmd;
- (void)sendHybridStateToCarPlayApp:(BOOL)hybridActive splitRatio:(CGFloat)ratio nativeOnRight:(BOOL)nativeOnRight;
- (void)sendDockInsetsToCarPlayApp:(UIEdgeInsets)insets;
- (void)sendLaunchNativeAppToCarPlayApp:(NSString *)bundleID;
- (void)requestNativeAppsFromCarPlayApp;
- (void)sendGoHomeToCarPlayApp;

@end
