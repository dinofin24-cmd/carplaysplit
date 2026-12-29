#import "CPSCustomDockView.h"
#import "CPSPreferences.h"
#import "CPSLunarCalendar.h"

@interface CPSDockAppSlot : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@end

@implementation CPSDockAppSlot
@end

@interface CPSCustomDockView ()
@property (nonatomic, strong) UIVisualEffectView *blurBg;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *solarDateLabel;
@property (nonatomic, strong) UILabel *lunarDateLabel;
@property (nonatomic, strong) UIView *thermalPill;
@property (nonatomic, strong) UIImageView *thermalIcon;
@property (nonatomic, strong) UILabel *thermalLabel;
@property (nonatomic, strong) UIView *topDivider;
@property (nonatomic, strong) UIView *bottomDivider;
@property (nonatomic, strong) NSMutableArray<UIButton *> *appButtons;
@property (nonatomic, strong) NSArray<CPSDockAppSlot *> *slots;
@property (nonatomic, copy) NSArray<NSString *> *lastLoadedDockBundleIDs;
@property (nonatomic, strong) UIButton *homeButton;
@property (nonatomic, strong) NSSet<NSString *> *activeBundleIDs;
@property (nonatomic, assign) BOOL splitVisible;
@property (nonatomic, strong) NSTimer *clockTimer;
@end

@implementation CPSCustomDockView

