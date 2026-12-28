#import "CPSCommon.h"
#import "CPSLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreLocation/CoreLocation.h>
#import <QuartzCore/QuartzCore.h>
#import <UserNotifications/UserNotifications.h>

// Per-process runtime state synced over localhost UDP from SpringBoard
static NSString *gMyBundleID = nil;
static BOOL gIsNavApp = NO;
static BOOL gIsHUDCandidate = NO;
static BOOL gIsYouTube = NO;
static BOOL gTweakEnabled = YES;
static BOOL gIsHostedInCarPlay = NO;
static BOOL gDeepFrozen = NO;
static BOOL gAudioMixEnabled = YES;
static BOOL gWirelessFixEnabled = YES;
static BOOL gFPSCapEnabled = YES;
static BOOL gOnCarKBEnabled = YES;
static BOOL gYTiPadActive = NO;

// Traffic HUD state (only active when this app matches user-selected HUD source: Vietmap LIVE / GOFA / Waze)
static BOOL gHUDEnabled = YES;
static CPSHUDSource gHUDSource = CPSHUDSourceAuto;
static BOOL gHUDDebugLog = NO;
static NSInteger gHUDLastSpeed = -1;
static NSInteger gHUDLastLimit = 0;
static NSTimeInterval gHUDLastSpeedEmitTS = 0;
static NSTimeInterval gHUDLastAlertEmitTS = 0;
static NSString *gHUDLastAlertSig = nil;
static NSTimer *gHUDTelemetryTimer = nil;

static int gClientListenFD = -1;
static uint16_t gClientListenPort = 0;
static dispatch_queue_t gClientQueue = nil;
static dispatch_source_t gClientReadSource = nil;

static NSHashTable<CADisplayLink *> *gTrackedDisplayLinks = nil;
static NSHashTable<CLLocationManager *> *gTrackedLocManagers = nil;
static NSHashTable<AVPlayer *> *gTrackedAVPlayers = nil;
static NSHashTable<AVSampleBufferRenderSynchronizer *> *gTrackedRenderSyncs = nil;
static __weak UIResponder *gFocusedKeyInput = nil;
static BOOL gArmedCameraResume = NO;
static BOOL gWasPlayingBeforeCam = NO;

static void CPSEnsureClientTables(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gTrackedDisplayLinks = [NSHashTable weakObjectsHashTable];
        gTrackedLocManagers = [NSHashTable weakObjectsHashTable];
        gTrackedAVPlayers = [NSHashTable weakObjectsHashTable];
        gTrackedRenderSyncs = [NSHashTable weakObjectsHashTable];
    });
}

#pragma mark - 4-Channel Traffic Alert HUD Collector (Vietmap LIVE / GOFA / Waze)

static BOOL CPSIsHUDCollectorActiveNow(void) {
    return (gTweakEnabled && gHUDEnabled && gIsHUDCandidate && CPSMatchesHUDSource(gMyBundleID, gHUDSource));
}

static void CPSEmitHUDPacket(NSInteger speedKmh, NSInteger speedLimit, NSString *alertCode, NSInteger distM, NSString *alertTitle, NSInteger badgeValue) {
    if (!CPSIsHUDCollectorActiveNow() || !gMyBundleID.length) return;
    NSString *cleanCode = [alertCode ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@"_"];
    NSString *cleanTitle = [alertTitle ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@" "];
    NSString *pkt = [NSString stringWithFormat:@"HUD_DATA|%@|%ld|%ld|%@|%ld|%@|%ld",
                     gMyBundleID, (long)speedKmh, (long)speedLimit, cleanCode, (long)distM, cleanTitle, (long)badgeValue];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
}

static NSInteger CPSExtractQCVNSpeedLimitFromText(NSString *text) {
    if (!text.length) return 0;
    NSString *low = text.lowercaseString;
    BOOL hasLimitHint = ([low containsString:@"tốc độ"] || [low containsString:@"toc do"] ||
                         [low containsString:@"giới hạn"] || [low containsString:@"gioi han"] ||
                         [low containsString:@"tối đa"] || [low containsString:@"toi da"] ||
                         [low containsString:@"speed"] || [low containsString:@"limit"] ||
                         [low containsString:@"km/h"] || [low containsString:@"kmh"] ||
                         [low containsString:@"max_"]);
    if (!hasLimitHint) return 0;

    static NSRegularExpression *sNumRe = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sNumRe = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9])(40|50|60|70|80|90|100|110|120)(?:[^0-9]|$)" options:0 error:nil];
    });
    NSTextCheckingResult *m = [sNumRe firstMatchInString:low options:0 range:NSMakeRange(0, low.length)];
    if (m && m.numberOfRanges >= 2) {
        return [[low substringWithRange:[m rangeAtIndex:1]] integerValue];
    }
    return 0;
}

static NSInteger CPSExtractDistanceMetersFromText(NSString *text) {
    if (!text.length) return 0;
    NSString *low = text.lowercaseString;
    static NSRegularExpression *sDistRe = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sDistRe = [NSRegularExpression regularExpressionWithPattern:@"([0-9]+(?:\\.[0-9]+)?)\\s*(km|m|mét|met)(?:[^a-z]|$)" options:0 error:nil];
    });
    NSTextCheckingResult *m = [sDistRe firstMatchInString:low options:0 range:NSMakeRange(0, low.length)];
    if (m && m.numberOfRanges >= 3) {
        double val = [[low substringWithRange:[m rangeAtIndex:1]] doubleValue];
        NSString *unit = [low substringWithRange:[m rangeAtIndex:2]];
        NSInteger meters = [unit isEqualToString:@"km"] ? (NSInteger)llround(val * 1000.0) : (NSInteger)llround(val);
        if (meters >= 10 && meters <= 5000) return meters;
    }
    return 0;
}

