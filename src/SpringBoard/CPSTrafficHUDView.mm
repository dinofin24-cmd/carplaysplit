#import "CPSTrafficHUDView.h"

@interface CPSTrafficHUDView ()
@property (nonatomic, strong) UIVisualEffectView *blurBg;
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *unitLabel;
@property (nonatomic, strong) UILabel *sourceTagLabel;

@property (nonatomic, strong) UIView *limitCircle;
@property (nonatomic, strong) UILabel *limitLabel;

@property (nonatomic, strong) UIView *alertDivider;
@property (nonatomic, strong) UIImageView *alertIconView;
@property (nonatomic, strong) UILabel *alertTitleLabel;
@property (nonatomic, strong) UILabel *alertDistLabel;

@property (nonatomic, assign) NSInteger speedKmh;
@property (nonatomic, assign) NSInteger speedLimit;
@property (nonatomic, copy) NSString *alertCode;
@property (nonatomic, copy) NSString *alertTitle;
@property (nonatomic, assign) NSInteger distanceMeters;
@property (nonatomic, copy) NSString *sourceTag;

@property (nonatomic, strong) NSTimer *alertExpiryTimer;
@property (nonatomic, strong) NSTimer *flashTimer;
@property (nonatomic, assign) BOOL flashPhase;
@property (nonatomic, assign) BOOL isOverspeed;
@property (nonatomic, assign) NSUInteger demoGeneration;
@end

@implementation CPSTrafficHUDView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _speedKmh = -1;
        _speedLimit = 0;
        _sourceTag = @"VM";
        _configuredSource = CPSHUDSourceAuto;

        self.clipsToBounds = YES;
        self.layer.borderWidth = 1.1;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;

        _blurBg = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        [self addSubview:_blurBg];

        // Live Speed (km/h)
        _speedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _speedLabel.text = @"--";
        _speedLabel.textAlignment = NSTextAlignmentCenter;
        _speedLabel.textColor = [UIColor whiteColor];
        _speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:17.0 weight:UIFontWeightHeavy];
        [self addSubview:_speedLabel];

        _unitLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _unitLabel.text = @"km/h";
        _unitLabel.textAlignment = NSTextAlignmentCenter;
        _unitLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
        _unitLabel.font = [UIFont systemFontOfSize:7.5 weight:UIFontWeightSemibold];
        [self addSubview:_unitLabel];

        _sourceTagLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _sourceTagLabel.text = @"VM";
        _sourceTagLabel.textAlignment = NSTextAlignmentCenter;
        _sourceTagLabel.font = [UIFont systemFontOfSize:8.5 weight:UIFontWeightBold];
        _sourceTagLabel.textColor = [UIColor blackColor];
        _sourceTagLabel.backgroundColor = [UIColor colorWithRed:0.16 green:0.84 blue:0.60 alpha:0.95];
        _sourceTagLabel.layer.cornerRadius = 5.0;
        _sourceTagLabel.clipsToBounds = YES;
        [self addSubview:_sourceTagLabel];

        // QCVN Red-Border Speed Limit Sign
        _limitCircle = [[UIView alloc] initWithFrame:CGRectZero];
        _limitCircle.backgroundColor = [UIColor whiteColor];
        _limitCircle.layer.borderWidth = 2.6;
        _limitCircle.layer.borderColor = [UIColor colorWithRed:0.86 green:0.12 blue:0.14 alpha:1.0].CGColor;
        _limitCircle.hidden = YES;
        [self addSubview:_limitCircle];

        _limitLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _limitLabel.textAlignment = NSTextAlignmentCenter;
        _limitLabel.textColor = [UIColor blackColor];
        _limitLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightBlack];
        _limitLabel.adjustsFontSizeToFitWidth = YES;
        _limitLabel.minimumScaleFactor = 0.7;
        [_limitCircle addSubview:_limitLabel];

        // Alert Divider + Icon + Title + Distance
        _alertDivider = [[UIView alloc] initWithFrame:CGRectZero];
        _alertDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        _alertDivider.hidden = YES;
        [self addSubview:_alertDivider];

        _alertIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _alertIconView.contentMode = UIViewContentModeScaleAspectFit;
        _alertIconView.hidden = YES;
        [self addSubview:_alertIconView];

        _alertTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _alertTitleLabel.textColor = [UIColor whiteColor];
        _alertTitleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _alertTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _alertTitleLabel.hidden = YES;
        [self addSubview:_alertTitleLabel];

        _alertDistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _alertDistLabel.textColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.32 alpha:1.0];
        _alertDistLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightHeavy];
        _alertDistLabel.hidden = YES;
        [self addSubview:_alertDistLabel];

        // Gestures: Drag to move, Tap to toggle compact, Long-press to cycle HUD source
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
        [self addGestureRecognizer:tap];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.50;
        [self addGestureRecognizer:lp];
    }
    return self;
}

