#import "CPSSplitRootWindow.h"
#import "CPSDisplayHelper.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#include <math.h>

static const CGFloat kCPSDividerHitWidth = 22.0;
static const CGFloat kCPSDividerVisualWidth = 5.0;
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
@property (nonatomic, copy) void (^onTouchDetected)(void);
@property (nonatomic, assign) BOOL fullScreenOpaque;
@end

@implementation CPSPassthroughCanvas
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (event && self.onTouchDetected) {
        self.onTouchDetected();
    }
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
@property (nonatomic, strong, readwrite) CPSPaneController *bottomPane;
@property (nonatomic, strong, readwrite) CPSBentoWidgetCardView *widgetCardA;
@property (nonatomic, strong, readwrite) CPSBentoWidgetCardView *widgetCardB;
@property (nonatomic, strong, readwrite) CPSStandbyView *standbyView;
@property (nonatomic, strong, readwrite) CPSUnifiedHomeView *unifiedHomeView;
@property (nonatomic, strong, readwrite) CPSCinemaControlBarView *cinemaBar;
@property (nonatomic, strong, readwrite) CPSOnCarKeyboardView *keyboardView;
@property (nonatomic, strong, readwrite) CPSCustomDockView *dockView;
@property (nonatomic, strong, readwrite) CPSTrafficHUDView *trafficHUDView;

@property (nonatomic, strong) CPSPassthroughCanvas *canvasView;
@property (nonatomic, strong) UIView *bentoNativeMaskView;
@property (nonatomic, strong) CAShapeLayer *bentoNativeSpandrelLayer;
@property (nonatomic, strong) CAShapeLayer *bentoNativeBorderLayer;
@property (nonatomic, strong) UIView *bentoBackdropView;
@property (nonatomic, strong) UIView *dividerView;
@property (nonatomic, strong) UIView *dividerVisualBar;
@property (nonatomic, strong) UIView *dividerGrip;
@property (nonatomic, strong) UIButton *dividerSwapButton;
@property (nonatomic, strong) UIButton *nativeSwitchButton;
@property (nonatomic, strong) UIButton *nativeEmptyAddButton;
@property (nonatomic, assign) BOOL isDraggingDivider;
@property (nonatomic, copy) NSSet<NSString *> *nativeCarPlayBundleIDs;
@property (nonatomic, strong) UIButton *floatingPill;
@property (nonatomic, strong) UIButton *layoutButton;
@property (nonatomic, strong) UIControl *layoutMenuBackdrop;
@property (nonatomic, strong) UIView *layoutMenuView;
@property (nonatomic, strong) UIView *layoutMenuBlur;
@property (nonatomic, strong) UIButton *layoutHybridBtn;
@property (nonatomic, strong) UIButton *layoutDualBtn;
@property (nonatomic, strong) UIButton *layoutSingleBtn;
@property (nonatomic, strong) UIButton *layoutStandbyBtn;
@property (nonatomic, strong) UIView *layoutMenuRowDivider;
@property (nonatomic, strong) NSMutableArray<UIButton *> *presetMenuButtons;
@property (nonatomic, assign) BOOL layoutMenuVisible;
@property (nonatomic, strong) NSTimer *layoutMenuAutoHideTimer;
@property (nonatomic, assign) BOOL chromeControlsVisible;
@property (nonatomic, strong) NSTimer *chromeAutoHideTimer;
@property (nonatomic, assign) NSTimeInterval lastTouchNotifyTS;
@property (nonatomic, assign) BOOL dockAutoHidden;
@property (nonatomic, assign) BOOL standbyDockCollapsed;
@property (nonatomic, assign) BOOL wasYouTubeAutoHidingDock;
@property (nonatomic, assign) BOOL wasPresetAutoHidingDock;
@property (nonatomic, strong) NSTimer *dockAutoHideTimer;
@property (nonatomic, strong) UIView *dockEdgeRevealStrip;
@property (nonatomic, strong) UIView *dockEdgeHandlePill;
@property (nonatomic, assign) UIEdgeInsets lastReportedDockInsets;
@property (nonatomic, assign) BOOL hasReportedDockInsets;
@property (nonatomic, strong) UIButton *debugCloseButton;
@property (nonatomic, strong) CPSAppPickerView *appPickerView;
@property (nonatomic, assign) BOOL pickerVisible;
@property (nonatomic, assign, readwrite) BOOL keyboardVisible;
@property (nonatomic, copy) NSString *keyboardTargetName;
@end

@implementation CPSSplitRootWindow

