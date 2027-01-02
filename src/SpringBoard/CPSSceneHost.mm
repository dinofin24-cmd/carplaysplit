#import "CPSSceneHost.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSIPCBridge.h"
#include <dlfcn.h>
#include <math.h>

@interface CPSActiveSceneSnapshot : NSObject
@property (nonatomic, assign) CGRect logicalFrame;
@property (nonatomic, assign) UIInterfaceOrientation orientation;
@end

@implementation CPSActiveSceneSnapshot
@end

static NSMapTable<id, CPSActiveSceneSnapshot *> *CPSActiveSceneRegistry(void) {
    static NSMapTable<id, CPSActiveSceneSnapshot *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = [NSMapTable weakToStrongObjectsMapTable];
    });
    return map;
}

@interface CPSSceneHost ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, copy, readwrite) NSString *presenterIdentifier;
@property (nonatomic, strong, readwrite) UIView *hostedView;
@property (nonatomic, strong, readwrite) id scene;
@property (nonatomic, strong, readwrite) id scenePresenter;
@property (nonatomic, assign, readwrite) BOOL isActive;

@property (nonatomic, weak) UIView *containerView;
@property (nonatomic, strong) UIView *scaleWrapperView;
@property (nonatomic, assign) CGRect lastTargetFrame;
@property (nonatomic, assign) CGRect lastLogicalFrame;
@property (nonatomic, assign) CGRect originalSceneFrame;
@property (nonatomic, assign) BOOL hasSavedOriginalFrame;
@property (nonatomic, strong) NSMutableSet *activeTransactions;
@property (nonatomic, assign) NSUInteger loadGeneration;
@property (nonatomic, assign) CGFloat lastSentYouTubeRightInset;
@end

@implementation CPSSceneHost

+ (void)registerActiveScene:(id)scene logicalFrame:(CGRect)frame orientation:(UIInterfaceOrientation)orientation {
    if (!scene) return;
    NSMapTable<id, CPSActiveSceneSnapshot *> *reg = CPSActiveSceneRegistry();
    @synchronized (reg) {
        CPSActiveSceneSnapshot *snap = [reg objectForKey:scene] ?: [[CPSActiveSceneSnapshot alloc] init];
        snap.logicalFrame = frame;
        snap.orientation = orientation;
        [reg setObject:snap forKey:scene];
    }
}

+ (void)unregisterActiveScene:(id)scene {
    if (!scene) return;
    NSMapTable<id, CPSActiveSceneSnapshot *> *reg = CPSActiveSceneRegistry();
    @synchronized (reg) {
        [reg removeObjectForKey:scene];
    }
}

+ (BOOL)isSceneRegisteredAsActive:(id)scene {
    if (!scene) return NO;
    if ([scene respondsToSelector:@selector(isValid)] && !CPSSafeInvokeBool(scene, @"isValid", YES)) {
        return NO;
    }
    NSMapTable<id, CPSActiveSceneSnapshot *> *reg = CPSActiveSceneRegistry();
    @synchronized (reg) {
        return ([reg objectForKey:scene] != nil);
    }
}

+ (void)applyRegisteredOverrideForScene:(id)scene mutableSettings:(id)mutableSettings {
    if (!scene || !mutableSettings) return;
    if ([scene respondsToSelector:@selector(isValid)] && !CPSSafeInvokeBool(scene, @"isValid", YES)) {
        return;
    }
    CGRect frame = CGRectZero;
    UIInterfaceOrientation orient = UIInterfaceOrientationPortrait;
    BOOL found = NO;
    NSMapTable<id, CPSActiveSceneSnapshot *> *reg = CPSActiveSceneRegistry();
    @synchronized (reg) {
        CPSActiveSceneSnapshot *snap = [reg objectForKey:scene];
        if (snap) {
            frame = snap.logicalFrame;
            orient = snap.orientation;
            found = YES;
        }
    }
    if (found) {
        [self applyProtectedSettings:mutableSettings targetFrame:frame orientation:orient];
    }
}

+ (void)applyProtectedSettings:(id)s
                   targetFrame:(CGRect)targetFrame
                   orientation:(UIInterfaceOrientation)orientation {
    if (!s) return;
    id dispMgr = CPSSafeInvoke(NSClassFromString(@"FBDisplayManager"), @"sharedInstance");
    id mainDisp = CPSSafeInvoke(dispMgr, @"mainConfiguration");
    if (mainDisp) {
        CPSSafeInvokeVoid1(s, @"setDisplayConfiguration:", mainDisp);
    }
    if (!CGRectIsEmpty(targetFrame)) {
        CPSSafeInvokeVoidRect(s, @"setFrame:", targetFrame);
    }
    CPSSafeInvokeVoidBool(s, @"setForeground:", YES);
    CPSSafeInvokeVoidBool(s, @"setBackgrounded:", NO);
    CPSSafeInvokeVoidBool(s, @"setOccluded:", NO);
    CPSSafeInvokeVoidInt(s, @"setDeactivationReasons:", 0);
    CPSSafeInvokeVoidInt(s, @"setInterfaceOrientation:", (NSInteger)orientation);
    CPSSafeInvokeVoidBool(s, @"setUnderLock:", NO);
    CPSSafeInvokeVoidBool(s, @"setStatusBarDisabled:", YES);
    CPSSafeInvokeVoidBool(s, @"setEnhancedWindowingEnabled:", YES);
    CPSSafeInvokeVoidBool(s, @"setScreenBoundsIgnoresSceneOrientation:", YES);
    CPSSafeInvokeVoidBool(s, @"bls_setBlanked:", NO);
    CPSSafeInvokeVoidBool(s, @"bls_setLiveUpdating:", YES);

    for (NSString *selName in @[@"setSafeAreaInsetsPortrait:",
                                @"setSafeAreaInsetsLandscapeLeft:",
                                @"setSafeAreaInsetsLandscapeRight:",
                                @"setSafeAreaInsetsPortraitUpsideDown:"]) {
        SEL safeAreaSel = NSSelectorFromString(selName);
        if ([s respondsToSelector:safeAreaSel]) {
            ((void (*)(id, SEL, UIEdgeInsets))objc_msgSend)(s, safeAreaSel, UIEdgeInsetsZero);
        }
    }
}