- (void)dealloc {
    [self stopTimers];
}

- (void)stopTimers {
    [self.alertExpiryTimer invalidate];
    self.alertExpiryTimer = nil;
    [self.flashTimer invalidate];
    self.flashTimer = nil;
}

- (void)setConfiguredSource:(CPSHUDSource)configuredSource {
    _configuredSource = configuredSource;
    if (self.speedKmh < 0 && !self.alertTitle.length) {
        switch (configuredSource) {
            case CPSHUDSourceVietmap: self.sourceTag = @"VM"; break;
            case CPSHUDSourceGOFA:    self.sourceTag = @"GF"; break;
            case CPSHUDSourceWaze:    self.sourceTag = @"WZ"; break;
            case CPSHUDSourceAuto:    self.sourceTag = @"HUD"; break;
        }
        [self applyVisualStateAnimated:NO];
    }
}

#pragma mark - Data Updates & Demo

- (void)updateSpeedKmh:(NSInteger)speedKmh
            speedLimit:(NSInteger)speedLimit
             alertCode:(NSString *)alertCode
            alertTitle:(NSString *)alertTitle
        distanceMeters:(NSInteger)distanceMeters
             sourceTag:(NSString *)sourceTag {
    if (speedKmh >= 0) {
        self.speedKmh = MIN(speedKmh, 299);
    }
    if (speedLimit > 0) {
        self.speedLimit = speedLimit;
    } else if (speedLimit < 0) {
        self.speedLimit = 0;
    }
    if (sourceTag.length) {
        self.sourceTag = sourceTag;
    }

    if (alertTitle.length || alertCode.length) {
        self.alertCode = alertCode ?: @"";
        self.alertTitle = alertTitle.length ? alertTitle : [self defaultTitleForAlertCode:alertCode];
        self.distanceMeters = MAX(0, distanceMeters);

        [self.alertExpiryTimer invalidate];
        __weak typeof(self) weakSelf = self;
        self.alertExpiryTimer = [NSTimer scheduledTimerWithTimeInterval:10.0 repeats:NO block:^(__unused NSTimer *t) {
            weakSelf.alertCode = nil;
            weakSelf.alertTitle = nil;
            weakSelf.distanceMeters = 0;
            [weakSelf applyVisualStateAnimated:YES];
        }];
    }

    [self applyVisualStateAnimated:YES];
}

- (void)showTemporaryNotice:(NSString *)notice sourceTag:(NSString *)sourceTag {
    self.alertCode = @"notice";
    self.alertTitle = notice;
    self.distanceMeters = 0;
    if (sourceTag.length) self.sourceTag = sourceTag;

    [self.alertExpiryTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.alertExpiryTimer = [NSTimer scheduledTimerWithTimeInterval:2.4 repeats:NO block:^(__unused NSTimer *t) {
        if ([weakSelf.alertCode isEqualToString:@"notice"]) {
            weakSelf.alertCode = nil;
            weakSelf.alertTitle = nil;
            [weakSelf applyVisualStateAnimated:YES];
        }
    }];
    [self applyVisualStateAnimated:YES];
}

- (void)runDemoPreview {
    NSUInteger gen = ++self.demoGeneration;
    self.compactMode = NO;

    NSString *tag = @"VM";
    if (self.configuredSource == CPSHUDSourceGOFA) tag = @"GF";
    else if (self.configuredSource == CPSHUDSourceWaze) tag = @"WZ";

    [self updateSpeedKmh:54 speedLimit:60 alertCode:@"cam_traffic" alertTitle:@"Cam phạt nguội" distanceMeters:300 sourceTag:tag];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        [weakSelf updateSpeedKmh:68 speedLimit:60 alertCode:@"cam_redlight" alertTitle:@"Cam đèn đỏ" distanceMeters:120 sourceTag:tag];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        [weakSelf updateSpeedKmh:48 speedLimit:50 alertCode:@"residential_in" alertTitle:@"Khu dân cư" distanceMeters:80 sourceTag:tag];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        weakSelf.speedKmh = -1;
        weakSelf.speedLimit = 0;
        weakSelf.alertCode = nil;
        weakSelf.alertTitle = nil;
        weakSelf.distanceMeters = 0;
        [weakSelf applyVisualStateAnimated:YES];
    });
}

