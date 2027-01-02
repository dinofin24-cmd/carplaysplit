#import "CPSCommon.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"

static BOOL gCPSHybridActive = NO;
static BOOL gCPSHybridNativeOnRight = NO;
static CGFloat gCPSHybridRatio = 0.50;
static UIEdgeInsets gCPSDockInsets = {0, 0, 0, 0};
static __weak id gCurrentDashboard = nil;
static __weak UIViewController *gDashboardRootVC = nil;
static __weak id gAppDockVC = nil;
static int gCPListenFD = -1;
static dispatch_source_t gCPReadSource = nil;
static dispatch_queue_t gCPQueue = nil;

static BOOL CPSNativeDockShouldBeHidden(void) {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    return (prefs.enabled && prefs.dockEnabled);
}

static void CPSHideNativeDockViewsInRootVC(UIViewController *rootVC) {
    if (!rootVC) return;
    BOOL hide = CPSNativeDockShouldBeHidden();
    NSArray<NSString *> *dockViewGetters = @[
        @"stackedPrimaryDockBackgroundView",
        @"stackedPrimaryGlassDockBackgroundView",
        @"stackedPrimaryMaterialDockBackgroundView",
        @"stackedSecondaryDockBackgroundView",
        @"stackedSecondaryGlassDockBackgroundView",
        @"stackedSecondaryMaterialDockBackgroundView"
    ];
    for (NSString *selName in dockViewGetters) {
        UIView *v = CPSSafeInvoke(rootVC, selName);
        if ([v isKindOfClass:[UIView class]]) {
            v.hidden = hide;
            v.alpha = hide ? 0.0 : 1.0;
            v.userInteractionEnabled = !hide;
        }
    }

    // Also hide any native CarPlay Dock / StatusBar UIWindow so zero native dock chrome leaks through
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)sc;
        for (UIWindow *w in ws.windows) {
            NSString *clsName = NSStringFromClass([w class]) ?: @"";
            if ([clsName containsString:@"Dock"] || [clsName containsString:@"StatusBar"]) {
                w.hidden = hide;
                w.alpha = hide ? 0.0 : 1.0;
                w.userInteractionEnabled = !hide;
            }
        }
    }
}

static void CPSApplyHybridInsetsToRootVC(void) {
    UIViewController *vc = gDashboardRootVC;
    if (!vc || !vc.isViewLoaded || !vc.view) return;
    CGRect b = vc.view.bounds;
    if (CGRectIsEmpty(b)) return;

    UIEdgeInsets dockIn = CPSNativeDockShouldBeHidden() ? gCPSDockInsets : UIEdgeInsetsZero;
    CGFloat usableW = MAX(100.0, b.size.width - dockIn.left - dockIn.right);
    CGFloat leftInset = dockIn.left;
    CGFloat rightInset = dockIn.right;

    if (gCPSHybridActive) {
        CGFloat splitFromLeft = round(usableW * gCPSHybridRatio);
        if (gCPSHybridNativeOnRight) {
            // UI Phone occupies [dockIn.left .. dockIn.left + splitFromLeft]; Native CarPlay occupies Right half
            leftInset = dockIn.left + splitFromLeft;
        } else {
            // Native CarPlay occupies Left half; UI Phone occupies Right half
            rightInset = dockIn.right + MAX(0.0, usableW - splitFromLeft);
        }
    }

    vc.additionalSafeAreaInsets = UIEdgeInsetsMake(dockIn.top,
                                                   leftInset,
                                                   dockIn.bottom,
                                                   rightInset);
    CPSHideNativeDockViewsInRootVC(vc);
    [vc.view setNeedsLayout];
}

static BOOL CPSIsInternalCarPlayHelperBundleID(NSString *bid) {
    if (!bid.length) return YES;
    if ([bid isEqualToString:@"com.apple.CarPlayApp"] ||
        [bid isEqualToString:@"com.apple.CarPlayWallpaper"] ||
        [bid isEqualToString:@"com.apple.CarPlaySplashScreen"] ||
        [bid isEqualToString:@"com.apple.CarPlayTemplateUIHost"] ||
        [bid isEqualToString:@"com.apple.InCallService"] ||
        [bid isEqualToString:@"com.apple.Siri"] ||
        [bid isEqualToString:@"com.apple.siri"] ||
        [bid isEqualToString:@"com.apple.VoiceControl"] ||
        [bid isEqualToString:@"com.apple.CarCamera"] ||
        [bid isEqualToString:@"com.apple.CarClimate"] ||
        [bid isEqualToString:@"com.apple.CarRadio"] ||
        [bid isEqualToString:@"com.apple.MusicUIService"] ||
        [bid isEqualToString:@"com.carplaysplit.app"]) {
        return YES;
    }
    if ([bid hasPrefix:@"com.apple.CarPlay"] && ![bid isEqualToString:@"com.apple.CarPlaySettings"]) {
        return YES;
    }
    return NO;
}

