#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <sys/socket.h>
#import <sys/ioctl.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <notify.h>
#import <rootless.h>

#define kCPSVersionString @"0.6.3"

// ============================================================================
// Rootless-safe Paths & Localhost IPC Ports
// ============================================================================

#define kCPSPreferencesPath       ROOT_PATH_NS(@"/var/mobile/Library/Preferences/com.carplaysplit.preferences.plist")
#define kCPSLogFilePath           ROOT_PATH_NS(@"/var/mobile/Library/Logs/CarPlaySplit.log")
#define kCPSProbeSBPath           ROOT_PATH_NS(@"/var/mobile/Library/Logs/CarPlaySplit_Probe_SpringBoard.txt")
#define kCPSProbeCPPath           ROOT_PATH_NS(@"/var/mobile/Library/Logs/CarPlaySplit_Probe_CarPlayApp.txt")
#define kCPSStandbyCarAssetPath   ROOT_PATH_NS(@"/Library/Application Support/CarPlaySplit/tucson_2025_white.png")
#define kCPSStandbyCustomCarPath  ROOT_PATH_NS(@"/var/mobile/Library/Preferences/com.carplaysplit.standby_car.png")

static const NSInteger kCPSAutoLaunchStandbySentinel = -2;

#define kCPSUDPPortSpringBoard    49821
#define kCPSUDPPortCarPlayApp     49823
#define kCPSIconTCPPortSpringBoard 49825

// Darwin Notification Names
#define kCPSDarwinPrefsChanged    "com.carplaysplit.prefs.changed"
#define kCPSDarwinDebugToggle     "com.carplaysplit.debug.toggle"
#define kCPSDarwinDebugOn         "com.carplaysplit.debug.on"
#define kCPSDarwinDebugOff        "com.carplaysplit.debug.off"
#define kCPSDarwinRuntimeProbe    "com.carplaysplit.runtime.probe"
#define kCPSDarwinKillMaps        "com.carplaysplit.maps.kill"
#define kCPSDarwinHUDTestDemo     "com.carplaysplit.hud.demo"
#define kCPSDarwinYTiPadState     "com.carplaysplit.yt.ipad"
#define kCPSDarwinYTiPadSize      "com.carplaysplit.yt.ipad.size"
#define kCPSDarwinCarPlayActive   "com.carplaysplit.carplay.active"

// ============================================================================
// Core Enums
// ============================================================================

typedef NS_ENUM(NSInteger, CPSLayoutMode) {
    CPSLayoutModeOff = 0,               // Floating controls / HUD only; pass-through to native CarPlay
    CPSLayoutModeSingle = 1,            // Single Phone App (with optional Cinema Full-Screen)
    CPSLayoutModeDualSplit = 2,         // Dual Split: Left UI/Widget + Right UI/Widget
    CPSLayoutModeHybridLeftNative = 3,  // Hybrid Split: Native CarPlay + UI App / Widget
    CPSLayoutModeBento3 = 4,            // Bento 3-Pane: Large Native CarPlay + 2 Stacked Frosted Sapphire Cards
    CPSLayoutModeStandby = 5            // 3D Standby Screen (Tucson 2025 3D + Weather/AQI + Entertainment Slot)
};

typedef NS_ENUM(NSInteger, CPSPresetLayoutStyle) {
    CPSPresetLayoutStyleHybrid = 0,     // 2 Ô: CarPlay gốc + App UI Phone / Thẻ tiện ích
    CPSPresetLayoutStyleDual = 1,       // 2 Ô: Chia đôi 2 App UI Phone / Thẻ tiện ích
    CPSPresetLayoutStyleBento3 = 2      // 3 Ô Bento: 1 Ô lớn CarPlay gốc + 2 Ô xếp dọc bên cạnh
};

typedef NS_ENUM(NSInteger, CPSPresetSlotKind) {
    CPSPresetSlotNativeApp = 0,         // App CarPlay gốc
    CPSPresetSlotUIPhoneApp = 1,        // App UI Phone
    CPSPresetSlotInfoWidget = 2,        // Thẻ Thông Tin (Giờ, Dương/Âm lịch, Thời tiết, Nhiệt độ iPhone)
    CPSPresetSlotMusicWidget = 3        // Thẻ Nhạc (Now Playing + Điều khiển phát nhạc)
};

typedef NS_OPTIONS(uint32_t, CPSInfoFieldMask) {
    CPSInfoFieldClock24h     = (1u << 0),
    CPSInfoFieldSolarDate    = (1u << 1),
    CPSInfoFieldLunarDate    = (1u << 2),
    CPSInfoFieldWeather      = (1u << 3),
    CPSInfoFieldPhoneThermal = (1u << 4),
};
static const uint32_t kCPSInfoFieldMaskAll = 0x1Fu;