- (instancetype)initWithBundleIdentifier:(NSString *)bundleID
                     presenterIdentifier:(NSString *)presenterID {
    self = [super init];
    if (self) {
        _bundleIdentifier = [bundleID copy];
        _presenterIdentifier = [presenterID copy];
        _scalingMode = [CPSPreferences sharedInstance].preferNativeSceneResize
            ? CPSScalingModeNativeResize : CPSScalingModeAspectScale;
        _orientation = UIInterfaceOrientationPortrait;
        _zoomScale = 1.0;
        _cinemaZoomMode = CPSCinemaZoomFit100;
        _activeTransactions = [NSMutableSet set];
        _lastSentYouTubeRightInset = -1.0;
    }
    return self;
}

- (void)dealloc {
    if (_scene) {
        [CPSSceneHost unregisterActiveScene:_scene];
    }
}

- (CGRect)currentLogicalFrame {
    return self.lastLogicalFrame;
}

#pragma mark - Scene Filtering & Multi-Scene GPU Layer Selection

+ (NSUInteger)gpuLayerCountForScene:(id)scene {
    if (!scene) return 0;
    id lm = CPSSafeInvoke(scene, @"layerManager");
    id layers = CPSSafeInvoke(lm, @"layers");
    if ([layers respondsToSelector:@selector(count)]) {
        return [layers count];
    }
    return 0;
}

+ (BOOL)isPhoneScene:(id)scene forBundleID:(NSString *)bundleID {
    if (!scene || !bundleID.length) return NO;
    if ([scene respondsToSelector:@selector(isValid)] && !CPSSafeInvokeBool(scene, @"isValid", YES)) {
        return NO;
    }
    NSString *sceneID = CPSSafeInvoke(scene, @"identifier") ?: @"";
    if ([sceneID containsString:@"CarPlay"] || [sceneID containsString:@"CPTemplate"] ||
        [sceneID containsString:@"Dashboard"] || [sceneID containsString:@"Cluster"] ||
        [sceneID containsString:@"Instrument"]) {
        return NO;
    }
    id spec = CPSSafeInvoke(scene, @"specification");
    NSString *specName = spec ? NSStringFromClass([spec class]) : @"";
    if ([specName containsString:@"CRSUI"] || [specName containsString:@"CPTemplate"] ||
        [specName containsString:@"CarPlay"] || [specName containsString:@"Cluster"] ||
        [specName containsString:@"Dashboard"] || [specName containsString:@"Widget"] ||
        [specName containsString:@"Poster"]) {
        return NO;
    }

    // Strict display check: NEVER touch or steal a scene living on the CarPlay / external display!
    id curSettings = CPSSafeInvoke(scene, @"settings");
    id dispCfg = CPSSafeInvoke(curSettings, @"displayConfiguration");
    id dispId = CPSSafeInvoke(curSettings, @"displayIdentity") ?: CPSSafeInvoke(dispCfg, @"identity");
    if (dispId) {
        if (CPSSafeInvokeBool(dispId, @"isCarDisplay", NO) ||
            CPSSafeInvokeBool(dispId, @"isCarInstrumentsDisplay", NO) ||
            !CPSSafeInvokeBool(dispId, @"isMainDisplay", YES)) {
            return NO;
        }
    }
    if (dispCfg && !CPSSafeInvokeBool(dispCfg, @"isMainDisplay", YES)) {
        return NO;
    }

    id clientProc = CPSSafeInvoke(scene, @"clientProcess");
    NSString *procBid = CPSSafeInvoke(clientProc, @"bundleIdentifier");
    if (!procBid.length) {
        id client = CPSSafeInvoke(scene, @"client");
        id p = CPSSafeInvoke(client, @"process");
        procBid = CPSSafeInvoke(p, @"bundleIdentifier");
    }
    if (!procBid.length) {
        id def = CPSSafeInvoke(scene, @"definition");
        id cid = CPSSafeInvoke(def, @"clientIdentity");
        procBid = CPSSafeInvoke(cid, @"bundleIdentifier");
    }
    if ([procBid isEqualToString:bundleID]) return YES;

    NSString *prefix = [NSString stringWithFormat:@"sceneID:%@-", bundleID];
    return [sceneID hasPrefix:prefix] || [sceneID isEqualToString:bundleID];
}

- (id)findBestPhoneSceneForBundleID:(NSString *)bundleID {
    NSMutableOrderedSet *candidates = [NSMutableOrderedSet orderedSet];

    Class mgrCls = NSClassFromString(@"FBSceneManager");
    id mgr = CPSSafeInvoke(mgrCls, @"sharedInstance");
    if (mgr) {
        SEL enumSel = NSSelectorFromString(@"enumerateScenesWithBlock:");
        if ([mgr respondsToSelector:enumSel]) {
            void (^blk)(id, BOOL *) = ^(id sc, __unused BOOL *stop) {
                if ([CPSSceneHost isPhoneScene:sc forBundleID:bundleID]) {
                    [candidates addObject:sc];
                }
            };
            ((void (*)(id, SEL, id))objc_msgSend)(mgr, enumSel, blk);
        } else {
            id scenes = CPSSafeInvoke(mgr, @"allScenes") ?: CPSSafeInvoke(mgr, @"scenes");
            if ([scenes respondsToSelector:@selector(count)]) {
                for (id sc in scenes) {
                    if ([CPSSceneHost isPhoneScene:sc forBundleID:bundleID]) {
                        [candidates addObject:sc];
                    }
                }
            }
        }
    }

    Class coordCls = NSClassFromString(@"SBSceneManagerCoordinator");
    id sbMgr = CPSSafeInvoke(coordCls, @"mainDisplaySceneManager");
    id handles = CPSSafeInvoke(sbMgr, @"externalApplicationSceneHandles");
    if ([handles respondsToSelector:@selector(count)]) {
        for (id h in handles) {
            id app = CPSSafeInvoke(h, @"application");
            if ([[CPSSafeInvoke(app, @"bundleIdentifier") description] isEqualToString:bundleID]) {
                id sc = CPSSafeInvoke(h, @"sceneIfExists");
                if (sc && [CPSSceneHost isPhoneScene:sc forBundleID:bundleID]) {
                    [candidates addObject:sc];
                }
            }
        }
    }

    if (candidates.count == 0) return nil;
    if (candidates.count == 1) return candidates.firstObject;

    // Pick scene with live GPU render layers (>0) so multi-scene apps (Waze/Maps) never render black
    id best = nil;
    NSInteger bestScore = -1;
    for (id sc in candidates) {
        NSUInteger layers = [CPSSceneHost gpuLayerCountForScene:sc];
        NSInteger contentState = CPSSafeInvokeInt(sc, @"contentState", 0);
        NSString *sid = CPSSafeInvoke(sc, @"identifier") ?: @"";
        NSInteger score = (NSInteger)(layers * 100) + ((contentState == 2) ? 20 : 0) + ([sid hasSuffix:@"-default"] ? 5 : 0);
        if (score > bestScore) {
            bestScore = score;
            best = sc;
        }
    }
    return best;
}

