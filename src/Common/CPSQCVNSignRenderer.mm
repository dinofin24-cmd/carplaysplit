#import "CPSQCVNSignRenderer.h"
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>

static NSCache<NSString *, UIImage *> *CPSSignImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 96;
    });
    return cache;
}

NSString *CPSHUDSignDisplayName(CPSHUDSignType type) {
    switch (type) {
        case CPSHUDSignNextSpeed:       return @"Giới hạn tốc độ phía trước";
        case CPSHUDSignCameraSpeed:     return @"Camera và kiểm soát tốc độ";
        case CPSHUDSignUrbanArea:       return @"Khu dân cư";
        case CPSHUDSignNoOvertaking:    return @"Cấm vượt";
        case CPSHUDSignNoStopPark:      return @"Cấm dừng đỗ";
        case CPSHUDSignNoLeftTurn:      return @"Cấm rẽ trái";
        case CPSHUDSignEmergencyCamera: return @"Làn khẩn cấp / cấm đỗ / cam đèn đỏ";
        case CPSHUDSignRailway:         return @"Đường sắt";
        case CPSHUDSignTunnel:          return @"Hầm";
        case CPSHUDSignTollStation:     return @"Trạm thu phí";
        case CPSHUDSignRoadsidePOI:     return @"Tiện ích ven đường";
        case CPSHUDSignUnclassified:    return @"Biển chưa phân loại";
        case CPSHUDSignNoParking:       return @"Cấm đỗ";
        case CPSHUDSignNoRightTurn:     return @"Cấm rẽ phải";
        case CPSHUDSignNoUTurn:         return @"Cấm quay đầu";
        case CPSHUDSignNoStraight:      return @"Cấm đi thẳng";
    }
    return @"Biển cảnh báo";
}

NSString *CPSHUDSignCanonicalCode(CPSHUDSignType type) {
    switch (type) {
        case CPSHUDSignNextSpeed:       return @"next_speed";
        case CPSHUDSignCameraSpeed:     return @"cam_speed";
        case CPSHUDSignUrbanArea:       return @"urban_area";
        case CPSHUDSignNoOvertaking:    return @"no_overtaking";
        case CPSHUDSignNoStopPark:      return @"no_stop_park";
        case CPSHUDSignNoLeftTurn:      return @"no_left_turn";
        case CPSHUDSignEmergencyCamera: return @"emergency_camera";
        case CPSHUDSignRailway:         return @"railway";
        case CPSHUDSignTunnel:          return @"tunnel";
        case CPSHUDSignTollStation:     return @"toll_station";
        case CPSHUDSignRoadsidePOI:     return @"roadside_poi";
        case CPSHUDSignUnclassified:    return @"unclassified";
        case CPSHUDSignNoParking:       return @"no_parking";
        case CPSHUDSignNoRightTurn:     return @"no_right_turn";
        case CPSHUDSignNoUTurn:         return @"no_uturn";
        case CPSHUDSignNoStraight:      return @"no_straight";
    }
    return @"unclassified";
}

