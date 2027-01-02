#import "CPSStandbyView.h"
#import "CPSBentoWidgetCardView.h"
#import "CPSLunarCalendar.h"
#import "CPSLogger.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>

// Normalized headlight & underglow anchor points on built-in 680x402 Tucson 2025 transparent PNG
static const CGPoint kCPSTucsonLeftDRLNorm       = {0.085, 0.55};
static const CGPoint kCPSTucsonRightDRLNorm      = {0.340, 0.58};
static const CGPoint kCPSTucsonRightLowBeamNorm  = {0.390, 0.65};
static const CGPoint kCPSTucsonUnderglowNorm     = {0.500, 0.88};

static UIImage *CPSCreateRadialGlowImage(UIColor *coreColor, UIColor *edgeColor, CGFloat pxSize) {
    CGSize sz = CGSizeMake(pxSize, pxSize);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(id)coreColor.CGColor,
                            (id)[coreColor colorWithAlphaComponent:0.42].CGColor,
                            (id)edgeColor.CGColor];
        CGFloat locs[3] = {0.0, 0.36, 1.0};
        CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
        CGPoint center = CGPointMake(pxSize * 0.5, pxSize * 0.5);
        CGContextDrawRadialGradient(c, grad, center, 0.0, center, pxSize * 0.5, kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(grad);
        CGColorSpaceRelease(cs);
    }];
}

static UIImage *CPSLoadDownsampledImageAtPath(NSString *path, CGFloat maxPixelSize) {
    if (!path.length) return nil;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return nil;
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) return nil;
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceShouldCacheImmediately : @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @((NSInteger)MAX(128.0, maxPixelSize))
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg scale:2.0 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return img;
}

static CGRect CPSAspectFitImageRect(CGSize imageSize, CGRect containerBounds) {
    if (imageSize.width <= 1.0 || imageSize.height <= 1.0 ||
        containerBounds.size.width <= 1.0 || containerBounds.size.height <= 1.0) {
        return containerBounds;
    }
    CGFloat scale = MIN(containerBounds.size.width / imageSize.width,
                        containerBounds.size.height / imageSize.height);
    CGFloat w = imageSize.width * scale;
    CGFloat h = imageSize.height * scale;
    return CGRectMake(containerBounds.origin.x + (containerBounds.size.width - w) * 0.5,
                      containerBounds.origin.y + (containerBounds.size.height - h) * 0.5,
                      w,
                      h);
}

@interface CPSStandbyForecastTile : UIView
@property (nonatomic, strong) UILabel *hourLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *tempLabel;
@property (nonatomic, assign) BOOL highlightedNow;
@end

@implementation CPSStandbyForecastTile

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.layer.cornerRadius = 9.0;
        self.layer.borderWidth = 0.7;
        self.clipsToBounds = YES;

        _hourLabel = [[UILabel alloc] init];
        _hourLabel.textAlignment = NSTextAlignmentCenter;
        _hourLabel.font = [UIFont systemFontOfSize:9.0 weight:UIFontWeightBold];
        _hourLabel.adjustsFontSizeToFitWidth = YES;
        _hourLabel.minimumScaleFactor = 0.72;
        [self addSubview:_hourLabel];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_iconView];

        _tempLabel = [[UILabel alloc] init];
        _tempLabel.textAlignment = NSTextAlignmentCenter;
        _tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
        _tempLabel.adjustsFontSizeToFitWidth = YES;
        _tempLabel.minimumScaleFactor = 0.72;
        [self addSubview:_tempLabel];
    }
    return self;
}

- (void)setHighlightedNow:(BOOL)highlightedNow {
    _highlightedNow = highlightedNow;
    if (highlightedNow) {
        self.backgroundColor = [UIColor colorWithRed:0.10 green:0.42 blue:1.00 alpha:0.95];
        self.layer.borderColor = [UIColor colorWithRed:0.48 green:0.78 blue:1.00 alpha:0.85].CGColor;
        self.hourLabel.textColor = [UIColor whiteColor];
        self.tempLabel.textColor = [UIColor whiteColor];
    } else {
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
        self.hourLabel.textColor = [UIColor colorWithWhite:0.78 alpha:0.92];
        self.tempLabel.textColor = [UIColor colorWithWhite:0.96 alpha:0.98];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    BOOL compact = (h < 46.0);
    self.hourLabel.font = [UIFont systemFontOfSize:(compact ? 8.0 : 9.0) weight:UIFontWeightBold];
    self.tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 9.5 : 11.0) weight:UIFontWeightBold];

    CGFloat topH = compact ? 11.0 : 13.0;
    CGFloat botH = compact ? 12.0 : 14.0;
    CGFloat midH = MAX(12.0, h - topH - botH - 4.0);
    CGFloat iconSz = MIN(w - 4.0, midH);

    self.hourLabel.frame = CGRectMake(2.0, 2.0, w - 4.0, topH);
    self.iconView.frame = CGRectMake(round((w - iconSz) * 0.5),
                                     round(2.0 + topH + (midH - iconSz) * 0.5),
                                     iconSz,
                                     iconSz);
    self.tempLabel.frame = CGRectMake(2.0, h - botH - 2.0, w - 4.0, botH);
}

@end

@interface CPSStandbyView ()
@property (nonatomic, assign, readwrite) CGRect rightBottomSlotFrameInSuperview;
@property (nonatomic, assign) BOOL activeVisible;
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL lightsEnabled;
@property (nonatomic, assign) BOOL motion3DEnabled;
@property (nonatomic, assign) BOOL useCustomPhoto;
@property (nonatomic, assign) BOOL showingCustomPhoto;
@property (nonatomic, copy) NSString *greetingName;
@property (nonatomic, assign) CGFloat tiltAngleX;
@property (nonatomic, assign) CGFloat tiltAngleY;
@property (nonatomic, assign) NSTimeInterval lastLoadedCustomPhotoMTime;

@property (nonatomic, strong) CAGradientLayer *bgGradientLayer;
@property (nonatomic, strong) UIImageView *ambientGlowView;

// Left Stage
@property (nonatomic, strong) UIView *leftStageView;
@property (nonatomic, strong) UIView *greetingPillView;
@property (nonatomic, strong) UIView *greetingDotView;
@property (nonatomic, strong) UILabel *greetingLabel;
@property (nonatomic, strong) UIView *batteryPillView;
@property (nonatomic, strong) UILabel *batteryPercentLabel;
@property (nonatomic, strong) UIImageView *batteryIconView;
@property (nonatomic, strong) UILabel *clockLabel;
@property (nonatomic, strong) UILabel *dateLunarLabel;

@property (nonatomic, strong) UIImageView *floorSpotlightView;
@property (nonatomic, strong) UIView *carStageContainer;
@property (nonatomic, strong) UIImageView *carGroundShadowView;
@property (nonatomic, strong) UIImageView *carImageView;
@property (nonatomic, strong) UIView *lightsOverlayView;
@property (nonatomic, strong) UIImageView *leftDRLGlowView;
@property (nonatomic, strong) UIImageView *rightDRLGlowView;
@property (nonatomic, strong) UIImageView *rightLowBeamGlowView;
@property (nonatomic, strong) UIImageView *underglowView;

@property (nonatomic, strong) UIButton *dockToggleBtn;
@property (nonatomic, strong) UIButton *themeCycleBtn;
@property (nonatomic, strong) UIButton *lightsToggleBtn;
@property (nonatomic, strong) UIButton *motion3DBtn;
@property (nonatomic, strong) UIButton *carSwitchBtn;