- (NSString *)preferredSceneIdentifierForBundleID:(NSString *)bundleID {
    Class coordCls = NSClassFromString(@"SBSceneManagerCoordinator");
    id sbMgr = CPSSafeInvoke(coordCls, @"mainDisplaySceneManager");
    id handles = CPSSafeInvoke(sbMgr, @"externalApplicationSceneHandles");
    if ([handles respondsToSelector:@selector(count)]) {
        for (id h in handles) {
            id app = CPSSafeInvoke(h, @"application");
            if ([[CPSSafeInvoke(app, @"bundleIdentifier") description] isEqualToString:bundleID]) {
                NSString *sid = CPSSafeInvoke(h, @"sceneIdentifier");
                if (sid.length && ![sid containsString:@"CarPlay"] && ![sid containsString:@"CPTemplate"] && ![sid containsString:@"Dashboard"]) {
                    return sid;
                }
            }
        }
    }
    return [NSString stringWithFormat:@"sceneID:%@-default", bundleID];
}

#pragma mark - Cold Launch (FBApplicationUpdateScenesTransaction + FBSOpenApplicationService fallback)

- (void)ensureGPUUnblankedForColdLaunch {
    if (![CPSPreferences sharedInstance].oledPostLockGPUUnblank) return;
    static void (*sSetBlankedFn)(int) = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        sSetBlankedFn = (void (*)(int))dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
    });
    if (sSetBlankedFn) {
        sSetBlankedFn(0);
    }
}

+ (pid_t)clientPIDForScene:(id)scene {
    if (!scene) return 0;
    id proc = CPSSafeInvoke(scene, @"clientProcess");
    return (pid_t)CPSSafeInvokeInt(proc, @"pid", 0);
}

