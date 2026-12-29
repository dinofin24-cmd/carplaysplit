/*
 * CPSVietMapParser.h
 * CarPlaySplit — Authoritative VietMap Live Flutter Protocol & SHA-256 Alert Parser
 *
 * Portions derived from GMapHUD (MIT License):
 * Copyright (c) 2026 GMapHUD contributors
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CPSVietMapAlertItem : NSObject
/// Canonical CarPlaySplit alert code (e.g. @"next_speed", @"cam_speed", @"emergency_camera", @"urban_area", @"urban_area_out", etc.)
@property (nonatomic, copy) NSString *alertCode;
/// Original VietMap asset name (e.g. @"speed_limit_camera.png", @"khu_dan_cu.png")
@property (nonatomic, copy) NSString *assetName;
/// Numeric badge value (e.g. 60/80 for next_speed, 0 otherwise)
@property (nonatomic, assign) NSInteger badgeValue;
/// Distance in meters (>0 for upcoming alerts, 0 for active sticky signs)
@property (nonatomic, assign) NSInteger distanceMeters;
/// YES when the sign comes from updateStickyAlerts / overlay stickyAlerts (currently in effect)
@property (nonatomic, assign) BOOL isSticky;
/// First 16 lowercase hex chars of SHA-256 for authentic VietMap PNG icon caching (nil when no PNG)
@property (nonatomic, copy, nullable) NSString *iconKey;
/// Transient raw PNG bytes for one-time loopback upload to SpringBoard (cleared immediately after enqueue)
@property (nonatomic, strong, nullable) NSData *pngData;
@end

@interface CPSVietMapLaneSnapshot : NSObject
/// Formatted lane spec for CPSTrafficHUDView (e.g. @"SL:1,S:1,SR:1"), or empty string when cleared
@property (nonatomic, copy) NSString *laneSpec;
/// Countdown distance in meters for advance junction lanes (0 for continuous stretch lanes)
@property (nonatomic, assign) NSInteger distanceMeters;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// Computes lowercase hex SHA-256 of PNG alert bytes (bounded to <= 128 KiB).
NSString * _Nullable CPSVietMapSHA256Hex(NSData *imageData);

/// Looks up VietMap Live asset filename for a 64-char SHA-256 hex digest (46-sign VietMap catalog).
NSString * _Nullable CPSVietMapAssetNameForDigest(NSString *sha256Hex);

/// Parses `updateUpcommingAlerts` or `updateStickyAlerts` array payload into verified CPSVietMapAlertItem objects.
/// Optionally records unknown SHA-256 digests in `unknownDigestsOut` for diagnostics.
NSArray<CPSVietMapAlertItem *> *CPSVietMapParseAlertPayload(id _Nullable payload,
                                                            BOOL isSticky,
                                                            NSMutableArray<NSString *> * _Nullable unknownDigestsOut);

/// Parses `updateMapOverlayData` stickyAlerts field. Returns nil when the overlay patch does not
/// carry a readable replacement list (preserving prior `updateStickyAlerts` state), or an array (possibly empty) to apply.
NSArray<CPSVietMapAlertItem *> * _Nullable CPSVietMapParseOverlayStickyAlerts(id _Nullable payload,
                                                                               NSMutableArray<NSString *> * _Nullable unknownDigestsOut);

/// Extracts numeric `speed` / `speedLimit` patch fields from `updateMapOverlayData` `[patchDict, isReplace]`.
/// Sets `*outHasSpeed`, `*outSpeed` (<0 means cleared/null), `*outHasLimit`, `*outLimit` (<0 means cleared/null), `*outIsReplace`.
BOOL CPSVietMapParseOverlaySpeeds(id _Nullable payload,
                                  BOOL *outHasSpeed,
                                  NSInteger *outSpeed,
                                  BOOL *outHasLimit,
                                  NSInteger *outLimit,
                                  BOOL *outIsReplace);

/// Parses `updateLaneInfo` advance junction payload (`{laneItems: [{imageId, enabled}], distance}`) into a lane spec.
/// Returns nil if payload is invalid; returns a snapshot with empty `laneSpec` if VietMap cleared advance lanes.
CPSVietMapLaneSnapshot * _Nullable CPSVietMapParseAdvanceLanes(id _Nullable payload);

/// Parses `updateMapOverlayData` `laneInfo` bitmask array (`0..511`) into a lane spec.
/// Returns nil if the patch does not touch `laneInfo` (and is not a full replace);
/// returns a snapshot with empty `laneSpec` when lanes are cleared.
CPSVietMapLaneSnapshot * _Nullable CPSVietMapParseOverlayLanes(id _Nullable payload);

/// Converts a single VietMap lane bitmask (1=S, 4=R, 16=U, 64=L, 256=U) into a CarPlaySplit direction string (e.g. @"SL").
NSString *CPSVietMapDirsFromBitmask(NSUInteger mask);

/// Merges upcoming + sticky alerts cleanly (deduping sticky signs already present in upcoming, skipping next_speed == currentSpeedLimit)
/// and serializes up to 3 items into the `HUD_SYNC` payload segment (`code:dist:badge:sticky;...`).
NSString *CPSVietMapSerializeSyncAlerts(NSArray<CPSVietMapAlertItem *> * _Nullable upcoming,
                                        NSArray<CPSVietMapAlertItem *> * _Nullable sticky,
                                        NSInteger currentSpeedLimit);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