static void CPSSendNativeCarPlayAppsToSpringBoard(void) {
    Class ctrlCls = NSClassFromString(@"DBApplicationController");
    id ctrl = CPSSafeInvoke(ctrlCls, @"sharedInstance");
    if (!ctrl) return;

    NSMutableOrderedSet<NSString *> *bids = [NSMutableOrderedSet orderedSet];
    NSArray *allApps = CPSSafeInvoke(ctrl, @"allApplications");
    if ([allApps respondsToSelector:@selector(count)]) {
        for (id app in allApps) {
            NSString *bid = CPSSafeInvoke(app, @"bundleIdentifier");
            if (!bid.length) {
                id info = CPSSafeInvoke(app, @"appInfo") ?: CPSSafeInvoke(app, @"info");
                bid = CPSSafeInvoke(info, @"bundleIdentifier");
            }
            if ([bid isKindOfClass:[NSString class]] && bid.length && !CPSIsInternalCarPlayHelperBundleID(bid)) {
                [bids addObject:bid];
            }
        }
    }

    // Also include explicit stock CarPlay app accessors if present
    for (NSString *acc in @[@"phoneApplication", @"mapsApplication", @"messagesApplication",
                            @"musicApplication", @"calendarApplication", @"booksApplication", @"settingsApplication"]) {
        id app = CPSSafeInvoke(ctrl, acc);
        NSString *bid = CPSSafeInvoke(app, @"bundleIdentifier");
        if (!bid.length) {
            id info = CPSSafeInvoke(app, @"appInfo") ?: CPSSafeInvoke(app, @"info");
            bid = CPSSafeInvoke(info, @"bundleIdentifier");
        }
        if ([bid isKindOfClass:[NSString class]] && bid.length && !CPSIsInternalCarPlayHelperBundleID(bid)) {
            [bids addObject:bid];
        }
    }

    if (bids.count == 0) return;
    NSString *csv = [[bids array] componentsJoinedByString:@","];
    // Cap packet cleanly below UDP 1400-byte MTU
    if (csv.length > 1250) {
        csv = [csv substringToIndex:1250];
        NSRange lastComma = [csv rangeOfString:@"," options:NSBackwardsSearch];
        if (lastComma.location != NSNotFound) csv = [csv substringToIndex:lastComma.location];
    }
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [@"CP_NATIVE_APPS|" stringByAppendingString:csv]);
    CPSLog(@"CARPLAY", @"Reported %lu native CarPlay apps to SpringBoard", (unsigned long)bids.count);
}

static id CPSLookupDBApplicationForBundleID(id ctrl, NSString *bundleID) {
    if (!ctrl || !bundleID.length) return nil;
    id app = CPSSafeInvoke1(ctrl, @"applicationWithBundleIdentifier:", bundleID);
    if (app) return app;
    if ([bundleID isEqualToString:@"com.apple.mobilephone"]) return CPSSafeInvoke(ctrl, @"phoneApplication");
    if ([bundleID isEqualToString:@"com.apple.Maps"]) return CPSSafeInvoke(ctrl, @"mapsApplication");
    if ([bundleID isEqualToString:@"com.apple.MobileSMS"]) return CPSSafeInvoke(ctrl, @"messagesApplication");
    if ([bundleID isEqualToString:@"com.apple.Music"]) return CPSSafeInvoke(ctrl, @"musicApplication");
    if ([bundleID isEqualToString:@"com.apple.mobilecal"]) return CPSSafeInvoke(ctrl, @"calendarApplication");
    if ([bundleID isEqualToString:@"com.apple.iBooks"]) return CPSSafeInvoke(ctrl, @"booksApplication");
    if ([bundleID isEqualToString:@"com.apple.CarPlaySettings"] || [bundleID isEqualToString:@"com.apple.Preferences"]) {
        return CPSSafeInvoke(ctrl, @"settingsApplication") ?: CPSSafeInvoke(ctrl, @"autoSettingsApplication");
    }
    return nil;
}

