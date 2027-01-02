#import "CPSTrafficHUDView.h"
#import "CPSLogger.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <math.h>

#pragma mark - Bounded Authentic VietMap PNG Icon Cache (ImageIO Downsampled <= 96px)

static NSCache<NSString *, UIImage *> *CPSHUDOriginalIconCache(void) {
    static NSCache<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 48;
        cache.totalCostLimit = 3 * 1024 * 1024; // ~3 MiB upper ceiling (46 signs @ 96px ~= 1.6 MiB)
    });
    return cache;
}

static BOOL CPSIsPNGDataValid(NSData *data) {
    if (![data isKindOfClass:[NSData class]] || data.length < 64 || data.length > 131072) return NO;
    static const unsigned char kSig[8] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
    return (memcmp(data.bytes, kSig, 8) == 0);
}

static UIImage *CPSDecodeDownsampledPNG(NSData *pngData, NSUInteger *outCostBytes) {
    if (!CPSIsPNGDataValid(pngData)) return nil;
    NSDictionary *srcOpts = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)pngData, (__bridge CFDictionaryRef)srcOpts);
    if (!src) return nil;

    NSDictionary *thumbOpts = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @96
    };
    CGImageRef cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)thumbOpts);
    CFRelease(src);
    if (!cgImg) return nil;

    NSUInteger w = (NSUInteger)CGImageGetWidth(cgImg);
    NSUInteger h = (NSUInteger)CGImageGetHeight(cgImg);
    if (outCostBytes) *outCostBytes = MAX((NSUInteger)4096, w * h * 4);
    UIImage *img = [UIImage imageWithCGImage:cgImg scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cgImg);
    return img;
}

#pragma mark - Active Alert Slot Model

@interface CPSHUDAlertItem : NSObject
@property (nonatomic, assign) CPSHUDSignType signType;
@property (nonatomic, assign) NSInteger badgeValue;
@property (nonatomic, assign) NSInteger distanceMeters;
@property (nonatomic, assign) BOOL exitVariant;
@property (nonatomic, copy) NSString *iconKey;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@end

@implementation CPSHUDAlertItem
@end

#pragma mark - Individual Vertical Alert Slot View (Authentic VietMap PNG or QCVN Vector + Distance Pill)

@interface CPSHUDAlertSlotView : UIView
@property (nonatomic, strong) UIImageView *signImageView;
@property (nonatomic, strong) UILabel *distancePillLabel;
@property (nonatomic, assign) BOOL urgentStyle;
@property (nonatomic, copy) NSString *cachedSignKey;
@end

@implementation CPSHUDAlertSlotView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        _signImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _signImageView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_signImageView];

        _distancePillLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _distancePillLabel.textAlignment = NSTextAlignmentCenter;
        _distancePillLabel.textColor = [UIColor whiteColor];
        _distancePillLabel.clipsToBounds = YES;
        _distancePillLabel.adjustsFontSizeToFitWidth = YES;
        _distancePillLabel.minimumScaleFactor = 0.72;
        [self addSubview:_distancePillLabel];
    }
    return self;
}

static void CPSHUDLogRenderModeOnce(BOOL usedPNG, NSString *iconKey, CPSHUDSignType signType) {
    if (!iconKey.length) return;
    static NSMutableSet<NSString *> *sLogged = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLogged = [NSMutableSet set];
    });
    NSString *tag = [NSString stringWithFormat:@"%d|%@|%ld", usedPNG ? 1 : 0, iconKey, (long)signType];
    @synchronized (sLogged) {
        if ([sLogged containsObject:tag]) return;
        if (sLogged.count >= 96) [sLogged removeAllObjects];
        [sLogged addObject:tag];
    }
    CPSLog(@"HUD_ICON", @"Rendered slot mode=%@ key=%@ sign=%ld",
           usedPNG ? @"PNG_VIETMAP" : @"VEC_FALLBACK", iconKey, (long)signType);
}

- (void)configureWithItem:(CPSHUDAlertItem *)item signSize:(CGFloat)signSize scale:(CGFloat)scale compactScreen:(BOOL)compactScreen {
    UIImage *origImg = item.iconKey.length ? [CPSHUDOriginalIconCache() objectForKey:item.iconKey] : nil;
    NSString *key = origImg
        ? [NSString stringWithFormat:@"PNG|%@", item.iconKey]
        : [NSString stringWithFormat:@"VEC|%ld|%ld|%d|%d",
           (long)item.signType, (long)item.badgeValue, item.exitVariant ? 1 : 0, (int)llround(signSize)];
    if (![key isEqualToString:self.cachedSignKey] || !self.signImageView.image) {
        self.cachedSignKey = key;
        if (origImg) {
            self.signImageView.image = origImg;
            CPSHUDLogRenderModeOnce(YES, item.iconKey, item.signType);
        } else {
            self.signImageView.image = CPSRenderQCVNSignImage(item.signType,
                                                              signSize,
                                                              item.badgeValue,
                                                              YES,
                                                              item.exitVariant);
            CPSHUDLogRenderModeOnce(NO, item.iconKey, item.signType);
        }
    }
    BOOL newUrgent = CPSHUDSignUsesUrgentDistancePill(item.signType);
    BOOL styleChanged = (newUrgent != self.urgentStyle);
    self.urgentStyle = newUrgent;

    BOOL wasDistHidden = self.distancePillLabel.hidden;
    if (item.distanceMeters > 0) {
        self.distancePillLabel.hidden = NO;
        NSString *distTxt = (item.distanceMeters >= 1000)
            ? [NSString stringWithFormat:@"%.1fkm", item.distanceMeters / 1000.0]
            : [NSString stringWithFormat:@"%ldm", (long)item.distanceMeters];
        if (![self.distancePillLabel.text isEqualToString:distTxt]) {
            self.distancePillLabel.text = distTxt;
        }
    } else {
        self.distancePillLabel.hidden = YES;
    }

    CGFloat fsz = MIN(MAX((compactScreen ? 8.5 : 10.0) * scale, 6.5), 17.0);
    if (fabs(self.distancePillLabel.font.pointSize - fsz) > 0.25) {
        self.distancePillLabel.font = [UIFont monospacedDigitSystemFontOfSize:fsz weight:UIFontWeightHeavy];
    }
    if (styleChanged || !self.distancePillLabel.backgroundColor) {
        if (self.urgentStyle) {
            self.distancePillLabel.backgroundColor = [UIColor colorWithRed:0.91 green:0.28 blue:0.14 alpha:0.96];
            self.distancePillLabel.layer.borderWidth = 0.8;
            self.distancePillLabel.layer.borderColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.42 alpha:0.65].CGColor;
        } else {
            self.distancePillLabel.backgroundColor = [UIColor colorWithRed:0.09 green:0.15 blue:0.22 alpha:0.86];
            self.distancePillLabel.layer.borderWidth = 0.9;
            self.distancePillLabel.layer.borderColor = [UIColor colorWithRed:0.62 green:0.78 blue:0.95 alpha:0.52].CGColor;
        }
    }
    if (wasDistHidden != self.distancePillLabel.hidden) {
        [self setNeedsLayout];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 6.0 || h < 6.0) return;

    if (self.distancePillLabel.hidden) {
        CGFloat s = MIN(w - 2.0, h - 4.0);
        self.signImageView.frame = CGRectMake((w - s) * 0.5, (h - s) * 0.5, s, s);
        return;
    }

    CGFloat pillH = MIN(MAX(round(h * 0.285), 9.0), 24.0);
    CGFloat gap = MAX(1.0, round(h * 0.03));
    CGFloat signD = MIN(w - 3.0, MAX(12.0, h - pillH - gap));
    CGFloat topY = MAX(0.0, (h - (signD + gap + pillH)) * 0.5);

    self.signImageView.frame = CGRectMake((w - signD) * 0.5, topY, signD, signD);
    self.distancePillLabel.frame = CGRectMake(1.0, topY + signD + gap, w - 2.0, pillH);
    self.distancePillLabel.layer.cornerRadius = pillH * 0.5;
}