- (NSString *)defaultTitleForAlertCode:(NSString *)code {
    if ([code isEqualToString:@"cam_redlight"])   return @"Cam đèn đỏ";
    if ([code isEqualToString:@"cam_speed"])      return @"Cam tốc độ";
    if ([code isEqualToString:@"cam_traffic"])    return @"Cam phạt nguội";
    if ([code isEqualToString:@"residential_in"]) return @"Khu dân cư";
    if ([code isEqualToString:@"residential_out"])return @"Hết khu dân cư";
    if ([code isEqualToString:@"no_overtake"])    return @"Cấm vượt";
    if ([code isEqualToString:@"toll"])           return @"Trạm thu phí";
    return @"Cảnh báo GT";
}

- (UIImage *)symbolForAlertCode:(NSString *)code outTint:(UIColor **)tintOut {
    NSString *sym = @"exclamationmark.triangle.fill";
    UIColor *tint = [UIColor systemYellowColor];

    if ([code isEqualToString:@"cam_redlight"]) {
        sym = @"camera.fill";
        tint = [UIColor colorWithRed:1.0 green:0.28 blue:0.28 alpha:1.0];
    } else if ([code isEqualToString:@"cam_speed"] || [code isEqualToString:@"cam_traffic"]) {
        sym = @"video.fill";
        tint = [UIColor colorWithRed:1.0 green:0.55 blue:0.15 alpha:1.0];
    } else if ([code isEqualToString:@"residential_in"]) {
        sym = @"building.2.fill";
        tint = [UIColor systemYellowColor];
    } else if ([code isEqualToString:@"residential_out"]) {
        sym = @"road.lanes";
        tint = [UIColor colorWithRed:0.22 green:0.86 blue:0.52 alpha:1.0];
    } else if ([code isEqualToString:@"no_overtake"]) {
        sym = @"exclamationmark.octagon.fill";
        tint = [UIColor systemRedColor];
    } else if ([code isEqualToString:@"toll"]) {
        sym = @"banknote.fill";
        tint = [UIColor systemCyanColor];
    } else if ([code isEqualToString:@"notice"]) {
        sym = @"antenna.radiowaves.left.and.right";
        tint = [UIColor systemCyanColor];
    }

    if (tintOut) *tintOut = tint;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightBold];
    return [UIImage systemImageNamed:sym withConfiguration:cfg]
        ?: [UIImage systemImageNamed:@"exclamationmark.triangle.fill" withConfiguration:cfg];
}

