#import "CPSRuntimeInspector.h"
#import "CPSCommon.h"
#import "CPSLogger.h"
#import <dlfcn.h>

static void CPSAppendClassDump(NSMutableString *out, NSString *className, NSArray<NSString *> *keywords) {
    Class cls = NSClassFromString(className);
    if (!cls) {
        [out appendFormat:@"[-] MISSING: %@\n", className];
        return;
    }
    Class sup = class_getSuperclass(cls);
    [out appendFormat:@"\n[+] %@ : %@\n", className, sup ? NSStringFromClass(sup) : @"(root)"];

    unsigned int cCount = 0;
    Method *cMethods = class_copyMethodList(object_getClass((id)cls), &cCount);
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (unsigned int i = 0; i < cCount; i++) {
        NSString *sel = NSStringFromSelector(method_getName(cMethods[i]));
        BOOL hit = (keywords.count == 0);
        for (NSString *kw in keywords) {
            if ([sel rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) { hit = YES; break; }
        }
        if (hit) [lines addObject:[NSString stringWithFormat:@"  + %@ [%s]", sel, method_getTypeEncoding(cMethods[i]) ?: "?"]];
    }
    if (cMethods) free(cMethods);

    unsigned int iCount = 0;
    Method *iMethods = class_copyMethodList(cls, &iCount);
    for (unsigned int i = 0; i < iCount; i++) {
        NSString *sel = NSStringFromSelector(method_getName(iMethods[i]));
        BOOL hit = (keywords.count == 0);
        for (NSString *kw in keywords) {
            if ([sel rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) { hit = YES; break; }
        }
        if (hit) [lines addObject:[NSString stringWithFormat:@"  - %@ [%s]", sel, method_getTypeEncoding(iMethods[i]) ?: "?"]];
    }
    if (iMethods) free(iMethods);
    [lines sortUsingSelector:@selector(compare:)];

    [out appendFormat:@"  (total class=%u inst=%u, matched=%lu)\n", cCount, iCount, (unsigned long)lines.count];
    for (NSString *l in lines) [out appendFormat:@"%@\n", l];
}

static void CPSAppendPrefixSearch(NSMutableString *out, NSArray<NSString *> *prefixes) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *list = (Class *)calloc((size_t)count, sizeof(Class));
    if (!list) return;
    count = objc_getClassList(list, count);
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        NSString *name = NSStringFromClass(list[i]);
        for (NSString *p in prefixes) {
            if ([name hasPrefix:p]) { [hits addObject:name]; break; }
        }
    }
    free(list);
    [hits sortUsingSelector:@selector(compare:)];
    [out appendFormat:@"\n=== Prefixes %@ (%lu classes) ===\n", [prefixes componentsJoinedByString:@", "], (unsigned long)hits.count];
    NSUInteger maxShow = MIN((NSUInteger)180, hits.count);
    for (NSUInteger i = 0; i < maxShow; i++) [out appendFormat:@"  %@\n", hits[i]];
}

@implementation CPSRuntimeInspector

+ (void)registerDarwinProbeListener {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        static int tok = 0;
        static CFAbsoluteTime sLastProbeTS = 0;
        notify_register_dispatch(kCPSDarwinRuntimeProbe, &tok, dispatch_get_main_queue(), ^(__unused int t) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if ((now - sLastProbeTS) < 1.5) return;
            sLastProbeTS = now;
            [self runProbeForCurrentProcessAndSave];
        });
    });
}