@end

#pragma mark - Bottom R411 Lane Guidance Canvas View

@interface CPSLaneGuidanceView : UIView
@property (nonatomic, copy) NSArray<NSDictionary *> *lanes; // @[@{@"dirs": @"SL", @"active": @YES}, ...]
@end

@implementation CPSLaneGuidanceView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)setLanes:(NSArray<NSDictionary *> *)lanes {
    if (_lanes == lanes || [_lanes isEqualToArray:lanes]) return;
    _lanes = [lanes copy];
    [self setNeedsDisplay];
}

static void CPSDrawArrowHead(CGContextRef ctx, CGPoint tip, CGFloat angleRad, CGFloat size) {
    CGFloat a1 = angleRad + M_PI - 0.58;
    CGFloat a2 = angleRad + M_PI + 0.58;
    UIBezierPath *head = [UIBezierPath bezierPath];
    head.lineWidth = MAX(1.4, size * 0.36);
    head.lineCapStyle = kCGLineCapRound;
    head.lineJoinStyle = kCGLineJoinRound;
    [head moveToPoint:CGPointMake(tip.x + cos(a1) * size, tip.y + sin(a1) * size)];
    [head addLineToPoint:tip];
    [head addLineToPoint:CGPointMake(tip.x + cos(a2) * size, tip.y + sin(a2) * size)];
    [head stroke];
}

- (void)drawRect:(CGRect)rect {
    NSUInteger count = self.lanes.count;
    if (count == 0) return;

    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGFloat w = rect.size.width;
    CGFloat h = rect.size.height;
    CGFloat padX = MAX(6.0, h * 0.28);
    CGFloat usableW = MAX(10.0, w - padX * 2.0);
    CGFloat laneW = usableW / (CGFloat)count;
    CGFloat topY = h * 0.22;
    CGFloat stemBottomY = h * 0.75;
    CGFloat barY = h * 0.87;
    CGFloat strokeW = MIN(MAX(h * 0.082, 1.4), 5.0);
    CGFloat headSz = MIN(MAX(h * 0.165, 3.0), 10.5);

    // 1. Dashed vertical dividers between lanes
    CGContextSaveGState(ctx);
    CGFloat dash[] = {3.2, 3.0};
    CGContextSetLineDash(ctx, 0, dash, 2);
    CGContextSetLineWidth(ctx, 1.3);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.74 alpha:0.55].CGColor);
    for (NSUInteger i = 1; i < count; i++) {
        CGFloat x = padX + laneW * (CGFloat)i;
        CGContextMoveToPoint(ctx, x, h * 0.16);
        CGContextAddLineToPoint(ctx, x, h * 0.84);
    }
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    // 2. Lane arrows + emerald active bottom bars
    for (NSUInteger i = 0; i < count; i++) {
        NSDictionary *lane = self.lanes[i];
        NSString *dirs = [lane[@"dirs"] uppercaseString] ?: @"S";
        BOOL active = [lane[@"active"] boolValue];

        CGFloat cx = padX + laneW * ((CGFloat)i + 0.5);
        UIColor *arrowCol = active
            ? [UIColor colorWithWhite:0.98 alpha:0.98]
            : [UIColor colorWithWhite:0.68 alpha:0.46];
        [arrowCol setStroke];

        BOOL hasS = [dirs containsString:@"S"];
        BOOL hasL = [dirs containsString:@"L"];
        BOOL hasR = [dirs containsString:@"R"];
        BOOL hasU = [dirs containsString:@"U"];

        // Shared lower stem
        CGFloat branchY = h * 0.53;
        UIBezierPath *stem = [UIBezierPath bezierPath];
        stem.lineWidth = strokeW;
        stem.lineCapStyle = kCGLineCapRound;
        [stem moveToPoint:CGPointMake(cx, stemBottomY)];
        [stem addLineToPoint:CGPointMake(cx, hasS ? topY : branchY)];
        [stem stroke];

        if (hasS) {
            CPSDrawArrowHead(ctx, CGPointMake(cx, topY), -M_PI_2, headSz);
        }

        if (hasL) {
            CGFloat lx = cx - MIN(laneW * 0.30, h * 0.30);
            CGFloat ly = h * 0.34;
            UIBezierPath *lp = [UIBezierPath bezierPath];
            lp.lineWidth = strokeW;
            lp.lineCapStyle = kCGLineCapRound;
            lp.lineJoinStyle = kCGLineJoinRound;
            [lp moveToPoint:CGPointMake(cx, branchY)];
            [lp addQuadCurveToPoint:CGPointMake(lx, ly) controlPoint:CGPointMake(cx, ly)];
            [lp stroke];
            CPSDrawArrowHead(ctx, CGPointMake(lx, ly), M_PI, headSz * 0.92);
        }

        if (hasR) {
            CGFloat rx = cx + MIN(laneW * 0.30, h * 0.30);
            CGFloat ry = h * 0.34;
            UIBezierPath *rp = [UIBezierPath bezierPath];
            rp.lineWidth = strokeW;
            rp.lineCapStyle = kCGLineCapRound;
            rp.lineJoinStyle = kCGLineJoinRound;
            [rp moveToPoint:CGPointMake(cx, branchY)];
            [rp addQuadCurveToPoint:CGPointMake(rx, ry) controlPoint:CGPointMake(cx, ry)];
            [rp stroke];
            CPSDrawArrowHead(ctx, CGPointMake(rx, ry), 0.0, headSz * 0.92);
        }

        if (hasU) {
            CGFloat ux = cx - MIN(laneW * 0.28, h * 0.26);
            UIBezierPath *up = [UIBezierPath bezierPath];
            up.lineWidth = strokeW;
            up.lineCapStyle = kCGLineCapRound;
            [up moveToPoint:CGPointMake(cx, branchY)];
            [up addArcWithCenter:CGPointMake((cx + ux) * 0.5, h * 0.38)
                          radius:(cx - ux) * 0.5
                      startAngle:0
                        endAngle:M_PI
                       clockwise:NO];
            [up addLineToPoint:CGPointMake(ux, h * 0.62)];
            [up stroke];
            CPSDrawArrowHead(ctx, CGPointMake(ux, h * 0.62), M_PI_2, headSz * 0.85);
        }

        // Glowing emerald green underline bar for active recommended lane
        if (active) {
            CGFloat barW = MIN(laneW * 0.62, 18.0);
            CGFloat barH = (h < 28.0) ? 2.4 : 3.0;
            UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(cx - barW * 0.5, barY - barH * 0.5, barW, barH)
                                                           cornerRadius:barH * 0.5];
            [[UIColor colorWithRed:0.20 green:0.92 blue:0.48 alpha:0.98] setFill];
            [bar fill];
        }
    }
}

