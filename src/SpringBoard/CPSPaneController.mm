#import "CPSPaneController.h"
#import "CPSPreferences.h"

static const CGFloat kCPSPaneHeaderHeight = 28.0;

@interface CPSPaneController ()
@property (nonatomic, assign, readwrite) CPSPaneSide side;
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, copy, readwrite) NSString *displayName;
@property (nonatomic, strong, readwrite) UIView *view;
@property (nonatomic, strong, readwrite) CPSSceneHost *sceneHost;

@property (nonatomic, strong) UIView *headerBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *switchButton;
@property (nonatomic, strong) UIButton *keyboardButton;
@property (nonatomic, strong) UIButton *cinemaButton;
@property (nonatomic, strong) UIButton *rotateButton;
@property (nonatomic, strong) UIButton *scaleButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIView *contentContainer;
@property (nonatomic, strong) UILabel *statusLabel;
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

- (UIButton *)makeHeaderBtn:(NSString *)symbol action:(SEL)action tint:(UIColor *)tint {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightSemibold];
    [btn setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = tint ?: [UIColor whiteColor];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)buildViews {
    _view = [[UIView alloc] initWithFrame:CGRectZero];
    _view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.97];
    _view.clipsToBounds = YES;
    _view.layer.cornerRadius = 10.0;
    _view.layer.borderWidth = 1.0;
    _view.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;

    _headerBar = [[UIView alloc] initWithFrame:CGRectZero];
    _headerBar.backgroundColor = [UIColor colorWithWhite:0.11 alpha:0.95];
    [_view addSubview:_headerBar];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _titleLabel.textColor = [UIColor whiteColor];
    _titleLabel.text = (_side == CPSPaneSideLeft) ? @"Khung Trái" : @"Khung Phải";
    [_headerBar addSubview:_titleLabel];

    _switchButton = [self makeHeaderBtn:@"square.grid.2x2" action:@selector(handleSwitch) tint:[UIColor systemCyanColor]];
    _keyboardButton = [self makeHeaderBtn:@"keyboard" action:@selector(handleKeyboard) tint:[UIColor whiteColor]];
    _cinemaButton = [self makeHeaderBtn:@"arrow.up.left.and.arrow.down.right" action:@selector(handleCinema) tint:[UIColor systemGreenColor]];
    _rotateButton = [self makeHeaderBtn:@"rotate.right" action:@selector(handleRotate) tint:[UIColor whiteColor]];
    _scaleButton = [self makeHeaderBtn:@"aspectratio" action:@selector(handleScale) tint:[UIColor whiteColor]];
    _closeButton = [self makeHeaderBtn:@"xmark.circle.fill" action:@selector(handleClose) tint:[UIColor systemRedColor]];

    [_headerBar addSubview:_switchButton];
    [_headerBar addSubview:_keyboardButton];
    [_headerBar addSubview:_cinemaButton];
    [_headerBar addSubview:_rotateButton];
    [_headerBar addSubview:_scaleButton];
    [_headerBar addSubview:_closeButton];

    _contentContainer = [[UIView alloc] initWithFrame:CGRectZero];
    _contentContainer.backgroundColor = [UIColor blackColor];
    _contentContainer.clipsToBounds = YES;
    [_view addSubview:_contentContainer];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.numberOfLines = 2;
    _statusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    _statusLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    _statusLabel.text = @"Chạm ô vuông để chọn ứng dụng";
    [_contentContainer addSubview:_statusLabel];

    _retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_retryButton setTitle:@"Mở lại" forState:UIControlStateNormal];
    [_retryButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _retryButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    _retryButton.backgroundColor = [UIColor systemBlueColor];
    _retryButton.layer.cornerRadius = 8.0;
    _retryButton.hidden = YES;
    [_retryButton addTarget:self action:@selector(handleRetry) forControlEvents:UIControlEventTouchUpInside];
    [_contentContainer addSubview:_retryButton];

    UITapGestureRecognizer *focusTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleFocus)];
    focusTap.cancelsTouchesInView = NO;
    [_contentContainer addGestureRecognizer:focusTap];
}

- (void)loadApplicationWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if (!bundleID.length) return;
    if (self.sceneHost) {
        [self.sceneHost invalidateAndRestoreToPhone:YES];
        self.sceneHost = nil;
    }

    self.bundleIdentifier = bundleID;
    self.displayName = displayName.length ? displayName : bundleID;
    self.titleLabel.text = self.displayName;
    self.statusLabel.hidden = NO;
    self.retryButton.hidden = YES;
    self.statusLabel.text = [NSString stringWithFormat:@"Đang mở %@...", self.displayName];

    NSString *presID = [NSString stringWithFormat:@"CarPlaySplit-%ld-%@-%u", (long)self.side, bundleID, arc4random_uniform(99999)];
    self.sceneHost = [[CPSSceneHost alloc] initWithBundleIdentifier:bundleID presenterIdentifier:presID];
    self.sceneHost.delegate = self;
    self.sceneHost.orientation = self.orientation;
    self.sceneHost.scalingMode = self.scalingMode;
    self.sceneHost.zoomScale = self.zoomScale;
    self.sceneHost.youtubeIPad2ColMode = ([CPSPreferences sharedInstance].youtubeIPad2ColEnabled &&
                                          self.showCinemaFullButton &&
                                          [bundleID isEqualToString:@"com.google.ios.youtube"]);

    [self.sceneHost attachToContainerView:self.contentContainer targetFrame:self.contentContainer.bounds];
}