BOOL CPSHUDSignFromAlertCode(NSString *code, CPSHUDSignType *outType, BOOL *outExitVariant) {
    if (outExitVariant) *outExitVariant = NO;
    if (!code.length) return NO;
    NSString *c = code.lowercaseString;

    CPSHUDSignType mapped = CPSHUDSignUnclassified;
    BOOL matched = YES;

    if ([c isEqualToString:@"next_speed"] || [c isEqualToString:@"speed_ahead"]) {
        mapped = CPSHUDSignNextSpeed;
    } else if ([c isEqualToString:@"cam_speed"] || [c isEqualToString:@"cam_traffic"] || [c isEqualToString:@"camera_speed"]) {
        mapped = CPSHUDSignCameraSpeed;
    } else if ([c isEqualToString:@"urban_area"] || [c isEqualToString:@"residential_in"]) {
        mapped = CPSHUDSignUrbanArea;
    } else if ([c isEqualToString:@"urban_area_out"] || [c isEqualToString:@"residential_out"]) {
        mapped = CPSHUDSignUrbanArea;
        if (outExitVariant) *outExitVariant = YES;
    } else if ([c isEqualToString:@"no_overtaking"] || [c isEqualToString:@"no_overtake"]) {
        mapped = CPSHUDSignNoOvertaking;
    } else if ([c isEqualToString:@"no_overtaking_out"]) {
        mapped = CPSHUDSignNoOvertaking;
        if (outExitVariant) *outExitVariant = YES;
    } else if ([c isEqualToString:@"no_stop_park"]) {
        mapped = CPSHUDSignNoStopPark;
    } else if ([c isEqualToString:@"no_left_turn"]) {
        mapped = CPSHUDSignNoLeftTurn;
    } else if ([c isEqualToString:@"emergency_camera"] || [c isEqualToString:@"cam_redlight"] || [c isEqualToString:@"cam_emergency"]) {
        mapped = CPSHUDSignEmergencyCamera;
    } else if ([c isEqualToString:@"railway"]) {
        mapped = CPSHUDSignRailway;
    } else if ([c isEqualToString:@"tunnel"]) {
        mapped = CPSHUDSignTunnel;
    } else if ([c isEqualToString:@"toll_station"] || [c isEqualToString:@"toll"]) {
        mapped = CPSHUDSignTollStation;
    } else if ([c isEqualToString:@"roadside_poi"] || [c isEqualToString:@"fuel"] || [c isEqualToString:@"rest_area"]) {
        mapped = CPSHUDSignRoadsidePOI;
    } else if ([c isEqualToString:@"unclassified"] || [c isEqualToString:@"hazard"]) {
        mapped = CPSHUDSignUnclassified;
    } else if ([c isEqualToString:@"no_parking"]) {
        mapped = CPSHUDSignNoParking;
    } else if ([c isEqualToString:@"no_right_turn"]) {
        mapped = CPSHUDSignNoRightTurn;
    } else if ([c isEqualToString:@"no_uturn"]) {
        mapped = CPSHUDSignNoUTurn;
    } else if ([c isEqualToString:@"no_straight"]) {
        mapped = CPSHUDSignNoStraight;
    } else {
        matched = NO;
    }

    if (matched && outType) *outType = mapped;
    return matched;
}

BOOL CPSHUDSignUsesUrgentDistancePill(CPSHUDSignType type) {
    switch (type) {
        case CPSHUDSignCameraSpeed:
        case CPSHUDSignEmergencyCamera:
        case CPSHUDSignNoOvertaking:
        case CPSHUDSignNoStopPark:
        case CPSHUDSignNoLeftTurn:
        case CPSHUDSignNoRightTurn:
        case CPSHUDSignNoUTurn:
        case CPSHUDSignNoStraight:
        case CPSHUDSignNoParking:
        case CPSHUDSignRailway:
        case CPSHUDSignUnclassified:
            return YES;
        case CPSHUDSignNextSpeed:
        case CPSHUDSignUrbanArea:
        case CPSHUDSignTunnel:
        case CPSHUDSignTollStation:
        case CPSHUDSignRoadsidePOI:
            return NO;
    }
    return NO;
}

#pragma mark - Vector CoreGraphics Drawing Primitives

static UIColor *CPSRedSignColor(void)    { return [UIColor colorWithRed:0.89 green:0.15 blue:0.15 alpha:1.0]; }
static UIColor *CPSBlueSignColor(void)   { return [UIColor colorWithRed:0.09 green:0.35 blue:0.86 alpha:1.0]; }
static UIColor *CPSYellowSignColor(void) { return [UIColor colorWithRed:1.00 green:0.74 blue:0.06 alpha:1.0]; }
static UIColor *CPSInkColor(void)        { return [UIColor colorWithRed:0.10 green:0.11 blue:0.13 alpha:1.0]; }

static void CPSDrawBaseShape(CGContextRef ctx, CGFloat s, BOOL roundedSquare, UIColor *fill, UIColor *stroke, CGFloat strokeRatio) {
    CGFloat bw = MAX(1.8, s * strokeRatio);
    CGRect r = CGRectInset(CGRectMake(0, 0, s, s), bw * 0.5 + 0.5, bw * 0.5 + 0.5);
    UIBezierPath *p = roundedSquare
        ? [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:s * 0.22]
        : [UIBezierPath bezierPathWithOvalInRect:r];
    if (fill) {
        [fill setFill];
        [p fill];
    }
    if (stroke && bw > 0.0) {
        [stroke setStroke];
        p.lineWidth = bw;
        [p stroke];
    }
}