static void CPSParseAndEmitTrafficText(NSString *rawText, NSString *channel) {
    if (!rawText.length || !CPSIsHUDCollectorActiveNow()) return;
    if (gHUDDebugLog) {
        CPSLog(@"HUD_RAW", @"[%@][%@] %@", gMyBundleID, channel ?: @"?", rawText);
    }

    NSString *low = rawText.lowercaseString;
    NSInteger parsedLimit = CPSExtractQCVNSpeedLimitFromText(rawText);
    NSInteger parsedDist = CPSExtractDistanceMetersFromText(rawText);

    NSString *alertCode = nil;
    NSString *alertTitle = nil;
    NSInteger badgeValue = 0;

    // 16 QCVN traffic warning sign categories
    if ([low containsString:@"đèn đỏ"] || [low containsString:@"den do"] || [low containsString:@"den_do"] ||
        [low containsString:@"redlight"] || [low containsString:@"red_light"] || [low containsString:@"vuot_den"] ||
        [low containsString:@"làn khẩn cấp"] || [low containsString:@"lan khan cap"] || [low containsString:@"emergency_lane"]) {
        alertCode = @"emergency_camera";
        alertTitle = @"Cam đèn đỏ / Làn khẩn cấp";
    } else if ([low containsString:@"camera"] || [low containsString:@"bắn tốc độ"] || [low containsString:@"ban_toc_do"] ||
               [low containsString:@"phạt nguội"] || [low containsString:@"phat nguoi"] || [low containsString:@"phat_nguoi"] ||
               [low containsString:@"speedcam"] || [low containsString:@"speed_cam"] || [low containsString:@"radar"] ||
               [low containsString:@"kiểm soát tốc độ"] || [low containsString:@"kiem soat toc do"] ||
               [low containsString:@"cam_gt"] || [low containsString:@"traffic_cam"]) {
        alertCode = @"cam_speed";
        alertTitle = @"Camera tốc độ";
    } else if ([low containsString:@"hết khu dân cư"] || [low containsString:@"het khu dan cu"] ||
               [low containsString:@"ra khỏi khu dân cư"] || [low containsString:@"end_residential"] ||
               [low containsString:@"out_residential"]) {
        alertCode = @"urban_area_out";
        alertTitle = @"Hết khu dân cư";
    } else if ([low containsString:@"khu dân cư"] || [low containsString:@"khu dan cu"] ||
               [low containsString:@"đông dân cư"] || [low containsString:@"residential"]) {
        alertCode = @"urban_area";
        alertTitle = @"Khu dân cư";
    } else if ([low containsString:@"cấm vượt"] || [low containsString:@"cam vuot"] || [low containsString:@"no_overtak"]) {
        alertCode = @"no_overtaking";
        alertTitle = @"Cấm vượt";
    } else if ([low containsString:@"cấm dừng đỗ"] || [low containsString:@"cam dung do"] ||
               [low containsString:@"cấm dừng và đỗ"] || [low containsString:@"cấm dừng xe"] || [low containsString:@"no_stop"]) {
        alertCode = @"no_stop_park";
        alertTitle = @"Cấm dừng đỗ";
    } else if ([low containsString:@"cấm đỗ"] || [low containsString:@"cam do"] || [low containsString:@"no_park"]) {
        alertCode = @"no_parking";
        alertTitle = @"Cấm đỗ";
    } else if ([low containsString:@"cấm rẽ trái"] || [low containsString:@"cam re trai"] || [low containsString:@"no_left"]) {
        alertCode = @"no_left_turn";
        alertTitle = @"Cấm rẽ trái";
    } else if ([low containsString:@"cấm rẽ phải"] || [low containsString:@"cam re phai"] || [low containsString:@"no_right"]) {
        alertCode = @"no_right_turn";
        alertTitle = @"Cấm rẽ phải";
    } else if ([low containsString:@"cấm quay đầu"] || [low containsString:@"cam quay dau"] ||
               [low containsString:@"no_uturn"] || [low containsString:@"no_u_turn"]) {
        alertCode = @"no_uturn";
        alertTitle = @"Cấm quay đầu";
    } else if ([low containsString:@"cấm đi thẳng"] || [low containsString:@"cam di thang"] || [low containsString:@"no_straight"]) {
        alertCode = @"no_straight";
        alertTitle = @"Cấm đi thẳng";
    } else if ([low containsString:@"đường sắt"] || [low containsString:@"duong sat"] ||
               [low containsString:@"tàu hỏa"] || [low containsString:@"railway"] || [low containsString:@"railroad"]) {
        alertCode = @"railway";
        alertTitle = @"Đường sắt";
    } else if ([low containsString:@"đường hầm"] || [low containsString:@"duong ham"] ||
               [low containsString:@"hầm chui"] || [low containsString:@"qua hầm"] ||
               [low containsString:@"vào hầm"] || [low containsString:@"tunnel"]) {
        alertCode = @"tunnel";
        alertTitle = @"Hầm";
    } else if ([low containsString:@"trạm thu phí"] || [low containsString:@"tram thu phi"] ||
               [low containsString:@"thu phí"] || [low containsString:@"toll"]) {
        alertCode = @"toll_station";
        alertTitle = @"Trạm thu phí";
    } else if ([low containsString:@"trạm xăng"] || [low containsString:@"cây xăng"] ||
               [low containsString:@"trạm dừng nghỉ"] || [low containsString:@"trạm sạc"] ||
               [low containsString:@"tiện ích"] || [low containsString:@"rest_area"] || [low containsString:@"gas_station"]) {
        alertCode = @"roadside_poi";
        alertTitle = @"Tiện ích ven đường";
    } else if (parsedLimit > 0 && ([low containsString:@"phía trước"] || [low containsString:@"phia truoc"] ||
                                   [low containsString:@"sắp đến"] || [low containsString:@"sap den"] ||
                                   [low containsString:@"tiếp theo"] || [low containsString:@"tiep theo"] ||
                                   [low containsString:@"chuẩn bị"] || [low containsString:@"ahead"] ||
                                   [low containsString:@"next_speed"] || parsedDist >= 50)) {
        alertCode = @"next_speed";
        alertTitle = [NSString stringWithFormat:@"%ld", (long)parsedLimit];
        badgeValue = parsedLimit;
    } else if ([low containsString:@"nguy hiểm"] || [low containsString:@"chú ý"] || [low containsString:@"hazard"]) {
        alertCode = @"unclassified";
        alertTitle = @"Cảnh báo";
    }

    // Update current speed limit only when this isn't strictly an upcoming "next_speed" alert
    if (parsedLimit > 0 && ![alertCode isEqualToString:@"next_speed"]) {
        gHUDLastLimit = parsedLimit;
    }

    if (parsedLimit > 0 || alertCode.length) {
        NSString *sig = [NSString stringWithFormat:@"%ld|%@|%ld|%ld", (long)parsedLimit, alertCode ?: @"", (long)parsedDist, (long)badgeValue];
        NSTimeInterval now = CACurrentMediaTime();
        if (![sig isEqualToString:gHUDLastAlertSig] || (now - gHUDLastAlertEmitTS) >= 2.0) {
            gHUDLastAlertSig = sig;
            gHUDLastAlertEmitTS = now;
            CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, alertCode ?: @"", parsedDist, alertTitle ?: @"", badgeValue);
        }
    }
}

