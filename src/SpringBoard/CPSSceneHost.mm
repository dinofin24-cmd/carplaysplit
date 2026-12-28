#import "CPSSceneHost.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSIPCBridge.h"
#include <dlfcn.h>

@interface CPSSceneHost ()
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, copy, readwrite) NSString *presenterIdentifier;
@property (nonatomic, strong, readwrite) UIView *hostedView;
@property (nonatomic, strong, readwrite) id scene;
@property (nonatomic, strong, readwrite) id scenePresenter;
@property (nonatomic, assign, readwrite) BOOL isActive;

@property (nonatomic, weak) UIView *containerView;
@property (nonatomic, assign) CGRect lastTargetFrame;
@property (nonatomic, assign) CGRect lastLogicalFrame;
@property (nonatomic, assign) CGRect originalSceneFrame;
@property (nonatomic, assign) BOOL hasSavedOriginalFrame;
@property (nonatomic, strong) NSMutableSet *activeTransactions;
@property (nonatomic, assign) NSUInteger loadGeneration;
@end

@implementation CPSSceneHost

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

    SEL safeAreaSel = NSSelectorFromString(@"setSafeAreaInsetsPortrait:");
    if ([s respondsToSelector:safeAreaSel]) {
        ((void (*)(id, SEL, UIEdgeInsets))objc_msgSend)(s, safeAreaSel, UIEdgeInsetsZero);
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
    }
    return self;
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
        [sceneID containsString:@"Dashboard"] || [sceneID containsString:@"Cluster"]) {
        return NO;
    }
    id spec = CPSSafeInvoke(scene, @"specification");
    NSString *specName = spec ? NSStringFromClass([spec class]) : @"";
    if ([specName containsString:@"CRSUI"] || [specName containsString:@"CPTemplate"] ||
        [specName containsString:@"CarPlay"] || [specName containsString:@"Cluster"] ||
        [specName containsString:@"Widget"] || [specName containsString:@"Poster"]) {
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

- (void)triggerOpenApplicationServiceFallback {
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
    if (sc && running) {
        if (completion) completion(sc);
        return;
    }
    if (attemptsLeft == 16 && !triedOpenFallback) {
        triedOpenFallback = YES;
        [self triggerOpenApplicationServiceFallback];
    }
    if (attemptsLeft <= 0) {
        if (sc) {
            CPSLog(@"SCENE", @"Scene poll timeout for %@ with partial scene (running=%d)", self.bundleIdentifier, running);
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
    if (existing && ([self isProcessRunningForBundleID:self.bundleIdentifier] || [CPSSceneHost clientPIDForScene:existing] > 0)) {
        if (completion) completion(existing);
        return;
    }

    [self ensureGPUUnblankedForColdLaunch];
    BOOL startedTx = NO;

    // Strategy 1: FBApplicationUpdateScenesTransaction (works even while iPhone screen is locked)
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
                        [CPSSceneHost applyProtectedSettings:s
                                                 targetFrame:CGRectMake(0, 0, 375, 560)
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

    // Strategy 2 fallback: FBSOpenApplicationService
    BOOL triedFallback = NO;
    if (!startedTx) {
        triedFallback = YES;
        [self triggerOpenApplicationServiceFallback];
    }

    [self pollForSceneAttempts:24 generation:gen triedOpenFallback:triedFallback completion:completion];
}

#pragma mark - Dual iOS 15–26 Scene Settings Mutator

- (void)mutateScene:(id)scene
        logicalSize:(CGSize)logicalSize
        orientation:(UIInterfaceOrientation)orientation
         foreground:(BOOL)foreground {
    if (!scene) return;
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

        presView.clipsToBounds = YES;
        presView.userInteractionEnabled = YES;
        [strongSelf.containerView addSubview:presView];

        [strongSelf updateLayoutForTargetFrame:strongSelf.containerView.bounds
                                   orientation:strongSelf.orientation
                                     zoomScale:strongSelf.zoomScale
                                   scalingMode:strongSelf.scalingMode];

        CPSLog(@"SCENE", @"Hosted %@ (logical=%@) inside %@",
               strongSelf.bundleIdentifier, NSStringFromCGRect(strongSelf.lastLogicalFrame), strongSelf.presenterIdentifier);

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

    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    CGSize phoneSize = [UIScreen mainScreen].bounds.size;
    CGFloat minPhoneW = MAX(375.0, MIN(phoneSize.width, phoneSize.height));
    CGFloat maxSafeW = MAX(667.0, MAX(phoneSize.width, phoneSize.height));

    CGSize logicalSize = CGSizeZero;
    CGFloat effScale = 1.0;
    UIInterfaceOrientation applyOrient = orientation;

    if (self.cinemaFullscreen && targetFrame.size.width >= targetFrame.size.height) {
        // 1-Screen Full-Screen Cinema mode
        CGFloat baseH = minPhoneW;
        effScale = MAX(0.24, targetFrame.size.height / baseH);
        CGFloat logicalW = MIN(maxSafeW, MAX(minPhoneW, round(targetFrame.size.width / effScale)));
        effScale = targetFrame.size.width / logicalW;
        CGFloat logicalH = MAX(260.0, round(targetFrame.size.height / effScale));
        CGFloat zoomMult = (self.cinemaZoomMode == CPSCinemaZoomFill115) ? 1.15 :
                           (self.cinemaZoomMode == CPSCinemaZoomUltra128) ? 1.28 : 1.0;
        effScale *= zoomMult;
        logicalSize = CGSizeMake(logicalW, logicalH);
        applyOrient = UIInterfaceOrientationPortrait;
    } else if (self.youtubeIPad2ColMode && [self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"] &&
               targetFrame.size.width > targetFrame.size.height) {
        // Optional YouTube iPad 2-Column mode (default OFF in prefs to save @3x RAM)
        CGFloat aspect = targetFrame.size.width / MAX(targetFrame.size.height, 1.0);
        CGFloat lw = (targetFrame.size.width < 460.0) ? 900.0 : 960.0;
        CGFloat lh = MAX(600.0, MIN(760.0, round(lw / MAX(aspect, 0.5))));
        effScale = MAX(0.20, MIN(targetFrame.size.width / lw, targetFrame.size.height / lh));
        logicalSize = CGSizeMake(lw, lh);
        applyOrient = UIInterfaceOrientationPortrait;
    } else if (scalingMode == CPSScalingModeNativeResize) {
        // Per-app UI Phone Scaling (50% .. 150%) + iPhone 11 Pro Max (@3x, 4GB RAM) GPU/VRAM Safety Ceiling
        CGFloat userScale = MIN(MAX([prefs effectiveContentScaleForBundleID:self.bundleIdentifier] * self.zoomScale, 0.50), 1.50);
        CGFloat basePhoneW = (targetFrame.size.width < 220.0) ? 340.0 :
                             (targetFrame.size.width < 340.0) ? 390.0 : minPhoneW;

        CGFloat baseScale = MIN(targetFrame.size.width / basePhoneW, targetFrame.size.height / 440.0);
        baseScale = MAX(0.32, MIN(baseScale, 1.0));

        CGFloat desiredScale = MAX(0.20, baseScale * userScale);
        CGFloat lw = round(targetFrame.size.width / desiredScale);
        CGFloat lh = round(targetFrame.size.height / desiredScale);

        // Floor for high zoom (125%-150%) so iOS UI layouts never squash/break
        if (lw < 280.0) {
            lw = 280.0;
            desiredScale = targetFrame.size.width / lw;
            lh = round(targetFrame.size.height / MAX(desiredScale, 0.05));
        }
        if (lh < 260.0) {
            lh = 260.0;
            desiredScale = targetFrame.size.height / lh;
            lw = round(targetFrame.size.width / MAX(desiredScale, 0.05));
        }

        // Upper ceiling for zoomed-out (50%-75%) so @3x Metal render buffers stay safe on 4GB RAM
        CGFloat maxLogicalH = prefs.gpu3xThermalCapEnabled ? 820.0 : 1050.0;
        if (lw > maxSafeW) {
            lw = maxSafeW;
            desiredScale = targetFrame.size.width / lw;
            lh = round(targetFrame.size.height / MAX(desiredScale, 0.05));
        }
        if (lh > maxLogicalH) {
            lh = maxLogicalH;
            desiredScale = targetFrame.size.height / lh;
            lw = MAX(280.0, MIN(maxSafeW, round(targetFrame.size.width / MAX(desiredScale, 0.05))));
        }

        effScale = MIN(targetFrame.size.width / MAX(lw, 1.0), targetFrame.size.height / MAX(lh, 1.0));
        logicalSize = CGSizeMake(lw, lh);
    } else {
        // Aspect-Scale Fallback for fixed-layout apps
        CGFloat userScale = MIN(MAX([prefs effectiveContentScaleForBundleID:self.bundleIdentifier] * self.zoomScale, 0.50), 1.50);
        logicalSize = UIInterfaceOrientationIsLandscape(orientation)
            ? CGSizeMake(MAX(phoneSize.width, phoneSize.height), MIN(phoneSize.width, phoneSize.height))
            : CGSizeMake(MIN(phoneSize.width, phoneSize.height), MAX(phoneSize.width, phoneSize.height));
        effScale = MIN(targetFrame.size.width / logicalSize.width, targetFrame.size.height / logicalSize.height) * userScale;
    }

    self.lastLogicalFrame = CGRectMake(0, 0, logicalSize.width, logicalSize.height);

    [self mutateScene:self.scene logicalSize:logicalSize orientation:applyOrient foreground:YES];

    self.hostedView.transform = CGAffineTransformIdentity;
    self.hostedView.bounds = self.lastLogicalFrame;
    self.hostedView.center = CGPointMake(targetFrame.size.width / 2.0, targetFrame.size.height / 2.0);
    self.hostedView.transform = CGAffineTransformMakeScale(effScale, effScale);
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

    [self.hostedView removeFromSuperview];
    self.hostedView = nil;

    if (self.scenePresenter) {
        CPSSafeInvokeVoid(self.scenePresenter, @"deactivate");
        CPSSafeInvokeVoid(self.scenePresenter, @"invalidate");
        self.scenePresenter = nil;
    }

    if (self.scene) {
        CGRect restoreFrame = self.hasSavedOriginalFrame ? self.originalSceneFrame : [UIScreen mainScreen].bounds;
        BOOL keepFG = !sendToBackgroundIfNotFrontmost;
        if (sendToBackgroundIfNotFrontmost) {
            id front = CPSSafeInvoke([UIApplication sharedApplication], @"_accessibilityFrontMostApplication");
            NSString *frontBid = CPSSafeInvoke(front, @"bundleIdentifier");
            if ([frontBid isEqualToString:self.bundleIdentifier]) {
                keepFG = YES;
            }
        }
        [self mutateScene:self.scene logicalSize:restoreFrame.size orientation:UIInterfaceOrientationPortrait foreground:keepFG];
    }

    self.scene = nil;
    if ([self.delegate respondsToSelector:@selector(sceneHostDidInvalidate:)]) {
        [self.delegate sceneHostDidInvalidate:self];
    }
}

@end
