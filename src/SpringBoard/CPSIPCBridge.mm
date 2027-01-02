#import "CPSIPCBridge.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"
#import "CPSTrafficHUDView.h"
#import "CPSBentoWidgetCardView.h"

@interface CPSIPCBridge ()
@property (nonatomic, assign) int listenFD;
@property (nonatomic, strong) dispatch_queue_t udpQueue;
@property (nonatomic, strong) dispatch_source_t readSource;
@property (nonatomic, assign) int iconListenFD;
@property (nonatomic, strong) dispatch_queue_t iconQueue;
@property (nonatomic, strong) dispatch_source_t iconAcceptSource;
@property (nonatomic, assign) uint32_t sbBootToken;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *clientPorts;
@end

@implementation CPSIPCBridge

+ (instancetype)sharedInstance {
    static CPSIPCBridge *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPSIPCBridge alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenFD = -1;
        _iconListenFD = -1;
        _sbBootToken = (arc4random() | 1u);
        _clientPorts = [NSMutableDictionary dictionary];
        _udpQueue = dispatch_queue_create("com.carplaysplit.ipc.udp", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_attr_t iconAttr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _iconQueue = dispatch_queue_create("com.carplaysplit.ipc.icon", iconAttr);
    }
    return self;
}

- (void)start {
    if (self.listenFD < 0) {
        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        if (fd < 0) {
            CPSLog(@"IPC", @"Failed to create SpringBoard UDP socket");
        } else {
            int reuse = 1;
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
            CPSSetSocketNonBlockingSafe(fd);

            struct sockaddr_in addr;
            memset(&addr, 0, sizeof(addr));
            addr.sin_family = AF_INET;
            addr.sin_port = htons(kCPSUDPPortSpringBoard);
            addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

            if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
                CPSLog(@"IPC", @"Failed to bind UDP port %d", kCPSUDPPortSpringBoard);
                close(fd);
            } else {
                self.listenFD = fd;
                self.readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, self.udpQueue);
                __weak typeof(self) weakSelf = self;
                dispatch_source_set_event_handler(self.readSource, ^{
                    [weakSelf drainPendingPackets];
                });
                dispatch_resume(self.readSource);
                CPSLog(@"IPC", @"SpringBoard UDP IPC bridge listening on 127.0.0.1:%d", kCPSUDPPortSpringBoard);
            }
        }
    }

    [self startIconTCPListenerIfNeeded];
}

- (void)startIconTCPListenerIfNeeded {
    if (self.iconListenFD >= 0) return;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return;

    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    CPSSetSocketNonBlockingSafe(fd);

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kCPSIconTCPPortSpringBoard);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 8) != 0) {
        CPSLog(@"IPC", @"Failed to bind/listen icon TCP port %d", kCPSIconTCPPortSpringBoard);
        close(fd);
        return;
    }

    self.iconListenFD = fd;
    self.iconAcceptSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, self.iconQueue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(self.iconAcceptSource, ^{
        [weakSelf drainPendingIconConnections];
    });
    dispatch_resume(self.iconAcceptSource);
    CPSLog(@"IPC", @"SpringBoard HUD icon TCP cache listening on 127.0.0.1:%d", kCPSIconTCPPortSpringBoard);
}

static BOOL CPSReadExactBytes(int fd, uint8_t *dst, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t n = recv(fd, dst + got, len - got, 0);
        if (n <= 0) return NO;
        got += (size_t)n;
    }
    return YES;
}

