#import "CPSBentoWidgetCardView.h"
#import "CPSLunarCalendar.h"
#import "CPSLogger.h"
#import <CoreLocation/CoreLocation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

NSString * const kCPSWeatherDidUpdateNotification = @"com.carplaysplit.internal.weatherDidUpdate";
static NSString * const kCPSNowPlayingDidUpdateNotification = @"com.carplaysplit.internal.nowPlayingDidUpdate";
#define kCPSWeatherCachePath ROOT_PATH_NS(@"/var/mobile/Library/Caches/com.carplaysplit.weather.plist")

// ============================================================================
// Vector Graphics Helpers (Golden Lotus, Shaded Weather Icons, Music Fallback)
// ============================================================================

static NSCache<NSString *, UIImage *> *CPSBentoGraphicCache(void) {
    static NSCache<NSString *, UIImage *> *sCache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sCache = [[NSCache alloc] init];
        sCache.countLimit = 32;
        sCache.totalCostLimit = 2 * 1024 * 1024;
    });
    return sCache;
}

void CPSPurgeBentoGraphicCaches(void) {
    [CPSBentoGraphicCache() removeAllObjects];
}

static UIImage *CPSRenderGoldenLotusImage(CGSize size) {
    if (size.width <= 1.0 || size.height <= 1.0) return nil;
    NSString *key = [NSString stringWithFormat:@"lotus_%.0fx%.0f", round(size.width), round(size.height)];
    UIImage *cached = [CPSBentoGraphicCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 2.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGFloat cx = size.width * 0.5;
        CGFloat by = size.height * 0.86;
        CGFloat pLen = size.height * 0.72;
        CGFloat pWid = size.width * 0.24;

        CGFloat angles[5] = { -1.02, -0.52, 0.0, 0.52, 1.02 };
        CGFloat scales[5] = {  0.76,  0.90, 1.0, 0.90, 0.76 };
        UIColor *outerGold = [UIColor colorWithRed:0.93 green:0.65 blue:0.12 alpha:0.95];
        UIColor *innerGold = [UIColor colorWithRed:0.98 green:0.78 blue:0.22 alpha:1.0];
        UIColor *centerGold = [UIColor colorWithRed:1.00 green:0.86 blue:0.34 alpha:1.0];

        int drawOrder[5] = { 0, 4, 1, 3, 2 };
        for (int idx = 0; idx < 5; idx++) {
            int i = drawOrder[idx];
            CGContextSaveGState(cg);
            CGContextTranslateCTM(cg, cx, by);
            CGContextRotateCTM(cg, angles[i]);
            CGFloat L = pLen * scales[i];
            CGFloat W = pWid * scales[i];

            UIBezierPath *petal = [UIBezierPath bezierPath];
            [petal moveToPoint:CGPointMake(0, 0)];
            [petal addCurveToPoint:CGPointMake(0, -L)
                     controlPoint1:CGPointMake(-W, -L * 0.32)
                     controlPoint2:CGPointMake(-W * 0.55, -L * 0.82)];
            [petal addCurveToPoint:CGPointMake(0, 0)
                     controlPoint1:CGPointMake(W * 0.55, -L * 0.82)
                     controlPoint2:CGPointMake(W, -L * 0.32)];
            [petal closePath];

            UIColor *fill = (i == 2) ? centerGold : ((i == 1 || i == 3) ? innerGold : outerGold);
            [fill setFill];
            [petal fill];
            CGContextRestoreGState(cg);
        }
    }];
    if (img) {
        NSUInteger cost = (NSUInteger)(size.width * size.height * 16.0);
        [CPSBentoGraphicCache() setObject:img forKey:key cost:MAX((NSUInteger)2048, cost)];
    }
    return img;
}

typedef NS_ENUM(NSInteger, CPSWeatherVisualKind) {
    CPSWeatherVisualClear = 0,
    CPSWeatherVisualPartlyCloudy = 1,
    CPSWeatherVisualCloudy = 2,
    CPSWeatherVisualRain = 3,
    CPSWeatherVisualStorm = 4
};

static CPSWeatherVisualKind CPSVisualKindForWMOCode(NSInteger code) {
    if (code == 0) return CPSWeatherVisualClear;
    if (code == 1 || code == 2) return CPSWeatherVisualPartlyCloudy;
    if (code == 3 || code == 45 || code == 48) return CPSWeatherVisualCloudy;
    if (code >= 95) return CPSWeatherVisualStorm;
    if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) return CPSWeatherVisualRain;
    return CPSWeatherVisualPartlyCloudy;
}

static NSString *CPSVietnameseConditionForWMOCode(NSInteger code, BOOL isDay) {
    if (code == 0) return isDay ? @"Trời nắng đẹp" : @"Trời quang";
    if (code == 1 || code == 2) return @"Trời có mây";
    if (code == 3) return @"Nhiều mây";
    if (code == 45 || code == 48) return @"Sương mù";
    if (code >= 51 && code <= 57) return @"Mưa phùn";
    if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return @"Trời có mưa";
    if (code >= 71 && code <= 77) return @"Trời lạnh";
    if (code >= 95) return @"Mưa giông";
    return @"Trời có mây";
}

static void CPSDrawSunDisc(CGContextRef cg, CGPoint center, CGFloat radius) {
    UIColor *rayColor = [UIColor colorWithRed:0.99 green:0.78 blue:0.16 alpha:0.95];
    [rayColor setStroke];
    for (int i = 0; i < 8; i++) {
        CGFloat a = (CGFloat)i * (CGFloat)M_PI_4;
        CGFloat r1 = radius * 1.24;
        CGFloat r2 = radius * 1.56;
        UIBezierPath *ray = [UIBezierPath bezierPath];
        ray.lineWidth = MAX(1.5, radius * 0.18);
        ray.lineCapStyle = kCGLineCapRound;
        [ray moveToPoint:CGPointMake(center.x + cos(a) * r1, center.y + sin(a) * r1)];
        [ray addLineToPoint:CGPointMake(center.x + cos(a) * r2, center.y + sin(a) * r2)];
        [ray stroke];
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = {
        1.00, 0.92, 0.35, 1.0,
        0.97, 0.64, 0.08, 1.0
    };
    CGFloat locs[] = { 0.0, 1.0 };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGContextSaveGState(cg);
    UIBezierPath *disc = [UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:0 endAngle:(CGFloat)(M_PI * 2.0) clockwise:YES];
    [disc addClip];
    CGContextDrawRadialGradient(cg, grad,
                                CGPointMake(center.x - radius * 0.25, center.y - radius * 0.25), radius * 0.1,
                                center, radius,
                                kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(cg);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
}

static void CPSDrawCloudShape(CGContextRef cg, CGRect box, BOOL darkCloud) {
    CGFloat x = box.origin.x;
    CGFloat y = box.origin.y;
    CGFloat w = box.size.width;
    CGFloat h = box.size.height;

    UIBezierPath *cloud = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x + w * 0.08, y + h * 0.42, w * 0.84, h * 0.50)
                                                     cornerRadius:h * 0.25];
    [cloud appendPath:[UIBezierPath bezierPathWithArcCenter:CGPointMake(x + w * 0.34, y + h * 0.46)
                                                     radius:h * 0.26
                                                 startAngle:0
                                                   endAngle:(CGFloat)(M_PI * 2.0)
                                                  clockwise:YES]];
    [cloud appendPath:[UIBezierPath bezierPathWithArcCenter:CGPointMake(x + w * 0.56, y + h * 0.36)
                                                     radius:h * 0.32
                                                 startAngle:0
                                                   endAngle:(CGFloat)(M_PI * 2.0)
                                                  clockwise:YES]];
    [cloud appendPath:[UIBezierPath bezierPathWithArcCenter:CGPointMake(x + w * 0.74, y + h * 0.52)
                                                     radius:h * 0.21
                                                 startAngle:0
                                                   endAngle:(CGFloat)(M_PI * 2.0)
                                                  clockwise:YES]];

    CGContextSaveGState(cg);
    CGContextSetShadowWithColor(cg, CGSizeMake(0, 1.5), 2.5, [UIColor colorWithWhite:0.0 alpha:0.32].CGColor);
    if (darkCloud) {
        [[UIColor colorWithRed:0.74 green:0.81 blue:0.90 alpha:1.0] setFill];
    } else {
        [[UIColor colorWithRed:0.96 green:0.98 blue:1.00 alpha:1.0] setFill];
    }
    [cloud fill];
    CGContextRestoreGState(cg);
}