- (void)applyVisualStateAnimated:(BOOL)animated {
    self.speedLabel.text = (self.speedKmh >= 0) ? [NSString stringWithFormat:@"%ld", (long)self.speedKmh] : @"--";
    self.sourceTagLabel.text = self.sourceTag.length ? self.sourceTag : @"HUD";

    if ([self.sourceTag isEqualToString:@"VM"]) {
        self.sourceTagLabel.backgroundColor = [UIColor colorWithRed:0.15 green:0.84 blue:0.58 alpha:0.95];
    } else if ([self.sourceTag isEqualToString:@"GF"]) {
        self.sourceTagLabel.backgroundColor = [UIColor colorWithRed:0.98 green:0.72 blue:0.18 alpha:0.95];
    } else if ([self.sourceTag isEqualToString:@"WZ"]) {
        self.sourceTagLabel.backgroundColor = [UIColor colorWithRed:0.28 green:0.78 blue:1.0 alpha:0.95];
    } else {
        self.sourceTagLabel.backgroundColor = [UIColor colorWithWhite:0.78 alpha:0.90];
    }

    BOOL showLimit = (self.speedLimit > 0);
    self.limitCircle.hidden = !showLimit;
    if (showLimit) {
        self.limitLabel.text = [NSString stringWithFormat:@"%ld", (long)self.speedLimit];
    }

    BOOL showAlert = (!self.compactMode && self.alertTitle.length > 0);
    self.alertDivider.hidden = !showAlert;
    self.alertIconView.hidden = !showAlert;
    self.alertTitleLabel.hidden = !showAlert;
    self.alertDistLabel.hidden = !(showAlert && self.distanceMeters > 0);

    if (showAlert) {
        UIColor *tint = nil;
        self.alertIconView.image = [self symbolForAlertCode:self.alertCode outTint:&tint];
        self.alertIconView.tintColor = tint;
        self.alertTitleLabel.text = self.alertTitle;
        if (self.distanceMeters > 0) {
            self.alertDistLabel.text = (self.distanceMeters >= 1000)
                ? [NSString stringWithFormat:@"%.1fkm", self.distanceMeters / 1000.0]
                : [NSString stringWithFormat:@"%ldm", (long)self.distanceMeters];
        }
    }

    self.sourceTagLabel.hidden = self.compactMode;

    // Overspeed detection (> speedLimit + 2 km/h)
    BOOL over = (self.speedLimit > 0 && self.speedKmh > (self.speedLimit + 2));
    self.isOverspeed = over;
    self.speedLabel.textColor = over ? [UIColor colorWithRed:1.0 green:0.26 blue:0.26 alpha:1.0] : [UIColor whiteColor];

    if (over && !self.flashTimer) {
        __weak typeof(self) weakSelf = self;
        self.flashTimer = [NSTimer scheduledTimerWithTimeInterval:0.45 repeats:YES block:^(__unused NSTimer *t) {
            weakSelf.flashPhase = !weakSelf.flashPhase;
            weakSelf.layer.borderColor = weakSelf.flashPhase
                ? [UIColor colorWithRed:1.0 green:0.20 blue:0.20 alpha:0.98].CGColor
                : [UIColor colorWithRed:1.0 green:0.20 blue:0.20 alpha:0.35].CGColor;
            weakSelf.layer.borderWidth = weakSelf.flashPhase ? 2.0 : 1.2;
        }];
    } else if (!over) {
        [self.flashTimer invalidate];
        self.flashTimer = nil;
        self.layer.borderWidth = 1.1;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
    }

    void (^resize)(void) = ^{
        if (self.superview) {
            CGSize sz = [self preferredPillSizeForContainerBounds:self.superview.bounds];
            CGPoint c = self.center;
            self.bounds = CGRectMake(0, 0, sz.width, sz.height);
            CGFloat halfW = sz.width / 2.0;
            CGFloat halfH = sz.height / 2.0;
            CGFloat sw = self.superview.bounds.size.width;
            CGFloat sh = self.superview.bounds.size.height;
            c.x = MIN(MAX(c.x, halfW + 4.0), MAX(halfW + 4.0, sw - halfW - 4.0));
            c.y = MIN(MAX(c.y, halfH + 4.0), MAX(halfH + 4.0, sh - halfH - 4.0));
            self.center = c;
            [self layoutIfNeeded];
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:resize completion:nil];
    } else {
        resize();
    }
}

#pragma mark - Sizing & Layout

