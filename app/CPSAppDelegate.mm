#import "CPSAppDelegate.h"
#import "CPSAppTheme.h"
#import "CPSTabControllers.h"

@implementation CPSMainTabBarController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = CPSOLEDBlack();

    // True-black OLED bottom tab bar with subtle hairline top divider
    UITabBarAppearance *tabApp = [[UITabBarAppearance alloc] init];
    [tabApp configureWithOpaqueBackground];
    tabApp.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.06 alpha:0.98];
    tabApp.shadowColor = CPSOLEDSeparator();

    NSDictionary *normAttrs = @{
        NSForegroundColorAttributeName: CPSOLEDTextMuted(),
        NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium]
    };
    NSDictionary *selAttrs = @{
        NSForegroundColorAttributeName: CPSOLEDEmerald(),
        NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold]
    };

    tabApp.stackedLayoutAppearance.normal.iconColor = CPSOLEDTextMuted();
    tabApp.stackedLayoutAppearance.normal.titleTextAttributes = normAttrs;
    tabApp.stackedLayoutAppearance.selected.iconColor = CPSOLEDEmerald();
    tabApp.stackedLayoutAppearance.selected.titleTextAttributes = selAttrs;

    tabApp.inlineLayoutAppearance.normal.iconColor = CPSOLEDTextMuted();
    tabApp.inlineLayoutAppearance.normal.titleTextAttributes = normAttrs;
    tabApp.inlineLayoutAppearance.selected.iconColor = CPSOLEDEmerald();
    tabApp.inlineLayoutAppearance.selected.titleTextAttributes = selAttrs;

    self.tabBar.standardAppearance = tabApp;
    self.tabBar.scrollEdgeAppearance = tabApp;
    self.tabBar.tintColor = CPSOLEDEmerald();
    self.tabBar.unselectedItemTintColor = CPSOLEDTextMuted();

    // Tab 1: Màn hình
    CPSDisplayTabController *displayVC = [[CPSDisplayTabController alloc] init];
    UINavigationController *displayNav = [[UINavigationController alloc] initWithRootViewController:displayVC];
    CPSApplyOLEDAppearanceToNavController(displayNav);
    displayNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Màn hình"
                                                          image:[UIImage systemImageNamed:@"rectangle.split.2x1"]
                                                  selectedImage:[UIImage systemImageNamed:@"rectangle.split.2x1.fill"]];

    // Tab 2: HUD
    CPSHUDTabController *hudVC = [[CPSHUDTabController alloc] init];
    UINavigationController *hudNav = [[UINavigationController alloc] initWithRootViewController:hudVC];
    CPSApplyOLEDAppearanceToNavController(hudNav);
    hudNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"HUD"
                                                      image:[UIImage systemImageNamed:@"speedometer"]
                                              selectedImage:[UIImage systemImageNamed:@"speedometer"]];

    // Tab 3: Chung
    CPSGeneralTabController *genVC = [[CPSGeneralTabController alloc] init];
    UINavigationController *genNav = [[UINavigationController alloc] initWithRootViewController:genVC];
    CPSApplyOLEDAppearanceToNavController(genNav);
    genNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Chung"
                                                      image:[UIImage systemImageNamed:@"gearshape"]
                                              selectedImage:[UIImage systemImageNamed:@"gearshape.fill"]];

    self.viewControllers = @[displayNav, hudNav, genNav];
}

@end

@implementation CPSSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene *ws = (UIWindowScene *)scene;
    UIWindow *win = [[UIWindow alloc] initWithWindowScene:ws];
    win.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    win.backgroundColor = CPSOLEDBlack();
    win.rootViewController = [[CPSMainTabBarController alloc] init];
    self.window = win;
    [win makeKeyAndVisible];
}

@end

@implementation CPSAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[CPSPreferences sharedInstance] reload];
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                              options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *cfg = [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                                               sessionRole:connectingSceneSession.role];
    cfg.delegateClass = [CPSSceneDelegate class];
    return cfg;
}

@end