- (instancetype)initWithDisplayConfiguration:(id)displayConfiguration
                           debugOnMainScreen:(BOOL)debugOnMainScreen {
    self = [super init];
    if (self) {
        _isDebugMainScreen = debugOnMainScreen;
        _layoutMode = CPSLayoutModeOff;
        _unifiedHomeVisible = YES;
        _splitRatio = 0.50;
        _bentoTopRatio = 0.53;
        _activePresetIndex = -1;
        _presetAutoHideDock = NO;
        _slotAKind = CPSPresetSlotUIPhoneApp;
        _slotBKind = CPSPresetSlotUIPhoneApp;
        _activeInfoFieldMask = kCPSInfoFieldMaskAll;
        _cinemaZoomMode = CPSCinemaZoomFit100;

        [self createNativeWindowWithDisplayConfig:displayConfiguration];

        CGRect b = self.nativeWindow.bounds;
        _carFullBounds = b;
        if (debugOnMainScreen || [CPSPreferences sharedInstance].dockEnabled) {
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
    _canvasView.onTouchDetected = ^{ [weakSelf handleAnyScreenTouch]; };
    _chromeControlsVisible = YES;
    [hostView addSubview:_canvasView];

    // Bento 3-Pane OLED Black Backdrop & Non-Interactive Rounded Sapphire Frame for Native CarPlay Map
    _bentoNativeMaskView = [[UIView alloc] initWithFrame:CGRectZero];
    _bentoNativeMaskView.backgroundColor = [UIColor clearColor];
    _bentoNativeMaskView.userInteractionEnabled = NO;
    _bentoNativeMaskView.hidden = YES;

    _bentoNativeSpandrelLayer = [CAShapeLayer layer];
    _bentoNativeSpandrelLayer.fillRule = kCAFillRuleEvenOdd;
    _bentoNativeSpandrelLayer.fillColor = [UIColor blackColor].CGColor;
    [_bentoNativeMaskView.layer addSublayer:_bentoNativeSpandrelLayer];

    _bentoNativeBorderLayer = [CAShapeLayer layer];
    _bentoNativeBorderLayer.fillColor = [UIColor clearColor].CGColor;
    _bentoNativeBorderLayer.strokeColor = [UIColor colorWithRed:0.20 green:0.54 blue:0.98 alpha:0.55].CGColor;
    _bentoNativeBorderLayer.lineWidth = 1.2;
    [_bentoNativeMaskView.layer addSublayer:_bentoNativeBorderLayer];
    [_canvasView addSubview:_bentoNativeMaskView];

    _bentoBackdropView = [[UIView alloc] initWithFrame:CGRectZero];
    _bentoBackdropView.backgroundColor = [UIColor blackColor];
    _bentoBackdropView.hidden = YES;
    [_canvasView addSubview:_bentoBackdropView];

    _leftPane = [[CPSPaneController alloc] initWithSide:CPSPaneSideLeft];
    _rightPane = [[CPSPaneController alloc] initWithSide:CPSPaneSideRight];
    _bottomPane = [[CPSPaneController alloc] initWithSide:CPSPaneSideBottom];
    [_canvasView addSubview:_leftPane.view];
    [_canvasView addSubview:_rightPane.view];
    [_canvasView addSubview:_bottomPane.view];
    _bottomPane.view.hidden = YES;

    // Optional heavy modals (_widgetCardA, _widgetCardB, _standbyView, _cinemaBar, _keyboardView, _appPickerView)
    // are lazily created ONLY when actually entered, saving significant SpringBoard RAM on 4GB devices!

    _unifiedHomeView = [[CPSUnifiedHomeView alloc] initWithFrame:CGRectZero];
    _unifiedHomeView.delegate = self;
    _unifiedHomeView.hidden = !_unifiedHomeVisible;
    [_canvasView addSubview:_unifiedHomeView];

    // Slim Auto-Hiding Floating Divider Overlay (22pt hit strip, 5pt visual glass hairline, 0pt seam gap when hidden)
    _dividerView = [[UIView alloc] initWithFrame:CGRectZero];
    _dividerView.backgroundColor = [UIColor clearColor];

    _dividerVisualBar = [[UIView alloc] initWithFrame:CGRectZero];
    _dividerVisualBar.backgroundColor = [UIColor colorWithRed:0.06 green:0.09 blue:0.14 alpha:0.82];
    _dividerVisualBar.layer.borderWidth = 0.5;
    _dividerVisualBar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _dividerVisualBar.userInteractionEnabled = NO;
    [_dividerView addSubview:_dividerVisualBar];

    _dividerGrip = [[UIView alloc] initWithFrame:CGRectZero];
    _dividerGrip.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.65];
    _dividerGrip.layer.cornerRadius = 1.0;
    _dividerGrip.userInteractionEnabled = NO;
    [_dividerVisualBar addSubview:_dividerGrip];

    UIPanGestureRecognizer *divPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerPan:)];
    [_dividerView addGestureRecognizer:divPan];
    UITapGestureRecognizer *divDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDividerDoubleTap:)];
    divDoubleTap.numberOfTapsRequired = 2;
    [_dividerView addGestureRecognizer:divDoubleTap];
    [_canvasView addSubview:_dividerView];

    // Compact floating Swap button (⇄) centered right on the divider bar (auto-hides with chrome controls)
    _dividerSwapButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *swapCfg = [UIImageSymbolConfiguration configurationWithPointSize:11.5 weight:UIImageSymbolWeightBold];
    [_dividerSwapButton setImage:[UIImage systemImageNamed:@"arrow.left.arrow.right" withConfiguration:swapCfg] forState:UIControlStateNormal];
    _dividerSwapButton.tintColor = [UIColor colorWithRed:0.36 green:0.94 blue:0.78 alpha:1.0];
    _dividerSwapButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.15 alpha:0.88];
    _dividerSwapButton.layer.borderWidth = 1.0;
    _dividerSwapButton.layer.borderColor = [UIColor colorWithRed:0.32 green:0.86 blue:0.70 alpha:0.74].CGColor;
    _dividerSwapButton.clipsToBounds = YES;
    _dividerSwapButton.hidden = YES;
    [_dividerSwapButton addTarget:self action:@selector(handleDividerSwapTap) forControlEvents:UIControlEventTouchUpInside];
    [_canvasView addSubview:_dividerSwapButton];

    // Dedicated top-right Switch App button for the Native CarPlay half in Hybrid / Bento3 mode
    _nativeSwitchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *natCfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold];
    [_nativeSwitchButton setImage:[UIImage systemImageNamed:@"square.grid.2x2.fill" withConfiguration:natCfg] forState:UIControlStateNormal];
    _nativeSwitchButton.tintColor = [UIColor colorWithRed:0.34 green:0.96 blue:0.74 alpha:0.98];
    _nativeSwitchButton.backgroundColor = [UIColor colorWithRed:0.04 green:0.12 blue:0.10 alpha:0.78];
    _nativeSwitchButton.layer.borderWidth = 1.0;
    _nativeSwitchButton.layer.borderColor = [UIColor colorWithRed:0.26 green:0.88 blue:0.64 alpha:0.68].CGColor;
    _nativeSwitchButton.clipsToBounds = YES;
    _nativeSwitchButton.hidden = YES;
    [_nativeSwitchButton addTarget:self action:@selector(handleNativeSwitchTap) forControlEvents:UIControlEventTouchUpInside];
    [_canvasView addSubview:_nativeSwitchButton];

    // Centered "+ Thêm App CarPlay gốc" pill shown on real CarPlay when the Native CarPlay half has no open app yet
    _nativeEmptyAddButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_nativeEmptyAddButton setTitle:@"+ Thêm App CarPlay gốc" forState:UIControlStateNormal];
    [_nativeEmptyAddButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _nativeEmptyAddButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    _nativeEmptyAddButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    _nativeEmptyAddButton.titleLabel.minimumScaleFactor = 0.78;
    _nativeEmptyAddButton.contentEdgeInsets = UIEdgeInsetsMake(0, 14.0, 0, 14.0);
    _nativeEmptyAddButton.backgroundColor = [UIColor colorWithRed:0.06 green:0.56 blue:0.40 alpha:0.94];
    _nativeEmptyAddButton.layer.borderWidth = 1.0;
    _nativeEmptyAddButton.layer.borderColor = [UIColor colorWithRed:0.38 green:0.96 blue:0.76 alpha:0.78].CGColor;
    _nativeEmptyAddButton.clipsToBounds = YES;
    _nativeEmptyAddButton.hidden = YES;
    [_nativeEmptyAddButton addTarget:self action:@selector(handleNativeSwitchTap) forControlEvents:UIControlEventTouchUpInside];
    [_canvasView addSubview:_nativeEmptyAddButton];

    // Customizable 4-Position Dock (Default: Left vertical)
    _dockView = [[CPSCustomDockView alloc] initWithFrame:CGRectZero];
    _dockView.delegate = self;
    UIPanGestureRecognizer *dockDismissPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockDismissPan:)];
    [_dockView addGestureRecognizer:dockDismissPan];
    [_canvasView addSubview:_dockView];

    // Edge-swipe reveal strip (ONLY visible when Dock Auto-Hide is active & Dock is tucked away)
    _dockEdgeRevealStrip = [[UIView alloc] initWithFrame:CGRectZero];
    _dockEdgeRevealStrip.backgroundColor = [UIColor clearColor];
    _dockEdgeRevealStrip.hidden = YES;
    _dockEdgeHandlePill = [[UIView alloc] initWithFrame:CGRectZero];
    _dockEdgeHandlePill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.46];
    _dockEdgeHandlePill.layer.borderWidth = 0.7;
    _dockEdgeHandlePill.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.42].CGColor;
    _dockEdgeHandlePill.userInteractionEnabled = NO;
    [_dockEdgeRevealStrip addSubview:_dockEdgeHandlePill];
    UIPanGestureRecognizer *edgePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockEdgePan:)];
    [_dockEdgeRevealStrip addGestureRecognizer:edgePan];
    UITapGestureRecognizer *edgeTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockEdgeTap)];
    [_dockEdgeRevealStrip addGestureRecognizer:edgeTap];
    [_canvasView addSubview:_dockEdgeRevealStrip];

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

    // Top-center "Bố cục" pill button (auto-hides after inactivity, reveals on screen touch)
    _layoutButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *layCfg = [UIImageSymbolConfiguration configurationWithPointSize:10.5 weight:UIImageSymbolWeightBold];
    [_layoutButton setImage:[UIImage systemImageNamed:@"rectangle.split.2x1.fill" withConfiguration:layCfg] forState:UIControlStateNormal];
    [_layoutButton setTitle:@" Bố cục" forState:UIControlStateNormal];
    [_layoutButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _layoutButton.tintColor = [UIColor colorWithRed:0.32 green:0.90 blue:0.70 alpha:1.0];
    _layoutButton.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    _layoutButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.15 alpha:0.84];
    _layoutButton.layer.borderWidth = 1.0;
    _layoutButton.layer.borderColor = [UIColor colorWithRed:0.30 green:0.84 blue:0.66 alpha:0.62].CGColor;
    _layoutButton.clipsToBounds = YES;
    [_layoutButton addTarget:self action:@selector(handleLayoutButtonTap) forControlEvents:UIControlEventTouchUpInside];
    [_canvasView addSubview:_layoutButton];

    // Transparent backdrop for tap-outside dismiss of Layout menu
    _layoutMenuBackdrop = [[UIControl alloc] initWithFrame:_canvasView.bounds];
    _layoutMenuBackdrop.backgroundColor = [UIColor clearColor];
    _layoutMenuBackdrop.hidden = YES;
    [_layoutMenuBackdrop addTarget:self action:@selector(dismissLayoutMenu) forControlEvents:UIControlEventTouchUpInside];
    [_canvasView addSubview:_layoutMenuBackdrop];

    // Floating glass selector menu:
    // Row 1: [ Hybrid | Chia đôi | 1 Màn | Màn chờ ]
    // Row 2: [ ★ Mẫu 1 | ★ Mẫu 2 | ★ Mẫu 3 ]
    _layoutMenuView = [[UIView alloc] initWithFrame:CGRectZero];
    _layoutMenuView.clipsToBounds = YES;
    _layoutMenuView.layer.cornerRadius = 14.0;
    _layoutMenuView.layer.borderWidth = 1.0;
    _layoutMenuView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
    _layoutMenuView.hidden = YES;
    _layoutMenuView.alpha = 0.0;

    _layoutMenuBlur = [[UIView alloc] initWithFrame:CGRectZero];
    _layoutMenuBlur.backgroundColor = [UIColor colorWithRed:0.055 green:0.085 blue:0.145 alpha:0.93];
    _layoutMenuBlur.userInteractionEnabled = NO;
    [_layoutMenuView addSubview:_layoutMenuBlur];

    UIImageSymbolConfiguration *optCfg = [UIImageSymbolConfiguration configurationWithPointSize:11.5 weight:UIImageSymbolWeightBold];
    _layoutHybridBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_layoutHybridBtn setImage:[UIImage systemImageNamed:@"rectangle.lefthalf.inset.filled" withConfiguration:optCfg] forState:UIControlStateNormal];
    [_layoutHybridBtn setTitle:@" Hybrid" forState:UIControlStateNormal];
    _layoutHybridBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    _layoutHybridBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _layoutHybridBtn.titleLabel.minimumScaleFactor = 0.80;
    _layoutHybridBtn.layer.cornerRadius = 10.0;
    _layoutHybridBtn.clipsToBounds = YES;
    [_layoutHybridBtn addTarget:self action:@selector(handleSelectHybridLayout) forControlEvents:UIControlEventTouchUpInside];
    [_layoutMenuView addSubview:_layoutHybridBtn];

    _layoutDualBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_layoutDualBtn setImage:[UIImage systemImageNamed:@"rectangle.split.2x1.fill" withConfiguration:optCfg] forState:UIControlStateNormal];
    [_layoutDualBtn setTitle:@" Chia đôi" forState:UIControlStateNormal];
    _layoutDualBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    _layoutDualBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _layoutDualBtn.titleLabel.minimumScaleFactor = 0.80;
    _layoutDualBtn.layer.cornerRadius = 10.0;
    _layoutDualBtn.clipsToBounds = YES;
    [_layoutDualBtn addTarget:self action:@selector(handleSelectDualLayout) forControlEvents:UIControlEventTouchUpInside];
    [_layoutMenuView addSubview:_layoutDualBtn];

    _layoutSingleBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_layoutSingleBtn setImage:[UIImage systemImageNamed:@"rectangle.fill" withConfiguration:optCfg] forState:UIControlStateNormal];
    [_layoutSingleBtn setTitle:@" 1 Màn" forState:UIControlStateNormal];
    _layoutSingleBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    _layoutSingleBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _layoutSingleBtn.titleLabel.minimumScaleFactor = 0.78;
    _layoutSingleBtn.layer.cornerRadius = 10.0;
    _layoutSingleBtn.clipsToBounds = YES;
    [_layoutSingleBtn addTarget:self action:@selector(handleSelectSingleLayout) forControlEvents:UIControlEventTouchUpInside];
    [_layoutMenuView addSubview:_layoutSingleBtn];

    _layoutStandbyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_layoutStandbyBtn setImage:[UIImage systemImageNamed:@"car.fill" withConfiguration:optCfg] forState:UIControlStateNormal];
    [_layoutStandbyBtn setTitle:@" Màn chờ" forState:UIControlStateNormal];
    _layoutStandbyBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    _layoutStandbyBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    _layoutStandbyBtn.titleLabel.minimumScaleFactor = 0.75;
    _layoutStandbyBtn.layer.cornerRadius = 10.0;
    _layoutStandbyBtn.clipsToBounds = YES;
    [_layoutStandbyBtn addTarget:self action:@selector(handleSelectStandbyLayout) forControlEvents:UIControlEventTouchUpInside];
    [_layoutMenuView addSubview:_layoutStandbyBtn];

    _layoutMenuRowDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _layoutMenuRowDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    _layoutMenuRowDivider.hidden = YES;
    [_layoutMenuView addSubview:_layoutMenuRowDivider];

    _presetMenuButtons = [NSMutableArray arrayWithCapacity:kCPSMaxFavoritePresets];
    UIImageSymbolConfiguration *starCfg = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightBold];
    for (NSInteger i = 0; i < kCPSMaxFavoritePresets; i++) {
        UIButton *pBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        pBtn.tag = i;
        [pBtn setImage:[UIImage systemImageNamed:@"star.fill" withConfiguration:starCfg] forState:UIControlStateNormal];
        pBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        pBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
        pBtn.titleLabel.minimumScaleFactor = 0.72;
        pBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 5.0, 0, 5.0);
        pBtn.layer.cornerRadius = 9.5;
        pBtn.clipsToBounds = YES;
        pBtn.hidden = YES;
        [pBtn addTarget:self action:@selector(handleSelectPresetButton:) forControlEvents:UIControlEventTouchUpInside];
        [_presetMenuButtons addObject:pBtn];
        [_layoutMenuView addSubview:pBtn];
    }

    [_canvasView addSubview:_layoutMenuView];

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

#pragma mark - Lazy Optional Modals (Zero RAM until actually opened)

- (CPSBentoWidgetCardView *)widgetCardA {
    if (!_widgetCardA && _canvasView) {
        _widgetCardA = [[CPSBentoWidgetCardView alloc] initWithFrame:CGRectZero];
        _widgetCardA.delegate = self;
        _widgetCardA.slotTag = 1;
        _widgetCardA.hidden = YES;
        [_canvasView addSubview:_widgetCardA];
    }
    return _widgetCardA;
}

- (CPSBentoWidgetCardView *)widgetCardB {
    if (!_widgetCardB && _canvasView) {
        _widgetCardB = [[CPSBentoWidgetCardView alloc] initWithFrame:CGRectZero];
        _widgetCardB.delegate = self;
        _widgetCardB.slotTag = 2;
        _widgetCardB.hidden = YES;
        [_canvasView addSubview:_widgetCardB];
    }
    return _widgetCardB;
}

- (CPSStandbyView *)standbyView {
    if (!_standbyView && _canvasView) {
        _standbyView = [[CPSStandbyView alloc] initWithFrame:CGRectZero];
        _standbyView.delegate = self;
        _standbyView.hidden = YES;
        [_canvasView addSubview:_standbyView];
    }
    return _standbyView;
}

- (CPSCinemaControlBarView *)cinemaBar {
    if (!_cinemaBar && _canvasView) {
        __weak typeof(self) weakSelf = self;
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
    }
    return _cinemaBar;
}

- (CPSOnCarKeyboardView *)keyboardView {
    if (!_keyboardView && _canvasView) {
        __weak typeof(self) weakSelf = self;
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
    }
    return _keyboardView;
}

- (CPSAppPickerView *)appPickerView {
    if (!_appPickerView && _canvasView) {
        _appPickerView = [[CPSAppPickerView alloc] initWithFrame:CGRectZero];
        _appPickerView.delegate = self;
        _appPickerView.hidden = YES;
        _appPickerView.alpha = 0.0;
        [_canvasView addSubview:_appPickerView];
    }
    return _appPickerView;
}

#pragma mark - Pass-Through Touch

