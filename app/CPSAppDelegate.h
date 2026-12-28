#pragma once

#import <UIKit/UIKit.h>

@interface CPSMainTabBarController : UITabBarController
@end

@interface CPSSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@interface CPSAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