+ (CGFloat)preferredThicknessForPosition:(CPSDockPosition)pos containerBounds:(CGRect)bounds {
    BOOL compact = (MIN(bounds.size.width, bounds.size.height) < 340.0);
    if (pos == CPSDockPositionLeft || pos == CPSDockPositionRight) {
        return compact ? 52.0 : 60.0;
    }
    return compact ? 44.0 : 50.0;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _dockPosition = [CPSPreferences sharedInstance].dockPosition;
        _appButtons = [NSMutableArray arrayWithCapacity:4];
        _slots = @[];
        _activeBundleIDs = [NSSet set];

        self.clipsToBounds = YES;
        self.layer.cornerRadius = 12.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;

        _blurBg = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        [self addSubview:_blurBg];

        // 1. 24h Clock
        _timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _timeLabel.textAlignment = NSTextAlignmentCenter;
        _timeLabel.textColor = [UIColor whiteColor];
        _timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightBold];
        _timeLabel.adjustsFontSizeToFitWidth = YES;
        _timeLabel.minimumScaleFactor = 0.75;
        [self addSubview:_timeLabel];

        // 2. Solar & Vietnamese Lunar dates: dd/MM (dd/MM)
        _solarDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _solarDateLabel.textAlignment = NSTextAlignmentCenter;
        _solarDateLabel.textColor = [UIColor colorWithWhite:0.90 alpha:1.0];
        _solarDateLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightSemibold];
        _solarDateLabel.adjustsFontSizeToFitWidth = YES;
        _solarDateLabel.minimumScaleFactor = 0.75;
        [self addSubview:_solarDateLabel];

        _lunarDateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _lunarDateLabel.textAlignment = NSTextAlignmentCenter;
        _lunarDateLabel.textColor = [UIColor colorWithRed:0.49 green:0.83 blue:0.99 alpha:1.0];
        _lunarDateLabel.font = [UIFont monospacedDigitSystemFontOfSize:8.5 weight:UIFontWeightMedium];
        _lunarDateLabel.adjustsFontSizeToFitWidth = YES;
        _lunarDateLabel.minimumScaleFactor = 0.72;
        [self addSubview:_lunarDateLabel];

        // 3. iPhone Thermal Indicator (Mát / Ấm / Nóng)
        _thermalPill = [[UIView alloc] initWithFrame:CGRectZero];
        _thermalPill.layer.cornerRadius = 7.0;
        _thermalPill.backgroundColor = [UIColor colorWithRed:0.13 green:0.77 blue:0.37 alpha:0.20];
        _thermalPill.layer.borderWidth = 0.8;
        _thermalPill.layer.borderColor = [UIColor colorWithRed:0.13 green:0.77 blue:0.37 alpha:0.65].CGColor;
        [self addSubview:_thermalPill];

        _thermalIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _thermalIcon.contentMode = UIViewContentModeScaleAspectFit;
        [_thermalPill addSubview:_thermalIcon];

        _thermalLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _thermalLabel.font = [UIFont systemFontOfSize:8.5 weight:UIFontWeightBold];
        _thermalLabel.textAlignment = NSTextAlignmentCenter;
        _thermalLabel.adjustsFontSizeToFitWidth = YES;
        _thermalLabel.minimumScaleFactor = 0.75;
        [_thermalPill addSubview:_thermalLabel];

        _topDivider = [[UIView alloc] initWithFrame:CGRectZero];
        _topDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        [self addSubview:_topDivider];

        _bottomDivider = [[UIView alloc] initWithFrame:CGRectZero];
        _bottomDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        [self addSubview:_bottomDivider];

        // 4. 4 Pinned App Buttons
        for (NSInteger i = 0; i < 4; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = i;
            btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
            btn.layer.cornerRadius = 9.0;
            btn.clipsToBounds = YES;
            btn.imageView.contentMode = UIViewContentModeScaleAspectFill;
            [btn addTarget:self action:@selector(handleAppTap:) forControlEvents:UIControlEventTouchUpInside];

            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleAppLongPress:)];
            lp.minimumPressDuration = 0.45;
            [btn addGestureRecognizer:lp];

            [_appButtons addObject:btn];
            [self addSubview:btn];
        }

        // 5. Home Button
        _homeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        _homeButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        _homeButton.layer.cornerRadius = 9.0;
        _homeButton.layer.borderWidth = 1.0;
        _homeButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
        UIImageSymbolConfiguration *hCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightBold];
        [_homeButton setImage:[UIImage systemImageNamed:@"house.fill" withConfiguration:hCfg] forState:UIControlStateNormal];
        _homeButton.tintColor = [UIColor whiteColor];
        [_homeButton addTarget:self action:@selector(handleHomeTap) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *homeLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleHomeLongPress:)];
        homeLP.minimumPressDuration = 0.45;
        [_homeButton addGestureRecognizer:homeLP];
        [self addSubview:_homeButton];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(refreshClockAndThermal)
                                                     name:NSProcessInfoThermalStateDidChangeNotification
                                                   object:nil];

        [self reloadPinnedAppsFromPreferences];
        [self refreshClockAndThermal];

        __weak typeof(self) weakSelf = self;
        _clockTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 repeats:YES block:^(__unused NSTimer *t) {
            [weakSelf refreshClockAndThermal];
        }];
    }
    return self;
}

- (void)dealloc {
    [self stopTimers];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)stopTimers {
    [self.clockTimer invalidate];
    self.clockTimer = nil;
}

- (void)setDockPosition:(CPSDockPosition)dockPosition {
    _dockPosition = dockPosition;
    [self refreshClockAndThermal];
    [self setNeedsLayout];
}

#pragma mark - App Resolution & Icons

static UIImage *CPSDockIconForBundleID(NSString *bid) {
    if (!bid.length) return nil;
    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([[UIImage class] respondsToSelector:iconSel]) {
        return ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(
            [UIImage class], iconSel, bid, 2, [UIScreen mainScreen].scale);
    }
    return nil;
}