- (BOOL)shouldInterceptPoint:(CGPoint)pt {
    if (self.isDebugMainScreen) return YES;
    if (self.pickerVisible) return YES;
    if (self.layoutMenuVisible) return YES;
    if (self.keyboardVisible && _keyboardView && CGRectContainsPoint(_keyboardView.frame, pt)) return YES;
    if (!self.dockEdgeRevealStrip.hidden && CGRectContainsPoint(self.dockEdgeRevealStrip.frame, pt)) return YES;
    if (!self.dockView.hidden && !self.dockAutoHidden && CGRectContainsPoint(self.dockView.frame, pt)) return YES;
    if (!self.layoutButton.hidden && self.chromeControlsVisible && CGRectContainsPoint(CGRectInset(self.layoutButton.frame, -6.0, -4.0), pt)) return YES;
    if (!self.nativeSwitchButton.hidden && self.chromeControlsVisible && CGRectContainsPoint(CGRectInset(self.nativeSwitchButton.frame, -6.0, -6.0), pt)) return YES;
    if (!self.nativeEmptyAddButton.hidden && self.chromeControlsVisible && CGRectContainsPoint(CGRectInset(self.nativeEmptyAddButton.frame, -6.0, -6.0), pt)) return YES;
    if (!self.dividerSwapButton.hidden && (self.chromeControlsVisible || self.isDraggingDivider) && CGRectContainsPoint(CGRectInset(self.dividerSwapButton.frame, -6.0, -6.0), pt)) return YES;
    if (!self.dividerView.hidden && (self.chromeControlsVisible || self.isDraggingDivider) && CGRectContainsPoint(self.dividerView.frame, pt)) return YES;
    if (!self.trafficHUDView.hidden && CGRectContainsPoint(CGRectInset(self.trafficHUDView.frame, -4.0, -4.0), pt)) return YES;
    if (!self.floatingPill.hidden && CGRectContainsPoint(CGRectInset(self.floatingPill.frame, -6.0, -6.0), pt)) return YES;
    if (self.unifiedHomeVisible && CGRectContainsPoint(self.unifiedHomeView.frame, pt)) return YES;
    if (self.cinemaFullscreenActive) return YES;

    if (_widgetCardA && !_widgetCardA.hidden && CGRectContainsPoint(_widgetCardA.frame, pt)) return YES;
    if (_widgetCardB && !_widgetCardB.hidden && CGRectContainsPoint(_widgetCardB.frame, pt)) return YES;
    if (!self.bentoBackdropView.hidden && CGRectContainsPoint(self.bentoBackdropView.frame, pt)) return YES;

    switch (self.layoutMode) {
        case CPSLayoutModeOff:
            return NO;
        case CPSLayoutModeHybridLeftNative: {
            CPSPaneController *uiPane = self.hybridNativeOnRight ? self.leftPane : self.rightPane;
            return (!uiPane.view.hidden && CGRectContainsPoint(uiPane.view.frame, pt));
        }
        case CPSLayoutModeBento3: {
            CPSPaneController *topPane = self.hybridNativeOnRight ? self.leftPane : self.rightPane;
            return (!topPane.view.hidden && CGRectContainsPoint(topPane.view.frame, pt)) ||
                   (!self.bottomPane.view.hidden && CGRectContainsPoint(self.bottomPane.view.frame, pt));
        }
        case CPSLayoutModeSingle:
            return (!self.leftPane.view.hidden && CGRectContainsPoint(self.leftPane.view.frame, pt));
        case CPSLayoutModeDualSplit:
            return (!self.leftPane.view.hidden && CGRectContainsPoint(self.leftPane.view.frame, pt)) ||
                   (!self.rightPane.view.hidden && CGRectContainsPoint(self.rightPane.view.frame, pt));
        case CPSLayoutModeStandby:
            return (_standbyView && !_standbyView.hidden && CGRectContainsPoint(_standbyView.frame, pt)) ||
                   (!self.bottomPane.view.hidden && CGRectContainsPoint(self.bottomPane.view.frame, pt)) ||
                   (_widgetCardB && !_widgetCardB.hidden && CGRectContainsPoint(_widgetCardB.frame, pt));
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

- (BOOL)isYouTubeSingleIPadAutoHideDockActive {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    return (prefs.dockEnabled &&
            prefs.youtubeIPad2ColEnabled &&
            !self.unifiedHomeVisible &&
            !self.cinemaFullscreenActive &&
            self.layoutMode == CPSLayoutModeSingle &&
            [self.leftPane.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]);
}

- (BOOL)isPresetAutoHideDockActive {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    return (prefs.dockEnabled &&
            self.presetAutoHideDock &&
            !self.unifiedHomeVisible &&
            !self.cinemaFullscreenActive &&
            self.layoutMode != CPSLayoutModeOff);
}

- (BOOL)isEffectiveDockAutoHideEnabled {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    BOOL standbyCollapse = (self.layoutMode == CPSLayoutModeStandby && !self.unifiedHomeVisible && self.standbyDockCollapsed);
    return prefs.dockEnabled &&
           (prefs.dockAutoHideEnabled || [self isYouTubeSingleIPadAutoHideDockActive] || [self isPresetAutoHideDockActive] || standbyCollapse);
}

- (void)reloadDockAndHUDFromPreferences {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    self.dockView.dockPosition = prefs.dockPosition;
    [self.dockView reloadPinnedAppsFromPreferences];
    [self.dockView refreshClockAndThermal];
    self.trafficHUDView.configuredSource = prefs.hudSource;
    if (_standbyView) {
        [_standbyView reloadFromPreferences];
    }
    if (![self isEffectiveDockAutoHideEnabled]) {
        [self.dockAutoHideTimer invalidate];
        self.dockAutoHideTimer = nil;
        self.dockAutoHidden = NO;
    } else if (!self.dockAutoHidden) {
        [self scheduleDockAutoHideAfter:4.5];
    }
    [self relayoutAnimated:NO];
}

- (void)reloadUnifiedHomeAppsWithNativeBundleIDs:(NSSet<NSString *> *)nativeBundleIDs {
    self.nativeCarPlayBundleIDs = [nativeBundleIDs copy];
    if (_appPickerView) {
        _appPickerView.nativeCarPlayBundleIDs = self.nativeCarPlayBundleIDs;
    }
    [self.unifiedHomeView reloadAppsWithNativeBundleIDs:nativeBundleIDs];
    if (self.pickerVisible && _appPickerView) {
        [_appPickerView reloadInstalledApps];
    }
}

- (void)setUnifiedHomeVisible:(BOOL)visible animated:(BOOL)animated {
    if (_unifiedHomeVisible == visible && self.unifiedHomeView.hidden == !visible) return;
    _unifiedHomeVisible = visible;
    if (!visible) {
        [self.unifiedHomeView dismissActionMenu];
    }
    [self relayoutAnimated:animated];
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
    CGRect offDF = CGRectZero;
    CGRect usable = full;

    switch (pos) {
        case CPSDockPositionLeft:
            df = CGRectMake(full.origin.x + pad, full.origin.y + pad, thick, MAX(40.0, full.size.height - pad * 2.0));
            offDF = CGRectMake(full.origin.x - thick - pad * 2.0, df.origin.y, df.size.width, df.size.height);
            usable = CGRectMake(CGRectGetMaxX(df) + pad, full.origin.y,
                                MAX(120.0, full.size.width - thick - pad * 2.0), full.size.height);
            break;
        case CPSDockPositionRight:
            df = CGRectMake(CGRectGetMaxX(full) - thick - pad, full.origin.y + pad, thick, MAX(40.0, full.size.height - pad * 2.0));
            offDF = CGRectMake(CGRectGetMaxX(full) + pad * 2.0, df.origin.y, df.size.width, df.size.height);
            usable = CGRectMake(full.origin.x, full.origin.y,
                                MAX(120.0, full.size.width - thick - pad * 2.0), full.size.height);
            break;
        case CPSDockPositionTop:
            df = CGRectMake(full.origin.x + pad, full.origin.y + pad, MAX(120.0, full.size.width - pad * 2.0), thick);
            offDF = CGRectMake(df.origin.x, full.origin.y - thick - pad * 2.0, df.size.width, df.size.height);
            usable = CGRectMake(full.origin.x, CGRectGetMaxY(df) + pad,
                                full.size.width, MAX(100.0, full.size.height - thick - pad * 2.0));
            break;
        case CPSDockPositionBottom:
            df = CGRectMake(full.origin.x + pad, CGRectGetMaxY(full) - thick - pad, MAX(120.0, full.size.width - pad * 2.0), thick);
            offDF = CGRectMake(df.origin.x, CGRectGetMaxY(full) + pad * 2.0, df.size.width, df.size.height);
            usable = CGRectMake(full.origin.x, full.origin.y,
                                full.size.width, MAX(100.0, full.size.height - thick - pad * 2.0));
            break;
    }

    if ([self isEffectiveDockAutoHideEnabled] && self.dockAutoHidden) {
        if (dockFrameOut) *dockFrameOut = offDF;
        return full;
    }
    if (dockFrameOut) *dockFrameOut = df;
    return usable;
}

static BOOL CPSIsWidgetSlotKind(CPSPresetSlotKind kind) {
    return (kind == CPSPresetSlotInfoWidget || kind == CPSPresetSlotMusicWidget);
}

- (void)relayoutAnimated:(BOOL)animated {
    void (^apply)(void) = ^{
        if (self.isDebugMainScreen) {
            [self syncDebugLandscapeCanvasLayout];
        }
        CPSPreferences *prefs = [CPSPreferences sharedInstance];

        // Auto-tuck Dock cleanly in YouTube 1-Screen iPad mode OR when active Preset enables autoHideDock
        BOOL ytAutoHideNow = [self isYouTubeSingleIPadAutoHideDockActive];
        if (ytAutoHideNow && !self.wasYouTubeAutoHidingDock) {
            self.wasYouTubeAutoHidingDock = YES;
            self.dockAutoHidden = YES;
            [self.dockAutoHideTimer invalidate];
            self.dockAutoHideTimer = nil;
        } else if (!ytAutoHideNow && self.wasYouTubeAutoHidingDock) {
            self.wasYouTubeAutoHidingDock = NO;
            if (!prefs.dockAutoHideEnabled && ![self isPresetAutoHideDockActive]) {
                self.dockAutoHidden = NO;
            }
        }

        BOOL presetHideNow = [self isPresetAutoHideDockActive];
        if (presetHideNow && !self.wasPresetAutoHidingDock) {
            self.wasPresetAutoHidingDock = YES;
            self.dockAutoHidden = YES;
            [self.dockAutoHideTimer invalidate];
            self.dockAutoHideTimer = nil;
        } else if (!presetHideNow && self.wasPresetAutoHidingDock) {
            self.wasPresetAutoHidingDock = NO;
            if (!prefs.dockAutoHideEnabled && !ytAutoHideNow) {
                self.dockAutoHidden = NO;
            }
        }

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
        self.bottomPane.topRightButtonExtraRightInset = 0.0;
        self.leftPane.chromeHidden = !self.chromeControlsVisible;
        self.rightPane.chromeHidden = !self.chromeControlsVisible;
        self.bottomPane.chromeHidden = !self.chromeControlsVisible;
        if (_widgetCardA) _widgetCardA.chromeHidden = !self.chromeControlsVisible;
        if (_widgetCardB) _widgetCardB.chromeHidden = !self.chromeControlsVisible;

        BOOL showDock = prefs.dockEnabled && !self.cinemaFullscreenActive;
        BOOL dockIsAutoHidden = (showDock && [self isEffectiveDockAutoHideEnabled] && self.dockAutoHidden);
        self.dockView.hidden = !showDock;
        if (showDock) {
            self.dockView.dockPosition = prefs.dockPosition;
            self.dockView.frame = dockF;
            self.dockView.alpha = dockIsAutoHidden ? 0.0 : 1.0;
            self.dockView.userInteractionEnabled = !dockIsAutoHidden;
        }

        // Sync tweak Dock safe-area inset to CarPlayApp so native CarPlay apps align cleanly beside our Dock
        if (!self.isDebugMainScreen) {
            UIEdgeInsets dockIns = UIEdgeInsetsZero;
            if (showDock && !dockIsAutoHidden) {
                switch (prefs.dockPosition) {
                    case CPSDockPositionLeft:   dockIns.left   = MAX(0.0, usable.origin.x - full.origin.x); break;
                    case CPSDockPositionRight:  dockIns.right  = MAX(0.0, CGRectGetMaxX(full) - CGRectGetMaxX(usable)); break;
                    case CPSDockPositionTop:    dockIns.top    = MAX(0.0, usable.origin.y - full.origin.y); break;
                    case CPSDockPositionBottom: dockIns.bottom = MAX(0.0, CGRectGetMaxY(full) - CGRectGetMaxY(usable)); break;
                }
            }
            if (!self.hasReportedDockInsets || !UIEdgeInsetsEqualToEdgeInsets(dockIns, self.lastReportedDockInsets)) {
                self.hasReportedDockInsets = YES;
                self.lastReportedDockInsets = dockIns;
                if ([self.delegate respondsToSelector:@selector(splitRootWindow:didChangeCarPlayDockInsets:)]) {
                    [self.delegate splitRootWindow:self didChangeCarPlayDockInsets:dockIns];
                }
            }
        }

        // Edge-swipe reveal zone along active Dock edge ONLY when Dock is auto-hidden
        self.dockEdgeRevealStrip.hidden = !dockIsAutoHidden;
        if (dockIsAutoHidden) {
            CGFloat stripThick = 24.0;
            CGFloat pillThick = 4.0;
            CGFloat pillLen = 46.0;
            CGRect sf = CGRectZero;
            CGRect pf = CGRectZero;
            switch (prefs.dockPosition) {
                case CPSDockPositionLeft: {
                    CGFloat h = MAX(80.0, full.size.height * 0.74);
                    sf = CGRectMake(full.origin.x, full.origin.y + (full.size.height - h) * 0.5, stripThick, h);
                    pf = CGRectMake(3.0, (h - pillLen) * 0.5, pillThick, pillLen);
                    break;
                }
                case CPSDockPositionRight: {
                    CGFloat h = MAX(80.0, full.size.height * 0.74);
                    sf = CGRectMake(CGRectGetMaxX(full) - stripThick, full.origin.y + (full.size.height - h) * 0.5, stripThick, h);
                    pf = CGRectMake(stripThick - pillThick - 3.0, (h - pillLen) * 0.5, pillThick, pillLen);
                    break;
                }
                case CPSDockPositionTop: {
                    CGFloat w = MAX(100.0, full.size.width * 0.60);
                    sf = CGRectMake(full.origin.x + (full.size.width - w) * 0.5, full.origin.y, w, stripThick);
                    pf = CGRectMake((w - pillLen) * 0.5, 3.0, pillLen, pillThick);
                    break;
                }
                case CPSDockPositionBottom: {
                    CGFloat w = MAX(100.0, full.size.width * 0.60);
                    sf = CGRectMake(full.origin.x + (full.size.width - w) * 0.5, CGRectGetMaxY(full) - stripThick, w, stripThick);
                    pf = CGRectMake((w - pillLen) * 0.5, stripThick - pillThick - 3.0, pillLen, pillThick);
                    break;
                }
            }
            self.dockEdgeRevealStrip.frame = sf;
            self.dockEdgeHandlePill.frame = pf;
            self.dockEdgeHandlePill.layer.cornerRadius = pillThick * 0.5;
        }

        // Unified 2x4 Home Screen fills entire usable area beside tweak Dock (and full screen when Dock hides)
        self.unifiedHomeView.hidden = !self.unifiedHomeVisible;
        self.unifiedHomeView.frame = usable;

        BOOL isDual = (self.layoutMode == CPSLayoutModeDualSplit);
        BOOL isHybrid = (self.layoutMode == CPSLayoutModeHybridLeftNative);
        BOOL isBento = (self.layoutMode == CPSLayoutModeBento3);
        BOOL isStandby = (self.layoutMode == CPSLayoutModeStandby);
        BOOL standbyActiveNow = (isStandby && !self.unifiedHomeVisible);
        BOOL hasNativeHalf = (isHybrid || isBento);
        BOOL simNative = (hasNativeHalf && self.isDebugMainScreen);

        if (!standbyActiveNow && self.standbyDockCollapsed) {
            self.standbyDockCollapsed = NO;
            if (![self isEffectiveDockAutoHideEnabled]) {
                self.dockAutoHidden = NO;
            }
        }

        BOOL showDivider = ((isDual || hasNativeHalf) && !self.unifiedHomeVisible && !self.cinemaFullscreenActive);
        BOOL showNativeSwitch = (hasNativeHalf && !self.isDebugMainScreen && !self.unifiedHomeVisible && !self.cinemaFullscreenActive && !self.pickerVisible);
        BOOL showNativeEmptyAdd = (hasNativeHalf && !self.isDebugMainScreen && !self.nativeCarPlayShowingApp && !self.unifiedHomeVisible && !self.cinemaFullscreenActive && !self.pickerVisible);
        BOOL divVisibleNow = (showDivider && !self.pickerVisible && (self.chromeControlsVisible || self.isDraggingDivider));

        self.leftPane.showCinemaFullButton = (self.layoutMode == CPSLayoutModeSingle);
        self.rightPane.showCinemaFullButton = NO;
        self.bottomPane.showCinemaFullButton = NO;
        self.leftPane.dualSplitMode = (isDual || simNative || isBento);
        self.rightPane.dualSplitMode = (isDual || simNative || isBento);
        self.bottomPane.dualSplitMode = (isBento || isStandby);
        self.leftPane.singleScreenMode = (self.layoutMode == CPSLayoutModeSingle);
        self.rightPane.singleScreenMode = NO;
        self.bottomPane.singleScreenMode = NO;
        self.leftPane.hybridMode = hasNativeHalf;
        self.rightPane.hybridMode = hasNativeHalf;
        self.bottomPane.hybridMode = NO;
        self.leftPane.hybridNativeRole = (simNative && !self.hybridNativeOnRight);
        self.rightPane.hybridNativeRole = (simNative && self.hybridNativeOnRight);
        self.bottomPane.hybridNativeRole = NO;
        self.leftPane.bentoCardStyle = isBento;
        self.rightPane.bentoCardStyle = isBento;
        self.bottomPane.bentoCardStyle = (isBento || isStandby);

        // Default hide Bento/Widget/Standby overlays before mode-specific layout (without allocating unused views!)
        self.bentoNativeMaskView.hidden = YES;
        self.bentoBackdropView.hidden = YES;
        self.bottomPane.view.hidden = YES;
        if (_widgetCardA) _widgetCardA.hidden = YES;
        if (_widgetCardB) _widgetCardB.hidden = YES;
        if (standbyActiveNow) {
            self.standbyView.hidden = NO;
            [self.standbyView setActiveVisible:YES];
        } else if (_standbyView) {
            _standbyView.hidden = YES;
            [_standbyView setActiveVisible:NO];
        }

        BOOL showFallbackPill = !showDock && !self.cinemaFullscreenActive;
        CGFloat splitX = usable.origin.x + round(usable.size.width * self.splitRatio);
        CGRect leftF = CGRectMake(usable.origin.x, usable.origin.y, MAX(0.0, splitX - usable.origin.x), usable.size.height);
        CGRect rightF = CGRectMake(splitX, usable.origin.y, MAX(0.0, CGRectGetMaxX(usable) - splitX), usable.size.height);
        CGRect nativeOverlayRect = self.hybridNativeOnRight ? rightF : leftF;

        if (self.layoutMode == CPSLayoutModeOff) {
            self.leftPane.view.hidden = YES;
            self.rightPane.view.hidden = YES;
            if (_cinemaBar) _cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;
        } else if (isStandby) {
            // 3D Standby Screen (Tucson 2025 3D + Weather/AQI + Bottom-Right Entertainment Card)
            self.cinemaFullscreenActive = NO;
            if (_cinemaBar) _cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;
            self.leftPane.view.hidden = YES;
            self.rightPane.view.hidden = YES;

            if (standbyActiveNow || _standbyView) {
                self.standbyView.frame = usable;
            }

            if (!self.unifiedHomeVisible) {
                CGRect botSlotF = [CPSStandbyView rightBottomSlotFrameForStandbyFrame:usable];
                if (CPSIsWidgetSlotKind(self.slotBKind)) {
                    self.bottomPane.view.hidden = YES;
                    self.widgetCardB.hidden = NO;
                    self.widgetCardB.widgetKind = self.slotBKind;
                    self.widgetCardB.infoFieldMask = self.activeInfoFieldMask;
                    self.widgetCardB.frame = botSlotF;
                    [self.widgetCardB refreshContentNow];
                } else {
                    if (_widgetCardB) _widgetCardB.hidden = YES;
                    self.bottomPane.view.hidden = NO;
                    [self.bottomPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                    [self.bottomPane updateFrame:botSlotF];
                }
            }
        } else if (self.layoutMode == CPSLayoutModeSingle) {
            self.leftPane.view.hidden = NO;
            self.rightPane.view.hidden = YES;

            if (self.cinemaFullscreenActive) {
                self.floatingPill.hidden = YES;
                self.cinemaBar.hidden = NO;
                [self.leftPane setCinemaFullscreen:YES zoomMode:self.cinemaZoomMode];
                [self.leftPane updateFrame:full];
                [self.cinemaBar layoutForBounds:full];
                [self.canvasView bringSubviewToFront:self.cinemaBar];
            } else {
                self.floatingPill.hidden = !showFallbackPill;
                if (_cinemaBar) _cinemaBar.hidden = YES;
                CGRect singleF = usable;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(singleF, CGRectInset(closeF, -6.0, -6.0))) {
                    self.leftPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [self.leftPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [self.leftPane updateFrame:singleF];
            }
        } else if (isBento) {
            // Bento 3-Pane: Large Native CarPlay Map Card + 2 Vertically Stacked Frosted Sapphire Cards
            self.cinemaFullscreenActive = NO;
            if (_cinemaBar) _cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;

            CGFloat pad = 5.0;
            CGFloat gap = 6.0;
            CGFloat cornerR = 14.0;
            CGRect natHalf = self.hybridNativeOnRight ? rightF : leftF;
            CGRect stackHalf = self.hybridNativeOnRight ? leftF : rightF;

            CGRect natCardF = CGRectMake(
                natHalf.origin.x + (self.hybridNativeOnRight ? (gap * 0.5) : pad),
                natHalf.origin.y + pad,
                MAX(60.0, natHalf.size.width - pad - gap * 0.5),
                MAX(60.0, natHalf.size.height - pad * 2.0)
            );
            nativeOverlayRect = natCardF;

            CGRect stackInner = CGRectMake(
                stackHalf.origin.x + (self.hybridNativeOnRight ? pad : (gap * 0.5)),
                stackHalf.origin.y + pad,
                MAX(60.0, stackHalf.size.width - pad - gap * 0.5),
                MAX(60.0, stackHalf.size.height - pad * 2.0)
            );
            CGFloat topRatio = MIN(MAX(self.bentoTopRatio, 0.35), 0.65);
            CGFloat topH = round((stackInner.size.height - gap) * topRatio);
            CGFloat botH = MAX(40.0, stackInner.size.height - gap - topH);
            CGRect topCardF = CGRectMake(stackInner.origin.x, stackInner.origin.y, stackInner.size.width, topH);
            CGRect botCardF = CGRectMake(stackInner.origin.x, CGRectGetMaxY(topCardF) + gap, stackInner.size.width, botH);

            // Solid OLED black backdrop behind stacked column so native CarPlay tiles never bleed through 6pt gutters
            self.bentoBackdropView.hidden = NO;
            self.bentoBackdropView.frame = stackHalf;

            CPSPaneController *simNatPane = self.hybridNativeOnRight ? self.rightPane : self.leftPane;
            CPSPaneController *topUIPane = self.hybridNativeOnRight ? self.leftPane : self.rightPane;

            if (self.isDebugMainScreen) {
                self.bentoNativeMaskView.hidden = YES;
                simNatPane.view.hidden = NO;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(natCardF, CGRectInset(closeF, -6.0, -6.0))) {
                    simNatPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [simNatPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [simNatPane updateFrame:natCardF];
            } else {
                simNatPane.view.hidden = YES;
                self.bentoNativeMaskView.hidden = NO;
                self.bentoNativeMaskView.frame = natHalf;
                CGRect localCutout = CGRectOffset(natCardF, -natHalf.origin.x, -natHalf.origin.y);
                UIBezierPath *outerPath = [UIBezierPath bezierPathWithRect:self.bentoNativeMaskView.bounds];
                UIBezierPath *cutoutPath = [UIBezierPath bezierPathWithRoundedRect:localCutout cornerRadius:cornerR];
                [outerPath appendPath:cutoutPath];
                self.bentoNativeSpandrelLayer.frame = self.bentoNativeMaskView.bounds;
                self.bentoNativeSpandrelLayer.path = outerPath.CGPath;
                self.bentoNativeBorderLayer.frame = self.bentoNativeMaskView.bounds;
                self.bentoNativeBorderLayer.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(localCutout, 0.6, 0.6) cornerRadius:cornerR].CGPath;
            }

            // Top Stacked Card (Slot A)
            if (CPSIsWidgetSlotKind(self.slotAKind)) {
                topUIPane.view.hidden = YES;
                self.widgetCardA.hidden = NO;
                self.widgetCardA.widgetKind = self.slotAKind;
                self.widgetCardA.infoFieldMask = self.activeInfoFieldMask;
                self.widgetCardA.frame = topCardF;
                [self.widgetCardA refreshContentNow];
            } else {
                if (_widgetCardA) _widgetCardA.hidden = YES;
                topUIPane.view.hidden = NO;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(topCardF, CGRectInset(closeF, -6.0, -6.0))) {
                    topUIPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [topUIPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [topUIPane updateFrame:topCardF];
            }

            // Bottom Stacked Card (Slot B)
            if (CPSIsWidgetSlotKind(self.slotBKind)) {
                self.bottomPane.view.hidden = YES;
                self.widgetCardB.hidden = NO;
                self.widgetCardB.widgetKind = self.slotBKind;
                self.widgetCardB.infoFieldMask = self.activeInfoFieldMask;
                self.widgetCardB.frame = botCardF;
                [self.widgetCardB refreshContentNow];
            } else {
                if (_widgetCardB) _widgetCardB.hidden = YES;
                self.bottomPane.view.hidden = NO;
                [self.bottomPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [self.bottomPane updateFrame:botCardF];
            }
        } else if (isHybrid) {
            self.cinemaFullscreenActive = NO;
            if (_cinemaBar) _cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;

            CGRect uiRect = self.hybridNativeOnRight ? leftF : rightF;
            CGRect natRect = self.hybridNativeOnRight ? rightF : leftF;
            CPSPaneController *uiPane = self.hybridNativeOnRight ? self.leftPane : self.rightPane;
            CPSPaneController *natPane = self.hybridNativeOnRight ? self.rightPane : self.leftPane;

            if (self.isDebugMainScreen) {
                natPane.view.hidden = NO;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(natRect, CGRectInset(closeF, -6.0, -6.0))) {
                    natPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [natPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [natPane updateFrame:natRect];
            } else {
                natPane.view.hidden = YES;
            }

            if (CPSIsWidgetSlotKind(self.slotAKind)) {
                uiPane.view.hidden = YES;
                self.bentoBackdropView.hidden = NO;
                self.bentoBackdropView.frame = uiRect;
                self.widgetCardA.hidden = NO;
                self.widgetCardA.widgetKind = self.slotAKind;
                self.widgetCardA.infoFieldMask = self.activeInfoFieldMask;
                self.widgetCardA.frame = CGRectInset(uiRect, 4.0, 4.0);
                [self.widgetCardA refreshContentNow];
            } else {
                if (_widgetCardA) _widgetCardA.hidden = YES;
                uiPane.view.hidden = NO;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(uiRect, CGRectInset(closeF, -6.0, -6.0))) {
                    uiPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [uiPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [uiPane updateFrame:uiRect];
            }
        } else {
            // Dual Split (Left = Slot A, Right = Slot B; each can be UI Phone App OR Sapphire Info/Music Widget)
            self.cinemaFullscreenActive = NO;
            if (_cinemaBar) _cinemaBar.hidden = YES;
            self.floatingPill.hidden = !showFallbackPill;

            if (CPSIsWidgetSlotKind(self.slotAKind)) {
                self.leftPane.view.hidden = YES;
                self.widgetCardA.hidden = NO;
                self.widgetCardA.widgetKind = self.slotAKind;
                self.widgetCardA.infoFieldMask = self.activeInfoFieldMask;
                self.widgetCardA.frame = CGRectInset(leftF, 4.0, 4.0);
                [self.widgetCardA refreshContentNow];
            } else {
                if (_widgetCardA) _widgetCardA.hidden = YES;
                self.leftPane.view.hidden = NO;
                [self.leftPane setCinemaFullscreen:NO zoomMode:self.cinemaZoomMode];
                [self.leftPane updateFrame:leftF];
            }

            if (CPSIsWidgetSlotKind(self.slotBKind)) {
                self.rightPane.view.hidden = YES;
                self.widgetCardB.hidden = NO;
                self.widgetCardB.widgetKind = self.slotBKind;
                self.widgetCardB.infoFieldMask = self.activeInfoFieldMask;
                self.widgetCardB.frame = CGRectInset(rightF, 4.0, 4.0);
                [self.widgetCardB refreshContentNow];
            } else {
                if (_widgetCardB) _widgetCardB.hidden = YES;
                self.rightPane.view.hidden = NO;
                if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(rightF, CGRectInset(closeF, -6.0, -6.0))) {
                    self.rightPane.topRightButtonExtraRightInset = closeF.size.width + 8.0;
                }
                [self.rightPane updateFrame:rightF];
            }
        }

        // Floating Native CarPlay Switch App button at top-right of the Native CarPlay half on real CarPlay
        self.nativeSwitchButton.hidden = !showNativeSwitch;
        if (showNativeSwitch) {
            CGRect natRect = nativeOverlayRect;
            BOOL compactBtn = (MIN(natRect.size.width, natRect.size.height) < 260.0);
            CGFloat btnSz = compactBtn ? 26.0 : 30.0;
            CGFloat inset = compactBtn ? 5.0 : 6.0;
            CGFloat extraRight = 0.0;
            if (!CGRectIsEmpty(closeF) && CGRectIntersectsRect(natRect, CGRectInset(closeF, -6.0, -6.0))) {
                extraRight = closeF.size.width + 8.0;
            }
            self.nativeSwitchButton.frame = CGRectMake(MAX(natRect.origin.x + inset, CGRectGetMaxX(natRect) - btnSz - inset - extraRight),
                                                       natRect.origin.y + inset,
                                                       btnSz,
                                                       btnSz);
            self.nativeSwitchButton.layer.cornerRadius = btnSz * 0.5;
            self.nativeSwitchButton.alpha = self.chromeControlsVisible ? 1.0 : 0.0;
            self.nativeSwitchButton.userInteractionEnabled = self.chromeControlsVisible;
        } else {
            self.nativeSwitchButton.alpha = 0.0;
            self.nativeSwitchButton.userInteractionEnabled = NO;
        }

        // Centered "+ Thêm App CarPlay gốc" pill on real CarPlay when Native CarPlay half is empty
        self.nativeEmptyAddButton.hidden = !showNativeEmptyAdd;
        if (showNativeEmptyAdd) {
            CGRect natRect = nativeOverlayRect;
            CGFloat addW = MIN(MAX(152.0, natRect.size.width - 28.0), 202.0);
            CGFloat addH = 38.0;
            self.nativeEmptyAddButton.frame = CGRectMake(round(CGRectGetMidX(natRect) - addW * 0.5),
                                                         round(CGRectGetMidY(natRect) - addH * 0.5),
                                                         addW,
                                                         addH);
            self.nativeEmptyAddButton.layer.cornerRadius = addH * 0.5;
            self.nativeEmptyAddButton.alpha = self.chromeControlsVisible ? 1.0 : 0.0;
            self.nativeEmptyAddButton.userInteractionEnabled = self.chromeControlsVisible;
        } else {
            self.nativeEmptyAddButton.alpha = 0.0;
            self.nativeEmptyAddButton.userInteractionEnabled = NO;
        }

        // Slim Auto-Hiding Floating Divider + Integrated ⇄ Swap Button
        self.dividerView.hidden = !showDivider;
        self.dividerSwapButton.hidden = !showDivider;
        if (showDivider) {
            CGRect divF = CGRectMake(round(splitX - kCPSDividerHitWidth * 0.5),
                                     usable.origin.y,
                                     kCPSDividerHitWidth,
                                     usable.size.height);
            self.dividerView.frame = divF;
            self.dividerVisualBar.frame = CGRectMake(round((kCPSDividerHitWidth - kCPSDividerVisualWidth) * 0.5),
                                                     0.0,
                                                     kCPSDividerVisualWidth,
                                                     divF.size.height);
            CGFloat gripH = MIN(68.0, MAX(28.0, divF.size.height * 0.24));
            self.dividerGrip.frame = CGRectMake(floor((kCPSDividerVisualWidth - 2.0) * 0.5),
                                                floor((divF.size.height - gripH) * 0.5),
                                                2.0,
                                                gripH);
            self.dividerView.alpha = divVisibleNow ? 1.0 : 0.0;
            self.dividerView.userInteractionEnabled = divVisibleNow;

            CGFloat swapSz = (MIN(usable.size.width, usable.size.height) < 300.0) ? 24.0 : 28.0;
            self.dividerSwapButton.frame = CGRectMake(round(splitX - swapSz * 0.5),
                                                      round(CGRectGetMidY(usable) - swapSz * 0.5),
                                                      swapSz,
                                                      swapSz);
            self.dividerSwapButton.layer.cornerRadius = swapSz * 0.5;
            self.dividerSwapButton.alpha = divVisibleNow ? 1.0 : 0.0;
            self.dividerSwapButton.userInteractionEnabled = divVisibleNow;
        } else {
            self.dividerView.alpha = 0.0;
            self.dividerView.userInteractionEnabled = NO;
            self.dividerSwapButton.alpha = 0.0;
            self.dividerSwapButton.userInteractionEnabled = NO;
        }

        // Top-center "Bố cục" pill button & 2-row floating glass menu:
        // Row 1: [ Hybrid | Chia đôi | 1 Màn | Màn chờ ]
        // Row 2: [ ★ Mẫu 1 | ★ Mẫu 2 | ★ Mẫu 3 ]
        BOOL showLayoutBtn = (!self.cinemaFullscreenActive && !self.pickerVisible);
        self.layoutButton.hidden = !showLayoutBtn;
        self.layoutButton.alpha = (showLayoutBtn && self.chromeControlsVisible) ? 1.0 : 0.0;
        self.layoutButton.userInteractionEnabled = (showLayoutBtn && self.chromeControlsVisible);
        BOOL compactLayoutBtn = (MIN(usable.size.width, usable.size.height) < 300.0);
        CGFloat lbW = compactLayoutBtn ? 76.0 : 86.0;
        CGFloat lbH = compactLayoutBtn ? 22.0 : 25.0;
        CGFloat lbX = round(CGRectGetMidX(usable) - lbW * 0.5);
        CGFloat lbY = round(usable.origin.y + 4.0);
        self.layoutButton.frame = CGRectMake(lbX, lbY, lbW, lbH);
        self.layoutButton.layer.cornerRadius = lbH * 0.5;
        self.layoutButton.titleLabel.font = [UIFont systemFontOfSize:(compactLayoutBtn ? 10.0 : 11.0) weight:UIFontWeightBold];

        self.layoutMenuBackdrop.frame = self.canvasView.bounds;
        NSArray<CPSFavoritePreset *> *presets = prefs.favoritePresets ?: @[];
        NSInteger pCount = MIN((NSInteger)presets.count, kCPSMaxFavoritePresets);
        CGFloat btnInset = 6.0;
        CGFloat btnGap = 5.0;
        CGFloat rowH = 34.0;
        CGFloat menuW = MIN(MAX(276.0, usable.size.width - 12.0), 374.0);
        CGFloat menuH = (pCount > 0) ? (btnInset + rowH + 9.0 + rowH + btnInset) : (btnInset + rowH + btnInset);
        CGFloat menuX = round(CGRectGetMidX(self.layoutButton.frame) - menuW * 0.5);
        menuX = MIN(MAX(menuX, usable.origin.x + 6.0), MAX(usable.origin.x + 6.0, CGRectGetMaxX(usable) - menuW - 6.0));
        CGFloat menuY = CGRectGetMaxY(self.layoutButton.frame) + 6.0;
        self.layoutMenuView.frame = CGRectMake(menuX, menuY, menuW, menuH);
        self.layoutMenuBlur.frame = self.layoutMenuView.bounds;

        CGFloat optW = floor((menuW - btnInset * 2.0 - btnGap * 3.0) / 4.0);
        self.layoutHybridBtn.frame  = CGRectMake(btnInset, btnInset, optW, rowH);
        self.layoutDualBtn.frame    = CGRectMake(btnInset + (optW + btnGap) * 1.0, btnInset, optW, rowH);
        self.layoutSingleBtn.frame  = CGRectMake(btnInset + (optW + btnGap) * 2.0, btnInset, optW, rowH);
        self.layoutStandbyBtn.frame = CGRectMake(btnInset + (optW + btnGap) * 3.0, btnInset, optW, rowH);

        self.layoutMenuRowDivider.hidden = (pCount == 0);
        if (pCount > 0) {
            CGFloat divY = btnInset + rowH + 4.0;
            self.layoutMenuRowDivider.frame = CGRectMake(btnInset + 4.0, divY, menuW - (btnInset + 4.0) * 2.0, 1.0);
            CGFloat row2Y = divY + 5.0;
            CGFloat pBtnW = floor((menuW - btnInset * 2.0 - btnGap * (CGFloat)(pCount - 1)) / (CGFloat)pCount);
            for (NSInteger i = 0; i < kCPSMaxFavoritePresets; i++) {
                UIButton *pBtn = self.presetMenuButtons[(NSUInteger)i];
                if (i < pCount) {
                    CPSFavoritePreset *p = presets[(NSUInteger)i];
                    pBtn.hidden = NO;
                    [pBtn setTitle:[NSString stringWithFormat:@" %@", p.name ?: @"Mẫu"] forState:UIControlStateNormal];
                    pBtn.frame = CGRectMake(btnInset + (pBtnW + btnGap) * (CGFloat)i, row2Y, pBtnW, rowH);
                } else {
                    pBtn.hidden = YES;
                }
            }
        } else {
            for (UIButton *pBtn in self.presetMenuButtons) {
                pBtn.hidden = YES;
            }
        }
        [self updateLayoutMenuSelectionStyles];

        // Glass-Pill Traffic Alert HUD (always floats above Home, Standby & Split screens when enabled)
        BOOL showHUD = prefs.hudEnabled;
        self.trafficHUDView.hidden = !showHUD;
        if (showHUD) {
            self.trafficHUDView.distanceOffsetMeters = prefs.hudDistanceOffsetMeters;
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
            if (showLayoutBtn) {
                CGRect hudRect = CGRectMake(cx - halfW, cy - halfH, hsz.width, hsz.height);
                CGRect btnGuard = CGRectInset(self.layoutButton.frame, -6.0, -4.0);
                if (CGRectIntersectsRect(hudRect, btnGuard)) {
                    cy = MIN(CGRectGetMaxY(full) - halfH - 4.0,
                             CGRectGetMaxY(self.layoutButton.frame) + halfH + 4.0);
                }
            }
            self.trafficHUDView.bounds = CGRectMake(0, 0, hsz.width, hsz.height);
            self.trafficHUDView.center = CGPointMake(cx, cy);
        }

        // Picker & Keyboard frames inside usable area (only if already created)
        if (_appPickerView) {
            CGFloat pInset = self.isDebugMainScreen ? 10.0 : 14.0;
            _appPickerView.frame = CGRectInset(usable, pInset, pInset);
        }
        if (_keyboardView) {
            CGFloat kbH = MIN(usable.size.height * 0.56, 210.0);
            _keyboardView.frame = CGRectMake(usable.origin.x + 8.0,
                                             CGRectGetMaxY(usable) - kbH - 6.0,
                                             MAX(200.0, usable.size.width - 16.0),
                                             kbH);
        }

        // Keep floating pill in visible bounds (fallback when Dock is disabled)
        CGRect pf = self.floatingPill.frame;
        pf.origin.x = MIN(MAX(pf.origin.x, usable.origin.x + 4.0), MAX(usable.origin.x + 4.0, CGRectGetMaxX(usable) - pf.size.width - 4.0));
        pf.origin.y = MIN(MAX(pf.origin.y, usable.origin.y + 4.0), MAX(usable.origin.y + 4.0, CGRectGetMaxY(usable) - pf.size.height - 4.0));
        self.floatingPill.frame = pf;

        // Z-ordering: Backdrop/Mask/Standby -> Panes & Widget Cards -> Divider & Swap & NativeSwitch -> UnifiedHome -> Edge Strip -> CinemaBar -> Dock -> HUD Pill -> Layout Pill & Menu -> Picker/Keyboard -> Simulator Close Button
        if (!self.bentoNativeMaskView.hidden) [self.canvasView bringSubviewToFront:self.bentoNativeMaskView];
        if (!self.bentoBackdropView.hidden) [self.canvasView bringSubviewToFront:self.bentoBackdropView];
        if (_standbyView && !_standbyView.hidden) [self.canvasView bringSubviewToFront:_standbyView];
        if (!self.leftPane.view.hidden) [self.canvasView bringSubviewToFront:self.leftPane.view];
        if (!self.rightPane.view.hidden) [self.canvasView bringSubviewToFront:self.rightPane.view];
        if (!self.bottomPane.view.hidden) [self.canvasView bringSubviewToFront:self.bottomPane.view];
        if (_widgetCardA && !_widgetCardA.hidden) [self.canvasView bringSubviewToFront:_widgetCardA];
        if (_widgetCardB && !_widgetCardB.hidden) [self.canvasView bringSubviewToFront:_widgetCardB];
        if (showDivider) {
            [self.canvasView bringSubviewToFront:self.dividerView];
            [self.canvasView bringSubviewToFront:self.dividerSwapButton];
        }
        if (showNativeEmptyAdd) [self.canvasView bringSubviewToFront:self.nativeEmptyAddButton];
        if (showNativeSwitch) [self.canvasView bringSubviewToFront:self.nativeSwitchButton];
        if (self.unifiedHomeVisible) [self.canvasView bringSubviewToFront:self.unifiedHomeView];
        if (dockIsAutoHidden) [self.canvasView bringSubviewToFront:self.dockEdgeRevealStrip];
        if (showDock) [self.canvasView bringSubviewToFront:self.dockView];
        if (showHUD) [self.canvasView bringSubviewToFront:self.trafficHUDView];
        if (showFallbackPill) [self.canvasView bringSubviewToFront:self.floatingPill];
        if (showLayoutBtn) [self.canvasView bringSubviewToFront:self.layoutButton];
        if (self.layoutMenuVisible) {
            [self.canvasView bringSubviewToFront:self.layoutMenuBackdrop];
            [self.canvasView bringSubviewToFront:self.layoutButton];
            [self.canvasView bringSubviewToFront:self.layoutMenuView];
        }
        if (self.pickerVisible && _appPickerView) [self.canvasView bringSubviewToFront:_appPickerView];
        if (self.keyboardVisible && _keyboardView) [self.canvasView bringSubviewToFront:_keyboardView];
        if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];
    };

    if (animated) {
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:apply completion:nil];
    } else {
        apply();
    }
}

#pragma mark - Auto-Hide Chrome Controls ("Bố cục", "Đổi app", Divider & "⇄") & Auto-Hide Edge-Swipe Dock

- (void)handleAnyScreenTouch {
    NSTimeInterval now = CACurrentMediaTime();
    if (self.chromeControlsVisible && (now - self.lastTouchNotifyTS) < 0.30) {
        return;
    }
    self.lastTouchNotifyTS = now;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf revealChromeControlsAnimated:YES];
    });
}

- (void)revealChromeControlsAnimated:(BOOL)animated {
    [self setChromeControlsVisible:YES animated:animated];
    [self scheduleChromeAutoHideAfter:4.0];
}

- (void)setChromeControlsVisible:(BOOL)visible animated:(BOOL)animated {
    _chromeControlsVisible = visible;
    BOOL showLayoutBtn = (!self.cinemaFullscreenActive && !self.pickerVisible);
    BOOL hasNativeHalf = (self.layoutMode == CPSLayoutModeHybridLeftNative || self.layoutMode == CPSLayoutModeBento3);
    BOOL hasSplitDiv = (hasNativeHalf || self.layoutMode == CPSLayoutModeDualSplit);
    BOOL showDivider = (hasSplitDiv && !self.unifiedHomeVisible && !self.cinemaFullscreenActive && !self.pickerVisible);
    BOOL showNativeBtn = (hasNativeHalf && !self.isDebugMainScreen && !self.unifiedHomeVisible && !self.cinemaFullscreenActive && !self.pickerVisible);
    BOOL showNativeEmptyAdd = (showNativeBtn && !self.nativeCarPlayShowingApp);
    BOOL divVis = showDivider && (visible || self.isDraggingDivider);

    self.layoutButton.userInteractionEnabled = (showLayoutBtn && visible);
    self.nativeSwitchButton.userInteractionEnabled = (showNativeBtn && visible);
    self.nativeEmptyAddButton.userInteractionEnabled = (showNativeEmptyAdd && visible);
    self.dividerView.userInteractionEnabled = divVis;
    self.dividerSwapButton.userInteractionEnabled = divVis;

    CGFloat layoutAlpha = (showLayoutBtn && visible) ? 1.0 : 0.0;
    CGFloat nativeAlpha = (showNativeBtn && visible) ? 1.0 : 0.0;
    CGFloat nativeEmptyAlpha = (showNativeEmptyAdd && visible) ? 1.0 : 0.0;
    CGFloat divAlpha = divVis ? 1.0 : 0.0;

    void (^applyAlpha)(void) = ^{
        self.layoutButton.alpha = layoutAlpha;
        self.nativeSwitchButton.alpha = nativeAlpha;
        self.nativeEmptyAddButton.alpha = nativeEmptyAlpha;
        self.dividerView.alpha = divAlpha;
        self.dividerSwapButton.alpha = divAlpha;
    };

    if (animated) {
        [UIView animateWithDuration:(visible ? 0.18 : 0.26)
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:applyAlpha
                         completion:nil];
    } else {
        applyAlpha();
    }

    [self.leftPane setChromeHidden:!visible animated:animated];
    [self.rightPane setChromeHidden:!visible animated:animated];
    [self.bottomPane setChromeHidden:!visible animated:animated];
    if (_widgetCardA) [_widgetCardA setChromeHidden:!visible animated:animated];
    if (_widgetCardB) [_widgetCardB setChromeHidden:!visible animated:animated];
}

- (void)scheduleChromeAutoHideAfter:(NSTimeInterval)delay {
    [self.chromeAutoHideTimer invalidate];
    self.chromeAutoHideTimer = nil;
    if (self.layoutMenuVisible || self.pickerVisible || self.isDraggingDivider) return;
    __weak typeof(self) weakSelf = self;
    self.chromeAutoHideTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(__unused NSTimer *t) {
        if (!weakSelf || weakSelf.layoutMenuVisible || weakSelf.pickerVisible || weakSelf.isDraggingDivider) return;
        [weakSelf setChromeControlsVisible:NO animated:YES];
    }];
}

- (void)scheduleDockAutoHideAfter:(NSTimeInterval)delay {
    [self.dockAutoHideTimer invalidate];
    self.dockAutoHideTimer = nil;
    if (![self isEffectiveDockAutoHideEnabled] || self.cinemaFullscreenActive) return;
    if (self.layoutMenuVisible || self.pickerVisible) return;
    __weak typeof(self) weakSelf = self;
    self.dockAutoHideTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(__unused NSTimer *t) {
        if (!weakSelf) return;
        if (![weakSelf isEffectiveDockAutoHideEnabled] || weakSelf.cinemaFullscreenActive) return;
        if (weakSelf.layoutMenuVisible || weakSelf.pickerVisible) return;
        [weakSelf setDockAutoHidden:YES animated:YES];
    }];
}