static void CPSScanVisibleTrafficLabels(UIView *v, NSInteger depth, NSMutableArray<NSString *> *texts, NSInteger *standaloneLimit) {
    if (!v || v.hidden || v.alpha < 0.05 || depth > 8 || texts.count > 12) return;
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = [((UILabel *)v).text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length >= 2 && t.length <= 64) {
            // Standalone QCVN speed sign badge (small square/circular label showing 40..120)
            CGRect f = v.bounds;
            if (*standaloneLimit == 0 && t.length <= 3 && f.size.width >= 20.0 && f.size.width <= 76.0 &&
                f.size.height >= 20.0 && f.size.height <= 76.0) {
                NSInteger n = [t integerValue];
                if ((n == 40 || n == 50 || n == 60 || n == 70 || n == 80 || n == 90 || n == 100 || n == 110 || n == 120) &&
                    [[NSString stringWithFormat:@"%ld", (long)n] isEqualToString:t]) {
                    *standaloneLimit = n;
                }
            }
            NSString *low = t.lowercaseString;
            if ([low containsString:@"camera"] || [low containsString:@"phạt nguội"] ||
                [low containsString:@"đèn đỏ"] || [low containsString:@"dân cư"] ||
                [low containsString:@"cấm "] || [low containsString:@"thu phí"] ||
                [low containsString:@"đường sắt"] || [low containsString:@"hầm"] ||
                [low containsString:@"khẩn cấp"] || [low containsString:@"tốc độ"]) {
                [texts addObject:t];
            }
        }
    }
    for (UIView *sub in v.subviews) {
        CPSScanVisibleTrafficLabels(sub, depth + 1, texts, standaloneLimit);
    }
}

static void CPSPollHUDTelemetryTick(void) {
    if (!CPSIsHUDCollectorActiveNow()) return;
    CPSEnsureClientTables();

    // Channel 1: Live GPS speed from this nav app's own CLLocationManager (0 extra GPS power!)
    CLLocation *bestLoc = nil;
    for (CLLocationManager *lm in gTrackedLocManagers) {
        CLLocation *loc = lm.location;
        if (!loc) continue;
        if (!bestLoc || [loc.timestamp timeIntervalSinceDate:bestLoc.timestamp] > 0) {
            bestLoc = loc;
        }
    }
    NSTimeInterval now = CACurrentMediaTime();
    if (bestLoc && fabs([bestLoc.timestamp timeIntervalSinceNow]) < 10.0) {
        double rawSpd = bestLoc.speed;
        NSInteger kmh = (rawSpd >= 0.0) ? (NSInteger)llround(rawSpd * 3.6) : 0;
        if (kmh < 0) kmh = 0;
        if (kmh != gHUDLastSpeed || (now - gHUDLastSpeedEmitTS) >= 4.0) {
            gHUDLastSpeed = kmh;
            gHUDLastSpeedEmitTS = now;
            CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
        }
    }

    // Channel 4b: Lightweight UI label scan (every 2nd tick ~1.8s)
    static int sScanCounter = 0;
    sScanCounter++;
    if ((sScanCounter % 2) == 0) {
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        NSInteger foundLimit = 0;
        int winScanned = 0;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.hidden || winScanned >= 2) continue;
                    winScanned++;
                    CPSScanVisibleTrafficLabels(w, 0, texts, &foundLimit);
                }
            }
        }
        if (foundLimit > 0 && foundLimit != gHUDLastLimit) {
            gHUDLastLimit = foundLimit;
            CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
        }
        if (texts.count > 0) {
            CPSParseAndEmitTrafficText([texts componentsJoinedByString:@" "], @"UI");
        }
    }
}

static void CPSSyncHUDCollectorTimer(void) {
    if (CPSIsHUDCollectorActiveNow()) {
        if (!gHUDTelemetryTimer) {
            gHUDTelemetryTimer = [NSTimer scheduledTimerWithTimeInterval:0.9 repeats:YES block:^(__unused NSTimer *t) {
                CPSPollHUDTelemetryTick();
            }];
        }
    } else {
        [gHUDTelemetryTimer invalidate];
        gHUDTelemetryTimer = nil;
    }
}

// Channel 2: Dynamic CarPlay.framework hooks (CPMapTemplate & CPNavigationSession — zero hard-link!)
typedef void (*CPSCPShowAlertIMP)(id, SEL, id, BOOL);
static CPSCPShowAlertIMP gOrigCPShowAlert = NULL;

static void CPSHookedCPShowAlert(id self, SEL _cmd, id alertObj, BOOL animated) {
    if (CPSIsHUDCollectorActiveNow() && alertObj) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        NSArray *titles = CPSSafeInvoke(alertObj, @"titleVariants");
        NSArray *subs = CPSSafeInvoke(alertObj, @"subtitleVariants");
        if ([titles isKindOfClass:[NSArray class]] && titles.count) [parts addObject:[titles.firstObject description]];
        if ([subs isKindOfClass:[NSArray class]] && subs.count) [parts addObject:[subs.firstObject description]];
        if (parts.count) {
            CPSParseAndEmitTrafficText([parts componentsJoinedByString:@" "], @"CPAlert");
        }
    }
    if (gOrigCPShowAlert) gOrigCPShowAlert(self, _cmd, alertObj, animated);
}

typedef void (*CPSCPSetManeuversIMP)(id, SEL, id);
static CPSCPSetManeuversIMP gOrigCPSetManeuvers = NULL;

static void CPSHookedCPSetManeuvers(id self, SEL _cmd, id maneuvers) {
    if (CPSIsHUDCollectorActiveNow() && [maneuvers isKindOfClass:[NSArray class]] && [(NSArray *)maneuvers count] > 0) {
        id m = [(NSArray *)maneuvers firstObject];
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        NSArray *inst = CPSSafeInvoke(m, @"instructionVariants");
        if ([inst isKindOfClass:[NSArray class]] && inst.count) [parts addObject:[inst.firstObject description]];
        id est = CPSSafeInvoke(m, @"initialTravelEstimates");
        id distObj = CPSSafeInvoke(est, @"distanceRemaining");
        if (distObj) [parts addObject:[distObj description]];
        if (parts.count) {
            CPSParseAndEmitTrafficText([parts componentsJoinedByString:@" "], @"CPManeuver");
        }
    }
    if (gOrigCPSetManeuvers) gOrigCPSetManeuvers(self, _cmd, maneuvers);
}

static void CPSInstallDynamicCarPlayHUDHooksIfNeeded(void) {
    if (!gIsHUDCandidate) return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class mapTplCls = objc_getClass("CPMapTemplate");
        if (mapTplCls) {
            Method m = class_getInstanceMethod(mapTplCls, NSSelectorFromString(@"showNavigationAlert:animated:"));
            if (m) {
                gOrigCPShowAlert = (CPSCPShowAlertIMP)method_setImplementation(m, (IMP)CPSHookedCPShowAlert);
            }
        }
        Class navSessCls = objc_getClass("CPNavigationSession");
        if (navSessCls) {
            Method m = class_getInstanceMethod(navSessCls, NSSelectorFromString(@"setUpcomingManeuvers:"));
            if (m) {
                gOrigCPSetManeuvers = (CPSCPSetManeuversIMP)method_setImplementation(m, (IMP)CPSHookedCPSetManeuvers);
            }
        }
    });
}