- (CGSize)preferredPillSizeForContainerBounds:(CGRect)containerBounds {
    BOOL compactScreen = (MIN(containerBounds.size.width, containerBounds.size.height) < 340.0);
    CGFloat h = compactScreen ? 34.0 : 40.0;
    CGFloat w = 12.0; // left + right padding

    // Speed cluster
    w += compactScreen ? 36.0 : 42.0;
    if (!self.compactMode) {
        w += 26.0; // source badge
    }
    if (self.speedLimit > 0) {
        w += (h - 6.0) + 6.0;
    }
    if (!self.compactMode && self.alertTitle.length > 0) {
        CGFloat titleMax = compactScreen ? 96.0 : 128.0;
        CGSize tsz = [self.alertTitle sizeWithAttributes:@{NSFontAttributeName: self.alertTitleLabel.font}];
        CGFloat titleW = MIN(ceil(tsz.width) + 2.0, titleMax);
        w += 8.0 + 18.0 + titleW + (self.distanceMeters > 0 ? 36.0 : 4.0);
    }

    CGFloat maxAllowedW = MAX(110.0, containerBounds.size.width - 16.0);
    return CGSizeMake(MIN(MAX(w, 64.0), maxAllowedW), h);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 10.0 || h < 10.0) return;

    self.layer.cornerRadius = h / 2.0;
    self.blurBg.frame = self.bounds;

    BOOL compactScreen = (h < 37.0);
    CGFloat x = 8.0;

    // 1. Speed + unit
    CGFloat spW = compactScreen ? 34.0 : 40.0;
    self.speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compactScreen ? 15.0 : 18.0) weight:UIFontWeightHeavy];
    self.speedLabel.frame = CGRectMake(x, 2.0, spW, h * 0.62);
    self.unitLabel.frame = CGRectMake(x, h * 0.60, spW, h * 0.34);
    x += spW + 3.0;

    // 2. Source badge (VM / GF / WZ)
    if (!self.sourceTagLabel.hidden) {
        CGFloat tagW = 22.0;
        CGFloat tagH = 14.0;
        self.sourceTagLabel.frame = CGRectMake(x, (h - tagH) / 2.0, tagW, tagH);
        x += tagW + 5.0;
    }

    // 3. QCVN Speed Limit Circle
    if (!self.limitCircle.hidden) {
        CGFloat d = h - 6.0;
        self.limitCircle.frame = CGRectMake(x, 3.0, d, d);
        self.limitCircle.layer.cornerRadius = d / 2.0;
        self.limitLabel.frame = CGRectInset(self.limitCircle.bounds, 2.0, 2.0);
        x += d + 6.0;
    }

    // 4. Alert segment
    if (!self.alertTitleLabel.hidden) {
        self.alertDivider.frame = CGRectMake(x, 7.0, 1.0, h - 14.0);
        x += 6.0;

        CGFloat icSz = compactScreen ? 15.0 : 18.0;
        self.alertIconView.frame = CGRectMake(x, (h - icSz) / 2.0, icSz, icSz);
        x += icSz + 4.0;

        CGFloat distW = self.alertDistLabel.hidden ? 0.0 : 34.0;
        CGFloat availTitle = MAX(0.0, w - x - distW - 8.0);
        self.alertTitleLabel.frame = CGRectMake(x, 0, availTitle, h);
        x += availTitle + 2.0;

        if (!self.alertDistLabel.hidden) {
            self.alertDistLabel.frame = CGRectMake(x, 0, distW, h);
        }
    }
}

#pragma mark - Gestures

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *parent = self.superview;
    if (!parent) return;
    CGPoint d = [pan translationInView:parent];
    CGPoint c = self.center;
    c.x += d.x;
    c.y += d.y;

    CGFloat halfW = self.bounds.size.width / 2.0;
    CGFloat halfH = self.bounds.size.height / 2.0;
    CGFloat pw = parent.bounds.size.width;
    CGFloat ph = parent.bounds.size.height;
    c.x = MIN(MAX(c.x, halfW + 4.0), MAX(halfW + 4.0, pw - halfW - 4.0));
    c.y = MIN(MAX(c.y, halfH + 4.0), MAX(halfH + 4.0, ph - halfH - 4.0));
    self.center = c;
    [pan setTranslation:CGPointZero inView:parent];

    if ((pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) && pw > 1.0 && ph > 1.0) {
        CGPoint norm = CGPointMake(c.x / pw, c.y / ph);
        if ([self.delegate respondsToSelector:@selector(trafficHUDView:didMoveToNormalizedPoint:)]) {
            [self.delegate trafficHUDView:self didMoveToNormalizedPoint:norm];
        }
    }
}

- (void)handleTap {
    self.compactMode = !self.compactMode;
    [self applyVisualStateAnimated:YES];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    if ([self.delegate respondsToSelector:@selector(trafficHUDViewDidRequestCycleSource:)]) {
        [self.delegate trafficHUDViewDidRequestCycleSource:self];
    }
}

@end
