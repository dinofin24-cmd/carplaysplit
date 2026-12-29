#import "CPSCommon.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"

static BOOL gCPSHybridActive = NO;
static CGFloat gCPSHybridRatio = 0.50;
static __weak id gCurrentDashboard = nil;
static __weak UIViewController *gDashboardRootVC = nil;
static int gCPListenFD = -1;
static dispatch_source_t gCPReadSource = nil;
static dispatch_queue_t gCPQueue = nil;

static void CPSApplyHybridInsetsToRootVC(void) {
    UIViewController *vc = gDashboardRootVC;
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    CGRect b = vc.view.bounds;
    if (CGRectIsEmpty(b)) return;

    if (gCPSHybridActive) {
        CGFloat rightInset = floor(b.size.width * (1.0 - gCPSHybridRatio));
        vc.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, 0, rightInset);
    } else {
        vc.additionalSafeAreaInsets = UIEdgeInsetsZero;
    }
    [vc.view setNeedsLayout];
}

static void CPSSendMetricsToSpringBoard(id dash, NSString *reason) {
    [[CPSPreferences sharedInstance] reload];
    if (![CPSPreferences sharedInstance].enabled) return;
    if (dash) gCurrentDashboard = dash;
    id d = gCurrentDashboard;

    CGRect fullBounds = CGRectMake(0, 0, 800, 480);
    CGRect contentFrame = CGRectMake(48, 0, 752, 480);
    BOOL dockRight = NO;
    BOOL wireless = NO;
    NSString *screenID = @"";

    if (d) {
        id env = CPSSafeInvoke(d, @"environmentConfiguration");
        wireless = CPSSafeInvokeBool(env, @"isConnectedWirelessly", NO);
        dockRight = CPSSafeInvokeBool(env, @"isRightHandDrive", NO);

        UIScreen *scr = CPSSafeInvoke(d, @"screen") ?: CPSSafeInvoke(env, @"screen");
        if (scr && scr.bounds.size.width > 80.0 && scr.bounds.size.height > 80.0) {
            fullBounds = scr.bounds;
        }

        id dispCfg = CPSSafeInvoke(d, @"displayConfiguration") ?: CPSSafeInvoke(env, @"displayConfiguration");
        if (dispCfg) {
            CGRect db = CPSSafeInvokeRect(dispCfg, @"bounds", CGRectZero);
            if (db.size.width > 80.0 && db.size.height > 80.0) fullBounds = db;
            NSString *hw = CPSSafeInvoke(dispCfg, @"hardwareIdentifier");
            if ([hw isKindOfClass:[NSString class]] && hw.length) screenID = hw;
        }

        // True visible viewArea (important on cropped screens like VinFast VF8)
        CGRect vaf = CPSSafeInvokeRect(env, @"currentViewAreaFrame", CGRectZero);
        if (vaf.size.width >= 180.0 && vaf.size.height >= 150.0) {
            CGRect clipped = CGRectIntersection(fullBounds, vaf);
            if (!CGRectIsNull(clipped) && clipped.size.width >= 180.0) fullBounds = clipped;
        }

        id rootVC = CPSSafeInvoke(d, @"rootViewController");
        if ([rootVC isKindOfClass:[UIViewController class]]) {
            gDashboardRootVC = rootVC;
        }
        id layoutEngine = CPSSafeInvoke(rootVC, @"layoutEngine");

        // iOS 26.0.1 primaryDockWindowFrame / dockHostWindowFrame (with iOS 15-18 statusBarWindowFrame fallback)
        CGRect sbFrame = CPSSafeInvokeRect(rootVC, @"primaryDockWindowFrame", CGRectZero);
        if (CGRectIsEmpty(sbFrame)) {
            sbFrame = CPSSafeInvokeRect(layoutEngine, @"primaryDockWindowFrame", CGRectZero);
        }
        if (CGRectIsEmpty(sbFrame)) {
            sbFrame = CPSSafeInvokeRect(layoutEngine, @"dockHostWindowFrame", CGRectZero);
        }
        if (CGRectIsEmpty(sbFrame)) {
            sbFrame = CPSSafeInvokeRect(layoutEngine, @"statusBarWindowFrame", CGRectZero);
        }
        if (CGRectIsEmpty(sbFrame)) {
            UIWindow *sbWin = CPSSafeInvoke(d, @"statusBarWindow");
            if ([sbWin isKindOfClass:[UIWindow class]] && !CGRectIsEmpty(sbWin.frame)) {
                sbFrame = sbWin.frame;
            }
        }

        CGRect safeInsetArea = CPSSafeInvokeRect(env, @"currentStatusBarInsetSafeViewAreaFrame", CGRectZero);
        if (safeInsetArea.size.width >= 160.0 && safeInsetArea.size.height >= 140.0) {
            contentFrame = safeInsetArea;
        } else if (!CGRectIsEmpty(sbFrame) && sbFrame.size.width < fullBounds.size.width * 0.30) {
            if (CGRectGetMidX(sbFrame) <= CGRectGetMidX(fullBounds)) {
                CGFloat cutX = CGRectGetMaxX(sbFrame);
                contentFrame = CGRectMake(cutX, fullBounds.origin.y, MAX(160.0, CGRectGetMaxX(fullBounds) - cutX), fullBounds.size.height);
                dockRight = NO;
            } else {
                contentFrame = CGRectMake(fullBounds.origin.x, fullBounds.origin.y, MAX(160.0, sbFrame.origin.x - fullBounds.origin.x), fullBounds.size.height);
                dockRight = YES;
            }
        } else {
            // Hard Dock Reservation Invariant: never cover the CarPlay Dock even on early attach ticks
            CGFloat dockW = (fullBounds.size.height < 400.0) ? 45.0 : 54.0;
            contentFrame = dockRight
                ? CGRectMake(fullBounds.origin.x, fullBounds.origin.y, MAX(160.0, fullBounds.size.width - dockW), fullBounds.size.height)
                : CGRectMake(fullBounds.origin.x + dockW, fullBounds.origin.y, MAX(160.0, fullBounds.size.width - dockW), fullBounds.size.height);
        }
    }

    NSString *cleanID = [screenID stringByReplacingOccurrencesOfString:@"|" withString:@""] ?: @"";
    NSString *pkt = [NSString stringWithFormat:@"CP_METRICS|%.1f,%.1f,%.1f,%.1f|%.1f,%.1f,%.1f,%.1f|%d|%d|%@",
        contentFrame.origin.x, contentFrame.origin.y, contentFrame.size.width, contentFrame.size.height,
        fullBounds.origin.x, fullBounds.origin.y, fullBounds.size.width, fullBounds.size.height,
        dockRight ? 1 : 0, wireless ? 1 : 0, cleanID];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
    CPSLog(@"CARPLAY", @"Sent metrics (%@): content=%@ full=%@ wireless=%d",
           reason, NSStringFromCGRect(contentFrame), NSStringFromCGRect(fullBounds), wireless);
}