#pragma mark - @3x GPU FPS Cap & Deep Map Freeze

static void CPSApplyGPUViewPauseRecursive(UIView *v, BOOL paused) {
    if (!v) return;
    static Class sMTK = Nil, sGLK = Nil, sEAGL = Nil, sMetal = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMTK = NSClassFromString(@"MTKView");
        sGLK = NSClassFromString(@"GLKView");
        sEAGL = NSClassFromString(@"CAEAGLLayer");
        sMetal = NSClassFromString(@"CAMetalLayer");
    });
    BOOL isRender = (sMTK && [v isKindOfClass:sMTK]) ||
                    (sGLK && [v isKindOfClass:sGLK]) ||
                    (sEAGL && [v.layer isKindOfClass:sEAGL]) ||
                    (sMetal && [v.layer isKindOfClass:sMetal]);
    if (isRender) {
        if ([v respondsToSelector:@selector(setPaused:)]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(v, @selector(setPaused:), paused);
        }
        v.layer.speed = paused ? 0.0f : 1.0f;
    }
    for (UIView *sub in v.subviews) {
        CPSApplyGPUViewPauseRecursive(sub, paused);
    }
}

static void CPSApplyDisplayLinkAndFreezeState(void) {
    CPSEnsureClientTables();
    BOOL freezeNow = (gIsNavApp && gDeepFrozen);
    float targetFPS = gIsNavApp ? 24.0f : 30.0f;

    for (CADisplayLink *dl in gTrackedDisplayLinks) {
        if (!dl) continue;
        if (freezeNow) {
            dl.paused = YES;
        } else {
            dl.paused = NO;
            if (gIsHostedInCarPlay && gFPSCapEnabled) {
                if (@available(iOS 15.0, *)) {
                    dl.preferredFrameRateRange = CAFrameRateRangeMake(15.0f, targetFPS, targetFPS);
                } else {
                    dl.preferredFramesPerSecond = (NSInteger)targetFPS;
                }
            } else {
                if (@available(iOS 15.0, *)) {
                    dl.preferredFrameRateRange = CAFrameRateRangeMake(0.0f, 0.0f, 0.0f);
                } else {
                    dl.preferredFramesPerSecond = 0;
                }
            }
        }
    }

    if (gIsNavApp) {
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    CPSApplyGPUViewPauseRecursive(w, freezeNow);
                }
            }
        }
        if (freezeNow) {
            for (CLLocationManager *lm in gTrackedLocManagers) {
                if (!lm) continue;
                lm.pausesLocationUpdatesAutomatically = YES;
                @try { lm.allowsBackgroundLocationUpdates = NO; } @catch (__unused NSException *e) {}
                [lm stopUpdatingLocation];
            }
        }
    }
}

#pragma mark - Camera 360° / Reverse Camera Auto-Resume & Cinema Media Commands

static void CPSFlushFailedVideoLayersInLayer(CALayer *layer) {
    if (!layer) return;
    if ([layer isKindOfClass:[AVSampleBufferDisplayLayer class]]) {
        AVSampleBufferDisplayLayer *sbdl = (AVSampleBufferDisplayLayer *)layer;
        if (sbdl.status == AVQueuedSampleBufferRenderingStatusFailed) {
            [sbdl flush];
        }
    }
    for (CALayer *sub in [layer.sublayers copy]) {
        CPSFlushFailedVideoLayersInLayer(sub);
    }
}

static BOOL CPSIsMediaPlayingNow(void) {
    CPSEnsureClientTables();
    for (AVPlayer *p in gTrackedAVPlayers) {
        if (p && p.rate > 0.05f) return YES;
    }
    for (AVSampleBufferRenderSynchronizer *s in gTrackedRenderSyncs) {
        if (s && s.rate > 0.05f) return YES;
    }
    NSDictionary *np = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    NSNumber *rate = np ? np[MPNowPlayingInfoPropertyPlaybackRate] : nil;
    return ([rate isKindOfClass:[NSNumber class]] && rate.doubleValue > 0.05);
}

static void CPSInvokeRemoteCommand(MPRemoteCommand *cmd) {
    if (!cmd) return;
    Class evtCls = NSClassFromString(@"MPRemoteCommandEvent");
    SEL evtSel = NSSelectorFromString(@"eventWithCommand:mediaRemoteType:options:");
    SEL invSel = NSSelectorFromString(@"invokeCommandWithEvent:completion:");
    if (evtCls && [evtCls respondsToSelector:evtSel] && [cmd respondsToSelector:invSel]) {
        id evt = ((id (*)(id, SEL, id, unsigned int, id))objc_msgSend)(evtCls, evtSel, cmd, 0, nil);
        if (evt) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(cmd, invSel, evt, nil);
        }
    }
}

static void CPSHandleMediaCommand(NSString *action) {
    CPSEnsureClientTables();
    MPRemoteCommandCenter *rcc = [MPRemoteCommandCenter sharedCommandCenter];
    if ([action isEqualToString:@"playpause"]) {
        BOOL playing = CPSIsMediaPlayingNow();
        for (AVPlayer *p in gTrackedAVPlayers) {
            if (playing) [p pause]; else [p play];
        }
        CPSInvokeRemoteCommand(playing ? rcc.pauseCommand : rcc.playCommand);
    } else if ([action isEqualToString:@"prev"]) {
        CPSInvokeRemoteCommand(rcc.previousTrackCommand);
    } else if ([action isEqualToString:@"next"]) {
        CPSInvokeRemoteCommand(rcc.nextTrackCommand);
    } else if ([action isEqualToString:@"skip-15"] || [action isEqualToString:@"skip+15"]) {
        double delta = [action isEqualToString:@"skip-15"] ? -15.0 : 15.0;
        for (AVPlayer *p in gTrackedAVPlayers) {
            CMTime cur = p.currentTime;
            if (CMTIME_IS_NUMERIC(cur)) {
                double target = MAX(0.0, CMTimeGetSeconds(cur) + delta);
                [p seekToTime:CMTimeMakeWithSeconds(target, 600)];
            }
        }
    }
}

