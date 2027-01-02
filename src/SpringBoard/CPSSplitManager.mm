#import "CPSSplitManager.h"
#import "CPSPreferences.h"
#import "CPSDisplayHelper.h"
#import "CPSLogger.h"
#import "CPSBentoWidgetCardView.h"
#include <dlfcn.h>
#include <signal.h>

@interface CPSSplitManager ()
@property (nonatomic, strong) CPSSplitRootWindow *rootWindow;
@property (nonatomic, strong) NSMutableSet<NSString *> *hostedBundleIDs;
@property (nonatomic, strong) NSMutableSet<NSString *> *usedNavBundlesThisSession;
@property (nonatomic, strong) NSSet<NSString *> *nativeCarPlayBundleIDs;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL carScreenTemporarilyUnavailable;
@property (nonatomic, assign) int carPlayActiveToken;
@property (nonatomic, assign) int blankScreenToken;
@property (nonatomic, strong) NSTimer *autoDimTimer;
@property (nonatomic, strong) NSTimer *idleSuspendTimer;
@property (nonatomic, assign) CGFloat savedBrightness;
@property (nonatomic, assign) BOOL didAutoDim;
@property (nonatomic, assign) CPSPaneSide lastFocusedSide;
@property (nonatomic, assign) BOOL splitCollapsedToHome;
@property (nonatomic, assign) CPSLayoutMode savedModeBeforeHome;
@property (nonatomic, assign) BOOL debugSimulatorActive; // Runtime-only: ONLY toggled ON by the explicit Simulator button
@property (nonatomic, assign) BOOL lastYTiPadDarwinState;
@property (nonatomic, assign) NSInteger lastYTWatchMode;
@property (nonatomic, assign) CGSize lastYTWatchWinSize;
@property (nonatomic, assign) CGRect lastYTWatchPlayerRect;
@property (nonatomic, assign) BOOL gpuWasUnblankedByUs;
@property (nonatomic, assign) BOOL carPlayAppReportedShowingApp;
- (void)activateFavoritePresetAtIndex:(NSInteger)presetIndex;
- (void)activateStandbyMode;
@end

@implementation CPSSplitManager

+ (instancetype)sharedInstance {
    static CPSSplitManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPSSplitManager alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hostedBundleIDs = [NSMutableSet set];
        _usedNavBundlesThisSession = [NSMutableSet set];
        _carPlayActiveToken = -1;
        _blankScreenToken = -1;
        _savedBrightness = -1.0;
        _lastFocusedSide = CPSPaneSideRight;
        _savedModeBeforeHome = CPSLayoutModeDualSplit;
        _debugSimulatorActive = NO;
    }
    return self;
}

#pragma mark - Boot & Event Registration

- (void)startObservingSystemEvents {
    if (self.started) return;
    self.started = YES;

    [CPSIPCBridge sharedInstance].delegate = self;
    [[CPSIPCBridge sharedInstance] start];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleCarPlayConnectionChanged)
                                                 name:@"CarPlayIsConnectedDidChange"
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleMemoryWarning)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleThermalStateChanged)
                                                 name:NSProcessInfoThermalStateDidChangeNotification
                                               object:nil];

    __weak typeof(self) weakSelf = self;
    static int tokPrefs = 0, tokDbgToggle = 0, tokDbgOff = 0, tokKillMaps = 0, tokHUDDemo = 0;

    static NSString *sLastHomeAppConfigSig = nil;
    notify_register_dispatch(kCPSDarwinPrefsChanged, &tokPrefs, dispatch_get_main_queue(), ^(__unused int t) {
        CPSPreferences *p = [CPSPreferences sharedInstance];
        [p reload];
        [weakSelf handleCarPlayConnectionChanged];
        [weakSelf.rootWindow reloadDockAndHUDFromPreferences];
        NSString *homeSig = [NSString stringWithFormat:@"%@|%@|%@",
                             [p.carPlayHiddenBundleIDs componentsJoinedByString:@","] ?: @"",
                             [p.carPlayAppOrderBundleIDs componentsJoinedByString:@","] ?: @"",
                             [p.excludedBundleIDs componentsJoinedByString:@","] ?: @""];
        if (!sLastHomeAppConfigSig || ![sLastHomeAppConfigSig isEqualToString:homeSig]) {
            sLastHomeAppConfigSig = [homeSig copy];
            [weakSelf.rootWindow reloadUnifiedHomeAppsWithNativeBundleIDs:weakSelf.nativeCarPlayBundleIDs];
        }
        [weakSelf syncAllClientStates];
    });
    // EXCLUSIVELY this button notification has permission to open the CarPlay Simulator
    notify_register_dispatch(kCPSDarwinDebugToggle, &tokDbgToggle, dispatch_get_main_queue(), ^(__unused int t) {
        [weakSelf toggleDebugMainScreenOverlay];
    });
    notify_register_dispatch(kCPSDarwinDebugOff, &tokDbgOff, dispatch_get_main_queue(), ^(__unused int t) {
        [weakSelf setDebugMainScreenOverlay:NO];
    });
    notify_register_dispatch(kCPSDarwinKillMaps, &tokKillMaps, dispatch_get_main_queue(), ^(__unused int t) {
        [weakSelf killBackgroundMapAppsNow];
    });
    notify_register_dispatch(kCPSDarwinHUDTestDemo, &tokHUDDemo, dispatch_get_main_queue(), ^(__unused int t) {
        [weakSelf triggerHUDDemoPreview];
    });

    [self installOLEDPostLockGPUUnblankGuard];

    CPSLog(@"BOOT", @"CPSSplitManager v%@ started (iPhone 11 / 11 Pro Max @3x & OLED mode)", kCPSVersionString);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf handleCarPlayConnectionChanged];
    });
}

#pragma mark - OLED 0mW Post-Lock GPU Unblank & Auto-Dim

static void (*CPSSetBlankedFn(void))(int) {
    static void (*fn)(int) = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        fn = (void (*)(int))dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
    });
    return fn;
}

static float (*CPSGetBacklightFn(void))(void) {
    static float (*fn)(void) = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        fn = (float (*)(void))dlsym(RTLD_DEFAULT, "BKSHIDServicesGetBacklightFactor");
    });
    return fn;
}

- (BOOL)shouldKeepGPUUnblankedWhileLocked {
    return ([CPSPreferences sharedInstance].enabled &&
            [CPSPreferences sharedInstance].oledPostLockGPUUnblank &&
            self.rootWindow != nil &&
            !self.carScreenTemporarilyUnavailable &&
            [self hasAnyHostedApp]);
}

- (void)installOLEDPostLockGPUUnblankGuard {
    __weak typeof(self) weakSelf = self;
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &_blankScreenToken, dispatch_get_main_queue(), ^(int tok) {
        uint64_t blanked = 0;
        notify_get_state(tok, &blanked);
        if (blanked != 1) {
            weakSelf.gpuWasUnblankedByUs = NO;
            return;
        }
        if (![weakSelf shouldKeepGPUUnblankedWhileLocked]) return;

        // Wait 1.2s until physical OLED pixels are completely OFF (backlightFactor < 0.05)
        // then unblank ONLY the background GPU render queue (0 mW OLED, zero burn-in!)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (![weakSelf shouldKeepGPUUnblankedWhileLocked]) return;
            void (*setBlanked)(int) = CPSSetBlankedFn();
            float (*getBL)(void) = CPSGetBacklightFn();
            float bl = getBL ? getBL() : 0.0f;
            if (setBlanked && bl < 0.05f) {
                setBlanked(0);
                weakSelf.gpuWasUnblankedByUs = YES;
                CPSLog(@"OLED", @"Unblanked background GPU pipeline while OLED backlight stays OFF (factor=%.2f)", bl);
            }
        });
    });
}

- (void)reblankGPUIfLockedAndIdle {
    if (!self.gpuWasUnblankedByUs || [self shouldKeepGPUUnblankedWhileLocked]) return;
    self.gpuWasUnblankedByUs = NO;
    void (*setBlanked)(int) = CPSSetBlankedFn();
    float (*getBL)(void) = CPSGetBacklightFn();
    if (!setBlanked) return;
    id lsMgr = CPSSafeInvoke(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
    BOOL isLocked = CPSSafeInvokeBool(lsMgr, @"isUILocked", NO);
    float bl = getBL ? getBL() : 1.0f;
    if (isLocked && bl < 0.05f) {
        setBlanked(1);
        CPSLog(@"OLED", @"Re-blanked GPU pipeline (idle deep sleep 0 mW)");
    }
}

- (void)scheduleAutoDimIfNeeded {
    [self.autoDimTimer invalidate];
    self.autoDimTimer = nil;
    if (![CPSPreferences sharedInstance].autoDimPhoneOnCarPlay || !self.rootWindow || self.rootWindow.isDebugMainScreen) {
        [self restoreAutoDimBrightnessIfNeeded];
        return;
    }
    if (![self hasAnyHostedApp]) {
        [self restoreAutoDimBrightnessIfNeeded];
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.autoDimTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 repeats:NO block:^(__unused NSTimer *t) {
        if (![weakSelf hasAnyHostedApp] || !weakSelf.rootWindow || weakSelf.rootWindow.isDebugMainScreen) return;
        UIScreen *mainScr = [UIScreen mainScreen];
        if (!weakSelf.didAutoDim && mainScr.brightness > 0.12) {
            weakSelf.savedBrightness = mainScr.brightness;
            mainScr.brightness = 0.05;
            weakSelf.didAutoDim = YES;
            CPSLog(@"OLED", @"Auto-dimmed iPhone OLED brightness %.2f -> 0.05", weakSelf.savedBrightness);
        }
    }];
}

- (void)restoreAutoDimBrightnessIfNeeded {
    [self.autoDimTimer invalidate];
    self.autoDimTimer = nil;
    if (self.didAutoDim && self.savedBrightness >= 0.05) {
        [UIScreen mainScreen].brightness = self.savedBrightness;
        self.didAutoDim = NO;
        self.savedBrightness = -1.0;
    }
}

#pragma mark - CarPlay Connection Lifecycle

- (void)publishCarPlayActiveDarwinFlag:(BOOL)active {
    if (self.carPlayActiveToken == -1) {
        notify_register_check(kCPSDarwinCarPlayActive, &_carPlayActiveToken);
    }
    if (self.carPlayActiveToken != -1) {
        notify_set_state(self.carPlayActiveToken, active ? 1 : 0);
        notify_post(kCPSDarwinCarPlayActive);
    }
}

- (void)syncYouTubeIPadDarwinStateWithActiveSession:(BOOL)sessionActive {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    BOOL desired = (prefs.enabled && prefs.youtubeIPad2ColEnabled && sessionActive);

    static int sYTTok = -1;
    if (sYTTok == -1) notify_register_check(kCPSDarwinYTiPadState, &sYTTok);
    if (sYTTok != -1) {
        notify_set_state(sYTTok, desired ? 1 : 0);
        notify_post(kCPSDarwinYTiPadState);
    }

    if (desired == self.lastYTiPadDarwinState) return;
    self.lastYTiPadDarwinState = desired;

    NSString *ytBid = @"com.google.ios.youtube";
    id pm = CPSSafeInvoke(NSClassFromString(@"FBProcessManager"), @"sharedInstance");
    NSArray *procs = CPSSafeInvoke1(pm, @"processesForBundleIdentifier:", ytBid);
    NSMutableArray<NSNumber *> *pidsToKill = [NSMutableArray array];
    if ([procs respondsToSelector:@selector(count)]) {
        for (id p in procs) {
            BOOL running = CPSSafeInvokeBool(p, @"isRunning", NO);
            int pid = (int)CPSSafeInvokeInt(p, @"pid", 0);
            if (running && pid > 1) {
                [pidsToKill addObject:@(pid)];
            }
        }
    }
    if (pidsToKill.count == 0) return;

    // Never kill YouTube while exiting CarPlay if user is actively watching it on the unlocked iPhone screen
    if (!desired) {
        id front = CPSSafeInvoke([UIApplication sharedApplication], @"_accessibilityFrontMostApplication");
        NSString *frontBid = CPSSafeInvoke(front, @"bundleIdentifier");
        id lsMgr = CPSSafeInvoke(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
        BOOL phoneUnlocked = !CPSSafeInvokeBool(lsMgr, @"isUILocked", NO);
        if (phoneUnlocked && [frontBid isEqualToString:ytBid]) {
            return;
        }
    }

    BOOL rehostLeft = (self.rootWindow && [self.rootWindow.leftPane.bundleIdentifier isEqualToString:ytBid]);
    BOOL rehostRight = (self.rootWindow && [self.rootWindow.rightPane.bundleIdentifier isEqualToString:ytBid]);
    BOOL rehostBottom = (self.rootWindow && [self.rootWindow.bottomPane.bundleIdentifier isEqualToString:ytBid]);
    if (rehostLeft) [self.rootWindow.leftPane teardown];
    if (rehostRight) [self.rootWindow.rightPane teardown];
    if (rehostBottom) [self.rootWindow.bottomPane teardown];

    for (NSNumber *pn in pidsToKill) {
        kill((pid_t)pn.intValue, SIGTERM);
    }
    CPSLog(@"YT_IPAD", @"Restarted YouTube to apply iPad mode=%d (killed=%lu, rehostL=%d, rehostR=%d, rehostB=%d)",
           desired ? 1 : 0, (unsigned long)pidsToKill.count, rehostLeft ? 1 : 0, rehostRight ? 1 : 0, rehostBottom ? 1 : 0);

    if (rehostLeft || rehostRight || rehostBottom) {
        NSArray<NSNumber *> *trackedPids = [pidsToKill copy];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf pollYouTubeExitPids:trackedPids attemptsLeft:16 rehostLeft:rehostLeft rehostRight:rehostRight rehostBottom:rehostBottom];
        });
    }
}

