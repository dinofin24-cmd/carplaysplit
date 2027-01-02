#import "CPSPaneController.h"
#import "CPSPreferences.h"

@interface CPSPaneController ()
@property (nonatomic, assign, readwrite) CPSPaneSide side;
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, copy, readwrite) NSString *displayName;
@property (nonatomic, strong, readwrite) UIView *view;
@property (nonatomic, strong, readwrite) CPSSceneHost *sceneHost;

@property (nonatomic, strong) UIButton *switchButton;
@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *pickAppButton;
@property (nonatomic, strong) UIButton *retryButton;
@end

@implementation CPSPaneController

- (instancetype)initWithSide:(CPSPaneSide)side {
    self = [super init];
    if (self) {
        _side = side;
        _orientation = UIInterfaceOrientationPortrait;
        _scalingMode = [CPSPreferences sharedInstance].preferNativeSceneResize
            ? CPSScalingModeNativeResize : CPSScalingModeAspectScale;
        _zoomScale = 1.0;
        [self buildViews];
    }
    return self;
}

- (void)buildViews {
    _view = [[UIView alloc] initWithFrame:CGRectZero];
    _view.backgroundColor = [UIColor blackColor];
    _view.clipsToBounds = YES;
    _view.layer.cornerRadius = 0.0;
    _view.layer.borderWidth = 0.0;

    // Full-height hosted app container (no cluttered top header bar)
    _contentContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _contentContainer.backgroundColor = [UIColor blackColor];
    _contentContainer.clipsToBounds = YES;
    [_view addSubview:_contentContainer];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 2;
    _statusLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    _statusLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    _statusLabel.text = (_side == CPSPaneSideLeft) ? @"Ô Trái đang trống" : @"Ô Phải đang trống";
    [_contentContainer addSubview:_statusLabel];

    _pickAppButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_pickAppButton setTitle:@"+ Thêm App UI Phone" forState:UIControlStateNormal];
    [_pickAppButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _pickAppButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    _pickAppButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    _pickAppButton.titleLabel.minimumScaleFactor = 0.78;
    _pickAppButton.contentEdgeInsets = UIEdgeInsetsMake(0, 12.0, 0, 12.0);
    _pickAppButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.54 blue:0.96 alpha:0.94];
    _pickAppButton.layer.cornerRadius = 18.0;
    _pickAppButton.layer.borderWidth = 1.0;
    _pickAppButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [_pickAppButton addTarget:self action:@selector(handleSwitch) forControlEvents:UIControlEventTouchUpInside];
    [_contentContainer addSubview:_pickAppButton];

    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_retryButton setTitle:@"Mở lại" forState:UIControlStateNormal];
    [_retryButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _retryButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    _retryButton.backgroundColor = [UIColor systemBlueColor];
    _retryButton.layer.cornerRadius = 8.0;
    _retryButton.hidden = YES;
    [_retryButton addTarget:self action:@selector(handleRetry) forControlEvents:UIControlEventTouchUpInside];
    [_contentContainer addSubview:_retryButton];

    UITapGestureRecognizer *focusTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleFocus:)];
    focusTap.cancelsTouchesInView = NO;
    [_contentContainer addGestureRecognizer:focusTap];

    // Single floating Switch App button anchored to the top-right corner of each pane
    _switchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold];
    [_switchButton setImage:[UIImage systemImageNamed:@"square.grid.2x2.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    _switchButton.tintColor = [UIColor colorWithRed:0.56 green:0.90 blue:1.0 alpha:0.98];
    _switchButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.08 blue:0.13 alpha:0.74];
    _switchButton.layer.borderWidth = 1.0;
    _switchButton.layer.borderColor = [UIColor colorWithRed:0.42 green:0.76 blue:1.0 alpha:0.58].CGColor;
    _switchButton.clipsToBounds = YES;
    [_switchButton addTarget:self action:@selector(handleSwitch) forControlEvents:UIControlEventTouchUpInside];

    UILongPressGestureRecognizer *closeLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleSwitchLongPress:)];
    closeLP.minimumPressDuration = 0.55;
    [_switchButton addGestureRecognizer:closeLP];
    [_view addSubview:_switchButton];
}