- (void)reloadPinnedAppsFromPreferences {
    NSArray<NSString *> *wanted = [[CPSPreferences sharedInstance].dockBundleIDs copy] ?: @[];
    if (self.slots.count > 0 && self.lastLoadedDockBundleIDs && [self.lastLoadedDockBundleIDs isEqualToArray:wanted]) {
        return;
    }
    self.lastLoadedDockBundleIDs = wanted;

    // Index all installed applications once so missing default IDs fall back gracefully to real installed apps
    NSMutableDictionary<NSString *, NSString *> *installedMap = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *orderedInstalled = [NSMutableArray array];
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");
    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length) continue;
        if (CPSSafeInvokeBool(p, @"isPlaceholder", NO) || CPSSafeInvokeBool(p, @"isLaunchProhibited", NO)) continue;
        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = [[bid componentsSeparatedByString:@"."] lastObject] ?: bid;
        installedMap[bid] = name;

        BOOL isAppleStock = [bid hasPrefix:@"com.apple."];
        BOOL allowApple = ([bid isEqualToString:@"com.apple.Maps"] ||
                           [bid isEqualToString:@"com.apple.Music"] ||
                           [bid isEqualToString:@"com.apple.mobilesafari"]);
        if (!isAppleStock || allowApple) {
            [orderedInstalled addObject:bid];
        }
    }

    // Resolve Vietmap LIVE dynamically if default "com.vietmap.live" differs from user's installed Vietmap bundle ID
    NSString *installedVietmap = nil;
    for (NSString *bid in orderedInstalled) {
        if ([bid.lowercaseString containsString:@"vietmap"]) {
            installedVietmap = bid;
            break;
        }
    }

    NSArray<NSString *> *fallbacks = @[
        installedVietmap ?: @"com.google.Maps",
        @"com.google.ios.youtube",
        @"com.google.Maps",
        @"com.waze.iphone",
        @"com.apple.Maps",
        @"com.apple.Music",
        @"com.apple.mobilesafari"
    ];

    NSMutableArray<CPSDockAppSlot *> *resolved = [NSMutableArray arrayWithCapacity:4];
    NSMutableSet<NSString *> *used = [NSMutableSet set];

    for (NSString *rawBid in wanted) {
        if (resolved.count >= 4) break;
        NSString *bid = rawBid;
        if (!installedMap[bid] && [bid.lowercaseString containsString:@"vietmap"] && installedVietmap.length) {
            bid = installedVietmap;
        }
        if (!installedMap[bid] || [used containsObject:bid]) continue;
        [used addObject:bid];
        CPSDockAppSlot *slot = [[CPSDockAppSlot alloc] init];
        slot.bundleID = bid;
        slot.displayName = installedMap[bid];
        slot.iconImage = CPSDockIconForBundleID(bid);
        [resolved addObject:slot];
    }

    for (NSString *fb in fallbacks) {
        if (resolved.count >= 4) break;
        if (!installedMap[fb] || [used containsObject:fb]) continue;
        [used addObject:fb];
        CPSDockAppSlot *slot = [[CPSDockAppSlot alloc] init];
        slot.bundleID = fb;
        slot.displayName = installedMap[fb];
        slot.iconImage = CPSDockIconForBundleID(fb);
        [resolved addObject:slot];
    }

    for (NSString *anyBid in orderedInstalled) {
        if (resolved.count >= 4) break;
        if ([used containsObject:anyBid]) continue;
        [used addObject:anyBid];
        CPSDockAppSlot *slot = [[CPSDockAppSlot alloc] init];
        slot.bundleID = anyBid;
        slot.displayName = installedMap[anyBid];
        slot.iconImage = CPSDockIconForBundleID(anyBid);
        [resolved addObject:slot];
    }

    self.slots = resolved;

    UIImageSymbolConfiguration *phCfg = [UIImageSymbolConfiguration configurationWithPointSize:15.0 weight:UIImageSymbolWeightMedium];
    UIImage *placeholder = [UIImage systemImageNamed:@"plus.app.fill" withConfiguration:phCfg];
    for (NSUInteger i = 0; i < self.appButtons.count; i++) {
        UIButton *btn = self.appButtons[i];
        if (i < self.slots.count) {
            CPSDockAppSlot *slot = self.slots[i];
            btn.hidden = NO;
            [btn setImage:(slot.iconImage ?: placeholder) forState:UIControlStateNormal];
            btn.accessibilityLabel = slot.displayName;
        } else {
            btn.hidden = YES;
        }
    }
    [self applyActiveButtonHighlights];
}

