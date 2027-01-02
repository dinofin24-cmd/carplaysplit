#pragma once

#import <UIKit/UIKit.h>

@class CPSFavoritePreset;

// Tab 1 Modals
@interface CPSFavoritePresetsListController : UITableViewController
@end

@interface CPSFavoritePresetEditorController : UITableViewController
- (instancetype)initWithPreset:(CPSFavoritePreset *)preset
                   presetIndex:(NSInteger)presetIndex
                        onSave:(void (^)(CPSFavoritePreset *savedPreset))onSave;
@end

@interface CPSDockAppPickerController : UITableViewController
@end

@interface CPSDefaultAppsModalController : UITableViewController
@end

@interface CPSPerAppScaleModalController : UITableViewController <UISearchBarDelegate>
@end

@interface CPSCarPlayAppsManagerModalController : UITableViewController <UISearchBarDelegate>
@end

@interface CPSStandbySettingsModalController : UITableViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

// Tab 2 Modals
@interface CPSHUDSignsController : UITableViewController
@end

@interface CPSHUDDisplayModalController : UITableViewController
@end

// Tab 3 Modals
@interface CPSExcludedAppsModalController : UITableViewController
@end

@interface CPSLogProbeViewerController : UIViewController
@end