UIImage *CPSRenderWeatherGraphic(NSInteger wmoCode, BOOL isDay, CGSize size) {
    if (size.width <= 2.0 || size.height <= 2.0) return nil;
    CPSWeatherVisualKind kind = CPSVisualKindForWMOCode(wmoCode);
    NSString *key = [NSString stringWithFormat:@"wx_%ld_%d_%.0fx%.0f",
                     (long)kind, isDay ? 1 : 0, round(size.width), round(size.height)];
    UIImage *cached = [CPSBentoGraphicCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 2.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGFloat w = size.width;
        CGFloat h = size.height;

        if (kind == CPSWeatherVisualClear) {
            if (isDay) {
                CPSDrawSunDisc(cg, CGPointMake(w * 0.50, h * 0.50), MIN(w, h) * 0.27);
            } else {
                // Warm silver-gold crescent moon
                UIBezierPath *moon = [UIBezierPath bezierPathWithArcCenter:CGPointMake(w * 0.50, h * 0.50)
                                                                    radius:MIN(w, h) * 0.32
                                                                startAngle:(CGFloat)(0.25 * M_PI)
                                                                  endAngle:(CGFloat)(1.55 * M_PI)
                                                                 clockwise:YES];
                [[UIColor colorWithRed:0.98 green:0.88 blue:0.46 alpha:1.0] setFill];
                [moon fill];
            }
            return;
        }

        if (kind == CPSWeatherVisualPartlyCloudy) {
            if (isDay) {
                CPSDrawSunDisc(cg, CGPointMake(w * 0.36, h * 0.38), MIN(w, h) * 0.22);
            } else {
                UIBezierPath *moon = [UIBezierPath bezierPathWithArcCenter:CGPointMake(w * 0.34, h * 0.36)
                                                                    radius:MIN(w, h) * 0.20
                                                                startAngle:0
                                                                  endAngle:(CGFloat)(M_PI * 2.0)
                                                                 clockwise:YES];
                [[UIColor colorWithRed:0.98 green:0.88 blue:0.46 alpha:0.95] setFill];
                [moon fill];
            }
            CPSDrawCloudShape(cg, CGRectMake(w * 0.14, h * 0.18, w * 0.82, h * 0.76), NO);
            return;
        }

        if (kind == CPSWeatherVisualCloudy) {
            CPSDrawCloudShape(cg, CGRectMake(w * 0.06, h * 0.12, w * 0.88, h * 0.78), NO);
            return;
        }

        // Rain or Storm
        CPSDrawCloudShape(cg, CGRectMake(w * 0.06, h * 0.04, w * 0.88, h * 0.68), YES);
        [[UIColor colorWithRed:0.25 green:0.75 blue:1.00 alpha:0.95] setStroke];
        CGFloat dropXs[3] = { w * 0.30, w * 0.50, w * 0.70 };
        for (int i = 0; i < 3; i++) {
            if (kind == CPSWeatherVisualStorm && i == 1) continue;
            UIBezierPath *drop = [UIBezierPath bezierPath];
            drop.lineWidth = 2.0;
            drop.lineCapStyle = kCGLineCapRound;
            [drop moveToPoint:CGPointMake(dropXs[i], h * 0.72)];
            [drop addLineToPoint:CGPointMake(dropXs[i] - 3.0, h * 0.89)];
            [drop stroke];
        }
        if (kind == CPSWeatherVisualStorm) {
            UIBezierPath *bolt = [UIBezierPath bezierPath];
            [bolt moveToPoint:CGPointMake(w * 0.53, h * 0.66)];
            [bolt addLineToPoint:CGPointMake(w * 0.43, h * 0.81)];
            [bolt addLineToPoint:CGPointMake(w * 0.51, h * 0.81)];
            [bolt addLineToPoint:CGPointMake(w * 0.46, h * 0.96)];
            [bolt addLineToPoint:CGPointMake(w * 0.59, h * 0.78)];
            [bolt addLineToPoint:CGPointMake(w * 0.51, h * 0.78)];
            [bolt closePath];
            [[UIColor colorWithRed:1.00 green:0.82 blue:0.18 alpha:1.0] setFill];
            [bolt fill];
        }
    }];
    if (img) {
        NSUInteger cost = (NSUInteger)(size.width * size.height * 16.0);
        [CPSBentoGraphicCache() setObject:img forKey:key cost:MAX((NSUInteger)2048, cost)];
    }
    return img;
}

static UIImage *CPSRenderMusicPlaceholderImage(CGSize size) {
    if (size.width <= 4.0 || size.height <= 4.0) return nil;
    NSString *key = [NSString stringWithFormat:@"music_ph_%.0fx%.0f", round(size.width), round(size.height)];
    UIImage *cached = [CPSBentoGraphicCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 2.0;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat comps[] = {
            0.22, 0.18, 0.44, 1.0,
            0.78, 0.42, 0.24, 1.0,
            0.10, 0.14, 0.28, 1.0
        };
        CGFloat locs[] = { 0.0, 0.62, 1.0 };
        CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 3);
        CGContextDrawLinearGradient(cg, grad, CGPointMake(0, 0), CGPointMake(0, size.height), 0);
        CGGradientRelease(grad);
        CGColorSpaceRelease(cs);

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:size.width * 0.36 weight:UIImageSymbolWeightBold];
        UIImage *note = [[UIImage systemImageNamed:@"music.note" withConfiguration:cfg]
                         imageWithTintColor:[UIColor colorWithWhite:1.0 alpha:0.88]
                         renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (note) {
            CGSize ns = note.size;
            [note drawInRect:CGRectMake((size.width - ns.width) * 0.5, (size.height - ns.height) * 0.5, ns.width, ns.height)];
        }
    }];
    if (img) {
        NSUInteger cost = (NSUInteger)(size.width * size.height * 16.0);
        [CPSBentoGraphicCache() setObject:img forKey:key cost:MAX((NSUInteger)4096, cost)];
    }
    return img;
}

static UIImage *CPSDownsampleArtworkData(NSData *data, CGFloat maxPixelSize) {
    if (!data.length) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    NSDictionary *opts = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MAX(64, (int)maxPixelSize))
    };
    CGImageRef cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cgImg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cgImg scale:2.0 orientation:UIImageOrientationUp];
    CGImageRelease(cgImg);
    return img;
}

// ============================================================================
// CPSWeatherService Implementation (Open-Meteo + CLGeocoder + Disk Cache)
// ============================================================================

@interface CPSWeatherService () <CLLocationManagerDelegate>
@property (nonatomic, assign, readwrite) BOOL hasWeather;
@property (nonatomic, assign, readwrite) NSInteger temperatureCelsius;
@property (nonatomic, assign, readwrite) NSInteger highCelsius;
@property (nonatomic, assign, readwrite) NSInteger lowCelsius;
@property (nonatomic, assign, readwrite) NSInteger humidityPercent;
@property (nonatomic, assign, readwrite) NSInteger wmoWeatherCode;
@property (nonatomic, assign, readwrite) BOOL isDaytime;
@property (nonatomic, assign, readwrite) NSInteger usAQI;
@property (nonatomic, copy, readwrite) NSString *aqiVietnameseLabel;
@property (nonatomic, copy, readwrite) NSString *conditionVietnamese;
@property (nonatomic, copy, readwrite) NSString *locationName;
@property (nonatomic, copy, readwrite) NSString *cityCountryUpper;
@property (nonatomic, copy, readwrite) NSArray<NSDictionary *> *hourlyForecast;

@property (nonatomic, assign) double lastLatitude;
@property (nonatomic, assign) double lastLongitude;
@property (nonatomic, assign) BOOL hasCoordinate;
@property (nonatomic, assign) NSTimeInterval lastWeatherFetchTime;
@property (nonatomic, assign) NSTimeInterval lastGeocodeTime;
@property (nonatomic, assign) double lastGeocodedLat;
@property (nonatomic, assign) double lastGeocodedLon;
@property (nonatomic, assign) BOOL fetchInFlight;
@property (nonatomic, assign) BOOL aqiInFlight;
@property (nonatomic, assign) BOOL ipGeoInFlight;
@property (nonatomic, strong) CLLocationManager *passiveLocManager;
@property (nonatomic, strong) CLGeocoder *geocoder;
@end

static NSString *CPSAQILabelForValue(NSInteger aqi) {
    if (aqi < 0) return @"--";
    if (aqi <= 50) return @"Tốt";
    if (aqi <= 100) return @"Trung bình";
    if (aqi <= 150) return @"Kém";
    if (aqi <= 200) return @"Xấu";
    return @"Rất xấu";
}

@implementation CPSWeatherService

+ (instancetype)sharedInstance {
    static CPSWeatherService *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPSWeatherService alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _temperatureCelsius = 26;
        _highCelsius = 29;
        _lowCelsius = 21;
        _humidityPercent = 65;
        _wmoWeatherCode = 2;
        _isDaytime = YES;
        _usAQI = -1;
        _aqiVietnameseLabel = @"--";
        _conditionVietnamese = @"Trời có mây";
        _locationName = @"Việt Nam";
        _cityCountryUpper = @"VIỆT NAM";
        _hourlyForecast = @[];
        [self loadCachedWeather];
    }
    return self;
}

- (void)loadCachedWeather {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kCPSWeatherCachePath];
    if (![d isKindOfClass:[NSDictionary class]]) return;
    if (d[@"temp"] != nil) {
        _hasWeather = YES;
        _temperatureCelsius = [d[@"temp"] integerValue];
    }
    if (d[@"high"] != nil) _highCelsius = [d[@"high"] integerValue];
    if (d[@"low"] != nil) _lowCelsius = [d[@"low"] integerValue];
    if (d[@"hum"] != nil) _humidityPercent = [d[@"hum"] integerValue];
    if (d[@"code"] != nil) _wmoWeatherCode = [d[@"code"] integerValue];
    if (d[@"isDay"] != nil) _isDaytime = [d[@"isDay"] boolValue];
    if (d[@"aqi"] != nil) {
        _usAQI = [d[@"aqi"] integerValue];
        _aqiVietnameseLabel = CPSAQILabelForValue(_usAQI);
    }
    if ([d[@"cond"] isKindOfClass:[NSString class]] && [(NSString *)d[@"cond"] length]) {
        _conditionVietnamese = d[@"cond"];
    } else {
        _conditionVietnamese = CPSVietnameseConditionForWMOCode(_wmoWeatherCode, _isDaytime);
    }
    if ([d[@"loc"] isKindOfClass:[NSString class]] && [(NSString *)d[@"loc"] length]) {
        _locationName = d[@"loc"];
    }
    if ([d[@"cityUpper"] isKindOfClass:[NSString class]] && [(NSString *)d[@"cityUpper"] length]) {
        _cityCountryUpper = d[@"cityUpper"];
    } else if (_locationName.length) {
        _cityCountryUpper = [_locationName uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    }
    if ([d[@"hourly"] isKindOfClass:[NSArray class]]) {
        _hourlyForecast = d[@"hourly"];
    }
    if (d[@"lat"] != nil && d[@"lon"] != nil) {
        double lat = [d[@"lat"] doubleValue];
        double lon = [d[@"lon"] doubleValue];
        if (fabs(lat) > 0.01 || fabs(lon) > 0.01) {
            _lastLatitude = lat;
            _lastLongitude = lon;
            _hasCoordinate = YES;
        }
    }
}