- (void)pollYouTubeExitPids:(NSArray<NSNumber *> *)trackedPids
               attemptsLeft:(NSInteger)attemptsLeft
                 rehostLeft:(BOOL)rehostLeft
                rehostRight:(BOOL)rehostRight
               rehostBottom:(BOOL)rehostBottom {
    BOOL anyAlive = NO;
    for (NSNumber *pn in trackedPids) {
        pid_t pid = (pid_t)pn.intValue;
        if (pid > 1 && kill(pid, 0) == 0) {
            anyAlive = YES;
            if (attemptsLeft == 9) {
                kill(pid, SIGKILL);
            }
        }
    }
    __weak typeof(self) weakSelf = self;
    if (anyAlive && attemptsLeft > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf pollYouTubeExitPids:trackedPids attemptsLeft:(attemptsLeft - 1) rehostLeft:rehostLeft rehostRight:rehostRight rehostBottom:rehostBottom];
        });
        return;
    }
    // Brief 0.25s settle so FrontBoard invalidates the old FBScene before cold-launching the fresh YouTube process
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CPSSplitManager *ss = weakSelf;
        if (!ss || !ss.rootWindow) return;
        NSString *ytBid = @"com.google.ios.youtube";
        if (rehostLeft) {
            [ss.rootWindow.leftPane loadApplicationWithBundleID:ytBid displayName:@"YouTube"];
        }
        if (rehostRight) {
            [ss.rootWindow.rightPane loadApplicationWithBundleID:ytBid displayName:@"YouTube"];
        }
        if (rehostBottom) {
            [ss.rootWindow.bottomPane loadApplicationWithBundleID:ytBid displayName:@"YouTube"];
        }
        [ss rebuildHostedSetAndSync];
    });
}

- (void)scheduleAutoLaunchPresetIfConfigured {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    NSInteger autoIdx = prefs.autoLaunchPresetIndex;
    BOOL launchStandby = (autoIdx == kCPSAutoLaunchStandbySentinel);
    if (!launchStandby && (autoIdx < 0 || autoIdx >= (NSInteger)prefs.favoritePresets.count)) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CPSSplitManager *ss = weakSelf;
        if (!ss || !ss.rootWindow) return;
        if (ss.rootWindow.layoutMode == CPSLayoutModeOff && ss.rootWindow.unifiedHomeVisible) {
            if (launchStandby) {
                [ss activateStandbyMode];
            } else {
                [ss activateFavoritePresetAtIndex:autoIdx];
            }
        }
    });
}

- (void)handleCarPlayConnectionChanged {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleCarPlayConnectionChanged];
        });
        return;
    }
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.enabled) {
        [self syncYouTubeIPadDarwinStateWithActiveSession:NO];
        [self destroyWindowAndCleanup];
        return;
    }

    BOOL connected = [CPSDisplayHelper isCarPlayConnected];
    BOOL sessionActive = (connected || self.debugSimulatorActive);
    [self publishCarPlayActiveDarwinFlag:sessionActive];
    [self syncYouTubeIPadDarwinStateWithActiveSession:sessionActive];

    if (connected) {
        self.debugSimulatorActive = NO;
        id cfg = [CPSDisplayHelper carPlayDisplayConfiguration];
        BOOL staleDisplay = NO;
        if (self.rootWindow && !self.rootWindow.isDebugMainScreen && cfg) {
            id winCfg = CPSSafeInvoke(self.rootWindow.nativeWindow, @"displayConfiguration");
            if (winCfg && ![winCfg isEqual:cfg]) {
                staleDisplay = YES;
                CPSLog(@"CARPLAY", @"Detected new CarPlay FBSDisplayConfiguration -> recreating CPSSplitRootWindow");
            }
        }
        if (!self.rootWindow || self.rootWindow.isDebugMainScreen || staleDisplay) {
            [self destroyWindowAndCleanup];
            self.rootWindow = [[CPSSplitRootWindow alloc] initWithDisplayConfiguration:cfg debugOnMainScreen:NO];
            self.rootWindow.delegate = self;
            self.rootWindow.leftPane.delegate = self;
            self.rootWindow.rightPane.delegate = self;
            self.rootWindow.bottomPane.delegate = self;
            self.rootWindow.splitRatio = prefs.defaultSplitRatio;
            [self.rootWindow reloadUnifiedHomeAppsWithNativeBundleIDs:self.nativeCarPlayBundleIDs];
            [self.rootWindow show];
            [self refreshNativeCarPlayShowingAppState];
            [[CPSIPCBridge sharedInstance] requestNativeAppsFromCarPlayApp];
            [self scheduleAutoLaunchPresetIfConfigured];
            [self syncAllClientStates];
            CPSLog(@"CARPLAY", @"Attached CPSSplitRootWindow to live CarPlay display");
        }
    } else if (self.debugSimulatorActive) {
        if (!self.rootWindow) {
            self.rootWindow = [[CPSSplitRootWindow alloc] initWithDisplayConfiguration:nil debugOnMainScreen:YES];
            self.rootWindow.delegate = self;
            self.rootWindow.leftPane.delegate = self;
            self.rootWindow.rightPane.delegate = self;
            self.rootWindow.bottomPane.delegate = self;
            self.rootWindow.splitRatio = prefs.defaultSplitRatio;
            [self.rootWindow reloadUnifiedHomeAppsWithNativeBundleIDs:self.nativeCarPlayBundleIDs];
            [self.rootWindow show];
            [self scheduleAutoLaunchPresetIfConfigured];
            [self syncAllClientStates];
            CPSLog(@"CARPLAY", @"Attached FULL-SCREEN LANDSCAPE CarPlay Simulator on main iPhone screen");
        }
    } else {
        [self destroyWindowAndCleanup];
    }
}

- (void)setDebugMainScreenOverlay:(BOOL)enabled {
    if (enabled) {
        CPSPreferences *prefs = [CPSPreferences sharedInstance];
        [prefs reload];
        if (!prefs.enabled) {
            prefs.enabled = YES;
            [prefs save];
        }
    }
    self.debugSimulatorActive = enabled;
    [self handleCarPlayConnectionChanged];
}

- (void)toggleDebugMainScreenOverlay {
    [self setDebugMainScreenOverlay:!self.debugSimulatorActive];
}

- (void)destroyWindowAndCleanup {
    [self restoreAutoDimBrightnessIfNeeded];
    [self.idleSuspendTimer invalidate];
    self.idleSuspendTimer = nil;
    self.carPlayAppReportedShowingApp = NO;
    if (!self.rootWindow) return;

    BOOL wasRealCarPlay = !self.rootWindow.isDebugMainScreen;
    [self.rootWindow hideAndDestroy];
    self.rootWindow = nil;
    self.carScreenTemporarilyUnavailable = NO;

    @synchronized (self.hostedBundleIDs) {
        [self.hostedBundleIDs removeAllObjects];
    }
    [[CPSIPCBridge sharedInstance] sendHybridStateToCarPlayApp:NO splitRatio:0.50 nativeOnRight:NO];
    [self syncYouTubeIPadDarwinStateWithActiveSession:NO];
    [self syncAllClientStates];

    // Zero Idle Drain: stop background navigation maps that were opened during CarPlay session
    if (wasRealCarPlay && [CPSPreferences sharedInstance].deepMapFreezeEnabled) {
        [self killBackgroundMapAppsNow];
    }
    [self reblankGPUIfLockedAndIdle];
}

#pragma mark - Native CarPlay Scene Ground-Truth Detection

static BOOL CPSIsSystemCarPlaySceneBundleID(NSString *bid) {
    if (!bid.length) return YES;
    if ([bid isEqualToString:@"com.apple.springboard"] ||
        [bid isEqualToString:@"com.apple.CarPlayApp"] ||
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

- (BOOL)hasForegroundNativeCarPlayAppScene {
    id sceneMgr = CPSSafeInvoke(NSClassFromString(@"FBSceneManager"), @"sharedInstance");
    if (!sceneMgr) return NO;
    SEL enumSel = NSSelectorFromString(@"enumerateScenesWithBlock:");
    if (![sceneMgr respondsToSelector:enumSel]) return NO;

    __block BOOL found = NO;
    @try {
        ((void (*)(id, SEL, void (^)(id, BOOL *)))objc_msgSend)(sceneMgr, enumSel, ^(id scene, BOOL *stop) {
            if (!scene) return;
            if ([scene respondsToSelector:@selector(isValid)] && !CPSSafeInvokeBool(scene, @"isValid", YES)) return;
            id settings = CPSSafeInvoke(scene, @"settings");
            if (!settings || !CPSSafeInvokeBool(settings, @"isForeground", NO)) return;

            id dispCfg = CPSSafeInvoke(settings, @"displayConfiguration");
            id dispID = CPSSafeInvoke(dispCfg, @"identity") ?: CPSSafeInvoke(settings, @"displayIdentity");
            BOOL isCar = CPSSafeInvokeBool(dispID, @"isCarDisplay", NO);
            if (!isCar && dispID) {
                NSString *desc = [dispID description] ?: @"";
                if ([desc containsString:@"Car["] || [desc containsString:@"CarDisplay"]) isCar = YES;
            }
            if (!isCar && dispCfg && !CPSSafeInvokeBool(dispCfg, @"isMainDisplay", YES)) {
                NSString *desc = [dispCfg description] ?: @"";
                if ([desc containsString:@"Car"] || [desc containsString:@"Stark"]) isCar = YES;
            }
            if (!isCar) return;

            id proc = CPSSafeInvoke(scene, @"clientProcess");
            NSString *bid = CPSSafeInvoke(proc, @"bundleIdentifier");
            if (!bid.length) {
                id handle = CPSSafeInvoke(scene, @"clientHandle");
                bid = CPSSafeInvoke(handle, @"bundleIdentifier");
            }
            if ([bid isKindOfClass:[NSString class]] && bid.length && !CPSIsSystemCarPlaySceneBundleID(bid)) {
                found = YES;
                if (stop) *stop = YES;
            }
        });
    } @catch (NSException *__unused e) {}
    return found;
}

- (void)refreshNativeCarPlayShowingAppState {
    if (!self.rootWindow || self.rootWindow.isDebugMainScreen) return;
    BOOL effective = self.carPlayAppReportedShowingApp || [self hasForegroundNativeCarPlayAppScene];
    if (self.rootWindow.nativeCarPlayShowingApp != effective) {
        self.rootWindow.nativeCarPlayShowingApp = effective;
        [self.rootWindow relayoutAnimated:NO];
    }
}

#pragma mark - Hosted State & Deep Map Freeze

- (BOOL)isBundleIDHostedOnCarPlay:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    @synchronized (self.hostedBundleIDs) {
        return [self.hostedBundleIDs containsObject:bundleID];
    }
}

- (BOOL)hasAnyHostedApp {
    @synchronized (self.hostedBundleIDs) {
        return self.hostedBundleIDs.count > 0;
    }
}

- (BOOL)isCarPlaySessionActive {
    return (self.rootWindow != nil);
}

- (void)handleThermalStateChanged {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleThermalStateChanged];
        });
        return;
    }
    if (!self.rootWindow) return;
    NSInteger level = (NSInteger)[NSProcessInfo processInfo].thermalState;
    [[CPSIPCBridge sharedInstance] broadcastCommandToAllClients:[NSString stringWithFormat:@"THERMAL|%ld", (long)level]];
    if (level >= NSProcessInfoThermalStateSerious) {
        CPSLog(@"POWER", @"Thermal state=%ld -> stepping down client FPS & VRAM ceiling", (long)level);
        [self.rootWindow relayoutAnimated:NO];
    }
}