static BOOL CPSIsNativeCarPlayAppActive(id dash) {
    if (!dash) return NO;
    if (CPSSafeInvokeBool(dash, @"showingApp", NO)) return YES;
    @try {
        id ws = CPSSafeInvoke(dash, @"workspace");
        id st = CPSSafeInvoke(ws, @"state");
        if (st) {
            id baseEnt = CPSSafeInvoke(st, @"baseEntity");
            id stackedEnt = CPSSafeInvoke(st, @"stackedEntity");
            for (id ent in @[baseEnt ?: [NSNull null], stackedEnt ?: [NSNull null]]) {
                if (!ent || [ent isKindOfClass:[NSNull class]]) continue;
                if (CPSSafeInvokeBool(ent, @"isApplicationEntity", NO)) return YES;
                if (CPSSafeInvoke(ent, @"application") != nil) return YES;
                NSString *clsName = NSStringFromClass([ent class]) ?: @"";
                if ([clsName containsString:@"ApplicationSceneEntity"]) return YES;
            }
        }
    } @catch (NSException *__unused e) {}
    return NO;
}

static void CPSReportNativeShowingState(id dash) {
    id d = dash ?: gCurrentDashboard;
    if (!d) return;
    BOOL showing = CPSIsNativeCarPlayAppActive(d);
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"CP_NATIVE_STATE|%d", showing ? 1 : 0]);
}

static NSString *CPSCompactMethodSummary(Class cls, NSArray<NSString *> *keywords) {
    if (!cls) return @"nil";
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) {
        NSString *sel = NSStringFromSelector(method_getName(list[i]));
        BOOL match = (keywords.count == 0);
        for (NSString *kw in keywords) {
            if ([sel rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) {
                match = YES;
                break;
            }
        }
        if (match) [hits addObject:sel];
    }
    if (list) free(list);
    if (hits.count > 14) [hits removeObjectsInRange:NSMakeRange(14, hits.count - 14)];
    return [hits componentsJoinedByString:@","] ?: @"";
}

static id CPSBuildMutableWorkspaceChangeRequest(id item, NSString **outReqClsName) {
    if (!item) return nil;
    id req = nil;
    Class mutCls = NSClassFromString(@"DBMutableWorkspaceStateChangeRequest");
    Class reqCls = NSClassFromString(@"DBWorkspaceStateChangeRequest");

    if (mutCls) {
        req = [[mutCls alloc] init];
    }
    if (!req && reqCls) {
        id base = [[reqCls alloc] init];
        if (!base) base = CPSSafeInvoke(reqCls, @"request");
        if (base && [base respondsToSelector:@selector(mutableCopy)]) {
            req = [base mutableCopy];
        } else {
            req = base;
        }
    }
    if (outReqClsName) {
        *outReqClsName = req ? NSStringFromClass([req class]) : @"nil";
    }
    if (!req) return nil;

    if ([req respondsToSelector:NSSelectorFromString(@"addChangeItem:")]) {
        CPSSafeInvokeVoid1(req, @"addChangeItem:", item);
        return req;
    }
    if ([req respondsToSelector:NSSelectorFromString(@"setChangeItems:")]) {
        CPSSafeInvokeVoid1(req, @"setChangeItems:", @[item]);
        return req;
    }
    if ([req respondsToSelector:NSSelectorFromString(@"addChangeItems:")]) {
        CPSSafeInvokeVoid1(req, @"addChangeItems:", @[item]);
        return req;
    }
    return nil;
}