- (void)setDockAutoHidden:(BOOL)hidden animated:(BOOL)animated {
    BOOL effAutoHide = [self isEffectiveDockAutoHideEnabled];
    if (hidden && !effAutoHide) {
        hidden = NO;
    }
    if (self.dockAutoHidden == hidden) {
        if (!hidden && effAutoHide) {
            [self scheduleDockAutoHideAfter:4.0];
        }
        return;
    }
    self.dockAutoHidden = hidden;
    if (hidden) {
        [self.dockAutoHideTimer invalidate];
        self.dockAutoHideTimer = nil;
    } else if (effAutoHide) {
        [self scheduleDockAutoHideAfter:4.0];
    }
    [self relayoutAnimated:animated];
}

- (void)handleDockEdgeTap {
    if (self.dockAutoHidden) {
        [self setDockAutoHidden:NO animated:YES];
    }
}

- (void)handleDockEdgePan:(UIPanGestureRecognizer *)pan {
    if (!self.dockAutoHidden) return;
    if (pan.state != UIGestureRecognizerStateChanged && pan.state != UIGestureRecognizerStateEnded) return;
    CGPoint tr = [pan translationInView:self.canvasView];
    CPSDockPosition pos = [CPSPreferences sharedInstance].dockPosition;
    BOOL inward = NO;
    switch (pos) {
        case CPSDockPositionLeft:   inward = (tr.x >= 18.0); break;
        case CPSDockPositionRight:  inward = (tr.x <= -18.0); break;
        case CPSDockPositionTop:    inward = (tr.y >= 18.0); break;
        case CPSDockPositionBottom: inward = (tr.y <= -18.0); break;
    }
    if (inward) {
        [pan setTranslation:CGPointZero inView:self.canvasView];
        [self setDockAutoHidden:NO animated:YES];
    }
}