- (void)scheduleIdlePaneSuspendIfNeeded {
    [self.idleSuspendTimer invalidate];
    self.idleSuspendTimer = nil;
    if (!self.rootWindow) return;

    BOOL onHomeOrStandby = (self.rootWindow.unifiedHomeVisible || self.rootWindow.layoutMode == CPSLayoutModeOff);
    if (!onHomeOrStandby) return;

    BOOL hasHiddenPanes = (self.rootWindow.leftPane.bundleIdentifier.length > 0 ||
                           self.rootWindow.rightPane.bundleIdentifier.length > 0 ||
                           self.rootWindow.bottomPane.bundleIdentifier.length > 0);
    if (!hasHiddenPanes) return;

    __weak typeof(self) weakSelf = self;
    self.idleSuspendTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:NO block:^(__unused NSTimer *t) {
        CPSSplitManager *ss = weakSelf;
        if (!ss || !ss.rootWindow) return;
        if (!ss.rootWindow.unifiedHomeVisible && ss.rootWindow.layoutMode != CPSLayoutModeOff) return;
        BOOL toreAny = NO;
        NSArray<CPSPaneController *> *panes = @[ss.rootWindow.leftPane, ss.rootWindow.rightPane, ss.rootWindow.bottomPane];
        for (CPSPaneController *p in panes) {
            if (p.view.hidden && p.bundleIdentifier.length && ![ss isBundleIDProtectedAsHUDSource:p.bundleIdentifier]) {
                [p teardown];
                toreAny = YES;
            }
        }
        if (toreAny) {
            CPSLog(@"POWER", @"Auto-suspended hidden UI Phone panes after 30s on Home to reclaim RAM/VRAM");
            [ss rebuildHostedSetAndSync];
        }
    }];
}

- (void)handleMemoryWarning {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleMemoryWarning];
        });
        return;
    }
    CPSLog(@"POWER", @"SpringBoard received low-memory warning — purging caches & idle background maps");
    [self.rootWindow.trafficHUDView clearSignImageCache];
    CPSPurgeBentoGraphicCaches();
    CPSPurgeCachedAppIcons();
    [[CPSIPCBridge sharedInstance] broadcastCommandToAllClients:@"LOW_MEM"];
    if ([CPSPreferences sharedInstance].deepMapFreezeEnabled) {
        [self killBackgroundMapAppsNow];
    }
}

- (BOOL)isSceneActivelyHosted:(id)fbScene {
    return [CPSSceneHost isSceneRegisteredAsActive:fbScene];
}

- (void)applyProtectedOverrideIfNeededForScene:(id)fbScene mutableSettings:(id)mutableSettings {
    if (!fbScene || !mutableSettings) return;
    [CPSSceneHost applyRegisteredOverrideForScene:fbScene mutableSettings:mutableSettings];
}