static void CPSHandleCameraReturnResume(void) {
    if (gIsNavApp || !gWirelessFixEnabled || !gArmedCameraResume) return;
    gArmedCameraResume = NO;
    if (!gWasPlayingBeforeCam || CPSIsMediaPlayingNow()) return;

    [[AVAudioSession sharedInstance] setActive:YES error:nil];
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]]) {
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                CPSFlushFailedVideoLayersInLayer(w.layer);
            }
        }
    }
    for (AVPlayer *p in gTrackedAVPlayers) {
        [p play];
    }
    CPSInvokeRemoteCommand([MPRemoteCommandCenter sharedCommandCenter].playCommand);
    CPSLog(@"CLIENT", @"Auto-resumed media playback after Reverse/360 camera return (%@)", gMyBundleID);
}

#pragma mark - On-Car Keyboard Client Responder Bridge

static NSTimeInterval gLastKBFocusTS = 0;
static NSUInteger gKBBlurGen = 0;

static void CPSQueryPrefsFromSpringBoard(void);
static void CPSStartClientUDPBridge(void);

static UIResponder *CPSResolveEditableResponder(id candidate) {
    if (![candidate isKindOfClass:[UIResponder class]]) return nil;
    if ([candidate isKindOfClass:[UISearchBar class]]) {
        UISearchBar *sb = (UISearchBar *)candidate;
        if ([sb respondsToSelector:@selector(searchTextField)] && sb.searchTextField) {
            return sb.searchTextField;
        }
    }
    if ([candidate isKindOfClass:[UITextField class]]) return (UIResponder *)candidate;
    if ([candidate isKindOfClass:[UITextView class]]) {
        return ((UITextView *)candidate).isEditable ? (UIResponder *)candidate : nil;
    }
    if ([candidate respondsToSelector:@selector(delegate)]) {
        id del = CPSSafeInvoke(candidate, @"delegate");
        if ([del isKindOfClass:[UITextField class]]) return (UIResponder *)del;
        if ([del isKindOfClass:[UITextView class]] && ((UITextView *)del).isEditable) return (UIResponder *)del;
        if ([del isKindOfClass:[UISearchBar class]]) {
            UISearchBar *sb = (UISearchBar *)del;
            if ([sb respondsToSelector:@selector(searchTextField)] && sb.searchTextField) return sb.searchTextField;
        }
    }
    if ([candidate isKindOfClass:[UIView class]]) {
        UIView *cur = ((UIView *)candidate).superview;
        for (int i = 0; cur && i < 6; i++, cur = cur.superview) {
            if ([cur isKindOfClass:[UITextField class]]) return cur;
            if ([cur isKindOfClass:[UITextView class]] && ((UITextView *)cur).isEditable) return cur;
            if ([cur isKindOfClass:[UISearchBar class]]) {
                UISearchBar *sb = (UISearchBar *)cur;
                if ([sb respondsToSelector:@selector(searchTextField)] && sb.searchTextField) return sb.searchTextField;
            }
        }
    }
    if ([candidate conformsToProtocol:@protocol(UIKeyInput)] || [candidate conformsToProtocol:@protocol(UITextInput)]) {
        return (UIResponder *)candidate;
    }
    return nil;
}

static UIResponder *CPSFindFirstResponderInView(UIView *v, NSInteger depth) {
    if (!v || v.hidden || v.alpha < 0.01 || depth > 14) return nil;
    if (v.isFirstResponder) {
        UIResponder *ed = CPSResolveEditableResponder(v);
        if (ed) return ed;
    }
    for (UIView *sub in v.subviews) {
        UIResponder *found = CPSFindFirstResponderInView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIResponder *CPSFindActiveEditableResponder(void) {
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden) continue;
            id fr = CPSSafeInvoke(w, @"firstResponder");
            if (fr) {
                UIResponder *ed = CPSResolveEditableResponder(fr);
                if (ed) return ed;
            }
            UIResponder *walked = CPSFindFirstResponderInView(w, 0);
            if (walked) return walked;
        }
    }
    return nil;
}

static NSString *CPSCurrentTextOfResponder(UIResponder *r) {
    if ([r isKindOfClass:[UITextField class]]) return ((UITextField *)r).text ?: @"";
    if ([r isKindOfClass:[UITextView class]]) return ((UITextView *)r).text ?: @"";
    if ([r respondsToSelector:@selector(text)]) {
        id t = CPSSafeInvoke(r, @"text");
        if ([t isKindOfClass:[NSString class]]) return (NSString *)t;
    }
    return @"";
}

static void CPSEmitKeyboardFocusForResponder(UIResponder *candidate) {
    if (!gMyBundleID.length) return;
    UIResponder *editable = CPSResolveEditableResponder(candidate) ?: CPSFindActiveEditableResponder();
    if (!editable) return;

    if (gClientListenPort <= 1024) {
        CPSStartClientUDPBridge();
    }
    if (gClientListenPort <= 1024) return;

    gFocusedKeyInput = editable;
    gLastKBFocusTS = CACurrentMediaTime();
    gKBBlurGen++;

    // Always send KB_FOCUS to SpringBoard; SpringBoard authoritatively checks whether this bundle is hosted
    // in CarPlay / Full-Screen Simulator AND whether On-Car Keyboard is enabled.
    NSString *txt = [CPSCurrentTextOfResponder(editable) stringByReplacingOccurrencesOfString:@"|" withString:@" "];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard,
                     [NSString stringWithFormat:@"KB_FOCUS|%@|%u|%@", gMyBundleID, gClientListenPort, txt]);
}

static void CPSScheduleKeyboardBlurIfIdle(void) {
    NSUInteger gen = ++gKBBlurGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.38 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gKBBlurGen != gen) return;
        if ((CACurrentMediaTime() - gLastKBFocusTS) < 0.35) return;
        UIResponder *stillActive = CPSFindActiveEditableResponder();
        if (stillActive) {
            gFocusedKeyInput = stillActive;
            return;
        }
        gFocusedKeyInput = nil;
        if (gMyBundleID.length) {
            CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"KB_BLUR|%@", gMyBundleID]);
        }
    });
}

static void CPSNotifyResponderChanged(UIResponder *r) {
    if ([r isKindOfClass:[UITextField class]]) {
        UITextField *tf = (UITextField *)r;
        [tf sendActionsForControlEvents:UIControlEventEditingChanged];
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:tf];
        UIView *cur = tf.superview;
        for (int i = 0; cur && i < 6; i++, cur = cur.superview) {
            if ([cur isKindOfClass:[UISearchBar class]]) {
                UISearchBar *sb = (UISearchBar *)cur;
                if ([sb.delegate respondsToSelector:@selector(searchBar:textDidChange:)]) {
                    [sb.delegate searchBar:sb textDidChange:(tf.text ?: @"")];
                }
                break;
            }
        }
    } else if ([r isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)r;
        if ([tv.delegate respondsToSelector:@selector(textViewDidChange:)]) {
            [tv.delegate textViewDidChange:tv];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:tv];
    }
    NSString *txt = [CPSCurrentTextOfResponder(r) stringByReplacingOccurrencesOfString:@"|" withString:@" "];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"KB_TEXT|%@|%@", gMyBundleID, txt]);
}