@end

#pragma mark - Main Glass-Pill Traffic Alert HUD View

@interface CPSTrafficHUDView ()
@property (nonatomic, strong) UIView *mainPillView;
@property (nonatomic, strong) UIImageView *limitSignView;
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *sourceHintLabel;
@property (nonatomic, strong) UIView *dividerView;
@property (nonatomic, strong) NSArray<CPSHUDAlertSlotView *> *slotViews;
@property (nonatomic, strong) UILabel *noticeLabel;

@property (nonatomic, strong) UIView *lanePillView;
@property (nonatomic, strong) CPSLaneGuidanceView *laneCanvasView;

@property (nonatomic, assign) NSInteger speedKmh;
@property (nonatomic, assign) NSInteger speedLimit;
@property (nonatomic, copy) NSString *sourceTag;
@property (nonatomic, copy) NSString *temporaryNotice;
@property (nonatomic, strong) NSMutableArray<CPSHUDAlertItem *> *activeAlerts;
@property (nonatomic, copy) NSArray<NSDictionary *> *activeLanes;
@property (nonatomic, assign) NSTimeInterval lanesExpiresAt;

@property (nonatomic, strong) NSTimer *expirySweepTimer;
@property (nonatomic, strong) NSTimer *noticeTimer;
@property (nonatomic, assign) BOOL overspeedAnimating;
@property (nonatomic, assign) BOOL isOverspeed;
@property (nonatomic, assign) NSUInteger demoGeneration;
@property (nonatomic, copy) NSString *cachedLimitSignKey;
@property (nonatomic, copy) NSString *cachedLayoutSignature;
@end

@implementation CPSTrafficHUDView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _speedKmh = -1;
        _speedLimit = 0;
        _sourceTag = @"HUD";
        _configuredSource = CPSHUDSourceAuto;
        _enabledSignMask = kCPSHUDSignMaskAll;
        _laneGuidanceEnabled = YES;
        _overspeedFlashEnabled = YES;
        _hudScale = 1.0;
        _distanceOffsetMeters = -20;
        _activeAlerts = [NSMutableArray array];

        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = NO;

        // ---- 1. Top Main Frosted-OLED Pill (Lightweight translucent backdrop, zero live GPU blur pass) ----
        _mainPillView = [[UIView alloc] initWithFrame:CGRectZero];
        _mainPillView.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.15 alpha:0.86];
        _mainPillView.clipsToBounds = YES;
        _mainPillView.layer.borderWidth = 1.3;
        _mainPillView.layer.borderColor = [UIColor colorWithRed:0.36 green:0.66 blue:1.0 alpha:0.76].CGColor;
        [self addSubview:_mainPillView];

        // Current Speed Limit Circular QCVN Badge (Leftmost)
        _limitSignView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _limitSignView.contentMode = UIViewContentModeScaleAspectFit;
        _limitSignView.userInteractionEnabled = NO;
        [_mainPillView addSubview:_limitSignView];

        // Big Bold Live GPS Speed Digits
        _speedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _speedLabel.text = @"--";
        _speedLabel.textAlignment = NSTextAlignmentCenter;
        _speedLabel.textColor = [UIColor colorWithRed:0.94 green:1.0 blue:0.96 alpha:1.0];
        _speedLabel.adjustsFontSizeToFitWidth = YES;
        _speedLabel.minimumScaleFactor = 0.72;
        _speedLabel.userInteractionEnabled = NO;
        [_mainPillView addSubview:_speedLabel];

        // Subtle source micro-badge (visible only when idle with no GPS lock yet)
        _sourceHintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _sourceHintLabel.textAlignment = NSTextAlignmentCenter;
        _sourceHintLabel.font = [UIFont systemFontOfSize:7.5 weight:UIFontWeightBold];
        _sourceHintLabel.textColor = [UIColor colorWithRed:0.55 green:0.86 blue:1.0 alpha:0.92];
        _sourceHintLabel.userInteractionEnabled = NO;
        [_mainPillView addSubview:_sourceHintLabel];

        // Subtle vertical divider between Speed block and Upcoming Alert slots
        _dividerView = [[UIView alloc] initWithFrame:CGRectZero];
        _dividerView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.24];
        _dividerView.hidden = YES;
        _dividerView.userInteractionEnabled = NO;
        [_mainPillView addSubview:_dividerView];

        // 3 Reusable Upcoming Alert Slot Views
        NSMutableArray<CPSHUDAlertSlotView *> *slots = [NSMutableArray arrayWithCapacity:3];
        for (int i = 0; i < 3; i++) {
            CPSHUDAlertSlotView *sv = [[CPSHUDAlertSlotView alloc] initWithFrame:CGRectZero];
            sv.hidden = YES;
            [_mainPillView addSubview:sv];
            [slots addObject:sv];
        }
        _slotViews = slots;

        // Temporary status notice label (for long-press source switching)
        _noticeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _noticeLabel.textColor = [UIColor colorWithRed:0.78 green:0.92 blue:1.0 alpha:1.0];
        _noticeLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _noticeLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _noticeLabel.hidden = YES;
        _noticeLabel.userInteractionEnabled = NO;
        [_mainPillView addSubview:_noticeLabel];

        // ---- 2. Optional Bottom R411 Lane Guidance Pill ----
        _lanePillView = [[UIView alloc] initWithFrame:CGRectZero];
        _lanePillView.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.15 alpha:0.86];
        _lanePillView.clipsToBounds = YES;
        _lanePillView.hidden = YES;
        _lanePillView.layer.borderWidth = 1.2;
        _lanePillView.layer.borderColor = [UIColor colorWithRed:0.36 green:0.66 blue:1.0 alpha:0.76].CGColor;
        [self addSubview:_lanePillView];

        _laneCanvasView = [[CPSLaneGuidanceView alloc] initWithFrame:CGRectZero];
        [_lanePillView addSubview:_laneCanvasView];

        // Gestures: Drag anywhere, Long-press cycle source (always full HUD — no compact collapse)
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:pan];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.50;
        [self addGestureRecognizer:lp];

        [self applyVisualStateAnimated:NO];
    }
    return self;
}

- (void)dealloc {
    [self stopTimers];
}

