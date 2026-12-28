#import "CPSSplitRootWindow.h"
#import "CPSDisplayHelper.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#include <math.h>

static const CGFloat kCPSDividerWidth = 14.0;
static const CGFloat kCPSDefaultDockW = 48.0;

// Dynamic subclass of UIRootSceneWindow (never assigns rootViewController or mutates window.frame)
static BOOL CPSRootWindowCanShowWhileLocked(__unused id self, __unused SEL _cmd) {
    return YES;
}

static UIView *CPSRootWindowHitTest(UIWindow *self, SEL _cmd, CGPoint point, UIEvent *event) {
    struct objc_super sup = {
        .receiver = self,
        .super_class = class_getSuperclass(object_getClass(self))
    };
    UIView *hit = ((UIView *(*)(struct objc_super *, SEL, CGPoint, UIEvent *))objc_msgSendSuper)(&sup, _cmd, point, event);
    return (hit == self) ? nil : hit;
}

static Class CPSEnsureCarPlayRootSceneWindowClass(void) {
    static Class sWinCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class base = NSClassFromString(@"UIRootSceneWindow") ?: [UIWindow class];
        Class sub = objc_allocateClassPair(base, "CPSCarPlayRootSceneWindow", 0);
        if (sub) {
            class_addMethod(sub, NSSelectorFromString(@"_canShowWhileLocked"), (IMP)CPSRootWindowCanShowWhileLocked, "B@:");
            class_addMethod(sub, @selector(hitTest:withEvent:), (IMP)CPSRootWindowHitTest, "@@:{CGPoint=dd}@");
            objc_registerClassPair(sub);
            sWinCls = sub;
        } else {
            sWinCls = NSClassFromString(@"CPSCarPlayRootSceneWindow") ?: base;
        }
    });
    return sWinCls;
}

@interface CPSPassthroughCanvas : UIView
@property (nonatomic, copy) BOOL (^shouldInterceptPoint)(CGPoint pt);
@property (nonatomic, assign) BOOL fullScreenOpaque;
@end

@implementation CPSPassthroughCanvas
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.shouldInterceptPoint && !self.shouldInterceptPoint(point)) return nil;
    UIView *hit = [super hitTest:point withEvent:event];
    if (self.fullScreenOpaque) return hit ?: self;
    return (hit == self) ? nil : hit;
}
@end

@interface CPSDebugRootVC : UIViewController
@property (nonatomic, copy) void (^onLayout)(void);
@end

@implementation CPSDebugRootVC
- (BOOL)_canShowWhileLocked { return YES; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.onLayout) self.onLayout();
}
@end

@interface CPSDebugWindow : UIWindow
@property (nonatomic, copy) BOOL (^shouldInterceptPoint)(CGPoint pt);
@property (nonatomic, assign) BOOL fullScreenOpaque;
@end

@implementation CPSDebugWindow
- (BOOL)_canShowWhileLocked { return YES; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.fullScreenOpaque) {
        return [super hitTest:point withEvent:event] ?: self;
    }
    if (self.shouldInterceptPoint && !self.shouldInterceptPoint(point)) return nil;
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) return nil;
    return hit;
}
@end

@interface CPSSplitRootWindow ()
@property (nonatomic, strong, readwrite) UIWindow *nativeWindow;
@property (nonatomic, assign, readwrite) BOOL isDebugMainScreen;
@property (nonatomic, strong, readwrite) CPSPaneController *leftPane;
@property (nonatomic, strong, readwrite) CPSPaneController *rightPane;
@property (nonatomic, strong, readwrite) CPSCinemaControlBarView *cinemaBar;
@property (nonatomic, strong, readwrite) CPSOnCarKeyboardView *keyboardView;
@property (nonatomic, strong, readwrite) CPSCustomDockView *dockView;
@property (nonatomic, strong, readwrite) CPSTrafficHUDView *trafficHUDView;

@property (nonatomic, strong) CPSPassthroughCanvas *canvasView;
@property (nonatomic, strong) UIView *dividerView;
@property (nonatomic, strong) UIView *dividerGrip;
@property (nonatomic, strong) UIButton *floatingPill;
@property (nonatomic, strong) UIButton *debugCloseButton;
@property (nonatomic, strong) CPSAppPickerView *appPickerView;
@property (nonatomic, assign) BOOL pickerVisible;
@property (nonatomic, assign) BOOL keyboardVisible;
@property (nonatomic, copy) NSString *keyboardTargetName;
@end

@implementation CPSSplitRootWindow

- (instancetype)initWithDisplayConfiguration:(id)displayConfiguration
                           debugOnMainScreen:(BOOL)debugOnMainScreen {
    self = [super init];
    if (self) {
        _isDebugMainScreen = debugOnMainScreen;
        _layoutMode = debugOnMainScreen ? CPSLayoutModeDualSplit : CPSLayoutModeOff;
        _splitRatio = 0.50;
        _cinemaZoomMode = CPSCinemaZoomFit100;

        [self createNativeWindowWithDisplayConfig:displayConfiguration];

        CGRect b = self.nativeWindow.bounds;
        _carFullBounds = b;
        if (debugOnMainScreen) {
            _carContentFrame = b;
        } else {
            _carContentFrame = CGRectMake(kCPSDefaultDockW, 0, MAX(120.0, b.size.width - kCPSDefaultDockW), b.size.height);
        }

        [self setupSubViews];
        if (debugOnMainScreen) {
            [self syncDebugLandscapeCanvasLayout];
        }
        [self relayoutAnimated:NO];
    }
    return self;
}