- (void)rebuildHostedSetAndSync {
    NSSet<NSString *> *activeCopy = nil;
    @synchronized (self.hostedBundleIDs) {
        [self.hostedBundleIDs removeAllObjects];
        if (self.rootWindow && !self.rootWindow.leftPane.view.hidden && self.rootWindow.leftPane.bundleIdentifier.length) {
            NSString *lid = self.rootWindow.leftPane.bundleIdentifier;
            [self.hostedBundleIDs addObject:lid];
            if (CPSIsNavigationBundleID(lid)) [self.usedNavBundlesThisSession addObject:lid];
        }
        if (self.rootWindow && !self.rootWindow.rightPane.view.hidden && self.rootWindow.rightPane.bundleIdentifier.length) {
            NSString *rid = self.rootWindow.rightPane.bundleIdentifier;
            [self.hostedBundleIDs addObject:rid];
            if (CPSIsNavigationBundleID(rid)) [self.usedNavBundlesThisSession addObject:rid];
        }
        if (self.rootWindow && !self.rootWindow.bottomPane.view.hidden && self.rootWindow.bottomPane.bundleIdentifier.length) {
            NSString *bid = self.rootWindow.bottomPane.bundleIdentifier;
            [self.hostedBundleIDs addObject:bid];
            if (CPSIsNavigationBundleID(bid)) [self.usedNavBundlesThisSession addObject:bid];
        }
        activeCopy = [self.hostedBundleIDs copy];
    }

    if (self.rootWindow) {
        BOOL splitVis = (self.rootWindow.layoutMode != CPSLayoutModeOff);
        [self.rootWindow.dockView updateActiveHostedBundleIDs:activeCopy splitVisible:splitVis];
        if ([self.rootWindow.leftPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
            [self.rootWindow.leftPane updateYouTubeWatchMode:self.lastYTWatchMode
                                                  windowSize:self.lastYTWatchWinSize
                                                  playerRect:self.lastYTWatchPlayerRect];
        }
        if ([self.rootWindow.rightPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
            [self.rootWindow.rightPane updateYouTubeWatchMode:self.lastYTWatchMode
                                                   windowSize:self.lastYTWatchWinSize
                                                   playerRect:self.lastYTWatchPlayerRect];
        }
        if ([self.rootWindow.bottomPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
            [self.rootWindow.bottomPane updateYouTubeWatchMode:self.lastYTWatchMode
                                                    windowSize:self.lastYTWatchWinSize
                                                    playerRect:self.lastYTWatchPlayerRect];
        }
    }

    BOOL hybrid = (self.rootWindow &&
                   (self.rootWindow.layoutMode == CPSLayoutModeHybridLeftNative ||
                    self.rootWindow.layoutMode == CPSLayoutModeBento3));
    if (hybrid) {
        [self refreshNativeCarPlayShowingAppState];
    }
    CGFloat ratio = self.rootWindow ? self.rootWindow.splitRatio : 0.50;
    BOOL nativeOnRight = (self.rootWindow && self.rootWindow.hybridNativeOnRight);
    [[CPSIPCBridge sharedInstance] sendHybridStateToCarPlayApp:hybrid splitRatio:ratio nativeOnRight:nativeOnRight];

    [self syncAllClientStates];
    [self scheduleAutoDimIfNeeded];
    [self scheduleIdlePaneSuspendIfNeeded];
    if (![self hasAnyHostedApp]) {
        [self reblankGPUIfLockedAndIdle];
    }
}

- (BOOL)isBundleIDProtectedAsHUDSource:(NSString *)bid {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    return (prefs.hudEnabled && CPSMatchesHUDSource(bid, prefs.hudSource));
}

- (void)syncAllClientStates {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    NSSet<NSString *> *activeSet = nil;
    @synchronized (self.hostedBundleIDs) {
        activeSet = [self.hostedBundleIDs copy];
    }

    // Broadcast live Traffic HUD config + thermal level to all running client apps
    NSString *hudCfgCmd = [NSString stringWithFormat:@"HUD_CFG|%d|%ld|%d",
                           prefs.hudEnabled ? 1 : 0,
                           (long)prefs.hudSource,
                           prefs.hudDebugLogEnabled ? 1 : 0];
    [[CPSIPCBridge sharedInstance] broadcastCommandToAllClients:hudCfgCmd];
    NSInteger thermalLvl = (NSInteger)[NSProcessInfo processInfo].thermalState;
    [[CPSIPCBridge sharedInstance] broadcastCommandToAllClients:[NSString stringWithFormat:@"THERMAL|%ld", (long)thermalLvl]];

    // Update active panes
    for (NSString *bid in activeSet) {
        [[CPSIPCBridge sharedInstance] sendCommand:@"CARPLAY_HOSTED|1" toBundleID:bid];
        [[CPSIPCBridge sharedInstance] sendCommand:@"MAP_FREEZE|0" toBundleID:bid];
        [[CPSIPCBridge sharedInstance] sendCommand:(prefs.gpu3xThermalCapEnabled ? @"FPS_CAP|1" : @"FPS_CAP|0") toBundleID:bid];
    }

    // Deep-Freeze occluded background navigation maps ONLY when Split/Single completely covers native CarPlay!
    // In Off, Hybrid, or Bento3 modes, native CarPlay maps on the primary half MUST NEVER be frozen.
    BOOL nativeCarPlayVisible = (!self.rootWindow ||
                                 self.rootWindow.layoutMode == CPSLayoutModeOff ||
                                 self.rootWindow.layoutMode == CPSLayoutModeHybridLeftNative ||
                                 self.rootWindow.layoutMode == CPSLayoutModeBento3);
    NSMutableSet<NSString *> *navCandidates = [NSMutableSet setWithArray:@[
        @"com.waze.iphone", @"com.google.Maps", @"com.apple.Maps", @"vn.vietmap.live", @"com.vietmap.live"
    ]];
    [navCandidates unionSet:self.usedNavBundlesThisSession];

    for (NSString *navBid in navCandidates) {
        if ([activeSet containsObject:navBid]) continue;
        [[CPSIPCBridge sharedInstance] sendCommand:@"CARPLAY_HOSTED|0" toBundleID:navBid];
        BOOL shouldFreeze = (!nativeCarPlayVisible &&
                             prefs.deepMapFreezeEnabled &&
                             ![self isBundleIDProtectedAsHUDSource:navBid]);
        [[CPSIPCBridge sharedInstance] sendCommand:(shouldFreeze ? @"MAP_FREEZE|1" : @"MAP_FREEZE|0") toBundleID:navBid];
    }

    // Sync YouTube iPad mode across all CarPlay/Simulator modes whenever enabled in Settings
    BOOL sessionActive = (self.rootWindow != nil);
    [self syncYouTubeIPadDarwinStateWithActiveSession:sessionActive];
    BOOL ytIPadNow = (prefs.enabled && prefs.youtubeIPad2ColEnabled && sessionActive);
    [[CPSIPCBridge sharedInstance] sendCommand:(ytIPadNow ? @"YT_IPAD|1" : @"YT_IPAD|0") toBundleID:@"com.google.ios.youtube"];
}

- (void)killBackgroundMapAppsNow {
    NSMutableSet<NSString *> *targets = [NSMutableSet setWithArray:@[
        @"com.waze.iphone", @"com.google.Maps"
    ]];
    [targets unionSet:self.usedNavBundlesThisSession];

    id pm = CPSSafeInvoke(NSClassFromString(@"FBProcessManager"), @"sharedInstance");
    id front = CPSSafeInvoke([UIApplication sharedApplication], @"_accessibilityFrontMostApplication");
    NSString *frontBid = CPSSafeInvoke(front, @"bundleIdentifier");
    id lsMgr = CPSSafeInvoke(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
    BOOL phoneUnlocked = !CPSSafeInvokeBool(lsMgr, @"isUILocked", NO);

    for (NSString *bid in targets) {
        if ([self isBundleIDHostedOnCarPlay:bid]) continue;
        if ([self isBundleIDProtectedAsHUDSource:bid]) continue;
        if (phoneUnlocked && [bid isEqualToString:frontBid]) continue;
        [[CPSIPCBridge sharedInstance] sendCommand:@"MAP_FREEZE|1" toBundleID:bid];

        NSArray *procs = CPSSafeInvoke1(pm, @"processesForBundleIdentifier:", bid);
        for (id p in procs) {
            BOOL running = CPSSafeInvokeBool(p, @"isRunning", NO);
            int pid = (int)CPSSafeInvokeInt(p, @"pid", 0);
            if (running && pid > 1) {
                CPSLog(@"POWER", @"Terminating idle background map app %@ (pid=%d) for Zero Idle Drain", bid, pid);
                kill(pid, SIGTERM);
            }
        }
    }
    [self.usedNavBundlesThisSession removeAllObjects];
}

- (void)triggerHUDDemoPreview {
    if (!self.rootWindow) {
        CPSLog(@"HUD", @"Skipped HUD demo preview: CarPlay or Simulator is not currently open");
        return;
    }
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    [prefs reload];
    if (!prefs.hudEnabled) {
        prefs.hudEnabled = YES;
        [prefs save];
    }
    [self.rootWindow reloadDockAndHUDFromPreferences];
    [self.rootWindow.trafficHUDView runDemoPreview];
    CPSLog(@"HUD", @"Triggered 11s Traffic Alert HUD demo preview (source=%@)", CPSHUDSourceDisplayName(prefs.hudSource));
}

- (void)releaseBundleIDBackToPhone:(NSString *)bundleID {
    if (!bundleID.length || !self.rootWindow) return;
    if ([self.rootWindow.leftPane.bundleIdentifier isEqualToString:bundleID]) {
        [self paneControllerDidRequestClose:self.rootWindow.leftPane];
    } else if ([self.rootWindow.rightPane.bundleIdentifier isEqualToString:bundleID]) {
        [self paneControllerDidRequestClose:self.rootWindow.rightPane];
    } else if ([self.rootWindow.bottomPane.bundleIdentifier isEqualToString:bundleID]) {
        [self paneControllerDidRequestClose:self.rootWindow.bottomPane];
    }
}

- (void)exitSplitWorkspace {
    if (!self.rootWindow) return;
    self.splitCollapsedToHome = NO;
    if (self.rootWindow.isDebugMainScreen) {
        [self setDebugMainScreenOverlay:NO];
        return;
    }
    [self.rootWindow dismissLayoutMenu];
    [self.rootWindow hideKeyboard];
    [self.rootWindow.leftPane teardown];
    [self.rootWindow.rightPane teardown];
    [self.rootWindow.bottomPane teardown];
    self.rootWindow.activePresetIndex = -1;
    self.rootWindow.presetAutoHideDock = NO;
    self.rootWindow.slotAKind = CPSPresetSlotUIPhoneApp;
    self.rootWindow.slotBKind = CPSPresetSlotUIPhoneApp;
    self.rootWindow.cinemaFullscreenActive = NO;
    self.rootWindow.layoutMode = CPSLayoutModeOff;
    [self.rootWindow relayoutAnimated:YES];
    [self rebuildHostedSetAndSync];
}

#pragma mark - Favorite Presets (Mẫu yêu thích)

static NSString *CPSResolveDisplayNameForBundleID(NSString *bundleID) {
    if (!bundleID.length) return @"";
    Class wsCls = NSClassFromString(@"LSApplicationProxy");
    id proxy = CPSSafeInvoke1(wsCls, @"applicationProxyForIdentifier:", bundleID);
    NSString *loc = CPSSafeInvoke(proxy, @"localizedName");
    if ([loc isKindOfClass:[NSString class]] && loc.length) return loc;
    return [[bundleID componentsSeparatedByString:@"."] lastObject] ?: bundleID;
}

- (void)activateFavoritePresetAtIndex:(NSInteger)presetIndex {
    if (!self.rootWindow) return;
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    [prefs reload];
    NSArray<CPSFavoritePreset *> *presets = prefs.favoritePresets ?: @[];
    if (presetIndex < 0 || presetIndex >= (NSInteger)presets.count) return;

    CPSFavoritePreset *preset = [presets[(NSUInteger)presetIndex] copy];
    [preset sanitizeInPlace];

    CPSSplitRootWindow *window = self.rootWindow;
    [window hideKeyboard];
    [window dismissLayoutMenu];
    [window dismissAppPicker];

    self.splitCollapsedToHome = NO;
    window.cinemaFullscreenActive = NO;
    window.unifiedHomeVisible = NO;
    window.activePresetIndex = presetIndex;
    window.presetAutoHideDock = preset.autoHideDock;
    window.activeInfoFieldMask = preset.infoFieldMask;
    window.splitRatio = preset.splitRatio;
    window.bentoTopRatio = preset.bentoTopRatio;
    window.hybridNativeOnRight = preset.primaryOnRight;

    // Teardown existing scenes cleanly so 4GB RAM never exceeds 2 UI Phone scenes
    [window.leftPane teardown];
    [window.rightPane teardown];
    [window.bottomPane teardown];

    if (preset.style == CPSPresetLayoutStyleBento3) {
        window.layoutMode = CPSLayoutModeBento3;
        window.slotAKind = preset.slotSecondaryKind;
        window.slotBKind = preset.slotTertiaryKind;
        [window relayoutAnimated:NO];

        // 1. Primary Large Pane (always Native CarPlay)
        if (preset.primaryBundleID.length > 0) {
            NSString *pName = CPSResolveDisplayNameForBundleID(preset.primaryBundleID);
            if (window.isDebugMainScreen) {
                CPSPaneController *simNatPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
                [simNatPane loadApplicationWithBundleID:preset.primaryBundleID displayName:pName];
            } else {
                window.nativeCarPlayShowingApp = YES;
                [[CPSIPCBridge sharedInstance] sendLaunchNativeAppToCarPlayApp:preset.primaryBundleID];
            }
        }

        // 2. Top Stacked Card (Slot A)
        if (preset.slotSecondaryKind == CPSPresetSlotUIPhoneApp && preset.secondaryBundleID.length > 0) {
            CPSPaneController *topUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
            [topUIPane loadApplicationWithBundleID:preset.secondaryBundleID
                                       displayName:CPSResolveDisplayNameForBundleID(preset.secondaryBundleID)];
        }

        // 3. Bottom Stacked Card (Slot B)
        if (preset.slotTertiaryKind == CPSPresetSlotUIPhoneApp && preset.tertiaryBundleID.length > 0) {
            [window.bottomPane loadApplicationWithBundleID:preset.tertiaryBundleID
                                               displayName:CPSResolveDisplayNameForBundleID(preset.tertiaryBundleID)];
        }
    } else if (preset.style == CPSPresetLayoutStyleHybrid) {
        window.layoutMode = CPSLayoutModeHybridLeftNative;
        window.slotAKind = preset.slotSecondaryKind;
        window.slotBKind = CPSPresetSlotUIPhoneApp;
        [window relayoutAnimated:NO];

        if (preset.primaryBundleID.length > 0) {
            NSString *pName = CPSResolveDisplayNameForBundleID(preset.primaryBundleID);
            if (window.isDebugMainScreen) {
                CPSPaneController *simNatPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
                [simNatPane loadApplicationWithBundleID:preset.primaryBundleID displayName:pName];
            } else {
                window.nativeCarPlayShowingApp = YES;
                [[CPSIPCBridge sharedInstance] sendLaunchNativeAppToCarPlayApp:preset.primaryBundleID];
            }
        }
        if (preset.slotSecondaryKind == CPSPresetSlotUIPhoneApp && preset.secondaryBundleID.length > 0) {
            CPSPaneController *uiPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
            [uiPane loadApplicationWithBundleID:preset.secondaryBundleID
                                    displayName:CPSResolveDisplayNameForBundleID(preset.secondaryBundleID)];
        }
    } else {
        // Dual Split 2-Pane
        window.layoutMode = CPSLayoutModeDualSplit;
        window.slotAKind = preset.slotPrimaryKind;
        window.slotBKind = preset.slotSecondaryKind;
        [window relayoutAnimated:NO];

        if (preset.slotPrimaryKind == CPSPresetSlotUIPhoneApp && preset.primaryBundleID.length > 0) {
            [window.leftPane loadApplicationWithBundleID:preset.primaryBundleID
                                             displayName:CPSResolveDisplayNameForBundleID(preset.primaryBundleID)];
        }
        if (preset.slotSecondaryKind == CPSPresetSlotUIPhoneApp && preset.secondaryBundleID.length > 0) {
            [window.rightPane loadApplicationWithBundleID:preset.secondaryBundleID
                                              displayName:CPSResolveDisplayNameForBundleID(preset.secondaryBundleID)];
        }
    }

    [window relayoutAnimated:YES];
    [self rebuildHostedSetAndSync];
    CPSLog(@"PRESET", @"Activated favorite preset #%ld '%@' (style=%ld ratio=%.2f autoHideDock=%d)",
           (long)(presetIndex + 1), preset.name, (long)preset.style, preset.splitRatio, preset.autoHideDock ? 1 : 0);
}

- (void)activateStandbyMode {
    if (!self.rootWindow) return;
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    [prefs reload];

    CPSSplitRootWindow *window = self.rootWindow;
    [window hideKeyboard];
    [window dismissLayoutMenu];
    [window dismissAppPicker];

    self.splitCollapsedToHome = NO;
    window.cinemaFullscreenActive = NO;
    window.unifiedHomeVisible = NO;
    window.activePresetIndex = -1;
    window.presetAutoHideDock = NO;

    [window.leftPane teardown];
    [window.rightPane teardown];

    CPSPresetSlotKind botKind = prefs.standbyBottomKind;
    if (botKind != CPSPresetSlotUIPhoneApp && botKind != CPSPresetSlotMusicWidget && botKind != CPSPresetSlotInfoWidget) {
        botKind = CPSPresetSlotMusicWidget;
    }

    window.layoutMode = CPSLayoutModeStandby;
    window.slotBKind = botKind;
    [window.standbyView reloadFromPreferences];

    if (botKind == CPSPresetSlotUIPhoneApp) {
        NSString *bid = prefs.standbyBottomBundleID.length ? prefs.standbyBottomBundleID : @"com.google.ios.youtube";
        [window relayoutAnimated:NO];
        if (![window.bottomPane.bundleIdentifier isEqualToString:bid]) {
            [window.bottomPane loadApplicationWithBundleID:bid displayName:CPSResolveDisplayNameForBundleID(bid)];
        }
    } else {
        [window.bottomPane teardown];
    }

    [window relayoutAnimated:YES];
    [self rebuildHostedSetAndSync];
    CPSLog(@"STANDBY", @"Activated 3D Standby mode (theme=%ld lights=%d motion3D=%d bottomKind=%ld bid=%@)",
           (long)prefs.standbyThemeIndex,
           prefs.standbyLightsEnabled ? 1 : 0,
           prefs.standbyMotion3DEnabled ? 1 : 0,
           (long)botKind,
           prefs.standbyBottomBundleID ?: @"");
}

#pragma mark - CPSSplitRootWindowDelegate

- (void)splitRootWindow:(CPSSplitRootWindow *)window didChangeSplitRatio:(CGFloat)ratio {
    [[CPSPreferences sharedInstance] updateValue:@(ratio) forKey:@"defaultSplitRatio"];
    [self rebuildHostedSetAndSync];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didSelectFavoritePresetAtIndex:(NSInteger)presetIndex {
    [self activateFavoritePresetAtIndex:presetIndex];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window
    didSelectWidgetKind:(CPSPresetSlotKind)widgetKind
                 target:(CPSPickerTarget)target {
    self.splitCollapsedToHome = NO;
    window.unifiedHomeVisible = NO;
    window.cinemaFullscreenActive = NO;

    if (target == CPSPickerTargetStandbyBottom) {
        [window.bottomPane teardown];
        window.layoutMode = CPSLayoutModeStandby;
        window.slotBKind = widgetKind;
        [[CPSPreferences sharedInstance] updateValue:@(widgetKind) forKey:@"standbyBottomKind"];
    } else if (target == CPSPickerTargetBentoTop) {
        CPSPaneController *topUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        [topUIPane teardown];
        window.layoutMode = CPSLayoutModeBento3;
        window.slotAKind = widgetKind;
    } else if (target == CPSPickerTargetBentoBottom) {
        [window.bottomPane teardown];
        window.layoutMode = CPSLayoutModeBento3;
        window.slotBKind = widgetKind;
    } else if (target == CPSPickerTargetHybridRight) {
        CPSPaneController *uiPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        [uiPane teardown];
        window.layoutMode = CPSLayoutModeHybridLeftNative;
        window.slotAKind = widgetKind;
    } else if (target == CPSPickerTargetLeft) {
        [window.leftPane teardown];
        window.layoutMode = CPSLayoutModeDualSplit;
        window.slotAKind = widgetKind;
    } else if (target == CPSPickerTargetRight) {
        [window.rightPane teardown];
        window.layoutMode = CPSLayoutModeDualSplit;
        window.slotBKind = widgetKind;
    }

    [window relayoutAnimated:YES];
    [self rebuildHostedSetAndSync];
    CPSLog(@"WIDGET", @"Assigned widgetKind=%ld to target=%ld", (long)widgetKind, (long)target);
}

- (void)splitRootWindowDidRequestSwapPanes:(CPSSplitRootWindow *)window {
    if (window.layoutMode == CPSLayoutModeBento3) {
        // Swap Native CarPlay large pane <-> Stacked 2-card column while keeping splitRatio & bottomPane intact
        BOOL newNativeOnRight = !window.hybridNativeOnRight;
        CPSPaneController *oldTopUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        CPSPaneController *newTopUIPane = newNativeOnRight ? window.leftPane : window.rightPane;
        CPSPaneController *oldSimNatPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
        CPSPaneController *newSimNatPane = newNativeOnRight ? window.rightPane : window.leftPane;

        NSString *topBid = [oldTopUIPane.bundleIdentifier copy];
        NSString *topName = [oldTopUIPane.displayName copy];
        NSString *natBid = window.isDebugMainScreen ? [oldSimNatPane.bundleIdentifier copy] : nil;
        NSString *natName = window.isDebugMainScreen ? [oldSimNatPane.displayName copy] : nil;

        if (topBid.length) [oldTopUIPane teardownKeepingForeground:YES];
        if (natBid.length) [oldSimNatPane teardownKeepingForeground:YES];

        self.splitCollapsedToHome = NO;
        window.unifiedHomeVisible = NO;
        window.hybridNativeOnRight = newNativeOnRight;
        [window relayoutAnimated:NO];

        if (natBid.length && window.isDebugMainScreen) {
            [newSimNatPane loadApplicationWithBundleID:natBid displayName:natName];
        }
        if (topBid.length && window.slotAKind == CPSPresetSlotUIPhoneApp) {
            [newTopUIPane loadApplicationWithBundleID:topBid displayName:topName];
        }
        [window relayoutAnimated:YES];
        [self rebuildHostedSetAndSync];
        CPSLog(@"SWAP", @"Bento3 swapped -> Native=%@ ratio=%.2f", newNativeOnRight ? @"RIGHT" : @"LEFT", window.splitRatio);
        return;
    }

    if (window.layoutMode == CPSLayoutModeHybridLeftNative) {
        // Full 2-way Hybrid swap: flip ENTIRE pane roles (Native CarPlay <-> UI Phone / Widget) while keeping splitRatio fixed!
        BOOL newNativeOnRight = !window.hybridNativeOnRight;

        if (window.isDebugMainScreen) {
            NSString *lID = [window.leftPane.bundleIdentifier copy];
            NSString *lName = [window.leftPane.displayName copy];
            NSString *rID = [window.rightPane.bundleIdentifier copy];
            NSString *rName = [window.rightPane.displayName copy];

            if (lID.length) [window.leftPane teardownKeepingForeground:YES];
            if (rID.length) [window.rightPane teardownKeepingForeground:YES];

            self.splitCollapsedToHome = NO;
            window.unifiedHomeVisible = NO;
            window.hybridNativeOnRight = newNativeOnRight;
            [window relayoutAnimated:NO];

            if (rID.length) [window.leftPane loadApplicationWithBundleID:rID displayName:rName];
            if (lID.length) [window.rightPane loadApplicationWithBundleID:lID displayName:lName];
            [self rebuildHostedSetAndSync];
            return;
        }

        CPSPaneController *oldUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        CPSPaneController *newUIPane = newNativeOnRight ? window.leftPane : window.rightPane;

        NSString *uiBid = [oldUIPane.bundleIdentifier copy];
        NSString *uiName = [oldUIPane.displayName copy];

        if (uiBid.length) {
            [oldUIPane teardownKeepingForeground:YES];
        }
        self.splitCollapsedToHome = NO;
        window.unifiedHomeVisible = NO;
        window.hybridNativeOnRight = newNativeOnRight;
        [window relayoutAnimated:NO];

        if (uiBid.length && window.slotAKind == CPSPresetSlotUIPhoneApp) {
            [newUIPane loadApplicationWithBundleID:uiBid displayName:uiName];
        }
        self.lastFocusedSide = newUIPane.side;
        [self rebuildHostedSetAndSync];
        CPSLog(@"SWAP", @"Hybrid role swap -> Native=%@, UIPhone=%@ (%@) ratio=%.2f (kept)",
               newNativeOnRight ? @"RIGHT" : @"LEFT",
               newNativeOnRight ? @"LEFT" : @"RIGHT",
               uiBid ?: @"none",
               window.splitRatio);
        return;
    }

    if (window.layoutMode != CPSLayoutModeDualSplit) return;
    NSString *lID = [window.leftPane.bundleIdentifier copy];
    NSString *lName = [window.leftPane.displayName copy];
    NSString *rID = [window.rightPane.bundleIdentifier copy];
    NSString *rName = [window.rightPane.displayName copy];
    CPSPresetSlotKind oldAKind = window.slotAKind;
    CPSPresetSlotKind oldBKind = window.slotBKind;

    if (lID.length) [window.leftPane teardownKeepingForeground:YES];
    if (rID.length) [window.rightPane teardownKeepingForeground:YES];

    self.splitCollapsedToHome = NO;
    window.layoutMode = CPSLayoutModeDualSplit;
    window.slotAKind = oldBKind;
    window.slotBKind = oldAKind;
    [window relayoutAnimated:NO];
    if (rID.length && window.slotAKind == CPSPresetSlotUIPhoneApp) [window.leftPane loadApplicationWithBundleID:rID displayName:rName];
    if (lID.length && window.slotBKind == CPSPresetSlotUIPhoneApp) [window.rightPane loadApplicationWithBundleID:lID displayName:lName];
    [self rebuildHostedSetAndSync];
    CPSLog(@"SWAP", @"Dual Split swapped -> left=%@ right=%@ ratio=%.2f (kept)", rID ?: @"none", lID ?: @"none", window.splitRatio);
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window
      didSelectBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target {
    if (!bundleID.length) return;
    self.splitCollapsedToHome = NO;
    window.unifiedHomeVisible = NO;

    if (target == CPSPickerTargetHybridNative) {
        window.cinemaFullscreenActive = NO;
        if (window.layoutMode != CPSLayoutModeBento3) {
            window.layoutMode = CPSLayoutModeHybridLeftNative;
        }
        if (window.isDebugMainScreen) {
            CPSPaneController *natPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
            CPSPaneController *uiPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
            if ([uiPane.bundleIdentifier isEqualToString:bundleID]) {
                [uiPane teardown];
            }
            if ([window.bottomPane.bundleIdentifier isEqualToString:bundleID]) {
                [window.bottomPane teardown];
            }
            [window relayoutAnimated:NO];
            [natPane loadApplicationWithBundleID:bundleID displayName:displayName];
            self.lastFocusedSide = natPane.side;
        } else {
            window.nativeCarPlayShowingApp = YES;
            [window relayoutAnimated:NO];
            [[CPSIPCBridge sharedInstance] sendLaunchNativeAppToCarPlayApp:bundleID];
        }
        [self rebuildHostedSetAndSync];
        CPSLog(@"HYBRID", @"Launched native CarPlay app %@ into %@ half (mode=%ld sim=%d)",
               bundleID, window.hybridNativeOnRight ? @"RIGHT" : @"LEFT", (long)window.layoutMode, window.isDebugMainScreen ? 1 : 0);
        return;
    }

    if (target == CPSPickerTargetBentoTop) {
        CPSPaneController *topUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        if ([window.bottomPane.bundleIdentifier isEqualToString:bundleID]) {
            [window.bottomPane teardown];
        }
        window.cinemaFullscreenActive = NO;
        window.layoutMode = CPSLayoutModeBento3;
        window.slotAKind = CPSPresetSlotUIPhoneApp;
        [window relayoutAnimated:NO];
        [topUIPane loadApplicationWithBundleID:bundleID displayName:displayName];
        self.lastFocusedSide = topUIPane.side;
        [self rebuildHostedSetAndSync];
        return;
    }

    if (target == CPSPickerTargetBentoBottom) {
        CPSPaneController *topUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        if ([topUIPane.bundleIdentifier isEqualToString:bundleID]) {
            [topUIPane teardown];
        }
        window.cinemaFullscreenActive = NO;
        window.layoutMode = CPSLayoutModeBento3;
        window.slotBKind = CPSPresetSlotUIPhoneApp;
        [window relayoutAnimated:NO];
        [window.bottomPane loadApplicationWithBundleID:bundleID displayName:displayName];
        self.lastFocusedSide = CPSPaneSideBottom;
        [self rebuildHostedSetAndSync];
        return;
    }

    if (target == CPSPickerTargetStandbyBottom) {
        [window.leftPane teardown];
        [window.rightPane teardown];
        window.cinemaFullscreenActive = NO;
        window.layoutMode = CPSLayoutModeStandby;
        window.slotBKind = CPSPresetSlotUIPhoneApp;
        CPSPreferences *prefs = [CPSPreferences sharedInstance];
        prefs.standbyBottomKind = CPSPresetSlotUIPhoneApp;
        prefs.standbyBottomBundleID = bundleID;
        [prefs save];
        [window relayoutAnimated:NO];
        [window.bottomPane loadApplicationWithBundleID:bundleID displayName:displayName];
        self.lastFocusedSide = CPSPaneSideBottom;
        [self rebuildHostedSetAndSync];
        CPSLog(@"STANDBY", @"Assigned UI Phone app %@ to Standby bottom-right card", bundleID);
        return;
    }

    if ((target == CPSPickerTargetLeft) && [window.rightPane.bundleIdentifier isEqualToString:bundleID]) {
        [window.rightPane teardown];
    } else if ((target == CPSPickerTargetRight) && [window.leftPane.bundleIdentifier isEqualToString:bundleID]) {
        [window.leftPane teardown];
    }

    switch (target) {
        case CPSPickerTargetHybridRight: {
            CPSPaneController *uiPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
            CPSPaneController *otherPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
            [window.bottomPane teardown];
            if (!window.isDebugMainScreen) {
                [otherPane teardown];
            } else if ([otherPane.bundleIdentifier isEqualToString:bundleID]) {
                [otherPane teardown];
            }
            window.cinemaFullscreenActive = NO;
            window.layoutMode = CPSLayoutModeHybridLeftNative;
            window.slotAKind = CPSPresetSlotUIPhoneApp;
            [window relayoutAnimated:NO];
            [uiPane loadApplicationWithBundleID:bundleID displayName:displayName];
            self.lastFocusedSide = uiPane.side;
            break;
        }

        case CPSPickerTargetFull:
            [window.rightPane teardown];
            [window.bottomPane teardown];
            window.activePresetIndex = -1;
            window.presetAutoHideDock = NO;
            window.slotAKind = CPSPresetSlotUIPhoneApp;
            window.slotBKind = CPSPresetSlotUIPhoneApp;
            window.cinemaFullscreenActive = NO;
            window.layoutMode = CPSLayoutModeSingle;
            [window relayoutAnimated:NO];
            [window.leftPane loadApplicationWithBundleID:bundleID displayName:displayName];
            [window relayoutAnimated:YES];
            self.lastFocusedSide = CPSPaneSideLeft;
            break;

        case CPSPickerTargetLeft:
            [window.bottomPane teardown];
            window.cinemaFullscreenActive = NO;
            window.layoutMode = CPSLayoutModeDualSplit;
            window.slotAKind = CPSPresetSlotUIPhoneApp;
            [window relayoutAnimated:NO];
            [window.leftPane loadApplicationWithBundleID:bundleID displayName:displayName];
            self.lastFocusedSide = CPSPaneSideLeft;
            break;

        case CPSPickerTargetRight:
            [window.bottomPane teardown];
            window.cinemaFullscreenActive = NO;
            window.layoutMode = CPSLayoutModeDualSplit;
            window.slotBKind = CPSPresetSlotUIPhoneApp;
            [window relayoutAnimated:NO];
            [window.rightPane loadApplicationWithBundleID:bundleID displayName:displayName];
            self.lastFocusedSide = CPSPaneSideRight;
            break;

        case CPSPickerTargetHybridNative:
        case CPSPickerTargetBentoTop:
        case CPSPickerTargetBentoBottom:
        case CPSPickerTargetStandbyBottom:
            break;
    }

    [self rebuildHostedSetAndSync];
}

- (void)splitRootWindowDidRequestExitSplit:(CPSSplitRootWindow *)window {
    [self exitSplitWorkspace];
}

- (void)splitRootWindowDidRequestKillBackgroundMaps:(CPSSplitRootWindow *)window {
    [self killBackgroundMapAppsNow];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didSetCinemaFullscreen:(BOOL)fullscreen {
    [self syncAllClientStates];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didRequestMediaCommand:(NSString *)command {
    NSString *targetBid = window.leftPane.bundleIdentifier;
    if (targetBid.length && command.length) {
        [[CPSIPCBridge sharedInstance] sendCommand:[NSString stringWithFormat:@"MEDIA_CMD|%@", command] toBundleID:targetBid];
    }
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didSendKeyboardCommand:(NSString *)cmd toBundleID:(NSString *)bundleID {
    [[CPSIPCBridge sharedInstance] sendCommand:cmd toBundleID:bundleID];
}

- (BOOL)isNativeCarPlayBundleID:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    if ([self.nativeCarPlayBundleIDs containsObject:bundleID]) return YES;
    static NSSet<NSString *> *sFallbackNative = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFallbackNative = [NSSet setWithArray:@[
            @"vn.vietmap.live", @"com.vietmap.live", @"vn.gofa", @"com.gofa", @"com.google.Maps", @"com.waze.iphone",
            @"com.apple.Maps", @"com.apple.mobilephone", @"com.apple.MobileSMS", @"com.apple.Music",
            @"com.apple.mobilecal", @"com.apple.podcasts", @"com.apple.iBooks", @"com.apple.CarPlaySettings",
            @"com.spotify.client", @"com.google.ios.youtubemusic", @"vn.com.vng.zingmp3", @"vn.com.vng.zalo",
            @"ph.telegra.Telegraph", @"net.whatsapp.WhatsApp"
        ]];
    });
    return [sFallbackNative containsObject:bundleID];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didTapDockAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (!bundleID.length) return;
    CPSPreferences *prefs = [CPSPreferences sharedInstance];

    if (window.unifiedHomeVisible || window.layoutMode == CPSLayoutModeOff) {
        BOOL isNat = [self isNativeCarPlayBundleID:bundleID];
        if (!window.isDebugMainScreen && isNat) {
            [self splitRootWindow:window didTapUnifiedHomeAppBundleID:bundleID displayName:displayName isNativeCarPlay:YES];
            return;
        }
        window.unifiedHomeVisible = NO;
    }

    // In 3D Standby mode: tapping a Native CarPlay app on real CarPlay launches it natively;
    // tapping a UI Phone app (or any app on Simulator) opens it right in Standby's bottom-right entertainment card!
    if (window.layoutMode == CPSLayoutModeStandby) {
        if (!window.isDebugMainScreen && [self isNativeCarPlayBundleID:bundleID]) {
            [self splitRootWindow:window didTapUnifiedHomeAppBundleID:bundleID displayName:displayName isNativeCarPlay:YES];
            return;
        }
        if (window.slotBKind == CPSPresetSlotUIPhoneApp && [window.bottomPane.bundleIdentifier isEqualToString:bundleID]) {
            [window.bottomPane.sceneHost setSceneFocused:YES];
            self.lastFocusedSide = CPSPaneSideBottom;
            [self rebuildHostedSetAndSync];
            return;
        }
        [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetStandbyBottom];
        return;
    }

    // In Bento 3-Pane: Native CarPlay apps open in the Large Pane; UI Phone apps open in first UI slot (or Top Card)
    if (window.layoutMode == CPSLayoutModeBento3) {
        if ([self isNativeCarPlayBundleID:bundleID]) {
            [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetHybridNative];
            return;
        }
        CPSPickerTarget t = (window.slotBKind == CPSPresetSlotUIPhoneApp && window.slotAKind != CPSPresetSlotUIPhoneApp)
                          ? CPSPickerTargetBentoBottom : CPSPickerTargetBentoTop;
        [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:t];
        return;
    }

    // In Hybrid mode (BOTH real CarPlay & Simulator): Native CarPlay apps route to Native half; UI Phone apps route to UI Phone half!
    if (window.layoutMode == CPSLayoutModeHybridLeftNative) {
        if ([self isNativeCarPlayBundleID:bundleID]) {
            if (window.isDebugMainScreen) {
                CPSPaneController *natPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
                if ([natPane.bundleIdentifier isEqualToString:bundleID]) {
                    [natPane.sceneHost setSceneFocused:YES];
                    self.lastFocusedSide = natPane.side;
                    [self rebuildHostedSetAndSync];
                    return;
                }
            }
            [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetHybridNative];
            return;
        }
        CPSPaneController *uiPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        if (window.slotAKind == CPSPresetSlotUIPhoneApp && [uiPane.bundleIdentifier isEqualToString:bundleID]) {
            [uiPane.sceneHost setSceneFocused:YES];
            self.lastFocusedSide = uiPane.side;
            [self rebuildHostedSetAndSync];
            return;
        }
        [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetHybridRight];
        return;
    }

    if (window.layoutMode == CPSLayoutModeSingle) {
        if ([window.leftPane.bundleIdentifier isEqualToString:bundleID]) {
            [window.leftPane.sceneHost setSceneFocused:YES];
            self.lastFocusedSide = CPSPaneSideLeft;
            [self rebuildHostedSetAndSync];
            return;
        }
        [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetFull];
        return;
    }

    if (window.layoutMode == CPSLayoutModeOff) {
        self.splitCollapsedToHome = NO;
        if (prefs.defaultLayoutMode == CPSLayoutModeHybridLeftNative) {
            CPSPickerTarget hTarget = [self isNativeCarPlayBundleID:bundleID]
                ? CPSPickerTargetHybridNative
                : CPSPickerTargetHybridRight;
            [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:hTarget];
            return;
        }
        if (prefs.defaultLayoutMode == CPSLayoutModeSingle) {
            [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:CPSPickerTargetFull];
            return;
        }
        window.layoutMode = (self.savedModeBeforeHome != CPSLayoutModeOff && self.savedModeBeforeHome != CPSLayoutModeBento3)
                          ? self.savedModeBeforeHome : CPSLayoutModeDualSplit;
        [window relayoutAnimated:NO];
    }

    // Dual Split: if app is already hosted in Left or Right pane, focus it
    if (window.slotAKind == CPSPresetSlotUIPhoneApp && [window.leftPane.bundleIdentifier isEqualToString:bundleID]) {
        [window.leftPane.sceneHost setSceneFocused:YES];
        self.lastFocusedSide = CPSPaneSideLeft;
        [self rebuildHostedSetAndSync];
        return;
    }
    if (window.slotBKind == CPSPresetSlotUIPhoneApp && [window.rightPane.bundleIdentifier isEqualToString:bundleID]) {
        [window.rightPane.sceneHost setSceneFocused:YES];
        self.lastFocusedSide = CPSPaneSideRight;
        [self rebuildHostedSetAndSync];
        return;
    }

    BOOL leftHas = (window.slotAKind != CPSPresetSlotUIPhoneApp) || (window.leftPane.bundleIdentifier.length > 0);
    BOOL rightHas = (window.slotBKind != CPSPresetSlotUIPhoneApp) || (window.rightPane.bundleIdentifier.length > 0);

    CPSPickerTarget target;
    if (!leftHas) {
        target = CPSPickerTargetLeft;
    } else if (!rightHas) {
        target = CPSPickerTargetRight;
    } else {
        target = (self.lastFocusedSide == CPSPaneSideLeft) ? CPSPickerTargetRight : CPSPickerTargetLeft;
    }
    [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:target];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didLongPressDockAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (!bundleID.length) return;
    CPSPickerTarget target = (window.layoutMode == CPSLayoutModeSingle && [window.leftPane.bundleIdentifier isEqualToString:bundleID])
        ? CPSPickerTargetRight : CPSPickerTargetFull;
    [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:target];
}

- (void)splitRootWindowDidTapDockHome:(CPSSplitRootWindow *)window {
    [window hideKeyboard];
    [window dismissLayoutMenu];
    [window dismissAppPicker];

    if (window.layoutMode != CPSLayoutModeOff) {
        self.savedModeBeforeHome = window.layoutMode;
    }
    self.splitCollapsedToHome = YES;
    window.activePresetIndex = -1;
    window.presetAutoHideDock = NO;
    window.cinemaFullscreenActive = NO;
    window.layoutMode = CPSLayoutModeOff;
    [window reloadUnifiedHomeAppsWithNativeBundleIDs:self.nativeCarPlayBundleIDs];
    [window setUnifiedHomeVisible:YES animated:YES];
    [self rebuildHostedSetAndSync];
    CPSLog(@"HOME", @"Dock Home tapped -> showing Unified 2x4 Home Screen");
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didSelectLayoutModeFromMenu:(CPSLayoutMode)mode {
    if (mode == CPSLayoutModeStandby) {
        [self activateStandbyMode];
        return;
    }

    [window hideKeyboard];
    [window dismissLayoutMenu];
    self.splitCollapsedToHome = NO;
    window.cinemaFullscreenActive = NO;
    window.unifiedHomeVisible = NO;
    window.activePresetIndex = -1;
    window.presetAutoHideDock = NO;
    window.slotAKind = CPSPresetSlotUIPhoneApp;
    window.slotBKind = CPSPresetSlotUIPhoneApp;
    [window.bottomPane teardown];

    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    NSString *leftBid = [window.leftPane.bundleIdentifier copy];
    NSString *rightBid = [window.rightPane.bundleIdentifier copy];
    NSString *rightName = [window.rightPane.displayName copy];

    if (mode == CPSLayoutModeHybridLeftNative) {
        prefs.defaultLayoutMode = CPSLayoutModeHybridLeftNative;
        [prefs save];

        CPSPaneController *targetUIPane = window.hybridNativeOnRight ? window.leftPane : window.rightPane;
        CPSPaneController *natPane = window.hybridNativeOnRight ? window.rightPane : window.leftPane;
        NSString *uiBid = [targetUIPane.bundleIdentifier copy];
        NSString *natBid = [natPane.bundleIdentifier copy];
        NSString *natName = [natPane.displayName copy];

        if (window.isDebugMainScreen) {
            window.layoutMode = CPSLayoutModeHybridLeftNative;
            if (!uiBid.length && natBid.length && ![self isNativeCarPlayBundleID:natBid]) {
                [natPane teardownKeepingForeground:YES];
                [window relayoutAnimated:NO];
                [targetUIPane loadApplicationWithBundleID:natBid displayName:natName];
                self.lastFocusedSide = targetUIPane.side;
            } else {
                [window relayoutAnimated:YES];
            }
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> Simulator Hybrid (nat=%@ ui=%@ nativeOnRight=%d)",
                   natPane.bundleIdentifier ?: @"empty", targetUIPane.bundleIdentifier ?: @"empty",
                   window.hybridNativeOnRight ? 1 : 0);
        } else if (uiBid.length > 0) {
            if (natBid.length > 0) {
                [natPane teardown];
            }
            window.layoutMode = CPSLayoutModeHybridLeftNative;
            [window relayoutAnimated:YES];
            self.lastFocusedSide = targetUIPane.side;
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> Hybrid (kept uiPane=%@ nativeOnRight=%d)", uiBid, window.hybridNativeOnRight ? 1 : 0);
        } else if (natBid.length > 0) {
            [natPane teardownKeepingForeground:YES];
            window.layoutMode = CPSLayoutModeHybridLeftNative;
            [window relayoutAnimated:NO];
            [targetUIPane loadApplicationWithBundleID:natBid displayName:natName];
            self.lastFocusedSide = targetUIPane.side;
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> Hybrid (moved %@ to uiPane nativeOnRight=%d)", natBid, window.hybridNativeOnRight ? 1 : 0);
        } else {
            window.layoutMode = CPSLayoutModeHybridLeftNative;
            [window relayoutAnimated:YES];
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> Hybrid (showing centered Add App buttons, nativeOnRight=%d)", window.hybridNativeOnRight ? 1 : 0);
        }
    } else if (mode == CPSLayoutModeSingle) {
        prefs.defaultLayoutMode = CPSLayoutModeSingle;
        [prefs save];

        if (leftBid.length > 0) {
            if (rightBid.length > 0) {
                [window.rightPane teardown];
            }
            window.layoutMode = CPSLayoutModeSingle;
            [window relayoutAnimated:YES];
            self.lastFocusedSide = CPSPaneSideLeft;
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> 1-Screen (kept left=%@)", leftBid);
        } else if (rightBid.length > 0) {
            [window.rightPane teardownKeepingForeground:YES];
            window.layoutMode = CPSLayoutModeSingle;
            [window relayoutAnimated:NO];
            [window.leftPane loadApplicationWithBundleID:rightBid displayName:rightName];
            [window relayoutAnimated:YES];
            self.lastFocusedSide = CPSPaneSideLeft;
            [self rebuildHostedSetAndSync];
            CPSLog(@"LAYOUT", @"Top menu -> 1-Screen (expanded %@ from right to full)", rightBid);
        } else {
            window.layoutMode = CPSLayoutModeSingle;
            [window relayoutAnimated:YES];
            [self rebuildHostedSetAndSync];
            [window presentAppPickerForTarget:CPSPickerTargetFull];
            CPSLog(@"LAYOUT", @"Top menu -> 1-Screen (opening UI Phone picker for full screen)");
        }
    } else if (mode == CPSLayoutModeDualSplit) {
        prefs.defaultLayoutMode = CPSLayoutModeDualSplit;
        [prefs save];

        window.layoutMode = CPSLayoutModeDualSplit;
        [window relayoutAnimated:YES];
        [self rebuildHostedSetAndSync];
        CPSLog(@"LAYOUT", @"Top menu -> Dual Split (left=%@ right=%@)", leftBid ?: @"empty", rightBid ?: @"empty");
    }
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didMoveHUDToNormalizedPoint:(CGPoint)normCenter {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    prefs.hudPosX = MIN(MAX(normCenter.x, 0.05), 0.95);
    prefs.hudPosY = MIN(MAX(normCenter.y, 0.04), 0.94);
    [prefs save];
}

- (void)splitRootWindowDidRequestCycleHUDSource:(CPSSplitRootWindow *)window {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    CPSHUDSource next = (CPSHUDSource)(((NSInteger)prefs.hudSource + 1) % 4);
    prefs.hudSource = next;
    [prefs save];

    NSString *tag = @"HUD";
    if (next == CPSHUDSourceVietmap) tag = @"VM";
    else if (next == CPSHUDSourceGOFA) tag = @"GF";
    else if (next == CPSHUDSourceWaze) tag = @"WZ";

    [window.trafficHUDView showTemporaryNotice:[NSString stringWithFormat:@"Nguồn: %@", CPSHUDSourceDisplayName(next)]
                                     sourceTag:tag];
    [self syncAllClientStates];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window
didTapUnifiedHomeAppBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
        isNativeCarPlay:(BOOL)isNativeCarPlay {
    if (!bundleID.length) return;
    [window hideKeyboard];
    [window dismissLayoutMenu];
    [window dismissAppPicker];

    if (isNativeCarPlay && !window.isDebugMainScreen) {
        self.splitCollapsedToHome = NO;
        window.activePresetIndex = -1;
        window.presetAutoHideDock = NO;
        window.cinemaFullscreenActive = NO;
        window.nativeCarPlayShowingApp = YES;
        window.layoutMode = CPSLayoutModeOff;
        [window setUnifiedHomeVisible:NO animated:YES];
        [self rebuildHostedSetAndSync];
        [[CPSIPCBridge sharedInstance] sendLaunchNativeAppToCarPlayApp:bundleID];
        CPSLog(@"HOME", @"Unified Home tap -> launching native CarPlay app %@", bundleID);
        return;
    }

    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    CPSPickerTarget target = CPSPickerTargetFull;
    if (prefs.defaultLayoutMode == CPSLayoutModeHybridLeftNative) {
        target = isNativeCarPlay ? CPSPickerTargetHybridNative : CPSPickerTargetHybridRight;
    } else if (prefs.defaultLayoutMode == CPSLayoutModeDualSplit) {
        target = CPSPickerTargetLeft;
    }
    [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:target];
    CPSLog(@"HOME", @"Unified Home tap -> opening app %@ (native=%d target=%ld)", bundleID, isNativeCarPlay ? 1 : 0, (long)target);
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window
didChooseUnifiedHomeTargetForBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target
           launchNative:(BOOL)launchNative {
    if (!bundleID.length) return;
    if (launchNative && !window.isDebugMainScreen) {
        [self splitRootWindow:window didTapUnifiedHomeAppBundleID:bundleID displayName:displayName isNativeCarPlay:YES];
        return;
    }
    [self splitRootWindow:window didSelectBundleID:bundleID displayName:displayName target:target];
}

- (void)splitRootWindow:(CPSSplitRootWindow *)window didChangeCarPlayDockInsets:(UIEdgeInsets)insets {
    if (window.isDebugMainScreen) return;
    [[CPSIPCBridge sharedInstance] sendDockInsetsToCarPlayApp:insets];
}

#pragma mark - CPSPaneControllerDelegate

- (void)paneControllerDidRequestClose:(CPSPaneController *)pane {
    NSString *closedBid = [pane.bundleIdentifier copy];
    [pane teardown];
    if (closedBid.length && CPSIsNavigationBundleID(closedBid) &&
        [CPSPreferences sharedInstance].deepMapFreezeEnabled &&
        ![self isBundleIDProtectedAsHUDSource:closedBid]) {
        [[CPSIPCBridge sharedInstance] sendCommand:@"MAP_FREEZE|1" toBundleID:closedBid];
    }

    if (self.rootWindow.layoutMode == CPSLayoutModeStandby) {
        self.rootWindow.slotBKind = CPSPresetSlotMusicWidget;
        [[CPSPreferences sharedInstance] updateValue:@(CPSPresetSlotMusicWidget) forKey:@"standbyBottomKind"];
        [self.rootWindow relayoutAnimated:YES];
        [self rebuildHostedSetAndSync];
        return;
    }

    if (self.rootWindow.layoutMode == CPSLayoutModeBento3 ||
        (self.rootWindow.layoutMode == CPSLayoutModeHybridLeftNative && self.rootWindow.isDebugMainScreen)) {
        [self.rootWindow relayoutAnimated:YES];
        [self rebuildHostedSetAndSync];
        return;
    }

    BOOL leftHas = (self.rootWindow.leftPane.bundleIdentifier.length > 0) ||
                   (self.rootWindow.layoutMode == CPSLayoutModeDualSplit && self.rootWindow.slotAKind != CPSPresetSlotUIPhoneApp);
    BOOL rightHas = (self.rootWindow.rightPane.bundleIdentifier.length > 0) ||
                    (self.rootWindow.layoutMode == CPSLayoutModeDualSplit && self.rootWindow.slotBKind != CPSPresetSlotUIPhoneApp);

    if (!leftHas && !rightHas) {
        self.rootWindow.activePresetIndex = -1;
        self.rootWindow.presetAutoHideDock = NO;
        self.rootWindow.layoutMode = CPSLayoutModeOff;
        self.rootWindow.unifiedHomeVisible = YES;
    } else if (leftHas && !rightHas && self.rootWindow.slotAKind == CPSPresetSlotUIPhoneApp) {
        self.rootWindow.layoutMode = CPSLayoutModeSingle;
    } else if (!leftHas && rightHas && self.rootWindow.slotBKind == CPSPresetSlotUIPhoneApp) {
        self.rootWindow.hybridNativeOnRight = NO;
        self.rootWindow.layoutMode = self.rootWindow.isDebugMainScreen ? CPSLayoutModeDualSplit : CPSLayoutModeHybridLeftNative;
    }
    [self.rootWindow relayoutAnimated:YES];
    [self rebuildHostedSetAndSync];
}

- (void)paneControllerDidRequestSwitchApp:(CPSPaneController *)pane {
    CPSPickerTarget t;
    if (self.rootWindow.layoutMode == CPSLayoutModeStandby) {
        t = CPSPickerTargetStandbyBottom;
    } else if (self.rootWindow.layoutMode == CPSLayoutModeBento3) {
        if (pane.side == CPSPaneSideBottom) {
            t = CPSPickerTargetBentoBottom;
        } else if (self.rootWindow.isDebugMainScreen && pane.hybridNativeRole) {
            t = CPSPickerTargetHybridNative;
        } else {
            t = CPSPickerTargetBentoTop;
        }
    } else if (self.rootWindow.layoutMode == CPSLayoutModeHybridLeftNative) {
        if (self.rootWindow.isDebugMainScreen && pane.hybridNativeRole) {
            t = CPSPickerTargetHybridNative;
        } else {
            t = CPSPickerTargetHybridRight;
        }
    } else if (self.rootWindow.layoutMode == CPSLayoutModeSingle) {
        t = CPSPickerTargetFull;
    } else {
        t = (pane.side == CPSPaneSideLeft) ? CPSPickerTargetLeft : CPSPickerTargetRight;
    }
    [self.rootWindow presentAppPickerForTarget:t];
}

- (void)paneControllerDidRequestCinemaFullscreen:(CPSPaneController *)pane {
    [self.rootWindow setCinemaFullscreen:YES animated:YES];
}

- (void)paneControllerDidRequestKeyboard:(CPSPaneController *)pane {
    if (!pane.bundleIdentifier.length) return;
    [self.rootWindow showKeyboardForBundleID:pane.bundleIdentifier appName:pane.displayName previewText:@""];
}

- (void)paneControllerDidReceiveFocus:(CPSPaneController *)pane {
    self.lastFocusedSide = pane.side;
    CPSLog(@"FOCUS", @"Pane %ld focused (%@)", (long)pane.side, pane.bundleIdentifier ?: @"none");
}

#pragma mark - CPSIPCBridgeDelegate

- (void)ipcBridgeDidReceiveCarPlayMetricsContentFrame:(CGRect)contentFrame
                                           fullBounds:(CGRect)fullBounds
                                            dockRight:(BOOL)dockRight
                                             wireless:(BOOL)wireless
                                             screenID:(NSString *)screenID {
    [self handleCarPlayConnectionChanged];
    [self.rootWindow updateCarPlayMetricsContentFrame:contentFrame fullBounds:fullBounds dockRight:dockRight];
    [self refreshNativeCarPlayShowingAppState];
}

- (void)ipcBridgeDidReceiveNativeCarPlayApps:(NSSet<NSString *> *)bundleIDs {
    if (!bundleIDs.count) return;
    if (self.nativeCarPlayBundleIDs && [self.nativeCarPlayBundleIDs isEqualToSet:bundleIDs]) {
        return;
    }
    self.nativeCarPlayBundleIDs = [bundleIDs copy];
    [[CPSPreferences sharedInstance] updateCachedNativeCarPlayBundleIDsSilently:bundleIDs];
    if (self.rootWindow) {
        [self.rootWindow reloadUnifiedHomeAppsWithNativeBundleIDs:self.nativeCarPlayBundleIDs];
    }
}

- (void)ipcBridgeDidReceiveNativeCarPlayShowingApp:(BOOL)showingApp {
    self.carPlayAppReportedShowingApp = showingApp;
    [self refreshNativeCarPlayShowingAppState];
}

- (void)ipcBridgeDidReceiveNativeLaunchFailureForBundleID:(NSString *)bundleID {
    if (!bundleID.length || !self.rootWindow || self.rootWindow.isDebugMainScreen) return;
    if ([bundleID isEqualToString:@"com.apple.CarPlaySettings"]) return;
    if (self.rootWindow.layoutMode != CPSLayoutModeOff) {
        CPSLog(@"HYBRID", @"Native launch %@ failed while in layout=%ld -> preserving active split layout",
               bundleID, (long)self.rootWindow.layoutMode);
        return;
    }
    CPSLog(@"HOME", @"Native launch fallback -> opening %@ in 1-Screen UI-Phone pane", bundleID);
    NSString *name = [[bundleID componentsSeparatedByString:@"."] lastObject] ?: bundleID;
    [self splitRootWindow:self.rootWindow didSelectBundleID:bundleID displayName:name target:CPSPickerTargetFull];
}

- (void)ipcBridgeDidReceiveCarPlayScreenUnavailable {
    self.carScreenTemporarilyUnavailable = YES;
    CPSLog(@"CARPLAY", @"CarPlay screen temporarily unavailable (Reverse / 360 Camera active)");
    if ([CPSPreferences sharedInstance].wirelessAndCameraFixEnabled) {
        NSSet<NSString *> *activeCopy = nil;
        @synchronized (self.hostedBundleIDs) {
            activeCopy = [self.hostedBundleIDs copy];
        }
        for (NSString *bid in activeCopy) {
            if (CPSIsMediaBundleID(bid)) {
                [[CPSIPCBridge sharedInstance] sendCommand:@"CAM_ARM_RESUME" toBundleID:bid];
            }
        }
    }
}

- (void)ipcBridgeDidReceiveCarPlayScreenReturn {
    if (!self.carScreenTemporarilyUnavailable) {
        return;
    }
    self.carScreenTemporarilyUnavailable = NO;
    CPSLog(@"CARPLAY", @"CarPlay screen returned — refreshing presenters & auto-resuming media");
    [self.rootWindow.leftPane refreshAfterScreenReturn];
    [self.rootWindow.rightPane refreshAfterScreenReturn];
    [self.rootWindow.bottomPane refreshAfterScreenReturn];
    [self syncAllClientStates];

    if ([CPSPreferences sharedInstance].wirelessAndCameraFixEnabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSSet<NSString *> *activeCopy = nil;
            @synchronized (self.hostedBundleIDs) {
                activeCopy = [self.hostedBundleIDs copy];
            }
            for (NSString *bid in activeCopy) {
                if (CPSIsMediaBundleID(bid)) {
                    [[CPSIPCBridge sharedInstance] sendCommand:@"CAM_RESUME" toBundleID:bid];
                }
            }
        });
    }
}

- (void)ipcBridgeDidReceiveKeyboardFocusForBundleID:(NSString *)bundleID previewText:(NSString *)text {
    if (![CPSPreferences sharedInstance].onCarKeyboardEnabled || !self.rootWindow) return;
    if (![self isBundleIDHostedOnCarPlay:bundleID]) return;
    [[CPSIPCBridge sharedInstance] sendCommand:@"CARPLAY_HOSTED|1" toBundleID:bundleID];
    if (self.rootWindow.keyboardVisible &&
        [self.rootWindow.keyboardView.targetBundleID isEqualToString:bundleID]) {
        [self.rootWindow updateKeyboardPreviewForBundleID:bundleID text:text];
        return;
    }
    NSString *appName = nil;
    if ([self.rootWindow.leftPane.bundleIdentifier isEqualToString:bundleID]) appName = self.rootWindow.leftPane.displayName;
    else if ([self.rootWindow.rightPane.bundleIdentifier isEqualToString:bundleID]) appName = self.rootWindow.rightPane.displayName;
    else if ([self.rootWindow.bottomPane.bundleIdentifier isEqualToString:bundleID]) appName = self.rootWindow.bottomPane.displayName;
    CPSLog(@"KB", @"Auto-opening on-car keyboard for %@ (%@)", appName ?: bundleID, bundleID);
    [self.rootWindow showKeyboardForBundleID:bundleID appName:appName previewText:text];
}

- (void)ipcBridgeDidReceiveKeyboardTextUpdateForBundleID:(NSString *)bundleID text:(NSString *)text {
    if (!self.rootWindow || !self.rootWindow.keyboardVisible) return;
    [self.rootWindow updateKeyboardPreviewForBundleID:bundleID text:text];
}

- (void)ipcBridgeDidReceiveKeyboardBlurForBundleID:(NSString *)bundleID {
    if (!self.rootWindow || !self.rootWindow.keyboardVisible) return;
    if (!bundleID.length || [self.rootWindow.keyboardView.targetBundleID isEqualToString:bundleID]) {
        [self.rootWindow hideKeyboard];
    }
}

- (void)ipcBridgeDidReceiveMediaStateForBundleID:(NSString *)bundleID isPlaying:(BOOL)isPlaying title:(NSString *)title {
    if (self.rootWindow && self.rootWindow.cinemaFullscreenActive &&
        [self.rootWindow.leftPane.bundleIdentifier isEqualToString:bundleID]) {
        [self.rootWindow.cinemaBar updatePlayingState:isPlaying title:title zoomMode:self.rootWindow.cinemaZoomMode];
    }
}

- (void)ipcBridgeDidReceiveYouTubeWatchState:(NSInteger)mode windowSize:(CGSize)winSize playerRect:(CGRect)playerRect {
    self.lastYTWatchMode = mode;
    self.lastYTWatchWinSize = winSize;
    self.lastYTWatchPlayerRect = playerRect;
    if (!self.rootWindow) return;

    if ([self.rootWindow.leftPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
        [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            [self.rootWindow.leftPane updateYouTubeWatchMode:mode windowSize:winSize playerRect:playerRect];
        } completion:nil];
    }
    if ([self.rootWindow.rightPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
        [self.rootWindow.rightPane updateYouTubeWatchMode:mode windowSize:winSize playerRect:playerRect];
    }
    if ([self.rootWindow.bottomPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
        [self.rootWindow.bottomPane updateYouTubeWatchMode:mode windowSize:winSize playerRect:playerRect];
    }
}

- (void)ipcBridgeDidReceiveHUDDataFromBundleID:(NSString *)bundleID
                                      speedKmh:(NSInteger)speedKmh
                                    speedLimit:(NSInteger)speedLimit
                                     alertCode:(NSString *)alertCode
                                distanceMeters:(NSInteger)distanceMeters
                                    badgeValue:(NSInteger)badgeValue
                                    alertTitle:(NSString *)alertTitle {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.hudEnabled || !self.rootWindow) return;
    if (!CPSMatchesHUDSource(bundleID, prefs.hudSource)) return;

    NSString *tag = CPSShortHUDSourceTag(bundleID);
    self.rootWindow.trafficHUDView.enabledSignMask = prefs.hudEnabledSignMask;
    self.rootWindow.trafficHUDView.distanceOffsetMeters = prefs.hudDistanceOffsetMeters;
    [self.rootWindow.trafficHUDView updateSpeedKmh:speedKmh
                                        speedLimit:speedLimit
                                         alertCode:alertCode
                                        alertTitle:alertTitle
                                    distanceMeters:distanceMeters
                                        badgeValue:badgeValue
                                         sourceTag:tag];
}

- (void)ipcBridgeDidReceiveHUDLaneSpec:(NSString *)laneSpec fromBundleID:(NSString *)bundleID {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.hudEnabled || !self.rootWindow) return;
    if (!CPSMatchesHUDSource(bundleID, prefs.hudSource)) return;
    [self.rootWindow.trafficHUDView updateLaneGuidanceSpec:laneSpec];
}

- (void)ipcBridgeDidReceiveHUDClearAlertCode:(NSString *)alertCode fromBundleID:(NSString *)bundleID {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.hudEnabled || !self.rootWindow) return;
    if (!CPSMatchesHUDSource(bundleID, prefs.hudSource)) return;
    [self.rootWindow.trafficHUDView clearAlertCode:alertCode];
}

- (void)ipcBridgeDidReceiveHUDSyncFromBundleID:(NSString *)bundleID
                                      speedKmh:(NSInteger)speedKmh
                                    speedLimit:(NSInteger)speedLimit
                                    alertsSpec:(NSString *)alertsSpec {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.hudEnabled || !self.rootWindow) return;
    if (!CPSMatchesHUDSource(bundleID, prefs.hudSource)) return;
    NSString *tag = CPSShortHUDSourceTag(bundleID);
    self.rootWindow.trafficHUDView.enabledSignMask = prefs.hudEnabledSignMask;
    self.rootWindow.trafficHUDView.distanceOffsetMeters = prefs.hudDistanceOffsetMeters;
    [self.rootWindow.trafficHUDView syncSpeedKmh:speedKmh
                                      speedLimit:speedLimit
                                      alertsSpec:alertsSpec
                                       sourceTag:tag];
}

- (void)ipcBridgeDidReceiveHUDIconKey:(NSString *)iconKey {
    if (!self.rootWindow || !iconKey.length) return;
    [self.rootWindow.trafficHUDView refreshIconIfShowingKey:iconKey];
}

- (BOOL)ipcBridgeIsBundleIDHosted:(NSString *)bundleID {
    return [self isBundleIDHostedOnCarPlay:bundleID];
}

- (BOOL)ipcBridgeShouldFreezeNavBundleID:(NSString *)bundleID {
    if (!CPSIsNavigationBundleID(bundleID)) return NO;
    if (![CPSPreferences sharedInstance].deepMapFreezeEnabled) return NO;
    if ([self isBundleIDProtectedAsHUDSource:bundleID]) return NO;
    if (!self.rootWindow ||
        self.rootWindow.layoutMode == CPSLayoutModeOff ||
        self.rootWindow.layoutMode == CPSLayoutModeHybridLeftNative ||
        self.rootWindow.layoutMode == CPSLayoutModeBento3) {
        return NO;
    }
    return [self hasAnyHostedApp] && ![self isBundleIDHostedOnCarPlay:bundleID];
}

@end
