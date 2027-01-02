#import "CPSCommon.h"
#import "CPSLogger.h"
#import "CPSVietMapParser.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreLocation/CoreLocation.h>
#import <QuartzCore/QuartzCore.h>
#import <UserNotifications/UserNotifications.h>
#import <mach-o/dyld.h>
#include <errno.h>

// Per-process runtime state synced over localhost UDP from SpringBoard
static NSString *gMyBundleID = nil;
static BOOL gIsNavApp = NO;
static BOOL gIsHUDCandidate = NO;
static BOOL gIsVietMapProcess = NO;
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

#pragma mark - Authoritative Traffic Alert HUD Collector (Vietmap LIVE MIT Flutter Protocol / GOFA / Waze)

static NSTimeInterval gHUDLastDebugLogTS = 0;
static NSTimeInterval gHUDLastFlutterSpeedTS = 0;
static NSTimeInterval gHUDLastVMCamEmitTS = 0;
static NSInteger gHUDLastVMCamDist = -1;
static NSString *gHUDLastVMCamCode = nil;
static BOOL gVMHadActiveCam = NO;
static BOOL gVMHadActiveNextSpeed = NO;
static NSMutableDictionary<NSString *, NSNumber *> *gHUDRateLimitMap = nil;

// Authoritative VietMap Live Flutter state (vml_main_channel + vietmap_car_method_channel)
static BOOL gVMChannelHandlerInstalled = NO;
static BOOL gVMMainChannelBound = NO;
static BOOL gVMCarChannelBound = NO;
static Ivar gFlutterChannelNameIvar = NULL;
static NSTimeInterval gVMLastAuthoritativeAlertTS = 0;
static NSTimeInterval gVMLastUpcomingUpdateTS = 0;
static NSArray<CPSVietMapAlertItem *> *gVMUpcomingAlerts = nil;
static NSArray<CPSVietMapAlertItem *> *gVMStickyAlerts = nil;
static NSString *gVMAdvanceLaneSpec = nil;
static NSTimeInterval gVMAdvanceLaneTS = 0;
static NSString *gVMOverlayLaneSpec = nil;
static NSString *gVMLastEmittedLaneSpec = nil;
static NSString *gVMLastEmittedSyncPacket = nil;
static NSTimeInterval gVMLastSyncEmitTS = 0;
static NSMutableSet<NSString *> *gVMLoggedUnknownDigests = nil;
static NSMutableSet<NSString *> *gVMUploadedIconKeys = nil;
static dispatch_queue_t gVMIconUploadQueue = nil;
static uint32_t gLastSpringBoardGen = 0;

static void CPSResetUploadedIconKeys(void) {
    if (!gVMUploadedIconKeys) return;
    @synchronized (gVMUploadedIconKeys) {
        [gVMUploadedIconKeys removeAllObjects];
    }
}

static BOOL CPSSendAllBytes(int fd, const uint8_t *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(fd, buf + sent, len - sent, 0);
        if (n <= 0) return NO;
        sent += (size_t)n;
    }
    return YES;
}

static BOOL CPSIsHUDCollectorActiveNow(void);

static void CPSUploadVietMapIconsIfNeeded(NSArray<CPSVietMapAlertItem *> *items) {
    if (!items.count || !CPSIsHUDCollectorActiveNow()) {
        for (CPSVietMapAlertItem *it in items) it.pngData = nil;
        return;
    }
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gVMUploadedIconKeys = [NSMutableSet set];
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        gVMIconUploadQueue = dispatch_queue_create("com.carplaysplit.vm.iconupload", attr);
    });

    for (CPSVietMapAlertItem *it in items) {
        NSString *key = it.iconKey;
        NSData *png = it.pngData;
        // Release raw PNG bytes from the alert item immediately so client holds 0 bytes persistently
        it.pngData = nil;

        if (key.length != 16 || png.length < 64 || png.length > 131072) continue;

        BOOL shouldSend = NO;
        @synchronized (gVMUploadedIconKeys) {
            if (![gVMUploadedIconKeys containsObject:key]) {
                if (gVMUploadedIconKeys.count >= 64) {
                    [gVMUploadedIconKeys removeAllObjects];
                }
                [gVMUploadedIconKeys addObject:key];
                shouldSend = YES;
            }
        }
        if (!shouldSend) continue;

        NSString *capturedKey = [key copy];
        NSData *capturedPNG = png;
        dispatch_async(gVMIconUploadQueue, ^{
            int fd = socket(AF_INET, SOCK_STREAM, 0);
            if (fd < 0) {
                @synchronized (gVMUploadedIconKeys) { [gVMUploadedIconKeys removeObject:capturedKey]; }
                return;
            }
            int one = 1;
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
            struct timeval tv;
            tv.tv_sec = 1;
            tv.tv_usec = 500000;
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

            struct sockaddr_in addr;
            memset(&addr, 0, sizeof(addr));
            addr.sin_family = AF_INET;
            addr.sin_port = htons(kCPSIconTCPPortSpringBoard);
            addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

            BOOL ok = NO;
            int errCode = 0;
            if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
                uint8_t hdr[20];
                const char *keyASCII = [capturedKey UTF8String];
                if (keyASCII && strlen(keyASCII) == 16) {
                    memcpy(hdr, keyASCII, 16);
                    uint32_t len = (uint32_t)capturedPNG.length;
                    hdr[16] = (uint8_t)((len >> 24) & 0xFF);
                    hdr[17] = (uint8_t)((len >> 16) & 0xFF);
                    hdr[18] = (uint8_t)((len >> 8) & 0xFF);
                    hdr[19] = (uint8_t)(len & 0xFF);
                    ok = CPSSendAllBytes(fd, hdr, sizeof(hdr)) &&
                         CPSSendAllBytes(fd, (const uint8_t *)capturedPNG.bytes, capturedPNG.length);
                    if (!ok) errCode = errno;
                }
            } else {
                errCode = errno;
            }
            close(fd);
            if (ok) {
                CPSLog(@"HUD_ICON", @"Uploaded VietMap PNG key=%@ (%luB) to 127.0.0.1:%d",
                       capturedKey, (unsigned long)capturedPNG.length, kCPSIconTCPPortSpringBoard);
            } else {
                @synchronized (gVMUploadedIconKeys) { [gVMUploadedIconKeys removeObject:capturedKey]; }
                static NSTimeInterval sLastErrLogTS = 0;
                NSTimeInterval nowTS = CACurrentMediaTime();
                if ((nowTS - sLastErrLogTS) >= 8.0) {
                    sLastErrLogTS = nowTS;
                    CPSLog(@"HUD_ICON", @"Failed uploading VietMap PNG key=%@ (%luB) to 127.0.0.1:%d errno=%d",
                           capturedKey, (unsigned long)capturedPNG.length, kCPSIconTCPPortSpringBoard, errCode);
                }
            }
        });
    }
}

static BOOL CPSIsHUDCollectorActiveNow(void) {
    return (gTweakEnabled && gHUDEnabled && gIsHUDCandidate && CPSMatchesHUDSource(gMyBundleID, gHUDSource));
}

static BOOL CPSHUDAllowEventKey(NSString *key, NSTimeInterval cooldown) {
    if (!key.length) return NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gHUDRateLimitMap = [NSMutableDictionary dictionary];
    });
    NSTimeInterval now = CACurrentMediaTime();
    @synchronized (gHUDRateLimitMap) {
        NSNumber *prev = gHUDRateLimitMap[key];
        if (prev && (now - prev.doubleValue) < cooldown) {
            return NO;
        }
        if (gHUDRateLimitMap.count > 96) {
            [gHUDRateLimitMap removeAllObjects];
        }
        gHUDRateLimitMap[key] = @(now);
        return YES;
    }
}

static void CPSHUDDebugLogThrottled(NSString *channel, NSString *tag, NSString *summary) {
    if (!gHUDDebugLog || !summary.length) return;
    NSString *key = [NSString stringWithFormat:@"DBG|%@|%@", channel ?: @"?", tag ?: @"?"];
    if (!CPSHUDAllowEventKey(key, 2.0)) return;
    NSTimeInterval now = CACurrentMediaTime();
    if ((now - gHUDLastDebugLogTS) < 0.30) return;
    gHUDLastDebugLogTS = now;
    NSString *cut = (summary.length > 260) ? [[summary substringToIndex:260] stringByAppendingString:@"…"] : summary;
    CPSLog(@"HUD_RAW", @"[%@][%@] %@", gMyBundleID, channel ?: @"?", cut);
}

static void CPSEmitHUDPacket(NSInteger speedKmh, NSInteger speedLimit, NSString *alertCode, NSInteger distM, NSString *alertTitle, NSInteger badgeValue) {
    if (!CPSIsHUDCollectorActiveNow() || !gMyBundleID.length) return;
    NSString *cleanCode = [alertCode ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@"_"];
    NSString *cleanTitle = [alertTitle ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@" "];
    NSString *pkt = [NSString stringWithFormat:@"HUD_DATA|%@|%ld|%ld|%@|%ld|%@|%ld",
                     gMyBundleID, (long)speedKmh, (long)speedLimit, cleanCode, (long)distM, cleanTitle, (long)badgeValue];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
}

static void CPSEmitHUDClear(NSString *alertCode) {
    if (!CPSIsHUDCollectorActiveNow() || !gMyBundleID.length || !alertCode.length) return;
    NSString *clean = [alertCode stringByReplacingOccurrencesOfString:@"|" withString:@"_"];
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"HUD_CLEAR|%@|%@", gMyBundleID, clean]);
}

static void CPSEmitHUDLaneSpec(NSString *laneSpec) {
    if (!CPSIsHUDCollectorActiveNow() || !gMyBundleID.length) return;
    NSString *clean = [laneSpec ?: @"" stringByReplacingOccurrencesOfString:@"|" withString:@""];
    if ([clean isEqualToString:(gVMLastEmittedLaneSpec ?: @"")]) {
        if (!clean.length) return;
        if (!CPSHUDAllowEventKey([@"LANE|" stringByAppendingString:clean], 2.5)) return;
    }
    gVMLastEmittedLaneSpec = clean;
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"HUD_LANE|%@|%@", gMyBundleID, clean]);
}

static void CPSPublishVietMapHUDSnapshot(BOOL force) {
    if (!CPSIsHUDCollectorActiveNow() || !gMyBundleID.length) return;
    NSTimeInterval now = CACurrentMediaTime();

    if (gVMUpcomingAlerts.count > 0 && gVMLastUpcomingUpdateTS > 0 && (now - gVMLastUpcomingUpdateTS) > 10.0) {
        gVMUpcomingAlerts = nil;
    }

    NSString *alertsSpec = CPSVietMapSerializeSyncAlerts(gVMUpcomingAlerts, gVMStickyAlerts, gHUDLastLimit);
    NSString *pkt = [NSString stringWithFormat:@"HUD_SYNC|%@|%ld|%ld|%@",
                     gMyBundleID, (long)gHUDLastSpeed, (long)gHUDLastLimit, alertsSpec ?: @""];
    if (force || ![pkt isEqualToString:(gVMLastEmittedSyncPacket ?: @"")] || (now - gVMLastSyncEmitTS) >= 2.5) {
        gVMLastEmittedSyncPacket = pkt;
        gVMLastSyncEmitTS = now;
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
    }

    // Advance junction lanes take priority for 6.0s, then fall back to stretch overlay lanes (or clear)
    NSString *effectiveLanes = @"";
    if (gVMAdvanceLaneSpec.length && (now - gVMAdvanceLaneTS) <= 6.0) {
        effectiveLanes = gVMAdvanceLaneSpec;
    } else {
        if (gVMAdvanceLaneSpec.length && (now - gVMAdvanceLaneTS) > 6.0) {
            gVMAdvanceLaneSpec = nil;
        }
        if (gVMOverlayLaneSpec.length) {
            effectiveLanes = gVMOverlayLaneSpec;
        }
    }
    if (effectiveLanes.length || gVMLastEmittedLaneSpec.length) {
        CPSEmitHUDLaneSpec(effectiveLanes);
    }
}

static void CPSLogUnknownVietMapDigests(NSArray<NSString *> *digests, NSString *method) {
    if (!digests.count) return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gVMLoggedUnknownDigests = [NSMutableSet set];
    });
    @synchronized (gVMLoggedUnknownDigests) {
        for (NSString *d in digests) {
            if (![gVMLoggedUnknownDigests containsObject:d] && gVMLoggedUnknownDigests.count < 32) {
                [gVMLoggedUnknownDigests addObject:d];
                CPSLog(@"HUD_VM", @"Unknown VietMap alert PNG [%@]: sha256=%@", method ?: @"?", d);
            }
        }
    }
}

static NSInteger CPSNormalizeQCVNSpeedLimit(NSInteger val) {
    switch (val) {
        case 20: case 30: case 40: case 50: case 60:
        case 70: case 80: case 90: case 100: case 110: case 120:
            return val;
        default:
            return 0;
    }
}