- (void)drainPendingIconConnections {
    while (YES) {
        struct sockaddr_in peer;
        socklen_t plen = sizeof(peer);
        int cfd = accept(self.iconListenFD, (struct sockaddr *)&peer, &plen);
        if (cfd < 0) break;

        // Strictly loopback only
        if (peer.sin_addr.s_addr != htonl(INADDR_LOOPBACK)) {
            close(cfd);
            continue;
        }

        int zero = 0, one = 1;
        ioctl(cfd, FIONBIO, &zero);
        setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        struct timeval tv;
        tv.tv_sec = 1;
        tv.tv_usec = 500000;
        setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

        // Header: 16-byte lowercase ASCII hex iconKey + 4-byte big-endian uint32 pngLen
        uint8_t hdr[20];
        if (!CPSReadExactBytes(cfd, hdr, sizeof(hdr))) {
            close(cfd);
            continue;
        }

        BOOL validHex = YES;
        for (int i = 0; i < 16; i++) {
            uint8_t c = hdr[i];
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
                validHex = NO;
                break;
            }
        }
        uint32_t pngLen = ((uint32_t)hdr[16] << 24) | ((uint32_t)hdr[17] << 16) |
                          ((uint32_t)hdr[18] << 8)  | ((uint32_t)hdr[19]);
        if (!validHex || pngLen < 64 || pngLen > 131072) {
            close(cfd);
            continue;
        }

        NSMutableData *pngData = [NSMutableData dataWithLength:pngLen];
        if (!pngData || !CPSReadExactBytes(cfd, (uint8_t *)pngData.mutableBytes, pngLen)) {
            close(cfd);
            continue;
        }
        close(cfd);

        NSString *iconKey = [[NSString alloc] initWithBytes:hdr length:16 encoding:NSASCIIStringEncoding];
        if (!iconKey.length) continue;

        // Decode & downsample off main thread via ImageIO (<=140px, bounded NSCache)
        if ([CPSTrafficHUDView storeOriginalPNGData:pngData forIconKey:iconKey]) {
            CPSLog(@"HUD_ICON", @"Cached VietMap PNG key=%@ (%uB)", iconKey, pngLen);
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveHUDIconKey:)]) {
                    [self.delegate ipcBridgeDidReceiveHUDIconKey:iconKey];
                }
            });
        } else {
            CPSLog(@"HUD_ICON", @"Failed decoding VietMap PNG key=%@ (%uB)", iconKey, pngLen);
        }
    }
}

- (void)drainPendingPackets {
    char buf[1600];
    struct sockaddr_in sender;
    socklen_t slen = sizeof(sender);

    while (YES) {
        ssize_t n = recvfrom(self.listenFD, buf, sizeof(buf) - 1, MSG_DONTWAIT, (struct sockaddr *)&sender, &slen);
        if (n <= 0) break;
        buf[n] = '\0';
        NSString *msg = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
        if (msg.length) {
            [self handlePacket:msg fromAddr:sender];
        }
    }
}

static CGRect CPSParseRectString(NSString *s) {
    NSArray<NSString *> *p = [s componentsSeparatedByString:@","];
    if (p.count != 4) return CGRectZero;
    return CGRectMake([p[0] doubleValue], [p[1] doubleValue], [p[2] doubleValue], [p[3] doubleValue]);
}