- (void)saveCachedWeather {
    NSDictionary *d = @{
        @"temp": @(self.temperatureCelsius),
        @"high": @(self.highCelsius),
        @"low": @(self.lowCelsius),
        @"hum": @(self.humidityPercent),
        @"code": @(self.wmoWeatherCode),
        @"isDay": @(self.isDaytime),
        @"aqi": @(self.usAQI),
        @"cond": self.conditionVietnamese ?: @"Trời có mây",
        @"loc": self.locationName ?: @"Việt Nam",
        @"cityUpper": self.cityCountryUpper ?: @"VIỆT NAM",
        @"hourly": self.hourlyForecast ?: @[],
        @"lat": @(self.lastLatitude),
        @"lon": @(self.lastLongitude)
    };
    NSString *dir = [kCPSWeatherCachePath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [d writeToFile:kCPSWeatherCachePath atomically:YES];
}

- (void)startPassiveUpdatesIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self startPassiveUpdatesIfNeeded];
        });
        return;
    }
    if (!self.passiveLocManager) {
        self.passiveLocManager = [[CLLocationManager alloc] init];
        self.passiveLocManager.delegate = self;
        self.passiveLocManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers;
        self.passiveLocManager.distanceFilter = 2500.0;
    }
    CLAuthorizationStatus st = self.passiveLocManager.authorizationStatus;
    if (st == kCLAuthorizationStatusAuthorizedAlways || st == kCLAuthorizationStatusAuthorizedWhenInUse) {
        CLLocation *cached = self.passiveLocManager.location;
        if (cached && CLLocationCoordinate2DIsValid(cached.coordinate) &&
            (fabs(cached.coordinate.latitude) > 0.01 || fabs(cached.coordinate.longitude) > 0.01)) {
            [self updateCoordinateLatitude:cached.coordinate.latitude longitude:cached.coordinate.longitude];
        } else {
            [self.passiveLocManager startUpdatingLocation];
        }
    }
    [self requestRefreshIfNeeded];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *loc = locations.lastObject;
    if (loc && CLLocationCoordinate2DIsValid(loc.coordinate) &&
        (fabs(loc.coordinate.latitude) > 0.01 || fabs(loc.coordinate.longitude) > 0.01)) {
        [self updateCoordinateLatitude:loc.coordinate.latitude longitude:loc.coordinate.longitude];
        [manager stopUpdatingLocation];
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(__unused NSError *)error {
    [manager stopUpdatingLocation];
}

- (void)updateCoordinateLatitude:(double)latitude longitude:(double)longitude {
    if (!CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(latitude, longitude))) return;
    if (fabs(latitude) < 0.01 && fabs(longitude) < 0.01) return;

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateCoordinateLatitude:latitude longitude:longitude];
        });
        return;
    }

    double moved = fabs(latitude - self.lastLatitude) + fabs(longitude - self.lastLongitude);
    self.lastLatitude = latitude;
    self.lastLongitude = longitude;
    self.hasCoordinate = YES;

    if (moved > 0.025) {
        self.lastWeatherFetchTime = 0;
    }
    [self reverseGeocodeIfNeededForLatitude:latitude longitude:longitude];
    [self requestRefreshIfNeeded];
}

- (void)reverseGeocodeIfNeededForLatitude:(double)lat longitude:(double)lon {
    NSTimeInterval now = CACurrentMediaTime();
    double moved = fabs(lat - self.lastGeocodedLat) + fabs(lon - self.lastGeocodedLon);
    if (self.lastGeocodeTime > 0 && moved < 0.015 && (now - self.lastGeocodeTime) < 900.0) {
        return;
    }
    self.lastGeocodeTime = now;
    self.lastGeocodedLat = lat;
    self.lastGeocodedLon = lon;

    if (!self.geocoder) {
        self.geocoder = [[CLGeocoder alloc] init];
    }
    if (self.geocoder.geocoding) return;

    CLLocation *loc = [[CLLocation alloc] initWithLatitude:lat longitude:lon];
    NSLocale *viLocale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    __weak typeof(self) weakSelf = self;
    [self.geocoder reverseGeocodeLocation:loc preferredLocale:viLocale completionHandler:^(NSArray<CLPlacemark *> *placemarks, __unused NSError *error) {
        CLPlacemark *pm = placemarks.firstObject;
        if (!pm) return;
        NSString *best = pm.subLocality;
        if (!best.length) best = pm.subAdministrativeArea;
        if (!best.length) best = pm.locality;
        if (!best.length) best = pm.administrativeArea;
        NSString *city = pm.locality.length ? pm.locality : (pm.administrativeArea.length ? pm.administrativeArea : best);
        NSString *country = pm.country.length ? pm.country : @"Việt Nam";
        NSString *upperFull = city.length
            ? [[NSString stringWithFormat:@"%@, %@", city, country] uppercaseStringWithLocale:viLocale]
            : @"VIỆT NAM";
        if (best.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf.locationName = best;
                strongSelf.cityCountryUpper = upperFull;
                [strongSelf saveCachedWeather];
                [[NSNotificationCenter defaultCenter] postNotificationName:kCPSWeatherDidUpdateNotification object:nil];
            });
        }
    }];
}

- (void)fetchAQIIfNeeded {
    if (self.aqiInFlight || !self.hasCoordinate) return;
    self.aqiInFlight = YES;
    NSString *urlStr = [NSString stringWithFormat:
                        @"https://air-quality-api.open-meteo.com/v1/air-quality?latitude=%.4f&longitude=%.4f&current=us_aqi&timezone=auto",
                        self.lastLatitude, self.lastLongitude];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        self.aqiInFlight = NO;
        return;
    }
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 8.0;
    cfg.timeoutIntervalForResource = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
        NSInteger parsedAQI = -1;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *cur = obj[@"current"];
                if ([cur isKindOfClass:[NSDictionary class]] && [cur[@"us_aqi"] respondsToSelector:@selector(doubleValue)]) {
                    parsedAQI = MAX(0, (NSInteger)llround([cur[@"us_aqi"] doubleValue]));
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.aqiInFlight = NO;
            if (parsedAQI >= 0) {
                strongSelf.usAQI = parsedAQI;
                strongSelf.aqiVietnameseLabel = CPSAQILabelForValue(parsedAQI);
                [strongSelf saveCachedWeather];
                [[NSNotificationCenter defaultCenter] postNotificationName:kCPSWeatherDidUpdateNotification object:nil];
            }
        });
        [session finishTasksAndInvalidate];
    }];
    [task resume];
}

- (void)requestRefreshIfNeeded {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self requestRefreshIfNeeded];
        });
        return;
    }

    if (!self.hasCoordinate) {
        [self fetchIPGeoFallbackIfNeeded];
        return;
    }

    NSTimeInterval now = CACurrentMediaTime();
    if (self.fetchInFlight) return;
    if (self.lastWeatherFetchTime > 0 && (now - self.lastWeatherFetchTime) < 900.0) {
        return;
    }

    self.fetchInFlight = YES;
    NSString *urlStr = [NSString stringWithFormat:
                        @"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=temperature_2m,relative_humidity_2m,weather_code,is_day&hourly=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&forecast_days=2&timezone=auto",
                        self.lastLatitude, self.lastLongitude];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        self.fetchInFlight = NO;
        return;
    }

    [self fetchAQIIfNeeded];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 8.0;
    cfg.timeoutIntervalForResource = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
        NSDictionary *json = nil;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) json = obj;
        }
        NSDictionary *cur = [json[@"current"] isKindOfClass:[NSDictionary class]] ? json[@"current"] : nil;
        NSDictionary *daily = [json[@"daily"] isKindOfClass:[NSDictionary class]] ? json[@"daily"] : nil;
        NSDictionary *hourly = [json[@"hourly"] isKindOfClass:[NSDictionary class]] ? json[@"hourly"] : nil;

        NSInteger hiC = 0, loC = 0;
        BOOL hasHiLo = NO;
        if (daily) {
            NSArray *hiArr = [daily[@"temperature_2m_max"] isKindOfClass:[NSArray class]] ? daily[@"temperature_2m_max"] : nil;
            NSArray *loArr = [daily[@"temperature_2m_min"] isKindOfClass:[NSArray class]] ? daily[@"temperature_2m_min"] : nil;
            if (hiArr.count > 0 && loArr.count > 0 &&
                [hiArr[0] respondsToSelector:@selector(doubleValue)] &&
                [loArr[0] respondsToSelector:@selector(doubleValue)]) {
                hiC = (NSInteger)llround([hiArr[0] doubleValue]);
                loC = (NSInteger)llround([loArr[0] doubleValue]);
                hasHiLo = YES;
            }
        }

        NSMutableArray<NSDictionary *> *fiveHours = [NSMutableArray arrayWithCapacity:5];
        if (cur && cur[@"temperature_2m"] != nil) {
            NSInteger curTemp = (NSInteger)llround([cur[@"temperature_2m"] doubleValue]);
            NSInteger curCode = [cur[@"weather_code"] integerValue];
            BOOL curDay = (cur[@"is_day"] != nil) ? ([cur[@"is_day"] integerValue] != 0) : YES;
            [fiveHours addObject:@{
                @"label": @"NAY",
                @"temp": @(curTemp),
                @"code": @(curCode),
                @"isDay": @(curDay)
            }];

            NSArray *hTimes = [hourly[@"time"] isKindOfClass:[NSArray class]] ? hourly[@"time"] : nil;
            NSArray *hTemps = [hourly[@"temperature_2m"] isKindOfClass:[NSArray class]] ? hourly[@"temperature_2m"] : nil;
            NSArray *hCodes = [hourly[@"weather_code"] isKindOfClass:[NSArray class]] ? hourly[@"weather_code"] : nil;
            NSString *curTimeStr = [cur[@"time"] isKindOfClass:[NSString class]] ? cur[@"time"] : nil;
            NSString *curHourPrefix = (curTimeStr.length >= 13) ? [curTimeStr substringToIndex:13] : nil;

            NSUInteger startIdx = NSNotFound;
            if (hTimes.count && curHourPrefix.length) {
                for (NSUInteger i = 0; i < hTimes.count; i++) {
                    NSString *ts = [hTimes[i] isKindOfClass:[NSString class]] ? hTimes[i] : nil;
                    if (ts.length >= 13 && [[ts substringToIndex:13] isEqualToString:curHourPrefix]) {
                        startIdx = i + 1;
                        break;
                    }
                }
            }
            if (startIdx != NSNotFound) {
                for (NSUInteger k = 0; k < 4; k++) {
                    NSUInteger idx = startIdx + k;
                    if (idx >= hTimes.count || idx >= hTemps.count || idx >= hCodes.count) break;
                    NSString *ts = [hTimes[idx] isKindOfClass:[NSString class]] ? hTimes[idx] : @"";
                    NSInteger hr = (ts.length >= 13) ? [[ts substringWithRange:NSMakeRange(11, 2)] integerValue] : 12;
                    NSInteger tVal = [hTemps[idx] respondsToSelector:@selector(doubleValue)] ? (NSInteger)llround([hTemps[idx] doubleValue]) : curTemp;
                    NSInteger cVal = [hCodes[idx] respondsToSelector:@selector(integerValue)] ? [hCodes[idx] integerValue] : curCode;
                    BOOL hDay = (hr >= 6 && hr < 18);
                    [fiveHours addObject:@{
                        @"label": [NSString stringWithFormat:@"%ldH", (long)hr],
                        @"temp": @(tVal),
                        @"code": @(cVal),
                        @"isDay": @(hDay)
                    }];
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.fetchInFlight = NO;
            if (cur && cur[@"temperature_2m"] != nil) {
                strongSelf.lastWeatherFetchTime = CACurrentMediaTime();
                strongSelf.hasWeather = YES;
                strongSelf.temperatureCelsius = (NSInteger)llround([cur[@"temperature_2m"] doubleValue]);
                if (cur[@"relative_humidity_2m"] != nil && [cur[@"relative_humidity_2m"] respondsToSelector:@selector(doubleValue)]) {
                    strongSelf.humidityPercent = (NSInteger)llround([cur[@"relative_humidity_2m"] doubleValue]);
                }
                if (hasHiLo) {
                    strongSelf.highCelsius = hiC;
                    strongSelf.lowCelsius = loC;
                }
                strongSelf.wmoWeatherCode = [cur[@"weather_code"] integerValue];
                strongSelf.isDaytime = (cur[@"is_day"] != nil) ? ([cur[@"is_day"] integerValue] != 0) : YES;
                strongSelf.conditionVietnamese = CPSVietnameseConditionForWMOCode(strongSelf.wmoWeatherCode, strongSelf.isDaytime);
                if (fiveHours.count > 0) {
                    strongSelf.hourlyForecast = [fiveHours copy];
                }
                [strongSelf saveCachedWeather];
                [[NSNotificationCenter defaultCenter] postNotificationName:kCPSWeatherDidUpdateNotification object:nil];
            }
        });
        [session finishTasksAndInvalidate];
    }];
    [task resume];
}