- (void)stopTimers {
    [self.expirySweepTimer invalidate];
    self.expirySweepTimer = nil;
    [self.noticeTimer invalidate];
    self.noticeTimer = nil;
    if (self.overspeedAnimating) {
        [self.mainPillView.layer removeAnimationForKey:@"cpsOverspeedPulse"];
        self.overspeedAnimating = NO;
    }
}

- (void)syncExpirySweepTimer {
    BOOL needSweep = (self.activeAlerts.count > 0 || self.activeLanes.count > 0);
    if (needSweep && !self.expirySweepTimer) {
        __weak typeof(self) weakSelf = self;
        self.expirySweepTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(__unused NSTimer *t) {
            [weakSelf sweepExpiredItems];
        }];
    } else if (!needSweep && self.expirySweepTimer) {
        [self.expirySweepTimer invalidate];
        self.expirySweepTimer = nil;
    }
}

// Pass touches outside the visible rounded pills straight through to underlying CarPlay UI
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.05) return nil;
    if (CGRectContainsPoint(CGRectInset(self.mainPillView.frame, -3.0, -3.0), point)) {
        return self;
    }
    if (!self.lanePillView.hidden && CGRectContainsPoint(CGRectInset(self.lanePillView.frame, -3.0, -3.0), point)) {
        return self;
    }
    return nil;
}

- (void)setConfiguredSource:(CPSHUDSource)configuredSource {
    _configuredSource = configuredSource;
    if (self.speedKmh < 0 && self.activeAlerts.count == 0) {
        switch (configuredSource) {
            case CPSHUDSourceVietmap: self.sourceTag = @"VM"; break;
            case CPSHUDSourceGOFA:    self.sourceTag = @"GF"; break;
            case CPSHUDSourceWaze:    self.sourceTag = @"WZ"; break;
            case CPSHUDSourceAuto:    self.sourceTag = @"HUD"; break;
        }
        [self applyVisualStateAnimated:NO];
    }
}

- (void)setEnabledSignMask:(uint32_t)enabledSignMask {
    uint32_t clean = (enabledSignMask & kCPSHUDSignMaskAll);
    if (_enabledSignMask == clean) return;
    _enabledSignMask = clean;
    [self applyVisualStateAnimated:YES];
}

- (void)setLaneGuidanceEnabled:(BOOL)laneGuidanceEnabled {
    if (_laneGuidanceEnabled == laneGuidanceEnabled) return;
    _laneGuidanceEnabled = laneGuidanceEnabled;
    [self applyVisualStateAnimated:YES];
}

- (void)setOverspeedFlashEnabled:(BOOL)overspeedFlashEnabled {
    if (_overspeedFlashEnabled == overspeedFlashEnabled) return;
    _overspeedFlashEnabled = overspeedFlashEnabled;
    [self applyVisualStateAnimated:YES];
}

- (void)setHudScale:(CGFloat)hudScale {
    CGFloat clamped = MIN(MAX(hudScale, 0.50), 2.00);
    if (fabs(_hudScale - clamped) < 0.005) return;
    _hudScale = clamped;
    [self applyVisualStateAnimated:YES];
}

- (void)applyPreferencesSource:(CPSHUDSource)source
               enabledSignMask:(uint32_t)mask
                  laneGuidance:(BOOL)lanes
                overspeedFlash:(BOOL)flash
                      hudScale:(CGFloat)scale {
    uint32_t cleanMask = (mask & kCPSHUDSignMaskAll);
    CGFloat clampedScale = MIN(MAX(scale > 0.0 ? scale : 1.0, 0.50), 2.00);
    BOOL changed = (_configuredSource != source ||
                    _enabledSignMask != cleanMask ||
                    _laneGuidanceEnabled != lanes ||
                    _overspeedFlashEnabled != flash ||
                    fabs(_hudScale - clampedScale) >= 0.005);
    _configuredSource = source;
    _enabledSignMask = cleanMask;
    _laneGuidanceEnabled = lanes;
    _overspeedFlashEnabled = flash;
    _hudScale = clampedScale;
    if (changed || !self.limitSignView.image) {
        [self applyVisualStateAnimated:NO];
    }
}

+ (BOOL)storeOriginalPNGData:(NSData *)pngData forIconKey:(NSString *)iconKey {
    if (!iconKey.length || !pngData.length) return NO;
    NSCache<NSString *, UIImage *> *cache = CPSHUDOriginalIconCache();
    if ([cache objectForKey:iconKey]) return YES;
    NSUInteger cost = 0;
    UIImage *img = CPSDecodeDownsampledPNG(pngData, &cost);
    if (!img) return NO;
    [cache setObject:img forKey:iconKey cost:cost];
    return YES;
}

+ (UIImage *)cachedOriginalIconForKey:(NSString *)iconKey {
    if (!iconKey.length) return nil;
    return [CPSHUDOriginalIconCache() objectForKey:iconKey];
}

+ (void)purgeOriginalIconCache {
    [CPSHUDOriginalIconCache() removeAllObjects];
}

- (void)refreshIconIfShowingKey:(NSString *)iconKey {
    if (!iconKey.length) return;
    BOOL found = NO;
    for (CPSHUDAlertItem *it in self.activeAlerts) {
        if ([it.iconKey isEqualToString:iconKey]) {
            found = YES;
            break;
        }
    }
    if (!found) return;
    for (CPSHUDAlertSlotView *sv in self.slotViews) {
        sv.cachedSignKey = nil;
    }
    [self applyVisualStateAnimated:NO];
}

- (void)clearSignImageCache {
    self.cachedLimitSignKey = nil;
    for (CPSHUDAlertSlotView *sv in self.slotViews) {
        sv.cachedSignKey = nil;
    }
    [CPSTrafficHUDView purgeOriginalIconCache];
}

- (CGFloat)effectiveHUDScaleForBounds:(CGRect)containerBounds {
    CGFloat sc = MIN(MAX(self.hudScale > 0.0 ? self.hudScale : 1.0, 0.50), 2.00);
    if (containerBounds.size.height > 40.0) {
        BOOL compactScreen = [self isCompactContainer:containerBounds];
        CGFloat baseH = compactScreen ? 44.0 : 56.0;
        CGFloat maxAllowedH = MAX(52.0, containerBounds.size.height * 0.42);
        if (baseH * sc > maxAllowedH) {
            sc = MAX(0.50, maxAllowedH / baseH);
        }
    }
    return sc;
}

#pragma mark - Filtering & Expiry