static void CPSDrawRedSlash(CGContextRef ctx, CGFloat s, BOOL roundedSquare) {
    CGFloat inset = roundedSquare ? s * 0.16 : s * 0.19;
    UIBezierPath *slash = [UIBezierPath bezierPath];
    [slash moveToPoint:CGPointMake(inset, inset)];
    [slash addLineToPoint:CGPointMake(s - inset, s - inset)];
    [CPSRedSignColor() setStroke];
    slash.lineWidth = MAX(2.0, s * 0.095);
    slash.lineCapStyle = kCGLineCapButt;
    [slash stroke];
}

static void CPSDrawCCTVIcon(CGContextRef ctx, CGRect box) {
    CGFloat x = box.origin.x, y = box.origin.y, w = box.size.width, h = box.size.height;
    [CPSInkColor() setFill];
    [CPSInkColor() setStroke];

    // Tilted camera body
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, x + w * 0.54, y + h * 0.42);
    CGContextRotateCTM(ctx, 0.36); // tilted downward-right
    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(-w * 0.34, -h * 0.17, w * 0.64, h * 0.34)
                                                    cornerRadius:h * 0.07];
    [body fill];
    // Lens snout on right
    UIBezierPath *lens = [UIBezierPath bezierPath];
    [lens moveToPoint:CGPointMake(w * 0.30, -h * 0.12)];
    [lens addLineToPoint:CGPointMake(w * 0.42, -h * 0.16)];
    [lens addLineToPoint:CGPointMake(w * 0.42,  h * 0.16)];
    [lens addLineToPoint:CGPointMake(w * 0.30,  h * 0.12)];
    [lens closePath];
    [lens fill];
    CGContextRestoreGState(ctx);

    // Wall mount bracket on left
    UIBezierPath *mount = [UIBezierPath bezierPath];
    mount.lineWidth = MAX(1.5, w * 0.10);
    mount.lineCapStyle = kCGLineCapRound;
    mount.lineJoinStyle = kCGLineJoinRound;
    [mount moveToPoint:CGPointMake(x + w * 0.12, y + h * 0.54)];
    [mount addLineToPoint:CGPointMake(x + w * 0.12, y + h * 0.86)];
    [mount moveToPoint:CGPointMake(x + w * 0.12, y + h * 0.72)];
    [mount addLineToPoint:CGPointMake(x + w * 0.38, y + h * 0.72)];
    [mount addLineToPoint:CGPointMake(x + w * 0.48, y + h * 0.54)];
    [mount stroke];
}

static void CPSDrawTrafficLight(CGContextRef ctx, CGRect box, BOOL horizontal) {
    UIBezierPath *housing = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:MIN(box.size.width, box.size.height) * 0.32];
    [CPSInkColor() setFill];
    [housing fill];

    NSArray<UIColor *> *lamps = @[
        [UIColor colorWithRed:1.00 green:0.20 blue:0.18 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.80 blue:0.10 alpha:1.0],
        [UIColor colorWithRed:0.18 green:0.86 blue:0.36 alpha:1.0]
    ];

    if (horizontal) {
        CGFloat d = MIN(box.size.height * 0.64, box.size.width * 0.24);
        CGFloat step = box.size.width / 3.0;
        for (int i = 0; i < 3; i++) {
            CGFloat cx = box.origin.x + step * (i + 0.5);
            CGFloat cy = CGRectGetMidY(box);
            [lamps[i] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - d * 0.5, cy - d * 0.5, d, d)] fill];
        }
    } else {
        CGFloat d = MIN(box.size.width * 0.64, box.size.height * 0.24);
        CGFloat step = box.size.height / 3.0;
        for (int i = 0; i < 3; i++) {
            CGFloat cx = CGRectGetMidX(box);
            CGFloat cy = box.origin.y + step * (i + 0.5);
            [lamps[i] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - d * 0.5, cy - d * 0.5, d, d)] fill];
        }
    }
}