// Right Column Top: Frosted Weather + AQI + 5-Hour Forecast Card
@property (nonatomic, strong) UIView *weatherCardView;
@property (nonatomic, strong) CAGradientLayer *weatherCardGrad;
@property (nonatomic, strong) UILabel *aqiLabel;
@property (nonatomic, strong) UILabel *cityLabel;
@property (nonatomic, strong) UILabel *tempLabel;
@property (nonatomic, strong) UIImageView *weatherArtView;
@property (nonatomic, strong) UILabel *conditionLabel;
@property (nonatomic, strong) UILabel *highLowHumLabel;
@property (nonatomic, strong) NSMutableArray<CPSStandbyForecastTile *> *forecastTiles;

// Right Column Bottom Slot Backdrop (visual frame under bottomPane or widgetCardB)
@property (nonatomic, strong) UIView *bottomSlotBackdropView;

@property (nonatomic, strong) NSTimer *clockTimer;
@property (nonatomic, strong) NSDateFormatter *timeFormatter;
@property (nonatomic, strong) NSDateFormatter *weekdayFormatter;
@property (nonatomic, copy) NSString *lastClockText;
@property (nonatomic, copy) NSString *lastDateLunarText;
@property (nonatomic, copy) NSString *lastBatteryKey;
@end

@implementation CPSStandbyView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithRed:0.03 green:0.05 blue:0.10 alpha:1.0];

        NSTimeZone *vnTZ = [NSTimeZone timeZoneWithName:@"Asia/Ho_Chi_Minh"] ?: [NSTimeZone localTimeZone];
        _timeFormatter = [[NSDateFormatter alloc] init];
        _timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _timeFormatter.timeZone = vnTZ;
        _timeFormatter.dateFormat = @"HH:mm";

        _weekdayFormatter = [[NSDateFormatter alloc] init];
        _weekdayFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
        _weekdayFormatter.timeZone = vnTZ;
        _weekdayFormatter.dateFormat = @"EEEE, d 'tháng' M";

        [self setupVisualHierarchy];
        [self reloadFromPreferences];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(handleWeatherUpdatedNotification)
                   name:kCPSWeatherDidUpdateNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleBatteryChangedNotification)
                   name:UIDeviceBatteryLevelDidChangeNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleBatteryChangedNotification)
                   name:UIDeviceBatteryStateDidChangeNotification
                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopTimers];
}