static NSInteger CPSExtractQCVNSpeedLimitFromText(NSString *text) {
    if (!text.length) return 0;
    NSString *low = text.lowercaseString;
    BOOL hasLimitHint = ([low containsString:@"tốc độ"] || [low containsString:@"toc do"] ||
                         [low containsString:@"toc_do"] || [low containsString:@"giới hạn"] ||
                         [low containsString:@"gioi han"] || [low containsString:@"gioi_han"] ||
                         [low containsString:@"tối đa"] || [low containsString:@"toi da"] ||
                         [low containsString:@"speed_limit"] || [low containsString:@"speedlimit"] ||
                         [low containsString:@"max_speed"] || [low containsString:@"maxspeed"] ||
                         [low containsString:@"km/h"] || [low containsString:@"next_speed"]);
    if (!hasLimitHint) return 0;

    static NSRegularExpression *sNumRe = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sNumRe = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9])(20|30|40|50|60|70|80|90|100|110|120)(?:[^0-9]|$)" options:0 error:nil];
    });
    NSTextCheckingResult *m = [sNumRe firstMatchInString:low options:0 range:NSMakeRange(0, low.length)];
    if (m && m.numberOfRanges >= 2) {
        return CPSNormalizeQCVNSpeedLimit([[low substringWithRange:[m rangeAtIndex:1]] integerValue]);
    }
    return 0;
}

static NSInteger CPSExtractDistanceMetersFromText(NSString *text) {
    if (!text.length) return 0;
    NSString *low = text.lowercaseString;
    static NSRegularExpression *sDistRe = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sDistRe = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9a-z])([0-9]+(?:[\\.,][0-9]+)?)\\s*(km|m|mét|met)(?:[^a-z0-9]|$)" options:0 error:nil];
    });
    NSTextCheckingResult *m = [sDistRe firstMatchInString:low options:0 range:NSMakeRange(0, low.length)];
    if (m && m.numberOfRanges >= 3) {
        NSString *numStr = [[low substringWithRange:[m rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"," withString:@"."];
        double val = [numStr doubleValue];
        NSString *unit = [low substringWithRange:[m rangeAtIndex:2]];
        NSInteger meters = [unit isEqualToString:@"km"] ? (NSInteger)llround(val * 1000.0) : (NSInteger)llround(val);
        if (meters >= 10 && meters <= 3000) return meters;
    }
    return 0;
}

// Strict QCVN traffic warning classifier (ONLY called on real voice/TTS/CarPlay-alert/explicit sign payloads!)
static BOOL CPSClassifyTrafficText(NSString *rawText,
                                   NSInteger fallbackDist,
                                   NSString **outCode,
                                   NSString **outTitle,
                                   NSInteger *outParsedLimit,
                                   NSInteger *outDist,
                                   NSInteger *outBadge) {
    if (!rawText.length || rawText.length > 260) return NO;
    NSString *low = rawText.lowercaseString;
    NSInteger parsedLimit = CPSExtractQCVNSpeedLimitFromText(rawText);
    NSInteger parsedDist = CPSExtractDistanceMetersFromText(rawText);
    if (parsedDist <= 0 && fallbackDist >= 10 && fallbackDist <= 3000) {
        parsedDist = fallbackDist;
    }

    NSString *alertCode = nil;
    NSString *alertTitle = nil;
    NSInteger badgeValue = 0;

    // 15 specific QCVN sign categories (NO loose catch-all "chú ý"/"cảnh báo"/"cam do"/"no_" false positives!)
    if ([low containsString:@"đèn đỏ"] || [low containsString:@"den_do"] ||
        [low containsString:@"redlight"] || [low containsString:@"red_light"] ||
        [low containsString:@"vượt đèn"] || [low containsString:@"vuot_den"] ||
        [low containsString:@"làn khẩn cấp"] || [low containsString:@"lan_khan_cap"] ||
        [low containsString:@"emergency_lane"] || [low containsString:@"emergencylane"] ||
        [low containsString:@"cam_den_do"] || [low containsString:@"camera_red"]) {
        alertCode = @"emergency_camera";
        alertTitle = @"Cam đèn đỏ / Làn khẩn cấp";
    } else if ([low containsString:@"camera phạt nguội"] || [low containsString:@"camera giao thông"] ||
               [low containsString:@"camera tốc độ"] || [low containsString:@"bắn tốc độ"] ||
               [low containsString:@"ban_toc_do"] || [low containsString:@"phạt nguội"] ||
               [low containsString:@"phat_nguoi"] || [low containsString:@"speedcam"] ||
               [low containsString:@"speed_cam"] || [low containsString:@"kiểm soát tốc độ"] ||
               [low containsString:@"kiem_soat_toc_do"] || [low containsString:@"cam_gt"] ||
               [low containsString:@"traffic_cam"] || [low containsString:@"cam_toc_do"] ||
               [low containsString:@"cam_phat_nguoi"] || [low containsString:@"radar_cam"]) {
        alertCode = @"cam_speed";
        alertTitle = @"Camera tốc độ";
    } else if ([low containsString:@"hết khu dân cư"] || [low containsString:@"het_khu_dan_cu"] ||
               [low containsString:@"ra khỏi khu dân cư"] || [low containsString:@"ra_khoi_khu_dan_cu"] ||
               [low containsString:@"hết khu vực đông dân cư"] || [low containsString:@"end_residential"] ||
               [low containsString:@"out_residential"] || [low containsString:@"exit_urban"] || [low containsString:@"urban_out"]) {
        alertCode = @"urban_area_out";
        alertTitle = @"Hết khu dân cư";
    } else if ([low containsString:@"vào khu dân cư"] || [low containsString:@"khu vực đông dân cư"] ||
               [low containsString:@"khu dân cư"] || [low containsString:@"khu_dan_cu"] ||
               [low containsString:@"đông dân cư"] || [low containsString:@"dong_dan_cu"] ||
               [low containsString:@"enter_residential"] || [low containsString:@"urban_area"] || [low containsString:@"enter_urban"]) {
        alertCode = @"urban_area";
        alertTitle = @"Khu dân cư";
    } else if ([low containsString:@"cấm vượt"] || [low containsString:@"cam_vuot"] ||
               [low containsString:@"no_overtak"] || [low containsString:@"noovertak"]) {
        alertCode = @"no_overtaking";
        alertTitle = @"Cấm vượt";
    } else if ([low containsString:@"cấm dừng đỗ"] || [low containsString:@"cam_dung_do"] ||
               [low containsString:@"cấm dừng và đỗ"] || [low containsString:@"cấm dừng xe"] ||
               [low containsString:@"no_stop_park"] || [low containsString:@"no_stopping"]) {
        alertCode = @"no_stop_park";
        alertTitle = @"Cấm dừng đỗ";
    } else if ([low containsString:@"cấm đỗ xe"] || [low containsString:@"cấm đỗ"] ||
               [low containsString:@"cam_do_xe"] || [low containsString:@"no_parking"]) {
        alertCode = @"no_parking";
        alertTitle = @"Cấm đỗ";
    } else if ([low containsString:@"cấm rẽ trái"] || [low containsString:@"cam_re_trai"] ||
               [low containsString:@"no_left_turn"]) {
        alertCode = @"no_left_turn";
        alertTitle = @"Cấm rẽ trái";
    } else if ([low containsString:@"cấm rẽ phải"] || [low containsString:@"cam_re_phai"] ||
               [low containsString:@"no_right_turn"]) {
        alertCode = @"no_right_turn";
        alertTitle = @"Cấm rẽ phải";
    } else if ([low containsString:@"cấm quay đầu"] || [low containsString:@"cam_quay_dau"] ||
               [low containsString:@"no_uturn"] || [low containsString:@"no_u_turn"]) {
        alertCode = @"no_uturn";
        alertTitle = @"Cấm quay đầu";
    } else if ([low containsString:@"cấm đi thẳng"] || [low containsString:@"cam_di_thang"] ||
               [low containsString:@"no_straight"]) {
        alertCode = @"no_straight";
        alertTitle = @"Cấm đi thẳng";
    } else if ([low containsString:@"đường sắt"] || [low containsString:@"duong_sat"] ||
               [low containsString:@"tàu hỏa"] || [low containsString:@"railway_crossing"] ||
               [low containsString:@"railroad_crossing"]) {
        alertCode = @"railway";
        alertTitle = @"Đường sắt";
    } else if ([low containsString:@"đường hầm"] || [low containsString:@"duong_ham"] ||
               [low containsString:@"hầm chui"] || [low containsString:@"qua hầm"] ||
               [low containsString:@"vào hầm"] || [low containsString:@"sign_tunnel"] || [low containsString:@"warn_tunnel"]) {
        alertCode = @"tunnel";
        alertTitle = @"Hầm";
    } else if ([low containsString:@"trạm thu phí"] || [low containsString:@"tram_thu_phi"] ||
               [low containsString:@"thu phí"] || [low containsString:@"toll_station"] || [low containsString:@"toll_booth"]) {
        alertCode = @"toll_station";
        alertTitle = @"Trạm thu phí";
    } else if ([low containsString:@"trạm dừng nghỉ"] || [low containsString:@"trạm xăng"] ||
               [low containsString:@"trạm sạc"] || [low containsString:@"rest_area"] || [low containsString:@"gas_station"]) {
        alertCode = @"roadside_poi";
        alertTitle = @"Tiện ích ven đường";
    } else if (parsedLimit > 0 && parsedLimit != gHUDLastLimit &&
               ([low containsString:@"tiếp theo"] || [low containsString:@"tiep_theo"] ||
                [low containsString:@"phía trước"] || [low containsString:@"sắp đến"] ||
                [low containsString:@"chuẩn bị"] || [low containsString:@"next_speed"] ||
                [low containsString:@"nextspeed"] || [low containsString:@"upcoming_speed"])) {
        alertCode = @"next_speed";
        alertTitle = [NSString stringWithFormat:@"%ld", (long)parsedLimit];
        badgeValue = parsedLimit;
    }

    if (outCode) *outCode = alertCode;
    if (outTitle) *outTitle = alertTitle;
    if (outParsedLimit) *outParsedLimit = parsedLimit;
    if (outDist) *outDist = parsedDist;
    if (outBadge) *outBadge = badgeValue;
    return (parsedLimit > 0 || alertCode.length > 0);
}

static void CPSParseAndEmitTrafficText(NSString *rawText, NSString *channel) {
    if (!rawText.length || !CPSIsHUDCollectorActiveNow()) return;
    // Never allow loose TTS / Audio / Notification text scraping to inject phantom signs over VietMap Live's authoritative Flutter feed
    if (gIsVietMapProcess && (gVMMainChannelBound || gVMCarChannelBound || gVMLastAuthoritativeAlertTS > 0)) {
        return;
    }
    CPSHUDDebugLogThrottled(channel, @"TXT", rawText);

    NSString *alertCode = nil, *alertTitle = nil;
    NSInteger parsedLimit = 0, parsedDist = 0, badgeValue = 0;
    if (!CPSClassifyTrafficText(rawText, 0, &alertCode, &alertTitle, &parsedLimit, &parsedDist, &badgeValue)) {
        return;
    }

    if (parsedLimit > 0 && ![alertCode isEqualToString:@"next_speed"]) {
        gHUDLastLimit = parsedLimit;
    }

    NSString *sig = [NSString stringWithFormat:@"%ld|%@|%ld|%ld", (long)parsedLimit, alertCode ?: @"", (long)parsedDist, (long)badgeValue];
    NSTimeInterval now = CACurrentMediaTime();
    if (![sig isEqualToString:gHUDLastAlertSig] || (now - gHUDLastAlertEmitTS) >= 1.8) {
        gHUDLastAlertSig = sig;
        gHUDLastAlertEmitTS = now;
        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, alertCode ?: @"", parsedDist, alertTitle ?: @"", badgeValue);
    }
}