- (void)loadApplicationWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (!bundleID.length) return;
    if (self.sceneHost) {
        [self.sceneHost invalidateAndRestoreToPhone:YES];
        self.sceneHost = nil;
    }

    self.bundleIdentifier = bundleID;
    self.displayName = displayName.length ? displayName : bundleID;
    self.statusLabel.hidden = NO;
    self.pickAppButton.hidden = YES;
    self.retryButton.hidden = YES;
    self.statusLabel.text = [NSString stringWithFormat:@"Đang mở %@...", self.displayName];

    NSString *presID = [NSString stringWithFormat:@"CarPlaySplit-%ld-%@-%u", (long)self.side, bundleID, arc4random_uniform(99999)];
    self.sceneHost = [[CPSSceneHost alloc] initWithBundleIdentifier:bundleID presenterIdentifier:presID];
    self.sceneHost.delegate = self;
    self.sceneHost.orientation = self.orientation;
    self.sceneHost.scalingMode = self.scalingMode;
    self.sceneHost.zoomScale = self.zoomScale;
    self.sceneHost.youtubeIPad2ColMode = ([CPSPreferences sharedInstance].youtubeIPad2ColEnabled &&
                                          [bundleID isEqualToString:@"com.google.ios.youtube"]);
    self.sceneHost.dualSplitPane = self.dualSplitMode;
    self.sceneHost.singleScreenPane = self.singleScreenMode;

    [self.sceneHost attachToContainerView:self.contentContainer targetFrame:self.contentContainer.bounds];
    [self.view bringSubviewToFront:self.switchButton];
}

- (void)updateYouTubeWatchMode:(NSInteger)mode windowSize:(CGSize)winSize playerRect:(CGRect)playerRect {
    if (!self.sceneHost || ![self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]) return;
    self.sceneHost.youtubeWatchMode = mode;
    self.sceneHost.youtubeWatchWinSize = winSize;
    self.sceneHost.youtubeWatchPlayerRect = playerRect;
    if (self.sceneHost.isActive && !CGRectIsEmpty(self.contentContainer.bounds)) {
        self.sceneHost.singleScreenPane = self.singleScreenMode;
        self.sceneHost.dualSplitPane = self.dualSplitMode;
        [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                       orientation:self.orientation
                                         zoomScale:self.zoomScale
                                       scalingMode:self.scalingMode];
    }
}

- (void)updateFrame:(CGRect)frame {
    self.view.frame = frame;
    if (self.bentoCardStyle) {
        self.view.layer.cornerRadius = 14.0;
        self.view.layer.cornerCurve = kCACornerCurveContinuous;
        self.view.layer.borderWidth = 1.2;
        self.view.layer.borderColor = [UIColor colorWithRed:0.20 green:0.54 blue:0.98 alpha:0.55].CGColor;
    } else {
        self.view.layer.cornerRadius = 0.0;
        self.view.layer.borderWidth = 0.0;
    }

    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;

    self.contentContainer.frame = CGRectMake(0, 0, w, h);

    // Single Switch App button pinned at top-right corner of the pane (auto-hides until screen touch)
    self.switchButton.hidden = self.headerHidden;
    self.switchButton.alpha = (!self.headerHidden && !self.chromeHidden) ? 1.0 : 0.0;
    self.switchButton.userInteractionEnabled = (!self.headerHidden && !self.chromeHidden);
    if (!self.headerHidden && w > 24.0 && h > 24.0) {
        BOOL compact = (MIN(w, h) < 260.0);
        CGFloat btnSz = compact ? 26.0 : 30.0;
        CGFloat inset = compact ? 5.0 : 6.0;
        CGFloat rightPad = inset + MAX(0.0, self.topRightButtonExtraRightInset);
        self.switchButton.frame = CGRectMake(MAX(inset, w - btnSz - rightPad), inset, btnSz, btnSz);
        self.switchButton.layer.cornerRadius = btnSz * 0.5;
        [self.view bringSubviewToFront:self.switchButton];
    }

    CGFloat cw = self.contentContainer.bounds.size.width;
    CGFloat ch = self.contentContainer.bounds.size.height;
    CGFloat pickH = 36.0;
    CGFloat labelH = 22.0;
    CGFloat totalEmptyH = labelH + 10.0 + pickH;
    CGFloat startY = MAX(20.0, floor((ch - totalEmptyH) * 0.5));
    self.statusLabel.frame = CGRectMake(10.0, startY, MAX(0, cw - 20.0), labelH);
    CGFloat pickW = MIN(MAX(148.0, cw - 26.0), 196.0);
    self.pickAppButton.frame = CGRectMake(floor((cw - pickW) * 0.5), CGRectGetMaxY(self.statusLabel.frame) + 10.0, pickW, pickH);
    self.pickAppButton.layer.cornerRadius = pickH * 0.5;
    self.retryButton.frame = CGRectMake(floor((cw - 104.0) * 0.5), CGRectGetMaxY(self.statusLabel.frame) + 10.0, 104.0, 34.0);
    [self applyRoleAppearance];

    if (self.sceneHost && self.sceneHost.isActive) {
        self.sceneHost.youtubeIPad2ColMode = ([CPSPreferences sharedInstance].youtubeIPad2ColEnabled &&
                                              [self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]);
        self.sceneHost.dualSplitPane = self.dualSplitMode;
        self.sceneHost.singleScreenPane = self.singleScreenMode;
        self.sceneHost.deferSceneMutation = self.liveDragPreview;
        [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                       orientation:self.orientation
                                         zoomScale:self.zoomScale
                                       scalingMode:self.scalingMode];
    }
}