- (UIButton *)makeControlCircleButtonWithSymbol:(NSString *)symbolName fallbackSymbol:(NSString *)fallbackSymbol action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:symbolName withConfiguration:cfg];
    if (!img && fallbackSymbol.length) {
        img = [UIImage systemImageNamed:fallbackSymbol withConfiguration:cfg];
    }
    [btn setImage:img forState:UIControlStateNormal];
    btn.tintColor = [UIColor colorWithWhite:0.92 alpha:0.95];
    btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
    btn.layer.borderWidth = 0.8;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    btn.clipsToBounds = YES;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)setupVisualHierarchy {
    // 1. Background Ambient Gradient
    _bgGradientLayer = [CAGradientLayer layer];
    _bgGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    _bgGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    [self.layer addSublayer:_bgGradientLayer];

    _ambientGlowView = [[UIImageView alloc] initWithImage:CPSCreateRadialGlowImage(
        [UIColor colorWithRed:0.18 green:0.52 blue:0.98 alpha:0.32],
        [UIColor colorWithRed:0.10 green:0.22 blue:0.65 alpha:0.0],
        96.0)];
    _ambientGlowView.userInteractionEnabled = NO;
    [self addSubview:_ambientGlowView];

    // 2. Left Stage (Greeting, Battery, Clock/Lunar, 3D Tucson Stage, Bottom 5 Glass Controls)
    _leftStageView = [[UIView alloc] init];
    _leftStageView.backgroundColor = [UIColor clearColor];
    [self addSubview:_leftStageView];

    _greetingPillView = [[UIView alloc] init];
    _greetingPillView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.46];
    _greetingPillView.layer.borderWidth = 0.8;
    _greetingPillView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    _greetingPillView.clipsToBounds = YES;
    [_leftStageView addSubview:_greetingPillView];

    _greetingDotView = [[UIView alloc] init];
    _greetingDotView.backgroundColor = [UIColor colorWithRed:0.20 green:0.92 blue:0.56 alpha:1.0];
    _greetingDotView.layer.shadowColor = [UIColor colorWithRed:0.20 green:0.92 blue:0.56 alpha:1.0].CGColor;
    _greetingDotView.layer.shadowRadius = 4.0;
    _greetingDotView.layer.shadowOpacity = 0.9;
    _greetingDotView.layer.shadowOffset = CGSizeZero;
    [_greetingPillView addSubview:_greetingDotView];

    _greetingLabel = [[UILabel alloc] init];
    _greetingLabel.textColor = [UIColor colorWithWhite:0.96 alpha:0.98];
    _greetingLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    _greetingLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_greetingPillView addSubview:_greetingLabel];

    _batteryPillView = [[UIView alloc] init];
    _batteryPillView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.46];
    _batteryPillView.layer.borderWidth = 0.8;
    _batteryPillView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    _batteryPillView.clipsToBounds = YES;
    [_leftStageView addSubview:_batteryPillView];

    _batteryPercentLabel = [[UILabel alloc] init];
    _batteryPercentLabel.textColor = [UIColor colorWithWhite:0.95 alpha:0.96];
    _batteryPercentLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
    _batteryPercentLabel.textAlignment = NSTextAlignmentRight;
    [_batteryPillView addSubview:_batteryPercentLabel];

    _batteryIconView = [[UIImageView alloc] init];
    _batteryIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_batteryPillView addSubview:_batteryIconView];

    _clockLabel = [[UILabel alloc] init];
    _clockLabel.textColor = [UIColor whiteColor];
    _clockLabel.font = [UIFont monospacedDigitSystemFontOfSize:40.0 weight:UIFontWeightHeavy];
    _clockLabel.textAlignment = NSTextAlignmentLeft;
    _clockLabel.adjustsFontSizeToFitWidth = YES;
    _clockLabel.minimumScaleFactor = 0.65;
    [_leftStageView addSubview:_clockLabel];

    _dateLunarLabel = [[UILabel alloc] init];
    _dateLunarLabel.textColor = [UIColor colorWithRed:0.78 green:0.86 blue:0.98 alpha:0.92];
    _dateLunarLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    _dateLunarLabel.adjustsFontSizeToFitWidth = YES;
    _dateLunarLabel.minimumScaleFactor = 0.72;
    [_leftStageView addSubview:_dateLunarLabel];

    // Floor radial spotlight beneath car
    _floorSpotlightView = [[UIImageView alloc] initWithImage:CPSCreateRadialGlowImage(
        [UIColor colorWithRed:0.55 green:0.78 blue:1.00 alpha:0.44],
        [UIColor colorWithRed:0.10 green:0.20 blue:0.45 alpha:0.0],
        96.0)];
    _floorSpotlightView.userInteractionEnabled = NO;
    [_leftStageView addSubview:_floorSpotlightView];

    // Interactive 2.5D Car Stage
    _carStageContainer = [[UIView alloc] init];
    _carStageContainer.backgroundColor = [UIColor clearColor];
    UIPanGestureRecognizer *carPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCarStagePan:)];
    [_carStageContainer addGestureRecognizer:carPan];
    UITapGestureRecognizer *carTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCarStageTap)];
    [_carStageContainer addGestureRecognizer:carTap];
    [_leftStageView addSubview:_carStageContainer];

    // Lightweight soft elliptical ground shadow (zero offscreen GPU shadow pass during 60fps 3D motion!)
    _carGroundShadowView = [[UIImageView alloc] initWithImage:CPSCreateRadialGlowImage(
        [UIColor colorWithWhite:0.0 alpha:0.64],
        [UIColor colorWithWhite:0.0 alpha:0.0],
        96.0)];
    _carGroundShadowView.userInteractionEnabled = NO;
    [_carStageContainer addSubview:_carGroundShadowView];

    _carImageView = [[UIImageView alloc] init];
    _carImageView.contentMode = UIViewContentModeScaleAspectFit;
    [_carStageContainer addSubview:_carImageView];

    // LED DRL + Lower Projector + Floor Underglow Overlay (tiny cached radial glow sprites)
    _lightsOverlayView = [[UIView alloc] init];
    _lightsOverlayView.backgroundColor = [UIColor clearColor];
    _lightsOverlayView.userInteractionEnabled = NO;
    [_carStageContainer addSubview:_lightsOverlayView];

    UIImage *drlGlow = CPSCreateRadialGlowImage(
        [UIColor colorWithRed:0.94 green:0.98 blue:1.00 alpha:0.96],
        [UIColor colorWithRed:0.35 green:0.74 blue:1.00 alpha:0.0],
        64.0);
    UIImage *beamGlow = CPSCreateRadialGlowImage(
        [UIColor colorWithRed:1.00 green:0.99 blue:0.94 alpha:0.98],
        [UIColor colorWithRed:0.46 green:0.82 blue:1.00 alpha:0.0],
        64.0);
    UIImage *underGlow = CPSCreateRadialGlowImage(
        [UIColor colorWithRed:0.32 green:0.72 blue:1.00 alpha:0.55],
        [UIColor colorWithRed:0.12 green:0.40 blue:0.90 alpha:0.0],
        64.0);

    _leftDRLGlowView = [[UIImageView alloc] initWithImage:drlGlow];
    _rightDRLGlowView = [[UIImageView alloc] initWithImage:drlGlow];
    _rightLowBeamGlowView = [[UIImageView alloc] initWithImage:beamGlow];
    _underglowView = [[UIImageView alloc] initWithImage:underGlow];
    [_lightsOverlayView addSubview:_underglowView];
    [_lightsOverlayView addSubview:_leftDRLGlowView];
    [_lightsOverlayView addSubview:_rightDRLGlowView];
    [_lightsOverlayView addSubview:_rightLowBeamGlowView];

    // Bottom 5 Glass Control Circles: [ > | 🎨 | 💡 | ⬡ | 🚗 ]
    _dockToggleBtn   = [self makeControlCircleButtonWithSymbol:@"chevron.right" fallbackSymbol:@"sidebar.left" action:@selector(handleDockToggleTap)];
    _themeCycleBtn   = [self makeControlCircleButtonWithSymbol:@"paintpalette.fill" fallbackSymbol:@"paintbrush.fill" action:@selector(handleThemeCycleTap)];
    _lightsToggleBtn = [self makeControlCircleButtonWithSymbol:@"lightbulb.fill" fallbackSymbol:@"sun.max.fill" action:@selector(handleLightsToggleTap)];
    _motion3DBtn     = [self makeControlCircleButtonWithSymbol:@"cube.transparent.fill" fallbackSymbol:@"cube.fill" action:@selector(handleMotion3DToggleTap)];
    _carSwitchBtn    = [self makeControlCircleButtonWithSymbol:@"car.fill" fallbackSymbol:@"car" action:@selector(handleCarSwitchTap)];
    [_leftStageView addSubview:_dockToggleBtn];
    [_leftStageView addSubview:_themeCycleBtn];
    [_leftStageView addSubview:_lightsToggleBtn];
    [_leftStageView addSubview:_motion3DBtn];
    [_leftStageView addSubview:_carSwitchBtn];

    // 3. Right Top Frosted Weather + AQI + 5-Hour Forecast Card
    _weatherCardView = [[UIView alloc] init];
    _weatherCardView.layer.cornerRadius = 15.0;
    _weatherCardView.layer.borderWidth = 1.0;
    _weatherCardView.layer.borderColor = [UIColor colorWithRed:0.38 green:0.68 blue:1.00 alpha:0.30].CGColor;
    _weatherCardView.clipsToBounds = YES;
    UITapGestureRecognizer *weatherTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleWeatherCardTap)];
    [_weatherCardView addGestureRecognizer:weatherTap];
    [self addSubview:_weatherCardView];

    _weatherCardGrad = [CAGradientLayer layer];
    _weatherCardGrad.startPoint = CGPointMake(0.0, 0.0);
    _weatherCardGrad.endPoint = CGPointMake(1.0, 1.0);
    _weatherCardGrad.colors = @[
        (id)[UIColor colorWithRed:0.11 green:0.20 blue:0.38 alpha:0.66].CGColor,
        (id)[UIColor colorWithRed:0.06 green:0.11 blue:0.24 alpha:0.78].CGColor
    ];
    [_weatherCardView.layer addSublayer:_weatherCardGrad];

    _aqiLabel = [[UILabel alloc] init];
    _aqiLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightBold];
    _aqiLabel.textColor = [UIColor colorWithRed:0.24 green:0.94 blue:0.60 alpha:1.0];
    _aqiLabel.adjustsFontSizeToFitWidth = YES;
    _aqiLabel.minimumScaleFactor = 0.72;
    [_weatherCardView addSubview:_aqiLabel];

    _cityLabel = [[UILabel alloc] init];
    _cityLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold];
    _cityLabel.textColor = [UIColor colorWithWhite:0.80 alpha:0.92];
    _cityLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_weatherCardView addSubview:_cityLabel];

    _tempLabel = [[UILabel alloc] init];
    _tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:32.0 weight:UIFontWeightHeavy];
    _tempLabel.textColor = [UIColor whiteColor];
    _tempLabel.adjustsFontSizeToFitWidth = YES;
    _tempLabel.minimumScaleFactor = 0.68;
    [_weatherCardView addSubview:_tempLabel];

    _weatherArtView = [[UIImageView alloc] init];
    _weatherArtView.contentMode = UIViewContentModeScaleAspectFit;
    [_weatherCardView addSubview:_weatherArtView];

    _conditionLabel = [[UILabel alloc] init];
    _conditionLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightHeavy];
    _conditionLabel.textColor = [UIColor colorWithWhite:0.96 alpha:0.98];
    _conditionLabel.textAlignment = NSTextAlignmentRight;
    _conditionLabel.adjustsFontSizeToFitWidth = YES;
    _conditionLabel.minimumScaleFactor = 0.70;
    [_weatherCardView addSubview:_conditionLabel];

    _highLowHumLabel = [[UILabel alloc] init];
    _highLowHumLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightMedium];
    _highLowHumLabel.textColor = [UIColor colorWithRed:0.74 green:0.84 blue:0.98 alpha:0.88];
    _highLowHumLabel.textAlignment = NSTextAlignmentRight;
    _highLowHumLabel.adjustsFontSizeToFitWidth = YES;
    _highLowHumLabel.minimumScaleFactor = 0.70;
    [_weatherCardView addSubview:_highLowHumLabel];

    _forecastTiles = [NSMutableArray arrayWithCapacity:5];
    for (NSInteger i = 0; i < 5; i++) {
        CPSStandbyForecastTile *tile = [[CPSStandbyForecastTile alloc] init];
        tile.highlightedNow = (i == 0);
        [_forecastTiles addObject:tile];
        [_weatherCardView addSubview:tile];
    }

    // 4. Right Bottom Entertainment Slot Visual Backing (hosts Music widgetCardB or UI Phone bottomPane)
    _bottomSlotBackdropView = [[UIView alloc] init];
    _bottomSlotBackdropView.backgroundColor = [UIColor colorWithRed:0.04 green:0.07 blue:0.14 alpha:0.72];
    _bottomSlotBackdropView.layer.cornerRadius = 14.0;
    _bottomSlotBackdropView.layer.borderWidth = 1.0;
    _bottomSlotBackdropView.layer.borderColor = [UIColor colorWithRed:0.32 green:0.62 blue:0.98 alpha:0.28].CGColor;
    _bottomSlotBackdropView.userInteractionEnabled = NO;
    [self addSubview:_bottomSlotBackdropView];
}