static void CPSSwitchHomeVCToAppGridIfOnDashboard(id dash, id rootVC) {
    id homeVC = CPSSafeInvoke(rootVC, @"homeViewController");
    if (!homeVC) return;
    @try {
        BOOL onToday = CPSSafeInvokeBool(homeVC, @"todayViewVisible", NO) ||
                       CPSSafeInvokeBool(homeVC, @"isTodayViewVisible", NO);
        NSInteger pageIdx = CPSSafeInvokeInt(homeVC, @"currentPageIndex", -1);
        CPSLog(@"CARPLAY", @"HomeVC state: class=%@ onToday=%d pageIdx=%ld",
               NSStringFromClass([homeVC class]), onToday ? 1 : 0, (long)pageIdx);
        if (onToday) {
            SEL setTodayAnim = NSSelectorFromString(@"setTodayViewVisible:animated:");
            SEL setToday = NSSelectorFromString(@"setTodayViewVisible:");
            SEL toggleToday = NSSelectorFromString(@"toggleTodayView");
            if ([homeVC respondsToSelector:setTodayAnim]) {
                ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(homeVC, setTodayAnim, NO, YES);
                return;
            } else if ([homeVC respondsToSelector:setToday]) {
                CPSSafeInvokeVoidBool(homeVC, @"setTodayViewVisible:", NO);
                return;
            } else if ([homeVC respondsToSelector:toggleToday]) {
                CPSSafeInvokeVoid(homeVC, @"toggleTodayView");
                return;
            }
        }
        if (pageIdx == 0) {
            SEL setPageAnim = NSSelectorFromString(@"setCurrentPageIndex:animated:");
            SEL scrollPageAnim = NSSelectorFromString(@"scrollToPageIndex:animated:");
            if ([homeVC respondsToSelector:setPageAnim]) {
                ((void (*)(id, SEL, NSInteger, BOOL))objc_msgSend)(homeVC, setPageAnim, 1, YES);
                return;
            } else if ([homeVC respondsToSelector:scrollPageAnim]) {
                ((void (*)(id, SEL, NSInteger, BOOL))objc_msgSend)(homeVC, scrollPageAnim, 1, YES);
                return;
            }
            if ([dash respondsToSelector:NSSelectorFromString(@"_handleReturnToHomeScreenEvent:")]) {
                CPSSafeInvokeVoid1(dash, @"_handleReturnToHomeScreenEvent:", nil);
            }
        }
    } @catch (NSException *e) {
        CPSLog(@"CARPLAY", @"HomeVC switch exception: %@", e.reason);
    }
}