- (void)updateActiveHostedBundleIDs:(NSSet<NSString *> *)activeBundleIDs splitVisible:(BOOL)splitVisible {
    self.activeBundleIDs = activeBundleIDs ?: [NSSet set];
    self.splitVisible = splitVisible;
    [self applyActiveButtonHighlights];
}

- (void)applyActiveButtonHighlights {
    for (NSUInteger i = 0; i < self.appButtons.count; i++) {
        UIButton *btn = self.appButtons[i];
        BOOL active = (i < self.slots.count && [self.activeBundleIDs containsObject:self.slots[i].bundleID]);
        btn.layer.borderWidth = active ? 2.0 : 0.7;
        btn.layer.borderColor = active
            ? [UIColor colorWithRed:0.16 green:0.86 blue:0.60 alpha:1.0].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    }

    self.homeButton.tintColor = self.splitVisible
        ? [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:1.0]
        : [UIColor whiteColor];
    self.homeButton.layer.borderColor = self.splitVisible
        ? [UIColor colorWithRed:0.35 green:0.85 blue:1.0 alpha:0.65].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
}

#pragma mark - Clock, Vietnamese Lunar Calendar & Thermal State

- (void)refreshClockAndThermal {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshClockAndThermal];
        });
        return;
    }

    static NSDateFormatter *sTimeFmt = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sTimeFmt = [[NSDateFormatter alloc] init];
        sTimeFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_GB"]; // strict 24h HH:mm
        sTimeFmt.dateFormat = @"HH:mm";
        sTimeFmt.timeZone = [NSTimeZone localTimeZone];
    });

    NSDate *now = [NSDate date];
    self.timeLabel.text = [sTimeFmt stringFromDate:now];

    NSString *solarStr = nil;
    NSString *lunarStr = nil;
    CPSFormatCurrentSolarAndLunarVN(now, &solarStr, &lunarStr);

    BOOL horizontal = (self.dockPosition == CPSDockPositionTop || self.dockPosition == CPSDockPositionBottom);
    if (horizontal) {
        self.solarDateLabel.text = [NSString stringWithFormat:@"%@ (%@)", solarStr ?: @"", lunarStr ?: @""];
        self.lunarDateLabel.hidden = YES;
    } else {
        self.solarDateLabel.text = solarStr ?: @"";
        self.lunarDateLabel.text = [NSString stringWithFormat:@"(%@)", lunarStr ?: @""];
        self.lunarDateLabel.hidden = NO;
    }

    NSProcessInfoThermalState st = [NSProcessInfo processInfo].thermalState;
    UIColor *tint = nil;
    NSString *sym = nil;
    NSString *txt = nil;

    switch (st) {
        case NSProcessInfoThermalStateNominal:
            tint = [UIColor colorWithRed:0.18 green:0.84 blue:0.48 alpha:1.0];
            sym = @"thermometer.snowflake";
            txt = @"Mát";
            break;
        case NSProcessInfoThermalStateFair:
            tint = [UIColor colorWithRed:0.98 green:0.68 blue:0.15 alpha:1.0];
            sym = @"thermometer.medium";
            txt = @"Ấm";
            break;
        case NSProcessInfoThermalStateSerious:
        case NSProcessInfoThermalStateCritical:
        default:
            tint = [UIColor colorWithRed:0.96 green:0.28 blue:0.28 alpha:1.0];
            sym = @"thermometer.high";
            txt = @"Nóng";
            break;
    }

    UIImageSymbolConfiguration *tCfg = [UIImageSymbolConfiguration configurationWithPointSize:9.5 weight:UIImageSymbolWeightBold];
    UIImage *img = [UIImage systemImageNamed:sym withConfiguration:tCfg]
                ?: [UIImage systemImageNamed:@"thermometer" withConfiguration:tCfg];
    self.thermalIcon.image = img;
    self.thermalIcon.tintColor = tint;
    self.thermalLabel.text = txt;
    self.thermalLabel.textColor = tint;
    self.thermalPill.backgroundColor = [tint colorWithAlphaComponent:0.18];
    self.thermalPill.layer.borderColor = [tint colorWithAlphaComponent:0.60].CGColor;
}

