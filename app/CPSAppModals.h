#pragma once

#import <UIKit/UIKit.h>

// Tab 1 Modals
@interface CPSDockAppPickerController : UITableViewController
@end

@interface CPSDefaultAppsModalController : UITableViewController
@end

@interface CPSPerAppScaleModalController : UITableViewController <UISearchBarDelegate>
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