#pragma mark - Preferences, Theme & Car Image Loading

- (void)reloadFromPreferences {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    _greetingName = prefs.standbyGreetingName.length ? [prefs.standbyGreetingName copy] : @"Tucson 2025";
    _lastClockText = nil;
    _themeIndex = prefs.standbyThemeIndex % 4;
    if (_themeIndex < 0) _themeIndex = 0;
    _lightsEnabled = prefs.standbyLightsEnabled;
    _motion3DEnabled = prefs.standbyMotion3DEnabled;
    _useCustomPhoto = prefs.standbyUseCustomCarPhoto;

    [self applyThemeColors];
    if (self.activeVisible) {
        [self loadCarArtworkIfNeeded];
    }
    [self updateLightsAppearanceAnimated:NO];
    [self updateControlButtonStates];
    [self updateMotion3DAnimationState];
    if (self.activeVisible) {
        [self refreshNow];
    }
}

- (void)applyThemeColors {
    NSArray *colors = nil;
    UIColor *glowTint = nil;
    UIColor *cardBorder = nil;
    switch (self.themeIndex) {
        case 1: // Deep Aurora Emerald
            colors = @[
                (id)[UIColor colorWithRed:0.03 green:0.18 blue:0.24 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.04 green:0.10 blue:0.20 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.06 green:0.06 blue:0.18 alpha:1.0].CGColor
            ];
            glowTint = [UIColor colorWithRed:0.14 green:0.86 blue:0.64 alpha:0.34];
            cardBorder = [UIColor colorWithRed:0.24 green:0.86 blue:0.68 alpha:0.32];
            break;
        case 2: // Pure OLED Titanium (Max battery saving)
            colors = @[
                (id)[UIColor colorWithRed:0.03 green:0.04 blue:0.06 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.01 green:0.02 blue:0.03 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.04 green:0.05 blue:0.08 alpha:1.0].CGColor
            ];
            glowTint = [UIColor colorWithRed:0.50 green:0.66 blue:0.88 alpha:0.24];
            cardBorder = [UIColor colorWithWhite:1.0 alpha:0.20];
            break;
        case 3: // Warm Sunset Amber
            colors = @[
                (id)[UIColor colorWithRed:0.18 green:0.08 blue:0.14 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.09 green:0.06 blue:0.14 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.05 green:0.05 blue:0.10 alpha:1.0].CGColor
            ];
            glowTint = [UIColor colorWithRed:0.98 green:0.56 blue:0.22 alpha:0.32];
            cardBorder = [UIColor colorWithRed:0.98 green:0.64 blue:0.30 alpha:0.32];
            break;
        case 0: // Midnight Sapphire -> Violet (Default matching reference photo)
        default:
            colors = @[
                (id)[UIColor colorWithRed:0.06 green:0.16 blue:0.30 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.07 green:0.10 blue:0.24 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.14 green:0.08 blue:0.24 alpha:1.0].CGColor
            ];
            glowTint = [UIColor colorWithRed:0.24 green:0.58 blue:1.00 alpha:0.36];
            cardBorder = [UIColor colorWithRed:0.38 green:0.68 blue:1.00 alpha:0.30];
            break;
    }

    self.bgGradientLayer.colors = colors;
    self.ambientGlowView.image = CPSCreateRadialGlowImage(glowTint, [glowTint colorWithAlphaComponent:0.0], 96.0);
    self.weatherCardView.layer.borderColor = cardBorder.CGColor;
    self.bottomSlotBackdropView.layer.borderColor = cardBorder.CGColor;
}

- (void)loadCarArtworkIfNeeded {
    NSFileManager *fm = [NSFileManager defaultManager];
    UIImage *loaded = nil;
    BOOL loadedCustom = NO;

    if (self.useCustomPhoto && [fm fileExistsAtPath:kCPSStandbyCustomCarPath]) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:kCPSStandbyCustomCarPath error:nil];
        NSTimeInterval mtime = [[attrs fileModificationDate] timeIntervalSince1970];
        if (!self.showingCustomPhoto || !self.carImageView.image || fabs(mtime - self.lastLoadedCustomPhotoMTime) > 0.1) {
            loaded = CPSLoadDownsampledImageAtPath(kCPSStandbyCustomCarPath, 680.0);
            if (loaded) {
                self.lastLoadedCustomPhotoMTime = mtime;
                loadedCustom = YES;
            }
        } else {
            return;
        }
    }

    if (!loaded) {
        if (self.showingCustomPhoto || !self.carImageView.image) {
            loaded = CPSLoadDownsampledImageAtPath(kCPSStandbyCarAssetPath, 680.0);
        } else {
            return;
        }
        loadedCustom = NO;
    }

    self.showingCustomPhoto = loadedCustom;
    if (loaded) {
        self.carImageView.image = loaded;
        self.carImageView.layer.cornerRadius = loadedCustom ? 12.0 : 0.0;
        self.carImageView.clipsToBounds = loadedCustom;
    } else {
        // Fallback crisp vector car silhouette if PNG asset is missing
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:72.0 weight:UIImageSymbolWeightLight];
        self.carImageView.image = [UIImage systemImageNamed:@"car.side.fill" withConfiguration:cfg];
        self.carImageView.tintColor = [UIColor colorWithWhite:0.92 alpha:0.90];
    }
    [self layoutCarLightsOverlay];
}

- (void)updateControlButtonStates {
    if (self.lightsEnabled) {
        self.lightsToggleBtn.backgroundColor = [UIColor colorWithRed:0.16 green:0.54 blue:0.98 alpha:0.42];
        self.lightsToggleBtn.layer.borderColor = [UIColor colorWithRed:0.46 green:0.84 blue:1.0 alpha:0.85].CGColor;
        self.lightsToggleBtn.tintColor = [UIColor colorWithRed:1.0 green:0.92 blue:0.56 alpha:1.0];
    } else {
        self.lightsToggleBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        self.lightsToggleBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        self.lightsToggleBtn.tintColor = [UIColor colorWithWhite:0.78 alpha:0.88];
    }

    if (self.motion3DEnabled) {
        self.motion3DBtn.backgroundColor = [UIColor colorWithRed:0.14 green:0.68 blue:0.52 alpha:0.38];
        self.motion3DBtn.layer.borderColor = [UIColor colorWithRed:0.36 green:0.94 blue:0.74 alpha:0.78].CGColor;
        self.motion3DBtn.tintColor = [UIColor colorWithRed:0.42 green:0.98 blue:0.80 alpha:1.0];
    } else {
        self.motion3DBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        self.motion3DBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        self.motion3DBtn.tintColor = [UIColor colorWithWhite:0.78 alpha:0.88];
    }

    if (self.showingCustomPhoto) {
        self.carSwitchBtn.backgroundColor = [UIColor colorWithRed:0.46 green:0.32 blue:0.94 alpha:0.42];
        self.carSwitchBtn.layer.borderColor = [UIColor colorWithRed:0.74 green:0.60 blue:1.0 alpha:0.80].CGColor;
        self.carSwitchBtn.tintColor = [UIColor whiteColor];
    } else {
        self.carSwitchBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
        self.carSwitchBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        self.carSwitchBtn.tintColor = [UIColor colorWithWhite:0.92 alpha:0.95];
    }
}