- (void)handleDockDismissPan:(UIPanGestureRecognizer *)pan {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (![self isEffectiveDockAutoHideEnabled] || self.dockAutoHidden) return;
    if (pan.state != UIGestureRecognizerStateChanged && pan.state != UIGestureRecognizerStateEnded) return;
    CGPoint tr = [pan translationInView:self.canvasView];
    BOOL outward = NO;
    switch (prefs.dockPosition) {
        case CPSDockPositionLeft:   outward = (tr.x <= -18.0); break;
        case CPSDockPositionRight:  outward = (tr.x >= 18.0); break;
        case CPSDockPositionTop:    outward = (tr.y <= -18.0); break;
        case CPSDockPositionBottom: outward = (tr.y >= 18.0); break;
    }
    if (outward) {
        [pan setTranslation:CGPointZero inView:self.canvasView];
        [self setDockAutoHidden:YES animated:YES];
    }
}

#pragma mark - Visibility, Cinema, Layout Menu, Picker & Keyboard

- (void)show {
    self.nativeWindow.hidden = NO;
    self.nativeWindow.alpha = 1.0;
    if (self.isDebugMainScreen) {
        [self syncDebugLandscapeCanvasLayout];
    }
    [self relayoutAnimated:NO];
    [self revealChromeControlsAnimated:NO];
    if ([self isEffectiveDockAutoHideEnabled]) {
        [self scheduleDockAutoHideAfter:4.5];
    }
}

