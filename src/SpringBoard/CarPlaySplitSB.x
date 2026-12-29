#import "CPSCommon.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"
#import "CPSSplitManager.h"

#define kCPSBootGuardPath ROOT_PATH_NS(@"/var/mobile/Library/Preferences/com.carplaysplit.bootguard.plist")

static BOOL gCPSSafeGuardPaused = NO;
static __thread BOOL tInFBSceneHook = NO;

static BOOL CPSCheckAndArmBootGuard(void) {
    @try {
        NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
        NSDictionary *prev = [NSDictionary dictionaryWithContentsOfFile:kCPSBootGuardPath];
        NSInteger strikes = 0;
        if ([prev isKindOfClass:[NSDictionary class]]) {
            NSTimeInterval lastTS = [prev[@"ts"] doubleValue];
            BOOL clean = [prev[@"clean"] boolValue];
            NSInteger prevStrikes = [prev[@"strikes"] integerValue];
            if (!clean && (now - lastTS) >= 0.0 && (now - lastTS) < 40.0) {
                strikes = prevStrikes + 1;
            }
        }

        if (strikes >= 2) {
            gCPSSafeGuardPaused = YES;
            NSDictionary *reset = @{@"ts": @(now), @"clean": @YES, @"strikes": @0};
            [reset writeToFile:kCPSBootGuardPath atomically:YES];
            CPSLog(@"SAFEGUARD", @"Detected %ld rapid SpringBoard restarts — pausing CarPlaySplit overlay for this boot to prevent Safe Mode loop", (long)strikes);
            return NO;
        }

        NSDictionary *armed = @{@"ts": @(now), @"clean": @NO, @"strikes": @(strikes)};
        [armed writeToFile:kCPSBootGuardPath atomically:YES];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSDictionary *ok = @{@"ts": @([[NSDate date] timeIntervalSince1970]), @"clean": @YES, @"strikes": @0};
            [ok writeToFile:kCPSBootGuardPath atomically:YES];
        });
    } @catch (__unused NSException *e) {}
    return YES;
}

static NSString *CPSBundleIDFromScene(id scene) {
    if (!scene) return nil;
    @try {
        id proc = CPSSafeInvoke(scene, @"clientProcess");
        NSString *bid = CPSSafeInvoke(proc, @"bundleIdentifier");
        if (bid.length) return bid;
        id client = CPSSafeInvoke(scene, @"client");
        id cproc = CPSSafeInvoke(client, @"process");
        return CPSSafeInvoke(cproc, @"bundleIdentifier");
    } @catch (__unused NSException *e) {
        return nil;
    }
}

%group SPRINGBOARD_HOOKS

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    @try {
        [CPSRuntimeInspector registerDarwinProbeListener];
        if (!CPSCheckAndArmBootGuard()) {
            return;
        }
        [[CPSSplitManager sharedInstance] startObservingSystemEvents];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [CPSRuntimeInspector runProbeForCurrentProcessAndSave];
        });
    } @catch (NSException *e) {
        CPSLog(@"SAFEGUARD", @"SpringBoard launch exception caught safely: %@", e.reason);
    }
}

%end

// Keep all CarPlaySplit-hosted apps awake when the iPhone 11 / 11 Pro Max locks (verified against iOS 26.0.1 probe)
%hook SBMainDisplaySceneManager

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventUnderLockForScene:(id)scene {
    if (!gCPSSafeGuardPaused && scene && [CPSPreferences sharedInstance].enabled) {
        @try {
            if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
                [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)]) {
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return %orig;
}

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventSuspendUnderLockForScene:(id)scene {
    if (!gCPSSafeGuardPaused && scene && [CPSPreferences sharedInstance].enabled) {
        @try {
            if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
                [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)]) {
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return %orig;
}

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventSuspendUnderLockForScene:(id)scene settings:(id)settings {
    if (!gCPSSafeGuardPaused && scene && [CPSPreferences sharedInstance].enabled) {
        @try {
            if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
                [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)]) {
                return YES;
            }
        } @catch (__unused NSException *e) {}
    }
    return %orig;
}

