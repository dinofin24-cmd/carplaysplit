#pragma once

#import "CPSCommon.h"

typedef NS_ENUM(NSInteger, CPSPickerTarget) {
    CPSPickerTargetLeft = 0,        // Dual Split Left
    CPSPickerTargetRight = 1,       // Dual Split Right
    CPSPickerTargetHybridRight = 2, // Hybrid: Native CarPlay Left + Selected App Right (Best for 4GB RAM!)
    CPSPickerTargetFull = 3         // Single 1-Screen / Cinema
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

- (void)reloadInstalledApps;

@end