- (void)createNativeWindowWithDisplayConfig:(id)displayConfiguration {
    if (self.isDebugMainScreen) {
        CGRect f = [CPSDisplayHelper debugSimulatedCarPlayFrameOnMainScreen];
        UIWindowScene *mainWS = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]] && ((UIWindowScene *)sc).screen == [UIScreen mainScreen]) {
                mainWS = (UIWindowScene *)sc;
                break;
            }
        }
        CPSDebugWindow *win = mainWS
            ? [[CPSDebugWindow alloc] initWithWindowScene:mainWS]
            : [[CPSDebugWindow alloc] initWithFrame:f];
        win.frame = f;
        win.windowLevel = UIWindowLevelAlert + 50.0;
        win.backgroundColor = [UIColor blackColor];
        win.layer.cornerRadius = 0.0;
        win.layer.borderWidth = 0.0;
        win.clipsToBounds = YES;
        win.fullScreenOpaque = YES;

        __weak typeof(self) weakSelf = self;
        CPSDebugRootVC *rvc = [[CPSDebugRootVC alloc] init];
        rvc.view.backgroundColor = [UIColor blackColor];
        rvc.view.frame = win.bounds;
        rvc.onLayout = ^{
            [weakSelf syncDebugLandscapeCanvasLayout];
            [weakSelf relayoutAnimated:NO];
        };
        win.rootViewController = rvc;
        win.shouldInterceptPoint = ^BOOL(__unused CGPoint pt) { return YES; };
        self.nativeWindow = win;
        CPSLog(@"WINDOW", @"Created FULL-SCREEN LANDSCAPE CarPlay Simulator window %@ (windowScene=%@)",
               NSStringFromCGRect(f), mainWS ? @"YES" : @"NO");
        return;
    }

    Class rootWinCls = CPSEnsureCarPlayRootSceneWindowClass();
    if (rootWinCls && displayConfiguration) {
        id allocWin = [rootWinCls alloc];
        SEL initSel = NSSelectorFromString(@"initWithDisplayConfiguration:");
        if ([allocWin respondsToSelector:initSel]) {
            self.nativeWindow = ((UIWindow *(*)(id, SEL, id))objc_msgSend)(allocWin, initSel, displayConfiguration);
        }
    }

    if (!self.nativeWindow) {
        UIScreen *carScreen = [CPSDisplayHelper carPlayUIScreen];
        CGRect bounds = carScreen ? carScreen.bounds : [CPSDisplayHelper carPlayDisplayBounds];
        CPSDebugWindow *win = [[CPSDebugWindow alloc] initWithFrame:bounds];
        if (carScreen && [win respondsToSelector:@selector(setScreen:)]) {
            [win setScreen:carScreen];
        }
        __weak typeof(self) weakSelf = self;
        win.shouldInterceptPoint = ^BOOL(CGPoint pt) { return [weakSelf shouldInterceptPoint:pt]; };
        self.nativeWindow = win;
    }

    self.nativeWindow.backgroundColor = [UIColor clearColor];
    self.nativeWindow.opaque = NO;
    self.nativeWindow.windowLevel = UIWindowLevelStatusBar + 50.0;
    CPSLog(@"WINDOW", @"Created CarPlay window %@ bounds=%@",
           NSStringFromClass([self.nativeWindow class]), NSStringFromCGRect(self.nativeWindow.bounds));
}