- (NSArray<CPSHUDAlertItem *> *)visibleFilteredAlerts {
    NSTimeInterval now = CACurrentMediaTime();
    NSMutableArray<CPSHUDAlertItem *> *list = [NSMutableArray array];
    for (CPSHUDAlertItem *item in self.activeAlerts) {
        if (item.expiresAt <= now) continue;
        if ((self.enabledSignMask & CPSHUDSignBit(item.signType)) == 0) continue;
        [list addObject:item];
    }

    // Order: NextSpeed first on left (matching photo-1: [80 200m] then [Cam 350m]), then urgent signs, then advisory
    [list sortUsingComparator:^NSComparisonResult(CPSHUDAlertItem *a, CPSHUDAlertItem *b) {
        NSInteger pa = (a.signType == CPSHUDSignNextSpeed) ? 0 : (CPSHUDSignUsesUrgentDistancePill(a.signType) ? 1 : 2);
        NSInteger pb = (b.signType == CPSHUDSignNextSpeed) ? 0 : (CPSHUDSignUsesUrgentDistancePill(b.signType) ? 1 : 2);
        if (pa != pb) return (pa < pb) ? NSOrderedAscending : NSOrderedDescending;
        if (a.signType != b.signType) return (a.signType < b.signType) ? NSOrderedAscending : NSOrderedDescending;
        if (a.distanceMeters != b.distanceMeters) {
            if (a.distanceMeters == 0) return NSOrderedDescending;
            if (b.distanceMeters == 0) return NSOrderedAscending;
            return (a.distanceMeters < b.distanceMeters) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [(a.iconKey ?: @"") compare:(b.iconKey ?: @"")];
    }];

    if (list.count > 3) {
        return [list subarrayWithRange:NSMakeRange(0, 3)];
    }
    return list;
}

- (void)sweepExpiredItems {
    NSTimeInterval now = CACurrentMediaTime();
    BOOL changed = NO;

    for (NSInteger i = (NSInteger)self.activeAlerts.count - 1; i >= 0; i--) {
        if (self.activeAlerts[(NSUInteger)i].expiresAt <= now) {
            [self.activeAlerts removeObjectAtIndex:(NSUInteger)i];
            changed = YES;
        }
    }
    if (self.activeLanes.count > 0 && self.lanesExpiresAt > 0 && now >= self.lanesExpiresAt) {
        self.activeLanes = nil;
        self.lanesExpiresAt = 0;
        changed = YES;
    }

    if (changed) {
        [self applyVisualStateAnimated:YES];
    } else {
        [self syncExpirySweepTimer];
    }
}

#pragma mark - Public Data Updates & Demo Preview

- (void)upsertAlertType:(CPSHUDSignType)type
             badgeValue:(NSInteger)badgeValue
         distanceMeters:(NSInteger)distanceMeters
            exitVariant:(BOOL)exitVariant
                    ttl:(NSTimeInterval)ttl {
    NSTimeInterval exp = CACurrentMediaTime() + MAX(2.5, ttl);
    CPSHUDAlertItem *existing = nil;
    for (CPSHUDAlertItem *it in self.activeAlerts) {
        if (it.signType == type) {
            existing = it;
            break;
        }
    }
    if (!existing) {
        existing = [[CPSHUDAlertItem alloc] init];
        existing.signType = type;
        [self.activeAlerts addObject:existing];
    }
    if (badgeValue > 0 || type != CPSHUDSignNextSpeed) {
        existing.badgeValue = badgeValue;
    }
    existing.distanceMeters = MAX(0, distanceMeters);
    existing.exitVariant = exitVariant;
    existing.expiresAt = exp;
}

- (void)updateSpeedKmh:(NSInteger)speedKmh
            speedLimit:(NSInteger)speedLimit
             alertCode:(NSString *)alertCode
            alertTitle:(NSString *)alertTitle
        distanceMeters:(NSInteger)distanceMeters
            badgeValue:(NSInteger)badgeValue
             sourceTag:(NSString *)sourceTag {
    if (speedKmh >= 0 || alertCode.length) {
        self.demoGeneration++;
    }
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

    if (alertCode.length) {
        CPSHUDSignType signType = CPSHUDSignUnclassified;
        BOOL exitVar = NO;
        if (CPSHUDSignFromAlertCode(alertCode, &signType, &exitVar)) {
            NSInteger val = badgeValue;
            if (signType == CPSHUDSignNextSpeed && val <= 0) {
                val = [alertTitle integerValue];
            }
            NSInteger effDist = distanceMeters;
            if (effDist > 0) {
                NSInteger adj = effDist + self.distanceOffsetMeters;
                if (self.distanceOffsetMeters < 0 && adj <= 0) {
                    // Already passed physical sign after GPS lag compensation -> clear immediately
                    [self clearAlertCode:alertCode];
                    [self applyVisualStateAnimated:YES];
                    return;
                }
                effDist = MAX(1, adj);
            }
            NSTimeInterval ttl = (signType == CPSHUDSignNextSpeed) ? 7.0 : 5.5;
            [self upsertAlertType:signType badgeValue:val distanceMeters:effDist exitVariant:exitVar ttl:ttl];
        }
    }

    [self applyVisualStateAnimated:YES];
}

- (void)clearAlertCode:(NSString *)alertCode {
    if (!alertCode.length) return;
    BOOL changed = NO;
    if ([alertCode isEqualToString:@"all"]) {
        if (self.activeAlerts.count > 0) {
            [self.activeAlerts removeAllObjects];
            changed = YES;
        }
    } else {
        CPSHUDSignType signType = CPSHUDSignUnclassified;
        BOOL exitVar = NO;
        if (CPSHUDSignFromAlertCode(alertCode, &signType, &exitVar)) {
            for (NSInteger i = (NSInteger)self.activeAlerts.count - 1; i >= 0; i--) {
                if (self.activeAlerts[(NSUInteger)i].signType == signType) {
                    [self.activeAlerts removeObjectAtIndex:(NSUInteger)i];
                    changed = YES;
                }
            }
        }
    }
    if (changed) {
        [self applyVisualStateAnimated:YES];
    }
}

- (void)syncSpeedKmh:(NSInteger)speedKmh
          speedLimit:(NSInteger)speedLimit
          alertsSpec:(NSString *)alertsSpec
           sourceTag:(NSString *)sourceTag {
    if (speedKmh >= 0 || alertsSpec.length) {
        self.demoGeneration++;
    }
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

    NSTimeInterval now = CACurrentMediaTime();
    NSTimeInterval upcomingExp = now + 7.5; // Generous 7.5s window prevents drop during brief background jitter
    NSTimeInterval stickyExp   = now + 14.0;
    NSMutableArray<CPSHUDAlertItem *> *nextList = [NSMutableArray array];
    if (alertsSpec.length) {
        for (NSString *entry in [alertsSpec componentsSeparatedByString:@";"]) {
            if (!entry.length) continue;
            NSArray<NSString *> *f = [entry componentsSeparatedByString:@":"];
            if (f.count < 1 || !f[0].length) continue;
            CPSHUDSignType signType = CPSHUDSignUnclassified;
            BOOL exitVar = NO;
            if (!CPSHUDSignFromAlertCode(f[0], &signType, &exitVar)) continue;

            NSInteger distM = (f.count >= 2) ? MAX(0, [f[1] integerValue]) : 0;
            NSInteger badge = (f.count >= 3) ? MAX(0, [f[2] integerValue]) : 0;
            BOOL isSticky   = (f.count >= 4) ? [f[3] boolValue] : NO;
            NSString *iKey  = (f.count >= 5 && f[4].length == 16) ? f[4] : nil;

            if (!isSticky) {
                if (distM > 0) {
                    NSInteger adj = distM + self.distanceOffsetMeters;
                    if (self.distanceOffsetMeters < 0 && adj <= 0) {
                        // Car has already reached/passed the sign after GPS lag compensation
                        continue;
                    }
                    distM = MAX(1, adj);
                } else if (self.distanceOffsetMeters < 0) {
                    // VietMap emits 0m right as the car passes the sign; skip so it doesn't pop back after clearing at |offset|
                    continue;
                }
            }

            CPSHUDAlertItem *item = [[CPSHUDAlertItem alloc] init];
            item.signType = signType;
            item.badgeValue = badge;
            item.distanceMeters = isSticky ? 0 : distM;
            item.exitVariant = exitVar;
            item.iconKey = iKey;
            item.expiresAt = isSticky ? stickyExp : upcomingExp;
            [nextList addObject:item];
            if (nextList.count >= 3) break;
        }
    }

    [self.activeAlerts removeAllObjects];
    [self.activeAlerts addObjectsFromArray:nextList];
    [self applyVisualStateAnimated:YES];
}

- (void)updateLaneGuidanceSpec:(NSString *)laneSpec {
    if (!laneSpec.length) {
        self.activeLanes = nil;
        self.lanesExpiresAt = 0;
        [self applyVisualStateAnimated:YES];
        return;
    }

    NSMutableArray<NSDictionary *> *parsed = [NSMutableArray array];
    NSArray<NSString *> *parts = [laneSpec componentsSeparatedByString:@","];
    for (NSString *raw in parts) {
        NSString *item = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!item.length) continue;
        NSArray<NSString *> *kv = [item componentsSeparatedByString:@":"];
        NSString *dirs = kv[0];
        BOOL active = (kv.count >= 2) ? [kv[1] boolValue] : YES;
        if (dirs.length) {
            [parsed addObject:@{@"dirs": dirs, @"active": @(active)}];
        }
        if (parsed.count >= 6) break;
    }

    self.activeLanes = parsed.count ? parsed : nil;
    self.lanesExpiresAt = parsed.count ? (CACurrentMediaTime() + 10.0) : 0;
    [self applyVisualStateAnimated:YES];
}