- (void)fetchIPGeoFallbackIfNeeded {
    if (self.ipGeoInFlight) return;
    self.ipGeoInFlight = YES;
    NSURL *url = [NSURL URLWithString:@"https://get.geojs.io/v1/ip/geo.json"];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 6.0;
    cfg.timeoutIntervalForResource = 8.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *resp, NSError *err) {
        NSDictionary *json = nil;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) json = obj;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.ipGeoInFlight = NO;
            double lat = [json[@"latitude"] doubleValue];
            double lon = [json[@"longitude"] doubleValue];
            NSString *city = [json[@"city"] isKindOfClass:[NSString class]] ? json[@"city"] : nil;
            if (fabs(lat) > 0.01 || fabs(lon) > 0.01) {
                if (city.length && ([strongSelf.locationName isEqualToString:@"Việt Nam"] || !strongSelf.locationName.length)) {
                    strongSelf.locationName = city;
                    strongSelf.cityCountryUpper = [[NSString stringWithFormat:@"%@, VIỆT NAM", city] uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
                }
                [strongSelf updateCoordinateLatitude:lat longitude:lon];
            } else if (!strongSelf.hasCoordinate) {
                // Default fallback coordinate (Ho Chi Minh City) so weather still loads
                strongSelf.locationName = @"TP. Hồ Chí Minh";
                [strongSelf updateCoordinateLatitude:10.7769 longitude:106.7009];
            }
        });
        [session finishTasksAndInvalidate];
    }];
    [task resume];
}

@end

// ============================================================================
// Dynamic MediaRemote Now Playing Bridge (Zero Private .tbd Stubs Required)
// ============================================================================

typedef void (*CPSMRRegisterNotificationsFn)(dispatch_queue_t queue);
typedef void (*CPSMRGetNowPlayingInfoFn)(dispatch_queue_t queue, void (^handler)(CFDictionaryRef info));
typedef void (*CPSMRGetIsPlayingFn)(dispatch_queue_t queue, void (^handler)(Boolean isPlaying));
typedef Boolean (*CPSMRSendCommandFn)(uint32_t command, CFDictionaryRef userInfo);

enum {
    kCPSMRCommandPlay = 0,
    kCPSMRCommandPause = 1,
    kCPSMRCommandTogglePlayPause = 2,
    kCPSMRCommandNextTrack = 4,
    kCPSMRCommandPreviousTrack = 5,
    kCPSMRCommandAdvanceShuffleMode = 6,
    kCPSMRCommandAdvanceRepeatMode = 7
};

@interface CPSNowPlayingBridge : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *artist;
@property (nonatomic, strong, readonly) UIImage *artworkImage;
@property (nonatomic, assign, readonly) NSTimeInterval duration;
@property (nonatomic, assign, readonly) BOOL isPlaying;
@property (nonatomic, assign, readonly) NSInteger shuffleMode;
@property (nonatomic, assign, readonly) NSInteger repeatMode;
- (NSTimeInterval)currentElapsedTime;
- (void)refreshNowPlayingState;
- (void)togglePlayPause;
- (void)nextTrack;
- (void)previousTrack;
- (void)cycleShuffle;
- (void)cycleRepeat;
@end

@interface CPSNowPlayingBridge ()
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *artist;
@property (nonatomic, strong, readwrite) UIImage *artworkImage;
@property (nonatomic, assign, readwrite) NSTimeInterval duration;
@property (nonatomic, assign, readwrite) BOOL isPlaying;
@property (nonatomic, assign, readwrite) NSInteger shuffleMode;
@property (nonatomic, assign, readwrite) NSInteger repeatMode;

@property (nonatomic, assign) NSTimeInterval baseElapsed;
@property (nonatomic, assign) double playbackRate;
@property (nonatomic, strong) NSDate *infoTimestamp;
@property (nonatomic, assign) NSUInteger lastArtworkDataHash;
@property (nonatomic, assign) NSInteger activeMusicCardCount;

@property (nonatomic, assign) CPSMRRegisterNotificationsFn fnRegister;
@property (nonatomic, assign) CPSMRGetNowPlayingInfoFn fnGetInfo;
@property (nonatomic, assign) CPSMRGetIsPlayingFn fnGetPlaying;
@property (nonatomic, assign) CPSMRSendCommandFn fnSendCmd;
- (void)retainMusicCardUsage;
- (void)releaseMusicCardUsage;
@end

@implementation CPSNowPlayingBridge

+ (instancetype)sharedInstance {
    static CPSNowPlayingBridge *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPSNowPlayingBridge alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @"Chưa phát nhạc";
        _artist = @"Mở ứng dụng nhạc hoặc YouTube";
        _duration = 0.0;
        _baseElapsed = 0.0;
        _playbackRate = 0.0;
        [self loadMediaRemoteSymbols];
    }
    return self;
}

- (void)retainMusicCardUsage {
    self.activeMusicCardCount++;
    if (self.activeMusicCardCount == 1) {
        [self refreshNowPlayingState];
    }
}

- (void)releaseMusicCardUsage {
    if (self.activeMusicCardCount > 0) self.activeMusicCardCount--;
    if (self.activeMusicCardCount == 0) {
        self.artworkImage = nil;
        self.lastArtworkDataHash = 0;
    }
}

- (void)loadMediaRemoteSymbols {
    void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!handle) return;

    _fnRegister = (CPSMRRegisterNotificationsFn)dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    _fnGetInfo = (CPSMRGetNowPlayingInfoFn)dlsym(handle, "MRMediaRemoteGetNowPlayingInfo");
    _fnGetPlaying = (CPSMRGetIsPlayingFn)dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    _fnSendCmd = (CPSMRSendCommandFn)dlsym(handle, "MRMediaRemoteSendCommand");

    if (_fnRegister) {
        _fnRegister(dispatch_get_main_queue());
    }

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self
           selector:@selector(handleMediaRemoteNotification:)
               name:@"kMRMediaRemoteNowPlayingInfoDidChangeNotification"
             object:nil];
    [nc addObserver:self
           selector:@selector(handleMediaRemoteNotification:)
               name:@"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"
             object:nil];
    [nc addObserver:self
           selector:@selector(handleMediaRemoteNotification:)
               name:@"SBMediaNowPlayingChangedNotification"
             object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleMediaRemoteNotification:(__unused NSNotification *)note {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleMediaRemoteNotification:nil];
        });
        return;
    }
    if (self.activeMusicCardCount <= 0) return;
    [self refreshNowPlayingState];
}

- (void)refreshNowPlayingState {
    if (self.activeMusicCardCount <= 0) return;
    __weak typeof(self) weakSelf = self;
    if (self.fnGetPlaying) {
        self.fnGetPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.isPlaying = (playing != 0);
            [[NSNotificationCenter defaultCenter] postNotificationName:kCPSNowPlayingDidUpdateNotification object:nil];
        });
    }
    if (self.fnGetInfo) {
        self.fnGetInfo(dispatch_get_main_queue(), ^(CFDictionaryRef cfInfo) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSDictionary *info = (__bridge NSDictionary *)cfInfo;
            [strongSelf applyNowPlayingDictionary:info];
        });
    }
}