- (void)setupSubViews {
    __weak typeof(self) weakSelf = self;

    UIView *hostView = (self.isDebugMainScreen && self.nativeWindow.rootViewController)
        ? self.nativeWindow.rootViewController.view : self.nativeWindow;
    _canvasView = [[CPSPassthroughCanvas alloc] initWithFrame:hostView.bounds];
    _canvasView.autoresizingMask = self.isDebugMainScreen
        ? UIViewAutoresizingNone
        : (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight);
    _canvasView.backgroundColor = self.isDebugMainScreen ? [UIColor blackColor] : [UIColor clearColor];
    _canvasView.opaque = self.isDebugMainScreen;
    _canvasView.fullScreenOpaque = self.isDebugMainScreen;
    _canvasView.shouldInterceptPoint = ^BOOL(CGPoint pt) { return [weakSelf shouldInterceptPoint:pt]; };
    [hostView addSubview:_canvasView];

    _leftPane = [[CPSPaneController alloc] initWithSide:CPSPaneSideLeft];
    _rightPane = [[CPSPaneController alloc] initWithSide:CPSPaneSideRight];
    [_canvasView addSubview:_leftPane.view];
    [_canvasView addSubview:_rightPane.view];

    // Divider
    _dividerView = [[UIView alloc] initWithFrame:CGRectZero];
    _dividerView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.86];
    _dividerGrip = [[UIView alloc] initWithFrame:CGRectMake(5.0, 0, 4.0, 44.0)];
    _dividerGrip.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.70];
    _dividerGrip.layer.cornerRadius = 2.0;
    [_dividerView addSubview:_dividerGrip];

    UIPanGestureRecognizer *divPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerPan:)];
    [_dividerView addGestureRecognizer:divPan];
    UITapGestureRecognizer *divDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerDoubleTap:)];
    divDoubleTap.numberOfTapsRequired = 2;
    [_dividerView addGestureRecognizer:divDoubleTap];
    [_canvasView addSubview:_dividerView];

    // Cinema Control Bar (visible only during 1-Screen Full-Screen Cinema mode)
    _cinemaBar = [[CPSCinemaControlBarView alloc] initWithFrame:_canvasView.bounds];
    _cinemaBar.hidden = YES;
    _cinemaBar.onExitFullscreen = ^{ [weakSelf setCinemaFullscreen:NO animated:YES]; };
    _cinemaBar.onOpenSplit = ^{
        [weakSelf setCinemaFullscreen:NO animated:NO];
        [weakSelf presentAppPickerForTarget:CPSPickerTargetRight];
    };
    _cinemaBar.onCycleZoom = ^{ [weakSelf cycleCinemaZoomMode]; };
    _cinemaBar.onMediaCommand = ^(NSString *cmd) {
        if ([weakSelf.delegate respondsToSelector:@selector(splitRootWindow:didRequestMediaCommand:)]) {
            [weakSelf.delegate splitRootWindow:weakSelf didRequestMediaCommand:cmd];
        }
    };
    [_canvasView addSubview:_cinemaBar];

    // On-Car Touch Keyboard
    _keyboardView = [[CPSOnCarKeyboardView alloc] initWithFrame:CGRectZero];
    _keyboardView.hidden = YES;
    _keyboardView.onInsertText = ^(NSString *txt) {
        NSString *bid = weakSelf.keyboardView.targetBundleID;
        if (bid.length && [weakSelf.delegate respondsToSelector:@selector(splitRootWindow:didSendKeyboardCommand:toBundleID:)]) {
            [weakSelf.delegate splitRootWindow:weakSelf didSendKeyboardCommand:[NSString stringWithFormat:@"KB_INS|%@", txt] toBundleID:bid];
        }
    };
    _keyboardView.onBackspace = ^{
        NSString *bid = weakSelf.keyboardView.targetBundleID;
        if (bid.length && [weakSelf.delegate respondsToSelector:@selector(splitRootWindow:didSendKeyboardCommand:toBundleID:)]) {
            [weakSelf.delegate splitRootWindow:weakSelf didSendKeyboardCommand:@"KB_BS" toBundleID:bid];
        }
    };
    _keyboardView.onClear = ^{
        NSString *bid = weakSelf.keyboardView.targetBundleID;
        if (bid.length && [weakSelf.delegate respondsToSelector:@selector(splitRootWindow:didSendKeyboardCommand:toBundleID:)]) {
            [weakSelf.delegate splitRootWindow:weakSelf didSendKeyboardCommand:@"KB_CLEAR" toBundleID:bid];
        }
    };
    _keyboardView.onReturnKey = ^{
        NSString *bid = weakSelf.keyboardView.targetBundleID;
        if (bid.length && [weakSelf.delegate respondsToSelector:@selector(splitRootWindow:didSendKeyboardCommand:toBundleID:)]) {
            [weakSelf.delegate splitRootWindow:weakSelf didSendKeyboardCommand:@"KB_RET" toBundleID:bid];
        }
        [weakSelf hideKeyboard];
    };
    _keyboardView.onDismiss = ^{ [weakSelf hideKeyboard]; };
    [_canvasView addSubview:_keyboardView];

    // App Picker Overlay
    _appPickerView = [[CPSAppPickerView alloc] initWithFrame:CGRectZero];
    _appPickerView.delegate = self;
    _appPickerView.hidden = YES;
    _appPickerView.alpha = 0.0;
    [_canvasView addSubview:_appPickerView];

    // Customizable 4-Position Dock (Default: Left vertical)
    _dockView = [[CPSCustomDockView alloc] initWithFrame:CGRectZero];
    _dockView.delegate = self;
    [_canvasView addSubview:_dockView];

    // Glass-Pill Traffic Alert HUD (Visible on both CarPlay Home & Split screens)
    _trafficHUDView = [[CPSTrafficHUDView alloc] initWithFrame:CGRectZero];
    _trafficHUDView.delegate = self;
    [_canvasView addSubview:_trafficHUDView];

    // Floating Pill Trigger (used as fallback when Custom Dock is disabled)
    _floatingPill = [UIButton buttonWithType:UIButtonTypeSystem];
    _floatingPill.backgroundColor = [UIColor colorWithRed:0.06 green:0.12 blue:0.18 alpha:0.90];
    _floatingPill.layer.cornerRadius = 16.0;
    _floatingPill.layer.borderWidth = 1.0;
    _floatingPill.layer.borderColor = [UIColor colorWithRed:0.16 green:0.80 blue:0.56 alpha:0.75].CGColor;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightBold];
    [_floatingPill setImage:[UIImage systemImageNamed:@"rectangle.split.2x1.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    _floatingPill.tintColor = [UIColor whiteColor];
    [_floatingPill addTarget:self action:@selector(handlePillTap) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pillPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePillPan:)];
    [_floatingPill addGestureRecognizer:pillPan];
    CGRect b = _canvasView.bounds;
    _floatingPill.frame = CGRectMake(MAX(8.0, (b.size.width - 38.0) / 2.0), MAX(8.0, b.size.height - 40.0), 38.0, 32.0);
    [_canvasView addSubview:_floatingPill];

    // Dedicated Close Simulator button pinned at top-right corner (ONLY in Full-Screen Landscape Simulator)
    if (self.isDebugMainScreen) {
        _debugCloseButton = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *closeCfg = [UIImageSymbolConfiguration configurationWithPointSize:13.5 weight:UIImageSymbolWeightHeavy];
        [_debugCloseButton setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:closeCfg] forState:UIControlStateNormal];
        _debugCloseButton.tintColor = [UIColor whiteColor];
        _debugCloseButton.backgroundColor = [UIColor colorWithRed:0.86 green:0.16 blue:0.14 alpha:0.92];
        _debugCloseButton.layer.borderWidth = 1.2;
        _debugCloseButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.46 blue:0.42 alpha:0.82].CGColor;
        _debugCloseButton.clipsToBounds = YES;
        [_debugCloseButton addTarget:self action:@selector(handleDebugCloseTap) forControlEvents:UIControlEventTouchUpInside];
        [_canvasView addSubview:_debugCloseButton];
    }

    [self reloadDockAndHUDFromPreferences];
}

