/*
 * CPSVietMapParser.mm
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

#import "CPSVietMapParser.h"
#import <CommonCrypto/CommonDigest.h>
#import <CoreFoundation/CoreFoundation.h>
#include <math.h>

@implementation CPSVietMapAlertItem
@end

@implementation CPSVietMapLaneSnapshot
@end

#pragma mark - Verified VietMap Live Alert Asset SHA-256 Catalog (MIT GMapHUD)

typedef struct {
    __unsafe_unretained NSString *name;
    __unsafe_unretained NSString *sha256;
} CPSVietMapAssetEntry;

// Verified SHA-256 image digests from VietMap Live assets_v2 alert catalog (GMapHUD, MIT License).
static const CPSVietMapAssetEntry kCPSVietMapAssets[] = {
    {@"camera_ai.png",                @"d75fc52734bd3a9e0fd84e999059029afb31d70793085745cc556d89e53c8210"},
    {@"highway_rest_area.png",        @"6587bc096221da7a5304fbb9e577dba78922c6d188eef71368ea97682434c5af"},
    {@"khu_dan_cu.png",               @"72d5f5b15742c8b535545089b917923891b68f49f203be7dd8f0df8aa430ea67"},
    {@"leftAndRightTurnOnly.png",     @"9d591383b87f4e403f8a9ab0ac5a049059340b2f9cdc09a3d3988a6e1f4709af"},
    {@"leftTurnOnly.png",             @"89c4a57e1901ae644fda4c2e0eb6601eadadae1afe3bb81364867937b5a17d7c"},
    {@"limit_80.png",                 @"25f111c8713738ae0dd234c85dc7b6f821b3b8c3e9bfcfa8632306778c36de22"},
    {@"noEntry.png",                  @"53943d0ffd97967a73221792925c456d2f8e7ce5da8ed74817e0036d9474fa5b"},
    {@"noEntryNoLeftTurn.png",        @"4c928a1ab9e4e5307e341f76dc651818be610e608865f664d589b7ee0ee9a8a4"},
    {@"noEntryNoRightTurn.png",       @"fdf5c8213e9bf2d1bc214587909c43f4cf200600abe33055d8a92e767630cff6"},
    {@"noLeftTurn.png",               @"1cd7236828b7a4a2cc35bbe916059ebc10c7d1e166bccef706d1ec4be072c11b"},
    {@"noLeftTurnNoRightTurn.png",    @"777a5308d9e8a7a4864662dc8ece4fe8b002c79db79c4ece4dea7fb3677bd07f"},
    {@"noLeftTurnUTurn.png",          @"2e5e9b963042215a63b37c9af7787ba8d128e0a1bd1addd11c79c027eb520ca1"},
    {@"noRightTurn.png",              @"7d4044d9cfd55d0894ef9f3ce2ff63a6ec7f49e9ebcb2d39b5cdf90090baecbe"},
    {@"noRightTurnUTurn.png",         @"3c628cf7496e5ac42f529ac137d3e3ed4e06710332af313021638dd1e6e54e32"},
    {@"noUTurnLeft.png",              @"f149de54d9b681e4dbe34655f3eb03ce4962e5c644d7618e676bf967b2494081"},
    {@"noUTurnRight.png",             @"ec4fa5f0007da088bc4d76ff5e3ad15ca82eaeb64870075678cab0547b7b98bd"},
    {@"no_passing_in.png",            @"6c3044304a90e64211d88c3db7d4fb07196fe1872c144b653b4f3585037d17a7"},
    {@"no_passing_out.png",           @"5717ad12362859329e857002c918ecc21af6a8109ae6dbab0218a12e480b1eaa"},
    {@"penalty_camera.png",           @"168c525ec00ad0b1252b36a420626b9a66137d98ca4b1d12e3e1735af8f37c7a"},
    {@"railway.png",                  @"4762b4a16da439a9ed1e4f829f6ba70d16ffc19ee975e2be431aacf509ec7f39"},
    {@"residential_area_in.png",      @"0fec070da08d3d4f669358aa633be973bc4b49cfbc959691ab5168b9335ac1c7"},
    {@"residential_area_out.png",     @"2f89834dac89b5af40cdb513fd25674bf546efe647862e8bb91ae3410c7923b6"},
    {@"retrict_unknown.png",          @"b48a0429089c09940b75488a6e1b176691a70db66daae8286ead58ba42417ec7"},
    {@"rightTurnOnly.png",            @"427deaa09399e1a0fab59b23b58c3b3ead068c0f65d25bcc9455c9a436978706"},
    {@"slow_down.png",                @"8609e357b3dfb667956a582aded214a339c55ee52b862ab4e330ca5e6ac54d04"},
    {@"speed_limit_10.png",           @"61c371e6a87dadd8e2b86c6e614567a7861162cae62b38e2e3e2103164c6fbfd"},
    {@"speed_limit_100.png",          @"c3d048676c4a69816d29df1a12cf37a94e6260ce66bbe237a3a0724e58cce8a7"},
    {@"speed_limit_110.png",          @"a374edd38dfe58ecdc9b7ef42fad19240278871824aefdffb62095929f61a700"},
    {@"speed_limit_120.png",          @"5be939de4194f845e57eab509627a340f90edc9a4d5fc793a86e05e351106438"},
    {@"speed_limit_20.png",           @"04ce75b869c8fdd97e318080b4bf574a69e097c73f6ea22ae58d17106292dfa3"},
    {@"speed_limit_30.png",           @"330a1350c081589491586aaa64272e61f6c33e8391d6b403066e4160abaeed0a"},
    {@"speed_limit_40.png",           @"6af435a3b863d7b19d62c54f9d8d38084487c5a134c93762edb291d3336d17dd"},
    {@"speed_limit_50.png",           @"019d945181fbb0768cf4dc250d6ed2bf4c0c6ee353d407786c1a7b91e36c64ce"},
    {@"speed_limit_60.png",           @"f2274ca1457d7bd91ca3af373b160d09edfdde143a313b305856112684a57c36"},
    {@"speed_limit_70.png",           @"34168786b95f276620df17446d4d5e40c7bba56069314e1dd68160753149bede"},
    {@"speed_limit_80.png",           @"160464ba6f439d24dd14fb624a4f80519c9738e96d16a86ed1732a38cf994e06"},
    {@"speed_limit_90.png",           @"584ec29a1fc7815b1d0414d8625619f50fefd7f16d08418b4efecd0e5eefc2de"},
    {@"speed_limit_camera.png",       @"119ad482a3848018cb7391209cfa1f3671ae507ccec1b793ebe20f41b03146e3"},
    {@"stop_lane.png",                @"b48e433b6ce07ae8df91aeac681bbcd53a7b21d1c35a70be7fdb21efad09141b"},
    {@"straightAheadOnly.png",        @"5bdad8407dbbf93f6159369b9f17a832ca6233937b00eac99f55ea61a1f12081"},
    {@"straightAndLeftTurnOnly.png",  @"c2efed87f0f6a29f3187e829f339675802d7693dd48acb754363fa821b80f9fa"},
    {@"straightAndRightTurnOnly.png", @"f91ab6df8ad3ab86f0a658232efd01bb4f5f38222b0d1ffcd8d355ba1595268e"},
    {@"toll.png",                     @"2f5c6f8f03807d604a1a055fb6e5586f0cb9ad0d369da7267043270659bdee3a"},
    {@"toll_etc.png",                 @"92fc4e04fc906e0f6f98d4b087046f5f8e4e72d2601951eefa8fd12b0100213f"},
    {@"traffic_camera.png",           @"4d8213184ad18e2846098454a19f8aa928be279f37a2d2a38a0b2c8c6dc0622d"},
    {@"tunnel.png",                   @"66ba6d4ded8149a8039fe3c2169dc76390596f1cad28bdee83b7e38bfe321604"},
};

static BOOL CPSIsNonBoolNumber(id obj) {
    return ([obj isKindOfClass:[NSNumber class]] &&
            CFGetTypeID((__bridge CFTypeRef)obj) != CFBooleanGetTypeID());
}

static BOOL CPSIsBoolNumber(id obj) {
    return ([obj isKindOfClass:[NSNumber class]] &&
            CFGetTypeID((__bridge CFTypeRef)obj) == CFBooleanGetTypeID());
}

NSString *CPSVietMapSHA256Hex(NSData *imageData) {
    if (![imageData isKindOfClass:[NSData class]] || imageData.length == 0 || imageData.length > 131072) {
        return nil;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(imageData.bytes, (CC_LONG)imageData.length, digest);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    static const char kHex[] = "0123456789abcdef";
    for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        hex[i * 2]     = kHex[(digest[i] >> 4) & 0xF];
        hex[i * 2 + 1] = kHex[digest[i] & 0xF];
    }
    hex[CC_SHA256_DIGEST_LENGTH * 2] = '\0';
    return [NSString stringWithUTF8String:hex];
}

NSString *CPSVietMapAssetNameForDigest(NSString *sha256Hex) {
    if (![sha256Hex isKindOfClass:[NSString class]] || sha256Hex.length != 64) return nil;
    static NSDictionary<NSString *, NSString *> *sDigestToName = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary<NSString *, NSString *> *m = [NSMutableDictionary dictionaryWithCapacity:sizeof(kCPSVietMapAssets) / sizeof(kCPSVietMapAssets[0])];
        for (NSUInteger i = 0; i < sizeof(kCPSVietMapAssets) / sizeof(kCPSVietMapAssets[0]); i++) {
            m[kCPSVietMapAssets[i].sha256] = kCPSVietMapAssets[i].name;
        }
        sDigestToName = [m copy];
    });
    return sDigestToName[sha256Hex];
}

/// Maps a verified VietMap Live asset filename into CarPlaySplit's 16 canonical QCVN alert codes.
static BOOL CPSMapVietMapAssetName(NSString *name, NSString **outCode, NSInteger *outBadge) {
    if (!name.length) return NO;
    if (outBadge) *outBadge = 0;

    // Speed limits (10..120 km/h)
    if ([name hasPrefix:@"speed_limit_"] && ![name isEqualToString:@"speed_limit_camera.png"]) {
        NSInteger val = [[name substringFromIndex:12] integerValue];
        if (val >= 10 && val <= 120) {
            if (outCode) *outCode = @"next_speed";
            if (outBadge) *outBadge = val;
            return YES;
        }
        return NO;
    }
    if ([name isEqualToString:@"limit_80.png"]) {
        if (outCode) *outCode = @"next_speed";
        if (outBadge) *outBadge = 80;
        return YES;
    }

    static NSDictionary<NSString *, NSString *> *sAssetToCode = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sAssetToCode = @{
            // Camera & speed enforcement
            @"speed_limit_camera.png":       @"cam_speed",
            @"penalty_camera.png":           @"cam_speed",
            @"camera_ai.png":                @"cam_speed",
            // Red-light / traffic camera & emergency stop lane
            @"traffic_camera.png":           @"emergency_camera",
            @"stop_lane.png":                @"emergency_camera",
            // Residential / urban area
            @"khu_dan_cu.png":               @"urban_area",
            @"residential_area_in.png":      @"urban_area",
            @"residential_area_out.png":     @"urban_area_out",
            // No overtaking
            @"no_passing_in.png":            @"no_overtaking",
            @"no_passing_out.png":           @"no_overtaking_out",
            // Turn / entry prohibitions
            @"noLeftTurn.png":               @"no_left_turn",
            @"noLeftTurnNoRightTurn.png":    @"no_left_turn",
            @"noEntryNoLeftTurn.png":        @"no_left_turn",
            @"noLeftTurnUTurn.png":          @"no_left_turn",
            @"noRightTurn.png":              @"no_right_turn",
            @"noEntryNoRightTurn.png":       @"no_right_turn",
            @"noRightTurnUTurn.png":         @"no_right_turn",
            @"noUTurnLeft.png":              @"no_uturn",
            @"noUTurnRight.png":             @"no_uturn",
            @"noEntry.png":                  @"no_straight",
            // Infrastructure & POI
            @"railway.png":                  @"railway",
            @"tunnel.png":                   @"tunnel",
            @"toll.png":                     @"toll_station",
            @"toll_etc.png":                 @"toll_station",
            @"highway_rest_area.png":        @"roadside_poi",
            // Mandatory / advisory / unclassified
            @"slow_down.png":                @"unclassified",
            @"retrict_unknown.png":          @"unclassified",
            @"leftTurnOnly.png":             @"unclassified",
            @"rightTurnOnly.png":            @"unclassified",
            @"leftAndRightTurnOnly.png":     @"unclassified",
            @"straightAheadOnly.png":        @"unclassified",
            @"straightAndLeftTurnOnly.png":  @"unclassified",
            @"straightAndRightTurnOnly.png": @"unclassified",
        };
    });

    NSString *code = sAssetToCode[name];
    if (!code) return NO;
    if (outCode) *outCode = code;
    return YES;
}

static NSInteger CPSParseValidDistance(id val, BOOL *outValid) {
    if (!val || val == [NSNull null]) {
        if (outValid) *outValid = YES;
        return 0;
    }
    if (!CPSIsNonBoolNumber(val)) {
        if (outValid) *outValid = NO;
        return 0;
    }
    double d = [val doubleValue];
    if (!isfinite(d) || d < 0.0 || d > 10000.0) {
        if (outValid) *outValid = NO;
        return 0;
    }
    if (outValid) *outValid = YES;
    return (NSInteger)llround(d);
}

static BOOL CPSHasValidPNGHeader(NSData *data) {
    if (![data isKindOfClass:[NSData class]] || data.length < 64 || data.length > 131072) return NO;
    static const unsigned char kPNGSig[8] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
    return (memcmp(data.bytes, kPNGSig, 8) == 0);
}

NSArray<CPSVietMapAlertItem *> *CPSVietMapParseAlertPayload(id payload,
                                                            BOOL isSticky,
                                                            NSMutableArray<NSString *> *unknownDigestsOut) {
    if (![payload isKindOfClass:[NSArray class]]) return @[];
    NSArray *arr = (NSArray *)payload;
    if (arr.count == 0 || arr.count > 32) return @[];

    NSMutableArray<CPSVietMapAlertItem *> *results = [NSMutableArray array];

    for (id rawItem in arr) {
        id item = rawItem;
        if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] <= 262144) {
            NSData *jd = [(NSString *)item dataUsingEncoding:NSUTF8StringEncoding];
            if (jd) {
                item = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil];
            }
        }
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dict = (NSDictionary *)item;

        NSString *assetName = nil;
        NSString *alertCode = nil;
        NSInteger badgeValue = 0;
        NSString *iconKey = nil;
        NSData *pngBytes = nil;

        id encoded = dict[@"image"];
        if ([encoded isKindOfClass:[NSString class]] && [(NSString *)encoded length] > 0) {
            NSString *b64 = (NSString *)encoded;
            if (b64.length <= 180000) {
                NSData *imgBytes = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
                NSString *digest = CPSVietMapSHA256Hex(imgBytes);
                if (digest) {
                    if (CPSHasValidPNGHeader(imgBytes)) {
                        iconKey = [digest substringToIndex:16];
                        pngBytes = imgBytes;
                    }
                    assetName = CPSVietMapAssetNameForDigest(digest);
                    if (!assetName) {
                        if (unknownDigestsOut && unknownDigestsOut.count < 4) {
                            [unknownDigestsOut addObject:[NSString stringWithFormat:@"%@(%luB)", digest, (unsigned long)imgBytes.length]];
                        }
                        // Even for a brand-new VietMap Live sign outside the 46-entry catalog, still show its authentic PNG under unclassified!
                        if (pngBytes && iconKey.length) {
                            assetName = @"unknown_vm.png";
                            alertCode = @"unclassified";
                            badgeValue = 0;
                        }
                    }
                }
            }
        } else if (!encoded || encoded == [NSNull null] || ([encoded isKindOfClass:[NSString class]] && [(NSString *)encoded length] == 0)) {
            id spdLim = dict[@"speedLimit"];
            if (CPSIsNonBoolNumber(spdLim)) {
                double v = [spdLim doubleValue];
                if (isfinite(v) && v >= 10.0 && v <= 120.0 && floor(v) == v) {
                    NSInteger iv = (NSInteger)v;
                    assetName = [NSString stringWithFormat:@"speed_limit_%ld.png", (long)iv];
                }
            }
        }

        if (!alertCode) {
            if (!assetName || !CPSMapVietMapAssetName(assetName, &alertCode, &badgeValue)) {
                continue;
            }
        }

        BOOL distOK = NO;
        NSInteger distM = isSticky ? 0 : CPSParseValidDistance(dict[@"distance"], &distOK);
        if (!isSticky && !distOK) continue;

        CPSVietMapAlertItem *entry = [[CPSVietMapAlertItem alloc] init];
        entry.alertCode = alertCode;
        entry.assetName = assetName;
        entry.badgeValue = badgeValue;
        entry.distanceMeters = MAX(0, distM);
        entry.isSticky = isSticky;
        entry.iconKey = iconKey;
        entry.pngData = pngBytes;
        [results addObject:entry];
    }

    // Sort nearest upcoming sign first; sticky/no-distance signs last
    [results sortUsingComparator:^NSComparisonResult(CPSVietMapAlertItem *a, CPSVietMapAlertItem *b) {
        BOOL aHasDist = (a.distanceMeters > 0);
        BOOL bHasDist = (b.distanceMeters > 0);
        if (aHasDist != bHasDist) return aHasDist ? NSOrderedAscending : NSOrderedDescending;
        if (a.distanceMeters != b.distanceMeters) return (a.distanceMeters < b.distanceMeters) ? NSOrderedAscending : NSOrderedDescending;
        return [a.alertCode compare:b.alertCode];
    }];

    return results;
}

static NSDictionary *CPSVietMapOverlayPatchDict(id payload, BOOL *outIsReplace) {
    if (outIsReplace) *outIsReplace = NO;
    if ([payload isKindOfClass:[NSArray class]] && [(NSArray *)payload count] == 2) {
        NSArray *arr = (NSArray *)payload;
        if ([arr[0] isKindOfClass:[NSDictionary class]]) {
            if (outIsReplace && CPSIsBoolNumber(arr[1])) {
                *outIsReplace = [arr[1] boolValue];
            }
            return (NSDictionary *)arr[0];
        }
        return nil;
    }
    if ([payload isKindOfClass:[NSDictionary class]]) {
        return (NSDictionary *)payload;
    }
    return nil;
}

NSArray<CPSVietMapAlertItem *> *CPSVietMapParseOverlayStickyAlerts(id payload,
                                                                   NSMutableArray<NSString *> *unknownDigestsOut) {
    if (![payload isKindOfClass:[NSArray class]] || [(NSArray *)payload count] != 2) return nil;
    id first = [(NSArray *)payload firstObject];
    if (![first isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *patch = (NSDictionary *)first;

    id value = patch[@"stickyAlerts"];
    if (!value) return nil; // absent field -> preserve prior sticky state
    if (value == [NSNull null]) return @[];
    if (![value isKindOfClass:[NSArray class]]) return nil;
    NSArray *arr = (NSArray *)value;
    if (arr.count == 0) return @[];
    if (arr.count > 32) return nil;

    // Overlay stickyAlerts often omits images; only replace if we could actually decode them
    NSArray<CPSVietMapAlertItem *> *parsed = CPSVietMapParseAlertPayload(arr, YES, unknownDigestsOut);
    if (parsed.count < MIN(arr.count, (NSUInteger)2)) {
        return nil;
    }
    return parsed;
}

BOOL CPSVietMapParseOverlaySpeeds(id payload,
                                  BOOL *outHasSpeed,
                                  NSInteger *outSpeed,
                                  BOOL *outHasLimit,
                                  NSInteger *outLimit,
                                  BOOL *outIsReplace) {
    if (outHasSpeed) *outHasSpeed = NO;
    if (outSpeed) *outSpeed = -1;
    if (outHasLimit) *outHasLimit = NO;
    if (outLimit) *outLimit = 0;

    BOOL isReplace = NO;
    NSDictionary *patch = CPSVietMapOverlayPatchDict(payload, &isReplace);
    if (outIsReplace) *outIsReplace = isReplace;
    if (!patch) return NO;

    id spdObj = patch[@"speed"];
    if (spdObj) {
        if (outHasSpeed) *outHasSpeed = YES;
        if (CPSIsNonBoolNumber(spdObj)) {
            double v = [spdObj doubleValue];
            if (isfinite(v) && v >= 0.0 && v <= 300.0) {
                if (outSpeed) *outSpeed = (NSInteger)llround(v);
            }
        }
    }

    id limObj = patch[@"speedLimit"];
    if (limObj) {
        if (outHasLimit) *outHasLimit = YES;
        if (CPSIsNonBoolNumber(limObj)) {
            double v = [limObj doubleValue];
            if (isfinite(v) && v >= 10.0 && v <= 150.0) {
                if (outLimit) *outLimit = (NSInteger)llround(v);
            } else {
                if (outLimit) *outLimit = -1; // explicit clear
            }
        } else {
            if (outLimit) *outLimit = -1; // explicit null clear
        }
    }

    return YES;
}

#pragma mark - VietMap Live Lane Guidance Parsers (Bitmasks + Advance Junction imageId)

NSString *CPSVietMapDirsFromBitmask(NSUInteger mask) {
    // VietMap lane bitmask flags: STRAIGHT=1, RIGHT=4, UTURN_LEFT=16, LEFT=64, UTURN_RIGHT=256
    NSMutableString *s = [NSMutableString string];
    if (mask & 64u)                 [s appendString:@"L"];
    if (mask & 1u)                  [s appendString:@"S"];
    if (mask & 4u)                  [s appendString:@"R"];
    if ((mask & 16u) || (mask & 256u)) [s appendString:@"U"];
    return s;
}

static NSUInteger CPSVietMapLaneBitmaskFromImageId(id imageId) {
    if (![imageId isKindOfClass:[NSString class]]) return 0;
    NSString *text = [(NSString *)imageId uppercaseString];
    if (text.length > 96 || ![text hasPrefix:@"LANE_"]) return 0;

    static NSArray<NSArray *> *sTokens = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Longest prefixes first so UTURN_LEFT wins over UTURN
        sTokens = @[
            @[@"SLIGHT_RIGHT", @4],
            @[@"SHARP_RIGHT",  @4],
            @[@"SLIGHT_LEFT",  @64],
            @[@"UTURN_RIGHT",  @256],
            @[@"SHARP_LEFT",   @64],
            @[@"UTURN_LEFT",   @16],
            @[@"STRAIGHT",     @1],
            @[@"UTURN",        @16],
            @[@"RIGHT",        @4],
            @[@"LEFT",         @64],
            @[@"NONE",         @0],
        ];
    });

    NSUInteger code = 0;
    NSUInteger idx = 5; // skip "LANE_"
    NSUInteger len = text.length;
    while (idx < len) {
        NSArray *matched = nil;
        for (NSArray *tok in sTokens) {
            NSString *name = tok[0];
            if (idx + name.length <= len &&
                [text compare:name options:NSLiteralSearch range:NSMakeRange(idx, name.length)] == NSOrderedSame) {
                matched = tok;
                break;
            }
        }
        if (!matched) return 0;
        code |= [matched[1] unsignedIntegerValue];
        idx += [(NSString *)matched[0] length];
        if (idx == len || [text characterAtIndex:idx] == '_') break;
        if ([text characterAtIndex:idx] != '-') return 0;
        idx++;
    }
    return code;
}

CPSVietMapLaneSnapshot *CPSVietMapParseAdvanceLanes(id payload) {
    id info = payload;
    if ([payload isKindOfClass:[NSString class]] && [(NSString *)payload length] <= 65536) {
        NSData *jd = [(NSString *)payload dataUsingEncoding:NSUTF8StringEncoding];
        if (jd) info = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil];
    }
    if (![info isKindOfClass:[NSDictionary class]]) {
        // Explicit empty/null payload clears advance lanes
        CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
        empty.laneSpec = @"";
        empty.distanceMeters = 0;
        return empty;
    }

    NSDictionary *dict = (NSDictionary *)info;
    id items = dict[@"laneItems"];
    id distance = dict[@"distance"];
    if (![items isKindOfClass:[NSArray class]] || [(NSArray *)items count] == 0 || [(NSArray *)items count] > 12 ||
        !CPSIsNonBoolNumber(distance)) {
        CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
        empty.laneSpec = @"";
        empty.distanceMeters = 0;
        return empty;
    }

    double distD = [distance doubleValue];
    if (!isfinite(distD) || distD < 0.0 || distD > 10000.0) {
        CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
        empty.laneSpec = @"";
        empty.distanceMeters = 0;
        return empty;
    }

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    BOOL anyReadable = NO;
    for (id item in (NSArray *)items) {
        if (parts.count >= 6) break;
        if (![item isKindOfClass:[NSDictionary class]]) {
            CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
            empty.laneSpec = @"";
            return empty;
        }
        NSDictionary *ld = (NSDictionary *)item;
        NSUInteger mask = CPSVietMapLaneBitmaskFromImageId(ld[@"imageId"]);
        if (mask > 0) anyReadable = YES;
        NSString *dirs = CPSVietMapDirsFromBitmask(mask);
        if (!dirs.length) dirs = @"S";
        id en = ld[@"enabled"];
        BOOL active = [en isKindOfClass:[NSNumber class]] ? [en boolValue] : YES;
        [parts addObject:[NSString stringWithFormat:@"%@:%d", dirs, active ? 1 : 0]];
    }

    CPSVietMapLaneSnapshot *snap = [[CPSVietMapLaneSnapshot alloc] init];
    snap.laneSpec = (anyReadable && parts.count > 0) ? [parts componentsJoinedByString:@","] : @"";
    snap.distanceMeters = anyReadable ? (NSInteger)llround(distD) : 0;
    return snap;
}

CPSVietMapLaneSnapshot *CPSVietMapParseOverlayLanes(id payload) {
    BOOL isReplace = NO;
    NSDictionary *patch = CPSVietMapOverlayPatchDict(payload, &isReplace);
    if (!patch) return nil;

    id value = patch[@"laneInfo"];
    if (!value && !isReplace) return nil; // incremental patch not touching lanes

    if (![value isKindOfClass:[NSArray class]] || [(NSArray *)value count] == 0 || [(NSArray *)value count] > 12) {
        CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
        empty.laneSpec = @"";
        return empty;
    }

    NSCharacterSet *nonDigits = [NSCharacterSet decimalDigitCharacterSet].invertedSet;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (id item in (NSArray *)value) {
        if (parts.count >= 6) break;
        NSInteger code = -1;
        if ([item isKindOfClass:[NSString class]]) {
            NSString *s = (NSString *)item;
            if (s.length > 0 && s.length <= 3 && [s rangeOfCharacterFromSet:nonDigits].location == NSNotFound) {
                code = [s integerValue];
            }
        } else if (CPSIsNonBoolNumber(item) && [item doubleValue] == floor([item doubleValue])) {
            code = [item integerValue];
        }
        if (code < 0 || code > 511) {
            CPSVietMapLaneSnapshot *empty = [[CPSVietMapLaneSnapshot alloc] init];
            empty.laneSpec = @"";
            return empty;
        }
        NSString *dirs = CPSVietMapDirsFromBitmask((NSUInteger)code);
        if (dirs.length) {
            [parts addObject:[NSString stringWithFormat:@"%@:1", dirs]];
        }
    }

    CPSVietMapLaneSnapshot *snap = [[CPSVietMapLaneSnapshot alloc] init];
    snap.laneSpec = parts.count ? [parts componentsJoinedByString:@","] : @"";
    snap.distanceMeters = 0;
    return snap;
}

#pragma mark - Synchronized HUD Snapshot Serializer

NSString *CPSVietMapSerializeSyncAlerts(NSArray<CPSVietMapAlertItem *> *upcoming,
                                        NSArray<CPSVietMapAlertItem *> *sticky,
                                        NSInteger currentSpeedLimit) {
    NSMutableArray<CPSVietMapAlertItem *> *merged = [NSMutableArray array];

    // 1. Upcoming alerts take priority (with real countdown distances)
    for (CPSVietMapAlertItem *a in upcoming) {
        if (!a.alertCode.length) continue;
        // Never duplicate current road speed limit as a "next speed" warning
        if ([a.alertCode isEqualToString:@"next_speed"] && currentSpeedLimit > 0 && a.badgeValue == currentSpeedLimit) {
            continue;
        }
        BOOL dup = NO;
        for (CPSVietMapAlertItem *ex in merged) {
            BOOL sameIcon = (a.iconKey.length && ex.iconKey.length)
                ? [ex.iconKey isEqualToString:a.iconKey]
                : ([ex.alertCode isEqualToString:a.alertCode] && ex.badgeValue == a.badgeValue);
            if (sameIcon) {
                dup = YES;
                break;
            }
        }
        if (!dup) [merged addObject:a];
    }

    // 2. Active in-effect sticky alerts (without duplicating any upcoming sign of the same kind/icon)
    for (CPSVietMapAlertItem *s in sticky) {
        if (!s.alertCode.length) continue;
        // Current speed limit is already shown on the big circular badge on the left of the HUD
        if ([s.alertCode isEqualToString:@"next_speed"]) {
            continue;
        }
        BOOL dup = NO;
        for (CPSVietMapAlertItem *ex in merged) {
            BOOL sameIcon = (s.iconKey.length && ex.iconKey.length)
                ? [ex.iconKey isEqualToString:s.iconKey]
                : ([ex.alertCode isEqualToString:s.alertCode] && ex.badgeValue == s.badgeValue);
            if (sameIcon) {
                dup = YES;
                break;
            }
        }
        if (!dup) [merged addObject:s];
    }

    // 3. Serialize up to 3 active slots: "code:dist:badge:sticky:iconKey"
    NSMutableArray<NSString *> *encoded = [NSMutableArray array];
    NSUInteger limit = MIN(merged.count, (NSUInteger)3);
    for (NSUInteger i = 0; i < limit; i++) {
        CPSVietMapAlertItem *it = merged[i];
        NSString *safeCode = [it.alertCode stringByReplacingOccurrencesOfString:@"|" withString:@"_"];
        safeCode = [safeCode stringByReplacingOccurrencesOfString:@";" withString:@"_"];
        safeCode = [safeCode stringByReplacingOccurrencesOfString:@":" withString:@"_"];
        NSString *safeKey = it.iconKey.length ? it.iconKey : @"";
        [encoded addObject:[NSString stringWithFormat:@"%@:%ld:%ld:%d:%@",
                            safeCode, (long)MAX(0, it.distanceMeters), (long)MAX(0, it.badgeValue), it.isSticky ? 1 : 0, safeKey]];
    }
    return [encoded componentsJoinedByString:@";"];
}