%end

%hook SBSuspendedUnderLockManager

- (BOOL)_shouldBeBackgroundUnderLockForScene:(id)scene withSettings:(id)settings {
    BOOL shouldBg = %orig;
    if (shouldBg && !gCPSSafeGuardPaused && scene && [CPSPreferences sharedInstance].enabled) {
        @try {
            if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
                [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)]) {
                return NO;
            }
        } @catch (__unused NSException *e) {}
    }
    return shouldBg;
}

- (void)interceptUpdateForScene:(id)scene withNewSettings:(id)newSettings {
    %orig;
    if (!gCPSSafeGuardPaused && scene && newSettings && [CPSPreferences sharedInstance].enabled) {
        @try {
            if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene]) {
                [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:scene mutableSettings:newSettings];
            }
        } @catch (__unused NSException *e) {}
    }
}

%end

// Safe, re-entrancy-guarded FBScene hooks (do NOT hook ambiguous 1-arg updateSettings: on iOS 26)
%hook FBScene

- (void)performUpdate:(id)updater {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && updater && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        tInFBSceneHook = YES;
        void (^origBlock)(id, id) = updater;
        __weak id weakSelf = self;
        void (^wrapped)(id, id) = ^(id mutSettings, id transCtx) {
            if (origBlock) origBlock(mutSettings, transCtx);
            @try {
                id strongSelf = weakSelf;
                if (strongSelf && mutSettings) {
                    [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:strongSelf mutableSettings:mutSettings];
                }
            } @catch (__unused NSException *e) {}
        };
        %orig(wrapped);
        tInFBSceneHook = NO;
        return;
    }
    %orig;
}

- (void)performUpdate:(id)updater withCompletion:(id)completion {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && updater && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        tInFBSceneHook = YES;
        void (^origBlock)(id, id) = updater;
        __weak id weakSelf = self;
        void (^wrapped)(id, id) = ^(id mutSettings, id transCtx) {
            if (origBlock) origBlock(mutSettings, transCtx);
            @try {
                id strongSelf = weakSelf;
                if (strongSelf && mutSettings) {
                    [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:strongSelf mutableSettings:mutSettings];
                }
            } @catch (__unused NSException *e) {}
        };
        %orig(wrapped, completion);
        tInFBSceneHook = NO;
        return;
    }
    %orig;
}

- (void)updateSettings:(id)settings withTransitionContext:(id)context {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && settings && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        id mut = nil;
        @try {
            mut = [settings mutableCopy];
            if (mut) {
                [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:self mutableSettings:mut];
            }
        } @catch (__unused NSException *e) { mut = nil; }
        if (mut) {
            tInFBSceneHook = YES;
            %orig(mut, context);
            tInFBSceneHook = NO;
            return;
        }
    }
    %orig;
}

- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && settings && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        id mut = nil;
        @try {
            mut = [settings mutableCopy];
            if (mut) {
                [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:self mutableSettings:mut];
            }
        } @catch (__unused NSException *e) { mut = nil; }
        if (mut) {
            tInFBSceneHook = YES;
            %orig(mut, context, completion);
            tInFBSceneHook = NO;
            return;
        }
    }
    %orig;
}

- (void)updateSettingsWithBlock:(id)updater {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && updater && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        tInFBSceneHook = YES;
        void (^origBlock)(id) = updater;
        __weak id weakSelf = self;
        void (^wrapped)(id) = ^(id mutSettings) {
            if (origBlock) origBlock(mutSettings);
            @try {
                id strongSelf = weakSelf;
                if (strongSelf && mutSettings) {
                    [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:strongSelf mutableSettings:mutSettings];
                }
            } @catch (__unused NSException *e) {}
        };
        %orig(wrapped);
        tInFBSceneHook = NO;
        return;
    }
    %orig;
}