- (void)handlePacket:(NSString *)msg fromAddr:(struct sockaddr_in)sender {
    if ([msg hasPrefix:@"LOG|"]) {
        CPSLogAppendRawLine([msg substringFromIndex:4]);
        return;
    }

    NSArray<NSString *> *parts = [msg componentsSeparatedByString:@"|"];
    if (!parts.count) return;
    NSString *cmd = parts[0];

    if ([cmd isEqualToString:@"PREFS?"] && parts.count >= 2) {
        NSString *bid = parts[1];
        uint16_t clientPort = (parts.count >= 3) ? (uint16_t)[parts[2] intValue] : 0;
        if (bid.length && clientPort > 1024) {
            @synchronized (self.clientPorts) {
                self.clientPorts[bid] = @(clientPort);
            }
        }

        CPSPreferences *prefs = [CPSPreferences sharedInstance];
        BOOL hosted = [self.delegate respondsToSelector:@selector(ipcBridgeIsBundleIDHosted:)]
            ? [self.delegate ipcBridgeIsBundleIDHosted:bid] : NO;
        BOOL freezeMap = [self.delegate respondsToSelector:@selector(ipcBridgeShouldFreezeNavBundleID:)]
            ? [self.delegate ipcBridgeShouldFreezeNavBundleID:bid] : NO;

        NSString *reply = [NSString stringWithFormat:
            @"PREFS!|enabled=%d|hosted=%d|freezeMap=%d|audioMix=%d|wirelessFix=%d|fpsCap=%d|ytIPad=%d|onCarKB=%d|hudOn=%d|hudSrc=%ld|hudDbg=%d|sbGen=%u",
            prefs.enabled ? 1 : 0,
            hosted ? 1 : 0,
            freezeMap ? 1 : 0,
            prefs.smartAudioMixEnabled ? 1 : 0,
            prefs.wirelessAndCameraFixEnabled ? 1 : 0,
            prefs.gpu3xThermalCapEnabled ? 1 : 0,
            prefs.youtubeIPad2ColEnabled ? 1 : 0,
            prefs.onCarKeyboardEnabled ? 1 : 0,
            prefs.hudEnabled ? 1 : 0,
            (long)prefs.hudSource,
            prefs.hudDebugLogEnabled ? 1 : 0,
            self.sbBootToken];

        NSData *rd = [reply dataUsingEncoding:NSUTF8StringEncoding];
        sendto(self.listenFD, rd.bytes, rd.length, MSG_DONTWAIT, (const struct sockaddr *)&sender, sizeof(sender));
        return;
    }

    if ([cmd isEqualToString:@"CP_METRICS"] && parts.count >= 6) {
        CGRect contentFrame = CPSParseRectString(parts[1]);
        CGRect fullBounds = CPSParseRectString(parts[2]);
        BOOL dockRight = [parts[3] boolValue];
        BOOL wireless = [parts[4] boolValue];
        NSString *screenID = parts[5];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveCarPlayMetricsContentFrame:fullBounds:dockRight:wireless:screenID:)]) {
                [self.delegate ipcBridgeDidReceiveCarPlayMetricsContentFrame:contentFrame
                                                                  fullBounds:fullBounds
                                                                   dockRight:dockRight
                                                                    wireless:wireless
                                                                    screenID:screenID];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"CP_SCREEN_UNAVAILABLE"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveCarPlayScreenUnavailable)]) {
                [self.delegate ipcBridgeDidReceiveCarPlayScreenUnavailable];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"CP_SCREEN_RETURN"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveCarPlayScreenReturn)]) {
                [self.delegate ipcBridgeDidReceiveCarPlayScreenReturn];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"CP_NATIVE_APPS"] && parts.count >= 2) {
        NSString *csv = parts[1];
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (NSString *raw in [csv componentsSeparatedByString:@","]) {
            NSString *b = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (b.length) [set addObject:b];
        }
        if (set.count > 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveNativeCarPlayApps:)]) {
                    [self.delegate ipcBridgeDidReceiveNativeCarPlayApps:[set copy]];
                }
            });
        }
        return;
    }

    if ([cmd isEqualToString:@"CP_NATIVE_STATE"] && parts.count >= 2) {
        BOOL showing = [parts[1] boolValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveNativeCarPlayShowingApp:)]) {
                [self.delegate ipcBridgeDidReceiveNativeCarPlayShowingApp:showing];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"CP_NATIVE_LAUNCH_FAIL"] && parts.count >= 2) {
        NSString *bid = parts[1];
        if (bid.length) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveNativeLaunchFailureForBundleID:)]) {
                    [self.delegate ipcBridgeDidReceiveNativeLaunchFailureForBundleID:bid];
                }
            });
        }
        return;
    }

    if ([cmd isEqualToString:@"YT_WATCH"] && parts.count >= 8) {
        NSInteger mode = [parts[1] integerValue];
        CGSize wsz = CGSizeMake([parts[2] doubleValue], [parts[3] doubleValue]);
        CGRect pr = CGRectMake([parts[4] doubleValue], [parts[5] doubleValue],
                               [parts[6] doubleValue], [parts[7] doubleValue]);
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveYouTubeWatchState:windowSize:playerRect:)]) {
                [self.delegate ipcBridgeDidReceiveYouTubeWatchState:mode windowSize:wsz playerRect:pr];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"KB_FOCUS"] && parts.count >= 3) {
        NSString *bid = parts[1];
        uint16_t port = (uint16_t)[parts[2] intValue];
        NSString *txt = (parts.count >= 4) ? [[parts subarrayWithRange:NSMakeRange(3, parts.count - 3)] componentsJoinedByString:@"|"] : @"";
        if (bid.length && port > 1024) {
            @synchronized (self.clientPorts) {
                self.clientPorts[bid] = @(port);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveKeyboardFocusForBundleID:previewText:)]) {
                [self.delegate ipcBridgeDidReceiveKeyboardFocusForBundleID:bid previewText:txt];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"KB_TEXT"] && parts.count >= 2) {
        NSString *bid = parts[1];
        NSString *txt = (parts.count >= 3) ? [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@"|"] : @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveKeyboardTextUpdateForBundleID:text:)]) {
                [self.delegate ipcBridgeDidReceiveKeyboardTextUpdateForBundleID:bid text:txt];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"KB_BLUR"] && parts.count >= 2) {
        NSString *bid = parts[1];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveKeyboardBlurForBundleID:)]) {
                [self.delegate ipcBridgeDidReceiveKeyboardBlurForBundleID:bid];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"MEDIA_STATE"] && parts.count >= 3) {
        NSString *bid = parts[1];
        BOOL playing = [parts[2] boolValue];
        NSString *title = (parts.count >= 4) ? parts[3] : @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveMediaStateForBundleID:isPlaying:title:)]) {
                [self.delegate ipcBridgeDidReceiveMediaStateForBundleID:bid isPlaying:playing title:title];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"HUD_DATA"] && parts.count >= 6) {
        NSString *bid = parts[1];
        NSInteger speedKmh = [parts[2] integerValue];
        NSInteger speedLimit = [parts[3] integerValue];
        NSString *alertCode = parts[4];
        NSInteger distM = [parts[5] integerValue];
        NSString *alertTitle = (parts.count >= 7) ? parts[6] : @"";
        NSInteger badgeValue = (parts.count >= 8) ? [parts[7] integerValue] : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveHUDDataFromBundleID:speedKmh:speedLimit:alertCode:distanceMeters:badgeValue:alertTitle:)]) {
                [self.delegate ipcBridgeDidReceiveHUDDataFromBundleID:bid
                                                             speedKmh:speedKmh
                                                           speedLimit:speedLimit
                                                            alertCode:alertCode
                                                       distanceMeters:distM
                                                           badgeValue:badgeValue
                                                           alertTitle:alertTitle];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"HUD_LANE"] && parts.count >= 3) {
        NSString *bid = parts[1];
        NSString *spec = parts[2];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveHUDLaneSpec:fromBundleID:)]) {
                [self.delegate ipcBridgeDidReceiveHUDLaneSpec:spec fromBundleID:bid];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"HUD_CLEAR"] && parts.count >= 3) {
        NSString *bid = parts[1];
        NSString *code = parts[2];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveHUDClearAlertCode:fromBundleID:)]) {
                [self.delegate ipcBridgeDidReceiveHUDClearAlertCode:code fromBundleID:bid];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"HUD_SYNC"] && parts.count >= 5) {
        NSString *bid = parts[1];
        NSInteger speedKmh = [parts[2] integerValue];
        NSInteger speedLimit = [parts[3] integerValue];
        NSString *alertsSpec = parts[4];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(ipcBridgeDidReceiveHUDSyncFromBundleID:speedKmh:speedLimit:alertsSpec:)]) {
                [self.delegate ipcBridgeDidReceiveHUDSyncFromBundleID:bid
                                                             speedKmh:speedKmh
                                                           speedLimit:speedLimit
                                                           alertsSpec:alertsSpec];
            }
        });
        return;
    }

    if ([cmd isEqualToString:@"GPS_LOC"] && parts.count >= 3) {
        double lat = [parts[1] doubleValue];
        double lon = [parts[2] doubleValue];
        [[CPSWeatherService sharedInstance] updateCoordinateLatitude:lat longitude:lon];
        return;
    }
}