- (void)hideAndDestroy {
    [self.layoutMenuAutoHideTimer invalidate];
    self.layoutMenuAutoHideTimer = nil;
    [self.chromeAutoHideTimer invalidate];
    self.chromeAutoHideTimer = nil;
    [self.dockAutoHideTimer invalidate];
    self.dockAutoHideTimer = nil;
    [self dismissLayoutMenu];
    [self hideKeyboard];
    [self.dockView stopTimers];
    [self.trafficHUDView stopTimers];
    [_widgetCardA stopTimers];
    [_widgetCardB stopTimers];
    [_standbyView stopTimers];
    [self.leftPane teardown];
    [self.rightPane teardown];
    [self.bottomPane teardown];
    self.nativeWindow.hidden = YES;
    self.nativeWindow = nil;
}

- (void)setCinemaFullscreen:(BOOL)fullscreen animated:(BOOL)animated {
    if (self.layoutMode != CPSLayoutModeSingle) return;
    [self dismissLayoutMenu];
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

- (void)updateLayoutMenuSelectionStyles {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    BOOL presetActive = (self.activePresetIndex >= 0 && !self.unifiedHomeVisible && self.layoutMode != CPSLayoutModeOff);
    BOOL isStandbyActive = !presetActive && !self.unifiedHomeVisible && (self.layoutMode == CPSLayoutModeStandby);
    BOOL isHybridActive = !presetActive && !isStandbyActive && ((self.layoutMode == CPSLayoutModeHybridLeftNative) ||
                          (self.layoutMode == CPSLayoutModeOff && prefs.defaultLayoutMode == CPSLayoutModeHybridLeftNative));
    BOOL isDualActive   = !presetActive && !isStandbyActive && ((self.layoutMode == CPSLayoutModeDualSplit) ||
                          (self.layoutMode == CPSLayoutModeOff && prefs.defaultLayoutMode == CPSLayoutModeDualSplit));
    BOOL isSingleActive = !presetActive && !isStandbyActive && ((self.layoutMode == CPSLayoutModeSingle) ||
                          (self.layoutMode == CPSLayoutModeOff && prefs.defaultLayoutMode == CPSLayoutModeSingle));

    if (isHybridActive) {
        self.layoutHybridBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.72 blue:0.48 alpha:0.92];
        [self.layoutHybridBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.layoutHybridBtn.tintColor = [UIColor whiteColor];
    } else {
        self.layoutHybridBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        [self.layoutHybridBtn setTitleColor:[UIColor colorWithWhite:0.90 alpha:0.92] forState:UIControlStateNormal];
        self.layoutHybridBtn.tintColor = [UIColor colorWithRed:0.32 green:0.90 blue:0.70 alpha:0.95];
    }

    if (isDualActive) {
        self.layoutDualBtn.backgroundColor = [UIColor colorWithRed:0.42 green:0.34 blue:0.94 alpha:0.94];
        [self.layoutDualBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.layoutDualBtn.tintColor = [UIColor whiteColor];
    } else {
        self.layoutDualBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        [self.layoutDualBtn setTitleColor:[UIColor colorWithWhite:0.90 alpha:0.92] forState:UIControlStateNormal];
        self.layoutDualBtn.tintColor = [UIColor colorWithRed:0.68 green:0.60 blue:1.0 alpha:0.95];
    }

    if (isSingleActive) {
        self.layoutSingleBtn.backgroundColor = [UIColor colorWithRed:0.06 green:0.48 blue:0.96 alpha:0.94];
        [self.layoutSingleBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.layoutSingleBtn.tintColor = [UIColor whiteColor];
    } else {
        self.layoutSingleBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        [self.layoutSingleBtn setTitleColor:[UIColor colorWithWhite:0.90 alpha:0.92] forState:UIControlStateNormal];
        self.layoutSingleBtn.tintColor = [UIColor colorWithRed:0.42 green:0.74 blue:1.0 alpha:0.95];
    }

    if (isStandbyActive) {
        self.layoutStandbyBtn.backgroundColor = [UIColor colorWithRed:0.08 green:0.66 blue:0.90 alpha:0.96];
        [self.layoutStandbyBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.layoutStandbyBtn.tintColor = [UIColor whiteColor];
    } else {
        self.layoutStandbyBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        [self.layoutStandbyBtn setTitleColor:[UIColor colorWithWhite:0.90 alpha:0.92] forState:UIControlStateNormal];
        self.layoutStandbyBtn.tintColor = [UIColor colorWithRed:0.36 green:0.86 blue:1.0 alpha:0.95];
    }

    for (NSInteger i = 0; i < (NSInteger)self.presetMenuButtons.count; i++) {
        UIButton *pBtn = self.presetMenuButtons[(NSUInteger)i];
        if (pBtn.hidden) continue;
        BOOL selected = (presetActive && self.activePresetIndex == i);
        if (selected) {
            pBtn.backgroundColor = [UIColor colorWithRed:0.10 green:0.44 blue:0.88 alpha:0.96];
            pBtn.layer.borderWidth = 1.0;
            pBtn.layer.borderColor = [UIColor colorWithRed:0.46 green:0.82 blue:1.0 alpha:0.92].CGColor;
            [pBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            pBtn.tintColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.32 alpha:1.0];
        } else {
            pBtn.backgroundColor = [UIColor colorWithRed:0.08 green:0.16 blue:0.30 alpha:0.78];
            pBtn.layer.borderWidth = 0.8;
            pBtn.layer.borderColor = [UIColor colorWithRed:0.28 green:0.60 blue:0.98 alpha:0.40].CGColor;
            [pBtn setTitleColor:[UIColor colorWithWhite:0.92 alpha:0.96] forState:UIControlStateNormal];
            pBtn.tintColor = [UIColor colorWithRed:0.98 green:0.78 blue:0.24 alpha:0.96];
        }
    }

    if (self.layoutMenuVisible) {
        self.layoutButton.backgroundColor = [UIColor colorWithRed:0.09 green:0.20 blue:0.28 alpha:0.94];
        self.layoutButton.layer.borderColor = [UIColor colorWithRed:0.36 green:0.94 blue:0.74 alpha:0.95].CGColor;
    } else {
        self.layoutButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.15 alpha:0.84];
        self.layoutButton.layer.borderColor = [UIColor colorWithRed:0.30 green:0.84 blue:0.66 alpha:0.62].CGColor;
    }
}

- (void)handleLayoutButtonTap {
    if (self.layoutMenuVisible) {
        [self dismissLayoutMenu];
    } else {
        [self presentLayoutMenu];
    }
}

- (void)presentLayoutMenu {
    if (self.pickerVisible) [self dismissAppPicker];
    if (self.keyboardVisible) [self hideKeyboard];
    [self.chromeAutoHideTimer invalidate];
    self.chromeAutoHideTimer = nil;
    [self.dockAutoHideTimer invalidate];
    self.dockAutoHideTimer = nil;
    self.layoutMenuVisible = YES;
    [self setChromeControlsVisible:YES animated:NO];
    [self relayoutAnimated:NO];
    self.layoutMenuBackdrop.hidden = NO;
    self.layoutMenuView.hidden = NO;
    [self.canvasView bringSubviewToFront:self.layoutMenuBackdrop];
    [self.canvasView bringSubviewToFront:self.layoutButton];
    [self.canvasView bringSubviewToFront:self.layoutMenuView];
    if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];

    self.layoutMenuView.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.layoutMenuView.alpha = 1.0;
        self.layoutMenuView.transform = CGAffineTransformIdentity;
    } completion:nil];

    [self.layoutMenuAutoHideTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.layoutMenuAutoHideTimer = [NSTimer scheduledTimerWithTimeInterval:6.0 repeats:NO block:^(__unused NSTimer *t) {
        [weakSelf dismissLayoutMenu];
    }];
}

- (void)dismissLayoutMenu {
    [self.layoutMenuAutoHideTimer invalidate];
    self.layoutMenuAutoHideTimer = nil;
    if (!self.layoutMenuVisible && self.layoutMenuView.hidden) return;
    self.layoutMenuVisible = NO;
    self.layoutMenuBackdrop.hidden = YES;
    [self updateLayoutMenuSelectionStyles];
    [UIView animateWithDuration:0.14 animations:^{
        self.layoutMenuView.alpha = 0.0;
        self.layoutMenuView.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(__unused BOOL finished) {
        if (!self.layoutMenuVisible) {
            self.layoutMenuView.hidden = YES;
            self.layoutMenuView.transform = CGAffineTransformIdentity;
        }
    }];
    [self scheduleChromeAutoHideAfter:4.0];
    if (!self.dockAutoHidden && [self isEffectiveDockAutoHideEnabled]) {
        [self scheduleDockAutoHideAfter:4.0];
    }
}

- (void)handleSelectHybridLayout {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectLayoutModeFromMenu:)]) {
        [self.delegate splitRootWindow:self didSelectLayoutModeFromMenu:CPSLayoutModeHybridLeftNative];
    }
}