- (void)syncDebugLandscapeCanvasLayout {
    if (!self.isDebugMainScreen || !self.nativeWindow || !self.canvasView) return;
    UIView *hostView = self.nativeWindow.rootViewController.view ?: self.nativeWindow;
    CGRect hb = hostView.bounds;
    if (hb.size.width < 50.0 || hb.size.height < 50.0) return;

    BOOL hostIsPortrait = (hb.size.height > hb.size.width);
    CGFloat landW = MAX(hb.size.width, hb.size.height);
    CGFloat landH = MIN(hb.size.width, hb.size.height);

    self.canvasView.bounds = CGRectMake(0, 0, landW, landH);
    self.canvasView.center = CGPointMake(hb.size.width * 0.5, hb.size.height * 0.5);
    self.canvasView.transform = hostIsPortrait
        ? CGAffineTransformMakeRotation(M_PI_2)
        : CGAffineTransformIdentity;

    // Symmetric notch / OLED rounded-corner safe area in landscape (full-screen black canvas behind it)
    CGFloat safeX = (landW >= 760.0) ? 26.0 : 8.0;
    CGFloat safeY = (landH >= 360.0) ? 8.0 : 4.0;
    self.carFullBounds = CGRectMake(safeX, safeY, MAX(200.0, landW - safeX * 2.0), MAX(160.0, landH - safeY * 2.0));
    self.carContentFrame = self.carFullBounds;
}

- (void)handleDebugCloseTap {
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestExitSplit:)]) {
        [self.delegate splitRootWindowDidRequestExitSplit:self];
    }
}

#pragma mark - Pass-Through Touch

- (BOOL)shouldInterceptPoint:(CGPoint)pt {
    if (self.isDebugMainScreen) return YES;
    if (self.pickerVisible) return YES;
    if (self.keyboardVisible && CGRectContainsPoint(self.keyboardView.frame, pt)) return YES;
    if (!self.dockView.hidden && CGRectContainsPoint(self.dockView.frame, pt)) return YES;
    if (!self.trafficHUDView.hidden && CGRectContainsPoint(CGRectInset(self.trafficHUDView.frame, -4.0, -4.0), pt)) return YES;
    if (!self.floatingPill.hidden && CGRectContainsPoint(CGRectInset(self.floatingPill.frame, -6.0, -6.0), pt)) return YES;
    if (self.cinemaFullscreenActive) return YES;

    switch (self.layoutMode) {
        case CPSLayoutModeOff:
            return NO;
        case CPSLayoutModeHybridLeftNative:
            return CGRectContainsPoint(self.dividerView.frame, pt) || CGRectContainsPoint(self.rightPane.view.frame, pt);
        case CPSLayoutModeSingle:
            return CGRectContainsPoint(self.leftPane.view.frame, pt);
        case CPSLayoutModeDualSplit:
            return CGRectContainsPoint(self.leftPane.view.frame, pt) ||
                   CGRectContainsPoint(self.dividerView.frame, pt) ||
                   CGRectContainsPoint(self.rightPane.view.frame, pt);
    }
    return NO;
}

#pragma mark - Metrics & Layout

- (void)updateCarPlayMetricsContentFrame:(CGRect)contentFrame
                              fullBounds:(CGRect)fullBounds
                               dockRight:(BOOL)dockRight {
    if (self.isDebugMainScreen) return;
    if (contentFrame.size.width >= 160.0 && contentFrame.size.height >= 140.0) {
        self.carContentFrame = contentFrame;
    }
    if (fullBounds.size.width >= 200.0 && fullBounds.size.height >= 160.0) {
        self.carFullBounds = fullBounds;
    }
    self.dockOnRight = dockRight;
    [self relayoutAnimated:NO];
}