- (void)updateLightsAppearanceAnimated:(BOOL)animated {
    BOOL on = self.lightsEnabled;
    BOOL showTucsonFlares = (on && !self.showingCustomPhoto);
    void (^apply)(void) = ^{
        self.leftDRLGlowView.alpha = showTucsonFlares ? 0.90 : 0.0;
        self.rightDRLGlowView.alpha = showTucsonFlares ? 0.95 : 0.0;
        self.rightLowBeamGlowView.alpha = showTucsonFlares ? 0.88 : 0.0;
        self.underglowView.alpha = on ? 0.72 : 0.14;
        self.floorSpotlightView.alpha = on ? 0.95 : 0.45;
    };
    if (animated) {
        [UIView animateWithDuration:0.26 animations:apply];
    } else {
        apply();
    }
}

- (void)updateMotion3DAnimationState {
    [self.carImageView.layer removeAnimationForKey:@"cpsStandbyFloat"];
    [self.lightsOverlayView.layer removeAnimationForKey:@"cpsStandbyFloat"];

    BOOL thermalCool = ([NSProcessInfo processInfo].thermalState < NSProcessInfoThermalStateSerious);
    if (!self.activeVisible || !self.motion3DEnabled || !thermalCool) {
        return;
    }

    CABasicAnimation *floatAnim = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    floatAnim.fromValue = @(-2.2);
    floatAnim.toValue = @(2.2);
    floatAnim.duration = 2.8;
    floatAnim.autoreverses = YES;
    floatAnim.repeatCount = HUGE_VALF;
    floatAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    floatAnim.removedOnCompletion = NO;
    [self.carImageView.layer addAnimation:floatAnim forKey:@"cpsStandbyFloat"];
    [self.lightsOverlayView.layer addAnimation:floatAnim forKey:@"cpsStandbyFloat"];
}

- (void)applyTiltTransformAnimated:(BOOL)animated {
    CATransform3D t = CATransform3DIdentity;
    t.m34 = -1.0 / 620.0;
    t = CATransform3DRotate(t, self.tiltAngleY, 0.0, 1.0, 0.0);
    t = CATransform3DRotate(t, self.tiltAngleX, 1.0, 0.0, 0.0);
    if (animated) {
        [UIView animateWithDuration:0.42
                              delay:0
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.carStageContainer.layer.transform = t;
        } completion:nil];
    } else {
        self.carStageContainer.layer.transform = t;
    }
}

+ (CGRect)rightBottomSlotFrameForStandbyFrame:(CGRect)standbyFrame {
    CGRect b = CGRectMake(0, 0, standbyFrame.size.width, standbyFrame.size.height);
    if (b.size.width < 120.0 || b.size.height < 100.0) return CGRectZero;
    CGFloat pad = (b.size.height < 310.0) ? 6.0 : 8.0;
    CGFloat colGap = (b.size.height < 310.0) ? 7.0 : 10.0;
    CGFloat innerW = b.size.width - pad * 2.0 - colGap;
    CGFloat innerH = b.size.height - pad * 2.0;
    CGFloat leftW = round(innerW * 0.53);
    CGFloat rightW = MAX(120.0, innerW - leftW);
    CGFloat rightX = pad + leftW + colGap;
    BOOL compact = (innerH < 300.0);
    CGFloat vGap = compact ? 6.0 : 8.0;
    CGFloat weatherH = round((innerH - vGap) * 0.57);
    CGFloat bottomH = MAX(72.0, innerH - vGap - weatherH);
    CGRect localBottomF = CGRectMake(rightX, pad + weatherH + vGap, rightW, bottomH);
    return CGRectOffset(localBottomF, standbyFrame.origin.x, standbyFrame.origin.y);
}

#pragma mark - Timers & Live Data Refresh

- (void)setActiveVisible:(BOOL)visible {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf setActiveVisible:visible];
        });
        return;
    }
    if (_activeVisible == visible) return;
    _activeVisible = visible;
    if (visible) {
        [[UIDevice currentDevice] setBatteryMonitoringEnabled:YES];
        [[CPSWeatherService sharedInstance] startPassiveUpdatesIfNeeded];
        [[CPSWeatherService sharedInstance] requestRefreshIfNeeded];
        [self loadCarArtworkIfNeeded];
        [self refreshNow];
        [self startTimersIfNeeded];
        [self updateMotion3DAnimationState];
    } else {
        [self stopTimers];
        [self updateMotion3DAnimationState];
        // Release decoded car PNG from RAM while Standby is hidden
        self.carImageView.image = nil;
    }
}

- (void)startTimersIfNeeded {
    if (self.clockTimer) return;
    __weak typeof(self) weakSelf = self;
    self.clockTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf refreshClockAndBattery];
    }];
}

- (void)stopTimers {
    [self.clockTimer invalidate];
    self.clockTimer = nil;
}

- (void)handleBatteryChangedNotification {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleBatteryChangedNotification];
        });
        return;
    }
    if (!self.activeVisible || self.hidden || !self.window) return;
    [self refreshBatteryOnly];
}

- (void)refreshNow {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshNow];
        });
        return;
    }
    [self refreshClockAndBattery];
    [self refreshWeatherCard];
}

- (void)refreshBatteryOnly {
    UIDevice *dev = [UIDevice currentDevice];
    if (!dev.isBatteryMonitoringEnabled) dev.batteryMonitoringEnabled = YES;
    float lvl = dev.batteryLevel;
    NSInteger pct = (lvl >= 0.0f) ? (NSInteger)llroundf(lvl * 100.0f) : 100;
    pct = MIN(MAX(pct, 0), 100);
    UIDeviceBatteryState st = dev.batteryState;
    BOOL charging = (st == UIDeviceBatteryStateCharging || st == UIDeviceBatteryStateFull);
    NSString *bKey = [NSString stringWithFormat:@"%ld_%d", (long)pct, charging ? 1 : 0];
    if ([bKey isEqualToString:self.lastBatteryKey]) return;
    self.lastBatteryKey = bKey;

    self.batteryPercentLabel.text = [NSString stringWithFormat:@"%ld%%", (long)pct];

    NSString *sym = @"battery.100";
    if (charging) {
        sym = @"bolt.fill";
    } else if (pct <= 20) {
        sym = @"battery.25";
    } else if (pct <= 55) {
        sym = @"battery.50";
    } else if (pct <= 82) {
        sym = @"battery.75";
    }
    UIImageSymbolConfiguration *bCfg = [UIImageSymbolConfiguration configurationWithPointSize:11.0 weight:UIImageSymbolWeightBold];
    self.batteryIconView.image = [UIImage systemImageNamed:sym withConfiguration:bCfg];
    if (charging) {
        self.batteryIconView.tintColor = [UIColor colorWithRed:0.24 green:0.96 blue:0.56 alpha:1.0];
    } else if (pct <= 20) {
        self.batteryIconView.tintColor = [UIColor colorWithRed:1.00 green:0.36 blue:0.32 alpha:1.0];
    } else if (pct <= 45) {
        self.batteryIconView.tintColor = [UIColor colorWithRed:1.00 green:0.78 blue:0.26 alpha:1.0];
    } else {
        self.batteryIconView.tintColor = [UIColor colorWithRed:0.32 green:0.94 blue:0.62 alpha:1.0];
    }
}