static void CPSApplyKeyboardCommand(NSString *cmd) {
    UIResponder *r = gFocusedKeyInput ?: CPSFindActiveEditableResponder();
    if (!r) return;
    gFocusedKeyInput = r;

    if ([cmd hasPrefix:@"KB_INS|"]) {
        NSString *ins = [cmd substringFromIndex:7];
        if ([r conformsToProtocol:@protocol(UIKeyInput)]) {
            [(id<UIKeyInput>)r insertText:ins];
        } else if ([r isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)r;
            tf.text = [(tf.text ?: @"") stringByAppendingString:ins];
        }
        CPSNotifyResponderChanged(r);
    } else if ([cmd isEqualToString:@"KB_BS"]) {
        if ([r conformsToProtocol:@protocol(UIKeyInput)]) {
            [(id<UIKeyInput>)r deleteBackward];
        } else if ([r isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)r;
            if (tf.text.length > 0) tf.text = [tf.text substringToIndex:tf.text.length - 1];
        }
        CPSNotifyResponderChanged(r);
    } else if ([cmd isEqualToString:@"KB_CLEAR"]) {
        if ([r isKindOfClass:[UITextField class]]) {
            ((UITextField *)r).text = @"";
        } else if ([r isKindOfClass:[UITextView class]]) {
            ((UITextView *)r).text = @"";
        } else if ([r conformsToProtocol:@protocol(UIKeyInput)]) {
            id<UIKeyInput> ki = (id<UIKeyInput>)r;
            for (int i = 0; i < 64 && ki.hasText; i++) [ki deleteBackward];
        }
        CPSNotifyResponderChanged(r);
    } else if ([cmd isEqualToString:@"KB_RET"]) {
        if ([r isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)r;
            if ([tf.delegate respondsToSelector:@selector(textFieldShouldReturn:)]) {
                [tf.delegate textFieldShouldReturn:tf];
            }
            [tf sendActionsForControlEvents:UIControlEventEditingDidEndOnExit];
            UIView *cur = tf.superview;
            for (int i = 0; cur && i < 6; i++, cur = cur.superview) {
                if ([cur isKindOfClass:[UISearchBar class]]) {
                    UISearchBar *sb = (UISearchBar *)cur;
                    if ([sb.delegate respondsToSelector:@selector(searchBarSearchButtonClicked:)]) {
                        [sb.delegate searchBarSearchButtonClicked:sb];
                    }
                    break;
                }
            }
        } else if ([r conformsToProtocol:@protocol(UIKeyInput)]) {
            [(id<UIKeyInput>)r insertText:@"\n"];
        }
        [r resignFirstResponder];
    }
}

#pragma mark - Optional YouTube iPad 2-Column Hook (OFF by default)

typedef BOOL (*CPSYTIsIPadIMP)(id, SEL);
static CPSYTIsIPadIMP gOrigYTIsIPad = NULL;

static BOOL CPSHookedYTIsIPad(id self, SEL _cmd) {
    if (gIsYouTube && gYTiPadActive && gIsHostedInCarPlay) return YES;
    return gOrigYTIsIPad ? gOrigYTIsIPad(self, _cmd) : NO;
}

static void CPSInstallYouTubeIPadHookIfNeeded(void) {
    if (!gIsYouTube) return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = objc_getClass("YTCommonUtils");
        if (cls) {
            Method m = class_getClassMethod(cls, NSSelectorFromString(@"isIPad"));
            if (m) {
                gOrigYTIsIPad = (CPSYTIsIPadIMP)method_setImplementation(m, (IMP)CPSHookedYTIsIPad);
            }
        }
    });
}

#pragma mark - Client UDP Listener & Sync

static void CPSStartClientUDPBridge(void) {
    if (gClientListenFD >= 0) return;
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    CPSSetSocketNonBlockingSafe(fd);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(0); // ephemeral port
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return;
    }

    socklen_t alen = sizeof(addr);
    if (getsockname(fd, (struct sockaddr *)&addr, &alen) == 0) {
        gClientListenPort = ntohs(addr.sin_port);
    }

    gClientListenFD = fd;
    gClientQueue = dispatch_queue_create("com.carplaysplit.client.udp", DISPATCH_QUEUE_SERIAL);
    gClientReadSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, gClientQueue);
    dispatch_source_set_event_handler(gClientReadSource, ^{
        char buf[1024];
        while (YES) {
            ssize_t n = recvfrom(gClientListenFD, buf, sizeof(buf) - 1, MSG_DONTWAIT, NULL, NULL);
            if (n <= 0) break;
            buf[n] = '\0';
            NSString *msg = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([msg hasPrefix:@"PREFS!|"]) {
                    for (NSString *part in [[msg substringFromIndex:7] componentsSeparatedByString:@"|"]) {
                        if ([part hasPrefix:@"enabled="]) gTweakEnabled = [[part substringFromIndex:8] boolValue];
                        else if ([part hasPrefix:@"hosted="]) gIsHostedInCarPlay = [[part substringFromIndex:7] boolValue];
                        else if ([part hasPrefix:@"freezeMap="]) gDeepFrozen = [[part substringFromIndex:10] boolValue];
                        else if ([part hasPrefix:@"audioMix="]) gAudioMixEnabled = [[part substringFromIndex:9] boolValue];
                        else if ([part hasPrefix:@"wirelessFix="]) gWirelessFixEnabled = [[part substringFromIndex:12] boolValue];
                        else if ([part hasPrefix:@"fpsCap="]) gFPSCapEnabled = [[part substringFromIndex:7] boolValue];
                        else if ([part hasPrefix:@"ytIPad="]) gYTiPadActive = [[part substringFromIndex:7] boolValue];
                        else if ([part hasPrefix:@"onCarKB="]) gOnCarKBEnabled = [[part substringFromIndex:8] boolValue];
                        else if ([part hasPrefix:@"hudOn="]) gHUDEnabled = [[part substringFromIndex:6] boolValue];
                        else if ([part hasPrefix:@"hudSrc="]) gHUDSource = (CPSHUDSource)[[part substringFromIndex:7] integerValue];
                        else if ([part hasPrefix:@"hudDbg="]) gHUDDebugLog = [[part substringFromIndex:7] boolValue];
                    }
                    CPSApplyDisplayLinkAndFreezeState();
                    CPSSyncHUDCollectorTimer();
                } else if ([msg hasPrefix:@"HUD_CFG|"]) {
                    NSArray<NSString *> *hp = [msg componentsSeparatedByString:@"|"];
                    if (hp.count >= 4) {
                        gHUDEnabled = [hp[1] boolValue];
                        gHUDSource = (CPSHUDSource)[hp[2] integerValue];
                        gHUDDebugLog = [hp[3] boolValue];
                        CPSSyncHUDCollectorTimer();
                    }
                } else if ([msg isEqualToString:@"CARPLAY_HOSTED|1"]) {
                    gIsHostedInCarPlay = YES;
                    gDeepFrozen = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"CARPLAY_HOSTED|0"]) {
                    gIsHostedInCarPlay = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"MAP_FREEZE|1"]) {
                    gDeepFrozen = YES;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"MAP_FREEZE|0"]) {
                    gDeepFrozen = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"FPS_CAP|1"]) {
                    gFPSCapEnabled = YES;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"FPS_CAP|0"]) {
                    gFPSCapEnabled = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                } else if ([msg isEqualToString:@"YT_IPAD|1"]) {
                    gYTiPadActive = YES;
                    CPSInstallYouTubeIPadHookIfNeeded();
                } else if ([msg isEqualToString:@"YT_IPAD|0"]) {
                    gYTiPadActive = NO;
                } else if ([msg isEqualToString:@"CAM_ARM_RESUME"]) {
                    gWasPlayingBeforeCam = CPSIsMediaPlayingNow();
                    gArmedCameraResume = YES;
                } else if ([msg isEqualToString:@"CAM_RESUME"]) {
                    CPSHandleCameraReturnResume();
                } else if ([msg hasPrefix:@"MEDIA_CMD|"]) {
                    CPSHandleMediaCommand([msg substringFromIndex:10]);
                } else if ([msg hasPrefix:@"KB_"]) {
                    CPSApplyKeyboardCommand(msg);
                }
            });
        }
    });
    dispatch_resume(gClientReadSource);

    // Query initial state from SpringBoard over the same socket so SpringBoard learns our port
    CPSQueryPrefsFromSpringBoard();
}