- (void)updateUISettingsWithBlock:(id)updater {
    if (!gCPSSafeGuardPaused && !tInFBSceneHook && updater && [CPSPreferences sharedInstance].enabled &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        tInFBSceneHook = YES;
        void (^origBlock)(id) = updater;
        __weak id weakSelf = self;
        void (^wrapped)(id) = ^(id mutSettings) {
            if (origBlock) origBlock(mutSettings);
            @try {
                id strongSelf = weakSelf;
                if (strongSelf && mutSettings) {
                    [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:strongSelf mutableSettings:mutSettings];
                }
            } @catch (__unused NSException *e) {}
        };
        %orig(wrapped);
        tInFBSceneHook = NO;
        return;
    }
    %orig;
}

%end

// Clean dark OLED-friendly placeholder on iPhone main screen with 1-tap "Đưa về iPhone" button
%hook SBDeviceApplicationSceneView

- (void)layoutSubviews {
    %orig;
    if (gCPSSafeGuardPaused) return;
    @try {
        id sceneHandle = CPSSafeInvoke(self, @"sceneHandle");
        id app = CPSSafeInvoke(sceneHandle, @"application");
        NSString *bid = CPSSafeInvoke(app, @"bundleIdentifier");

        static const NSInteger kPlaceholderTag = 0xCA7519;
        UIView *existing = [(UIView *)self viewWithTag:kPlaceholderTag];

        if (bid.length && [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:bid]) {
            if (!existing) {
                UIView *overlay = [[UIView alloc] initWithFrame:[(UIView *)self bounds]];
                overlay.tag = kPlaceholderTag;
                overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                overlay.backgroundColor = [UIColor blackColor];

                UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(24, 0, overlay.bounds.size.width - 48, 70)];
                lbl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
                lbl.center = CGPointMake(overlay.bounds.size.width / 2.0, overlay.bounds.size.height / 2.0 - 24.0);
                lbl.textAlignment = NSTextAlignmentCenter;
                lbl.numberOfLines = 2;
                lbl.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
                lbl.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
                lbl.text = @"Đang chiếu trên CarPlaySplit";
                [overlay addSubview:lbl];

                UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
                btn.frame = CGRectMake((overlay.bounds.size.width - 200.0) / 2.0, CGRectGetMaxY(lbl.frame) + 12.0, 200.0, 42.0);
                btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                       UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
                btn.backgroundColor = [UIColor colorWithRed:0.12 green:0.55 blue:0.95 alpha:1.0];
                btn.layer.cornerRadius = 11.0;
                [btn setTitle:@"Đưa về màn hình iPhone" forState:UIControlStateNormal];
                [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
                btn.accessibilityIdentifier = bid;
                [btn addTarget:self action:@selector(cps_returnAppToPhone:) forControlEvents:UIControlEventTouchUpInside];
                [overlay addSubview:btn];

                [(UIView *)self addSubview:overlay];
            } else {
                CGRect targetB = [(UIView *)self bounds];
                if (!CGRectEqualToRect(existing.frame, targetB)) {
                    existing.frame = targetB;
                }
                if ([(UIView *)self subviews].lastObject != existing) {
                    [(UIView *)self bringSubviewToFront:existing];
                }
            }
        } else if (existing) {
            [existing removeFromSuperview];
        }
    } @catch (__unused NSException *e) {}
}

%new
- (void)cps_returnAppToPhone:(UIButton *)sender {
    @try {
        NSString *bid = sender.accessibilityIdentifier;
        if (bid.length) {
            [[CPSSplitManager sharedInstance] releaseBundleIDBackToPhone:bid];
            [(UIView *)self setNeedsLayout];
        }
    } @catch (__unused NSException *e) {}
}

%end

%end // SPRINGBOARD_HOOKS

%ctor {
    if ([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
        %init(SPRINGBOARD_HOOKS);
    }
}