- (void)sendCommand:(NSString *)cmd toBundleID:(NSString *)bundleID {
    if (!cmd.length || !bundleID.length) return;
    NSNumber *portNum = nil;
    @synchronized (self.clientPorts) {
        portNum = self.clientPorts[bundleID];
    }
    if (portNum.unsignedShortValue > 1024) {
        CPSSendUDPPacket(portNum.unsignedShortValue, cmd);
    }
}

- (void)broadcastCommandToAllClients:(NSString *)cmd {
    if (!cmd.length) return;
    NSArray<NSNumber *> *ports = nil;
    @synchronized (self.clientPorts) {
        ports = [self.clientPorts allValues];
    }
    for (NSNumber *p in ports) {
        if (p.unsignedShortValue > 1024) {
            CPSSendUDPPacket(p.unsignedShortValue, cmd);
        }
    }
}

- (void)sendHybridStateToCarPlayApp:(BOOL)hybridActive splitRatio:(CGFloat)ratio nativeOnRight:(BOOL)nativeOnRight {
    NSString *pkt = [NSString stringWithFormat:@"SB_HYBRID|%d|%.3f|%d",
                     hybridActive ? 1 : 0, ratio, nativeOnRight ? 1 : 0];
    CPSSendUDPPacket(kCPSUDPPortCarPlayApp, pkt);
}

- (void)sendDockInsetsToCarPlayApp:(UIEdgeInsets)insets {
    NSString *pkt = [NSString stringWithFormat:@"SB_DOCK_INSET|%.1f|%.1f|%.1f|%.1f",
                     insets.left, insets.top, insets.right, insets.bottom];
    CPSSendUDPPacket(kCPSUDPPortCarPlayApp, pkt);
}

- (void)sendLaunchNativeAppToCarPlayApp:(NSString *)bundleID {
    if (!bundleID.length) return;
    CPSSendUDPPacket(kCPSUDPPortCarPlayApp, [@"SB_LAUNCH_NATIVE|" stringByAppendingString:bundleID]);
}

- (void)requestNativeAppsFromCarPlayApp {
    CPSSendUDPPacket(kCPSUDPPortCarPlayApp, @"SB_REQ_NATIVE_APPS");
}

- (void)sendGoHomeToCarPlayApp {
    CPSSendUDPPacket(kCPSUDPPortCarPlayApp, @"SB_GO_HOME");
}

@end