- (void)applyNowPlayingDictionary:(NSDictionary *)info {
    if (![info isKindOfClass:[NSDictionary class]] || info.count == 0) {
        self.title = @"Chưa phát nhạc";
        self.artist = @"Mở ứng dụng nhạc hoặc YouTube";
        self.duration = 0.0;
        self.baseElapsed = 0.0;
        self.playbackRate = 0.0;
        self.infoTimestamp = nil;
        self.artworkImage = nil;
        self.lastArtworkDataHash = 0;
        [[NSNotificationCenter defaultCenter] postNotificationName:kCPSNowPlayingDidUpdateNotification object:nil];
        return;
    }

    NSString *t = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
    NSString *a = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
    NSString *alb = info[@"kMRMediaRemoteNowPlayingInfoAlbum"];
    self.title = ([t isKindOfClass:[NSString class]] && t.length) ? t : @"Đang phát âm thanh";
    if ([a isKindOfClass:[NSString class]] && a.length) {
        self.artist = a;
    } else if ([alb isKindOfClass:[NSString class]] && alb.length) {
        self.artist = alb;
    } else {
        self.artist = @"CarPlay Audio";
    }

    self.duration = [info[@"kMRMediaRemoteNowPlayingInfoDuration"] respondsToSelector:@selector(doubleValue)]
                  ? MAX(0.0, [info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue]) : 0.0;
    self.baseElapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] respondsToSelector:@selector(doubleValue)]
                     ? MAX(0.0, [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue]) : 0.0;
    if (info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] != nil) {
        self.playbackRate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
        self.isPlaying = (self.playbackRate > 0.01);
    } else {
        self.playbackRate = self.isPlaying ? 1.0 : 0.0;
    }

    id ts = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    self.infoTimestamp = [ts isKindOfClass:[NSDate class]] ? (NSDate *)ts : [NSDate date];

    if (info[@"kMRMediaRemoteNowPlayingInfoShuffleMode"] != nil) {
        self.shuffleMode = [info[@"kMRMediaRemoteNowPlayingInfoShuffleMode"] integerValue];
    }
    if (info[@"kMRMediaRemoteNowPlayingInfoRepeatMode"] != nil) {
        self.repeatMode = [info[@"kMRMediaRemoteNowPlayingInfoRepeatMode"] integerValue];
    }

    if (self.activeMusicCardCount > 0) {
        NSData *artData = [info[@"kMRMediaRemoteNowPlayingInfoArtworkData"] isKindOfClass:[NSData class]]
                        ? (NSData *)info[@"kMRMediaRemoteNowPlayingInfoArtworkData"] : nil;
        if (artData.length > 0) {
            NSUInteger h = artData.hash ^ artData.length;
            if (h != self.lastArtworkDataHash || !self.artworkImage) {
                self.lastArtworkDataHash = h;
                self.artworkImage = CPSDownsampleArtworkData(artData, 160.0);
            }
        } else {
            self.lastArtworkDataHash = 0;
            self.artworkImage = nil;
        }
    } else {
        self.lastArtworkDataHash = 0;
        self.artworkImage = nil;
    }

    [[NSNotificationCenter defaultCenter] postNotificationName:kCPSNowPlayingDidUpdateNotification object:nil];
}

- (NSTimeInterval)currentElapsedTime {
    NSTimeInterval el = self.baseElapsed;
    if (self.isPlaying && self.infoTimestamp) {
        double rate = (self.playbackRate > 0.01) ? self.playbackRate : 1.0;
        NSTimeInterval delta = [[NSDate date] timeIntervalSinceDate:self.infoTimestamp];
        if (delta > 0.0) el += delta * rate;
    }
    if (self.duration > 0.0 && el > self.duration) {
        el = self.duration;
    }
    return MAX(0.0, el);
}

- (id)sbMediaController {
    Class cls = NSClassFromString(@"SBMediaController");
    return cls ? CPSSafeInvoke(cls, @"sharedInstance") : nil;
}

- (void)togglePlayPause {
    BOOL sent = NO;
    if (self.fnSendCmd) {
        sent = (self.fnSendCmd(kCPSMRCommandTogglePlayPause, NULL) != 0);
    }
    if (!sent) {
        id mc = [self sbMediaController];
        if (mc) CPSSafeInvokeVoidInt(mc, @"togglePlayPauseForEventSource:", 0);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingState];
    });
}

- (void)nextTrack {
    BOOL sent = NO;
    if (self.fnSendCmd) {
        sent = (self.fnSendCmd(kCPSMRCommandNextTrack, NULL) != 0);
    }
    if (!sent) {
        id mc = [self sbMediaController];
        if (mc && [mc respondsToSelector:NSSelectorFromString(@"changeTrack:eventSource:")]) {
            ((BOOL (*)(id, SEL, int, NSInteger))objc_msgSend)(mc, NSSelectorFromString(@"changeTrack:eventSource:"), 1, 0);
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingState];
    });
}

- (void)previousTrack {
    BOOL sent = NO;
    if (self.fnSendCmd) {
        sent = (self.fnSendCmd(kCPSMRCommandPreviousTrack, NULL) != 0);
    }
    if (!sent) {
        id mc = [self sbMediaController];
        if (mc && [mc respondsToSelector:NSSelectorFromString(@"changeTrack:eventSource:")]) {
            ((BOOL (*)(id, SEL, int, NSInteger))objc_msgSend)(mc, NSSelectorFromString(@"changeTrack:eventSource:"), -1, 0);
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingState];
    });
}

- (void)cycleShuffle {
    if (self.fnSendCmd) {
        self.fnSendCmd(kCPSMRCommandAdvanceShuffleMode, NULL);
    }
    self.shuffleMode = (self.shuffleMode > 1) ? 1 : 2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingState];
    });
}

- (void)cycleRepeat {
    if (self.fnSendCmd) {
        self.fnSendCmd(kCPSMRCommandAdvanceRepeatMode, NULL);
    }
    self.repeatMode = (self.repeatMode >= 3) ? 1 : (self.repeatMode + 1);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingState];
    });
}

@end

// ============================================================================
// CPSBentoWidgetCardView Implementation
// ============================================================================

@interface CPSBentoWidgetCardView ()

@property (nonatomic, strong) CAGradientLayer *sapphireGradient;

// Info Card Subviews
@property (nonatomic, strong) UIView *infoContainer;
@property (nonatomic, strong) UILabel *clockLabel;
@property (nonatomic, strong) UILabel *solarDateLabel;
@property (nonatomic, strong) UIImageView *lotusIconView;
@property (nonatomic, strong) UILabel *lunarDateLabel;
@property (nonatomic, strong) UIView *verticalDivider;
@property (nonatomic, strong) UIImageView *weatherIconView;
@property (nonatomic, strong) UILabel *tempLabel;
@property (nonatomic, strong) UILabel *conditionLabel;
@property (nonatomic, strong) UIImageView *pinIconView;
@property (nonatomic, strong) UILabel *locationLabel;
@property (nonatomic, strong) UIView *horizontalDivider;
@property (nonatomic, strong) UIImageView *thermalIconView;
@property (nonatomic, strong) UILabel *thermalTextLabel;

// Music Card Subviews
@property (nonatomic, strong) UIView *musicContainer;
@property (nonatomic, strong) UIImageView *artworkView;
@property (nonatomic, strong) UIImage *placeholderArtwork;
@property (nonatomic, strong) UILabel *songTitleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UIImageView *musicGlyphView;
@property (nonatomic, strong) UIView *progressTrackView;
@property (nonatomic, strong) UIView *progressFillView;
@property (nonatomic, strong) UIView *progressThumbView;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIButton *repeatButton;

// Auto-hiding top-right slot switcher
@property (nonatomic, strong) UIButton *switchSlotButton;

@property (nonatomic, strong) NSTimer *tickTimer;
@property (nonatomic, assign) NSInteger lastRenderedWMO;
@property (nonatomic, assign) BOOL lastRenderedIsDay;
@property (nonatomic, assign) BOOL countedAsMusicCard;

@end

@implementation CPSBentoWidgetCardView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _widgetKind = CPSPresetSlotInfoWidget;
        _infoFieldMask = kCPSInfoFieldMaskAll;
        _lastRenderedWMO = -999;

        self.clipsToBounds = YES;
        self.layer.cornerRadius = 14.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.2;
        self.layer.borderColor = [UIColor colorWithRed:0.20 green:0.54 blue:0.98 alpha:0.55].CGColor;

        _sapphireGradient = [CAGradientLayer layer];
        _sapphireGradient.colors = @[
            (id)[UIColor colorWithRed:0.024 green:0.063 blue:0.138 alpha:0.96].CGColor,
            (id)[UIColor colorWithRed:0.043 green:0.125 blue:0.265 alpha:0.96].CGColor,
            (id)[UIColor colorWithRed:0.071 green:0.208 blue:0.425 alpha:0.97].CGColor
        ];
        _sapphireGradient.locations = @[ @0.0, @0.58, @1.0 ];
        _sapphireGradient.startPoint = CGPointMake(0.0, 0.0);
        _sapphireGradient.endPoint = CGPointMake(1.0, 1.0);
        [self.layer insertSublayer:_sapphireGradient atIndex:0];

        [self buildInfoSubviews];
        [self buildMusicSubviews];
        [self buildChromeSwitchButton];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCardTap)];
        tap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:tap];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(handleExternalContentNotification:) name:kCPSWeatherDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(handleExternalContentNotification:) name:kCPSNowPlayingDidUpdateNotification object:nil];
        [nc addObserver:self selector:@selector(handleExternalContentNotification:) name:NSProcessInfoThermalStateDidChangeNotification object:nil];

        [self applyModeVisibility];
    }
    return self;
}

- (void)dealloc {
    if (_countedAsMusicCard) {
        _countedAsMusicCard = NO;
        [[CPSNowPlayingBridge sharedInstance] releaseMusicCardUsage];
    }
    [self stopTimers];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)syncMusicBridgeUsage {
    BOOL needMusic = (self.window != nil && !self.hidden && self.widgetKind == CPSPresetSlotMusicWidget);
    if (needMusic && !self.countedAsMusicCard) {
        self.countedAsMusicCard = YES;
        [[CPSNowPlayingBridge sharedInstance] retainMusicCardUsage];
    } else if (!needMusic && self.countedAsMusicCard) {
        self.countedAsMusicCard = NO;
        [[CPSNowPlayingBridge sharedInstance] releaseMusicCardUsage];
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self syncMusicBridgeUsage];
    if (self.window && !self.hidden) {
        [self ensureTimerRunning];
        if (self.widgetKind == CPSPresetSlotInfoWidget) {
            [[CPSWeatherService sharedInstance] startPassiveUpdatesIfNeeded];
        } else {
            [[CPSNowPlayingBridge sharedInstance] refreshNowPlayingState];
        }
        [self refreshContentNow];
    } else {
        [self stopTimers];
    }
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    [self syncMusicBridgeUsage];
    if (hidden || !self.window) {
        [self stopTimers];
    } else {
        [self ensureTimerRunning];
        [self refreshContentNow];
    }
}