#pragma mark - Adaptive Layout (Vertical Left/Right vs Horizontal Top/Bottom)

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 10.0 || h < 10.0) return;

    self.blurBg.frame = self.bounds;
    BOOL horizontal = (self.dockPosition == CPSDockPositionTop || self.dockPosition == CPSDockPositionBottom);

    if (!horizontal) {
        BOOL compact = (h < 340.0);
        CGFloat y = compact ? 4.0 : 7.0;

        // 1. 24h Clock
        CGFloat timeH = compact ? 15.0 : 18.0;
        self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 12.0 : 14.0) weight:UIFontWeightBold];
        self.timeLabel.frame = CGRectMake(2.0, y, w - 4.0, timeH);
        y += timeH;

        // 2. Solar + Lunar date
        CGFloat solH = compact ? 11.0 : 13.0;
        CGFloat lunH = compact ? 10.0 : 12.0;
        self.solarDateLabel.frame = CGRectMake(2.0, y, w - 4.0, solH);
        y += solH;
        self.lunarDateLabel.hidden = NO;
        self.lunarDateLabel.frame = CGRectMake(2.0, y, w - 4.0, lunH);
        y += lunH + (compact ? 3.0 : 5.0);

        // 3. Thermal indicator pill
        CGFloat thH = compact ? 16.0 : 18.0;
        self.thermalPill.frame = CGRectMake(4.0, y, w - 8.0, thH);
        self.thermalIcon.frame = CGRectMake(3.0, (thH - 11.0) / 2.0, 11.0, 11.0);
        self.thermalLabel.frame = CGRectMake(14.0, 0, MAX(0.0, (w - 8.0) - 16.0), thH);
        y += thH + (compact ? 4.0 : 6.0);

        self.topDivider.frame = CGRectMake(8.0, y, w - 16.0, 0.8);
        y += (compact ? 4.0 : 6.0);

        // 5. Home button at bottom
        CGFloat homeH = compact ? 28.0 : 34.0;
        CGFloat homeY = h - homeH - (compact ? 4.0 : 6.0);
        CGFloat homeW = MIN(w - 10.0, 42.0);
        self.homeButton.frame = CGRectMake((w - homeW) / 2.0, homeY, homeW, homeH);

        CGFloat bDivY = homeY - (compact ? 4.0 : 6.0);
        self.bottomDivider.frame = CGRectMake(8.0, bDivY, w - 16.0, 0.8);

        // 4. 4 Pinned apps stacked vertically
        CGFloat appsAvailH = MAX(40.0, bDivY - y - 4.0);
        CGFloat gap = compact ? 4.0 : 7.0;
        CGFloat maxIcon = MIN(w - 12.0, (appsAvailH - gap * 3.0) / 4.0);
        CGFloat iconSz = MAX(24.0, MIN(maxIcon, 42.0));
        CGFloat totalAppsH = iconSz * 4.0 + gap * 3.0;
        CGFloat startY = y + MAX(0.0, (appsAvailH - totalAppsH) / 2.0);

        for (NSUInteger i = 0; i < self.appButtons.count; i++) {
            UIButton *btn = self.appButtons[i];
            btn.frame = CGRectMake((w - iconSz) / 2.0, startY + i * (iconSz + gap), iconSz, iconSz);
            btn.layer.cornerRadius = round(iconSz * 0.24);
        }
    } else {
        BOOL compact = (w < 460.0);
        CGFloat x = compact ? 6.0 : 10.0;

        // 1 + 2. Clock & Solar/Lunar date stacked cleanly on left
        CGFloat infoW = compact ? 74.0 : 94.0;
        self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:(compact ? 12.5 : 14.0) weight:UIFontWeightBold];
        self.timeLabel.frame = CGRectMake(x, 3.0, infoW, h * 0.48);
        self.solarDateLabel.frame = CGRectMake(x, h * 0.48, infoW, h * 0.44);
        self.lunarDateLabel.hidden = YES;
        x += infoW + 4.0;

        // 3. Thermal pill
        CGFloat thW = compact ? 42.0 : 48.0;
        CGFloat thH = 22.0;
        self.thermalPill.frame = CGRectMake(x, (h - thH) / 2.0, thW, thH);
        self.thermalIcon.frame = CGRectMake(4.0, (thH - 12.0) / 2.0, 12.0, 12.0);
        self.thermalLabel.frame = CGRectMake(16.0, 0, thW - 18.0, thH);
        x += thW + 6.0;

        self.topDivider.frame = CGRectMake(x, 8.0, 0.8, h - 16.0);
        x += 6.0;

        // 5. Home button at right edge
        CGFloat homeW = compact ? 34.0 : 38.0;
        CGFloat homeH = MIN(h - 10.0, 34.0);
        CGFloat homeX = w - homeW - (compact ? 6.0 : 10.0);
        self.homeButton.frame = CGRectMake(homeX, (h - homeH) / 2.0, homeW, homeH);

        CGFloat bDivX = homeX - 6.0;
        self.bottomDivider.frame = CGRectMake(bDivX, 8.0, 0.8, h - 16.0);

        // 4. 4 Pinned apps side by side
        CGFloat appsAvailW = MAX(60.0, bDivX - x - 4.0);
        CGFloat gap = compact ? 6.0 : 10.0;
        CGFloat maxIcon = MIN(h - 10.0, (appsAvailW - gap * 3.0) / 4.0);
        CGFloat iconSz = MAX(24.0, MIN(maxIcon, 38.0));
        CGFloat totalAppsW = iconSz * 4.0 + gap * 3.0;
        CGFloat startX = x + MAX(0.0, (appsAvailW - totalAppsW) / 2.0);

        for (NSUInteger i = 0; i < self.appButtons.count; i++) {
            UIButton *btn = self.appButtons[i];
            btn.frame = CGRectMake(startX + i * (iconSz + gap), (h - iconSz) / 2.0, iconSz, iconSz);
            btn.layer.cornerRadius = round(iconSz * 0.24);
        }
    }
}