static BOOL CPSDispatchWorkspaceChangeRequest(id ws, id req, NSString **outMethod) {
    if (!ws || !req) return NO;
    SEL reqStateSel = NSSelectorFromString(@"requestStateChange:");
    if ([ws respondsToSelector:reqStateSel]) {
        CPSSafeInvokeVoid1(ws, @"requestStateChange:", req);
        if (outMethod) *outMethod = @"ws.requestStateChange:";
        return YES;
    }
    SEL reqStateCompSel = NSSelectorFromString(@"requestStateChange:completion:");
    if ([ws respondsToSelector:reqStateCompSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(ws, reqStateCompSel, req, nil);
        if (outMethod) *outMethod = @"ws.requestStateChange:completion:";
        return YES;
    }
    return NO;
}

static void CPSLaunchNativeCarPlayApp(NSString *bundleID) {
    if (!bundleID.length) return;
    id d = gCurrentDashboard;
    id ctrl = CPSSafeInvoke(NSClassFromString(@"DBApplicationController"), @"sharedInstance");
    id app = CPSLookupDBApplicationForBundleID(ctrl, bundleID);
    id ws = CPSSafeInvoke(d, @"workspace");

    BOOL requested = NO;
    NSString *usedMethod = @"none";
    NSString *reqClsName = @"none";
    @try {
        Class itemCls = NSClassFromString(@"DBDashboardWorkspaceStateApplicationSceneChangeItem");
        Class entCls = NSClassFromString(@"DBDashboardApplicationSceneEntity");

        if (ws && itemCls && app) {
            id item = nil;
            SEL initWithApp = NSSelectorFromString(@"initWithApplication:");
            SEL initWithAppAct = NSSelectorFromString(@"initWithApplication:activationSettings:");
            SEL initWithEnt = NSSelectorFromString(@"initWithEntity:");

            if ([itemCls instancesRespondToSelector:initWithApp]) {
                item = ((id (*)(id, SEL, id))objc_msgSend)([itemCls alloc], initWithApp, app);
            } else if ([itemCls instancesRespondToSelector:initWithAppAct]) {
                item = ((id (*)(id, SEL, id, id))objc_msgSend)([itemCls alloc], initWithAppAct, app, nil);
            } else if (entCls && [itemCls instancesRespondToSelector:initWithEnt]) {
                id ent = CPSSafeInvoke1(entCls, @"applicationSceneEntityForApplication:", app);
                if (!ent && [entCls instancesRespondToSelector:initWithApp]) {
                    ent = ((id (*)(id, SEL, id))objc_msgSend)([entCls alloc], initWithApp, app);
                }
                if (ent) {
                    item = ((id (*)(id, SEL, id))objc_msgSend)([itemCls alloc], initWithEnt, ent);
                }
            } else {
                item = [[itemCls alloc] init];
                if (item) {
                    if ([item respondsToSelector:NSSelectorFromString(@"setApplication:")]) {
                        CPSSafeInvokeVoid1(item, @"setApplication:", app);
                    } else if (entCls && [item respondsToSelector:NSSelectorFromString(@"setEntity:")]) {
                        id ent = CPSSafeInvoke1(entCls, @"applicationSceneEntityForApplication:", app);
                        if (ent) CPSSafeInvokeVoid1(item, @"setEntity:", ent);
                    }
                }
            }

            if (item) {
                // Ensure changeType is Activate (1) when DBDashboardWorkspaceStateChangeItem defaults to 0 (None)
                if ([item respondsToSelector:NSSelectorFromString(@"changeType")] &&
                    [item respondsToSelector:NSSelectorFromString(@"setChangeType:")]) {
                    if (CPSSafeInvokeInt(item, @"changeType", -1) == 0) {
                        CPSSafeInvokeVoidInt(item, @"setChangeType:", 1);
                    }
                }
                id req = CPSBuildMutableWorkspaceChangeRequest(item, &reqClsName);
                if (req) {
                    requested = CPSDispatchWorkspaceChangeRequest(ws, req, &usedMethod);
                }
            }
        }

        // Fallback Strategy 2: DBAppDockViewControllerDelegate / DBDashboard direct app selection
        if (!requested) {
            id dockVC = gAppDockVC;
            id dockDel = CPSSafeInvoke(dockVC, @"appDockViewControllerDelegate");
            NSArray *targets = @[dockDel ?: [NSNull null], d ?: [NSNull null]];
            SEL selBid = NSSelectorFromString(@"appDockViewController:didSelectBundleID:");
            SEL selApp = NSSelectorFromString(@"appDockViewController:didSelectApplication:");
            SEL selAct = NSSelectorFromString(@"activateApplication:");
            SEL selOpenBid = NSSelectorFromString(@"openApplicationWithBundleIdentifier:");

            for (id tgt in targets) {
                if (!tgt || [tgt isKindOfClass:[NSNull class]]) continue;
                if ([tgt respondsToSelector:selBid]) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(tgt, selBid, dockVC, bundleID);
                    requested = YES;
                    usedMethod = @"dockDelegate.didSelectBundleID:";
                    break;
                }
                if (app && [tgt respondsToSelector:selApp]) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(tgt, selApp, dockVC, app);
                    requested = YES;
                    usedMethod = @"dockDelegate.didSelectApplication:";
                    break;
                }
                if (app && [tgt respondsToSelector:selAct]) {
                    CPSSafeInvokeVoid1(tgt, @"activateApplication:", app);
                    requested = YES;
                    usedMethod = @"dashboard.activateApplication:";
                    break;
                }
                if ([tgt respondsToSelector:selOpenBid]) {
                    CPSSafeInvokeVoid1(tgt, @"openApplicationWithBundleIdentifier:", bundleID);
                    requested = YES;
                    usedMethod = @"dashboard.openApplicationWithBundleIdentifier:";
                    break;
                }
            }
        }
    } @catch (NSException *e) {
        CPSLog(@"CARPLAY", @"Native launch exception for %@: %@", bundleID, e.reason);
    }

    CPSLog(@"CARPLAY", @"Native CarPlay launch %@ (app=%d ws=%d requested=%d method=%@ reqCls=%@)",
           bundleID, app ? 1 : 0, ws ? 1 : 0, requested ? 1 : 0, usedMethod, reqClsName);

    if (!requested) {
        CPSLog(@"CARPLAY", @"Native launch diag: ws=[%@] req=[%@] mutReq=[%@]",
               CPSCompactMethodSummary([ws class], @[@"request", @"state", @"change", @"event"]),
               CPSCompactMethodSummary(NSClassFromString(@"DBWorkspaceStateChangeRequest"), @[@"add", @"item", @"change", @"mutable", @"init"]),
               CPSCompactMethodSummary(NSClassFromString(@"DBMutableWorkspaceStateChangeRequest"), @[@"add", @"item", @"change"]));
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, [@"CP_NATIVE_LAUNCH_FAIL|" stringByAppendingString:bundleID]);
        return;
    }

    // Verify native transition took effect; notify SpringBoard of actual showingApp state
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id dashNow = gCurrentDashboard;
        if (dashNow) {
            BOOL showing = CPSIsNativeCarPlayAppActive(dashNow);
            CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"CP_NATIVE_STATE|%d", showing ? 1 : 0]);
            if (!showing) {
                CPSLog(@"CARPLAY", @"Native launch %@ did not enter showingApp -> signaling SpringBoard fallback", bundleID);
                CPSSendUDPPacket(kCPSUDPPortSpringBoard, [@"CP_NATIVE_LAUNCH_FAIL|" stringByAppendingString:bundleID]);
            }
        }
    });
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
            CPSHideNativeDockViewsInRootVC(rootVC);
        }

        if (CPSNativeDockShouldBeHidden()) {
            // Native CarPlay Dock is hidden -> full display is owned cleanly by CarPlaySplit Dock + Unified Home
            contentFrame = fullBounds;
        } else {
            id layoutEngine = CPSSafeInvoke(rootVC, @"layoutEngine");
            CGRect sbFrame = CPSSafeInvokeRect(rootVC, @"primaryDockWindowFrame", CGRectZero);
            if (CGRectIsEmpty(sbFrame)) sbFrame = CPSSafeInvokeRect(layoutEngine, @"primaryDockWindowFrame", CGRectZero);
            if (CGRectIsEmpty(sbFrame)) sbFrame = CPSSafeInvokeRect(layoutEngine, @"dockHostWindowFrame", CGRectZero);
            if (CGRectIsEmpty(sbFrame)) sbFrame = CPSSafeInvokeRect(layoutEngine, @"statusBarWindowFrame", CGRectZero);
            if (CGRectIsEmpty(sbFrame)) {
                UIWindow *sbWin = CPSSafeInvoke(d, @"statusBarWindow");
                if ([sbWin isKindOfClass:[UIWindow class]] && !CGRectIsEmpty(sbWin.frame)) sbFrame = sbWin.frame;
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
                CGFloat dockW = (fullBounds.size.height < 400.0) ? 45.0 : 54.0;
                contentFrame = dockRight
                    ? CGRectMake(fullBounds.origin.x, fullBounds.origin.y, MAX(160.0, fullBounds.size.width - dockW), fullBounds.size.height)
                    : CGRectMake(fullBounds.origin.x + dockW, fullBounds.origin.y, MAX(160.0, fullBounds.size.width - dockW), fullBounds.size.height);
            }
        }
    }

    NSString *cleanID = [screenID stringByReplacingOccurrencesOfString:@"|" withString:@""] ?: @"";
    NSString *pkt = [NSString stringWithFormat:@"CP_METRICS|%.1f,%.1f,%.1f,%.1f|%.1f,%.1f,%.1f,%.1f|%d|%d|%@",
        contentFrame.origin.x, contentFrame.origin.y, contentFrame.size.width, contentFrame.size.height,
        fullBounds.origin.x, fullBounds.origin.y, fullBounds.size.width, fullBounds.size.height,
        dockRight ? 1 : 0, wireless ? 1 : 0, cleanID];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
    CPSReportNativeShowingState(d);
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

    BOOL showingApp = CPSIsNativeCarPlayAppActive(d);
    BOOL usedWorkspace = NO;

    @try {
        if (showingApp) {
            id ws = CPSSafeInvoke(d, @"workspace");
            Class homeItemCls = NSClassFromString(@"DBDashboardWorkspaceStateHomescreenChangeItem");
            if (ws && homeItemCls) {
                id item = [[homeItemCls alloc] init];
                if (item && [item respondsToSelector:NSSelectorFromString(@"changeType")] &&
                    [item respondsToSelector:NSSelectorFromString(@"setChangeType:")]) {
                    if (CPSSafeInvokeInt(item, @"changeType", -1) == 0) {
                        CPSSafeInvokeVoidInt(item, @"setChangeType:", 1);
                    }
                }
                id req = CPSBuildMutableWorkspaceChangeRequest(item, NULL);
                if (req) {
                    usedWorkspace = CPSDispatchWorkspaceChangeRequest(ws, req, NULL);
                }
            }
            if (!usedWorkspace) {
                if ([d respondsToSelector:NSSelectorFromString(@"_handleReturnToHomeScreenEvent:")]) {
                    CPSSafeInvokeVoid1(d, @"_handleReturnToHomeScreenEvent:", nil);
                } else if ([d respondsToSelector:NSSelectorFromString(@"handleHomeEvent")]) {
                    CPSSafeInvokeVoid(d, @"handleHomeEvent");
                }
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                CPSSwitchHomeVCToAppGridIfOnDashboard(d, rootVC);
            });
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
                    BOOL nativeRight = (parts.count >= 4) ? [parts[3] boolValue] : NO;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        gCPSHybridActive = active;
                        gCPSHybridRatio = ratio;
                        gCPSHybridNativeOnRight = nativeRight;
                        CPSApplyHybridInsetsToRootVC();
                        CPSReportNativeShowingState(gCurrentDashboard);
                    });
                }
            } else if ([msg hasPrefix:@"SB_DOCK_INSET|"]) {
                NSArray<NSString *> *parts = [msg componentsSeparatedByString:@"|"];
                if (parts.count >= 5) {
                    UIEdgeInsets ins = UIEdgeInsetsMake([parts[2] doubleValue],
                                                        [parts[1] doubleValue],
                                                        [parts[4] doubleValue],
                                                        [parts[3] doubleValue]);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        gCPSDockInsets = ins;
                        CPSApplyHybridInsetsToRootVC();
                    });
                }
            } else if ([msg hasPrefix:@"SB_LAUNCH_NATIVE|"]) {
                NSString *bid = [msg substringFromIndex:17];
                dispatch_async(dispatch_get_main_queue(), ^{
                    CPSLaunchNativeCarPlayApp(bid);
                });
            } else if ([msg isEqualToString:@"SB_REQ_NATIVE_APPS"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    CPSSendNativeCarPlayAppsToSpringBoard();
                });
            } else if ([msg isEqualToString:@"SB_GO_HOME"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    gCPSHybridActive = NO;
                    gCPSHybridNativeOnRight = NO;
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
            CPSSendNativeCarPlayAppsToSpringBoard();
        });
    }
    return obj;
}

