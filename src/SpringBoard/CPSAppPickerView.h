#pragma once

#import "CPSCommon.h"

typedef NS_ENUM(NSInteger, CPSPickerTarget) {
    CPSPickerTargetLeft = 0,          // Dual Split Left (UI Phone / Widget)
    CPSPickerTargetRight = 1,         // Dual Split Right (UI Phone / Widget)
    CPSPickerTargetHybridRight = 2,   // Hybrid UI Phone / Widget pane
    CPSPickerTargetFull = 3,          // Single 1-Screen / Cinema (UI Phone)
    CPSPickerTargetHybridNative = 4,  // Hybrid / Bento Large Native CarPlay pane
    CPSPickerTargetBentoTop = 5,      // Bento 3-Pane Top Stacked Card (UI Phone / Widget)
    CPSPickerTargetBentoBottom = 6,   // Bento 3-Pane Bottom Stacked Card (UI Phone / Widget)
    CPSPickerTargetStandbyBottom = 7  // 3D Standby Right-Bottom Entertainment Card (Music Widget / UI Phone)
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
@optional
- (void)appPicker:(CPSAppPickerView *)picker
didSelectWidgetKind:(CPSPresetSlotKind)widgetKind
           target:(CPSPickerTarget)target;
@end

@interface CPSAppPickerView : UIView

@property (nonatomic, weak) id<CPSAppPickerViewDelegate> delegate;
@property (nonatomic, assign) CPSPickerTarget selectedTarget;
@property (nonatomic, assign) CPSAppPickerFilterMode filterMode;
@property (nonatomic, assign) BOOL hybridNativeOnRight;
@property (nonatomic, assign) BOOL allowSwapAction;
@property (nonatomic, assign) BOOL allowWidgetCards;
@property (nonatomic, copy) NSSet<NSString *> *nativeCarPlayBundleIDs;

- (void)reloadInstalledApps;
- (void)clearTransientApps;

@end