static NSString *CPSBuildLaneSpecFromArray(NSArray *lanesArr) {
    if (![lanesArr isKindOfClass:[NSArray class]] || lanesArr.count == 0) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (id item in lanesArr) {
        if (parts.count >= 5) break;
        NSMutableString *dirs = [NSMutableString string];
        BOOL active = YES;
        if ([item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *ld = (NSDictionary *)item;
            id actObj = ld[@"active"] ?: ld[@"isActive"] ?: ld[@"valid"] ?: ld[@"isValid"] ?: ld[@"recommended"];
            if ([actObj respondsToSelector:@selector(boolValue)]) active = [actObj boolValue];
            NSString *rawDirs = [[ld[@"directions"] ?: ld[@"indications"] ?: ld[@"arrows"] ?: ld[@"direction"] ?: ld[@"type"] ?: @"" description] lowercaseString];
            if ([rawDirs containsString:@"left"] || [rawDirs containsString:@"trai"]) [dirs appendString:@"L"];
            if ([rawDirs containsString:@"straight"] || [rawDirs containsString:@"thang"] || [rawDirs containsString:@"ahead"]) [dirs appendString:@"S"];
            if ([rawDirs containsString:@"right"] || [rawDirs containsString:@"phai"]) [dirs appendString:@"R"];
            if ([rawDirs containsString:@"uturn"] || [rawDirs containsString:@"u_turn"] || [rawDirs containsString:@"quay"]) [dirs appendString:@"U"];
        } else if ([item isKindOfClass:[NSString class]]) {
            NSString *raw = [(NSString *)item lowercaseString];
            if ([raw containsString:@"left"]) [dirs appendString:@"L"];
            if ([raw containsString:@"straight"] || [raw containsString:@"ahead"]) [dirs appendString:@"S"];
            if ([raw containsString:@"right"]) [dirs appendString:@"R"];
            if ([raw containsString:@"uturn"]) [dirs appendString:@"U"];
        }
        if (dirs.length) {
            [parts addObject:[NSString stringWithFormat:@"%@:%d", dirs, active ? 1 : 0]];
        }
    }
    return parts.count ? [parts componentsJoinedByString:@","] : nil;
}

static BOOL CPSIsBlacklistedOverlayKey(NSString *kl) {
    return ([kl containsString:@"address"] || [kl containsString:@"roadcolor"] || [kl containsString:@"roadname"] ||
            [kl containsString:@"street"] || [kl containsString:@"ward"] || [kl containsString:@"district"] ||
            [kl containsString:@"province"] || [kl containsString:@"city"] || [kl containsString:@"poi"] ||
            [kl containsString:@"marker"] || [kl containsString:@"search"] || [kl containsString:@"sql"] ||
            [kl containsString:@"argument"] || [kl containsString:@"cache"] || [kl containsString:@"url"] ||
            [kl containsString:@"token"] || [kl containsString:@"uuid"] || [kl containsString:@"color"] ||
            [kl containsString:@"thermal"] || [kl containsString:@"battery"] || [kl containsString:@"route"]);
}

static void CPSInspectStructuredHUDObject(id obj, NSString *channel, NSInteger depth) {
    if (!obj || depth > 4 || !CPSIsHUDCollectorActiveNow()) return;

    if ([obj isKindOfClass:[NSString class]]) {
        NSString *str = [(NSString *)obj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (str.length < 2) return;
        if (([str hasPrefix:@"{"] && [str hasSuffix:@"}"]) || ([str hasPrefix:@"["] && [str hasSuffix:@"]"])) {
            NSData *jd = [str dataUsingEncoding:NSUTF8StringEncoding];
            if (jd) {
                id parsed = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil];
                if (parsed) {
                    CPSInspectStructuredHUDObject(parsed, channel, depth + 1);
                    return;
                }
            }
        }
        return; // Do NOT feed raw arbitrary strings from structured objects to text classifier
    }

    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        NSUInteger lim = MIN(arr.count, (NSUInteger)16);
        for (NSUInteger i = 0; i < lim; i++) {
            CPSInspectStructuredHUDObject(arr[i], channel, depth + 1);
        }
        return;
    }

    if (![obj isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *dict = (NSDictionary *)obj;
    if (dict.count == 0 || dict.count > 64) return;

    NSInteger foundSpeed = -1;
    NSInteger foundLimit = 0;
    NSInteger foundNextLimit = 0;
    NSInteger foundDist = 0;
    NSMutableArray<NSString *> *textFragments = [NSMutableArray array];
    NSMutableArray *nestedObjects = [NSMutableArray array];
    NSString *foundLaneSpec = nil;

    for (id rawKey in dict) {
        if (![rawKey isKindOfClass:[NSString class]]) continue;
        NSString *k = (NSString *)rawKey;
        NSString *kl = k.lowercaseString;
        if (CPSIsBlacklistedOverlayKey(kl)) continue;
        id val = dict[k];
        if (!val || val == [NSNull null]) continue;

        if ([val isKindOfClass:[NSDictionary class]]) {
            [nestedObjects addObject:val];
            continue;
        }
        if ([val isKindOfClass:[NSArray class]]) {
            if ([kl containsString:@"lane"] && !foundLaneSpec) {
                foundLaneSpec = CPSBuildLaneSpecFromArray((NSArray *)val);
            } else if ([kl containsString:@"sign"] || [kl containsString:@"warn"] || [kl containsString:@"alert"] ||
                       [kl containsString:@"traffic"] || [kl containsString:@"camera"] || [kl containsString:@"speed"]) {
                [nestedObjects addObject:val];
            }
            continue;
        }

        BOOL isNum = [val isKindOfClass:[NSNumber class]];
        NSString *strVal = [val isKindOfClass:[NSString class]]
            ? [(NSString *)val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            : nil;

        if (strVal.length >= 2 && (([strVal hasPrefix:@"{"] && [strVal hasSuffix:@"}"]) ||
                                   ([strVal hasPrefix:@"["] && [strVal hasSuffix:@"]"]))) {
            [nestedObjects addObject:strVal];
            continue;
        }

        NSInteger intVal = 0;
        BOOL hasInt = NO;
        if (isNum) {
            intVal = (NSInteger)llround([val doubleValue]);
            hasInt = YES;
        } else if (strVal.length > 0 && strVal.length <= 10) {
            NSCharacterSet *nonDig = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789.,"] invertedSet];
            if ([strVal rangeOfCharacterFromSet:nonDig].location == NSNotFound) {
                intVal = (NSInteger)llround([[strVal stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]);
                hasInt = YES;
            }
        }

        if (([kl containsString:@"next"] || [kl containsString:@"upcoming"] || [kl containsString:@"ahead"]) &&
            ([kl containsString:@"speed"] || [kl containsString:@"limit"] || [kl containsString:@"max"])) {
            NSInteger norm = hasInt ? CPSNormalizeQCVNSpeedLimit(intVal) : CPSExtractQCVNSpeedLimitFromText(strVal);
            if (norm > 0 && norm != gHUDLastLimit) foundNextLimit = norm;
        } else if ([kl containsString:@"speedlimit"] || [kl containsString:@"speed_limit"] ||
                   [kl containsString:@"maxspeed"] || [kl containsString:@"max_speed"] ||
                   [kl containsString:@"roadspeed"] || [kl containsString:@"road_speed"] ||
                   [kl containsString:@"tocdo_gioihan"] || [kl containsString:@"speedsign"]) {
            NSInteger norm = hasInt ? CPSNormalizeQCVNSpeedLimit(intVal) : CPSExtractQCVNSpeedLimitFromText(strVal);
            if (norm > 0) foundLimit = norm;
        } else if (([kl isEqualToString:@"currentspeed"] || [kl isEqualToString:@"current_speed"] ||
                    [kl containsString:@"speedkmh"] || [kl containsString:@"speed_kmh"] || [kl containsString:@"gpsspeed"]) &&
                   ![kl containsString:@"cam"] && ![kl containsString:@"limit"] && hasInt) {
            if (intVal >= 0 && intVal <= 260) foundSpeed = intVal;
        } else if ([kl containsString:@"warndist"] || [kl containsString:@"alertdist"] ||
                   [kl containsString:@"signdist"] || [kl containsString:@"cameradist"]) {
            if (hasInt && intVal >= 10 && intVal <= 3000) {
                foundDist = intVal;
            }
        } else if (strVal.length >= 3 && strVal.length <= 160) {
            // ONLY inspect dedicated traffic warning/sign/alert/voice fields (NEVER generic name/title/text/label/icon!)
            if ([kl containsString:@"alert"] || [kl containsString:@"warn"] || [kl containsString:@"trafficsign"] ||
                [kl containsString:@"signcode"] || [kl containsString:@"signtype"] || [kl containsString:@"signname"] ||
                [kl containsString:@"voice"] || [kl containsString:@"speech"] || [kl containsString:@"tts"]) {
                [textFragments addObject:strVal];
            }
        }
    }

    if (foundSpeed >= 0 && foundSpeed != gHUDLastSpeed) {
        gHUDLastSpeed = foundSpeed;
        gHUDLastSpeedEmitTS = CACurrentMediaTime();
        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
    }
    if (foundLimit > 0 && foundLimit != gHUDLastLimit) {
        gHUDLastLimit = foundLimit;
        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
    }
    if (foundNextLimit > 0 && foundNextLimit != gHUDLastLimit) {
        NSString *nsTitle = [NSString stringWithFormat:@"%ld", (long)foundNextLimit];
        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"next_speed", foundDist, nsTitle, foundNextLimit);
    }
    if (foundLaneSpec.length) {
        CPSEmitHUDLaneSpec(foundLaneSpec);
    }
    if (textFragments.count > 0) {
        NSString *joined = [textFragments componentsJoinedByString:@" "];
        NSString *code = nil, *title = nil;
        NSInteger pLim = 0, pDist = 0, badge = 0;
        if (CPSClassifyTrafficText(joined, foundDist, &code, &title, &pLim, &pDist, &badge)) {
            if (pLim > 0 && ![code isEqualToString:@"next_speed"]) gHUDLastLimit = pLim;
            NSString *sig = [NSString stringWithFormat:@"%ld|%@|%ld|%ld", (long)gHUDLastLimit, code ?: @"", (long)pDist, (long)badge];
            if (CPSHUDAllowEventKey([@"EMIT|" stringByAppendingString:sig], 1.6)) {
                CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, code ?: @"", pDist, title ?: @"", badge);
            }
        }
    }

    for (id nested in nestedObjects) {
        CPSInspectStructuredHUDObject(nested, channel, depth + 1);
    }
}

// Authoritative Vietmap LIVE sendCameraInformation JSON parser:
// Example (no camera): [{"cameraDistance":100000,"cameraType":0,"cameraSpeed":80},{"cameraDistance":900,"cameraType":0,"cameraSpeed":80}]
// Example (real camera): [{"cameraDistance":385,"cameraType":1,"cameraSpeed":80},{"cameraDistance":900,"cameraType":0,"cameraSpeed":80}]
static void CPSHandleVietmapCameraInformation(id args) {
    if (!args || !CPSIsHUDCollectorActiveNow()) return;

    id parsed = args;
    if ([args isKindOfClass:[NSString class]]) {
        NSData *jd = [(NSString *)args dataUsingEncoding:NSUTF8StringEncoding];
        if (!jd) return;
        parsed = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil];
    }
    NSArray *items = nil;
    if ([parsed isKindOfClass:[NSArray class]]) {
        items = (NSArray *)parsed;
    } else if ([parsed isKindOfClass:[NSDictionary class]]) {
        items = @[parsed];
    } else {
        return;
    }

    NSInteger currentRoadLimit = 0;
    NSInteger bestCamType = 0;
    NSInteger bestCamDist = NSIntegerMax;
    NSInteger nextSpeedVal = 0;
    NSInteger nextSpeedDist = NSIntegerMax;

    for (NSUInteger i = 0; i < items.count; i++) {
        id entry = items[i];
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = (NSDictionary *)entry;

        NSInteger camType = [d[@"cameraType"] respondsToSelector:@selector(integerValue)] ? [d[@"cameraType"] integerValue] : 0;
        NSInteger camDist = [d[@"cameraDistance"] respondsToSelector:@selector(integerValue)] ? [d[@"cameraDistance"] integerValue] : 100000;
        NSInteger camSpd  = [d[@"cameraSpeed"] respondsToSelector:@selector(integerValue)] ? CPSNormalizeQCVNSpeedLimit([d[@"cameraSpeed"] integerValue]) : 0;

        // Current road speed limit comes from slot 0 (or the baseline >=50km sentinel)
        if (camSpd > 0 && (i == 0 || (camType == 0 && camDist >= 50000))) {
            currentRoadLimit = camSpd;
        }

        // Real upcoming camera ONLY when cameraType > 0 AND realistic road distance (5m .. 2500m)
        if (camType > 0 && camDist >= 5 && camDist <= 2500) {
            if (camDist < bestCamDist) {
                bestCamDist = camDist;
                bestCamType = camType;
            }
        }
    }

    if (currentRoadLimit > 0 && currentRoadLimit != gHUDLastLimit) {
        gHUDLastLimit = currentRoadLimit;
        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
    }

    // Second pass: check slot 1+ for a DIFFERENT upcoming speed limit (never echo currentRoadLimit!)
    for (NSUInteger i = 1; i < items.count; i++) {
        id entry = items[i];
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = (NSDictionary *)entry;
        NSInteger camType = [d[@"cameraType"] respondsToSelector:@selector(integerValue)] ? [d[@"cameraType"] integerValue] : 0;
        NSInteger camDist = [d[@"cameraDistance"] respondsToSelector:@selector(integerValue)] ? [d[@"cameraDistance"] integerValue] : 100000;
        NSInteger camSpd  = [d[@"cameraSpeed"] respondsToSelector:@selector(integerValue)] ? CPSNormalizeQCVNSpeedLimit([d[@"cameraSpeed"] integerValue]) : 0;

        if (camType == 0 && camSpd > 0 && gHUDLastLimit > 0 && camSpd != gHUDLastLimit &&
            camDist >= 10 && camDist <= 1500 && camDist < nextSpeedDist) {
            nextSpeedVal = camSpd;
            nextSpeedDist = camDist;
        }
    }

    NSTimeInterval now = CACurrentMediaTime();

    if (bestCamType > 0 && bestCamDist <= 2500) {
        NSString *code = (bestCamType == 2 || bestCamType == 3) ? @"emergency_camera" : @"cam_speed";
        NSString *title = (bestCamType == 2 || bestCamType == 3) ? @"Cam đèn đỏ / Làn khẩn cấp" : @"Camera tốc độ";
        BOOL changed = (![code isEqualToString:gHUDLastVMCamCode] ||
                        labs(bestCamDist - gHUDLastVMCamDist) >= 5 ||
                        (now - gHUDLastVMCamEmitTS) >= 1.5);
        if (changed) {
            gHUDLastVMCamCode = code;
            gHUDLastVMCamDist = bestCamDist;
            gHUDLastVMCamEmitTS = now;
            gVMHadActiveCam = YES;
            CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, code, bestCamDist, title, 0);
        }
    } else if (gVMHadActiveCam) {
        // Car has passed the camera -> immediately clear camera sign from HUD pill
        gVMHadActiveCam = NO;
        gHUDLastVMCamCode = nil;
        gHUDLastVMCamDist = -1;
        CPSEmitHUDClear(@"cam_speed");
        CPSEmitHUDClear(@"emergency_camera");
    }

    if (nextSpeedVal > 0 && nextSpeedDist <= 1500) {
        NSString *sig = [NSString stringWithFormat:@"VM_NEXT|%ld|%ld", (long)nextSpeedVal, (long)(nextSpeedDist / 10)];
        if (CPSHUDAllowEventKey(sig, 1.5)) {
            gVMHadActiveNextSpeed = YES;
            CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"next_speed", nextSpeedDist,
                             [NSString stringWithFormat:@"%ld", (long)nextSpeedVal], nextSpeedVal);
        }
    } else if (gVMHadActiveNextSpeed) {
        gVMHadActiveNextSpeed = NO;
        CPSEmitHUDClear(@"next_speed");
    }
}