static void CPSNavigateCarPlayToAppGridHome(void) {
    id d = gCurrentDashboard;
    id rootVC = gDashboardRootVC ?: CPSSafeInvoke(d, @"rootViewController");
    if (!d) return;

    BOOL showingApp = CPSSafeInvokeBool(d, @"showingApp", NO);
    BOOL usedWorkspace = NO;

    @try {
        if (showingApp) {
            id ws = CPSSafeInvoke(d, @"workspace");
            Class reqCls = NSClassFromString(@"DBWorkspaceStateChangeRequest");
            Class homeItemCls = NSClassFromString(@"DBDashboardWorkspaceStateHomescreenChangeItem");
            if (ws && reqCls && homeItemCls) {
                id req = [[reqCls alloc] init];
                id item = [[homeItemCls alloc] init];
                if (req && item && [req respondsToSelector:NSSelectorFromString(@"addChangeItem:")] &&
                    [ws respondsToSelector:NSSelectorFromString(@"requestStateChange:")]) {
                    CPSSafeInvokeVoid1(req, @"addChangeItem:", item);
                    CPSSafeInvokeVoid1(ws, @"requestStateChange:", req);
                    usedWorkspace = YES;
                }
            }
            if (!usedWorkspace) {
                if ([d respondsToSelector:NSSelectorFromString(@"_handleReturnToHomeScreenEvent:")]) {
                    CPSSafeInvokeVoid1(d, @"_handleReturnToHomeScreenEvent:", nil);
                } else if ([d respondsToSelector:NSSelectorFromString(@"handleHomeEvent")]) {
                    CPSSafeInvokeVoid(d, @"handleHomeEvent");
                }
            } else {
                // Verify workspace transition succeeded; if still showingApp after 0.16s, invoke _handleReturnToHomeScreenEvent:
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (CPSSafeInvokeBool(d, @"showingApp", NO)) {
                        @try {
                            if ([d respondsToSelector:NSSelectorFromString(@"_handleReturnToHomeScreenEvent:")]) {
                                CPSSafeInvokeVoid1(d, @"_handleReturnToHomeScreenEvent:", nil);
                                CPSLog(@"CARPLAY", @"GoHome fallback _handleReturnToHomeScreenEvent: invoked");
                            }
                        } @catch (__unused NSException *e) {}
                    }
                });
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.34 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                CPSSwitchHomeVCToAppGridIfOnDashboard(d, rootVC);
            });
        } else {
            // Already on CarPlay Home: ensure App Icons Grid page is shown (not Dashboard widgets)
            id homeVC = CPSSafeInvoke(rootVC, @"homeViewController");
            BOOL hasTodaySel = (homeVC && ([homeVC respondsToSelector:NSSelectorFromString(@"todayViewVisible")] ||
                                           [homeVC respondsToSelector:NSSelectorFromString(@"isTodayViewVisible")]));
            BOOL hasPageSel  = (homeVC && [homeVC respondsToSelector:NSSelectorFromString(@"currentPageIndex")]);
            BOOL onToday = hasTodaySel && (CPSSafeInvokeBool(homeVC, @"todayViewVisible", NO) ||
                                           CPSSafeInvokeBool(homeVC, @"isTodayViewVisible", NO));
            NSInteger pageIdx = hasPageSel ? CPSSafeInvokeInt(homeVC, @"currentPageIndex", -1) : -1;

            if (onToday || pageIdx == 0) {
                CPSSwitchHomeVCToAppGridIfOnDashboard(d, rootVC);
            } else if (!hasTodaySel && !hasPageSel) {
                // iOS 26 DBDashboardHomeViewController does not expose legacy todayViewVisible/currentPageIndex;
                // invoke native _handleReturnToHomeScreenEvent: to toggle off Dashboard widgets onto App Icons Grid!
                if ([d respondsToSelector:NSSelectorFromString(@"_handleReturnToHomeScreenEvent:")]) {
                    CPSSafeInvokeVoid1(d, @"_handleReturnToHomeScreenEvent:", nil);
                    usedWorkspace = YES;
                }
            }
        }
    } @catch (NSException *e) {
        CPSLog(@"CARPLAY", @"GoHome exception: %@", e.reason);
    }

    CPSLog(@"CARPLAY", @"GoHome executed (showingApp=%d ws=%d)", showingApp ? 1 : 0, usedWorkspace ? 1 : 0);
}