typedef NS_ENUM(NSInteger, CPSPaneSide) {
    CPSPaneSideLeft = 0,
    CPSPaneSideRight = 1,
    CPSPaneSideBottom = 2
};

typedef NS_ENUM(NSInteger, CPSScalingMode) {
    CPSScalingModeNativeResize = 0,     // Resize FBScene logical frame (crisp text + @3x VRAM capped)
    CPSScalingModeAspectScale = 1       // Fallback aspect scale for fixed-layout apps
};

typedef NS_ENUM(NSInteger, CPSCinemaZoomMode) {
    CPSCinemaZoomFit100 = 0,
    CPSCinemaZoomFill115 = 1,
    CPSCinemaZoomUltra128 = 2
};

typedef NS_ENUM(NSInteger, CPSDockPosition) {
    CPSDockPositionLeft = 0,            // Default: Vertical Dock on Left edge
    CPSDockPositionRight = 1,           // Vertical Dock on Right edge
    CPSDockPositionTop = 2,             // Horizontal Dock on Top edge
    CPSDockPositionBottom = 3           // Horizontal Dock on Bottom edge
};

typedef NS_ENUM(NSInteger, CPSHUDSource) {
    CPSHUDSourceAuto = 0,               // Auto-detect Vietmap LIVE / GOFA / Waze
    CPSHUDSourceVietmap = 1,            // Vietmap LIVE
    CPSHUDSourceGOFA = 2,               // GOFA
    CPSHUDSourceWaze = 3                // Waze
};

// ============================================================================
// Socket Non-Blocking Helper (ARM64-safe, avoids variadic fcntl hook issues)
// ============================================================================

static inline void CPSSetSocketNonBlockingSafe(int fd) {
    if (fd < 0) return;
    int one = 1;
    ioctl(fd, FIONBIO, &one);
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 50000;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

static inline void CPSSendUDPPacket(uint16_t port, NSString *packet) {
    if (!packet.length) return;
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    CPSSetSocketNonBlockingSafe(fd);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    NSData *d = [packet dataUsingEncoding:NSUTF8StringEncoding];
    if (d.length > 1380) d = [d subdataWithRange:NSMakeRange(0, 1380)];
    sendto(fd, d.bytes, d.length, MSG_DONTWAIT, (const struct sockaddr *)&addr, sizeof(addr));
    close(fd);
}

// ============================================================================
// Safe Dynamic ObjC Invocation Helpers (SafeMode-proof across iOS 15–26)
// ============================================================================

static inline id CPSSafeInvoke(id target, NSString *selName) {
    if (!target || !selName) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

static inline id CPSSafeInvoke1(id target, NSString *selName, id arg1) {
    if (!target || !selName) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(target, sel, arg1);
}

static inline id CPSSafeInvoke2(id target, NSString *selName, id arg1, id arg2) {
    if (!target || !selName) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL, id, id))objc_msgSend)(target, sel, arg1, arg2);
}

static inline id CPSSafeInvoke3(id target, NSString *selName, id arg1, id arg2, id arg3) {
    if (!target || !selName) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)(target, sel, arg1, arg2, arg3);
}

static inline BOOL CPSSafeInvokeBool(id target, NSString *selName, BOOL fallback) {
    if (!target || !selName) return fallback;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return fallback;
    return ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
}

static inline NSInteger CPSSafeInvokeInt(id target, NSString *selName, NSInteger fallback) {
    if (!target || !selName) return fallback;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return fallback;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(target, sel);
}

static inline CGRect CPSSafeInvokeRect(id target, NSString *selName, CGRect fallback) {
    if (!target || !selName) return fallback;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return fallback;
    return ((CGRect (*)(id, SEL))objc_msgSend)(target, sel);
}

static inline void CPSSafeInvokeVoid(id target, NSString *selName) {
    if (!target || !selName) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    ((void (*)(id, SEL))objc_msgSend)(target, sel);
}

static inline void CPSSafeInvokeVoid1(id target, NSString *selName, id arg1) {
    if (!target || !selName) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, arg1);
}

static inline void CPSSafeInvokeVoidBool(id target, NSString *selName, BOOL val) {
    if (!target || !selName) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(target, sel, val);
}

static inline void CPSSafeInvokeVoidInt(id target, NSString *selName, NSInteger val) {
    if (!target || !selName) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, val);
}

static inline void CPSSafeInvokeVoidRect(id target, NSString *selName, CGRect rect) {
    if (!target || !selName) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    ((void (*)(id, SEL, CGRect))objc_msgSend)(target, sel, rect);
}