static void CPSDrawMiniCar(CGContextRef ctx, CGRect box, UIColor *color) {
    CGFloat x = box.origin.x, y = box.origin.y, w = box.size.width, h = box.size.height;
    [color setFill];
    // Cabin roof
    UIBezierPath *roof = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x + w * 0.14, y + h * 0.08, w * 0.72, h * 0.42) cornerRadius:w * 0.16];
    [roof fill];
    // Lower body
    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y + h * 0.36, w, h * 0.42) cornerRadius:w * 0.14];
    [body fill];
    // Windshield cutout
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x + w * 0.22, y + h * 0.18, w * 0.56, h * 0.22) cornerRadius:w * 0.07] fill];
    // Wheels
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x + w * 0.10, y + h * 0.72, w * 0.22, h * 0.22) cornerRadius:w * 0.06] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x + w * 0.68, y + h * 0.72, w * 0.22, h * 0.22) cornerRadius:w * 0.06] fill];
}

static void CPSDrawCenteredText(NSString *text, CGRect rect, UIFont *font, UIColor *color) {
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: ps
    };
    CGSize sz = [text sizeWithAttributes:attrs];
    CGRect drawR = CGRectMake(rect.origin.x,
                              rect.origin.y + (rect.size.height - sz.height) * 0.5,
                              rect.size.width,
                              sz.height);
    [text drawInRect:drawR withAttributes:attrs];
}

#pragma mark - Public Renderers

UIImage *CPSRenderCurrentSpeedLimitSign(NSInteger speedLimit, CGFloat pointSize) {
    CGFloat s = MAX(20.0, round(pointSize));
    NSString *key = [NSString stringWithFormat:@"cur_spd_%ld_%.0f", (long)speedLimit, s];
    UIImage *cached = [CPSSignImageCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s) format:fmt];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef ctx = rc.CGContext;
        if (speedLimit > 0) {
            CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
            NSString *txt = [NSString stringWithFormat:@"%ld", (long)speedLimit];
            CGFloat fsz = (txt.length >= 3) ? s * 0.35 : s * 0.44;
            UIFont *font = [UIFont monospacedDigitSystemFontOfSize:fsz weight:UIFontWeightBlack];
            CPSDrawCenteredText(txt, CGRectMake(0, 0, s, s), font, CPSInkColor());
        } else {
            // Subtle placeholder ring when no speed limit is known yet
            CPSDrawBaseShape(ctx, s, NO,
                             [UIColor colorWithWhite:1.0 alpha:0.10],
                             [UIColor colorWithRed:0.89 green:0.20 blue:0.20 alpha:0.60],
                             0.09);
            UIFont *font = [UIFont monospacedDigitSystemFontOfSize:s * 0.36 weight:UIFontWeightBold];
            CPSDrawCenteredText(@"--", CGRectMake(0, 0, s, s), font, [UIColor colorWithWhite:0.80 alpha:0.85]);
        }
    }];

    if (img) [CPSSignImageCache() setObject:img forKey:key];
    return img;
}