- (void)showTemporaryNotice:(NSString *)notice sourceTag:(NSString *)sourceTag {
    self.temporaryNotice = notice;
    if (sourceTag.length) self.sourceTag = sourceTag;

    [self.noticeTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.noticeTimer = [NSTimer scheduledTimerWithTimeInterval:2.2 repeats:NO block:^(__unused NSTimer *t) {
        weakSelf.temporaryNotice = nil;
        [weakSelf applyVisualStateAnimated:YES];
    }];
    [self applyVisualStateAnimated:YES];
}

- (void)runDemoPreview {
    NSUInteger gen = ++self.demoGeneration;
    self.temporaryNotice = nil;
    [self.activeAlerts removeAllObjects];

    NSString *tag = @"VM";
    if (self.configuredSource == CPSHUDSourceGOFA) tag = @"GF";
    else if (self.configuredSource == CPSHUDSourceWaze) tag = @"WZ";
    self.sourceTag = tag;

    // Phase 1 (0–4s): Exact photo-1 showcase — [60] 54 | [80 / 200m] [Cam đèn đỏ / 350m] + 3-lane R411 below!
    self.speedLimit = 60;
    self.speedKmh = 54;
    [self upsertAlertType:CPSHUDSignNextSpeed badgeValue:80 distanceMeters:200 exitVariant:NO ttl:4.2];
    [self upsertAlertType:CPSHUDSignEmergencyCamera badgeValue:0 distanceMeters:350 exitVariant:NO ttl:4.2];
    [self updateLaneGuidanceSpec:@"SL:1,S:1,SR:1"];

    __weak typeof(self) weakSelf = self;
    // Phase 2 (4–7.5s): Overspeed red flash + Camera tốc độ + Cấm vượt + Khu dân cư
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        [weakSelf.activeAlerts removeAllObjects];
        weakSelf.speedLimit = 60;
        weakSelf.speedKmh = 68;
        [weakSelf upsertAlertType:CPSHUDSignCameraSpeed badgeValue:0 distanceMeters:150 exitVariant:NO ttl:3.8];
        [weakSelf upsertAlertType:CPSHUDSignNoOvertaking badgeValue:0 distanceMeters:250 exitVariant:NO ttl:3.8];
        [weakSelf upsertAlertType:CPSHUDSignUrbanArea badgeValue:0 distanceMeters:400 exitVariant:NO ttl:3.8];
        [weakSelf updateLaneGuidanceSpec:@"L:0,S:1,SR:1"];
    });

    // Phase 3 (7.5–11s): Đường sắt + Trạm thu phí + Cấm rẽ trái
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        [weakSelf.activeAlerts removeAllObjects];
        weakSelf.speedLimit = 50;
        weakSelf.speedKmh = 46;
        [weakSelf upsertAlertType:CPSHUDSignRailway badgeValue:0 distanceMeters:300 exitVariant:NO ttl:3.8];
        [weakSelf upsertAlertType:CPSHUDSignTollStation badgeValue:0 distanceMeters:500 exitVariant:NO ttl:3.8];
        [weakSelf upsertAlertType:CPSHUDSignNoLeftTurn badgeValue:0 distanceMeters:120 exitVariant:NO ttl:3.8];
        [weakSelf updateLaneGuidanceSpec:@"S:1,S:1,R:0"];
    });

    // End Demo (11.2s): Return cleanly to standby
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(11.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!weakSelf || weakSelf.demoGeneration != gen) return;
        [weakSelf.activeAlerts removeAllObjects];
        weakSelf.activeLanes = nil;
        weakSelf.lanesExpiresAt = 0;
        weakSelf.speedKmh = -1;
        weakSelf.speedLimit = 0;
        [weakSelf applyVisualStateAnimated:YES];
    });
}

#pragma mark - Visual State & Sizing

- (BOOL)isCompactContainer:(CGRect)containerBounds {
    return (MIN(containerBounds.size.width, containerBounds.size.height) < 340.0);
}