#pragma mark - Actions

- (void)handleAppTap:(UIButton *)sender {
    NSUInteger idx = (NSUInteger)sender.tag;
    if (idx >= self.slots.count) return;
    CPSDockAppSlot *slot = self.slots[idx];
    if ([self.delegate respondsToSelector:@selector(dockView:didTapAppBundleID:displayName:)]) {
        [self.delegate dockView:self didTapAppBundleID:slot.bundleID displayName:slot.displayName];
    }
}

- (void)handleAppLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    NSUInteger idx = (NSUInteger)gr.view.tag;
    if (idx >= self.slots.count) return;
    CPSDockAppSlot *slot = self.slots[idx];
    if ([self.delegate respondsToSelector:@selector(dockView:didLongPressAppBundleID:displayName:)]) {
        [self.delegate dockView:self didLongPressAppBundleID:slot.bundleID displayName:slot.displayName];
    }
}

- (void)handleHomeTap {
    if ([self.delegate respondsToSelector:@selector(dockViewDidTapHome:)]) {
        [self.delegate dockViewDidTapHome:self];
    }
}

- (void)handleHomeLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    if ([self.delegate respondsToSelector:@selector(dockViewDidLongPressHome:)]) {
        [self.delegate dockViewDidLongPressHome:self];
    }
}

@end
