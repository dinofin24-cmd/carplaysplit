#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// 16 configurable Vietnamese QCVN traffic warning sign categories (all ON by default: 0xFFFF)
typedef NS_ENUM(NSUInteger, CPSHUDSignType) {
    CPSHUDSignNextSpeed       = 0,  // Giới hạn tốc độ phía trước
    CPSHUDSignCameraSpeed     = 1,  // Camera và kiểm soát tốc độ
    CPSHUDSignUrbanArea       = 2,  // Khu dân cư
    CPSHUDSignNoOvertaking    = 3,  // Cấm vượt
    CPSHUDSignNoStopPark      = 4,  // Cấm dừng đỗ
    CPSHUDSignNoLeftTurn      = 5,  // Cấm rẽ trái
    CPSHUDSignEmergencyCamera = 6,  // Làn khẩn cấp / cấm đỗ / camera đèn đỏ
    CPSHUDSignRailway         = 7,  // Đường sắt
    CPSHUDSignTunnel          = 8,  // Hầm
    CPSHUDSignTollStation     = 9,  // Trạm thu phí
    CPSHUDSignRoadsidePOI     = 10, // Tiện ích ven đường
    CPSHUDSignUnclassified    = 11, // Biển chưa phân loại
    CPSHUDSignNoParking       = 12, // Cấm đỗ
    CPSHUDSignNoRightTurn     = 13, // Cấm rẽ phải
    CPSHUDSignNoUTurn         = 14, // Cấm quay đầu
    CPSHUDSignNoStraight      = 15, // Cấm đi thẳng
};

static const NSUInteger kCPSHUDSignTotalCount = 16;
static const uint32_t   kCPSHUDSignMaskAll    = 0xFFFFu;

static inline uint32_t CPSHUDSignBit(CPSHUDSignType type) {
    return ((NSUInteger)type < kCPSHUDSignTotalCount) ? (1u << (uint32_t)type) : 0u;
}

static inline NSUInteger CPSHUDSignEnabledCount(uint32_t mask) {
    uint32_t v = mask & kCPSHUDSignMaskAll;
    NSUInteger c = 0;
    while (v) {
        c += (v & 1u);
        v >>= 1u;
    }
    return c;
}

/// Exact Vietnamese display title for each of the 16 traffic sign toggles.
NSString *CPSHUDSignDisplayName(CPSHUDSignType type);

/// Canonical alert code string for IPC packets.
NSString *CPSHUDSignCanonicalCode(CPSHUDSignType type);

/// Maps any canonical or legacy alert code (e.g. "cam_redlight", "residential_out") to its 16-sign category.
/// Returns YES if recognized. Sets *outExitVariant = YES for "end of zone" variants (e.g. Hết khu dân cư).
BOOL CPSHUDSignFromAlertCode(NSString *code, CPSHUDSignType *outType, BOOL *outExitVariant);

/// Returns YES if this sign warrants a high-visibility red/orange distance pill (e.g. cameras, prohibitions, railway).
BOOL CPSHUDSignUsesUrgentDistancePill(CPSHUDSignType type);

/// Renders a crisp, cached vector QCVN sign image at device scale.
/// @param hudCircularStyle YES renders circular QCVN badges for the floating HUD pill; NO renders Settings-list style icons.
UIImage *CPSRenderQCVNSignImage(CPSHUDSignType type,
                                CGFloat pointSize,
                                NSInteger badgeValue,
                                BOOL hudCircularStyle,
                                BOOL exitVariant);

/// Renders the primary large circular QCVN current speed limit badge (e.g. "60", or "--" when limit <= 0).
UIImage *CPSRenderCurrentSpeedLimitSign(NSInteger speedLimit, CGFloat pointSize);