- (void)reloadDockAndHUDFromPreferences {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    self.dockView.dockPosition = prefs.dockPosition;
    [self.dockView reloadPinnedAppsFromPreferences];
    [self.dockView refreshClockAndThermal];
    self.trafficHUDView.configuredSource = prefs.hudSource;
    [self relayoutAnimated:NO];
}

- (CGRect)usableRectForFullBounds:(CGRect)full dockFrameOut:(CGRect *)dockFrameOut {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    BOOL showDock = prefs.dockEnabled && !self.cinemaFullscreenActive;
    if (!showDock) {
        if (dockFrameOut) *dockFrameOut = CGRectZero;
        return CGRectIsEmpty(self.carContentFrame) ? full : self.carContentFrame;
    }

    CPSDockPosition pos = prefs.dockPosition;
    CGFloat thick = [CPSCustomDockView preferredThicknessForPosition:pos containerBounds:full];
    CGFloat pad = 2.0;
    CGRect df = CGRectZero;
    CGRect usable = full;

    switch (pos) {
        case CPSDockPositionLeft:
            df = CGRectMake(full.origin.x + pad, full.origin.y + pad, thick, MAX(40.0, full.size.height - pad * 2.0));
            usable = CGRectMake(CGRectGetMaxX(df) + pad, full.origin.y,
                                MAX(120.0, full.size.width - thick - pad * 2.0), full.size.height);
            break;
        case CPSDockPositionRight:
            df = CGRectMake(CGRectGetMaxX(full) - thick - pad, full.origin.y + pad, thick, MAX(40.0, full.size.height - pad * 2.0));
            usable = CGRectMake(full.origin.x, full.origin.y,
                                MAX(120.0, full.size.width - thick - pad * 2.0), full.size.height);
            break;
        case CPSDockPositionTop:
            df = CGRectMake(full.origin.x + pad, full.origin.y + pad, MAX(120.0, full.size.width - pad * 2.0), thick);
            usable = CGRectMake(full.origin.x, CGRectGetMaxY(df) + pad,
                                full.size.width, MAX(100.0, full.size.height - thick - pad * 2.0));
            break;
        case CPSDockPositionBottom:
            df = CGRectMake(full.origin.x + pad, CGRectGetMaxY(full) - thick - pad, MAX(120.0, full.size.width - pad * 2.0), thick);
            usable = CGRectMake(full.origin.x, full.origin.y,
                                full.size.width, MAX(100.0, full.size.height - thick - pad * 2.0));
            break;
    }

    if (dockFrameOut) *dockFrameOut = df;
    return usable;
}