static inline BOOL CPSIsNavigationBundleID(NSString *bid) {
    if (!bid.length) return NO;
    NSString *low = bid.lowercaseString;
    return ([low isEqualToString:@"com.waze.iphone"] ||
            [low isEqualToString:@"com.google.maps"] ||
            [low isEqualToString:@"com.apple.maps"] ||
            [low containsString:@"waze"] ||
            [low containsString:@"vietmap"] ||
            [low containsString:@"gofa"] ||
            [low containsString:@"aimap"] ||
            [low containsString:@"navitel"] ||
            [low containsString:@"sygic"] ||
            [low containsString:@"here.mobility"]);
}

static inline BOOL CPSIsMediaBundleID(NSString *bid) {
    if (!bid.length) return NO;
    NSString *low = bid.lowercaseString;
    return ([low containsString:@"youtube"] ||
            [low containsString:@"spotify"] ||
            [low containsString:@"zingmp3"] ||
            [low containsString:@"nhaccuatui"] ||
            [low containsString:@"vlc"] ||
            [low containsString:@"iptv"] ||
            [low containsString:@"torr"] ||
            [low containsString:@"senplayer"] ||
            [low containsString:@"twitch"] ||
            [low containsString:@"tiktok"] ||
            [low containsString:@"ugc.ame"] ||
            [low isEqualToString:@"com.apple.music"] ||
            [low containsString:@"safari"]);
}

static inline BOOL CPSMatchesHUDSource(NSString *bid, CPSHUDSource source) {
    if (!bid.length) return NO;
    NSString *low = bid.lowercaseString;
    BOOL isVM = [low containsString:@"vietmap"];
    BOOL isGF = [low containsString:@"gofa"];
    BOOL isWZ = [low containsString:@"waze"];
    switch (source) {
        case CPSHUDSourceVietmap: return isVM;
        case CPSHUDSourceGOFA:    return isGF;
        case CPSHUDSourceWaze:    return isWZ;
        case CPSHUDSourceAuto:    return (isVM || isGF || isWZ);
    }
    return NO;
}

static inline NSString *CPSShortHUDSourceTag(NSString *bid) {
    NSString *low = bid.lowercaseString ?: @"";
    if ([low containsString:@"vietmap"]) return @"VM";
    if ([low containsString:@"gofa"])    return @"GF";
    if ([low containsString:@"waze"])    return @"WZ";
    return @"GPS";
}

static inline NSString *CPSHUDSourceDisplayName(CPSHUDSource source) {
    switch (source) {
        case CPSHUDSourceVietmap: return @"Vietmap LIVE";
        case CPSHUDSourceGOFA:    return @"GOFA";
        case CPSHUDSourceWaze:    return @"Waze";
        case CPSHUDSourceAuto:    return @"Tự động (VM/GF/WZ)";
    }
    return @"Tự động";
}

/// Unified filter: ONLY real installed, non-hidden iPhone Home Screen apps
/// (never injects virtual CarPlay-only/OEM/system daemons not on the iPhone Home Screen).
static inline NSString *CPSAllowedHomeScreenBundleIDFromProxy(id proxy, NSSet<NSString *> *excludedSet) {
    if (!proxy) return nil;
    NSString *bid = CPSSafeInvoke(proxy, @"applicationIdentifier");
    if (![bid isKindOfClass:[NSString class]] || !bid.length) return nil;
    if ([bid isEqualToString:@"com.carplaysplit.app"]) return nil;
    if (excludedSet && [excludedSet containsObject:bid]) return nil;
    if (!CPSSafeInvokeBool(proxy, @"isInstalled", YES)) return nil;
    if (CPSSafeInvokeBool(proxy, @"isPlaceholder", NO)) return nil;
    if (CPSSafeInvokeBool(proxy, @"isLaunchProhibited", NO)) return nil;
    if (CPSSafeInvokeBool(proxy, @"isRestricted", NO)) return nil;

    NSArray *tags = CPSSafeInvoke(proxy, @"appTags");
    if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) return nil;

    if ([bid hasPrefix:@"com.apple."]) {
        BOOL allowAppleHomeApp = ([bid isEqualToString:@"com.apple.Maps"] ||
                                  [bid isEqualToString:@"com.apple.mobilesafari"] ||
                                  [bid isEqualToString:@"com.apple.Music"] ||
                                  [bid isEqualToString:@"com.apple.MobileSMS"] ||
                                  [bid isEqualToString:@"com.apple.mobilephone"] ||
                                  [bid isEqualToString:@"com.apple.mobilecal"] ||
                                  [bid isEqualToString:@"com.apple.podcasts"] ||
                                  [bid isEqualToString:@"com.apple.iBooks"]);
        if (!allowAppleHomeApp) return nil;
    }

    return bid;
}