- (BOOL)isProcessRunningForBundleID:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    id pm = CPSSafeInvoke(NSClassFromString(@"FBProcessManager"), @"sharedInstance");
    NSArray *procs = CPSSafeInvoke1(pm, @"processesForBundleIdentifier:", bundleID);
    if ([procs respondsToSelector:@selector(count)]) {
        for (id p in procs) {
            if (CPSSafeInvokeBool(p, @"isRunning", NO) && CPSSafeInvokeInt(p, @"pid", 0) > 0) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isDeviceCurrentlyLocked {
    id lsMgr = CPSSafeInvoke(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
    return CPSSafeInvokeBool(lsMgr, @"isUILocked", NO);
}

- (BOOL)triggerUpdateScenesTransaction {
    [self ensureGPUUnblankedForColdLaunch];
    BOOL startedTx = NO;
    @try {
        id dispMgr = CPSSafeInvoke(NSClassFromString(@"FBDisplayManager"), @"sharedInstance");
        id mainDisp = CPSSafeInvoke(dispMgr, @"mainConfiguration");
        Class txCls = NSClassFromString(@"FBApplicationUpdateScenesTransaction");
        Class rbsCls = NSClassFromString(@"RBSProcessIdentity");
        Class specCls = NSClassFromString(@"UIApplicationSceneSpecification");
        Class paramsCls = NSClassFromString(@"FBSMutableSceneParameters");

        if (txCls && mainDisp && specCls && paramsCls) {
            id rbsID = CPSSafeInvoke1(rbsCls, @"identityForEmbeddedApplicationIdentifier:", self.bundleIdentifier);
            id (^execProvider)(void) = ^id(void) {
                Class execCls = NSClassFromString(@"FBMutableProcessExecutionContext") ?: NSClassFromString(@"FBProcessExecutionContext");
                if (!execCls) return nil;
                if (rbsID && [execCls instancesRespondToSelector:NSSelectorFromString(@"initWithIdentity:")]) {
                    return CPSSafeInvoke1([execCls alloc], @"initWithIdentity:", rbsID);
                }
                id ctx = [[execCls alloc] init];
                if (rbsID) CPSSafeInvokeVoid1(ctx, @"setIdentity:", rbsID);
                return ctx;
            };

            id tx = nil;
            SEL initProcSel = NSSelectorFromString(@"initWithProcessIdentity:executionContextProvider:");
            SEL initBidSel = NSSelectorFromString(@"initWithApplicationBundleID:executionContextProvider:");
            if (rbsID && [txCls instancesRespondToSelector:initProcSel]) {
                tx = ((id (*)(id, SEL, id, id))objc_msgSend)([txCls alloc], initProcSel, rbsID, execProvider);
            } else if ([txCls instancesRespondToSelector:initBidSel]) {
                tx = ((id (*)(id, SEL, id, id))objc_msgSend)([txCls alloc], initBidSel, self.bundleIdentifier, execProvider);
            }

            if (tx) {
                CPSSafeInvokeVoidBool(tx, @"setWaitsForSceneCommits:", NO);
                id spec = CPSSafeInvoke(specCls, @"specification") ?: [[specCls alloc] init];
                id params = CPSSafeInvoke1(paramsCls, @"parametersForSpecification:", spec);
                CPSSafeInvokeVoid1(params, @"setDisplay:", mainDisp);

                SEL updBlockSel = NSSelectorFromString(@"updateSettingsWithBlock:");
                if ([params respondsToSelector:updBlockSel]) {
                    void (^blk)(id) = ^(id s) {
                        CPSSafeInvokeVoid1(s, @"setDisplayConfiguration:", mainDisp);
                        BOOL ytIPadCold = ([self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"] &&
                                           [CPSPreferences sharedInstance].youtubeIPad2ColEnabled);
                        CGRect coldRect = ytIPadCold ? CGRectMake(0, 0, 960, 540) : CGRectMake(0, 0, 375, 560);
                        [CPSSceneHost applyProtectedSettings:s
                                                 targetFrame:coldRect
                                                 orientation:UIInterfaceOrientationPortrait];
                    };
                    ((void (*)(id, SEL, id))objc_msgSend)(params, updBlockSel, blk);
                }

                NSString *sceneID = [self preferredSceneIdentifierForBundleID:self.bundleIdentifier];
                SEL addSceneSel = NSSelectorFromString(@"updateSceneWithIdentifier:parameters:transitionContext:");
                if ([tx respondsToSelector:addSceneSel]) {
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(tx, addSceneSel, sceneID, params, nil);
                    [self.activeTransactions addObject:tx];
                    CPSSafeInvokeVoid(tx, @"begin");
                    startedTx = YES;
                    CPSLog(@"SCENE", @"Cold-launching %@ via FBApplicationUpdateScenesTransaction (%@)", self.bundleIdentifier, sceneID);
                    __weak typeof(self) weakSelf = self;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [weakSelf.activeTransactions removeObject:tx];
                    });
                }
            }
        }
    } @catch (NSException *e) {
        CPSLog(@"SCENE", @"FBApplicationUpdateScenesTransaction exception for %@: %@", self.bundleIdentifier, e.reason);
    }
    return startedTx;
}

- (void)triggerOpenApplicationServiceFallback {
    if ([self isDeviceCurrentlyLocked]) {
        // Foreground FBSOpenApplicationService is always rejected with Code=7 (Locked); retry lock-safe FrontBoard transaction instead!
        CPSLog(@"SCENE", @"Device locked -> retrying lock-safe FBApplicationUpdateScenesTransaction for %@", self.bundleIdentifier);
        [self triggerUpdateScenesTransaction];
        return;
    }
    id openSvc = CPSSafeInvoke(NSClassFromString(@"FBSOpenApplicationService"), @"serviceWithDefaultShellEndpoint");
    id opts = CPSSafeInvoke1(NSClassFromString(@"FBSOpenApplicationOptions"), @"optionsWithDictionary:", @{@"__ActivateSuspended": @NO});
    SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (openSvc && [openSvc respondsToSelector:openSel]) {
        CPSLog(@"SCENE", @"Cold-launching %@ via FBSOpenApplicationService fallback", self.bundleIdentifier);
        void (^cb)(id, NSError *) = ^(__unused id h, NSError *err) {
            if (err) CPSLog(@"SCENE", @"OpenApp fallback error for %@: %@", self.bundleIdentifier, err);
        };
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(openSvc, openSel, self.bundleIdentifier, opts, cb);
    }
}

- (void)pollForSceneAttempts:(NSInteger)attemptsLeft
                  generation:(NSUInteger)gen
           triedOpenFallback:(BOOL)triedOpenFallback
                  completion:(void (^)(id foundScene))completion {
    if (self.loadGeneration != gen) return;
    id sc = [self findBestPhoneSceneForBundleID:self.bundleIdentifier];
    BOOL running = [self isProcessRunningForBundleID:self.bundleIdentifier] || ([CPSSceneHost clientPIDForScene:sc] > 0);
    NSUInteger layers = [CPSSceneHost gpuLayerCountForScene:sc];
    NSInteger contentState = sc ? CPSSafeInvokeInt(sc, @"contentState", 0) : 0;
    BOOL sceneLive = (sc && running && (layers > 0 || contentState == 2));

    if (sceneLive || (sc && running && attemptsLeft <= 8)) {
        if (completion) completion(sc);
        return;
    }
    // Wait ~3.2s (18 * 0.18s) before retrying fallback so normal cold launches finish cleanly on the first transaction
    if (attemptsLeft == 14 && !triedOpenFallback) {
        triedOpenFallback = YES;
        [self triggerOpenApplicationServiceFallback];
    }
    if (attemptsLeft <= 0) {
        if (sc) {
            CPSLog(@"SCENE", @"Scene poll timeout for %@ with partial scene (running=%d layers=%lu state=%ld)",
                   self.bundleIdentifier, running, (unsigned long)layers, (long)contentState);
        }
        if (completion) completion(sc);
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf pollForSceneAttempts:(attemptsLeft - 1) generation:gen triedOpenFallback:triedOpenFallback completion:completion];
    });
}

- (void)launchAndAcquireSceneGeneration:(NSUInteger)gen completion:(void (^)(id foundScene))completion {
    id existing = [self findBestPhoneSceneForBundleID:self.bundleIdentifier];
    if (existing &&
        ([self isProcessRunningForBundleID:self.bundleIdentifier] || [CPSSceneHost clientPIDForScene:existing] > 0) &&
        ([CPSSceneHost gpuLayerCountForScene:existing] > 0 || CPSSafeInvokeInt(existing, @"contentState", 0) == 2)) {
        if (completion) completion(existing);
        return;
    }

    // Strategy 1: FBApplicationUpdateScenesTransaction (works even while iPhone screen is locked)
    BOOL startedTx = [self triggerUpdateScenesTransaction];

    // Strategy 2 fallback: FBSOpenApplicationService (only when unlocked)
    BOOL triedFallback = NO;
    if (!startedTx) {
        triedFallback = YES;
        [self triggerOpenApplicationServiceFallback];
    }

    [self pollForSceneAttempts:32 generation:gen triedOpenFallback:triedFallback completion:completion];
}

#pragma mark - Dual iOS 15–26 Scene Settings Mutator