- (void)refreshClockAndBattery {
    NSDate *now = [NSDate date];
    NSString *clockTxt = [self.timeFormatter stringFromDate:now] ?: @"";
    if (![clockTxt isEqualToString:self.lastClockText]) {
        self.lastClockText = clockTxt;
        self.clockLabel.text = clockTxt;

        static NSCalendar *sVNCal = nil;
        static dispatch_once_t calOnce;
        dispatch_once(&calOnce, ^{
            sVNCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
            sVNCal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Ho_Chi_Minh"] ?: [NSTimeZone localTimeZone];
        });
        NSInteger hour = [sVNCal component:NSCalendarUnitHour fromDate:now];
        NSString *prefix = @"Chào buổi tối";
        if (hour >= 5 && hour < 11) {
            prefix = @"Chào buổi sáng";
        } else if (hour >= 11 && hour < 14) {
            prefix = @"Chào buổi trưa";
        } else if (hour >= 14 && hour < 18) {
            prefix = @"Chào buổi chiều";
        }
        self.greetingLabel.text = [NSString stringWithFormat:@"%@, %@", prefix, self.greetingName ?: @"Tucson 2025"];

        // Solar + Vietnamese Lunar date
        NSString *solarStr = [self.weekdayFormatter stringFromDate:now];
        if (solarStr.length > 0) {
            solarStr = [[[solarStr substringToIndex:1] uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]]
                        stringByAppendingString:[solarStr substringFromIndex:1]];
        }
        NSString *solarShort = nil;
        NSString *lunarShort = nil;
        CPSFormatCurrentSolarAndLunarVN(now, &solarShort, &lunarShort);
        NSString *dateTxt = (lunarShort.length > 0)
            ? [NSString stringWithFormat:@"%@  ·  ÂL %@", solarStr ?: @"", lunarShort]
            : (solarStr ?: @"");
        if (![dateTxt isEqualToString:self.lastDateLunarText]) {
            self.lastDateLunarText = dateTxt;
            self.dateLunarLabel.text = dateTxt;
        }
    }

    [self refreshBatteryOnly];
}

- (void)handleWeatherUpdatedNotification {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleWeatherUpdatedNotification];
        });
        return;
    }
    if (self.hidden || !self.window) return;
    [self refreshWeatherCard];
}