- (void)relayoutAnimated:(BOOL)animated {
    void (^apply)(void) = ^{
        if (self.isDebugMainScreen) {
            [self syncDebugLandscapeCanvasLayout];
        }
        CPSPreferences *prefs = [CPSPreferences sharedInstance];
        CGRect full = CGRectIsEmpty(self.carFullBounds) ? self.canvasView.bounds : self.carFullBounds;
        CGRect dockF = CGRectZero;
        CGRect usable = [self usableRectForFullBounds:full dockFrameOut:&dockF];

        // Compute top-right Simulator Close button frame early so panes shift their Switch App button cleanly aside
        CGRect closeF = CGRectZero;
        if (self.isDebugMainScreen && self.debugCloseButton) {
            CGFloat closeSz = 30.0;
            closeF = CGRectMake(CGRectGetMaxX(full) - closeSz - 4.0, full.origin.y + 4.0, closeSz, closeSz);
            self.debugCloseButton.frame = closeF;
            self.debugCloseButton.layer.cornerRadius = closeSz * 0.5;
            self.debugCloseButton.hidden = NO;
        }
        self.leftPane.topRightButtonExtraRightInset = 0.0;
        self.rightPane.topRightButtonExtraRightInset = 0.0;

        BOOL showDock = prefs.dockEnabled && !self.cinemaFullscreenActive;
        self.dockView.hidden = !showDock;
        if (showDock) {
            self.dockView.dockPosition = prefs.dockPosition;
            self.dockView.frame = dockF;
        }

        BOOL isDual = (self.layoutMode == CPSLayoutModeDualSplit);
        self.leftPane.showCinemaFullButton = (self.layoutMode == CPSLayoutModeSingle);
        self.rightPane.showCinemaFullButton = NO;
        self.leftPane.dualSplitMode = isDual;
        self.rightPane.dualSplitMode = isDual;

        BOOL showFallbackPill = !showDock && !self.cinemaFullscreenActive;

        if (self.layoutMode == CPSLayoutModeOff) {
            self.leftPane.view.hidden = YES;
            self.rightPane.view.hidden = YES;
            self.dividerView.hidden = YES;
            self.cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;
        } else if (self.layoutMode == CPSLayoutModeSingle) {
            self.leftPane.view.hidden = NO;
            self.rightPane.view.hidden = YES;
            self.dividerView.hidden = YES;

            if (self.cinemaFullscreenActive) {
                self.floatingPill.hidden = YES;
                self.cinemaBar.hidden = NO;
                [self.leftPane setCinemaFullscreen:YES zoomMode:self.cinemaZoomMode];
                [self.leftPane updateFrame:full];
                [self.cinemaBar layoutForBounds:full];
                [self.canvasView bringSubviewToFront:self.cinemaBar];
            } else {
                self.floatingPill.hidden = !showFallbackPill;
                self.cinemaBar.hidden = YES;
                CGRect singleF = CGRectInset(usable, 2.0, 2.0);
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(singleF, CGRectInset(closeF, -6.0, -6.0))) {
                    self.leftPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [self.leftPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [self.leftPane updateFrame:singleF];
            }
        } else if (self.layoutMode == CPSLayoutModeHybridLeftNative) {
            self.cinemaFullscreenActive = NO;
            self.cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;
            self.leftPane.view.hidden = YES;
            self.rightPane.view.hidden = NO;
            self.dividerView.hidden = NO;

            CGFloat splitX = usable.origin.x + floor(usable.size.width * self.splitRatio);
            CGRect divF = CGRectMake(splitX - kCPSDividerWidth / 2.0, usable.origin.y, kCPSDividerWidth, usable.size.height);
            self.dividerView.frame = divF;
            self.dividerGrip.center = CGPointMake(divF.size.width / 2.0, divF.size.height / 2.0);

            CGFloat rightX = CGRectGetMaxX(divF);
            CGRect rightF = CGRectInset(CGRectMake(rightX, usable.origin.y, MAX(0.0, CGRectGetMaxX(usable) - rightX), usable.size.height), 2.0, 2.0);
            if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(rightF, CGRectInset(closeF, -6.0, -6.0))) {
                self.rightPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
            }
            [self.rightPane updateFrame:rightF];
        } else {
            // Dual Split
            self.cinemaFullscreenActive = NO;
            self.cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;
            self.leftPane.view.hidden = NO;
            self.rightPane.view.hidden = NO;
            self.dividerView.hidden = NO;

            CGFloat splitX = usable.origin.x + floor(usable.size.width * self.splitRatio);
            CGRect divF = CGRectMake(splitX - kCPSDividerWidth / 2.0, usable.origin.y, kCPSDividerWidth, usable.size.height);
            self.dividerView.frame = divF;
            self.dividerGrip.center = CGPointMake(divF.size.width / 2.0, divF.size.height / 2.0);

            CGRect leftF = CGRectInset(CGRectMake(usable.origin.x, usable.origin.y, MAX(0.0, divF.origin.x - usable.origin.x), usable.size.height), 2.0, 2.0);
            CGFloat rightX = CGRectGetMaxX(divF);
            CGRect rightF = CGRectInset(CGRectMake(rightX, usable.origin.y, MAX(0.0, CGRectGetMaxX(usable) - rightX), usable.size.height), 2.0, 2.0);
            if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(rightF, CGRectInset(closeF, -6.0, -6.0))) {
                self.rightPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
            }
            [self.leftPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
            [self.leftPane updateFrame:leftF];
            [self.rightPane updateFrame:rightF];
        }

        // Glass-Pill Traffic Alert HUD (always floats above Home & Split screens when enabled)
        BOOL showHUD = prefs.hudEnabled;
        self.trafficHUDView.hidden = !showHUD;
        if (showHUD) {
            [self.trafficHUDView applyPreferencesSource:prefs.hudSource
                                        enabledSignMask:prefs.hudEnabledSignMask
                                           laneGuidance:prefs.hudLaneGuidanceEnabled
                                         overspeedFlash:prefs.hudOverspeedFlashEnabled
                                               hudScale:prefs.hudScale];
            CGSize hsz = [self.trafficHUDView preferredPillSizeForContainerBounds:full];
            CGFloat cx = full.origin.x + full.size.width * prefs.hudPosX;
            CGFloat cy = full.origin.y + full.size.height * prefs.hudPosY;
            CGFloat halfW = hsz.width / 2.0;
            CGFloat halfH = hsz.height / 2.0;
            cx = MIN(MAX(cx, full.origin.x + halfW + 4.0), MAX(full.origin.x + halfW + 4.0, CGRectGetMaxX(full) - halfW - 4.0));
            cy = MIN(MAX(cy, full.origin.y + halfH + 4.0), MAX(full.origin.y + halfH + 4.0, CGRectGetMaxY(full) - halfH - 4.0));
            self.trafficHUDView.bounds = CGRectMake(0, 0, hsz.width, hsz.height);
            self.trafficHUDView.center = CGPointMake(cx, cy);
        }

        // Picker & Keyboard frames inside usable area
        CGFloat pInset = self.isDebugMainScreen ? 10.0 : 14.0;
        self.appPickerView.frame = CGRectInset(usable, pInset, pInset);
        CGFloat kbH = MIN(usable.size.height * 0.56, 210.0);
        self.keyboardView.frame = CGRectMake(usable.origin.x + 8.0,
                                             CGRectGetMaxY(usable) - kbH - 6.0,
                                             MAX(200.0, usable.size.width - 16.0),
                                             kbH);

        // Keep floating pill in visible bounds (fallback when Dock is disabled)
        CGRect pf = self.floatingPill.frame;
        pf.origin.x = MIN(MAX(pf.origin.x, usable.origin.x + 4.0), MAX(usable.origin.x + 4.0, CGRectGetMaxX(usable) - pf.size.width - 4.0));
        pf.origin.y = MIN(MAX(pf.origin.y, usable.origin.y + 4.0), MAX(usable.origin.y + 4.0, CGRectGetMaxY(usable) - pf.size.height - 4.0));
        self.floatingPill.frame = pf;

        // Z-ordering: Panes -> CinemaBar -> Dock -> HUD Pill -> Picker/Keyboard -> Simulator Close Button (always topmost!)
        if (showDock) [self.canvasView bringSubviewToFront:self.dockView];
        if (showHUD) [self.canvasView bringSubviewToFront:self.trafficHUDView];
        if (showFallbackPill) [self.canvasView bringSubviewToFront:self.floatingPill];
        if (self.pickerVisible) [self.canvasView bringSubviewToFront:self.appPickerView];
        if (self.keyboardVisible) [self.canvasView bringSubviewToFront:self.keyboardView];
        if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];
    };

    if (animated) {
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:nil];
    } else {
        apply();
    }
}