- (void)mutateScene:(id)scene
        logicalSize:(CGSize)logicalSize
        orientation:(UIInterfaceOrientation)orientation
         foreground:(BOOL)foreground {
    if (!scene) return;
    if ([scene respondsToSelector:@selector(isValid)] && !CPSSafeInvokeBool(scene, @"isValid", YES)) {
        return;
    }
    CGRect frame = CGRectMake(0, 0, MAX(logicalSize.width, 160.0), MAX(logicalSize.height, 160.0));

    void (^apply)(id) = ^(id s) {
        if (!s) return;
        if (foreground) {
            [CPSSceneHost applyProtectedSettings:s targetFrame:frame orientation:orientation];
        } else {
            CPSSafeInvokeVoidRect(s, @"setFrame:", frame);
            CPSSafeInvokeVoidInt(s, @"setInterfaceOrientation:", (NSInteger)orientation);
            CPSSafeInvokeVoidBool(s, @"setForeground:", NO);
            CPSSafeInvokeVoidBool(s, @"setBackgrounded:", YES);
            CPSSafeInvokeVoidBool(s, @"setStatusBarDisabled:", NO);
            CPSSafeInvokeVoidBool(s, @"setEnhancedWindowingEnabled:", NO);
            CPSSafeInvokeVoidBool(s, @"bls_setLiveUpdating:", NO);
        }
    };

    @try {
        // iOS 17–26 FrontBoard API: -[FBScene performUpdate:]
        SEL performSel = NSSelectorFromString(@"performUpdate:");
        if ([scene respondsToSelector:performSel]) {
            void (^blk)(id, id) = ^(id mutSettings, __unused id transitionCtx) {
                apply(mutSettings);
            };
            ((void (*)(id, SEL, id))objc_msgSend)(scene, performSel, blk);
            return;
        }

        // iOS 15–16 FrontBoard API: -[FBScene updateSettingsWithBlock:]
        SEL updBlkSel = NSSelectorFromString(@"updateSettingsWithBlock:");
        if ([scene respondsToSelector:updBlkSel]) {
            void (^blk)(id) = ^(id mutSettings) {
                apply(mutSettings);
            };
            ((void (*)(id, SEL, id))objc_msgSend)(scene, updBlkSel, blk);
            return;
        }

        // Legacy fallback
        id mut = CPSSafeInvoke(scene, @"mutableSettings");
        if (mut) {
            apply(mut);
            SEL updSel = NSSelectorFromString(@"updateSettings:withTransitionContext:completion:");
            if ([scene respondsToSelector:updSel]) {
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(scene, updSel, mut, nil, nil);
            }
        }
    } @catch (NSException *e) {
        CPSLog(@"SCENE", @"mutateScene exception for %@: %@", self.bundleIdentifier, e.reason);
    }
}

#pragma mark - Attach & @3x VRAM-Optimized Layout

- (BOOL)attachToContainerView:(UIView *)containerView targetFrame:(CGRect)targetFrame {
    self.containerView = containerView;
    self.lastTargetFrame = targetFrame;
    NSUInteger gen = ++self.loadGeneration;

    __weak typeof(self) weakSelf = self;
    [self launchAndAcquireSceneGeneration:gen completion:^(id foundScene) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.loadGeneration != gen) return;

        if (!foundScene) {
            CPSLog(@"SCENE", @"Could not acquire FBScene for %@", strongSelf.bundleIdentifier);
            if ([strongSelf.delegate respondsToSelector:@selector(sceneHostDidInvalidate:)]) {
                [strongSelf.delegate sceneHostDidInvalidate:strongSelf];
            }
            return;
        }

        strongSelf.scene = foundScene;

        id curSettings = CPSSafeInvoke(foundScene, @"settings");
        if (curSettings) {
            strongSelf.originalSceneFrame = CPSSafeInvokeRect(curSettings, @"frame", CGRectZero);
            strongSelf.hasSavedOriginalFrame = !CGRectIsEmpty(strongSelf.originalSceneFrame);
        }

        id presMgr = CPSSafeInvoke(foundScene, @"uiPresentationManager");
        if (!presMgr) {
            CPSLog(@"SCENE", @"FBScene for %@ returned nil uiPresentationManager", strongSelf.bundleIdentifier);
            return;
        }

        id presenter = nil;
        SEL prioSel = NSSelectorFromString(@"createPresenterWithIdentifier:priority:");
        if ([presMgr respondsToSelector:prioSel]) {
            presenter = ((id (*)(id, SEL, id, NSInteger))objc_msgSend)(presMgr, prioSel, strongSelf.presenterIdentifier, 1000);
        } else {
            presenter = CPSSafeInvoke1(presMgr, @"createPresenterWithIdentifier:", strongSelf.presenterIdentifier);
        }
        if (!presenter) {
            CPSLog(@"SCENE", @"Failed creating UIScenePresenter for %@", strongSelf.bundleIdentifier);
            return;
        }

        SEL modSel = NSSelectorFromString(@"modifyPresentationContext:");
        if ([presenter respondsToSelector:modSel]) {
            void (^ctxBlk)(id) = ^(id ctx) {
                CPSSafeInvokeVoidInt(ctx, @"setAppearanceStyle:", 2);
                CPSSafeInvokeVoidBool(ctx, @"setClippingDisabled:", NO);
                CPSSafeInvokeVoid1(ctx, @"setBackgroundColorWhileHosting:", [UIColor blackColor]);
                CPSSafeInvokeVoid1(ctx, @"setBackgroundColorWhileNotHosting:", [UIColor blackColor]);
            };
            ((void (*)(id, SEL, id))objc_msgSend)(presenter, modSel, ctxBlk);
        }

        CPSSafeInvokeVoid(presenter, @"activate");
        UIView *presView = CPSSafeInvoke(presenter, @"presentationView");
        if (!presView) {
            CPSLog(@"SCENE", @"UIScenePresenter returned nil presentationView for %@", strongSelf.bundleIdentifier);
            return;
        }

        strongSelf.scenePresenter = presenter;
        strongSelf.hostedView = presView;
        strongSelf.isActive = YES;

        UIView *wrapper = [[UIView alloc] initWithFrame:strongSelf.containerView.bounds];
        wrapper.backgroundColor = [UIColor blackColor];
        wrapper.clipsToBounds = YES;
        [strongSelf.containerView addSubview:wrapper];
        strongSelf.scaleWrapperView = wrapper;

        presView.clipsToBounds = YES;
        presView.userInteractionEnabled = YES;
        presView.transform = CGAffineTransformIdentity;
        presView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [wrapper addSubview:presView];

        [strongSelf updateLayoutForTargetFrame:strongSelf.containerView.bounds
                                   orientation:strongSelf.orientation
                                     zoomScale:strongSelf.zoomScale
                                   scalingMode:strongSelf.scalingMode];

        NSUInteger initLayers = [CPSSceneHost gpuLayerCountForScene:foundScene];
        NSInteger initState = CPSSafeInvokeInt(foundScene, @"contentState", 0);
        NSString *initSid = CPSSafeInvoke(foundScene, @"identifier") ?: @"?";
        CPSLog(@"SCENE", @"Hosted %@ (logical=%@ layers=%lu state=%ld sid=%@) inside %@",
               strongSelf.bundleIdentifier, NSStringFromCGRect(strongSelf.lastLogicalFrame),
               (unsigned long)initLayers, (long)initState, initSid, strongSelf.presenterIdentifier);

        if (initLayers == 0) {
            // Post-attach black-scene watchdog: if scene still has 0 GPU layers after 1.4s, wake Phone UI & re-bind!
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) ss = weakSelf;
                if (!ss || !ss.isActive || ss.loadGeneration != gen || !ss.containerView) return;
                if ([CPSSceneHost gpuLayerCountForScene:ss.scene] > 0) return;

                id better = [ss findBestPhoneSceneForBundleID:ss.bundleIdentifier];
                if (better && better != ss.scene && [CPSSceneHost gpuLayerCountForScene:better] > 0) {
                    CPSLog(@"SCENE", @"Black-scene watchdog switching %@ to live GPU scene (%lu layers)",
                           ss.bundleIdentifier, (unsigned long)[CPSSceneHost gpuLayerCountForScene:better]);
                    UIView *cont = ss.containerView;
                    CGRect tf = cont.bounds;
                    id<CPSSceneHostDelegate> savedDel = ss.delegate;
                    ss.delegate = nil;
                    [ss invalidateAndRestoreToPhone:NO];
                    ss.delegate = savedDel;
                    [ss attachToContainerView:cont targetFrame:tf];
                } else {
                    CPSLog(@"SCENE", @"Black-scene watchdog waking Phone UI for %@ (layers=0)", ss.bundleIdentifier);
                    [ss triggerOpenApplicationServiceFallback];
                    [ss refreshPresenterAfterScreenReturn];
                }
            });
        }

        if ([strongSelf.delegate respondsToSelector:@selector(sceneHostDidBecomeReady:)]) {
            [strongSelf.delegate sceneHostDidBecomeReady:strongSelf];
        }
    }];

    return YES;
}