- (void)handleSelectDualLayout {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectLayoutModeFromMenu:)]) {
        [self.delegate splitRootWindow:self didSelectLayoutModeFromMenu:CPSLayoutModeDualSplit];
    }
}

- (void)handleSelectSingleLayout {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectLayoutModeFromMenu:)]) {
        [self.delegate splitRootWindow:self didSelectLayoutModeFromMenu:CPSLayoutModeSingle];
    }
}

- (void)handleSelectStandbyLayout {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectLayoutModeFromMenu:)]) {
        [self.delegate splitRootWindow:self didSelectLayoutModeFromMenu:CPSLayoutModeStandby];
    }
}

- (void)handleSelectPresetButton:(UIButton *)sender {
    NSInteger idx = sender.tag;
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectFavoritePresetAtIndex:)]) {
        [self.delegate splitRootWindow:self didSelectFavoritePresetAtIndex:idx];
    }
}

- (void)presentAppPickerForTarget:(CPSPickerTarget)target {
    [self dismissLayoutMenu];
    [self.chromeAutoHideTimer invalidate];
    self.chromeAutoHideTimer = nil;
    [self.dockAutoHideTimer invalidate];
    self.dockAutoHideTimer = nil;

    CGRect full = CGRectIsEmpty(self.carFullBounds) ? self.canvasView.bounds : self.carFullBounds;
    CGRect usable = [self usableRectForFullBounds:full dockFrameOut:NULL];
    CGFloat pInset = self.isDebugMainScreen ? 10.0 : 14.0;
    self.appPickerView.frame = CGRectInset(usable, pInset, pInset);
    self.appPickerView.nativeCarPlayBundleIDs = self.nativeCarPlayBundleIDs;
    self.appPickerView.hybridNativeOnRight = self.hybridNativeOnRight;
    self.appPickerView.allowSwapAction = (self.layoutMode == CPSLayoutModeHybridLeftNative ||
                                          self.layoutMode == CPSLayoutModeDualSplit ||
                                          self.layoutMode == CPSLayoutModeBento3);
    self.appPickerView.allowWidgetCards = (target != CPSPickerTargetHybridNative && target != CPSPickerTargetFull);
    self.appPickerView.filterMode = (target == CPSPickerTargetHybridNative)
        ? CPSAppPickerFilterNativeCarPlay
        : CPSAppPickerFilterUIPhone;
    self.appPickerView.selectedTarget = target;
    [self.appPickerView reloadInstalledApps];

    self.pickerVisible = YES;
    self.layoutButton.hidden = YES;
    self.nativeSwitchButton.hidden = YES;
    self.nativeEmptyAddButton.hidden = YES;
    self.dividerView.alpha = 0.0;
    self.dividerView.userInteractionEnabled = NO;
    self.dividerSwapButton.alpha = 0.0;
    self.dividerSwapButton.userInteractionEnabled = NO;
    self.appPickerView.hidden = NO;
    [self.canvasView bringSubviewToFront:self.appPickerView];
    if (!self.floatingPill.hidden) [self.canvasView bringSubviewToFront:self.floatingPill];
    if (self.debugCloseButton) [self.canvasView bringSubviewToFront:self.debugCloseButton];
    [UIView animateWithDuration:0.18 animations:^{ self.appPickerView.alpha = 1.0; }];
}