- (void)setHybridMode:(BOOL)hybridMode {
    if (_hybridMode == hybridMode) return;
    _hybridMode = hybridMode;
    [self applyRoleAppearance];
}

- (void)setHybridNativeRole:(BOOL)hybridNativeRole {
    if (_hybridNativeRole == hybridNativeRole) return;
    _hybridNativeRole = hybridNativeRole;
    [self applyRoleAppearance];
}

- (void)applyRoleAppearance {
    if (self.hybridMode && self.hybridNativeRole) {
        self.switchButton.tintColor = [UIColor colorWithRed:0.34 green:0.96 blue:0.74 alpha:0.98];
        self.switchButton.backgroundColor = [UIColor colorWithRed:0.04 green:0.12 blue:0.10 alpha:0.78];
        self.switchButton.layer.borderColor = [UIColor colorWithRed:0.26 green:0.88 blue:0.64 alpha:0.68].CGColor;
        self.pickAppButton.backgroundColor = [UIColor colorWithRed:0.08 green:0.64 blue:0.46 alpha:0.96];
        self.pickAppButton.layer.borderColor = [UIColor colorWithRed:0.38 green:0.96 blue:0.74 alpha:0.78].CGColor;
        [self.pickAppButton setTitle:@"+ Thêm App CarPlay gốc" forState:UIControlStateNormal];
        if (!self.bundleIdentifier.length) {
            self.statusLabel.text = @"Ô CarPlay gốc đang trống";
        }
    } else {
        self.switchButton.tintColor = [UIColor colorWithRed:0.56 green:0.90 blue:1.0 alpha:0.98];
        self.switchButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.08 blue:0.13 alpha:0.74];
        self.switchButton.layer.borderColor = [UIColor colorWithRed:0.42 green:0.76 blue:1.0 alpha:0.58].CGColor;
        self.pickAppButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.52 blue:0.94 alpha:0.96];
        self.pickAppButton.layer.borderColor = [UIColor colorWithRed:0.46 green:0.80 blue:1.0 alpha:0.72].CGColor;
        [self.pickAppButton setTitle:@"+ Thêm App UI Phone" forState:UIControlStateNormal];
        if (!self.bundleIdentifier.length) {
            if (self.side == CPSPaneSideBottom) {
                self.statusLabel.text = @"Ô Dưới đang trống";
            } else if (self.bentoCardStyle) {
                self.statusLabel.text = @"Ô Trên đang trống";
            } else {
                self.statusLabel.text = self.hybridMode
                    ? @"Ô UI Phone đang trống"
                    : ((self.side == CPSPaneSideLeft) ? @"Ô Trái đang trống" : @"Ô Phải đang trống");
            }
        }
    }
}

- (void)setChromeHidden:(BOOL)hidden animated:(BOOL)animated {
    _chromeHidden = hidden;
    if (self.headerHidden) {
        self.switchButton.hidden = YES;
        self.switchButton.alpha = 0.0;
        self.switchButton.userInteractionEnabled = NO;
        return;
    }
    self.switchButton.hidden = NO;
    self.switchButton.userInteractionEnabled = !hidden;
    CGFloat targetAlpha = hidden ? 0.0 : 1.0;
    if (animated) {
        [UIView animateWithDuration:(hidden ? 0.24 : 0.18)
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.switchButton.alpha = targetAlpha;
        } completion:nil];
    } else {
        self.switchButton.alpha = targetAlpha;
    }
}