static void CPSStartCarPlayUDPListener(void) {
    if (gCPListenFD >= 0) return;
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    CPSSetSocketNonBlockingSafe(fd);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kCPSUDPPortCarPlayApp);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return;
    }

    gCPListenFD = fd;
    gCPQueue = dispatch_queue_create("com.carplaysplit.carplay.udp", DISPATCH_QUEUE_SERIAL);
    gCPReadSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, gCPQueue);
    dispatch_source_set_event_handler(gCPReadSource, ^{
        char buf[512];
        while (YES) {
            ssize_t n = recvfrom(gCPListenFD, buf, sizeof(buf) - 1, MSG_DONTWAIT, NULL, NULL);
            if (n <= 0) break;
            buf[n] = '\0';
            NSString *msg = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
            if ([msg hasPrefix:@"SB_HYBRID|"]) {
                NSArray<NSString *> *parts = [msg componentsSeparatedByString:@"|"];
                if (parts.count >= 3) {
                    BOOL active = [parts[1] boolValue];
                    CGFloat ratio = MIN(MAX([parts[2] doubleValue], 0.25), 0.75);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        gCPSHybridActive = active;
                        gCPSHybridRatio = ratio;
                        CPSApplyHybridInsetsToRootVC();
                    });
                }
            } else if ([msg isEqualToString:@"SB_GO_HOME"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    gCPSHybridActive = NO;
                    CPSApplyHybridInsetsToRootVC();
                    CPSNavigateCarPlayToAppGridHome();
                });
            }
        }
    });
    dispatch_resume(gCPReadSource);
}

static BOOL gScreenWasUnavailable = NO;
static NSTimeInterval gLastScreenAvailableMetricsTS = 0;

%group DB_DASHBOARD_HOOKS

%hook DBDashboard