#pragma mark - Visibility, Cinema, Picker & Keyboard

- (void)show {
    self.nativeWindow.hidden = NO;
    self.nativeWindow.alpha = 1.0;
    if (self.isDebugMainScreen) {
        [self syncDebugLandscapeCanvasLayout];
    }
    [self relayoutAnimated:NO];
}

- (void)hideAndDestroy {
    [self hideKeyboard];
    [self.dockView stopTimers];
    [self.trafficHUDView stopTimers];
    [self.leftPane teardown];
    [self.rightPane teardown];
    self.nativeWindow.hidden = YES;
    self.nativeWindow = nil;
}

- (void)setCinemaFullscreen:(BOOL)fullscreen animated:(BOOL)animated {
    if (self.layoutMode != CPSLayoutModeSingle) return;
    self.cinemaFullscreenActive = fullscreen;
    [self relayoutAnimated:animated];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSetCinemaFullscreen:)]) {
        [self.delegate splitRootWindow:self didSetCinemaFullscreen:fullscreen];
    }
}

- (void)cycleCinemaZoomMode {
    self.cinemaZoomMode = (CPSCinemaZoomMode)(((NSInteger)self.cinemaZoomMode + 1) % 3);
    [self.leftPane setCinemaFullscreen:self.cinemaFullscreenActive zoomMode:self.cinemaZoomMode];
    [self.cinemaBar updatePlayingState:YES title:self.leftPane.displayName zoomMode:self.cinemaZoomMode];
}

- (void)presentAppPickerForTarget:(CPSPickerTarget)target {
    self.appPickerView.selectedTarget = target;
    [self.appPickerView reloadInstalledApps];
    self.pickerVisible = YES;
    self.appPickerView.hidden = NO;
    [self.canvasView bringSubviewToFront:self.appPickerView];
    if (!self.floatingPill.hidden) [self.canvasView bringSubviewToFront:self.floatingPill];
    if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];
    [UIView animateWithDuration:0.18 animations:^{ self.appPickerView.alpha = 1.0; }];
}

- (void)dismissAppPicker {
    self.pickerVisible = NO;
    [UIView animateWithDuration:0.16 animations:^{
        self.appPickerView.alpha = 0.0;
    } completion:^(__unused BOOL f) {
        if (!self.pickerVisible) self.appPickerView.hidden = YES;
    }];
}

- (void)showKeyboardForBundleID:(NSString *)bundleID appName:(NSString *)appName previewText:(NSString *)text {
    CGRect full = CGRectIsEmpty(self.carFullBounds) ? self.canvasView.bounds : self.carFullBounds;
    CGRect usable = [self usableRectForFullBounds:full dockFrameOut:NULL];
    CGFloat kbH = MIN(usable.size.height * 0.54, 210.0);
    self.keyboardView.frame = CGRectMake(usable.origin.x + 8.0,
                                         CGRectGetMaxY(usable) - kbH - 6.0,
                                         MAX(200.0, usable.size.width - 16.0),
                                         kbH);

    self.keyboardView.targetBundleID = bundleID;
    self.keyboardTargetName = appName ?: bundleID;
    [self.keyboardView updateTargetName:self.keyboardTargetName previewText:text];
    self.keyboardVisible = YES;
    self.keyboardView.hidden = NO;
    [self.canvasView bringSubviewToFront:self.keyboardView];
    if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];
}

- (void)updateKeyboardPreviewForBundleID:(NSString *)bundleID text:(NSString *)text {
    if (!self.keyboardVisible || ![self.keyboardView.targetBundleID isEqualToString:bundleID]) return;
    [self.keyboardView updateTargetName:self.keyboardTargetName previewText:text];
}

- (void)hideKeyboard {
    self.keyboardVisible = NO;
    self.keyboardView.hidden = YES;
}

#pragma mark - Gestures