UIImage *CPSRenderQCVNSignImage(CPSHUDSignType type,
                                CGFloat pointSize,
                                NSInteger badgeValue,
                                BOOL hudCircularStyle,
                                BOOL exitVariant) {
    CGFloat s = MAX(18.0, round(pointSize));
    NSInteger val = (type == CPSHUDSignNextSpeed) ? (badgeValue > 0 ? badgeValue : 60) : 0;
    NSString *key = [NSString stringWithFormat:@"s_%lu_%.0f_%ld_%d_%d",
                     (unsigned long)type, s, (long)val, hudCircularStyle ? 1 : 0, exitVariant ? 1 : 0];
    UIImage *cached = [CPSSignImageCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s) format:fmt];
    UIImage *img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef ctx = rc.CGContext;
        switch (type) {
            case CPSHUDSignNextSpeed: {
                // Circular on HUD (like photo-1), rounded-square in Settings (like photo-2)
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                NSString *txt = [NSString stringWithFormat:@"%ld", (long)val];
                CGFloat fsz = (txt.length >= 3) ? s * 0.35 : s * 0.44;
                UIFont *font = [UIFont monospacedDigitSystemFontOfSize:fsz weight:UIFontWeightHeavy];
                CPSDrawCenteredText(txt, CGRectMake(0, 0, s, s), font, CPSInkColor());
                break;
            }
            case CPSHUDSignCameraSpeed: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                CPSDrawCCTVIcon(ctx, CGRectMake(s * 0.22, s * 0.22, s * 0.56, s * 0.56));
                break;
            }
            case CPSHUDSignUrbanArea: {
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, CPSBlueSignColor(),
                                 hudCircularStyle ? [UIColor colorWithWhite:1.0 alpha:0.85] : nil,
                                 hudCircularStyle ? 0.06 : 0.0);
                // White Vietnamese city skyline silhouette (QCVN R.420)
                [[UIColor whiteColor] setFill];
                CGFloat baseY = s * 0.76;
                UIBezierPath *sky = [UIBezierPath bezierPath];
                [sky moveToPoint:CGPointMake(s * 0.14, baseY)];
                [sky addLineToPoint:CGPointMake(s * 0.14, s * 0.56)];
                [sky addLineToPoint:CGPointMake(s * 0.23, s * 0.56)];
                [sky addLineToPoint:CGPointMake(s * 0.23, s * 0.40)];
                [sky addLineToPoint:CGPointMake(s * 0.31, s * 0.32)];
                [sky addLineToPoint:CGPointMake(s * 0.38, s * 0.40)];
                [sky addLineToPoint:CGPointMake(s * 0.38, s * 0.52)];
                [sky addLineToPoint:CGPointMake(s * 0.44, s * 0.52)];
                [sky addLineToPoint:CGPointMake(s * 0.44, s * 0.30)];
                [sky addLineToPoint:CGPointMake(s * 0.58, s * 0.30)];
                [sky addLineToPoint:CGPointMake(s * 0.58, s * 0.46)];
                [sky addLineToPoint:CGPointMake(s * 0.66, s * 0.46)];
                [sky addLineToPoint:CGPointMake(s * 0.66, s * 0.36)];
                [sky addLineToPoint:CGPointMake(s * 0.76, s * 0.36)];
                [sky addLineToPoint:CGPointMake(s * 0.76, s * 0.54)];
                [sky addLineToPoint:CGPointMake(s * 0.86, s * 0.54)];
                [sky addLineToPoint:CGPointMake(s * 0.86, baseY)];
                [sky closePath];
                [sky fill];
                if (exitVariant) {
                    CPSDrawRedSlash(ctx, s, !hudCircularStyle);
                }
                break;
            }
            case CPSHUDSignNoOvertaking: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                CPSDrawMiniCar(ctx, CGRectMake(s * 0.20, s * 0.36, s * 0.26, s * 0.28), CPSRedSignColor());
                CPSDrawMiniCar(ctx, CGRectMake(s * 0.54, s * 0.36, s * 0.26, s * 0.28), CPSInkColor());
                break;
            }
            case CPSHUDSignNoStopPark: {
                CPSDrawBaseShape(ctx, s, NO, CPSBlueSignColor(), CPSRedSignColor(), 0.12);
                CGFloat ins = s * 0.21;
                UIBezierPath *x1 = [UIBezierPath bezierPath];
                [x1 moveToPoint:CGPointMake(ins, ins)];
                [x1 addLineToPoint:CGPointMake(s - ins, s - ins)];
                [x1 moveToPoint:CGPointMake(s - ins, ins)];
                [x1 addLineToPoint:CGPointMake(ins, s - ins)];
                [CPSRedSignColor() setStroke];
                x1.lineWidth = MAX(2.2, s * 0.11);
                [x1 stroke];
                break;
            }
            case CPSHUDSignNoLeftTurn: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                // Black left-turn arrow
                UIBezierPath *arr = [UIBezierPath bezierPath];
                arr.lineWidth = MAX(2.0, s * 0.095);
                arr.lineCapStyle = kCGLineCapRound;
                arr.lineJoinStyle = kCGLineJoinRound;
                [arr moveToPoint:CGPointMake(s * 0.58, s * 0.74)];
                [arr addLineToPoint:CGPointMake(s * 0.58, s * 0.45)];
                [arr addQuadCurveToPoint:CGPointMake(s * 0.36, s * 0.34) controlPoint:CGPointMake(s * 0.58, s * 0.34)];
                [CPSInkColor() setStroke];
                [arr stroke];
                // Arrowhead left
                UIBezierPath *head = [UIBezierPath bezierPath];
                [head moveToPoint:CGPointMake(s * 0.24, s * 0.34)];
                [head addLineToPoint:CGPointMake(s * 0.40, s * 0.23)];
                [head addLineToPoint:CGPointMake(s * 0.40, s * 0.45)];
                [head closePath];
                [CPSInkColor() setFill];
                [head fill];
                CPSDrawRedSlash(ctx, s, NO);
                break;
            }
            case CPSHUDSignEmergencyCamera: {
                // HUD style (photo-1): circular white/red ring, camera on top + horizontal 3-lamp traffic light below
                // Settings style (photo-2): rounded-square white/red border, camera on left + vertical traffic light on right
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                if (hudCircularStyle) {
                    CPSDrawCCTVIcon(ctx, CGRectMake(s * 0.26, s * 0.18, s * 0.46, s * 0.38));
                    CPSDrawTrafficLight(ctx, CGRectMake(s * 0.24, s * 0.59, s * 0.52, s * 0.19), YES);
                } else {
                    CPSDrawCCTVIcon(ctx, CGRectMake(s * 0.16, s * 0.28, s * 0.46, s * 0.46));
                    CPSDrawTrafficLight(ctx, CGRectMake(s * 0.64, s * 0.22, s * 0.20, s * 0.56), NO);
                }
                break;
            }
            case CPSHUDSignRailway: {
                // Equilateral red-bordered white warning triangle with black steam locomotive
                CGFloat bw = MAX(2.0, s * 0.095);
                UIBezierPath *tri = [UIBezierPath bezierPath];
                [tri moveToPoint:CGPointMake(s * 0.50, bw * 0.8 + 1.0)];
                [tri addLineToPoint:CGPointMake(s - bw * 0.8 - 1.0, s - bw * 0.8 - 1.0)];
                [tri addLineToPoint:CGPointMake(bw * 0.8 + 1.0, s - bw * 0.8 - 1.0)];
                [tri closePath];
                tri.lineJoinStyle = kCGLineJoinRound;
                tri.lineWidth = bw;
                [[UIColor whiteColor] setFill];
                [tri fill];
                [CPSRedSignColor() setStroke];
                [tri stroke];

                // Black locomotive silhouette inside triangle
                [CPSInkColor() setFill];
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.32, s * 0.58, s * 0.34, s * 0.16)] fill]; // boiler
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.52, s * 0.48, s * 0.15, s * 0.26)] fill]; // cab
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.36, s * 0.46, s * 0.07, s * 0.14)] fill]; // chimney
                // Wheels & rail
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.28, s * 0.77, s * 0.44, s * 0.05)] fill];
                for (int i = 0; i < 3; i++) {
                    CGFloat wx = s * (0.35 + i * 0.11);
                    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(wx, s * 0.72, s * 0.08, s * 0.08)] fill];
                }
                break;
            }
            case CPSHUDSignTunnel: {
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, [UIColor whiteColor], CPSRedSignColor(), 0.11);
                // Crisp dark tunnel arch + vanishing roadway stripes (clearly readable at driving distance)
                UIBezierPath *arch = [UIBezierPath bezierPath];
                [arch moveToPoint:CGPointMake(s * 0.24, s * 0.72)];
                [arch addLineToPoint:CGPointMake(s * 0.24, s * 0.48)];
                [arch addArcWithCenter:CGPointMake(s * 0.50, s * 0.48)
                                radius:s * 0.26
                            startAngle:M_PI
                              endAngle:0
                             clockwise:YES];
                [arch addLineToPoint:CGPointMake(s * 0.76, s * 0.72)];
                [arch closePath];
                [CPSInkColor() setFill];
                [arch fill];
                // Inner tunnel road trapezoid in white
                UIBezierPath *road = [UIBezierPath bezierPath];
                [road moveToPoint:CGPointMake(s * 0.36, s * 0.72)];
                [road addLineToPoint:CGPointMake(s * 0.46, s * 0.48)];
                [road addLineToPoint:CGPointMake(s * 0.54, s * 0.48)];
                [road addLineToPoint:CGPointMake(s * 0.64, s * 0.72)];
                [road closePath];
                [[UIColor whiteColor] setFill];
                [road fill];
                break;
            }
            case CPSHUDSignTollStation: {
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, CPSBlueSignColor(),
                                 hudCircularStyle ? [UIColor colorWithWhite:1.0 alpha:0.85] : nil,
                                 hudCircularStyle ? 0.06 : 0.0);
                [[UIColor whiteColor] setFill];
                [[UIColor whiteColor] setStroke];
                // Booth on left
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s * 0.18, s * 0.34, s * 0.22, s * 0.40) cornerRadius:s * 0.04] fill];
                [CPSBlueSignColor() setFill];
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.22, s * 0.40, s * 0.14, s * 0.13)] fill];
                // Barrier arm
                UIBezierPath *bar = [UIBezierPath bezierPath];
                bar.lineWidth = MAX(2.0, s * 0.08);
                bar.lineCapStyle = kCGLineCapRound;
                [bar moveToPoint:CGPointMake(s * 0.40, s * 0.54)];
                [bar addLineToPoint:CGPointMake(s * 0.76, s * 0.30)];
                [[UIColor whiteColor] setStroke];
                [bar stroke];
                // Small car on right
                [[UIColor whiteColor] setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s * 0.54, s * 0.56, s * 0.28, s * 0.16) cornerRadius:s * 0.05] fill];
                break;
            }
            case CPSHUDSignRoadsidePOI: {
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, CPSBlueSignColor(),
                                 hudCircularStyle ? [UIColor colorWithWhite:1.0 alpha:0.85] : nil,
                                 hudCircularStyle ? 0.06 : 0.0);
                // White gas pump silhouette
                [[UIColor whiteColor] setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s * 0.26, s * 0.24, s * 0.34, s * 0.50) cornerRadius:s * 0.05] fill];
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.22, s * 0.70, s * 0.42, s * 0.06)] fill];
                [CPSBlueSignColor() setFill];
                [[UIBezierPath bezierPathWithRect:CGRectMake(s * 0.32, s * 0.30, s * 0.22, s * 0.14)] fill];
                // Pump hose on right
                UIBezierPath *hose = [UIBezierPath bezierPath];
                hose.lineWidth = MAX(1.8, s * 0.075);
                hose.lineCapStyle = kCGLineCapRound;
                hose.lineJoinStyle = kCGLineJoinRound;
                [hose moveToPoint:CGPointMake(s * 0.60, s * 0.42)];
                [hose addLineToPoint:CGPointMake(s * 0.72, s * 0.42)];
                [hose addLineToPoint:CGPointMake(s * 0.72, s * 0.66)];
                [hose addLineToPoint:CGPointMake(s * 0.65, s * 0.66)];
                [hose moveToPoint:CGPointMake(s * 0.68, s * 0.28)];
                [hose addLineToPoint:CGPointMake(s * 0.76, s * 0.38)];
                [[UIColor whiteColor] setStroke];
                [hose stroke];
                break;
            }
            case CPSHUDSignUnclassified: {
                CPSDrawBaseShape(ctx, s, !hudCircularStyle, CPSYellowSignColor(), CPSRedSignColor(), 0.11);
                UIFont *font = [UIFont systemFontOfSize:s * 0.58 weight:UIFontWeightBlack];
                CPSDrawCenteredText(@"!", CGRectMake(0, 0, s, s), font, CPSInkColor());
                break;
            }
            case CPSHUDSignNoParking: {
                if (hudCircularStyle) {
                    // QCVN P.131a circular blue with crimson border + single crimson slash
                    CPSDrawBaseShape(ctx, s, NO, CPSBlueSignColor(), CPSRedSignColor(), 0.12);
                    UIFont *font = [UIFont systemFontOfSize:s * 0.46 weight:UIFontWeightBlack];
                    CPSDrawCenteredText(@"P", CGRectMake(0, 0, s, s), font, [UIColor whiteColor]);
                    CPSDrawRedSlash(ctx, s, NO);
                } else {
                    // Settings style matching photo-3: blue rounded square with crisp bold white "P"
                    CPSDrawBaseShape(ctx, s, YES, CPSBlueSignColor(), nil, 0.0);
                    UIFont *font = [UIFont systemFontOfSize:s * 0.52 weight:UIFontWeightBlack];
                    CPSDrawCenteredText(@"P", CGRectMake(0, 0, s, s), font, [UIColor whiteColor]);
                }
                break;
            }
            case CPSHUDSignNoRightTurn: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                UIBezierPath *arr = [UIBezierPath bezierPath];
                arr.lineWidth = MAX(2.0, s * 0.095);
                arr.lineCapStyle = kCGLineCapRound;
                arr.lineJoinStyle = kCGLineJoinRound;
                [arr moveToPoint:CGPointMake(s * 0.42, s * 0.74)];
                [arr addLineToPoint:CGPointMake(s * 0.42, s * 0.45)];
                [arr addQuadCurveToPoint:CGPointMake(s * 0.64, s * 0.34) controlPoint:CGPointMake(s * 0.42, s * 0.34)];
                [CPSInkColor() setStroke];
                [arr stroke];
                UIBezierPath *head = [UIBezierPath bezierPath];
                [head moveToPoint:CGPointMake(s * 0.76, s * 0.34)];
                [head addLineToPoint:CGPointMake(s * 0.60, s * 0.23)];
                [head addLineToPoint:CGPointMake(s * 0.60, s * 0.45)];
                [head closePath];
                [CPSInkColor() setFill];
                [head fill];
                CPSDrawRedSlash(ctx, s, NO);
                break;
            }
            case CPSHUDSignNoUTurn: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                UIBezierPath *u = [UIBezierPath bezierPath];
                u.lineWidth = MAX(2.0, s * 0.092);
                u.lineCapStyle = kCGLineCapRound;
                [u moveToPoint:CGPointMake(s * 0.62, s * 0.74)];
                [u addLineToPoint:CGPointMake(s * 0.62, s * 0.43)];
                [u addArcWithCenter:CGPointMake(s * 0.49, s * 0.43)
                             radius:s * 0.13
                         startAngle:0
                           endAngle:M_PI
                          clockwise:NO];
                [u addLineToPoint:CGPointMake(s * 0.36, s * 0.56)];
                [CPSInkColor() setStroke];
                [u stroke];
                // Downward arrowhead on left leg
                UIBezierPath *head = [UIBezierPath bezierPath];
                [head moveToPoint:CGPointMake(s * 0.36, s * 0.70)];
                [head addLineToPoint:CGPointMake(s * 0.25, s * 0.54)];
                [head addLineToPoint:CGPointMake(s * 0.47, s * 0.54)];
                [head closePath];
                [CPSInkColor() setFill];
                [head fill];
                CPSDrawRedSlash(ctx, s, NO);
                break;
            }
            case CPSHUDSignNoStraight: {
                CPSDrawBaseShape(ctx, s, NO, [UIColor whiteColor], CPSRedSignColor(), 0.115);
                UIBezierPath *arr = [UIBezierPath bezierPath];
                arr.lineWidth = MAX(2.0, s * 0.10);
                arr.lineCapStyle = kCGLineCapRound;
                [arr moveToPoint:CGPointMake(s * 0.50, s * 0.76)];
                [arr addLineToPoint:CGPointMake(s * 0.50, s * 0.34)];
                [CPSInkColor() setStroke];
                [arr stroke];
                UIBezierPath *head = [UIBezierPath bezierPath];
                [head moveToPoint:CGPointMake(s * 0.50, s * 0.20)];
                [head addLineToPoint:CGPointMake(s * 0.36, s * 0.38)];
                [head addLineToPoint:CGPointMake(s * 0.64, s * 0.38)];
                [head closePath];
                [CPSInkColor() setFill];
                [head fill];
                CPSDrawRedSlash(ctx, s, NO);
                break;
            }
        }
    }];

    if (img) [CPSSignImageCache() setObject:img forKey:key];
    return img;
}