- (void)updateLayoutForTargetFrame:(CGRect)targetFrame
                       orientation:(UIInterfaceOrientation)orientation
                         zoomScale:(CGFloat)zoomScale
                       scalingMode:(CPSScalingMode)scalingMode {
    self.lastTargetFrame = targetFrame;
    self.orientation = orientation;
    self.zoomScale = MIN(MAX(zoomScale, 0.65), 1.45);
    self.scalingMode = scalingMode;

    if (!self.isActive || !self.hostedView || !self.scene) return;
    if (targetFrame.size.width < 40.0 || targetFrame.size.height < 40.0) return;

    CGFloat W = targetFrame.size.width;
    CGFloat H = targetFrame.size.height;

    // During live divider drag, smoothly transform the existing hosted view WITHOUT flooding FrontBoard at 60Hz!
    if (self.deferSceneMutation && !CGRectIsEmpty(self.lastLogicalFrame)) {
        UIView *targetWrap = self.scaleWrapperView ?: self.hostedView;
        CGFloat sx = W / MAX(self.lastLogicalFrame.size.width, 1.0);
        CGFloat sy = H / MAX(self.lastLogicalFrame.size.height, 1.0);
        CGFloat s = MIN(sx, sy);
        targetWrap.transform = CGAffineTransformIdentity;
        targetWrap.bounds = self.lastLogicalFrame;
        targetWrap.center = CGPointMake(W * 0.5, H * 0.5);
        targetWrap.transform = CGAffineTransformMakeScale(s, s);
        return;
    }

    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    CGSize phoneSize = [UIScreen mainScreen].bounds.size;
    CGFloat aspect = W / MAX(H, 1.0);
    BOOL hasCustom = [prefs hasCustomContentScaleForBundleID:self.bundleIdentifier];
    CGFloat prefScale = [prefs effectiveContentScaleForBundleID:self.bundleIdentifier];
    CGFloat userScale = MIN(MAX(prefScale * self.zoomScale, 0.50), 1.50);
    CGFloat t = (userScale - 0.50) / 1.00; // 0.0 (50%) .. 0.5 (100%) .. 1.0 (150%)

    CGSize logicalSize = CGSizeZero;
    CGFloat effScaleX = 1.0;
    CGFloat effScaleY = 1.0;
    CGFloat wrapCenterY = H * 0.5;
    CGFloat desiredRightScrollInset = 0.0;
    UIInterfaceOrientation applyOrient = orientation;
    BOOL isYouTube = [self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"];
    BOOL isYouTubeIPad = (self.youtubeIPad2ColMode && isYouTube);

    CGFloat thermalAreaMult = ([NSProcessInfo processInfo].thermalState >= NSProcessInfoThermalStateSerious) ? 0.82 : 1.0;

    if (self.cinemaFullscreen && W >= H) {
        // 1-Screen Full-Screen Cinema mode: exact screen aspect + user scale + cinema zoom
        CGFloat maxArea = (prefs.gpu3xThermalCapEnabled ? 540000.0 : 740000.0) * thermalAreaMult;
        CGFloat lh = round(480.0 - t * 220.0); // 480 (50%) -> 370 (100%) -> 260 (150%)
        CGFloat lw = round(lh * aspect);
        if (isYouTubeIPad && lw < 960.0) {
            lw = 960.0;
            lh = MAX(220.0, round(lw / MAX(aspect, 0.25)));
        }
        if (lw * lh > maxArea) {
            CGFloat shrink = sqrt(maxArea / MAX(lw * lh, 1.0));
            lw = MAX(320.0, round(lw * shrink));
            lh = MAX(180.0, round(lw / MAX(aspect, 0.25)));
        }
        CGFloat zoomMult = (self.cinemaZoomMode == CPSCinemaZoomFill115) ? 1.15 :
                           (self.cinemaZoomMode == CPSCinemaZoomUltra128) ? 1.28 : 1.0;
        effScaleX = (W / MAX(lw, 1.0)) * zoomMult;
        effScaleY = (H / MAX(lh, 1.0)) * zoomMult;
        logicalSize = CGSizeMake(lw, lh);
        applyOrient = UIInterfaceOrientationPortrait;
    } else if (isYouTubeIPad && self.singleScreenPane && aspect >= 1.65) {
        // Tailored 1-Screen YouTube iPad mode for wide / ultra-wide car displays (e.g. 775x291 = 2.67:1):
        //   Mode 1 (Watch 2-Col): 960x540 true iPad Watch (exact 16:9, saves ~19% @3x VRAM vs 1066x600!)
        //   Mode 2 (Video Fullscreen []): stays 960x540 (exact 16:9) centered at full height (0ms lag, instant return to 2-Col!)
        //   Mode 0 (Home / Browse / Search): Full-height iPad grid capped at <= 1120pt width (~38% less @3x VRAM!)
        if (self.youtubeWatchMode == 1) {
            CGFloat lw = 960.0;
            CGFloat lh = 540.0;
            CGFloat s = W / lw;
            CGFloat cropTop = 0.0;

            if (self.youtubeWatchWinSize.width >= 820.0 && self.youtubeWatchPlayerRect.size.height >= 150.0) {
                CGFloat py = self.youtubeWatchPlayerRect.origin.y;
                CGFloat ph = self.youtubeWatchPlayerRect.size.height;
                cropTop = MAX(0.0, py - 4.0);
                CGFloat visibleAtWidth = H / MAX(s, 0.01);
                if (ph + 8.0 > visibleAtWidth) {
                    s = H / (ph + 8.0);
                }
            }
            CGFloat visibleH = H / MAX(s, 0.01);
            CGFloat maxCrop = MAX(0.0, lh - visibleH);
            cropTop = MIN(MAX(cropTop, 0.0), maxCrop);

            logicalSize = CGSizeMake(lw, lh);
            effScaleX = s;
            effScaleY = s;
            wrapCenterY = (lh * 0.5 - cropTop) * effScaleY;
            desiredRightScrollInset = MAX(0.0, ceil(lh - cropTop - visibleH + 28.0));
            applyOrient = UIInterfaceOrientationPortrait;
        } else if (self.youtubeWatchMode == 2) {
            CGFloat lw = 960.0;
            CGFloat lh = 540.0;
            CGFloat s = MIN(W / lw, H / lh);
            logicalSize = CGSizeMake(lw, lh);
            effScaleX = s;
            effScaleY = s;
            wrapCenterY = H * 0.5;
            desiredRightScrollInset = 0.0;
            applyOrient = UIInterfaceOrientationPortrait;
        } else {
            CGFloat maxArea = (prefs.gpu3xThermalCapEnabled ? 540000.0 : 700000.0) * thermalAreaMult;
            CGFloat safeAspect = MAX(aspect, 0.25);
            CGFloat lwCap = floor(sqrt(maxArea * safeAspect));
            CGFloat lwMin = MIN(840.0, lwCap);
            CGFloat lwMax = MIN(1120.0, lwCap);
            if (lwMax < lwMin) lwMax = lwMin;

            CGFloat lw = round(lwMax * pow(MAX(lwMin, 1.0) / MAX(lwMax, 1.0), t));
            lw = MAX(768.0, lw);
            CGFloat lh = MAX(220.0, round(lw / safeAspect));
            if (lw * lh > maxArea) {
                CGFloat shrink = sqrt(maxArea / MAX(lw * lh, 1.0));
                lw = MAX(768.0, round(lw * shrink));
                lh = MAX(220.0, round(lw / safeAspect));
            }
            logicalSize = CGSizeMake(lw, lh);
            effScaleX = W / MAX(lw, 1.0);
            effScaleY = H / MAX(lh, 1.0);
            wrapCenterY = H * 0.5;
            desiredRightScrollInset = 0.0;
            applyOrient = UIInterfaceOrientationPortrait;
        }
    } else if (isYouTubeIPad) {
        // Hybrid / Dual Split / Portrait YouTube iPad mode: full-height edge-to-edge iPad grid
        CGFloat maxArea = (prefs.gpu3xThermalCapEnabled
            ? (self.dualSplitPane ? 400000.0 : 480000.0)
            : (self.dualSplitPane ? 620000.0 : 760000.0)) * thermalAreaMult;
        CGFloat safeAspect = MAX(aspect, 0.25);
        CGFloat lwCap = floor(sqrt(maxArea * safeAspect));
        CGFloat lwMin = MIN(600.0, lwCap);
        CGFloat lwMax = MIN(920.0, lwCap);
        if (lwMax < lwMin) lwMax = lwMin;

        CGFloat lw = round(lwMax * pow(MAX(lwMin, 1.0) / MAX(lwMax, 1.0), t));
        lw = MAX(520.0, lw);
        CGFloat lh = MAX(180.0, round(lw / safeAspect));
        if (lw * lh > maxArea) {
            CGFloat shrink = sqrt(maxArea / MAX(lw * lh, 1.0));
            lw = MAX(520.0, round(lw * shrink));
            lh = MAX(180.0, round(lw / safeAspect));
        }
        logicalSize = CGSizeMake(lw, lh);
        effScaleX = W / MAX(lw, 1.0);
        effScaleY = H / MAX(lh, 1.0);
        applyOrient = UIInterfaceOrientationPortrait;
    } else if (scalingMode == CPSScalingModeNativeResize) {
        // True direct-ratio UI Phone Scaling (50% .. 150%) with exact pane aspect ratio & 4GB RAM @3x VRAM ceiling:
        // 50% -> ~0.50-0.60x (small/dense), 100% -> 1.00x (native density), 150% -> ~1.35-1.50x (big driving UI)
        CGFloat maxArea = (prefs.gpu3xThermalCapEnabled
            ? (self.dualSplitPane ? 340000.0 : 460000.0)
            : (self.dualSplitPane ? 540000.0 : 740000.0)) * thermalAreaMult;

        CGFloat lw = round(W / userScale);
        CGFloat lh = round(H / userScale);

        CGFloat minW = 260.0;
        CGFloat minH = 200.0;
        if (lw < minW) {
            lw = minW;
            lh = round(lw / MAX(aspect, 0.25));
        }
        if (lh < minH) {
            lh = minH;
            lw = round(lh * MAX(aspect, 0.25));
        }

        if (lw * lh > maxArea) {
            CGFloat shrink = sqrt(maxArea / MAX(lw * lh, 1.0));
            lw = MAX(minW, round(lw * shrink));
            lh = MAX(minH, round(lw / MAX(aspect, 0.25)));
        }

        CGFloat s = MIN(W / MAX(lw, 1.0), H / MAX(lh, 1.0));
        effScaleX = s;
        effScaleY = s;
        logicalSize = CGSizeMake(lw, lh);
    } else {
        // Aspect-Scale Fallback for fixed-layout apps
        logicalSize = UIInterfaceOrientationIsLandscape(orientation)
            ? CGSizeMake(MAX(phoneSize.width, phoneSize.height), MIN(phoneSize.width, phoneSize.height))
            : CGSizeMake(MIN(phoneSize.width, phoneSize.height), MAX(phoneSize.width, phoneSize.height));
        CGFloat s = MIN(W / logicalSize.width, H / logicalSize.height) * userScale;
        effScaleX = s;
        effScaleY = s;
    }

    CGRect prevLogical = self.lastLogicalFrame;
    self.lastLogicalFrame = CGRectMake(0, 0, logicalSize.width, logicalSize.height);

    // Register override in thread-safe table BEFORE mutating FBScene so FrontBoard hooks always see the new frame
    [CPSSceneHost registerActiveScene:self.scene logicalFrame:self.lastLogicalFrame orientation:applyOrient];
    [self mutateScene:self.scene logicalSize:logicalSize orientation:applyOrient foreground:YES];

    // Apply transform ONLY to scaleWrapperView so _UIScenePresentationView always keeps identity transform
    UIView *targetWrap = self.scaleWrapperView ?: self.hostedView;
    targetWrap.transform = CGAffineTransformIdentity;
    targetWrap.bounds = self.lastLogicalFrame;
    targetWrap.center = CGPointMake(W * 0.5, wrapCenterY);
    targetWrap.transform = CGAffineTransformMakeScale(effScaleX, effScaleY);

    if (self.scaleWrapperView) {
        self.hostedView.transform = CGAffineTransformIdentity;
        self.hostedView.frame = self.lastLogicalFrame;
    }

    if (isYouTube) {
        BOOL insetChanged = (self.lastSentYouTubeRightInset < 0.0) ||
                            (fabs(desiredRightScrollInset - self.lastSentYouTubeRightInset) >= 6.0) ||
                            (desiredRightScrollInset == 0.0 && self.lastSentYouTubeRightInset > 0.0);
        if (insetChanged) {
            self.lastSentYouTubeRightInset = desiredRightScrollInset;
            [[CPSIPCBridge sharedInstance] sendCommand:[NSString stringWithFormat:@"YT_INSET|%.0f", desiredRightScrollInset]
                                            toBundleID:@"com.google.ios.youtube"];
        }
    }

    BOOL isInitial = CGRectIsEmpty(prevLogical);
    BOOL changed = (fabs(prevLogical.size.width - logicalSize.width) >= 4.0 ||
                    fabs(prevLogical.size.height - logicalSize.height) >= 4.0);
    if (isInitial || changed) {
        id curS = CPSSafeInvoke(self.scene, @"settings");
        CGRect actF = CPSSafeInvokeRect(curS, @"frame", CGRectZero);
        CPSLog(@"SCALE", @"%@ (pref=%.0f%% custom=%d dual=%d single=%d ytIPad=%d watch=%ld) pane=%.0fx%.0f -> req=%.0fx%.0f actual=%.0fx%.0f scale=%.2fx%.2f cy=%.0f inset=%.0f",
               self.bundleIdentifier, prefScale * 100.0, hasCustom ? 1 : 0,
               self.dualSplitPane ? 1 : 0, self.singleScreenPane ? 1 : 0,
               self.youtubeIPad2ColMode ? 1 : 0, (long)self.youtubeWatchMode,
               W, H, logicalSize.width, logicalSize.height, actF.size.width, actF.size.height,
               effScaleX, effScaleY, wrapCenterY, desiredRightScrollInset);
    }
}

- (void)refreshPresenterAfterScreenReturn {
    if (!self.isActive || !self.scene) return;
    if (self.scenePresenter) {
        CPSSafeInvokeVoid(self.scenePresenter, @"activate");
    }
    [self updateLayoutForTargetFrame:self.containerView.bounds
                         orientation:self.orientation
                           zoomScale:self.zoomScale
                         scalingMode:self.scalingMode];
}

- (void)setSceneFocused:(BOOL)focused {
    if (!self.isActive || !self.scene) return;
    [self mutateScene:self.scene logicalSize:self.lastLogicalFrame.size orientation:self.orientation foreground:YES];
}

- (void)invalidateAndRestoreToPhone:(BOOL)sendToBackgroundIfNotFrontmost {
    self.loadGeneration++;
    if (!self.isActive && !self.scenePresenter) return;
    CPSLog(@"SCENE", @"Detaching CPSSceneHost for %@", self.bundleIdentifier);
    self.isActive = NO;
    if ([self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) {
        self.lastSentYouTubeRightInset = 0.0;
        [[CPSIPCBridge sharedInstance] sendCommand:@"YT_INSET|0" toBundleID:@"com.google.ios.youtube"];
    }

    id oldScene = self.scene;
    if (oldScene) {
        [CPSSceneHost unregisterActiveScene:oldScene];
    }

    [self.hostedView removeFromSuperview];
    self.hostedView = nil;
    [self.scaleWrapperView removeFromSuperview];
    self.scaleWrapperView = nil;

    if (self.scenePresenter) {
        CPSSafeInvokeVoid(self.scenePresenter, @"deactivate");
        CPSSafeInvokeVoid(self.scenePresenter, @"invalidate");
        self.scenePresenter = nil;
    }

    if (oldScene) {
        CGRect restoreFrame = self.hasSavedOriginalFrame ? self.originalSceneFrame : [UIScreen mainScreen].bounds;
        BOOL keepFG = !sendToBackgroundIfNotFrontmost;
        if (sendToBackgroundIfNotFrontmost) {
            id front = CPSSafeInvoke([UIApplication sharedApplication], @"_accessibilityFrontMostApplication");
            NSString *frontBid = CPSSafeInvoke(front, @"bundleIdentifier");
            if ([frontBid isEqualToString:self.bundleIdentifier]) {
                keepFG = YES;
            }
        }
        [self mutateScene:oldScene logicalSize:restoreFrame.size orientation:UIInterfaceOrientationPortrait foreground:keepFG];
    }

    self.scene = nil;
    if ([self.delegate respondsToSelector:@selector(sceneHostDidInvalidate:)]) {
        [self.delegate sceneHostDidInvalidate:self];
    }
}

@end