static void CPSHandleVietMapFlutterMethod(NSString *channelName, NSString *method, id args) {
    if (!method.length || !CPSIsHUDCollectorActiveNow()) return;

    // 1. Live speed on vml_main_channel
    if ([method isEqualToString:@"updateCurrentSpeed"]) {
        NSInteger spd = -1;
        if ([args isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)args) != CFBooleanGetTypeID()) {
            double v = [args doubleValue];
            if (isfinite(v) && v >= 0.0 && v <= 300.0) spd = (NSInteger)llround(v);
        } else if ([args isKindOfClass:[NSString class]] && [(NSString *)args length] > 0) {
            double v = [(NSString *)args doubleValue];
            if (isfinite(v) && v >= 0.0 && v <= 300.0) spd = (NSInteger)llround(v);
        }
        if (spd >= 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSTimeInterval now = CACurrentMediaTime();
                gHUDLastFlutterSpeedTS = now;
                if (spd != gHUDLastSpeed || (now - gHUDLastSpeedEmitTS) >= 2.5) {
                    gHUDLastSpeed = spd;
                    gHUDLastSpeedEmitTS = now;
                    if (gVMLastAuthoritativeAlertTS > 0) {
                        CPSPublishVietMapHUDSnapshot(NO);
                    } else {
                        CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
                    }
                }
            });
        }
        return;
    }

    // 2. Road speed limit on vml_main_channel (0 or null explicitly clears the speed limit badge)
    if ([method isEqualToString:@"updateSpeedLimit"]) {
        NSInteger lim = -1;
        if ([args isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)args) != CFBooleanGetTypeID()) {
            double v = [args doubleValue];
            if (isfinite(v) && v >= 10.0 && v <= 150.0) lim = (NSInteger)llround(v);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            gHUDLastLimit = lim;
            if (gVMLastAuthoritativeAlertTS > 0) {
                CPSPublishVietMapHUDSnapshot(NO);
            } else {
                CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
            }
        });
        return;
    }

    // 3. Authoritative upcoming road signs (note VietMap's exact spelling "updateUpcommingAlerts")
    if ([method isEqualToString:@"updateUpcommingAlerts"] || [method isEqualToString:@"updateUpcomingAlerts"]) {
        NSMutableArray<NSString *> *unknowns = [NSMutableArray array];
        NSArray<CPSVietMapAlertItem *> *parsed = CPSVietMapParseAlertPayload(args, NO, unknowns);
        if (unknowns.count) CPSLogUnknownVietMapDigests(unknowns, method);
        CPSUploadVietMapIconsIfNeeded(parsed);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSTimeInterval now = CACurrentMediaTime();
            gVMUpcomingAlerts = parsed;
            gVMLastUpcomingUpdateTS = parsed.count ? now : 0;
            gVMLastAuthoritativeAlertTS = now;
            if (gHUDDebugLog) {
                NSString *ser = CPSVietMapSerializeSyncAlerts(gVMUpcomingAlerts, gVMStickyAlerts, gHUDLastLimit);
                CPSHUDDebugLogThrottled(@"VM_MAIN", method, [NSString stringWithFormat:@"upcoming=%lu sync=[%@]", (unsigned long)parsed.count, ser]);
            }
            CPSPublishVietMapHUDSnapshot(NO);
        });
        return;
    }

    // 4. Authoritative in-effect sticky signs (e.g. residential zone, no overtaking zone)
    if ([method isEqualToString:@"updateStickyAlerts"]) {
        NSMutableArray<NSString *> *unknowns = [NSMutableArray array];
        NSArray<CPSVietMapAlertItem *> *parsed = CPSVietMapParseAlertPayload(args, YES, unknowns);
        if (unknowns.count) CPSLogUnknownVietMapDigests(unknowns, method);
        CPSUploadVietMapIconsIfNeeded(parsed);
        dispatch_async(dispatch_get_main_queue(), ^{
            gVMStickyAlerts = parsed;
            gVMLastAuthoritativeAlertTS = CACurrentMediaTime();
            if (gHUDDebugLog) {
                NSString *ser = CPSVietMapSerializeSyncAlerts(gVMUpcomingAlerts, gVMStickyAlerts, gHUDLastLimit);
                CPSHUDDebugLogThrottled(@"VM_MAIN", method, [NSString stringWithFormat:@"sticky=%lu sync=[%@]", (unsigned long)parsed.count, ser]);
            }
            CPSPublishVietMapHUDSnapshot(NO);
        });
        return;
    }

    // 5. Authoritative advance junction lane guidance on vml_main_channel
    if ([method isEqualToString:@"updateLaneInfo"]) {
        CPSVietMapLaneSnapshot *snap = CPSVietMapParseAdvanceLanes(args);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSTimeInterval now = CACurrentMediaTime();
            gVMAdvanceLaneSpec = snap.laneSpec.length ? snap.laneSpec : nil;
            gVMAdvanceLaneTS = snap.laneSpec.length ? now : 0;
            gVMLastAuthoritativeAlertTS = now;
            if (gHUDDebugLog) {
                CPSHUDDebugLogThrottled(@"VM_MAIN", @"updateLaneInfo", [NSString stringWithFormat:@"lanes=[%@] dist=%ldm", snap.laneSpec ?: @"", (long)snap.distanceMeters]);
            }
            CPSPublishVietMapHUDSnapshot(NO);
        });
        return;
    }

    // 6. Authoritative CarPlay overlay patch on vietmap_car_method_channel: [patchDict, isReplace]
    if ([method isEqualToString:@"updateMapOverlayData"]) {
        BOOL hasSpd = NO, hasLim = NO, isRep = NO;
        NSInteger ovSpd = -1, ovLim = 0;
        BOOL validSpeeds = CPSVietMapParseOverlaySpeeds(args, &hasSpd, &ovSpd, &hasLim, &ovLim, &isRep);
        NSMutableArray<NSString *> *unknowns = [NSMutableArray array];
        NSArray<CPSVietMapAlertItem *> *ovSticky = CPSVietMapParseOverlayStickyAlerts(args, unknowns);
        if (unknowns.count) CPSLogUnknownVietMapDigests(unknowns, @"updateMapOverlayData");
        if (ovSticky) CPSUploadVietMapIconsIfNeeded(ovSticky);
        CPSVietMapLaneSnapshot *ovLanes = CPSVietMapParseOverlayLanes(args);

        if (validSpeeds || ovSticky || ovLanes) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSTimeInterval now = CACurrentMediaTime();
                if (hasSpd && ovSpd >= 0) {
                    gHUDLastSpeed = ovSpd;
                    gHUDLastFlutterSpeedTS = now;
                    gHUDLastSpeedEmitTS = now;
                }
                if (hasLim) {
                    gHUDLastLimit = ovLim;
                } else if (isRep) {
                    gHUDLastLimit = -1;
                }
                if (ovSticky) {
                    gVMStickyAlerts = ovSticky;
                }
                if (ovLanes) {
                    gVMOverlayLaneSpec = ovLanes.laneSpec.length ? ovLanes.laneSpec : nil;
                }
                gVMLastAuthoritativeAlertTS = now;
                CPSPublishVietMapHUDSnapshot(NO);
            });
        }
        return;
    }

    // 7. Fallback camera feed ONLY when vml_main_channel upcoming/sticky alerts have not reported recently
    if ([method isEqualToString:@"sendCameraInformation"]) {
        NSTimeInterval now = CACurrentMediaTime();
        if (gVMLastAuthoritativeAlertTS == 0 || (now - gVMLastAuthoritativeAlertTS) > 12.0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                CPSHandleVietmapCameraInformation(args);
            });
        }
        return;
    }
}

static NSTimeInterval gLastWeatherGPSPublishTS = 0;

static void CPSMaybeEmitGPSCoordinateForWeather(CLLocation *loc) {
    if (!gTweakEnabled || !loc) return;
    if (!CLLocationCoordinate2DIsValid(loc.coordinate)) return;
    double lat = loc.coordinate.latitude;
    double lon = loc.coordinate.longitude;
    if (fabs(lat) < 0.01 && fabs(lon) < 0.01) return;
    NSTimeInterval now = CACurrentMediaTime();
    if (gLastWeatherGPSPublishTS > 0 && (now - gLastWeatherGPSPublishTS) < 300.0) return;
    gLastWeatherGPSPublishTS = now;
    CPSSendUDPPacket(kCPSUDPPortSpringBoard, [NSString stringWithFormat:@"GPS_LOC|%.4f|%.4f", lat, lon]);
}

static void CPSPollHUDTelemetryTick(void) {
    if (!CPSIsHUDCollectorActiveNow()) return;
    CPSEnsureClientTables();

    NSTimeInterval now = CACurrentMediaTime();
    // Refresh authoritative VietMap snapshot (keeps sticky signs alive past 12s HUD TTL & expires 6s advance lanes)
    if (gIsVietMapProcess && gVMLastAuthoritativeAlertTS > 0) {
        CPSPublishVietMapHUDSnapshot(NO);
    }

    CLLocation *bestLoc = nil;
    for (CLLocationManager *lm in gTrackedLocManagers) {
        CLLocation *loc = lm.location;
        if (!loc) continue;
        if (!bestLoc || [loc.timestamp timeIntervalSinceDate:bestLoc.timestamp] > 0) {
            bestLoc = loc;
        }
    }
    if (bestLoc && fabs([bestLoc.timestamp timeIntervalSinceNow]) < 30.0) {
        CPSMaybeEmitGPSCoordinateForWeather(bestLoc);
    }

    // Live GPS speed fallback from CLLocationManager ONLY if Flutter updateCurrentSpeed hasn't reported in >3.5s
    if ((now - gHUDLastFlutterSpeedTS) < 3.5) {
        return;
    }

    if (bestLoc && fabs([bestLoc.timestamp timeIntervalSinceNow]) < 10.0) {
        double rawSpd = bestLoc.speed;
        NSInteger kmh = (rawSpd >= 0.0) ? (NSInteger)llround(rawSpd * 3.6) : 0;
        if (kmh < 0) kmh = 0;
        if (kmh != gHUDLastSpeed || (now - gHUDLastSpeedEmitTS) >= 4.0) {
            gHUDLastSpeed = kmh;
            gHUDLastSpeedEmitTS = now;
            if (gIsVietMapProcess && gVMLastAuthoritativeAlertTS > 0) {
                CPSPublishVietMapHUDSnapshot(NO);
            } else {
                CPSEmitHUDPacket(gHUDLastSpeed, gHUDLastLimit, @"", 0, @"", 0);
            }
        }
    }
}

static void CPSSyncHUDCollectorTimer(void) {
    if (CPSIsHUDCollectorActiveNow()) {
        if (!gHUDTelemetryTimer) {
            gHUDTelemetryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(__unused NSTimer *t) {
                CPSPollHUDTelemetryTick();
            }];
        }
    } else {
        [gHUDTelemetryTimer invalidate];
        gHUDTelemetryTimer = nil;
    }
}

// Channel 2a: Dynamic CarPlay.framework hooks (CPMapTemplate navigation alert banners ONLY — zero noisy maneuver/road scraping)
typedef void (*CPSCPShowAlertIMP)(id, SEL, id, BOOL);
static CPSCPShowAlertIMP gOrigCPShowAlert = NULL;

