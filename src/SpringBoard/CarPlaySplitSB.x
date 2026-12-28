#import "CPSCommon.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSRuntimeInspector.h"
#import "CPSSplitManager.h"

static NSString *CPSBundleIDFromScene(id scene) {
    if (!scene) return nil;
    id proc = CPSSafeInvoke(scene, @"clientProcess");
    NSString *bid = CPSSafeInvoke(proc, @"bundleIdentifier");
    if (bid.length) return bid;
    id client = CPSSafeInvoke(scene, @"client");
    id cproc = CPSSafeInvoke(client, @"process");
    return CPSSafeInvoke(cproc, @"bundleIdentifier");
}

%group SPRINGBOARD_HOOKS

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [CPSRuntimeInspector registerDarwinProbeListener];
    [[CPSSplitManager sharedInstance] startObservingSystemEvents];
    // Auto-generate an initial read-only iOS 26 runtime probe 4s after respring so user can view/copy it anytime
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [CPSRuntimeInspector runProbeForCurrentProcessAndSave];
    });
}

%end

// Keep all CarPlaySplit-hosted apps awake when the iPhone 11 / 11 Pro Max locks (verified against iOS 26.0.1 probe)
%hook SBMainDisplaySceneManager

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventUnderLockForScene:(id)scene {
    if ([CPSPreferences sharedInstance].enabled &&
        ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
         [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)])) {
        return YES;
    }
    return %orig;
}

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventSuspendUnderLockForScene:(id)scene {
    if ([CPSPreferences sharedInstance].enabled &&
        ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
         [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)])) {
        return YES;
    }
    return %orig;
}

- (BOOL)suspendedUnderLockManager:(id)manager shouldPreventSuspendUnderLockForScene:(id)scene settings:(id)settings {
    if ([CPSPreferences sharedInstance].enabled &&
        ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
         [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)])) {
        return YES;
    }
    return %orig;
}

%end

%hook SBSuspendedUnderLockManager

- (BOOL)_shouldBeBackgroundUnderLockForScene:(id)scene withSettings:(id)settings {
    BOOL shouldBg = %orig;
    if (shouldBg && [CPSPreferences sharedInstance].enabled) {
        if ([[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene] ||
            [[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:CPSBundleIDFromScene(scene)]) {
            return NO;
        }
    }
    return shouldBg;
}

- (void)interceptUpdateForScene:(id)scene withNewSettings:(id)newSettings {
    %orig;
    if ([CPSPreferences sharedInstance].enabled && newSettings &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:scene]) {
        [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:scene mutableSettings:newSettings];
    }
}

%end

%hook FBScene

- (void)performUpdate:(id)updater {
    if ([CPSPreferences sharedInstance].enabled && updater &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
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
        return;
    }
    %orig;
}

- (void)performUpdate:(id)updater withCompletion:(id)completion {
    if ([CPSPreferences sharedInstance].enabled && updater &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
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
        return;
    }
    %orig;
}

- (void)updateSettings:(id)settings withTransitionContext:(id)context {
    if ([CPSPreferences sharedInstance].enabled && settings &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        id mut = nil;
        @try {
            mut = [settings mutableCopy];
            if (mut) {
                [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:self mutableSettings:mut];
            }
        } @catch (__unused NSException *e) { mut = nil; }
        if (mut) {
            %orig(mut, context);
            return;
        }
    }
    %orig;
}

- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion {
    if ([CPSPreferences sharedInstance].enabled && settings &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        id mut = nil;
        @try {
            mut = [settings mutableCopy];
            if (mut) {
                [[CPSSplitManager sharedInstance] applyProtectedOverrideIfNeededForScene:self mutableSettings:mut];
            }
        } @catch (__unused NSException *e) { mut = nil; }
        if (mut) {
            %orig(mut, context, completion);
            return;
        }
    }
    %orig;
}

- (void)updateSettings:(id)updater {
    if ([CPSPreferences sharedInstance].enabled && updater &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
        Class blkCls = NSClassFromString(@"NSBlock");
        if (blkCls && [updater isKindOfClass:blkCls]) {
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
            return;
        }
    }
    %orig;
}

- (void)updateSettingsWithBlock:(id)updater {
    if ([CPSPreferences sharedInstance].enabled && updater &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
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
        return;
    }
    %orig;
}

- (void)updateUISettingsWithBlock:(id)updater {
    if ([CPSPreferences sharedInstance].enabled && updater &&
        [[CPSSplitManager sharedInstance] isSceneActivelyHosted:self]) {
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
        return;
    }
    %orig;
}

%end

// Clean dark OLED-friendly placeholder on iPhone main screen with 1-tap "Đưa về iPhone" button
%hook SBDeviceApplicationSceneView

- (void)layoutSubviews {
    %orig;
    id sceneHandle = CPSSafeInvoke(self, @"sceneHandle");
    id app = CPSSafeInvoke(sceneHandle, @"application");
    NSString *bid = CPSSafeInvoke(app, @"bundleIdentifier");

    static const NSInteger kPlaceholderTag = 0xCA7519;
    UIView *existing = [(UIView *)self viewWithTag:kPlaceholderTag];

    if ([[CPSSplitManager sharedInstance] isBundleIDHostedOnCarPlay:bid]) {
        if (!existing) {
            UIView *overlay = [[UIView alloc] initWithFrame:[(UIView *)self bounds]];
            overlay.tag = kPlaceholderTag;
            overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            overlay.backgroundColor = [UIColor blackColor]; // True OLED black (0 mW)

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
}

%new
- (void)cps_returnAppToPhone:(UIButton *)sender {
    NSString *bid = sender.accessibilityIdentifier;
    if (bid.length) {
        [[CPSSplitManager sharedInstance] releaseBundleIDBackToPhone:bid];
        [(UIView *)self setNeedsLayout];
    }
}

%end

%end // SPRINGBOARD_HOOKS

%ctor {
    if ([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) {
        %init(SPRINGBOARD_HOOKS);
    }
}