// Exact iOS 26.0.1 init + startup hooks (verified from CarPlayApp probe)
- (id)initWithRootScene:(id)rootScene environmentConfiguration:(id)env defaultSceneWorkspaceIdentifier:(id)wsID {
    id obj = %orig;
    if (obj) {
        gCurrentDashboard = obj;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            CPSSendMetricsToSpringBoard(obj, @"initWithRootScene");
        });
    }
    return obj;
}

- (void)_animateStartupToHomeScreen {
    %orig;
    gCurrentDashboard = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CPSSendMetricsToSpringBoard(self, @"startupHome");
    });
}

- (void)_screenDidBecomeAvailable:(id)arg {
    %orig;
    gCurrentDashboard = self;
    if (gScreenWasUnavailable) {
        gScreenWasUnavailable = NO;
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"CP_SCREEN_RETURN");
        gLastScreenAvailableMetricsTS = CACurrentMediaTime();
        CPSSendMetricsToSpringBoard(self, @"screenDidBecomeAvailable");
    } else {
        NSTimeInterval now = CACurrentMediaTime();
        if ((now - gLastScreenAvailableMetricsTS) >= 3.0) {
            gLastScreenAvailableMetricsTS = now;
            CPSSendMetricsToSpringBoard(self, @"screenDidBecomeAvailable");
        }
    }
}

- (void)_screenDidBecomeUnavailable:(id)arg {
    %orig;
    gScreenWasUnavailable = YES;
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"CP_SCREEN_UNAVAILABLE");
}

// Legacy iOS 15–18 fallbacks
- (void)handleConnect {
    %orig;
    gCurrentDashboard = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CPSSendMetricsToSpringBoard(self, @"handleConnect");
    });
}

- (void)_handleScreenAvailable {
    %orig;
    if (gScreenWasUnavailable) {
        gScreenWasUnavailable = NO;
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"CP_SCREEN_RETURN");
        gLastScreenAvailableMetricsTS = CACurrentMediaTime();
        CPSSendMetricsToSpringBoard(self, @"screenAvailable");
    }
}

- (void)_handleScreenUnavailable {
    %orig;
    gScreenWasUnavailable = YES;
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"CP_SCREEN_UNAVAILABLE");
}

%end

%end // DB_DASHBOARD_HOOKS

%group DB_ROOTVC_HOOKS

%hook DBDashboardRootViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    gDashboardRootVC = (UIViewController *)self;
    CPSApplyHybridInsetsToRootVC();
    CPSSendMetricsToSpringBoard(gCurrentDashboard, @"rootVCDidAppear");
}

- (void)viewDidLayoutSubviews {
    %orig;
    gDashboardRootVC = (UIViewController *)self;
}

%end

%end // DB_ROOTVC_HOOKS

%ctor {
    if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.CarPlayApp"]) {
        return;
    }

    CPSStartCarPlayUDPListener();
    [CPSRuntimeInspector registerDarwinProbeListener];

    static int sCPPrefsTok = 0;
    notify_register_dispatch(kCPSDarwinPrefsChanged, &sCPPrefsTok, dispatch_get_main_queue(), ^(__unused int t) {
        [[CPSPreferences sharedInstance] reload];
        if (gCurrentDashboard) {
            CPSSendMetricsToSpringBoard(gCurrentDashboard, @"prefsChanged");
        }
    });

    if (NSClassFromString(@"DBDashboard")) {
        %init(DB_DASHBOARD_HOOKS);
        CPSLog(@"CARPLAY", @"Hooked DBDashboard safely (iOS 26.0.1 + legacy)");
    }
    if (NSClassFromString(@"DBDashboardRootViewController")) {
        %init(DB_ROOTVC_HOOKS);
        CPSLog(@"CARPLAY", @"Hooked DBDashboardRootViewController for Hybrid safe-area insets");
    }

    // Auto-run read-only CarPlayApp probe 3.5s after launch so user has iOS 26.0.1 DashBoard dump ready in Settings
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [CPSRuntimeInspector runProbeForCurrentProcessAndSave];
        CPSSendMetricsToSpringBoard(gCurrentDashboard, @"ctorReady");
    });
}