- (void)refreshWeatherCard {
    CPSWeatherService *ws = [CPSWeatherService sharedInstance];

    // AQI color & text
    if (ws.usAQI >= 0) {
        self.aqiLabel.text = [NSString stringWithFormat:@"AQI %ld · %@", (long)ws.usAQI, ws.aqiVietnameseLabel ?: @"Tốt"];
        if (ws.usAQI <= 50) {
            self.aqiLabel.textColor = [UIColor colorWithRed:0.24 green:0.94 blue:0.58 alpha:1.0];
        } else if (ws.usAQI <= 100) {
            self.aqiLabel.textColor = [UIColor colorWithRed:1.00 green:0.84 blue:0.28 alpha:1.0];
        } else if (ws.usAQI <= 150) {
            self.aqiLabel.textColor = [UIColor colorWithRed:1.00 green:0.56 blue:0.22 alpha:1.0];
        } else {
            self.aqiLabel.textColor = [UIColor colorWithRed:1.00 green:0.34 blue:0.34 alpha:1.0];
        }
    } else {
        self.aqiLabel.text = @"AQI -- · Đang cập nhật";
        self.aqiLabel.textColor = [UIColor colorWithRed:0.62 green:0.82 blue:1.00 alpha:0.85];
    }

    self.cityLabel.text = ws.cityCountryUpper.length ? ws.cityCountryUpper : @"VIỆT NAM";

    if (ws.hasWeather) {
        self.tempLabel.text = [NSString stringWithFormat:@"%ld°", (long)ws.temperatureCelsius];
        self.weatherArtView.image = CPSRenderWeatherGraphic(ws.wmoWeatherCode, ws.isDaytime, CGSizeMake(46.0, 40.0));
        self.conditionLabel.text = [(ws.conditionVietnamese ?: @"") uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
        self.highLowHumLabel.text = [NSString stringWithFormat:@"C:%ld°  T:%ld°  Ẩm %ld%%",
                                     (long)ws.highCelsius, (long)ws.lowCelsius, (long)ws.humidityPercent];
    } else {
        self.tempLabel.text = @"--°";
        self.weatherArtView.image = CPSRenderWeatherGraphic(2, YES, CGSizeMake(46.0, 40.0));
        self.conditionLabel.text = @"ĐANG TẢI";
        self.highLowHumLabel.text = @"C:--°  T:--°  Ẩm --%";
    }

    NSArray<NSDictionary *> *hourly = ws.hourlyForecast;
    NSArray<NSString *> *fallbackLabels = @[@"NAY", @"+1H", @"+2H", @"+3H", @"+4H"];
    for (NSInteger i = 0; i < 5; i++) {
        CPSStandbyForecastTile *tile = self.forecastTiles[(NSUInteger)i];
        tile.highlightedNow = (i == 0);
        if (i < (NSInteger)hourly.count) {
            NSDictionary *item = hourly[(NSUInteger)i];
            NSString *lbl = item[@"label"] ?: fallbackLabels[(NSUInteger)i];
            NSInteger temp = [item[@"temp"] integerValue];
            NSInteger code = [item[@"code"] integerValue];
            BOOL isDay = [item[@"isDay"] boolValue];
            tile.hourLabel.text = lbl;
            tile.tempLabel.text = [NSString stringWithFormat:@"%ld°", (long)temp];
            tile.iconView.image = CPSRenderWeatherGraphic(code, isDay, CGSizeMake(20.0, 18.0));
        } else {
            tile.hourLabel.text = fallbackLabels[(NSUInteger)i];
            tile.tempLabel.text = @"--°";
            tile.iconView.image = CPSRenderWeatherGraphic(2, YES, CGSizeMake(20.0, 18.0));
        }
    }
}

#pragma mark - Layout

- (void)layoutCarLightsOverlay {
    CGRect imgBounds = self.carImageView.bounds;
    if (imgBounds.size.width <= 1.0 || imgBounds.size.height <= 1.0) return;

    CGSize imgSize = self.carImageView.image ? self.carImageView.image.size : CGSizeMake(680.0, 402.0);
    CGRect fit = CPSAspectFitImageRect(imgSize, imgBounds);
    self.lightsOverlayView.frame = self.carImageView.frame;

    CGFloat w = fit.size.width;
    CGFloat h = fit.size.height;

    CGFloat shW = w * 0.94;
    CGFloat shH = MAX(14.0, h * 0.22);
    self.carGroundShadowView.frame = CGRectMake(fit.origin.x + (w - shW) * 0.5,
                                                CGRectGetMaxY(fit) - shH * 0.62,
                                                shW,
                                                shH);

    CGFloat lDRL = MAX(18.0, w * 0.13);
    self.leftDRLGlowView.frame = CGRectMake(
        fit.origin.x + w * kCPSTucsonLeftDRLNorm.x - lDRL * 0.5,
        fit.origin.y + h * kCPSTucsonLeftDRLNorm.y - lDRL * 0.5,
        lDRL, lDRL * 0.72);

    CGFloat rDRL = MAX(22.0, w * 0.18);
    self.rightDRLGlowView.frame = CGRectMake(
        fit.origin.x + w * kCPSTucsonRightDRLNorm.x - rDRL * 0.5,
        fit.origin.y + h * kCPSTucsonRightDRLNorm.y - rDRL * 0.5,
        rDRL, rDRL * 0.72);

    CGFloat beam = MAX(26.0, w * 0.22);
    self.rightLowBeamGlowView.frame = CGRectMake(
        fit.origin.x + w * kCPSTucsonRightLowBeamNorm.x - beam * 0.5,
        fit.origin.y + h * kCPSTucsonRightLowBeamNorm.y - beam * 0.5,
        beam, beam * 0.85);

    CGFloat ugW = w * 0.88;
    CGFloat ugH = MAX(18.0, h * 0.24);
    self.underglowView.frame = CGRectMake(
        fit.origin.x + w * kCPSTucsonUnderglowNorm.x - ugW * 0.5,
        fit.origin.y + h * kCPSTucsonUnderglowNorm.y - ugH * 0.5,
        ugW, ugH);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width < 120.0 || b.size.height < 100.0) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.bgGradientLayer.frame = b;
    [CATransaction commit];

    CGFloat pad = (b.size.height < 310.0) ? 6.0 : 8.0;
    CGFloat colGap = (b.size.height < 310.0) ? 7.0 : 10.0;
    CGFloat innerW = b.size.width - pad * 2.0 - colGap;
    CGFloat innerH = b.size.height - pad * 2.0;

    // 8:3 ultra-wide balance: Left Car Stage ~53%, Right Weather+Entertainment Column ~47%
    CGFloat leftW = round(innerW * 0.53);
    CGFloat rightW = MAX(120.0, innerW - leftW);
    CGFloat rightX = pad + leftW + colGap;

    self.ambientGlowView.frame = CGRectMake(-b.size.width * 0.08, b.size.height * 0.14, leftW * 1.15, b.size.height * 0.92);

    // ---- LEFT STAGE ----
    self.leftStageView.frame = CGRectMake(pad, pad, leftW, innerH);
    BOOL compact = (innerH < 300.0);

    CGFloat pillH = compact ? 22.0 : 25.0;
    CGFloat batW = compact ? 62.0 : 68.0;
    CGFloat greetW = MIN(MAX(110.0, leftW - batW - 8.0), 236.0);
    self.greetingPillView.frame = CGRectMake(2.0, 2.0, greetW, pillH);
    self.greetingPillView.layer.cornerRadius = pillH * 0.5;
    CGFloat dotSz = 6.5;
    self.greetingDotView.frame = CGRectMake(8.0, round((pillH - dotSz) * 0.5), dotSz, dotSz);
    self.greetingDotView.layer.cornerRadius = dotSz * 0.5;
    self.greetingDotView.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.greetingDotView.bounds].CGPath;
    self.greetingLabel.font = [UIFont systemFontOfSize:(compact ? 10.0 : 11.0) weight:UIFontWeightSemibold];
    self.greetingLabel.frame = CGRectMake(19.0, 0.0, greetW - 26.0, pillH);

    self.batteryPillView.frame = CGRectMake(leftW - batW - 2.0, 2.0, batW, pillH);
    self.batteryPillView.layer.cornerRadius = pillH * 0.5;
    self.batteryPercentLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 10.0 : 11.0) weight:UIFontWeightBold];
    self.batteryPercentLabel.frame = CGRectMake(6.0, 0.0, batW - 26.0, pillH);
    self.batteryIconView.frame = CGRectMake(batW - 19.0, round((pillH - 13.0) * 0.5), 14.0, 13.0);

    // Clock & Vietnamese Lunar Date
    CGFloat clockY = pillH + (compact ? 4.0 : 8.0);
    CGFloat clockH = compact ? 38.0 : 48.0;
    self.clockLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 36.0 : 46.0) weight:UIFontWeightHeavy];
    self.clockLabel.frame = CGRectMake(4.0, clockY, leftW - 8.0, clockH);

    CGFloat dateH = compact ? 15.0 : 17.0;
    self.dateLunarLabel.font = [UIFont systemFontOfSize:(compact ? 10.5 : 12.0) weight:UIFontWeightMedium];
    self.dateLunarLabel.frame = CGRectMake(5.0, clockY + clockH - 2.0, leftW - 10.0, dateH);

    // Bottom 5 Glass Control Circles
    CGFloat btnSz = compact ? 26.0 : 30.0;
    CGFloat btnGap = compact ? 7.0 : 9.0;
    CGFloat btnY = innerH - btnSz - 2.0;
    NSArray<UIButton *> *ctrls = @[self.dockToggleBtn, self.themeCycleBtn, self.lightsToggleBtn, self.motion3DBtn, self.carSwitchBtn];
    for (NSUInteger i = 0; i < ctrls.count; i++) {
        UIButton *btn = ctrls[i];
        btn.frame = CGRectMake(4.0 + (CGFloat)i * (btnSz + btnGap), btnY, btnSz, btnSz);
        btn.layer.cornerRadius = btnSz * 0.5;
    }

    // 3D Tucson Car Stage fills generous middle-to-bottom area above/beside controls
    CGFloat carTop = CGRectGetMaxY(self.dateLunarLabel.frame) - (compact ? 4.0 : 2.0);
    CGFloat carBot = btnY - (compact ? 2.0 : 4.0);
    CGFloat carH = MAX(72.0, carBot - carTop);
    CGFloat carW = leftW - 6.0;
    CGRect carStageFrame = CGRectMake(3.0, carTop, carW, carH);

    // Save/restore transform cleanly around bounds/center update so 3D tilt never glitches
    CATransform3D savedT = self.carStageContainer.layer.transform;
    self.carStageContainer.layer.transform = CATransform3DIdentity;
    self.carStageContainer.frame = carStageFrame;
    self.carImageView.frame = self.carStageContainer.bounds;
    [self layoutCarLightsOverlay];
    self.carStageContainer.layer.transform = savedT;

    CGFloat spotW = carW * 0.96;
    CGFloat spotH = MAX(28.0, carH * 0.42);
    self.floorSpotlightView.frame = CGRectMake(round((leftW - spotW) * 0.5),
                                               CGRectGetMaxY(carStageFrame) - spotH * 0.72,
                                               spotW,
                                               spotH);

    // ---- RIGHT COLUMN: Top Weather+AQI (~57%) + Bottom Entertainment Slot (~43%) ----
    CGFloat vGap = compact ? 6.0 : 8.0;
    CGFloat weatherH = round((innerH - vGap) * 0.57);
    CGFloat bottomH = MAX(72.0, innerH - vGap - weatherH);

    CGRect weatherF = CGRectMake(rightX, pad, rightW, weatherH);
    self.weatherCardView.frame = weatherF;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.weatherCardGrad.frame = self.weatherCardView.bounds;
    [CATransaction commit];

    CGFloat wp = compact ? 8.0 : 10.0;
    CGFloat wcW = weatherF.size.width - wp * 2.0;
    CGFloat wcH = weatherF.size.height - wp * 2.0;

    // Header row inside Weather Card: AQI (left) + City (right)
    CGFloat headerH = compact ? 14.0 : 16.0;
    self.aqiLabel.font = [UIFont systemFontOfSize:(compact ? 9.5 : 10.5) weight:UIFontWeightBold];
    self.cityLabel.font = [UIFont systemFontOfSize:(compact ? 9.0 : 10.0) weight:UIFontWeightSemibold];
    self.aqiLabel.frame = CGRectMake(wp, wp, round(wcW * 0.52), headerH);
    self.cityLabel.textAlignment = NSTextAlignmentRight;
    self.cityLabel.frame = CGRectMake(wp + round(wcW * 0.52), wp, wcW - round(wcW * 0.52), headerH);

    // Bottom 5-hour forecast strip inside Weather Card
    CGFloat stripH = compact ? MIN(54.0, round(wcH * 0.44)) : MIN(64.0, round(wcH * 0.43));
    CGFloat stripY = weatherF.size.height - wp - stripH;
    CGFloat tileGap = 5.0;
    CGFloat tileW = floor((wcW - tileGap * 4.0) / 5.0);
    for (NSInteger i = 0; i < 5; i++) {
        CPSStandbyForecastTile *tile = self.forecastTiles[(NSUInteger)i];
        tile.frame = CGRectMake(wp + (CGFloat)i * (tileW + tileGap), stripY, tileW, stripH);
    }

    // Middle Hero row inside Weather Card: Temp + Cloud/Sun Graphic + Condition/High-Low-Hum
    CGFloat heroY = wp + headerH + 2.0;
    CGFloat heroH = MAX(28.0, stripY - heroY - 4.0);
    CGFloat tempW = compact ? 64.0 : 76.0;
    CGFloat artSz = MIN(heroH + 4.0, compact ? 42.0 : 50.0);
    self.tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 30.0 : 36.0) weight:UIFontWeightHeavy];
    self.tempLabel.frame = CGRectMake(wp, heroY, tempW, heroH);
    self.weatherArtView.frame = CGRectMake(wp + tempW, round(heroY + (heroH - artSz) * 0.5), artSz, artSz);

    CGFloat condX = wp + tempW + artSz + 4.0;
    CGFloat condW = MAX(40.0, weatherF.size.width - wp - condX);
    self.conditionLabel.font = [UIFont systemFontOfSize:(compact ? 10.5 : 12.0) weight:UIFontWeightHeavy];
    self.highLowHumLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 9.0 : 10.0) weight:UIFontWeightMedium];
    self.conditionLabel.frame = CGRectMake(condX, heroY + round(heroH * 0.10), condW, round(heroH * 0.44));
    self.highLowHumLabel.frame = CGRectMake(condX, heroY + round(heroH * 0.54), condW, round(heroH * 0.40));

    // Bottom Entertainment Slot frame (exposed in superview coordinates for CPSSplitRootWindow)
    CGRect localBottomF = CGRectMake(rightX, CGRectGetMaxY(weatherF) + vGap, rightW, bottomH);
    self.bottomSlotBackdropView.frame = localBottomF;
    self.rightBottomSlotFrameInSuperview = CGRectOffset(localBottomF, self.frame.origin.x, self.frame.origin.y);
}

