#import "CPSDisplayHelper.h"

@implementation CPSDisplayHelper

+ (id)carPlayCADisplay {
    // Strategy 1: AVExternalDevice
    Class avExtCls = NSClassFromString(@"AVExternalDevice");
    id avDevice = CPSSafeInvoke(avExtCls, @"currentCarPlayExternalDevice");
    if (avDevice) {
        NSArray *screenIDs = CPSSafeInvoke(avDevice, @"screenIDs");
        NSString *targetUID = (screenIDs.count > 0) ? screenIDs[0] : nil;
        Class caDisplayCls = NSClassFromString(@"CADisplay");
        NSArray *displays = CPSSafeInvoke(caDisplayCls, @"displays");
        for (id display in displays) {
            NSString *uid = CPSSafeInvoke(display, @"uniqueId");
            if (targetUID && uid && [targetUID isEqualToString:uid]) {
                return display;
            }
        }
    }

    // Strategy 2: Scan CADisplay.displays for CarPlay / Stark external display
    Class caDisplayCls = NSClassFromString(@"CADisplay");
    NSArray *displays = CPSSafeInvoke(caDisplayCls, @"displays");
    for (id display in displays) {
        NSString *name = CPSSafeInvoke(display, @"name") ?: @"";
        NSString *devName = CPSSafeInvoke(display, @"deviceName") ?: @"";
        BOOL isExt = CPSSafeInvokeBool(display, @"isExternal", NO);
        if (isExt && ([name containsString:@"Car"] || [name containsString:@"Stark"] ||
                      [devName containsString:@"Car"] || [devName containsString:@"external"])) {
            return display;
        }
    }
    return nil;
}

+ (id)carPlayDisplayConfiguration {
    // Preferred on iOS 16–26: FBDisplayManager connectedIdentities
    Class fbDispMgrCls = NSClassFromString(@"FBDisplayManager");
    id fbDispMgr = CPSSafeInvoke(fbDispMgrCls, @"sharedInstance");
    if (fbDispMgr) {
        id identities = CPSSafeInvoke(fbDispMgr, @"connectedIdentities");
        if ([identities respondsToSelector:@selector(count)]) {
            for (id identity in identities) {
                BOOL isCar = CPSSafeInvokeBool(identity, @"isCarDisplay", NO);
                if (!isCar) {
                    NSString *desc = [identity description] ?: @"";
                    if ([desc containsString:@"Car["] || [desc containsString:@"CarDisplay"]) {
                        isCar = YES;
                    }
                }
                if (isCar) {
                    id cfg = CPSSafeInvoke1(fbDispMgr, @"configurationForIdentity:", identity);
                    if (cfg) return cfg;
                }
            }
        }
    }

    // Fallback: FBSDisplayConfiguration from CADisplay
    id caDisplay = [self carPlayCADisplay];
    if (caDisplay) {
        Class configCls = NSClassFromString(@"FBSDisplayConfiguration");
        SEL initSel = NSSelectorFromString(@"initWithCADisplay:isMainDisplay:");
        id allocObj = [configCls alloc];
        if (allocObj && [allocObj respondsToSelector:initSel]) {
            return ((id (*)(id, SEL, id, BOOL))objc_msgSend)(allocObj, initSel, caDisplay, NO);
        }
    }
    return nil;
}

+ (UIScreen *)carPlayUIScreen {
    for (UIScreen *screen in [UIScreen screens]) {
        if (CPSSafeInvokeBool(screen, @"_isCarScreen", NO)) {
            return screen;
        }
    }
    return nil;
}

+ (BOOL)isCarPlayConnected {
    return ([self carPlayDisplayConfiguration] != nil) || ([self carPlayUIScreen] != nil);
}

+ (CGRect)carPlayDisplayBounds {
    UIScreen *carScreen = [self carPlayUIScreen];
    if (carScreen && !CGRectIsEmpty(carScreen.bounds)) {
        return carScreen.bounds;
    }
    id cfg = [self carPlayDisplayConfiguration];
    if (cfg) {
        CGRect b = CPSSafeInvokeRect(cfg, @"bounds", CGRectZero);
        if (!CGRectIsEmpty(b)) return b;
    }
    return CGRectMake(0, 0, 800, 480);
}

+ (CGRect)debugSimulatedCarPlayFrameOnMainScreen {
    CGRect mainBounds = [UIScreen mainScreen].bounds;
    CGFloat w = MIN(mainBounds.size.width - 14.0, 800.0);
    CGFloat h = MIN(mainBounds.size.height * 0.50, w * 0.62);
    CGFloat x = (mainBounds.size.width - w) / 2.0;
    CGFloat y = 58.0;
    return CGRectMake(x, y, w, h);
}

@end