- (void)updateFrame:(CGRect)frame {
    self.view.frame = frame;
    self.view.layer.cornerRadius = self.headerHidden ? 0.0 : 10.0;
    self.view.layer.borderWidth = self.headerHidden ? 0.0 : 1.0;

    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;
    CGFloat headerH = self.headerHidden ? 0.0 : kCPSPaneHeaderHeight;

    self.headerBar.hidden = self.headerHidden;
    self.headerBar.frame = CGRectMake(0, 0, w, headerH);

    if (!self.headerHidden && w > 0) {
        CGFloat btnW = 26.0;
        CGFloat rightX = w - 4.0;

        self.closeButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
        rightX -= btnW;

        self.scaleButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
        rightX -= btnW;

        self.rotateButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
        rightX -= btnW;

        if (self.showCinemaFullButton && [CPSPreferences sharedInstance].cinemaFullscreenEnabled) {
            self.cinemaButton.hidden = NO;
            self.cinemaButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
            rightX -= btnW;
        } else {
            self.cinemaButton.hidden = YES;
        }

        if ([CPSPreferences sharedInstance].onCarKeyboardEnabled) {
            self.keyboardButton.hidden = NO;
            self.keyboardButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
            rightX -= btnW;
        } else {
            self.keyboardButton.hidden = YES;
        }

        self.switchButton.frame = CGRectMake(rightX - btnW, 0, btnW, headerH);
        rightX -= (btnW + 4.0);

        self.titleLabel.frame = CGRectMake(8.0, 0, MAX(0, rightX - 8.0), headerH);
    }

    self.contentContainer.frame = CGRectMake(0, headerH, w, MAX(0, h - headerH));
    self.statusLabel.frame = CGRectMake(12.0, MAX(12.0, self.contentContainer.bounds.size.height * 0.35),
                                        MAX(0, self.contentContainer.bounds.size.width - 24.0), 46.0);
    self.retryButton.frame = CGRectMake((self.contentContainer.bounds.size.width - 96.0) / 2.0,
                                        CGRectGetMaxY(self.statusLabel.frame) + 8.0, 96.0, 32.0);

    if (self.sceneHost && self.sceneHost.isActive) {
        self.sceneHost.youtubeIPad2ColMode = ([CPSPreferences sharedInstance].youtubeIPad2ColEnabled &&
                                              self.showCinemaFullButton &&
                                              !self.sceneHost.cinemaFullscreen &&
                                              [self.bundleIdentifier isEqualToString:@"com.google.ios.youtube"]);
        [self.sceneHost updateLayoutForTargetFrame:self.contentContainer.bounds
                                       orientation:self.orientation
                                         zoomScale:self.zoomScale
                                       scalingMode:self.scalingMode];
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
    self.scaleButton.tintColor = (self.scalingMode == CPSScalingModeNativeResize)
        ? [UIColor whiteColor] : [UIColor systemYellowColor];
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
}

- (void)teardown {
    if (self.sceneHost) {
        [self.sceneHost invalidateAndRestoreToPhone:YES];
        self.sceneHost = nil;
    }
    self.headerHidden = NO;
    self.bundleIdentifier = nil;
    self.displayName = nil;
    self.titleLabel.text = (self.side == CPSPaneSideLeft) ? @"Khung Trái" : @"Khung Phải";
    self.statusLabel.hidden = NO;
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Chạm ô vuông để chọn ứng dụng";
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

- (void)handleCinema {
    if ([self.delegate respondsToSelector:@selector(paneControllerDidRequestCinemaFullscreen:)]) {
        [self.delegate paneControllerDidRequestCinemaFullscreen:self];
    }
}

- (void)handleKeyboard {
    if ([self.delegate respondsToSelector:@selector(paneControllerDidRequestKeyboard:)]) {
        [self.delegate paneControllerDidRequestKeyboard:self];
    }
}

- (void)handleRotate { [self toggleOrientation]; }
- (void)handleScale { [self toggleScalingMode]; }

- (void)handleRetry {
    if (self.bundleIdentifier.length) {
        [self loadApplicationWithBundleID:self.bundleIdentifier displayName:self.displayName];
    }
}

- (void)handleFocus {
    [self.sceneHost setSceneFocused:YES];
    if ([self.delegate respondsToSelector:@selector(paneControllerDidReceiveFocus:)]) {
        [self.delegate paneControllerDidReceiveFocus:self];
    }
}

#pragma mark - CPSSceneHostDelegate

- (void)sceneHostDidBecomeReady:(CPSSceneHost *)host {
    self.statusLabel.hidden = YES;
    self.retryButton.hidden = YES;
}

- (void)sceneHostDidInvalidate:(CPSSceneHost *)host {
    self.statusLabel.hidden = NO;
    self.statusLabel.text = [NSString stringWithFormat:@"%@ đã đóng hoặc chưa sẵn sàng", self.displayName ?: @"Ứng dụng"];
    self.retryButton.hidden = NO;
}

@end