#pragma mark - User Interactions

- (void)notifyInteract {
    if ([self.delegate respondsToSelector:@selector(standbyViewDidInteract:)]) {
        [self.delegate standbyViewDidInteract:self];
    }
}

- (void)handleWeatherCardTap {
    [self notifyInteract];
    [[CPSWeatherService sharedInstance] requestRefreshIfNeeded];
    [UIView animateWithDuration:0.12 animations:^{
        self.weatherCardView.alpha = 0.78;
    } completion:^(__unused BOOL f) {
        [UIView animateWithDuration:0.20 animations:^{
            self.weatherCardView.alpha = 1.0;
        }];
    }];
}

- (void)handleCarStageTap {
    [self notifyInteract];
    // Brief headlight flash greeting on tap
    if (self.lightsEnabled && !self.showingCustomPhoto) {
        [UIView animateWithDuration:0.10 animations:^{
            self.rightLowBeamGlowView.transform = CGAffineTransformMakeScale(1.32, 1.32);
            self.rightDRLGlowView.transform = CGAffineTransformMakeScale(1.25, 1.25);
        } completion:^(__unused BOOL f) {
            [UIView animateWithDuration:0.24 animations:^{
                self.rightLowBeamGlowView.transform = CGAffineTransformIdentity;
                self.rightDRLGlowView.transform = CGAffineTransformIdentity;
            }];
        }];
    }
}

- (void)handleCarStagePan:(UIPanGestureRecognizer *)pan {
    [self notifyInteract];
    CGPoint tr = [pan translationInView:self.leftStageView];
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        self.tiltAngleX = 0.0;
        self.tiltAngleY = 0.0;
        [self applyTiltTransformAnimated:YES];
    } else {
        self.tiltAngleY = MIN(MAX(tr.x / 180.0 * 0.28, -0.32), 0.32);
        self.tiltAngleX = MIN(MAX(-tr.y / 140.0 * 0.16, -0.18), 0.18);
        [self applyTiltTransformAnimated:NO];
    }
}

- (void)handleDockToggleTap {
    [self notifyInteract];
    if ([self.delegate respondsToSelector:@selector(standbyViewDidRequestToggleDock:)]) {
        [self.delegate standbyViewDidRequestToggleDock:self];
    }
}

- (void)handleThemeCycleTap {
    [self notifyInteract];
    self.themeIndex = (self.themeIndex + 1) % 4;
    [self applyThemeColors];
    if ([self.delegate respondsToSelector:@selector(standbyView:didChangeThemeIndex:)]) {
        [self.delegate standbyView:self didChangeThemeIndex:self.themeIndex];
    }
}

- (void)handleLightsToggleTap {
    [self notifyInteract];
    self.lightsEnabled = !self.lightsEnabled;
    [self updateLightsAppearanceAnimated:YES];
    [self updateControlButtonStates];
    if ([self.delegate respondsToSelector:@selector(standbyView:didToggleLights:)]) {
        [self.delegate standbyView:self didToggleLights:self.lightsEnabled];
    }
}

- (void)handleMotion3DToggleTap {
    [self notifyInteract];
    self.motion3DEnabled = !self.motion3DEnabled;
    [self updateControlButtonStates];
    [self updateMotion3DAnimationState];
    if ([self.delegate respondsToSelector:@selector(standbyView:didToggleMotion3D:)]) {
        [self.delegate standbyView:self didToggleMotion3D:self.motion3DEnabled];
    }
}

- (void)handleCarSwitchTap {
    [self notifyInteract];
    self.tiltAngleX = 0.0;
    self.tiltAngleY = 0.0;
    [self applyTiltTransformAnimated:YES];

    BOOL hasCustom = [[NSFileManager defaultManager] fileExistsAtPath:kCPSStandbyCustomCarPath];
    if (hasCustom) {
        self.useCustomPhoto = !self.useCustomPhoto;
        [self loadCarArtworkIfNeeded];
        [self updateLightsAppearanceAnimated:YES];
        [self updateControlButtonStates];
        if ([self.delegate respondsToSelector:@selector(standbyView:didToggleCustomPhoto:)]) {
            [self.delegate standbyView:self didToggleCustomPhoto:self.useCustomPhoto];
        }
    } else {
        // Subtle bounce + headlight flash when already on built-in Tucson 2025
        [self handleCarStageTap];
    }
}

@end