- (void)ensureTimerRunning {
    [self.tickTimer invalidate];
    self.tickTimer = nil;
    if (self.hidden || !self.window) return;
    if (self.widgetKind == CPSPresetSlotMusicWidget && ![CPSNowPlayingBridge sharedInstance].isPlaying) {
        // Music is paused — zero timer wakeups until playback resumes!
        return;
    }
    NSTimeInterval interval = (self.widgetKind == CPSPresetSlotMusicWidget) ? 1.0 : 15.0;
    __weak typeof(self) weakSelf = self;
    self.tickTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf handlePeriodicTick];
    }];
}

- (void)stopTimers {
    [self.tickTimer invalidate];
    self.tickTimer = nil;
}

- (void)handlePeriodicTick {
    if (self.hidden || !self.window) return;
    if (self.widgetKind == CPSPresetSlotMusicWidget) {
        if (![CPSNowPlayingBridge sharedInstance].isPlaying) {
            [self stopTimers];
            return;
        }
        [self updateMusicProgressOnly];
    } else {
        [[CPSWeatherService sharedInstance] requestRefreshIfNeeded];
        [self refreshInfoValues];
    }
}

- (void)setWidgetKind:(CPSPresetSlotKind)widgetKind {
    if (_widgetKind == widgetKind) return;
    _widgetKind = widgetKind;
    [self applyModeVisibility];
    [self syncMusicBridgeUsage];
    if (self.window && !self.hidden) {
        [self ensureTimerRunning];
    }
    [self refreshContentNow];
    [self setNeedsLayout];
}

- (void)setInfoFieldMask:(uint32_t)infoFieldMask {
    uint32_t clean = (infoFieldMask & kCPSInfoFieldMaskAll);
    if (_infoFieldMask == clean) return;
    _infoFieldMask = clean;
    [self refreshContentNow];
    [self setNeedsLayout];
}

- (void)applyModeVisibility {
    BOOL isMusic = (self.widgetKind == CPSPresetSlotMusicWidget);
    self.infoContainer.hidden = isMusic;
    self.musicContainer.hidden = !isMusic;
}

#pragma mark - Subview Construction

- (void)buildInfoSubviews {
    _infoContainer = [[UIView alloc] initWithFrame:CGRectZero];
    [self addSubview:_infoContainer];

    _clockLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _clockLabel.textColor = [UIColor whiteColor];
    _clockLabel.adjustsFontSizeToFitWidth = YES;
    _clockLabel.minimumScaleFactor = 0.70;
    [_infoContainer addSubview:_clockLabel];

    _solarDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _solarDateLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    _solarDateLabel.adjustsFontSizeToFitWidth = YES;
    _solarDateLabel.minimumScaleFactor = 0.72;
    [_infoContainer addSubview:_solarDateLabel];

    _lotusIconView = [[UIImageView alloc] initWithImage:CPSRenderGoldenLotusImage(CGSizeMake(18.0, 14.0))];
    _lotusIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_infoContainer addSubview:_lotusIconView];

    _lunarDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _lunarDateLabel.textColor = [UIColor colorWithRed:0.96 green:0.75 blue:0.22 alpha:1.0];
    _lunarDateLabel.adjustsFontSizeToFitWidth = YES;
    _lunarDateLabel.minimumScaleFactor = 0.75;
    [_infoContainer addSubview:_lunarDateLabel];

    _verticalDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _verticalDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    [_infoContainer addSubview:_verticalDivider];

    _weatherIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _weatherIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_infoContainer addSubview:_weatherIconView];

    _tempLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _tempLabel.textColor = [UIColor whiteColor];
    _tempLabel.textAlignment = NSTextAlignmentRight;
    _tempLabel.adjustsFontSizeToFitWidth = YES;
    _tempLabel.minimumScaleFactor = 0.70;
    [_infoContainer addSubview:_tempLabel];

    _conditionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _conditionLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    _conditionLabel.textAlignment = NSTextAlignmentRight;
    _conditionLabel.adjustsFontSizeToFitWidth = YES;
    _conditionLabel.minimumScaleFactor = 0.72;
    [_infoContainer addSubview:_conditionLabel];

    UIImageSymbolConfiguration *pinCfg = [UIImageSymbolConfiguration configurationWithPointSize:10.0 weight:UIImageSymbolWeightSemibold];
    _pinIconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"location.fill" withConfiguration:pinCfg]];
    _pinIconView.tintColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    _pinIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_infoContainer addSubview:_pinIconView];

    _locationLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _locationLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    _locationLabel.textAlignment = NSTextAlignmentRight;
    _locationLabel.adjustsFontSizeToFitWidth = YES;
    _locationLabel.minimumScaleFactor = 0.72;
    [_infoContainer addSubview:_locationLabel];

    _horizontalDivider = [[UIView alloc] initWithFrame:CGRectZero];
    _horizontalDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    [_infoContainer addSubview:_horizontalDivider];

    _thermalIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _thermalIconView.contentMode = UIViewContentModeScaleAspectFit;
    [_infoContainer addSubview:_thermalIconView];

    _thermalTextLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _thermalTextLabel.adjustsFontSizeToFitWidth = YES;
    _thermalTextLabel.minimumScaleFactor = 0.75;
    [_infoContainer addSubview:_thermalTextLabel];
}

- (UIButton *)makeTransportButtonWithSymbol:(NSString *)sym pointSize:(CGFloat)pt action:(SEL)sel ringed:(BOOL)ringed {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightSemibold];
    [btn setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = [UIColor whiteColor];
    if (ringed) {
        btn.layer.borderWidth = 1.4;
        btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.88].CGColor;
        btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    }
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)buildMusicSubviews {
    _musicContainer = [[UIView alloc] initWithFrame:CGRectZero];
    [self addSubview:_musicContainer];

    _placeholderArtwork = CPSRenderMusicPlaceholderImage(CGSizeMake(140.0, 140.0));
    _artworkView = [[UIImageView alloc] initWithImage:_placeholderArtwork];
    _artworkView.contentMode = UIViewContentModeScaleAspectFill;
    _artworkView.clipsToBounds = YES;
    _artworkView.layer.cornerRadius = 10.0;
    _artworkView.layer.borderWidth = 0.8;
    _artworkView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    [_musicContainer addSubview:_artworkView];

    _songTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _songTitleLabel.textColor = [UIColor whiteColor];
    _songTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_musicContainer addSubview:_songTitleLabel];

    _artistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _artistLabel.textColor = [UIColor colorWithRed:0.72 green:0.80 blue:0.92 alpha:0.95];
    _artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_musicContainer addSubview:_artistLabel];

    UIImageSymbolConfiguration *noteCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightBold];
    _musicGlyphView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.note" withConfiguration:noteCfg]];
    _musicGlyphView.tintColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    _musicGlyphView.contentMode = UIViewContentModeScaleAspectFit;
    [_musicContainer addSubview:_musicGlyphView];

    _progressTrackView = [[UIView alloc] initWithFrame:CGRectZero];
    _progressTrackView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    _progressTrackView.layer.cornerRadius = 1.6;
    [_musicContainer addSubview:_progressTrackView];

    _progressFillView = [[UIView alloc] initWithFrame:CGRectZero];
    _progressFillView.backgroundColor = [UIColor colorWithRed:0.18 green:0.74 blue:0.99 alpha:1.0];
    _progressFillView.layer.cornerRadius = 1.6;
    [_progressTrackView addSubview:_progressFillView];

    _progressThumbView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 7.0, 7.0)];
    _progressThumbView.backgroundColor = [UIColor whiteColor];
    _progressThumbView.layer.cornerRadius = 3.5;
    [_musicContainer addSubview:_progressThumbView];

    _elapsedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _elapsedLabel.textColor = [UIColor colorWithWhite:0.82 alpha:0.95];
    _elapsedLabel.textAlignment = NSTextAlignmentLeft;
    [_musicContainer addSubview:_elapsedLabel];

    _durationLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _durationLabel.textColor = [UIColor colorWithWhite:0.82 alpha:0.95];
    _durationLabel.textAlignment = NSTextAlignmentRight;
    [_musicContainer addSubview:_durationLabel];

    _shuffleButton = [self makeTransportButtonWithSymbol:@"shuffle" pointSize:11.5 action:@selector(handleShuffleTap) ringed:NO];
    _prevButton    = [self makeTransportButtonWithSymbol:@"backward.end.fill" pointSize:13.0 action:@selector(handlePrevTap) ringed:NO];
    _playPauseButton = [self makeTransportButtonWithSymbol:@"play.fill" pointSize:13.5 action:@selector(handlePlayPauseTap) ringed:YES];
    _nextButton    = [self makeTransportButtonWithSymbol:@"forward.end.fill" pointSize:13.0 action:@selector(handleNextTap) ringed:NO];
    _repeatButton  = [self makeTransportButtonWithSymbol:@"repeat" pointSize:11.5 action:@selector(handleRepeatTap) ringed:NO];

    [_musicContainer addSubview:_shuffleButton];
    [_musicContainer addSubview:_prevButton];
    [_musicContainer addSubview:_playPauseButton];
    [_musicContainer addSubview:_nextButton];
    [_musicContainer addSubview:_repeatButton];
}

- (void)buildChromeSwitchButton {
    _switchSlotButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _switchSlotButton.backgroundColor = [UIColor colorWithRed:0.06 green:0.10 blue:0.18 alpha:0.88];
    _switchSlotButton.layer.cornerRadius = 9.0;
    _switchSlotButton.layer.borderWidth = 1.0;
    _switchSlotButton.layer.borderColor = [UIColor colorWithRed:0.25 green:0.62 blue:1.0 alpha:0.45].CGColor;
    [_switchSlotButton setTitle:@"Đổi ô" forState:UIControlStateNormal];
    [_switchSlotButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _switchSlotButton.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    [_switchSlotButton addTarget:self action:@selector(handleSwitchSlotTap) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_switchSlotButton];
}

#pragma mark - Content Refresh

static NSString *CPSVietnameseWeekdayString(NSInteger weekday) {
    // NSCalendar Gregorian: 1 = Sunday .. 7 = Saturday
    switch (weekday) {
        case 1: return @"Chủ Nhật";
        case 2: return @"Thứ Hai";
        case 3: return @"Thứ Ba";
        case 4: return @"Thứ Tư";
        case 5: return @"Thứ Năm";
        case 6: return @"Thứ Sáu";
        case 7: return @"Thứ Bảy";
        default: return @"Hôm nay";
    }
}

static NSString *CPSFormatMMSS(NSTimeInterval secs) {
    if (!isfinite(secs) || secs < 0.0) secs = 0.0;
    NSInteger total = (NSInteger)floor(secs + 0.5);
    NSInteger m = total / 60;
    NSInteger s = total % 60;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)m, (long)s];
}