- (void)applyVisualStateAnimated:(BOOL)animated {
    [self syncExpirySweepTimer];

    CGRect hostB = self.superview ? self.superview.bounds : CGRectMake(0, 0, 800, 400);
    BOOL compactScreen = [self isCompactContainer:hostB];
    CGFloat sc = [self effectiveHUDScaleForBounds:hostB];
    CGFloat signMainD = round((compactScreen ? 34.0 : 44.0) * sc);
    CGFloat slotSignD = round((compactScreen ? 24.0 : 31.0) * sc);

    NSString *limKey = [NSString stringWithFormat:@"%ld|%d", (long)self.speedLimit, (int)llround(signMainD)];
    if (![limKey isEqualToString:self.cachedLimitSignKey] || !self.limitSignView.image) {
        self.cachedLimitSignKey = limKey;
        self.limitSignView.image = CPSRenderCurrentSpeedLimitSign(self.speedLimit, signMainD);
    }
    NSString *speedText = (self.speedKmh >= 0) ? [NSString stringWithFormat:@"%ld", (long)self.speedKmh] : @"--";
    if (![self.speedLabel.text isEqualToString:speedText]) {
        self.speedLabel.text = speedText;
    }

    BOOL showIdleSource = (self.speedKmh < 0 && !self.temporaryNotice.length);
    if (self.sourceHintLabel.hidden != !showIdleSource) {
        self.sourceHintLabel.hidden = !showIdleSource;
    }
    NSString *srcStr = self.sourceTag.length ? self.sourceTag : @"HUD";
    if (![self.sourceHintLabel.text isEqualToString:srcStr]) {
        self.sourceHintLabel.text = srcStr;
    }
    CGFloat srcFontSize = MIN(MAX(7.5 * sc, 6.0), 13.0);
    if (fabs(self.sourceHintLabel.font.pointSize - srcFontSize) > 0.2) {
        self.sourceHintLabel.font = [UIFont systemFontOfSize:srcFontSize weight:UIFontWeightBold];
    }
    CGFloat noticeFontSize = MIN(MAX(11.0 * sc, 8.5), 18.0);
    if (fabs(self.noticeLabel.font.pointSize - noticeFontSize) > 0.2) {
        self.noticeLabel.font = [UIFont systemFontOfSize:noticeFontSize weight:UIFontWeightBold];
    }

    NSArray<CPSHUDAlertItem *> *visibleAlerts = [self visibleFilteredAlerts];
    BOOL showNotice = (self.temporaryNotice.length > 0);
    BOOL showRightSection = showNotice || (visibleAlerts.count > 0);

    self.dividerView.hidden = !showRightSection;
    self.noticeLabel.hidden = !showNotice;
    if (showNotice && ![self.noticeLabel.text isEqualToString:self.temporaryNotice]) {
        self.noticeLabel.text = self.temporaryNotice;
    }

    for (NSUInteger i = 0; i < self.slotViews.count; i++) {
        CPSHUDAlertSlotView *sv = self.slotViews[i];
        if (!showNotice && i < visibleAlerts.count) {
            sv.hidden = NO;
            [sv configureWithItem:visibleAlerts[i] signSize:slotSignD scale:sc compactScreen:compactScreen];
        } else {
            sv.hidden = YES;
        }
    }

    BOOL showLanes = (self.laneGuidanceEnabled && self.activeLanes.count > 0);
    self.lanePillView.hidden = !showLanes;
    if (showLanes) {
        self.laneCanvasView.lanes = self.activeLanes;
    }

    // Overspeed detection (> speedLimit + 2 km/h) — GPU CoreAnimation pulse (zero CPU timer wakeups)
    BOOL over = (self.speedLimit > 0 && self.speedKmh > (self.speedLimit + 2));
    if (self.isOverspeed != over) {
        self.isOverspeed = over;
        self.speedLabel.textColor = over
            ? [UIColor colorWithRed:1.0 green:0.26 blue:0.24 alpha:1.0]
            : [UIColor colorWithRed:0.94 green:1.0 blue:0.96 alpha:1.0];
    }

    UIColor *normalBorder = [UIColor colorWithRed:0.36 green:0.66 blue:1.0 alpha:0.76];
    if (over && self.overspeedFlashEnabled) {
        if (!self.overspeedAnimating) {
            self.overspeedAnimating = YES;
            UIColor *redHi = [UIColor colorWithRed:1.0 green:0.20 blue:0.20 alpha:0.98];
            UIColor *redLo = [UIColor colorWithRed:1.0 green:0.24 blue:0.20 alpha:0.38];
            self.mainPillView.layer.borderColor = redHi.CGColor;
            self.mainPillView.layer.borderWidth = 2.0;

            CABasicAnimation *colorAnim = [CABasicAnimation animationWithKeyPath:@"borderColor"];
            colorAnim.fromValue = (__bridge id)redLo.CGColor;
            colorAnim.toValue = (__bridge id)redHi.CGColor;

            CABasicAnimation *widthAnim = [CABasicAnimation animationWithKeyPath:@"borderWidth"];
            widthAnim.fromValue = @(1.3);
            widthAnim.toValue = @(2.1);

            CAAnimationGroup *grp = [CAAnimationGroup animation];
            grp.animations = @[colorAnim, widthAnim];
            grp.duration = 0.42;
            grp.autoreverses = YES;
            grp.repeatCount = HUGE_VALF;
            grp.removedOnCompletion = NO;
            [self.mainPillView.layer addAnimation:grp forKey:@"cpsOverspeedPulse"];
        }
    } else if (self.overspeedAnimating || self.mainPillView.layer.borderWidth > 1.35) {
        [self.mainPillView.layer removeAnimationForKey:@"cpsOverspeedPulse"];
        self.overspeedAnimating = NO;
        self.mainPillView.layer.borderWidth = 1.3;
        self.mainPillView.layer.borderColor = normalBorder.CGColor;
    }

    if (!self.superview) return;

    CGSize sz = [self preferredPillSizeForContainerBounds:self.superview.bounds];
    CGPoint c = self.center;
    CGFloat halfW = sz.width * 0.5;
    CGFloat halfH = sz.height * 0.5;
    CGFloat sw = self.superview.bounds.size.width;
    CGFloat sh = self.superview.bounds.size.height;
    c.x = MIN(MAX(c.x, halfW + 4.0), MAX(halfW + 4.0, sw - halfW - 4.0));
    c.y = MIN(MAX(c.y, halfH + 4.0), MAX(halfH + 4.0, sh - halfH - 4.0));

    NSString *layoutSig = [NSString stringWithFormat:@"%d|%.2f|%d|%d|%lu|%d|%lu",
                           compactScreen ? 1 : 0, sc,
                           showIdleSource ? 1 : 0,
                           showNotice ? 1 : 0,
                           (unsigned long)visibleAlerts.count,
                           showLanes ? 1 : 0,
                           (unsigned long)(showLanes ? self.activeLanes.count : 0)];
    BOOL geomChanged = (fabs(sz.width - self.bounds.size.width) > 0.5 ||
                        fabs(sz.height - self.bounds.size.height) > 0.5 ||
                        fabs(c.x - self.center.x) > 0.5 ||
                        fabs(c.y - self.center.y) > 0.5);
    BOOL structChanged = ![layoutSig isEqualToString:self.cachedLayoutSignature];
    if (!geomChanged && !structChanged) {
        return;
    }
    self.cachedLayoutSignature = layoutSig;

    void (^resize)(void) = ^{
        self.bounds = CGRectMake(0, 0, sz.width, sz.height);
        self.center = c;
        [self setNeedsLayout];
        [self layoutIfNeeded];
    };

    if (animated && geomChanged) {
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:resize completion:nil];
    } else {
        resize();
    }
}