- (void)_animateStartupToHomeScreen {
    %orig;
    gCurrentDashboard = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CPSSendMetricsToSpringBoard(self, @"startupHome");
        CPSSendNativeCarPlayAppsToSpringBoard();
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
        CPSSendNativeCarPlayAppsToSpringBoard();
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

- (void)setShowingApp:(BOOL)showing {
    %orig;
    gCurrentDashboard = self;
    CPSReportNativeShowingState(self);
}

- (void)workspace:(id)ws stateDidChangeFromState:(id)fromState toState:(id)toState {
    %orig;
    gCurrentDashboard = self;
    CPSReportNativeShowingState(self);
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
    CPSSendNativeCarPlayAppsToSpringBoard();
}

- (void)viewDidLayoutSubviews {
    %orig;
    gDashboardRootVC = (UIViewController *)self;
    CPSHideNativeDockViewsInRootVC((UIViewController *)self);
}

%end

%end // DB_ROOTVC_HOOKS

%group DB_APPDOCK_HOOKS

%hook DBAppDockViewController

- (void)viewDidLoad {
    %orig;
    gAppDockVC = self;
    if (CPSNativeDockShouldBeHidden()) {
        UIView *v = CPSSafeInvoke(self, @"view");
        if ([v isKindOfClass:[UIView class]]) {
            v.hidden = YES;
            v.alpha = 0.0;
            v.userInteractionEnabled = NO;
        }
    }
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    gAppDockVC = self;
    BOOL hide = CPSNativeDockShouldBeHidden();
    UIView *v = CPSSafeInvoke(self, @"view");
    if ([v isKindOfClass:[UIView class]]) {
        v.hidden = hide;
        v.alpha = hide ? 0.0 : 1.0;
        v.userInteractionEnabled = !hide;
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    gAppDockVC = self;
    BOOL hide = CPSNativeDockShouldBeHidden();
    UIView *v = CPSSafeInvoke(self, @"view");
    if ([v isKindOfClass:[UIView class]]) {
        v.hidden = hide;
        v.alpha = hide ? 0.0 : 1.0;
        v.userInteractionEnabled = !hide;
    }
}

%end

%end // DB_APPDOCK_HOOKS

%group DB_LAYOUT_HOOKS

%hook DBDashboardLayoutEngine

+ (double)dockShortAxisLengthForSafeAreaSize:(CGSize)sz statusBarEdge:(NSUInteger)edge {
    if (CPSNativeDockShouldBeHidden()) return 0.0;
    return %orig;
}

+ (double)dockShortAxisMarginForSafeAreaSize:(CGSize)sz statusBarEdge:(NSUInteger)edge {
    if (CPSNativeDockShouldBeHidden()) return 0.0;
    return %orig;
}

- (UIEdgeInsets)statusBarInsets {
    if (CPSNativeDockShouldBeHidden()) return UIEdgeInsetsZero;
    return %orig;
}

- (CGRect)primaryDockWindowFrame {
    if (CPSNativeDockShouldBeHidden()) return CGRectZero;
    return %orig;
}

- (CGRect)dockHostWindowFrame {
    if (CPSNativeDockShouldBeHidden()) return CGRectZero;
    return %orig;
}

- (CGRect)dockHostSceneFrame {
    if (CPSNativeDockShouldBeHidden()) return CGRectZero;
    return %orig;
}

%end

%end // DB_LAYOUT_HOOKS

%ctor {
    if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.CarPlayApp"]) {
        return;
    }

    CPSStartCarPlayUDPListener();
    [CPSRuntimeInspector registerDarwinProbeListener];

    static int sCPPrefsTok = 0;
    notify_register_dispatch(kCPSDarwinPrefsChanged, &sCPPrefsTok, dispatch_get_main_queue(), ^(__unused int t) {
        [[CPSPreferences sharedInstance] reload];
        CPSApplyHybridInsetsToRootVC();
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
        CPSLog(@"CARPLAY", @"Hooked DBDashboardRootViewController for Hybrid & custom Dock safe-area insets");
    }
    if (NSClassFromString(@"DBAppDockViewController")) {
        %init(DB_APPDOCK_HOOKS);
        CPSLog(@"CARPLAY", @"Hooked DBAppDockViewController to hide native CarPlay Dock when tweak Dock is active");
    }
    if (NSClassFromString(@"DBDashboardLayoutEngine")) {
        %init(DB_LAYOUT_HOOKS);
        CPSLog(@"CARPLAY", @"Hooked DBDashboardLayoutEngine to reclaim native CarPlay Dock space");
    }

    // Auto-run read-only CarPlayApp probe 3.5s after launch so user has iOS 26.0.1 DashBoard dump ready in Settings
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [CPSRuntimeInspector runProbeForCurrentProcessAndSave];
        CPSSendMetricsToSpringBoard(gCurrentDashboard, @"ctorReady");
        CPSSendNativeCarPlayAppsToSpringBoard();
    });
}