+ (NSString *)runProbeForCurrentProcessAndSave {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    NSString *proc = [[NSProcessInfo processInfo] processName] ?: @"unknown";
    NSString *osVer = [[UIDevice currentDevice] systemVersion] ?: @"?";

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"====================================================\n"];
    [out appendFormat:@" CarPlaySplit v%@ Runtime Probe — %@ (%@)\n", kCPSVersionString, proc, bid];
    [out appendFormat:@" iOS %@ | Scale=%.1fx | Screen=%@\n", osVer, [UIScreen mainScreen].scale, NSStringFromCGRect([UIScreen mainScreen].bounds)];
    [out appendFormat:@" Timestamp: %@\n", [NSDate date]];
    [out appendFormat:@"====================================================\n\n"];

    dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
    void *symBlank = dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
    void *symBL = dlsym(RTLD_DEFAULT, "BKSHIDServicesGetBacklightFactor");
    [out appendFormat:@"C Symbols:\n  BKSDisplayServicesSetScreenBlanked = %s (%p)\n  BKSHIDServicesGetBacklightFactor   = %s (%p)\n\n",
        symBlank ? "FOUND" : "MISSING", symBlank, symBL ? "FOUND" : "MISSING", symBL];

    // Active CADisplays & UIScreens
    Class cadCls = NSClassFromString(@"CADisplay");
    NSArray *displays = CPSSafeInvoke(cadCls, @"displays");
    [out appendFormat:@"CADisplays (%lu):\n", (unsigned long)displays.count];
    for (id d in displays) {
        [out appendFormat:@"  - name=%@ uniqueId=%@ bounds=%@\n",
            CPSSafeInvoke(d, @"name"), CPSSafeInvoke(d, @"uniqueId"),
            NSStringFromCGRect(CPSSafeInvokeRect(d, @"bounds", CGRectZero))];
    }
    for (UIScreen *s in [UIScreen screens]) {
        [out appendFormat:@"  UIScreen bounds=%@ scale=%.1f isCar=%d\n",
            NSStringFromCGRect(s.bounds), s.scale, CPSSafeInvokeBool(s, @"_isCarScreen", NO)];
    }

    if ([bid isEqualToString:@"com.apple.springboard"]) {
        CPSAppendClassDump(out, @"SBMainDisplaySceneManager", @[@"scene", @"lock", @"external", @"display", @"handle"]);
        CPSAppendClassDump(out, @"SBSuspendedUnderLockManager", @[@"lock", @"background", @"scene"]);
        CPSAppendClassDump(out, @"SBSceneManagerCoordinator", @[@"mainDisplay", @"intercept", @"scene"]);
        CPSAppendClassDump(out, @"SBApplicationController", @[@"shared", @"application", @"installed"]);
        CPSAppendClassDump(out, @"SBDeviceApplicationSceneView", @[@"sceneHandle", @"displayMode", @"layout"]);
        CPSAppendClassDump(out, @"FBSceneManager", @[@"shared", @"scene", @"enumerate", @"destroy"]);
        CPSAppendClassDump(out, @"FBSceneWorkspace", @[@"scene", @"update", @"settings"]);
        CPSAppendClassDump(out, @"FBScene", @[@"update", @"performUpdate", @"settings", @"uiPresentation", @"layerManager", @"client"]);
        CPSAppendClassDump(out, @"UIMutableApplicationSceneSettings", @[@"frame", @"foreground", @"orientation", @"underLock", @"bls_", @"enhanced", @"statusBar"]);
        CPSAppendClassDump(out, @"FBApplicationUpdateScenesTransaction", @[@"init", @"updateScene", @"waits", @"begin"]);
        CPSAppendClassDump(out, @"FBDisplayManager", @[@"shared", @"main", @"connected", @"configuration"]);
        CPSAppendClassDump(out, @"UIRootSceneWindow", @[@"init", @"display"]);
        CPSAppendClassDump(out, @"UIScenePresentationManager", @[@"presenter", @"create"]);
        CPSAppendPrefixSearch(out, @[@"SBSuspendedUnderLock", @"UIScenePresent"]);

        NSString *dir = [kCPSProbeSBPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        [out writeToFile:kCPSProbeSBPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        CPSLog(@"PROBE", @"Saved SpringBoard runtime probe to %@ (%lu chars)", kCPSProbeSBPath, (unsigned long)out.length);
    } else if ([bid isEqualToString:@"com.apple.CarPlayApp"]) {
        CPSAppendClassDump(out, @"DBDashboard", @[@"root", @"scene", @"workspace", @"statusBar", @"environment", @"screen", @"display", @"showing", @"app", @"dock", @"event", @"open", @"launch", @"activate", @"home"]);
        CPSAppendClassDump(out, @"DBWorkspace", @[]);
        CPSAppendClassDump(out, @"DBWorkspaceStateChangeRequest", @[]);
        CPSAppendClassDump(out, @"DBMutableWorkspaceStateChangeRequest", @[]);
        CPSAppendClassDump(out, @"DBDashboardWorkspaceOwner", @[]);
        CPSAppendClassDump(out, @"DBDashboardWorkspaceState", @[]);
        CPSAppendClassDump(out, @"DBDashboardWorkspaceStateChangeItem", @[]);
        CPSAppendClassDump(out, @"DBDashboardRootViewController", @[@"layoutEngine", @"home", @"content", @"dock", @"safeArea"]);
        CPSAppendClassDump(out, @"DBRootStatusBarViewController", @[@"dock", @"view", @"layout"]);
        CPSAppendClassDump(out, @"DBDashboardLayoutEngine", @[@"statusBar", @"area", @"frame", @"inset"]);
        CPSAppendClassDump(out, @"DBEnvironmentConfiguration", @[@"viewArea", @"wireless", @"rightHand", @"screen", @"display"]);
        CPSAppendClassDump(out, @"DBApplicationController", @[@"shared", @"app", @"library"]);
        CPSAppendClassDump(out, @"DBDashboardWorkspaceStateApplicationSceneChangeItem", @[@"init", @"app", @"entity", @"activation", @"scene", @"change", @"pref"]);
        CPSAppendClassDump(out, @"DBDashboardApplicationSceneEntity", @[@"init", @"app", @"entity", @"scene"]);
        CPSAppendClassDump(out, @"DBAppDockViewController", @[@"view", @"dock", @"hide", @"item", @"delegate"]);
        CPSAppendPrefixSearch(out, @[@"DBDashboard", @"DBRootStatusBar", @"DBAppDock", @"DBWorkspace", @"DBMutable", @"DBEvent", @"DBEnvironment", @"CARApplication", @"CARDashboard"]);

        NSString *dir = [kCPSProbeCPPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        [out writeToFile:kCPSProbeCPPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        CPSLog(@"PROBE", @"Saved CarPlayApp runtime probe to %@ (%lu chars)", kCPSProbeCPPath, (unsigned long)out.length);
    }
    return out;
}

+ (NSString *)readCombinedProbeReports {
    NSMutableString *combined = [NSMutableString string];
    NSString *sb = [NSString stringWithContentsOfFile:kCPSProbeSBPath encoding:NSUTF8StringEncoding error:nil];
    NSString *cp = [NSString stringWithContentsOfFile:kCPSProbeCPPath encoding:NSUTF8StringEncoding error:nil];

    if (sb.length) {
        [combined appendString:sb];
    } else {
        [combined appendString:@"[SpringBoard Probe chưa được tạo — bấm nút 'Quét Runtime iOS 26 ngay' rồi tải lại]\n"];
    }
    [combined appendString:@"\n\n"];
    if (cp.length) {
        [combined appendString:cp];
    } else {
        [combined appendString:@"[CarPlayApp Probe chưa có — sẽ tự tạo khi cắm CarPlay trên xe và bấm Quét Runtime]\n"];
    }
    return combined;
}

@end