- (void)handleExternalContentNotification:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        NSString *name = [note.name copy];
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleExternalContentNotification:(name ? [NSNotification notificationWithName:name object:nil] : nil)];
        });
        return;
    }
    if (self.hidden || !self.window) return;
    if (self.widgetKind == CPSPresetSlotMusicWidget &&
        (!note || [note.name isEqualToString:kCPSNowPlayingDidUpdateNotification])) {
        [self ensureTimerRunning];
    }
    [self refreshContentNow];
}

- (void)refreshContentNow {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshContentNow];
        });
        return;
    }
    if (self.widgetKind == CPSPresetSlotMusicWidget) {
        [self refreshMusicValues];
    } else {
        [self refreshInfoValues];
    }
}

- (void)refreshInfoValues {
    NSDate *now = [NSDate date];
    static NSCalendar *sBentoCal = nil;
    static dispatch_once_t calOnce;
    dispatch_once(&calOnce, ^{
        sBentoCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        sBentoCal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Ho_Chi_Minh"] ?: [NSTimeZone localTimeZone];
    });
    NSDateComponents *c = [sBentoCal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                                 NSCalendarUnitWeekday | NSCalendarUnitHour | NSCalendarUnitMinute)
                                       fromDate:now];

    self.clockLabel.text = [NSString stringWithFormat:@"%02ld:%02ld", (long)c.hour, (long)c.minute];
    self.solarDateLabel.text = [NSString stringWithFormat:@"%@, %02ld/%02ld/%04ld",
                                CPSVietnameseWeekdayString(c.weekday), (long)c.day, (long)c.month, (long)c.year];

    NSString *solarShort = nil;
    NSString *lunarShort = nil;
    CPSFormatCurrentSolarAndLunarVN(now, &solarShort, &lunarShort);
    self.lunarDateLabel.text = [NSString stringWithFormat:@"%@ Âm lịch", lunarShort ?: @"01/01"];

    CPSWeatherService *ws = [CPSWeatherService sharedInstance];
    self.tempLabel.text = [NSString stringWithFormat:@"%ld°C", (long)ws.temperatureCelsius];
    self.conditionLabel.text = ws.conditionVietnamese ?: @"Trời có mây";
    self.locationLabel.text = ws.locationName ?: @"Việt Nam";

    if (ws.wmoWeatherCode != self.lastRenderedWMO || ws.isDaytime != self.lastRenderedIsDay || !self.weatherIconView.image) {
        self.lastRenderedWMO = ws.wmoWeatherCode;
        self.lastRenderedIsDay = ws.isDaytime;
        self.weatherIconView.image = CPSRenderWeatherGraphic(ws.wmoWeatherCode, ws.isDaytime, CGSizeMake(52.0, 42.0));
    }

    // Current iPhone Thermal Level ONLY (Mát / Ấm / Nóng)
    NSProcessInfoThermalState ts = [[NSProcessInfo processInfo] thermalState];
    NSString *sym = @"thermometer.low";
    UIColor *tColor = [UIColor colorWithRed:0.24 green:0.75 blue:0.98 alpha:1.0];
    NSString *levelText = @"Mát";
    if (ts == NSProcessInfoThermalStateFair) {
        sym = @"thermometer.medium";
        tColor = [UIColor colorWithRed:0.98 green:0.68 blue:0.16 alpha:1.0];
        levelText = @"Ấm";
    } else if (ts == NSProcessInfoThermalStateSerious || ts == NSProcessInfoThermalStateCritical) {
        sym = @"thermometer.high";
        tColor = [UIColor colorWithRed:0.98 green:0.38 blue:0.38 alpha:1.0];
        levelText = @"Nóng";
    }

    UIImageSymbolConfiguration *tCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
    self.thermalIconView.image = [UIImage systemImageNamed:sym withConfiguration:tCfg];
    self.thermalIconView.tintColor = tColor;

    NSString *prefix = @"Nhiệt độ iPhone: ";
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:[prefix stringByAppendingString:levelText]];
    [attr addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.86 alpha:1.0] range:NSMakeRange(0, prefix.length)];
    [attr addAttribute:NSForegroundColorAttributeName value:tColor range:NSMakeRange(prefix.length, levelText.length)];
    self.thermalTextLabel.attributedText = attr;

    [self setNeedsLayout];
}

- (void)refreshMusicValues {
    CPSNowPlayingBridge *np = [CPSNowPlayingBridge sharedInstance];
    self.songTitleLabel.text = np.title ?: @"Chưa phát nhạc";
    self.artistLabel.text = np.artist ?: @"CarPlay Audio";
    self.artworkView.image = np.artworkImage ?: self.placeholderArtwork;

    NSString *ppSym = np.isPlaying ? @"pause.fill" : @"play.fill";
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13.5 weight:UIImageSymbolWeightBold];
    [self.playPauseButton setImage:[UIImage systemImageNamed:ppSym withConfiguration:cfg] forState:UIControlStateNormal];

    self.shuffleButton.tintColor = (np.shuffleMode > 1)
        ? [UIColor colorWithRed:0.20 green:0.76 blue:1.0 alpha:1.0]
        : [UIColor colorWithWhite:0.78 alpha:0.95];
    self.repeatButton.tintColor = (np.repeatMode > 1)
        ? [UIColor colorWithRed:0.20 green:0.76 blue:1.0 alpha:1.0]
        : [UIColor colorWithWhite:0.78 alpha:0.95];

    [self updateMusicProgressOnly];
}

- (void)updateMusicProgressOnly {
    CPSNowPlayingBridge *np = [CPSNowPlayingBridge sharedInstance];
    NSTimeInterval dur = np.duration;
    NSTimeInterval el = [np currentElapsedTime];
    self.elapsedLabel.text = CPSFormatMMSS(el);
    self.durationLabel.text = (dur > 0.5) ? CPSFormatMMSS(dur) : @"--:--";

    CGFloat trackW = self.progressTrackView.bounds.size.width;
    CGFloat trackH = self.progressTrackView.bounds.size.height;
    CGFloat ratio = (dur > 0.5) ? MIN(MAX(el / dur, 0.0), 1.0) : 0.0;
    CGFloat fillW = trackW * ratio;
    self.progressFillView.frame = CGRectMake(0, 0, fillW, trackH);
    CGFloat thumbX = self.progressTrackView.frame.origin.x + fillW;
    CGFloat thumbY = CGRectGetMidY(self.progressTrackView.frame);
    self.progressThumbView.center = CGPointMake(thumbX, thumbY);
}

#pragma mark - Chrome Auto-Hide & Actions

- (void)setChromeHidden:(BOOL)chromeHidden {
    [self setChromeHidden:chromeHidden animated:NO];
}

- (void)setChromeHidden:(BOOL)chromeHidden animated:(BOOL)animated {
    _chromeHidden = chromeHidden;
    void (^apply)(void) = ^{
        self.switchSlotButton.alpha = chromeHidden ? 0.0 : 1.0;
    };
    if (animated) {
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:apply completion:nil];
    } else {
        apply();
    }
    self.switchSlotButton.userInteractionEnabled = !chromeHidden;
}

- (void)handleCardTap {
    if ([self.delegate respondsToSelector:@selector(bentoWidgetCardDidInteract:)]) {
        [self.delegate bentoWidgetCardDidInteract:self];
    }
}

- (void)handleSwitchSlotTap {
    if ([self.delegate respondsToSelector:@selector(bentoWidgetCardDidTapSwitchSlot:)]) {
        [self.delegate bentoWidgetCardDidTapSwitchSlot:self];
    }
}

- (void)handlePlayPauseTap {
    [[CPSNowPlayingBridge sharedInstance] togglePlayPause];
    [self handleCardTap];
}

- (void)handlePrevTap {
    [[CPSNowPlayingBridge sharedInstance] previousTrack];
    [self handleCardTap];
}

- (void)handleNextTap {
    [[CPSNowPlayingBridge sharedInstance] nextTrack];
    [self handleCardTap];
}

- (void)handleShuffleTap {
    [[CPSNowPlayingBridge sharedInstance] cycleShuffle];
    [self handleCardTap];
}

- (void)handleRepeatTap {
    [[CPSNowPlayingBridge sharedInstance] cycleRepeat];
    [self handleCardTap];
}

#pragma mark - Responsive Layout (Car 775x291pt 8:3 + Simulator 896x414pt)

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    self.sapphireGradient.frame = b;

    CGFloat btnW = 48.0;
    CGFloat btnH = 22.0;
    self.switchSlotButton.frame = CGRectMake(b.size.width - btnW - 7.0, 6.0, btnW, btnH);

    if (self.widgetKind == CPSPresetSlotMusicWidget) {
        self.musicContainer.frame = b;
        [self layoutMusicCardInBounds:b];
    } else {
        self.infoContainer.frame = b;
        [self layoutInfoCardInBounds:b];
    }
    [self bringSubviewToFront:self.switchSlotButton];
}