static void CPSHookedCPShowAlert(id self, SEL _cmd, id alertObj, BOOL animated) {
    if (CPSIsHUDCollectorActiveNow() && alertObj && !gIsVietMapProcess) {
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

// Channel 2b: Dynamic Flutter MethodChannel (setMethodCallHandler: primary + codec fallback for VietMap LIVE / GOFA!)
static __thread BOOL tInFlutterHook = NO;

static BOOL CPSIsIgnoredFlutterMethod(NSString *method) {
    if (!method.length) return YES;
    if ([method hasPrefix:@"TextInput"] || [method hasPrefix:@"SystemChrome"] ||
        [method hasPrefix:@"SystemNavigator"] || [method hasPrefix:@"HapticFeedback"] ||
        [method hasPrefix:@"MouseCursor"] || [method hasPrefix:@"Clipboard"] ||
        [method hasPrefix:@"PlatformViews"] || [method hasPrefix:@"Accessibility"] ||
        [method isEqualToString:@"listen"] || [method isEqualToString:@"cancel"] ||
        [method isEqualToString:@"sentHeart"] || [method isEqualToString:@"unKnowData"] ||
        [method isEqualToString:@"getFreeDiskSpace"] || [method isEqualToString:@"layoutUpdated"] ||
        [method isEqualToString:@"layoutDashboardUpdated"] || [method isEqualToString:@"onThermalStatusChanged"] ||
        [method isEqualToString:@"cancelNotification"] || [method isEqualToString:@"update"] ||
        [method isEqualToString:@"insert"] || [method isEqualToString:@"query"] ||
        [method isEqualToString:@"delete"] || [method isEqualToString:@"execute"] ||
        [method isEqualToString:@"batch"] || [method isEqualToString:@"logEvent"]) {
        return YES;
    }
    return NO;
}

static void CPSInspectFlutterCall(NSString *method, id args, NSString *chTag) {
    if (!CPSIsHUDCollectorActiveNow() || tInFlutterHook) return;
    if (CPSIsIgnoredFlutterMethod(method)) return;
    tInFlutterHook = YES;
    @try {
        if (gIsVietMapProcess) {
            // In VietMap Live, route ONLY verified Flutter protocol methods; skip codec duplicates once channel handlers are bound
            BOOL isMainMethod = ([method isEqualToString:@"updateCurrentSpeed"] ||
                                 [method isEqualToString:@"updateSpeedLimit"] ||
                                 [method isEqualToString:@"updateUpcommingAlerts"] ||
                                 [method isEqualToString:@"updateUpcomingAlerts"] ||
                                 [method isEqualToString:@"updateStickyAlerts"] ||
                                 [method isEqualToString:@"updateLaneInfo"]);
            if (isMainMethod) {
                if (!gVMMainChannelBound) {
                    CPSHandleVietMapFlutterMethod(@"vml_main_channel", method, args);
                }
                tInFlutterHook = NO;
                return;
            }
            if ([method isEqualToString:@"updateMapOverlayData"]) {
                if (!gVMCarChannelBound) {
                    CPSHandleVietMapFlutterMethod(@"vietmap_car_method_channel", method, args);
                }
                tInFlutterHook = NO;
                return;
            }
            if ([method isEqualToString:@"sendCameraInformation"]) {
                CPSHandleVietMapFlutterMethod(@"fallback", method, args);
                tInFlutterHook = NO;
                return;
            }
            // Do NOT run generic dictionary scraping on other VietMap Flutter methods (prevents phantom signs!)
            tInFlutterHook = NO;
            return;
        }

        // Non-VietMap Flutter apps (e.g. GOFA): inspect dedicated traffic/HUD methods cleanly
        NSString *ml = method.lowercaseString;
        BOOL isTrafficMethod = ([ml containsString:@"speed"] || [ml containsString:@"limit"] ||
                                [ml containsString:@"sign"] || [ml containsString:@"warn"] ||
                                [ml containsString:@"alert"] || [ml containsString:@"traffic"] ||
                                [ml containsString:@"lane"] || [ml containsString:@"hud"] ||
                                [ml containsString:@"radar"] || [ml containsString:@"camera"]);
        if (isTrafficMethod && args) {
            if (gHUDDebugLog) {
                NSString *argDesc = [[args description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
                CPSHUDDebugLogThrottled(chTag, method, [NSString stringWithFormat:@"%@(%@)", method, argDesc]);
            }
            CPSInspectStructuredHUDObject(args, chTag, 0);
        }
    } @catch (__unused NSException *e) {}
    tInFlutterHook = NO;
}

typedef void (^CPSFlutterResultBlock)(id result);
typedef void (^CPSFlutterCallHandler)(id call, CPSFlutterResultBlock result);
typedef void (*CPSFlutterSetHandlerIMP)(id, SEL, CPSFlutterCallHandler);
static CPSFlutterSetHandlerIMP gOrigFlutterSetHandler = NULL;

static void CPSHookedFlutterSetHandler(id self, SEL _cmd, CPSFlutterCallHandler handler) {
    id chNameObj = (gFlutterChannelNameIvar && self) ? object_getIvar(self, gFlutterChannelNameIvar) : nil;
    NSString *chName = [chNameObj isKindOfClass:[NSString class]] ? (NSString *)chNameObj : nil;
    BOOL isVMMain = [chName isEqualToString:@"vml_main_channel"];
    BOOL isVMCar  = [chName isEqualToString:@"vietmap_car_method_channel"];
    if (!handler || !gIsVietMapProcess || (!isVMMain && !isVMCar)) {
        if (gOrigFlutterSetHandler) gOrigFlutterSetHandler(self, _cmd, handler);
        return;
    }

    if (isVMMain) gVMMainChannelBound = YES;
    if (isVMCar)  gVMCarChannelBound = YES;
    NSString *capturedCh = [chName copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        CPSLog(@"HUD_VM", @"Bound authoritative VietMap Flutter channel: %@", capturedCh);
    });

    CPSFlutterCallHandler origHandler = [handler copy];
    CPSFlutterCallHandler wrapped = ^(id call, CPSFlutterResultBlock result) {
        @try {
            if (call && CPSIsHUDCollectorActiveNow()) {
                NSString *m = CPSSafeInvoke(call, @"method");
                id a = CPSSafeInvoke(call, @"arguments");
                if ([m isKindOfClass:[NSString class]]) {
                    CPSHandleVietMapFlutterMethod(capturedCh, m, a);
                }
            }
        } @catch (__unused NSException *e) {}
        // Forward every call and its original reply block exactly once.
        origHandler(call, result);
    };
    if (gOrigFlutterSetHandler) gOrigFlutterSetHandler(self, _cmd, wrapped);
}

typedef id (*CPSFlutterDecodeIMP)(id, SEL, id);
static CPSFlutterDecodeIMP gOrigStdDecodeCall = NULL;
static CPSFlutterDecodeIMP gOrigJSONDecodeCall = NULL;
typedef id (*CPSFlutterEncodeIMP)(id, SEL, id);
static CPSFlutterEncodeIMP gOrigStdEncodeCall = NULL;
typedef void (*CPSFlutterInvoke2IMP)(id, SEL, id, id);
static CPSFlutterInvoke2IMP gOrigFlutterInvoke2 = NULL;
typedef void (*CPSFlutterInvoke3IMP)(id, SEL, id, id, id);
static CPSFlutterInvoke3IMP gOrigFlutterInvoke3 = NULL;

static id CPSHookedStdDecodeCall(id self, SEL _cmd, id data) {
    id call = gOrigStdDecodeCall ? gOrigStdDecodeCall(self, _cmd, data) : nil;
    if (call && CPSIsHUDCollectorActiveNow()) {
        NSString *m = CPSSafeInvoke(call, @"method");
        id a = CPSSafeInvoke(call, @"arguments");
        CPSInspectFlutterCall(m, a, @"FL_DEC");
    }
    return call;
}

static id CPSHookedJSONDecodeCall(id self, SEL _cmd, id data) {
    id call = gOrigJSONDecodeCall ? gOrigJSONDecodeCall(self, _cmd, data) : nil;
    if (call && CPSIsHUDCollectorActiveNow()) {
        NSString *m = CPSSafeInvoke(call, @"method");
        id a = CPSSafeInvoke(call, @"arguments");
        CPSInspectFlutterCall(m, a, @"FL_JSON");
    }
    return call;
}

static id CPSHookedStdEncodeCall(id self, SEL _cmd, id call) {
    if (call && CPSIsHUDCollectorActiveNow() && !gIsVietMapProcess) {
        NSString *m = CPSSafeInvoke(call, @"method");
        id a = CPSSafeInvoke(call, @"arguments");
        CPSInspectFlutterCall(m, a, @"FL_ENC");
    }
    return gOrigStdEncodeCall ? gOrigStdEncodeCall(self, _cmd, call) : nil;
}

static void CPSHookedFlutterInvoke2(id self, SEL _cmd, id method, id args) {
    if (!gIsVietMapProcess && [method isKindOfClass:[NSString class]]) {
        CPSInspectFlutterCall((NSString *)method, args, @"FL_CH");
    }
    if (gOrigFlutterInvoke2) gOrigFlutterInvoke2(self, _cmd, method, args);
}

static void CPSHookedFlutterInvoke3(id self, SEL _cmd, id method, id args, id result) {
    if (!gIsVietMapProcess && [method isKindOfClass:[NSString class]]) {
        CPSInspectFlutterCall((NSString *)method, args, @"FL_CH");
    }
    if (gOrigFlutterInvoke3) gOrigFlutterInvoke3(self, _cmd, method, args, result);
}

// Channel 3: Strict NSUserDefaults hook (ONLY non-VietMap apps with dedicated speedLimit/trafficSign/HUD keys)
static __thread BOOL tInUDHook = NO;
typedef void (*CPSUDSetObjIMP)(id, SEL, id, id);
static CPSUDSetObjIMP gOrigUDSetObject = NULL;

static void CPSHookedUDSetObject(id self, SEL _cmd, id value, id key) {
    if (gOrigUDSetObject) gOrigUDSetObject(self, _cmd, value, key);
    if (gIsVietMapProcess || !CPSIsHUDCollectorActiveNow() || tInUDHook || ![key isKindOfClass:[NSString class]] || !value) return;

    NSString *k = (NSString *)key;
    NSString *kl = k.lowercaseString;
    if ([kl containsString:@"location"] || [kl containsString:@"coord"] || [kl containsString:@"token"] ||
        [k hasPrefix:@"NS"] || [k hasPrefix:@"Apple"] || [k hasPrefix:@"WebKit"] ||
        [k hasPrefix:@"com.apple"] || [k hasPrefix:@"FIR"] || [k hasPrefix:@"GUL"] || [k hasPrefix:@"APM"]) {
        return;
    }

    BOOL relevantKey = ([kl containsString:@"speedlimit"] || [kl containsString:@"speed_limit"] ||
                        [kl containsString:@"trafficsign"] || [kl containsString:@"traffic_sign"] ||
                        [kl containsString:@"warningsign"] || [kl containsString:@"warning_sign"] ||
                        [kl containsString:@"hudalert"] || [kl containsString:@"laneguidance"]);
    if (!relevantKey) return;

    tInUDHook = YES;
    @try {
        if (gHUDDebugLog) {
            NSString *vd = [[value description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            CPSHUDDebugLogThrottled(@"UD", k, [NSString stringWithFormat:@"%@=%@", k, vd]);
        }
        if ([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]]) {
            CPSInspectStructuredHUDObject(value, @"UD", 0);
        } else if ([value isKindOfClass:[NSNumber class]]) {
            CPSInspectStructuredHUDObject(@{k: value}, @"UD", 0);
        }
    } @catch (__unused NSException *e) {}
    tInUDHook = NO;
}

static void CPSInstallDynamicCarPlayHUDHooksIfNeeded(void) {
    if (!gIsHUDCandidate) return;

    // CarPlay.framework (navigation alert banners ONLY for non-VietMap apps)
    if (!gOrigCPShowAlert && !gIsVietMapProcess) {
        Class mapTplCls = objc_getClass("CPMapTemplate");
        if (mapTplCls) {
            Method m = class_getInstanceMethod(mapTplCls, NSSelectorFromString(@"showNavigationAlert:animated:"));
            if (m) gOrigCPShowAlert = (CPSCPShowAlertIMP)method_setImplementation(m, (IMP)CPSHookedCPShowAlert);
        }
    }

    // Primary authoritative FlutterMethodChannel setMethodCallHandler: hook (ABI-validated, PAC-safe)
    Class mChCls = objc_getClass("FlutterMethodChannel");
    if (mChCls) {
        if (!gVMChannelHandlerInstalled && gIsVietMapProcess) {
            SEL setSel = NSSelectorFromString(@"setMethodCallHandler:");
            Method mSet = class_getInstanceMethod(mChCls, setSel);
            Ivar nameIvar = class_getInstanceVariable(mChCls, "_name");
            if (mSet && nameIvar) {
                const char *enc = method_getTypeEncoding(mSet);
                const char *ivarEnc = ivar_getTypeEncoding(nameIvar);
                NSMethodSignature *sig = enc ? [NSMethodSignature signatureWithObjCTypes:enc] : nil;
                if (sig && sig.numberOfArguments == 3 &&
                    strcmp(sig.methodReturnType, "v") == 0 &&
                    strcmp([sig getArgumentTypeAtIndex:2], "@?") == 0 &&
                    ivarEnc && ivarEnc[0] == '@') {
                    gFlutterChannelNameIvar = nameIvar;
                    gOrigFlutterSetHandler = (CPSFlutterSetHandlerIMP)method_setImplementation(mSet, (IMP)CPSHookedFlutterSetHandler);
                    gVMChannelHandlerInstalled = YES;
                }
            }
        }
        if (!gOrigFlutterInvoke2) {
            Method mi2 = class_getInstanceMethod(mChCls, NSSelectorFromString(@"invokeMethod:arguments:"));
            if (mi2) gOrigFlutterInvoke2 = (CPSFlutterInvoke2IMP)method_setImplementation(mi2, (IMP)CPSHookedFlutterInvoke2);
        }
        if (!gOrigFlutterInvoke3) {
            Method mi3 = class_getInstanceMethod(mChCls, NSSelectorFromString(@"invokeMethod:arguments:result:"));
            if (mi3) gOrigFlutterInvoke3 = (CPSFlutterInvoke3IMP)method_setImplementation(mi3, (IMP)CPSHookedFlutterInvoke3);
        }
    }

    // Flutter codec backup bridge (catches channels registered before setMethodCallHandler: & supports GOFA Flutter)
    Class stdCodec = objc_getClass("FlutterStandardMethodCodec");
    if (stdCodec) {
        if (!gOrigStdDecodeCall) {
            Method md = class_getInstanceMethod(stdCodec, NSSelectorFromString(@"decodeMethodCall:"));
            if (md) gOrigStdDecodeCall = (CPSFlutterDecodeIMP)method_setImplementation(md, (IMP)CPSHookedStdDecodeCall);
        }
        if (!gOrigStdEncodeCall) {
            Method me = class_getInstanceMethod(stdCodec, NSSelectorFromString(@"encodeMethodCall:"));
            if (me) gOrigStdEncodeCall = (CPSFlutterEncodeIMP)method_setImplementation(me, (IMP)CPSHookedStdEncodeCall);
        }
    }
    if (!gOrigJSONDecodeCall) {
        Class jsonCodec = objc_getClass("FlutterJSONMethodCodec");
        if (jsonCodec) {
            Method md = class_getInstanceMethod(jsonCodec, NSSelectorFromString(@"decodeMethodCall:"));
            if (md) gOrigJSONDecodeCall = (CPSFlutterDecodeIMP)method_setImplementation(md, (IMP)CPSHookedJSONDecodeCall);
        }
    }

    // Strict App Group NSUserDefaults hook (non-VietMap apps)
    if (!gOrigUDSetObject && !gIsVietMapProcess) {
        Method mUD = class_getInstanceMethod([NSUserDefaults class], @selector(setObject:forKey:));
        if (mUD) gOrigUDSetObject = (CPSUDSetObjIMP)method_setImplementation(mUD, (IMP)CPSHookedUDSetObject);
    }
}

static void CPSOnDyldImageLoaded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    if (!gIsHUDCandidate || gVMChannelHandlerInstalled) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        CPSInstallDynamicCarPlayHUDHooksIfNeeded();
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

static BOOL CPSIsSceneCarPlay(UIScene *sc) {
    if (!sc) return NO;
    NSString *cls = NSStringFromClass([sc class]);
    if ([cls containsString:@"CPTemplate"] || [cls containsString:@"CarPlay"] || [cls containsString:@"CRSUI"]) {
        return YES;
    }
    if ([sc isKindOfClass:[UIWindowScene class]]) {
        UIScreen *scr = ((UIWindowScene *)sc).screen;
        if (scr && CPSSafeInvokeBool(scr, @"_isCarScreen", NO)) return YES;
    }
    return NO;
}

static BOOL CPSShouldDeepFreezeNavNow(void) {
    if (!gIsNavApp || !gDeepFrozen || gIsHostedInCarPlay) return NO;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (CPSIsSceneCarPlay(sc)) {
            if (sc.activationState == UISceneActivationStateForegroundActive ||
                sc.activationState == UISceneActivationStateForegroundInactive) {
                return NO;
            }
        } else if (sc.activationState == UISceneActivationStateForegroundActive) {
            return NO;
        }
    }
    return YES;
}

static NSInteger gThermalLevel = 0;

static float CPSEffectiveTargetFPS(void) {
    if (gThermalLevel >= 3) return 15.0f; // Critical
    if (gThermalLevel >= 2) return 20.0f; // Serious
    return gIsNavApp ? 24.0f : 30.0f;
}

static void CPSApplyDisplayLinkAndFreezeState(void) {
    CPSEnsureClientTables();
    BOOL freezeNow = CPSShouldDeepFreezeNavNow();
    float targetFPS = CPSEffectiveTargetFPS();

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
            if (CPSIsSceneCarPlay(sc)) continue; // NEVER pause GPU views of native CarPlay scenes!
            if ([sc isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                    if (w.screen && CPSSafeInvokeBool(w.screen, @"_isCarScreen", NO)) continue;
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

#pragma mark - True YouTube iPad Mode (UIDevice + UIWindow.traitOverrides + UIScreen + YTCommonUtils)

typedef BOOL (*CPSYTBoolIMP)(id, SEL);
static CPSYTBoolIMP gOrigYTIsIPad = NULL;
static CPSYTBoolIMP gOrigYTIsIPhone = NULL;
static CPSYTBoolIMP gOrigYTSmallWidth = NULL;
static CPSYTBoolIMP gOrigYTDevIsIPad = NULL;
static BOOL gYTHookedCommonUtils = NO;

static BOOL CPSHookedYTIsIPad(id self, SEL _cmd) {
    if (gIsYouTube && gYTiPadActive) return YES;
    return gOrigYTIsIPad ? gOrigYTIsIPad(self, _cmd) : NO;
}

static BOOL CPSHookedYTIsIPhone(id self, SEL _cmd) {
    if (gIsYouTube && gYTiPadActive) return NO;
    return gOrigYTIsIPhone ? gOrigYTIsIPhone(self, _cmd) : YES;
}

static BOOL CPSHookedYTSmallWidth(id self, SEL _cmd) {
    if (gIsYouTube && gYTiPadActive) return NO;
    return gOrigYTSmallWidth ? gOrigYTSmallWidth(self, _cmd) : NO;
}

static BOOL CPSHookedYTDevIsIPad(id self, SEL _cmd) {
    if (gIsYouTube && gYTiPadActive) return YES;
    return gOrigYTDevIsIPad ? gOrigYTDevIsIPad(self, _cmd) : NO;
}

static void CPSInstallYouTubeIPadHookIfNeeded(void) {
    if (!gIsYouTube) return;
    Class cls = objc_getClass("YTCommonUtils");
    if (cls) {
        if (!gOrigYTIsIPad) {
            Method m = class_getClassMethod(cls, NSSelectorFromString(@"isIPad"));
            if (m) {
                gOrigYTIsIPad = (CPSYTBoolIMP)method_setImplementation(m, (IMP)CPSHookedYTIsIPad);
                gYTHookedCommonUtils = YES;
            }
        }
        if (!gOrigYTIsIPhone) {
            Method m = class_getClassMethod(cls, NSSelectorFromString(@"isIPhone"));
            if (m) gOrigYTIsIPhone = (CPSYTBoolIMP)method_setImplementation(m, (IMP)CPSHookedYTIsIPhone);
        }
        if (!gOrigYTSmallWidth) {
            Method m = class_getClassMethod(cls, NSSelectorFromString(@"isSmallWidthDevice"));
            if (m) gOrigYTSmallWidth = (CPSYTBoolIMP)method_setImplementation(m, (IMP)CPSHookedYTSmallWidth);
        }
    }
    Class devCls = objc_getClass("YTDeviceUtils");
    if (devCls && !gOrigYTDevIsIPad) {
        Method m = class_getClassMethod(devCls, NSSelectorFromString(@"isIPad"));
        if (m) gOrigYTDevIsIPad = (CPSYTBoolIMP)method_setImplementation(m, (IMP)CPSHookedYTDevIsIPad);
    }
}

static BOOL CPSReadSyncYTiPadDarwinState(void) {
    int tok = -1;
    BOOL active = NO;
    if (notify_register_check(kCPSDarwinYTiPadState, &tok) == NOTIFY_STATUS_OK && tok != -1) {
        uint64_t val = 0;
        if (notify_get_state(tok, &val) == NOTIFY_STATUS_OK) {
            active = (val == 1);
        }
        notify_cancel(tok);
    }
    return active;
}

static __thread BOOL tInYTTraitOverride = NO;

static void CPSApplyYouTubeTraitOverridesToObject(id target, CGFloat widthHint) {
    (void)widthHint;
    if (!gIsYouTube || !target || tInYTTraitOverride) return;
    tInYTTraitOverride = YES;
    @try {
        id overrides = CPSSafeInvoke(target, @"traitOverrides");
        if (overrides) {
            if (gYTiPadActive) {
                // Keep iPad Regular size classes across Hybrid, Dual Split, and Full-Screen panes
                CPSSafeInvokeVoidInt(overrides, @"setUserInterfaceIdiom:", (NSInteger)UIUserInterfaceIdiomPad);
                CPSSafeInvokeVoidInt(overrides, @"setHorizontalSizeClass:", (NSInteger)UIUserInterfaceSizeClassRegular);
                CPSSafeInvokeVoidInt(overrides, @"setVerticalSizeClass:", (NSInteger)UIUserInterfaceSizeClassRegular);
            } else {
                CPSSafeInvokeVoidInt(overrides, @"setUserInterfaceIdiom:", (NSInteger)UIUserInterfaceIdiomUnspecified);
                CPSSafeInvokeVoidInt(overrides, @"setHorizontalSizeClass:", (NSInteger)UIUserInterfaceSizeClassUnspecified);
                CPSSafeInvokeVoidInt(overrides, @"setVerticalSizeClass:", (NSInteger)UIUserInterfaceSizeClassUnspecified);
            }
        }
    } @catch (__unused NSException *e) {}
    tInYTTraitOverride = NO;
}

static NSTimer *gYTWatchPollTimer = nil;
static NSTimeInterval gYTWatchPollInterval = 0.0;
static NSTimeInterval gYTWatchLastChangeTime = 0.0;
static NSTimeInterval gYTLastFullScanTime = 0.0;
static __weak UIView *gYTCachedPlayerView = nil;
static __weak UIScrollView *gYTCachedRightScroll = nil;
static NSInteger gYTLastWatchMode = -1;
static CGRect gYTLastReportedPlayerRect = {0};
static CGSize gYTLastReportedWinSize = {0};
static CGRect gYTSceneBounds = {0};
static CGFloat gYTRightScrollExtraInset = 0.0;
static NSHashTable<UIScrollView *> *gYTInsetTrackedScrollViews = nil;
static const void *kCPSYTBaseBottomInsetKey = &kCPSYTBaseBottomInsetKey;

static void CPSInspectYouTubeWatchLayoutNow(void);

static void CPSRescheduleYouTubeWatchTimer(NSTimeInterval interval) {
    if (gYTWatchPollTimer && fabs(gYTWatchPollInterval - interval) < 0.05) return;
    [gYTWatchPollTimer invalidate];
    gYTWatchPollTimer = nil;
    gYTWatchPollInterval = interval;
    gYTWatchPollTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(__unused NSTimer *t) {
        CPSInspectYouTubeWatchLayoutNow();
    }];
}

static void CPSRestoreAllYouTubeScrollInsets(void) {
    if (!gYTInsetTrackedScrollViews) return;
    for (UIScrollView *sv in [gYTInsetTrackedScrollViews allObjects]) {
        NSNumber *baseNum = objc_getAssociatedObject(sv, kCPSYTBaseBottomInsetKey);
        if (!baseNum) continue;
        UIEdgeInsets ci = sv.contentInset;
        CGFloat baseB = baseNum.doubleValue;
        if (fabs(ci.bottom - baseB) > 0.5) {
            ci.bottom = baseB;
            sv.contentInset = ci;
            UIEdgeInsets si = sv.verticalScrollIndicatorInsets;
            si.bottom = baseB;
            sv.verticalScrollIndicatorInsets = si;
        }
        objc_setAssociatedObject(sv, kCPSYTBaseBottomInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [gYTInsetTrackedScrollViews removeAllObjects];
}

static void CPSApplyExtraBottomInsetToScrollView(UIScrollView *sv, CGFloat extra) {
    if (!sv) return;
    if (!gYTInsetTrackedScrollViews) {
        gYTInsetTrackedScrollViews = [NSHashTable weakObjectsHashTable];
    }
    NSNumber *baseNum = objc_getAssociatedObject(sv, kCPSYTBaseBottomInsetKey);
    CGFloat baseB = baseNum ? baseNum.doubleValue : sv.contentInset.bottom;
    if (!baseNum) {
        objc_setAssociatedObject(sv, kCPSYTBaseBottomInsetKey, @(baseB), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [gYTInsetTrackedScrollViews addObject:sv];
    CGFloat targetB = baseB + MAX(0.0, extra);
    UIEdgeInsets ci = sv.contentInset;
    if (fabs(ci.bottom - targetB) > 1.0) {
        ci.bottom = targetB;
        sv.contentInset = ci;
        UIEdgeInsets si = sv.verticalScrollIndicatorInsets;
        si.bottom = targetB;
        sv.verticalScrollIndicatorInsets = si;
    }
}

static BOOL CPSViewHasWatchAncestor(UIView *v) {
    UIView *cur = v;
    int depth = 0;
    while (cur && depth < 14) {
        NSString *cn = NSStringFromClass([cur class]) ?: @"";
        if (([cn containsString:@"Watch"] || [cn containsString:@"NGWatch"]) &&
            ![cn containsString:@"WatchCard"] &&
            ![cn containsString:@"Inline"]) {
            return YES;
        }
        cur = cur.superview;
        depth++;
    }
    return NO;
}

static void CPSFindYouTubeWatchViews(UIView *view,
                                     UIWindow *win,
                                     NSInteger depth,
                                     CGRect *bestPlayerOut,
                                     UIView * __strong *bestPlayerViewOut,
                                     BOOL *bestIsWatchAncestorOut,
                                     CGFloat *bestAreaOut,
                                     NSMutableArray<UIScrollView *> *scrollsOut) {
    if (!view || view.hidden || view.alpha < 0.05 || depth > 16) return;
    if (view.bounds.size.width < 20.0 || view.bounds.size.height < 20.0) return;

    if ([view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)view;
        if (sv.scrollEnabled && sv.bounds.size.width >= 150.0 && sv.bounds.size.height >= 160.0) {
            [scrollsOut addObject:sv];
        }
    }

    NSString *clsName = NSStringFromClass([view class]) ?: @"";
    BOOL isVideoLayer = ([view.layer isKindOfClass:[AVSampleBufferDisplayLayer class]] ||
                         [view.layer isKindOfClass:[AVPlayerLayer class]]);
    BOOL isYTPlayerCls = ([clsName containsString:@"HAMSampleBuffer"] ||
                          [clsName containsString:@"HAMPlayerView"] ||
                          [clsName isEqualToString:@"YTPlayerView"] ||
                          [clsName isEqualToString:@"MLHAMQueuePlayerView"] ||
                          [clsName containsString:@"YTMainAppVideoPlayerOverlayView"]);
    if (isVideoLayer || isYTPlayerCls) {
        CGRect r = [view convertRect:view.bounds toView:win];
        CGRect wb = win.bounds;
        if (CGRectIntersectsRect(r, wb) && r.size.width >= 200.0 && r.size.height >= 110.0) {
            CGFloat area = r.size.width * r.size.height;
            BOOL inWatch = CPSViewHasWatchAncestor(view);
            // Exclude bottom-docked mini-player
            BOOL isMiniPlayer = (r.origin.y > wb.size.height * 0.50 || r.size.width < wb.size.width * 0.42);
            if (!isMiniPlayer) {
                BOOL prefer = (inWatch && !(*bestIsWatchAncestorOut)) ||
                              ((inWatch == *bestIsWatchAncestorOut) && area > *bestAreaOut);
                if (prefer) {
                    *bestAreaOut = area;
                    *bestPlayerOut = r;
                    *bestIsWatchAncestorOut = inWatch;
                    if (bestPlayerViewOut) {
                        *bestPlayerViewOut = view;
                    }
                }
            }
        }
    }

    for (UIView *sub in view.subviews) {
        CPSFindYouTubeWatchViews(sub, win, depth + 1, bestPlayerOut, bestPlayerViewOut, bestIsWatchAncestorOut, bestAreaOut, scrollsOut);
    }
}

static void CPSInspectYouTubeWatchLayoutNow(void) {
    if (!gIsYouTube || !gYTiPadActive || !gIsHostedInCarPlay) {
        gYTCachedPlayerView = nil;
        gYTCachedRightScroll = nil;
        CPSRestoreAllYouTubeScrollInsets();
        if (gYTLastWatchMode != 0) {
            gYTLastWatchMode = 0;
            CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"YT_WATCH|0|0|0|0|0|0|0");
        }
        return;
    }

    UIWindow *targetWin = nil;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)sc;
        if (ws.screen && CPSSafeInvokeBool(ws.screen, @"_isCarScreen", NO)) continue;
        for (UIWindow *w in ws.windows) {
            if (!w.hidden && w.bounds.size.width >= 300.0 && w.bounds.size.height >= 200.0) {
                if (!targetWin || w.isKeyWindow) targetWin = w;
            }
        }
    }
    if (!targetWin) return;

    CGRect wb = targetWin.bounds;
    CGFloat winW = wb.size.width;
    CGFloat winH = wb.size.height;
    if (winW >= 700.0 && winH >= 440.0) {
        gYTSceneBounds = CGRectMake(0, 0, winW, winH);
    }

    NSTimeInterval now = CACurrentMediaTime();
    CGRect bestPlayer = CGRectZero;
    BOOL hasWatchAncestor = NO;
    UIScrollView *rightUpNextScroll = nil;
    BOOL usedFastPath = NO;

    // O(1) weak cached player fast-path skips 16-level recursive view walk while steady in Watch/Fullscreen
    UIView *cachedP = gYTCachedPlayerView;
    if (cachedP && !cachedP.hidden && cachedP.alpha >= 0.05 &&
        cachedP.window == targetWin && gYTLastWatchMode > 0 &&
        (now - gYTLastFullScanTime) < 4.5) {
        CGRect r = [cachedP convertRect:cachedP.bounds toView:targetWin];
        BOOL isMiniPlayer = (r.origin.y > winH * 0.50 || r.size.width < winW * 0.42);
        if (CGRectIntersectsRect(r, wb) && r.size.width >= 200.0 && r.size.height >= 110.0 && !isMiniPlayer) {
            bestPlayer = r;
            hasWatchAncestor = CPSViewHasWatchAncestor(cachedP);
            UIScrollView *cachedS = gYTCachedRightScroll;
            if (cachedS && !cachedS.hidden && cachedS.window == targetWin) {
                rightUpNextScroll = cachedS;
            }
            usedFastPath = YES;
        }
    }

    if (!usedFastPath) {
        CGFloat bestArea = 0.0;
        UIView *bestPlayerView = nil;
        NSMutableArray<UIScrollView *> *scrolls = [NSMutableArray array];
        CPSFindYouTubeWatchViews(targetWin.rootViewController.view ?: targetWin,
                                 targetWin, 0, &bestPlayer, &bestPlayerView, &hasWatchAncestor, &bestArea, scrolls);
        gYTCachedPlayerView = bestPlayerView;
        gYTLastFullScanTime = now;

        // Find right-column Up Next scrollable list sitting beside the video player
        if (!CGRectIsEmpty(bestPlayer)) {
            CGFloat playerRight = CGRectGetMaxX(bestPlayer);
            CGFloat bestScrollArea = 0.0;
            for (UIScrollView *sv in scrolls) {
                CGRect sr = [sv convertRect:sv.bounds toView:targetWin];
                if (sr.origin.x >= playerRight - 32.0 && sr.size.width >= 150.0 && sr.size.height >= 180.0) {
                    CGFloat sa = sr.size.width * sr.size.height;
                    if (sa > bestScrollArea) {
                        bestScrollArea = sa;
                        rightUpNextScroll = sv;
                    }
                }
            }
        }
        gYTCachedRightScroll = rightUpNextScroll;
    }

    NSInteger mode = 0; // 0 = Home / Browse / Search, 1 = Watch 2-Column, 2 = Video Fullscreen
    if (!CGRectIsEmpty(bestPlayer)) {
        BOOL coversFullscreen = (bestPlayer.size.width >= winW * 0.88 && bestPlayer.size.height >= winH * 0.78);
        BOOL isTwoColPlayer = (bestPlayer.size.width >= winW * 0.45 &&
                               bestPlayer.size.width <= winW * 0.84 &&
                               bestPlayer.size.height >= 180.0 &&
                               bestPlayer.origin.y <= winH * 0.30);
        if (coversFullscreen) {
            // Only enter Video Fullscreen (mode 2) once Watch is already at full iPad height (winH >= 500 for 960x540 canvas)
            // or already in Watch/FS; if tapped while on a shorter Browse canvas, promote to mode 1 first!
            if (winH >= 500.0 || gYTLastWatchMode == 1 || gYTLastWatchMode == 2) {
                mode = 2;
            } else if (hasWatchAncestor) {
                mode = 1;
            }
        } else if (isTwoColPlayer && (hasWatchAncestor || rightUpNextScroll != nil || bestPlayer.origin.x <= winW * 0.14)) {
            mode = 1;
        } else if (hasWatchAncestor && bestPlayer.size.width >= winW * 0.45 && bestPlayer.origin.y <= winH * 0.30) {
            mode = 1;
        }
    }

    // Apply or restore bottom inset on right-column Up Next scroll view so ALL recommendations scroll cleanly into view
    if (mode == 1 && gYTRightScrollExtraInset > 8.0 && rightUpNextScroll) {
        CPSApplyExtraBottomInsetToScrollView(rightUpNextScroll, gYTRightScrollExtraInset);
    } else if (mode != 1 || gYTRightScrollExtraInset <= 8.0) {
        CPSRestoreAllYouTubeScrollInsets();
    }

    BOOL changed = (mode != gYTLastWatchMode) ||
                   (fabs(winW - gYTLastReportedWinSize.width) > 4.0) ||
                   (fabs(winH - gYTLastReportedWinSize.height) > 4.0) ||
                   (mode == 1 &&
                    (fabs(bestPlayer.origin.x - gYTLastReportedPlayerRect.origin.x) > 4.0 ||
                     fabs(bestPlayer.origin.y - gYTLastReportedPlayerRect.origin.y) > 4.0 ||
                     fabs(bestPlayer.size.width - gYTLastReportedPlayerRect.size.width) > 4.0 ||
                     fabs(bestPlayer.size.height - gYTLastReportedPlayerRect.size.height) > 4.0));

    if (changed) {
        gYTWatchLastChangeTime = now;
        if (gYTWatchPollTimer) {
            CPSRescheduleYouTubeWatchTimer(0.35);
        }
        BOOL modeChanged = (mode != gYTLastWatchMode);
        gYTLastWatchMode = mode;
        gYTLastReportedWinSize = CGSizeMake(winW, winH);
        gYTLastReportedPlayerRect = bestPlayer;
        NSString *pkt = [NSString stringWithFormat:@"YT_WATCH|%ld|%.1f|%.1f|%.1f|%.1f|%.1f|%.1f",
                         (long)mode, winW, winH,
                         bestPlayer.origin.x, bestPlayer.origin.y,
                         bestPlayer.size.width, bestPlayer.size.height];
        CPSSendUDPPacket(kCPSUDPPortSpringBoard, pkt);
        if (modeChanged) {
            CPSLog(@"YT_WATCH", @"mode=%ld win=%.0fx%.0f player=%.0f,%.0f,%.0fx%.0f watchAnc=%d rightScroll=%d inset=%.0f",
                   (long)mode, winW, winH,
                   bestPlayer.origin.x, bestPlayer.origin.y, bestPlayer.size.width, bestPlayer.size.height,
                   hasWatchAncestor ? 1 : 0, rightUpNextScroll ? 1 : 0, gYTRightScrollExtraInset);
        }
    } else if (gYTWatchPollTimer && (now - gYTWatchLastChangeTime) > 3.5) {
        // Steady-state backoff: drop polling from 0.35s to 1.5s (>4x fewer CPU wakeups)
        CPSRescheduleYouTubeWatchTimer(1.5);
    }
}

static void CPSSyncYouTubeWatchMonitorTimer(void) {
    if (!gIsYouTube) return;
    BOOL need = (gTweakEnabled && gYTiPadActive && gIsHostedInCarPlay);
    if (need) {
        gYTWatchLastChangeTime = CACurrentMediaTime();
        CPSRescheduleYouTubeWatchTimer(0.35);
        CPSInspectYouTubeWatchLayoutNow();
    } else if (!need && gYTWatchPollTimer) {
        [gYTWatchPollTimer invalidate];
        gYTWatchPollTimer = nil;
        gYTWatchPollInterval = 0.0;
        gYTCachedPlayerView = nil;
        gYTCachedRightScroll = nil;
        gYTRightScrollExtraInset = 0.0;
        CPSRestoreAllYouTubeScrollInsets();
        if (gYTLastWatchMode != 0) {
            gYTLastWatchMode = 0;
            CPSSendUDPPacket(kCPSUDPPortSpringBoard, @"YT_WATCH|0|0|0|0|0|0|0");
        }
    }
}

static void CPSApplyYouTubeTraitsToAllWindows(void) {
    if (!gIsYouTube) return;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)sc;
        CGRect sceneBounds = ws.coordinateSpace.bounds;
        CGFloat sceneW = sceneBounds.size.width;
        if (gIsHostedInCarPlay && gYTiPadActive && sceneBounds.size.width >= 700.0 && sceneBounds.size.height >= 440.0) {
            gYTSceneBounds = CGRectMake(0, 0, sceneBounds.size.width, sceneBounds.size.height);
        }
        for (UIWindow *w in ws.windows) {
            if (w.bounds.size.width > sceneW) sceneW = w.bounds.size.width;
            CPSApplyYouTubeTraitOverridesToObject(w, sceneW);
            if (gIsHostedInCarPlay &&
                sceneBounds.size.width >= 160.0 && sceneBounds.size.height >= 160.0 &&
                (fabs(w.frame.size.width - sceneBounds.size.width) > 2.0 ||
                 fabs(w.frame.size.height - sceneBounds.size.height) > 2.0)) {
                w.frame = CGRectMake(0, 0, sceneBounds.size.width, sceneBounds.size.height);
            }
            if ([w respondsToSelector:@selector(traitCollectionDidChange:)]) {
                [w setNeedsLayout];
            }
        }
        CPSApplyYouTubeTraitOverridesToObject(ws, sceneW);
    }
    CPSSyncYouTubeWatchMonitorTimer();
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
                        else if ([part hasPrefix:@"sbGen="]) {
                            uint32_t newGen = (uint32_t)strtoul([[part substringFromIndex:6] UTF8String], NULL, 10);
                            if (newGen != 0 && newGen != gLastSpringBoardGen) {
                                gLastSpringBoardGen = newGen;
                                CPSResetUploadedIconKeys();
                            }
                        }
                    }
                    if (gIsYouTube) {
                        gYTiPadActive = CPSReadSyncYTiPadDarwinState();
                        CPSInstallYouTubeIPadHookIfNeeded();
                        CPSApplyYouTubeTraitsToAllWindows();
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
                        if (gIsVietMapProcess && CPSIsHUDCollectorActiveNow() && gVMLastAuthoritativeAlertTS > 0) {
                            CPSPublishVietMapHUDSnapshot(YES);
                        }
                    }
                } else if ([msg isEqualToString:@"CARPLAY_HOSTED|1"]) {
                    gIsHostedInCarPlay = YES;
                    gDeepFrozen = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                    if (gIsYouTube) {
                        gYTiPadActive = CPSReadSyncYTiPadDarwinState();
                        CPSInstallYouTubeIPadHookIfNeeded();
                        CPSApplyYouTubeTraitsToAllWindows();
                    }
                } else if ([msg isEqualToString:@"CARPLAY_HOSTED|0"]) {
                    gIsHostedInCarPlay = NO;
                    CPSApplyDisplayLinkAndFreezeState();
                    if (gIsYouTube) {
                        gYTRightScrollExtraInset = 0.0;
                        CPSSyncYouTubeWatchMonitorTimer();
                    }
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
                } else if ([msg hasPrefix:@"THERMAL|"]) {
                    NSInteger lvl = [[msg substringFromIndex:8] integerValue];
                    if (gThermalLevel != lvl) {
                        gThermalLevel = lvl;
                        CPSApplyDisplayLinkAndFreezeState();
                    }
                } else if ([msg isEqualToString:@"YT_IPAD|1"]) {
                    gYTiPadActive = YES;
                    CPSInstallYouTubeIPadHookIfNeeded();
                    CPSApplyYouTubeTraitsToAllWindows();
                } else if ([msg isEqualToString:@"YT_IPAD|0"]) {
                    gYTiPadActive = NO;
                    gYTRightScrollExtraInset = 0.0;
                    CPSApplyYouTubeTraitsToAllWindows();
                } else if ([msg hasPrefix:@"YT_INSET|"]) {
                    gYTRightScrollExtraInset = MAX(0.0, [[msg substringFromIndex:9] doubleValue]);
                    if (gIsYouTube) {
                        gYTWatchLastChangeTime = CACurrentMediaTime();
                        CPSInspectYouTubeWatchLayoutNow();
                    }
                } else if ([msg isEqualToString:@"CAM_ARM_RESUME"]) {
                    gWasPlayingBeforeCam = CPSIsMediaPlayingNow();
                    gArmedCameraResume = YES;
                } else if ([msg isEqualToString:@"CAM_RESUME"]) {
                    CPSHandleCameraReturnResume();
                } else if ([msg isEqualToString:@"LOW_MEM"]) {
                    [[NSURLCache sharedURLCache] removeAllCachedResponses];
                    CPSResetUploadedIconKeys();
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

// 0. True YouTube iPad Idiom & Trait Propagation (ONLY active in YouTube while CarPlay/Simulator iPad mode is ON)
%hook UIDevice

- (UIUserInterfaceIdiom)userInterfaceIdiom {
    if (gIsYouTube && gYTiPadActive) {
        return UIUserInterfaceIdiomPad;
    }
    return %orig;
}

- (NSString *)model {
    if (gIsYouTube && gYTiPadActive) {
        return @"iPad";
    }
    return %orig;
}

- (NSString *)localizedModel {
    if (gIsYouTube && gYTiPadActive) {
        return @"iPad";
    }
    return %orig;
}

%end

%hook UIWindow

- (void)makeKeyAndVisible {
    if (gIsYouTube && gYTiPadActive) {
        CPSApplyYouTubeTraitOverridesToObject(self, self.bounds.size.width);
    }
    %orig;
}

- (void)setWindowScene:(UIWindowScene *)windowScene {
    %orig;
    if (gIsYouTube && gYTiPadActive) {
        CPSApplyYouTubeTraitOverridesToObject(windowScene, self.bounds.size.width);
        CPSApplyYouTubeTraitOverridesToObject(self, self.bounds.size.width);
    }
}

- (void)setFrame:(CGRect)frame {
    %orig;
    if (gIsYouTube && gYTiPadActive) {
        CPSApplyYouTubeTraitOverridesToObject(self, frame.size.width);
    }
}

- (void)setBounds:(CGRect)bounds {
    %orig;
    if (gIsYouTube && gYTiPadActive) {
        CPSApplyYouTubeTraitOverridesToObject(self, bounds.size.width);
    }
}

%end

// 1. Smart Audio Mixing: ONLY Navigation apps get MixWithOthers (NEVER force DuckOthers, which
//    causes iOS mediaserverd to permanently attenuate CarPlay music/YouTube volume by ~15 dB while
//    nav apps like Vietmap LIVE / Google Maps stay active in background!).
//    Media apps (YouTube, Spotify...) keep exclusive Playback so Steering-Wheel buttons work natively!
%hook AVAudioSession

- (BOOL)setCategory:(AVAudioSessionCategory)category error:(NSError **)outError {
    if (gTweakEnabled && gAudioMixEnabled && gIsNavApp) {
        if ([category isEqualToString:AVAudioSessionCategorySoloAmbient]) {
            category = AVAudioSessionCategoryAmbient;
        }
        if ([category isEqualToString:AVAudioSessionCategoryPlayback] ||
            [category isEqualToString:AVAudioSessionCategoryAmbient] ||
            [category isEqualToString:AVAudioSessionCategoryPlayAndRecord]) {
            return [self setCategory:category
                         withOptions:AVAudioSessionCategoryOptionMixWithOthers
                               error:outError];
        }
    }
    return %orig(category, outError);
}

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
        }
    }
    return %orig(category, mode, options, outError);
}

%end

// 2. Wireless CarPlay Video Fix + YouTube iPad UIScreen bounds & traitCollection fallback
static __thread BOOL tInScreenTraitHook = NO;
static __thread BOOL tInScreenBoundsHook = NO;

%hook UIScreen

- (CGRect)bounds {
    CGRect orig = %orig;
    if (!gIsYouTube || !gYTiPadActive || !gIsHostedInCarPlay || tInScreenBoundsHook) {
        return orig;
    }
    if (gYTSceneBounds.size.width >= 700.0 && gYTSceneBounds.size.height >= 440.0) {
        tInScreenBoundsHook = YES;
        BOOL isMain = (self == [UIScreen mainScreen]);
        tInScreenBoundsHook = NO;
        if (isMain) {
            return gYTSceneBounds;
        }
    }
    return orig;
}

- (BOOL)isCaptured {
    if (gTweakEnabled && gWirelessFixEnabled && gIsHostedInCarPlay) {
        return NO;
    }
    return %orig;
}

- (UITraitCollection *)traitCollection {
    UITraitCollection *orig = %orig;
    if (!gIsYouTube || !gYTiPadActive || tInScreenTraitHook || !orig) return orig;
    tInScreenTraitHook = YES;
    UITraitCollection *res = orig;
    @try {
        static UITraitCollection *sPadRegTraits = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            sPadRegTraits = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
                [UITraitCollection traitCollectionWithUserInterfaceIdiom:UIUserInterfaceIdiomPad],
                [UITraitCollection traitCollectionWithHorizontalSizeClass:UIUserInterfaceSizeClassRegular],
                [UITraitCollection traitCollectionWithVerticalSizeClass:UIUserInterfaceSizeClassRegular]
            ]];
        });
        if (sPadRegTraits) {
            res = [UITraitCollection traitCollectionWithTraitsFromCollections:@[orig, sPadRegTraits]];
        }
    } @catch (__unused NSException *e) {
        res = orig;
    }
    tInScreenTraitHook = NO;
    return res;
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
    if (!gIsVietMapProcess && CPSIsHUDCollectorActiveNow()) {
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
        if (CPSShouldDeepFreezeNavNow()) {
            dl.paused = YES;
        } else if (gIsHostedInCarPlay && gFPSCapEnabled) {
            float fps = CPSEffectiveTargetFPS();
            if (@available(iOS 15.0, *)) {
                dl.preferredFrameRateRange = CAFrameRateRangeMake(12.0f, fps, fps);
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
    if (CPSShouldDeepFreezeNavNow()) {
        return;
    }
    %orig;
    __weak CLLocationManager *weakLM = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CLLocation *loc = weakLM.location;
        if (loc) {
            CPSMaybeEmitGPSCoordinateForWeather(loc);
        }
    });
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

// 6. Traffic Alert HUD Audio & Notification Collectors (only active in non-VietMap HUD apps like Waze/GOFA fallback)
%hook AVSpeechSynthesizer

- (void)speakUtterance:(AVSpeechUtterance *)utterance {
    if (!gIsVietMapProcess && CPSIsHUDCollectorActiveNow() && utterance) {
        NSString *s = utterance.speechString;
        if (!s.length && [utterance respondsToSelector:@selector(attributedSpeechString)]) {
            s = utterance.attributedSpeechString.string;
        }
        if (s.length) {
            CPSParseAndEmitTrafficText(s, @"TTS");
        }
    }
    %orig;
}

%end

%hook AVAudioPlayer

- (BOOL)play {
    if (!gIsVietMapProcess && CPSIsHUDCollectorActiveNow()) {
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
    if (!gIsVietMapProcess && CPSIsHUDCollectorActiveNow() && request.content) {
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

static BOOL gClientRuntimeActivated = NO;

static BOOL CPSReadCarPlayActiveDarwinState(void) {
    int tok = -1;
    BOOL active = NO;
    if (notify_register_check(kCPSDarwinCarPlayActive, &tok) == NOTIFY_STATUS_OK && tok != -1) {
        uint64_t val = 0;
        if (notify_get_state(tok, &val) == NOTIFY_STATUS_OK) {
            active = (val == 1);
        }
        notify_cancel(tok);
    }
    return active;
}

static void CPSActivateClientRuntimeIfNeeded(void) {
    if (gClientRuntimeActivated) return;
    gClientRuntimeActivated = YES;

    CPSStartClientUDPBridge();
    CPSSyncHUDCollectorTimer();
    if (gIsYouTube) {
        CPSInstallYouTubeIPadHookIfNeeded();
        CPSApplyYouTubeTraitsToAllWindows();
    }
    if (gIsHUDCandidate) {
        CPSInstallDynamicCarPlayHUDHooksIfNeeded();
    }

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
    if (gIsNavApp) {
        [nc addObserverForName:UISceneDidActivateNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            CPSApplyDisplayLinkAndFreezeState();
        }];
        [nc addObserverForName:UISceneWillEnterForegroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            CPSApplyDisplayLinkAndFreezeState();
        }];
    }
    if (gIsVietMapProcess) {
        [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            gVMUpcomingAlerts = nil;
            gVMStickyAlerts = nil;
            gVMAdvanceLaneSpec = nil;
            gVMOverlayLaneSpec = nil;
            gHUDLastSpeed = -1;
            gHUDLastLimit = -1;
            CPSPublishVietMapHUDSnapshot(YES);
        }];
    }

    static int sClientPrefsTok = 0;
    notify_register_dispatch(kCPSDarwinPrefsChanged, &sClientPrefsTok, dispatch_get_main_queue(), ^(__unused int t) {
        CPSQueryPrefsFromSpringBoard();
    });
}

%ctor {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    NSString *path = [[NSBundle mainBundle] bundlePath];
    if (!bid.length || !path.length) return;

    // Never inject into .appex extensions (Live Activities / Widgets / Share — strict 30MB iOS Jetsam ceiling!)
    if ([path containsString:@".appex"]) {
        return;
    }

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
    gIsVietMapProcess = [bid.lowercaseString containsString:@"vietmap"];
    gIsYouTube = [bid isEqualToString:@"com.google.ios.youtube"];

    if (gIsYouTube) {
        // Read authoritative Darwin state synchronously BEFORE main()/UIApplicationMain runs
        gYTiPadActive = CPSReadSyncYTiPadDarwinState();
    }

    %init(CLIENT_HOOKS);
    if (gIsYouTube) {
        CPSInstallYouTubeIPadHookIfNeeded();
    }
    if (gIsHUDCandidate) {
        CPSInstallDynamicCarPlayHUDHooksIfNeeded();
        _dyld_register_func_for_add_image(CPSOnDyldImageLoaded);
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        // Zero-Idle: normal user apps skip UDP sockets, dispatch queues, and keyboard observers
        // until CarPlay/Simulator is actually active. YouTube & HUD apps activate immediately.
        if (gIsYouTube || gIsHUDCandidate || CPSReadCarPlayActiveDarwinState()) {
            CPSActivateClientRuntimeIfNeeded();
        }

        static int sCarPlayActiveTok = 0, sYTiPadTok = 0;
        notify_register_dispatch(kCPSDarwinCarPlayActive, &sCarPlayActiveTok, dispatch_get_main_queue(), ^(__unused int t) {
            if (CPSReadCarPlayActiveDarwinState()) {
                CPSActivateClientRuntimeIfNeeded();
                CPSQueryPrefsFromSpringBoard();
            } else if (gClientRuntimeActivated) {
                CPSQueryPrefsFromSpringBoard();
            }
        });
        if (gIsYouTube) {
            notify_register_dispatch(kCPSDarwinYTiPadState, &sYTiPadTok, dispatch_get_main_queue(), ^(__unused int t) {
                gYTiPadActive = CPSReadSyncYTiPadDarwinState();
                CPSInstallYouTubeIPadHookIfNeeded();
                CPSApplyYouTubeTraitsToAllWindows();
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                CPSInstallYouTubeIPadHookIfNeeded();
                CPSApplyYouTubeTraitsToAllWindows();
                CGSize wsz = CGSizeZero;
                NSInteger hCls = -1, vCls = -1, wIdiom = -1;
                for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                    if ([sc isKindOfClass:[UIWindowScene class]]) {
                        UIWindow *kw = ((UIWindowScene *)sc).windows.firstObject;
                        if (kw) {
                            wsz = kw.bounds.size;
                            hCls = (NSInteger)kw.traitCollection.horizontalSizeClass;
                            vCls = (NSInteger)kw.traitCollection.verticalSizeClass;
                            wIdiom = (NSInteger)kw.traitCollection.userInterfaceIdiom;
                            break;
                        }
                    }
                }
                CPSLog(@"YT_IPAD", @"YouTube client state: active=%d devIdiom=%ld winIdiom=%ld ytUtils=%d win=%.0fx%.0f hCls=%ld vCls=%ld",
                       gYTiPadActive ? 1 : 0, (long)[UIDevice currentDevice].userInterfaceIdiom, (long)wIdiom,
                       gYTHookedCommonUtils ? 1 : 0, wsz.width, wsz.height, (long)hCls, (long)vCls);
            });
        }

        if (gIsHUDCandidate) {
            // Re-run dynamic hook installer after 2.0s in case Flutter/CarPlay frameworks loaded lazily
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                CPSInstallDynamicCarPlayHUDHooksIfNeeded();
                CPSLog(@"HUD_CLIENT", @"Attached authoritative HUD collector to %@ (port=%u vmHandler=%d vmMain=%d vmCar=%d codec=%d cp=%d ud=%d)",
                       gMyBundleID, gClientListenPort,
                       gVMChannelHandlerInstalled ? 1 : 0,
                       gVMMainChannelBound ? 1 : 0,
                       gVMCarChannelBound ? 1 : 0,
                       (gOrigStdDecodeCall != NULL) ? 1 : 0,
                       (gOrigCPShowAlert != NULL) ? 1 : 0,
                       (gOrigUDSetObject != NULL) ? 1 : 0);
            });
        }
    });
}