static void CPSQueryPrefsFromSpringBoard(void) {
    if (gClientListenFD < 0 || gClientListenPort <= 1024 || !gMyBundleID.length) return;
    struct sockaddr_in sbAddr;
    memset(&sbAddr, 0, sizeof(sbAddr));
    sbAddr.sin_family = AF_INET;
    sbAddr.sin_port = htons(kCPSUDPPortSpringBoard);
    sbAddr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    NSString *q = [NSString stringWithFormat:@"PREFS?|%@|%u", gMyBundleID, gClientListenPort];
    NSData *qd = [q dataUsingEncoding:NSUTF8StringEncoding];
    sendto(gClientListenFD, qd.bytes, qd.length, MSG_DONTWAIT, (const struct sockaddr *)&sbAddr, sizeof(sbAddr));
}

#pragma mark - Client Hooks

%group CLIENT_HOOKS

// 1. Smart Audio Mixing: ONLY Navigation apps get MixWithOthers + DuckOthers!
//    Media apps (YouTube, Spotify...) keep exclusive Playback so Steering-Wheel buttons work natively!
%hook AVAudioSession

- (BOOL)setCategory:(AVAudioSessionCategory)category
        withOptions:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError {
    if (gTweakEnabled && gAudioMixEnabled && gIsNavApp) {
        if ([category isEqualToString:AVAudioSessionCategorySoloAmbient]) {
            category = AVAudioSessionCategoryAmbient;
        }
        if ([category isEqualToString:AVAudioSessionCategoryPlayback] ||
            [category isEqualToString:AVAudioSessionCategoryAmbient] ||
            [category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
            options |= AVAudioSessionCategoryOptionMixWithOthers;
            if (![category isEqualToString:AVAudioSessionCategoryAmbient]) {
                options |= AVAudioSessionCategoryOptionDuckOthers;
            }
        }
    }
    return %orig(category, options, outError);
}

- (BOOL)setCategory:(AVAudioSessionCategory)category
               mode:(AVAudioSessionMode)mode
            options:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError {
    if (gTweakEnabled && gAudioMixEnabled && gIsNavApp) {
        if ([category isEqualToString:AVAudioSessionCategorySoloAmbient]) {
            category = AVAudioSessionCategoryAmbient;
        }
        if ([category isEqualToString:AVAudioSessionCategoryPlayback] ||
            [category isEqualToString:AVAudioSessionCategoryAmbient] ||
            [category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
            options |= AVAudioSessionCategoryOptionMixWithOthers;
            if (![category isEqualToString:AVAudioSessionCategoryAmbient]) {
                options |= AVAudioSessionCategoryOptionDuckOthers;
            }
        }
    }
    return %orig(category, mode, options, outError);
}

%end

// 2. Wireless CarPlay Video Fix: prevent black screen / "Connected to AirPlay" takeover
%hook UIScreen

- (BOOL)isCaptured {
    if (gTweakEnabled && gWirelessFixEnabled && gIsHostedInCarPlay) {
        return NO;
    }
    return %orig;
}

%end

%hook AVPlayer

- (instancetype)init {
    id obj = %orig;
    if (obj) {
        CPSEnsureClientTables();
        [gTrackedAVPlayers addObject:obj];
    }
    return obj;
}

- (void)setAllowsExternalPlayback:(BOOL)allows {
    if (gTweakEnabled && gWirelessFixEnabled && gIsHostedInCarPlay) {
        %orig(NO);
        return;
    }
    %orig;
}

- (void)play {
    CPSEnsureClientTables();
    [gTrackedAVPlayers addObject:self];
    if (gTweakEnabled && gWirelessFixEnabled && gIsHostedInCarPlay) {
        [self setAllowsExternalPlayback:NO];
    }
    if (CPSIsHUDCollectorActiveNow()) {
        AVAsset *asset = self.currentItem.asset;
        if ([asset isKindOfClass:[AVURLAsset class]]) {
            NSString *fname = ((AVURLAsset *)asset).URL.lastPathComponent;
            if (fname.length) {
                CPSParseAndEmitTrafficText(fname, @"AVPlayer");
            }
        }
    }
    %orig;
}

%end

%hook AVSampleBufferRenderSynchronizer

- (instancetype)init {
    id obj = %orig;
    if (obj) {
        CPSEnsureClientTables();
        [gTrackedRenderSyncs addObject:obj];
    }
    return obj;
}

%end

// 3. @3x Thermal & Battery Optimizer: 24 FPS Nav / 30 FPS Media cap + Deep Map Freeze
%hook CADisplayLink

+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel {
    CADisplayLink *dl = %orig;
    if (dl) {
        CPSEnsureClientTables();
        [gTrackedDisplayLinks addObject:dl];
        if (gIsNavApp && gDeepFrozen) {
            dl.paused = YES;
        } else if (gIsHostedInCarPlay && gFPSCapEnabled) {
            float fps = gIsNavApp ? 24.0f : 30.0f;
            if (@available(iOS 15.0, *)) {
                dl.preferredFrameRateRange = CAFrameRateRangeMake(15.0f, fps, fps);
            } else {
                dl.preferredFramesPerSecond = (NSInteger)fps;
            }
        }
    }
    return dl;
}

%end

%hook CLLocationManager

- (instancetype)init {
    id obj = %orig;
    if (obj) {
        CPSEnsureClientTables();
        [gTrackedLocManagers addObject:obj];
    }
    return obj;
}

- (void)startUpdatingLocation {
    CPSEnsureClientTables();
    [gTrackedLocManagers addObject:self];
    if (gIsNavApp && gDeepFrozen) {
        return;
    }
    %orig;
}

%end

// 4. Unlock interface orientations when hosted in CarPlaySplit
%hook UIApplication

- (UIInterfaceOrientationMask)supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    if (gTweakEnabled && gIsHostedInCarPlay) {
        return UIInterfaceOrientationMaskAllButUpsideDown;
    }
    return %orig;
}

%end

// 5. On-Car Touch Keyboard responder hooks
%hook UIResponder

- (BOOL)becomeFirstResponder {
    BOOL ok = %orig;
    UIResponder *editable = CPSResolveEditableResponder(self);
    if (!ok && editable && [self isKindOfClass:[UIView class]]) {
        UIWindow *win = ((UIView *)self).window;
        if (win && !win.isKeyWindow) {
            [win makeKeyWindow];
            ok = %orig;
        }
    }
    if (ok && editable) {
        CPSEmitKeyboardFocusForResponder(editable);
    }
    return ok;
}

- (BOOL)resignFirstResponder {
    BOOL wasTarget = (gFocusedKeyInput != nil && (self == gFocusedKeyInput || CPSResolveEditableResponder(self) == gFocusedKeyInput));
    BOOL ok = %orig;
    if (ok && wasTarget) {
        CPSScheduleKeyboardBlurIfIdle();
    }
    return ok;
}

%end

// 6. Traffic Alert HUD Audio & Notification Collectors (only active in Vietmap LIVE / GOFA / Waze!)
%hook AVSpeechSynthesizer

- (void)speakUtterance:(AVSpeechUtterance *)utterance {
    if (CPSIsHUDCollectorActiveNow() && utterance.speechString.length) {
        CPSParseAndEmitTrafficText(utterance.speechString, @"TTS");
    }
    %orig;
}

%end

%hook AVAudioPlayer

- (BOOL)play {
    if (CPSIsHUDCollectorActiveNow()) {
        NSString *fname = self.url.lastPathComponent;
        if (fname.length) {
            CPSParseAndEmitTrafficText(fname, @"AudioClip");
        }
    }
    return %orig;
}

%end

%hook UNUserNotificationCenter

- (void)addNotificationRequest:(UNNotificationRequest *)request withCompletionHandler:(id)completionHandler {
    if (CPSIsHUDCollectorActiveNow() && request.content) {
        NSString *t = request.content.title ?: @"";
        NSString *b = request.content.body ?: @"";
        NSString *joined = [[NSString stringWithFormat:@"%@ %@", t, b] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (joined.length) {
            CPSParseAndEmitTrafficText(joined, @"UNNotif");
        }
    }
    %orig;
}

%end

%end // CLIENT_HOOKS

%ctor {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    NSString *path = [[NSBundle mainBundle] bundlePath];
    if (!bid.length || !path.length) return;

    // Exclude system daemons, SpringBoard, CarPlayApp, Preferences, and our own CarPlaySplit app
    if ([bid isEqualToString:@"com.apple.springboard"] ||
        [bid isEqualToString:@"com.apple.CarPlayApp"] ||
        [bid isEqualToString:@"com.apple.Preferences"] ||
        [bid isEqualToString:@"com.carplaysplit.app"]) {
        return;
    }

    BOOL isUserApp = ([path containsString:@".app"] && ![bid hasPrefix:@"com.apple."]);
    BOOL isAllowedApple = ([bid isEqualToString:@"com.apple.Maps"] || [bid isEqualToString:@"com.apple.mobilesafari"]);
    if (!isUserApp && !isAllowedApple) return;

    gMyBundleID = [bid copy];
    gIsNavApp = CPSIsNavigationBundleID(bid);
    gIsHUDCandidate = CPSMatchesHUDSource(bid, CPSHUDSourceAuto);
    gIsYouTube = [bid isEqualToString:@"com.google.ios.youtube"];

    %init(CLIENT_HOOKS);
    if (gIsYouTube) {
        CPSInstallYouTubeIPadHookIfNeeded();
    }
    if (gIsHUDCandidate) {
        CPSInstallDynamicCarPlayHUDHooksIfNeeded();
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        CPSStartClientUDPBridge();
        CPSSyncHUDCollectorTimer();

        // Redundant UIKit observers catch custom search bars (YouTube, Google Maps, Vietmap, Safari WKWebView, Flutter)
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:UITextFieldTextDidBeginEditingNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            CPSEmitKeyboardFocusForResponder(n.object);
        }];
        [nc addObserverForName:UITextViewTextDidBeginEditingNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            CPSEmitKeyboardFocusForResponder(n.object);
        }];
        [nc addObserverForName:UIKeyboardWillShowNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            dispatch_async(dispatch_get_main_queue(), ^{
                CPSEmitKeyboardFocusForResponder(CPSFindActiveEditableResponder());
            });
        }];
        [nc addObserverForName:UITextFieldTextDidEndEditingNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            CPSScheduleKeyboardBlurIfIdle();
        }];
        [nc addObserverForName:UITextViewTextDidEndEditingNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            CPSScheduleKeyboardBlurIfIdle();
        }];

        static int sClientPrefsTok = 0, sCarPlayActiveTok = 0;
        notify_register_dispatch(kCPSDarwinPrefsChanged, &sClientPrefsTok, dispatch_get_main_queue(), ^(__unused int t) {
            CPSQueryPrefsFromSpringBoard();
        });
        notify_register_dispatch(kCPSDarwinCarPlayActive, &sCarPlayActiveTok, dispatch_get_main_queue(), ^(__unused int t) {
            CPSQueryPrefsFromSpringBoard();
        });

        if (gIsHUDCandidate) {
            CPSLog(@"HUD_CLIENT", @"Attached 4-channel HUD collector to %@ (port=%u)", gMyBundleID, gClientListenPort);
        }
    });
}