- (void)handlePillTap {
    if (self.pickerVisible) {
        [self dismissAppPicker];
    } else {
        BOOL leftHas = (self.leftPane.bundleIdentifier.length > 0);
        BOOL rightHas = (self.rightPane.bundleIdentifier.length > 0);
        CPSPickerTarget defTarget;
        if (!leftHas && rightHas) {
            defTarget = CPSPickerTargetLeft;
        } else if (leftHas && !rightHas) {
            defTarget = CPSPickerTargetRight;
        } else if (!leftHas && !rightHas) {
            defTarget = self.isDebugMainScreen ? CPSPickerTargetLeft : CPSPickerTargetHybridRight;
        } else {
            defTarget = CPSPickerTargetLeft;
        }
        [self presentAppPickerForTarget:defTarget];
    }
}

- (void)handlePillPan:(UIPanGestureRecognizer *)pan {
    CGPoint d = [pan translationInView:self.canvasView];
    CGPoint c = self.floatingPill.center;
    c.x += d.x;
    c.y += d.y;
    c.x = MIN(MAX(c.x, 22.0), self.canvasView.bounds.size.width - 22.0);
    c.y = MIN(MAX(c.y, 20.0), self.canvasView.bounds.size.height - 20.0);
    self.floatingPill.center = c;
    [pan setTranslation:CGPointZero inView:self.canvasView];
}

- (void)handleDividerPan:(UIPanGestureRecognizer *)pan {
    CGRect full = CGRectIsEmpty(self.carFullBounds) ? self.canvasView.bounds : self.carFullBounds;
    CGRect usable = [self usableRectForFullBounds:full dockFrameOut:NULL];
    if (usable.size.width <= 1.0) return;

    CGPoint loc = [pan locationInView:self.canvasView];
    CGFloat ratio = MIN(MAX((loc.x - usable.origin.x) / usable.size.width, 0.25), 0.75);

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat snaps[] = {0.40, 0.50, 0.60, 0.70};
        CGFloat best = ratio;
        CGFloat bestDist = 0.055;
        for (int i = 0; i < 4; i++) {
            CGFloat dist = fabs(ratio - snaps[i]);
            if (dist < bestDist) { bestDist = dist; best = snaps[i]; }
        }
        self.splitRatio = best;
        [self relayoutAnimated:YES];
        if ([self.delegate respondsToSelector:@selector(splitRootWindow:didChangeSplitRatio:)]) {
            [self.delegate splitRootWindow:self didChangeSplitRatio:self.splitRatio];
        }
    } else {
        self.splitRatio = ratio;
        [self relayoutAnimated:NO];
    }
}

- (void)handleDividerDoubleTap:(UITapGestureRecognizer *)tap {
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestSwapPanes:)]) {
        [self.delegate splitRootWindowDidRequestSwapPanes:self];
    }
}

#pragma mark - CPSAppPickerViewDelegate

- (void)appPicker:(CPSAppPickerView *)picker didSelectBundleID:(NSString *)bid displayName:(NSString *)name target:(CPSPickerTarget)target {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectBundleID:displayName:target:)]) {
        [self.delegate splitRootWindow:self didSelectBundleID:bid displayName:name target:target];
    }
}

- (void)appPickerDidRequestSwapPanes:(CPSAppPickerView *)picker {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestSwapPanes:)]) {
        [self.delegate splitRootWindowDidRequestSwapPanes:self];
    }
}

- (void)appPickerDidRequestExitSplit:(CPSAppPickerView *)picker {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestExitSplit:)]) {
        [self.delegate splitRootWindowDidRequestExitSplit:self];
    }
}

- (void)appPickerDidRequestKillBackgroundMaps:(CPSAppPickerView *)picker {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestKillBackgroundMaps:)]) {
        [self.delegate splitRootWindowDidRequestKillBackgroundMaps:self];
    }
}

- (void)appPickerDidRequestClose:(CPSAppPickerView *)picker {
    [self dismissAppPicker];
}

#pragma mark - CPSCustomDockViewDelegate

- (void)dockView:(CPSCustomDockView *)dock didTapAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (self.pickerVisible) [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didTapDockAppBundleID:displayName:)]) {
        [self.delegate splitRootWindow:self didTapDockAppBundleID:bundleID displayName:displayName];
    }
}

- (void)dockView:(CPSCustomDockView *)dock didLongPressAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (self.pickerVisible) [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didLongPressDockAppBundleID:displayName:)]) {
        [self.delegate splitRootWindow:self didLongPressDockAppBundleID:bundleID displayName:displayName];
    }
}

- (void)dockViewDidTapHome:(CPSCustomDockView *)dock {
    if (self.pickerVisible) {
        [self dismissAppPicker];
        return;
    }
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidTapDockHome:)]) {
        [self.delegate splitRootWindowDidTapDockHome:self];
    }
}

- (void)dockViewDidLongPressHome:(CPSCustomDockView *)dock {
    [self handlePillTap];
}

#pragma mark - CPSTrafficHUDViewDelegate

- (void)trafficHUDView:(CPSTrafficHUDView *)hud didMoveToNormalizedPoint:(CGPoint)normCenter {
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didMoveHUDToNormalizedPoint:)]) {
        [self.delegate splitRootWindow:self didMoveHUDToNormalizedPoint:normCenter];
    }
}

- (void)trafficHUDViewDidRequestCycleSource:(CPSTrafficHUDView *)hud {
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestCycleHUDSource:)]) {
        [self.delegate splitRootWindowDidRequestCycleHUDSource:self];
    }
}

@end