- (void)layoutInfoCardInBounds:(CGRect)b {
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    if (w < 40.0 || h < 30.0) return;

    uint32_t m = self.infoFieldMask;
    BOOL showClock   = (m & CPSInfoFieldClock24h) != 0;
    BOOL showSolar   = (m & CPSInfoFieldSolarDate) != 0;
    BOOL showLunar   = (m & CPSInfoFieldLunarDate) != 0;
    BOOL showWeather = (m & CPSInfoFieldWeather) != 0;
    BOOL showThermal = (m & CPSInfoFieldPhoneThermal) != 0;

    // If user unchecked everything, show clock so card isn't empty
    if (!showClock && !showSolar && !showLunar && !showWeather && !showThermal) {
        showClock = YES;
    }

    BOOL hasLeftCol = (showClock || showSolar || showLunar);
    BOOL hasTopArea = (hasLeftCol || showWeather);

    self.clockLabel.hidden = !showClock;
    self.solarDateLabel.hidden = !showSolar;
    self.lotusIconView.hidden = !showLunar;
    self.lunarDateLabel.hidden = !showLunar;

    self.weatherIconView.hidden = !showWeather;
    self.tempLabel.hidden = !showWeather;
    self.conditionLabel.hidden = !showWeather;
    self.pinIconView.hidden = !showWeather;
    self.locationLabel.hidden = !showWeather;

    self.verticalDivider.hidden = !(hasLeftCol && showWeather);
    self.horizontalDivider.hidden = !(hasTopArea && showThermal);
    self.thermalIconView.hidden = !showThermal;
    self.thermalTextLabel.hidden = !showThermal;

    CGFloat padX = MAX(10.0, MIN(14.0, w * 0.042));
    CGFloat padTop = MAX(7.0, MIN(12.0, h * 0.065));
    CGFloat thermalStripH = showThermal ? (hasTopArea ? MIN(34.0, MAX(25.0, h * 0.23)) : (h - padTop * 2.0)) : 0.0;
    CGFloat topAreaH = showThermal ? (hasTopArea ? (h - thermalStripH) : 0.0) : h;

    if (showThermal) {
        CGFloat divY = h - thermalStripH;
        self.horizontalDivider.frame = CGRectMake(padX, divY, w - padX * 2.0, 1.0);
        CGFloat tFontSz = MIN(13.0, MAX(10.5, thermalStripH * 0.42));
        self.thermalTextLabel.font = [UIFont systemFontOfSize:tFontSz weight:UIFontWeightSemibold];
        CGSize textSz = [self.thermalTextLabel sizeThatFits:CGSizeMake(w - padX * 2.0 - 22.0, thermalStripH)];
        CGFloat iconSz = MIN(17.0, thermalStripH * 0.56);
        CGFloat totalW = MIN(w - padX * 2.0, iconSz + 6.0 + textSz.width);
        CGFloat startX = padX + 2.0;
        CGFloat midY = divY + thermalStripH * 0.5;
        self.thermalIconView.frame = CGRectMake(startX, midY - iconSz * 0.5, iconSz, iconSz);
        self.thermalTextLabel.frame = CGRectMake(startX + iconSz + 6.0, divY, totalW - iconSz - 6.0, thermalStripH);
    }

    if (!hasTopArea) return;

    CGFloat leftColW = (hasLeftCol && showWeather) ? round((w - padX * 2.0) * 0.54) : (w - padX * 2.0);
    CGFloat divX = padX + leftColW;

    if (hasLeftCol && showWeather) {
        self.verticalDivider.frame = CGRectMake(divX, padTop + 3.0, 1.0, MAX(12.0, topAreaH - padTop * 2.0 - 4.0));
    }

    if (hasLeftCol) {
        CGFloat availH = topAreaH - padTop - 6.0;
        CGFloat curY = padTop;
        CGFloat colW = leftColW - (showWeather ? 8.0 : 0.0);

        if (showClock) {
            CGFloat clkH = (showSolar || showLunar) ? MIN(38.0, MAX(24.0, availH * 0.46)) : availH;
            CGFloat clkFont = MIN(34.0, MAX(21.0, clkH * 0.88));
            self.clockLabel.font = [UIFont monospacedDigitSystemFontOfSize:clkFont weight:UIFontWeightBold];
            self.clockLabel.frame = CGRectMake(padX, curY, colW, clkH);
            curY += clkH + 1.0;
        }
        if (showSolar) {
            CGFloat solH = MIN(20.0, MAX(14.0, availH * 0.23));
            CGFloat solFont = MIN(13.0, MAX(10.5, solH * 0.72));
            self.solarDateLabel.font = [UIFont systemFontOfSize:solFont weight:UIFontWeightSemibold];
            self.solarDateLabel.frame = CGRectMake(padX, curY, colW, solH);
            curY += solH + 2.0;
        }
        if (showLunar) {
            CGFloat lunH = MIN(19.0, MAX(13.5, availH * 0.22));
            CGFloat lunFont = MIN(12.0, MAX(10.0, lunH * 0.70));
            self.lunarDateLabel.font = [UIFont systemFontOfSize:lunFont weight:UIFontWeightSemibold];
            CGFloat lotusW = 16.0;
            CGFloat lotusH = 12.5;
            self.lotusIconView.frame = CGRectMake(padX, curY + (lunH - lotusH) * 0.5, lotusW, lotusH);
            self.lunarDateLabel.frame = CGRectMake(padX + lotusW + 5.0, curY, MAX(20.0, colW - lotusW - 5.0), lunH);
        }
    }

    if (showWeather) {
        CGFloat wxX = hasLeftCol ? (divX + 8.0) : padX;
        CGFloat wxW = (w - padX) - wxX;
        CGFloat availH = topAreaH - padTop - 6.0;

        CGFloat topRowH = MIN(42.0, MAX(26.0, availH * 0.50));
        CGFloat iconW = MIN(46.0, MAX(30.0, topRowH * 1.12));
        self.weatherIconView.frame = CGRectMake(wxX, padTop + 1.0, iconW, topRowH);

        CGFloat tempX = wxX + iconW + 2.0;
        CGFloat tempW = MAX(32.0, (wxX + wxW) - tempX);
        CGFloat tempFont = MIN(23.0, MAX(16.0, topRowH * 0.56));
        self.tempLabel.font = [UIFont monospacedDigitSystemFontOfSize:tempFont weight:UIFontWeightBold];
        self.tempLabel.frame = CGRectMake(tempX, padTop, tempW, topRowH * 0.62);

        CGFloat condFont = MIN(12.0, MAX(9.8, availH * 0.14));
        self.conditionLabel.font = [UIFont systemFontOfSize:condFont weight:UIFontWeightMedium];
        CGFloat condY = padTop + topRowH * 0.60;
        CGFloat condH = MIN(17.0, MAX(13.0, availH * 0.22));
        self.conditionLabel.frame = CGRectMake(wxX, condY, wxW, condH);

        CGFloat locFont = MIN(11.5, MAX(9.5, availH * 0.13));
        self.locationLabel.font = [UIFont systemFontOfSize:locFont weight:UIFontWeightMedium];
        CGFloat locH = MIN(16.0, MAX(12.5, availH * 0.20));
        CGFloat locY = MIN(topAreaH - locH - 4.0, condY + condH + 2.0);
        CGSize locTextSz = [self.locationLabel sizeThatFits:CGSizeMake(wxW - 14.0, locH)];
        CGFloat clampedLocW = MIN(wxW - 14.0, locTextSz.width + 2.0);
        CGFloat locRight = wxX + wxW;
        self.locationLabel.frame = CGRectMake(locRight - clampedLocW, locY, clampedLocW, locH);
        self.pinIconView.frame = CGRectMake(locRight - clampedLocW - 12.5, locY + (locH - 10.5) * 0.5, 10.5, 10.5);
    }
}

- (void)layoutMusicCardInBounds:(CGRect)b {
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    if (w < 60.0 || h < 40.0) return;

    CGFloat pad = MAX(9.0, MIN(12.0, h * 0.085));
    CGFloat artSide = MIN(h - pad * 2.0, w * 0.34);
    artSide = MAX(52.0, artSide);
    self.artworkView.frame = CGRectMake(pad, (h - artSide) * 0.5, artSide, artSide);

    CGFloat rightX = CGRectGetMaxX(self.artworkView.frame) + 11.0;
    CGFloat rightW = MAX(60.0, w - pad - rightX);

    CGFloat topY = self.artworkView.frame.origin.y + 1.0;
    CGFloat glyphSz = 15.0;
    self.musicGlyphView.frame = CGRectMake(rightX + rightW - glyphSz, topY + 2.0, glyphSz, glyphSz);

    CGFloat titleH = MIN(20.0, MAX(15.0, artSide * 0.20));
    self.songTitleLabel.font = [UIFont systemFontOfSize:MIN(15.0, MAX(12.0, titleH * 0.78)) weight:UIFontWeightBold];
    self.songTitleLabel.frame = CGRectMake(rightX, topY, MAX(30.0, rightW - glyphSz - 6.0), titleH);

    CGFloat artistH = MIN(16.0, MAX(12.5, artSide * 0.16));
    self.artistLabel.font = [UIFont systemFontOfSize:MIN(12.0, MAX(10.0, artistH * 0.76)) weight:UIFontWeightMedium];
    self.artistLabel.frame = CGRectMake(rightX, topY + titleH + 1.0, rightW, artistH);

    // Bottom playback controls row
    CGFloat ctrlH = MIN(32.0, MAX(24.0, artSide * 0.30));
    CGFloat ctrlY = CGRectGetMaxY(self.artworkView.frame) - ctrlH;
    CGFloat step = rightW / 5.0;
    UIButton *btns[5] = { self.shuffleButton, self.prevButton, self.playPauseButton, self.nextButton, self.repeatButton };
    for (int i = 0; i < 5; i++) {
        CGFloat cx = rightX + step * ((CGFloat)i + 0.5);
        if (i == 2) {
            CGFloat ringD = ctrlH;
            btns[i].frame = CGRectMake(cx - ringD * 0.5, ctrlY, ringD, ringD);
            btns[i].layer.cornerRadius = ringD * 0.5;
        } else {
            btns[i].frame = CGRectMake(cx - 16.0, ctrlY, 32.0, ctrlH);
        }
    }

    // Progress bar + timestamps between artist and transport controls
    CGFloat midTop = CGRectGetMaxY(self.artistLabel.frame) + 4.0;
    CGFloat midAvail = MAX(16.0, ctrlY - midTop - 2.0);
    CGFloat trackY = midTop + MIN(7.0, midAvail * 0.25);
    self.progressTrackView.frame = CGRectMake(rightX, trackY, rightW, 3.2);

    CGFloat timeFont = MIN(10.0, MAX(8.5, midAvail * 0.42));
    self.elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:timeFont weight:UIFontWeightMedium];
    self.durationLabel.font = [UIFont monospacedDigitSystemFontOfSize:timeFont weight:UIFontWeightMedium];
    CGFloat timeY = CGRectGetMaxY(self.progressTrackView.frame) + 2.5;
    self.elapsedLabel.frame = CGRectMake(rightX, timeY, rightW * 0.48, 12.0);
    self.durationLabel.frame = CGRectMake(rightX + rightW * 0.52, timeY, rightW * 0.48, 12.0);

    [self updateMusicProgressOnly];
}

@end