- (void)setCinemaFullscreen:(BOOL)fullscreen zoomMode:(CPSCinemaZoomMode)zoomMode {
    self.headerHidden = fullscreen;
    if (self.sceneHost) {
        self.sceneHost.cinemaFullscreen = fullscreen;
        self.sceneHost.cinemaZoomMode = zoomMode;
    }
    [self updateFrame:self.view.frame];
}

- (void)toggleOrientation {
    self.orientation = UIInterfaceOrientationIsLandscape(self.orientation)
        ? UIInterfaceOrientationPortrait : UIInterfaceOrientationLandscapeRight;
    [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                   orientation:self.orientation
                                     zoomScale:self.zoomScale
                                   scalingMode:self.scalingMode];
}

- (void)toggleScalingMode {
    self.scalingMode = (self.scalingMode == CPSScalingModeNativeResize)
        ? CPSScalingModeAspectScale : CPSScalingModeNativeResize;
    [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                   orientation:self.orientation
                                     zoomScale:self.zoomScale
                                   scalingMode:self.scalingMode];
}

- (void)adjustZoomBy:(CGFloat)delta {
    self.zoomScale = MIN(MAX(self.zoomScale + delta, 0.65), 1.45);
    [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                   orientation:self.orientation
                                     zoomScale:self.zoomScale
                                   scalingMode:self.scalingMode];
}

- (void)refreshAfterScreenReturn {
    [self.sceneHost refreshPresenterAfterScreenReturn];
    [self.view bringSubviewToFront:self.switchButton];
}

- (void)teardown {
    [self teardownKeepingForeground:NO];
}

- (void)teardownKeepingForeground:(BOOL)keepForeground {
    if (self.sceneHost) {
        [self.sceneHost invalidateAndRestoreToPhone:!keepForeground];
        self.sceneHost = nil;
    }
    self.liveDragPreview = NO;
    self.headerHidden = NO;
    self.bundleIdentifier = nil;
    self.displayName = nil;
    self.statusLabel.hidden = NO;
    self.pickAppButton.hidden = NO;
    self.retryButton.hidden = YES;
    [self applyRoleAppearance];
    [self.view bringSubviewToFront:self.switchButton];
}

#pragma mark - Actions

- (void)handleClose {
    if ([self.delegate respondsToSelector:@selector(paneControllerDidRequestClose:)]) {
        [self.delegate paneControllerDidRequestClose:self];
    }
}

- (void)handleSwitch {
    if ([self.delegate respondsToSelector:@selector(paneControllerDidRequestSwitchApp:)]) {
        [self.delegate paneControllerDidRequestSwitchApp:self];
    }
}

- (void)handleSwitchLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    if (self.bundleIdentifier.length) {
        [self handleClose];
    }
}

- (void)handleRetry {
    if (self.bundleIdentifier.length) {
        [self loadApplicationWithBundleID:self.bundleIdentifier displayName:self.displayName];
    }
}

- (void)handleFocus:(UITapGestureRecognizer *)tap {
    if (!self.bundleIdentifier.length) {
        if (tap && !self.pickAppButton.hidden) {
            CGPoint pt = [tap locationInView:self.contentContainer];
            if (CGRectContainsPoint(CGRectInset(self.pickAppButton.frame, -6.0, -6.0), pt)) {
                return;
            }
        }
        [self handleSwitch];
        return;
    }
    [self.sceneHost setSceneFocused:YES];
    if ([self.delegate respondsToSelector:@selector(paneControllerDidReceiveFocus:)]) {
        [self.delegate paneControllerDidReceiveFocus:self];
    }
}

#pragma mark - CPSSceneHostDelegate

- (void)sceneHostDidBecomeReady:(CPSSceneHost *)host {
    self.statusLabel.hidden = YES;
    self.pickAppButton.hidden = YES;
    self.retryButton.hidden = YES;
    [self.view bringSubviewToFront:self.switchButton];
}

- (void)sceneHostDidInvalidate:(CPSSceneHost *)host {
    self.statusLabel.hidden = NO;
    self.pickAppButton.hidden = YES;
    self.statusLabel.text = [NSString stringWithFormat:@"%@ đã đóng hoặc chưa sẵn sàng", self.displayName ?: @"Ứng dụng"];
    self.retryButton.hidden = NO;
    [self.view bringSubviewToFront:self.switchButton];
}

@end