- (CGSize)preferredPillSizeForContainerBounds:(CGRect)containerBounds {
    BOOL compactScreen = [self isCompactContainer:containerBounds];
    CGFloat sc = [self effectiveHUDScaleForBounds:containerBounds];
    CGFloat mainH = round((compactScreen ? 44.0 : 56.0) * sc);
    CGFloat signD = round((compactScreen ? 34.0 : 44.0) * sc);
    CGFloat speedW = round((compactScreen ? 36.0 : 48.0) * sc);
    CGFloat padX = round((compactScreen ? 7.0 : 10.0) * sc);
    CGFloat innerGap = round(5.0 * sc);

    // Left block: [Current Speed Limit Circle] + [Live Speed]
    CGFloat mainW = padX + signD + innerGap + speedW + padX;

    NSArray<CPSHUDAlertItem *> *visibleAlerts = [self visibleFilteredAlerts];
    BOOL showNotice = (self.temporaryNotice.length > 0);
    if (showNotice) {
        CGSize nsz = [self.temporaryNotice sizeWithAttributes:@{NSFontAttributeName: self.noticeLabel.font}];
        mainW += round(8.0 * sc) + MIN(ceil(nsz.width) + 6.0, round((compactScreen ? 115.0 : 155.0) * sc));
    } else if (visibleAlerts.count > 0) {
        CGFloat slotW = round((compactScreen ? 38.0 : 46.0) * sc);
        CGFloat slotGap = round((compactScreen ? 4.0 : 6.0) * sc);
        mainW += round(9.0 * sc) + visibleAlerts.count * slotW + (visibleAlerts.count - 1) * slotGap;
    }

    CGFloat laneW = 0.0;
    CGFloat totalH = mainH;
    if (self.laneGuidanceEnabled && self.activeLanes.count > 0) {
        CGFloat laneH = round((compactScreen ? 27.0 : 34.0) * sc);
        CGFloat laneGap = MAX(3.0, round((compactScreen ? 4.0 : 5.0) * sc));
        CGFloat perLane = round((compactScreen ? 26.0 : 34.0) * sc);
        laneW = round(20.0 * sc) + self.activeLanes.count * perLane;
        totalH = mainH + laneGap + laneH;
    }

    CGFloat maxAllowedW = MAX(90.0, containerBounds.size.width - 14.0);
    CGFloat finalW = MIN(MAX(mainW, laneW), maxAllowedW);
    return CGSizeMake(finalW, totalH);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat totalW = self.bounds.size.width;
    CGFloat totalH = self.bounds.size.height;
    if (totalW < 20.0 || totalH < 20.0) return;

    CGRect hostB = self.superview ? self.superview.bounds : CGRectMake(0, 0, 800, 400);
    BOOL compactScreen = [self isCompactContainer:hostB];
    CGFloat sc = [self effectiveHUDScaleForBounds:hostB];
    BOOL showLanes = !self.lanePillView.hidden && self.activeLanes.count > 0;

    CGFloat laneH = showLanes ? round((compactScreen ? 27.0 : 34.0) * sc) : 0.0;
    CGFloat laneGap = showLanes ? MAX(3.0, round((compactScreen ? 4.0 : 5.0) * sc)) : 0.0;
    CGFloat mainH = showLanes ? MAX(22.0, totalH - laneH - laneGap) : totalH;

    // ---- Layout Main Pill ----
    self.mainPillView.frame = CGRectMake(0, 0, totalW, mainH);
    self.mainPillView.layer.cornerRadius = mainH * 0.5;

    CGFloat padX = MAX(4.0, round((compactScreen ? 6.0 : 8.0) * sc));
    CGFloat x = padX;

    // 1. Current Speed Limit QCVN Circle (Leftmost)
    CGFloat signD = MIN(mainH - MAX(4.0, round(6.0 * sc)), round((compactScreen ? 34.0 : 44.0) * sc));
    self.limitSignView.frame = CGRectMake(x, (mainH - signD) * 0.5, signD, signD);
    x += signD + MAX(3.0, round(5.0 * sc));

    // 2. Live Speed Digits
    CGFloat speedW = round((compactScreen ? 36.0 : 48.0) * sc);
    CGFloat speedFontSize = MAX(11.0, round((compactScreen ? 22.0 : 30.0) * sc));
    if (fabs(self.speedLabel.font.pointSize - speedFontSize) > 0.2) {
        self.speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:speedFontSize weight:UIFontWeightHeavy];
    }
    if (!self.sourceHintLabel.hidden) {
        self.speedLabel.frame = CGRectMake(x, 1.0, speedW, mainH * 0.64);
        self.sourceHintLabel.frame = CGRectMake(x, mainH * 0.64, speedW, mainH * 0.28);
    } else {
        self.speedLabel.frame = CGRectMake(x, 0, speedW, mainH);
    }
    x += speedW + MAX(2.0, round(4.0 * sc));

    // 3. Divider + Alert Slots (or temporary notice)
    if (!self.dividerView.hidden) {
        self.dividerView.frame = CGRectMake(x, mainH * 0.18, 1.0, mainH * 0.64);
        x += MAX(4.0, round(6.0 * sc));

        if (!self.noticeLabel.hidden) {
            self.noticeLabel.frame = CGRectMake(x, 0, MAX(10.0, totalW - x - padX), mainH);
        } else {
            NSInteger visibleCount = 0;
            for (CPSHUDAlertSlotView *sv in self.slotViews) {
                if (!sv.hidden) visibleCount++;
            }
            if (visibleCount > 0) {
                CGFloat slotGap = MAX(2.0, round((compactScreen ? 4.0 : 6.0) * sc));
                CGFloat availW = MAX(18.0, totalW - x - padX);
                CGFloat slotW = MIN(round((compactScreen ? 38.0 : 46.0) * sc),
                                    (availW - (visibleCount - 1) * slotGap) / (CGFloat)visibleCount);
                CGFloat slotPadY = MAX(2.0, round(3.0 * sc));
                CGFloat slotH = MAX(16.0, mainH - slotPadY * 2.0);
                for (CPSHUDAlertSlotView *sv in self.slotViews) {
                    if (sv.hidden) continue;
                    sv.frame = CGRectMake(x, slotPadY, slotW, slotH);
                    x += slotW + slotGap;
                }
            }
        }
    }

    // ---- Layout Bottom R411 Lane Guidance Pill ----
    if (showLanes) {
        CGFloat perLane = round((compactScreen ? 26.0 : 34.0) * sc);
        CGFloat lw = MIN(totalW, round(20.0 * sc) + self.activeLanes.count * perLane);
        self.lanePillView.frame = CGRectMake((totalW - lw) * 0.5, mainH + laneGap, lw, laneH);
        self.lanePillView.layer.cornerRadius = laneH * 0.5;
        self.laneCanvasView.frame = self.lanePillView.bounds;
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

    CGFloat halfW = self.bounds.size.width * 0.5;
    CGFloat halfH = self.bounds.size.height * 0.5;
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

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    if ([self.delegate respondsToSelector:@selector(trafficHUDViewDidRequestCycleSource:)]) {
        [self.delegate trafficHUDViewDidRequestCycleSource:self];
    }
}

@end
