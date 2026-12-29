#pragma once

#import "CPSCommon.h"
#import "CPSAppPickerView.h"

@class CPSUnifiedHomeView;

@protocol CPSUnifiedHomeViewDelegate <NSObject>
- (void)unifiedHomeView:(CPSUnifiedHomeView *)home
  didTapAppWithBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
        isNativeCarPlay:(BOOL)isNativeCarPlay;
- (void)unifiedHomeView:(CPSUnifiedHomeView *)home
didChooseTargetForBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target
          launchNative:(BOOL)launchNative;
@end

/// Full-bleed OEM CarPlay-style Unified Home Screen displaying BOTH native CarPlay apps
/// and tweak-pushed iPhone apps seamlessly together on clean 2-row x 4-column (8 apps/page) pages.
@interface CPSUnifiedHomeView : UIView

@property (nonatomic, weak) id<CPSUnifiedHomeViewDelegate> delegate;

/// Reloads and merges installed iPhone apps + native CarPlay apps reported by CarPlayApp.
- (void)reloadAppsWithNativeBundleIDs:(NSSet<NSString *> *)nativeBundleIDs;

/// Dismisses any visible long-press quick-action menu.
- (void)dismissActionMenu;

@end
