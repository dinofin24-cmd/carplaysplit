#pragma once

#import "CPSCommon.h"

typedef NS_ENUM(NSInteger, CPSPickerTarget) {
    CPSPickerTargetLeft = 0,          // Dual Split Left (UI Phone)
    CPSPickerTargetRight = 1,         // Dual Split Right (UI Phone)
    CPSPickerTargetHybridRight = 2,   // Hybrid UI Phone pane (Right by default, Left when swapped)
    CPSPickerTargetFull = 3,          // Single 1-Screen / Cinema (UI Phone)
    CPSPickerTargetHybridNative = 4   // Hybrid Native CarPlay pane (Left by default, Right when swapped)
};

typedef NS_ENUM(NSInteger, CPSAppPickerFilterMode) {
    CPSAppPickerFilterAll = 0,
    CPSAppPickerFilterNativeCarPlay = 1, // Strict Native CarPlay apps only
    CPSAppPickerFilterUIPhone = 2        // Strict UI Phone apps only (excludes Native CarPlay apps)
};

@class CPSAppPickerView;

@protocol CPSAppPickerViewDelegate <NSObject>
- (void)appPicker:(CPSAppPickerView *)picker
didSelectBundleID:(NSString *)bundleID
      displayName:(NSString *)displayName
           target:(CPSPickerTarget)target;
- (void)appPickerDidRequestSwapPanes:(CPSAppPickerView *)picker;
- (void)appPickerDidRequestExitSplit:(CPSAppPickerView *)picker;
- (void)appPickerDidRequestKillBackgroundMaps:(CPSAppPickerView *)picker;
- (void)appPickerDidRequestClose:(CPSAppPickerView *)picker;
@end

@interface CPSAppPickerView : UIView

@property (nonatomic, weak) id<CPSAppPickerViewDelegate> delegate;
@property (nonatomic, assign) CPSPickerTarget selectedTarget;
@property (nonatomic, assign) CPSAppPickerFilterMode filterMode;
@property (nonatomic, assign) BOOL hybridNativeOnRight;
@property (nonatomic, assign) BOOL allowSwapAction;
@property (nonatomic, copy) NSSet<NSString *> *nativeCarPlayBundleIDs;

- (void)reloadInstalledApps;

@end