- (void)dismissAppPicker {
    BOOL wasVisible = self.pickerVisible;
    self.pickerVisible = NO;
    if (!self.cinemaFullscreenActive) {
        self.layoutButton.hidden = NO;
    }
    BOOL hasNativeHalf = (self.layoutMode == CPSLayoutModeHybridLeftNative || self.layoutMode == CPSLayoutModeBento3);
    if (hasNativeHalf && !self.isDebugMainScreen && !self.unifiedHomeVisible && !self.cinemaFullscreenActive) {
        self.nativeSwitchButton.hidden = NO;
        self.nativeEmptyAddButton.hidden = self.nativeCarPlayShowingApp;
    }
    if (_appPickerView && (wasVisible || !_appPickerView.hidden)) {
        [UIView animateWithDuration:0.16 animations:^{
            self->_appPickerView.alpha = 0.0;
        } completion:^(__unused BOOL f) {
            if (!self.pickerVisible && self->_appPickerView) {
                self->_appPickerView.hidden = YES;
                [self->_appPickerView clearTransientApps];
            }
        }];
    }
    if (wasVisible) {
        [self revealChromeControlsAnimated:YES];
        if (!self.dockAutoHidden && [self isEffectiveDockAutoHideEnabled]) {
            [self scheduleDockAutoHideAfter:3.5];
        }
    }
}

- (void)showKeyboardForBundleID:(NSString *)bundleID appName:(NSString *)appName previewText:(NSString *)text {
    [self dismissLayoutMenu];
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
    if (!self.keyboardVisible || !_keyboardView || ![_keyboardView.targetBundleID isEqualToString:bundleID]) return;
    [_keyboardView updateTargetName:self.keyboardTargetName previewText:text];
}

- (void)hideKeyboard {
    self.keyboardVisible = NO;
    if (_keyboardView) {
        _keyboardView.hidden = YES;
    }
}

#pragma mark - Gestures

- (void)handleNativeSwitchTap {
    [self presentAppPickerForTarget:CPSPickerTargetHybridNative];
}

- (void)handleDividerSwapTap {
    [self revealChromeControlsAnimated:YES];
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidRequestSwapPanes:)]) {
        [self.delegate splitRootWindowDidRequestSwapPanes:self];
    }
}

- (void)handlePillTap {
    [self dismissLayoutMenu];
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
    CGFloat ratio = MIN(MAX((loc.x - usable.origin.x) / usable.size.width, 0.30), 0.72);

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        self.isDraggingDivider = NO;
        CGFloat snaps[] = {0.40, 0.50, 0.58, 0.65};
        CGFloat best = ratio;
        CGFloat bestDist = 0.045;
        for (int i = 0; i < 4; i++) {
            CGFloat dist = fabs(ratio - snaps[i]);
            if (dist < bestDist) { bestDist = dist; best = snaps[i]; }
        }
        self.leftPane.liveDragPreview = NO;
        self.rightPane.liveDragPreview = NO;
        self.bottomPane.liveDragPreview = NO;
        self.splitRatio = best;
        [self relayoutAnimated:YES];
        [self scheduleChromeAutoHideAfter:4.0];
        if ([self.delegate respondsToSelector:@selector(splitRootWindow:didChangeSplitRatio:)]) {
            [self.delegate splitRootWindow:self didChangeSplitRatio:self.splitRatio];
        }
    } else {
        self.isDraggingDivider = YES;
        [self.chromeAutoHideTimer invalidate];
        self.chromeAutoHideTimer = nil;
        self.leftPane.liveDragPreview = YES;
        self.rightPane.liveDragPreview = YES;
        self.bottomPane.liveDragPreview = YES;
        self.splitRatio = ratio;
        [self relayoutAnimated:NO];
    }
}

- (void)handleDividerDoubleTap:(UITapGestureRecognizer *)tap {
    [self handleDividerSwapTap];
}

#pragma mark - CPSBentoWidgetCardViewDelegate

- (void)bentoWidgetCardDidInteract:(__unused CPSBentoWidgetCardView *)cardView {
    [self handleAnyScreenTouch];
}

- (void)bentoWidgetCardDidTapSwitchSlot:(CPSBentoWidgetCardView *)cardView {
    CPSPickerTarget target = CPSPickerTargetBentoTop;
    if (self.layoutMode == CPSLayoutModeStandby) {
        target = CPSPickerTargetStandbyBottom;
    } else if (self.layoutMode == CPSLayoutModeBento3) {
        target = (cardView.slotTag == 2) ? CPSPickerTargetBentoBottom : CPSPickerTargetBentoTop;
    } else if (self.layoutMode == CPSLayoutModeHybridLeftNative) {
        target = CPSPickerTargetHybridRight;
    } else {
        target = (cardView.slotTag == 2) ? CPSPickerTargetRight : CPSPickerTargetLeft;
    }
    [self presentAppPickerForTarget:target];
}

#pragma mark - CPSStandbyViewDelegate

- (void)standbyViewDidInteract:(__unused CPSStandbyView *)standbyView {
    [self handleAnyScreenTouch];
}

- (void)standbyViewDidRequestToggleDock:(__unused CPSStandbyView *)standbyView {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    if (!prefs.dockEnabled) return;
    if (self.dockAutoHidden) {
        self.standbyDockCollapsed = NO;
        [self setDockAutoHidden:NO animated:YES];
    } else {
        self.standbyDockCollapsed = YES;
        [self setDockAutoHidden:YES animated:YES];
    }
}

- (void)standbyView:(__unused CPSStandbyView *)standbyView didChangeThemeIndex:(NSInteger)themeIndex {
    [[CPSPreferences sharedInstance] updateValue:@(themeIndex) forKey:@"standbyThemeIndex"];
}

- (void)standbyView:(__unused CPSStandbyView *)standbyView didToggleLights:(BOOL)lightsEnabled {
    [[CPSPreferences sharedInstance] updateValue:@(lightsEnabled) forKey:@"standbyLightsEnabled"];
}

- (void)standbyView:(__unused CPSStandbyView *)standbyView didToggleMotion3D:(BOOL)motion3DEnabled {
    [[CPSPreferences sharedInstance] updateValue:@(motion3DEnabled) forKey:@"standbyMotion3DEnabled"];
}

- (void)standbyView:(__unused CPSStandbyView *)standbyView didToggleCustomPhoto:(BOOL)useCustomPhoto {
    [[CPSPreferences sharedInstance] updateValue:@(useCustomPhoto) forKey:@"standbyUseCustomCarPhoto"];
}

#pragma mark - CPSAppPickerViewDelegate

- (void)appPicker:(CPSAppPickerView *)picker didSelectBundleID:(NSString *)bid displayName:(NSString *)name target:(CPSPickerTarget)target {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectBundleID:displayName:target:)]) {
        [self.delegate splitRootWindow:self didSelectBundleID:bid displayName:name target:target];
    }
}

- (void)appPicker:(CPSAppPickerView *)picker didSelectWidgetKind:(CPSPresetSlotKind)widgetKind target:(CPSPickerTarget)target {
    [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didSelectWidgetKind:target:)]) {
        [self.delegate splitRootWindow:self didSelectWidgetKind:widgetKind target:target];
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
    [self dismissLayoutMenu];
    if (self.pickerVisible) [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didTapDockAppBundleID:displayName:)]) {
        [self.delegate splitRootWindow:self didTapDockAppBundleID:bundleID displayName:displayName];
    }
    if (!self.dockAutoHidden && [self isEffectiveDockAutoHideEnabled]) {
        [self scheduleDockAutoHideAfter:3.0];
    }
}

- (void)dockView:(CPSCustomDockView *)dock didLongPressAppBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    [self dismissLayoutMenu];
    if (self.pickerVisible) [self dismissAppPicker];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didLongPressDockAppBundleID:displayName:)]) {
        [self.delegate splitRootWindow:self didLongPressDockAppBundleID:bundleID displayName:displayName];
    }
    if (!self.dockAutoHidden && [self isEffectiveDockAutoHideEnabled]) {
        [self scheduleDockAutoHideAfter:3.0];
    }
}

- (void)dockViewDidTapHome:(CPSCustomDockView *)dock {
    [self dismissLayoutMenu];
    if (self.pickerVisible) [self dismissAppPicker];
    if (self.keyboardVisible) [self hideKeyboard];
    if ([self.delegate respondsToSelector:@selector(splitRootWindowDidTapDockHome:)]) {
        [self.delegate splitRootWindowDidTapDockHome:self];
    }
    if (!self.dockAutoHidden && [self isEffectiveDockAutoHideEnabled]) {
        [self scheduleDockAutoHideAfter:3.5];
    }
}

- (void)dockViewDidLongPressHome:(CPSCustomDockView *)dock {
    [self handlePillTap];
}

#pragma mark - CPSUnifiedHomeViewDelegate

- (void)unifiedHomeView:(CPSUnifiedHomeView *)home
  didTapAppWithBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
        isNativeCarPlay:(BOOL)isNativeCarPlay {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didTapUnifiedHomeAppBundleID:displayName:isNativeCarPlay:)]) {
        [self.delegate splitRootWindow:self
          didTapUnifiedHomeAppBundleID:bundleID
                           displayName:displayName
                       isNativeCarPlay:isNativeCarPlay];
    }
}

- (void)unifiedHomeView:(CPSUnifiedHomeView *)home
didChooseTargetForBundleID:(NSString *)bundleID
            displayName:(NSString *)displayName
                 target:(CPSPickerTarget)target
          launchNative:(BOOL)launchNative {
    [self dismissLayoutMenu];
    if ([self.delegate respondsToSelector:@selector(splitRootWindow:didChooseUnifiedHomeTargetForBundleID:displayName:target:launchNative:)]) {
        [self.delegate splitRootWindow:self
 didChooseUnifiedHomeTargetForBundleID:bundleID
                           displayName:displayName
                                target:target
                          launchNative:launchNative];
    }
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
