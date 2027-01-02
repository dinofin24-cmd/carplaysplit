#import "CPSUnifiedHomeView.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"

static const NSUInteger kCPSHomeCols = 4;
static const NSUInteger kCPSHomeRows = 2;
static const NSUInteger kCPSHomePerPage = kCPSHomeCols * kCPSHomeRows; // 8 apps per page

@interface CPSHomeAppEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@property (nonatomic, assign) BOOL isNativeCarPlay;
@property (nonatomic, assign) NSInteger priorityRank;
@end

@implementation CPSHomeAppEntry
@end

@interface CPSHomeAppTileControl : UIControl
@property (nonatomic, strong) CPSHomeAppEntry *entry;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIView *nativeBadgeBg;
@property (nonatomic, strong) UIImageView *nativeBadgeIcon;
@property (nonatomic, strong) UILabel *titleLabel;
@end

@implementation CPSHomeAppTileControl

- (instancetype)initWithEntry:(CPSHomeAppEntry *)entry {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _entry = entry;
        self.backgroundColor = [UIColor clearColor];

        _iconView = [[UIImageView alloc] initWithImage:entry.iconImage];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds = YES;
        _iconView.userInteractionEnabled = NO;
        _iconView.backgroundColor = [UIColor colorWithWhite:0.14 alpha:0.95];
        [self addSubview:_iconView];

        if (entry.isNativeCarPlay) {
            _nativeBadgeBg = [[UIView alloc] initWithFrame:CGRectZero];
            _nativeBadgeBg.backgroundColor = [UIColor colorWithRed:0.08 green:0.58 blue:0.42 alpha:0.94];
            _nativeBadgeBg.layer.borderWidth = 1.0;
            _nativeBadgeBg.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
            _nativeBadgeBg.userInteractionEnabled = NO;
            [self addSubview:_nativeBadgeBg];

            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:7.5 weight:UIImageSymbolWeightBold];
            _nativeBadgeIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"car.fill" withConfiguration:cfg]];
            _nativeBadgeIcon.tintColor = [UIColor whiteColor];
            _nativeBadgeIcon.contentMode = UIViewContentModeScaleAspectFit;
            _nativeBadgeIcon.userInteractionEnabled = NO;
            [_nativeBadgeBg addSubview:_nativeBadgeIcon];
        }

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = entry.displayName ?: @"";
        _titleLabel.textColor = [UIColor colorWithWhite:0.96 alpha:1.0];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.10 animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.80 : 1.0;
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 24.0 || h < 24.0) return;

    CGFloat labelH = (h < 82.0) ? 15.0 : 18.0;
    CGFloat gap = (h < 82.0) ? 3.0 : 5.0;
    CGFloat maxIconH = MAX(28.0, h - labelH - gap - 6.0);
    CGFloat maxIconW = MAX(28.0, w - 16.0);
    CGFloat iconSz = floor(MIN(MIN(maxIconW, maxIconH), 68.0));
    CGFloat totalH = iconSz + gap + labelH;
    CGFloat topY = floor((h - totalH) * 0.5);

    self.iconView.frame = CGRectMake(floor((w - iconSz) * 0.5), topY, iconSz, iconSz);
    self.iconView.layer.cornerRadius = round(iconSz * 0.225);

    if (self.nativeBadgeBg) {
        CGFloat bsz = MIN(MAX(round(iconSz * 0.27), 13.0), 18.0);
        self.nativeBadgeBg.frame = CGRectMake(CGRectGetMaxX(self.iconView.frame) - bsz + 2.0,
                                              CGRectGetMaxY(self.iconView.frame) - bsz + 2.0,
                                              bsz, bsz);
        self.nativeBadgeBg.layer.cornerRadius = bsz * 0.5;
        self.nativeBadgeIcon.frame = CGRectInset(self.nativeBadgeBg.bounds, 2.5, 2.5);
    }

    CGFloat fontSz = (iconSz < 44.0) ? 10.5 : ((iconSz < 56.0) ? 11.5 : 12.5);
    self.titleLabel.font = [UIFont systemFontOfSize:fontSz weight:UIFontWeightSemibold];
    self.titleLabel.frame = CGRectMake(3.0, CGRectGetMaxY(self.iconView.frame) + gap, w - 6.0, labelH);
}

@end

@interface CPSUnifiedHomeView () <UIScrollViewDelegate>
@property (nonatomic, strong) UIVisualEffectView *bgBlur;
@property (nonatomic, strong) UIView *bgTint;
@property (nonatomic, strong) UIScrollView *pagerScrollView;
@property (nonatomic, strong) UIPageControl *pageControl;
@property (nonatomic, strong) NSMutableArray<UIView *> *pageViews;
@property (nonatomic, strong) NSArray<CPSHomeAppEntry *> *entries;

// Long-press quick-action menu (choose CarPlay native vs Split Left/Right/1-Screen)
@property (nonatomic, strong) UIControl *actionBackdrop;
@property (nonatomic, strong) UIView *actionCard;
@property (nonatomic, strong) UIVisualEffectView *actionBlur;
@property (nonatomic, strong) UILabel *actionTitleLabel;
@property (nonatomic, strong) NSMutableArray<UIButton *> *actionButtons;
@property (nonatomic, strong) CPSHomeAppEntry *actionEntry;
@property (nonatomic, assign) NSInteger savedPageIndex;
@end

@implementation CPSUnifiedHomeView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _entries = @[];
        _pageViews = [NSMutableArray array];
        _actionButtons = [NSMutableArray array];
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.07 alpha:1.0];

        _bgBlur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        _bgBlur.userInteractionEnabled = NO;
        [self addSubview:_bgBlur];

        _bgTint = [[UIView alloc] initWithFrame:CGRectZero];
        _bgTint.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.11 alpha:0.62];
        _bgTint.userInteractionEnabled = NO;
        [self addSubview:_bgTint];

        _pagerScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _pagerScrollView.pagingEnabled = YES;
        _pagerScrollView.showsHorizontalScrollIndicator = NO;
        _pagerScrollView.showsVerticalScrollIndicator = NO;
        _pagerScrollView.bounces = YES;
        _pagerScrollView.alwaysBounceHorizontal = YES;
        _pagerScrollView.alwaysBounceVertical = NO;
        _pagerScrollView.delegate = self;
        _pagerScrollView.backgroundColor = [UIColor clearColor];
        [self addSubview:_pagerScrollView];

        _pageControl = [[UIPageControl alloc] initWithFrame:CGRectZero];
        _pageControl.hidesForSinglePage = YES;
        _pageControl.currentPageIndicatorTintColor = [UIColor whiteColor];
        _pageControl.pageIndicatorTintColor = [UIColor colorWithWhite:1.0 alpha:0.32];
        [_pageControl addTarget:self action:@selector(handlePageControlChanged:) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_pageControl];

        _actionBackdrop = [[UIControl alloc] initWithFrame:CGRectZero];
        _actionBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];
        _actionBackdrop.hidden = YES;
        [_actionBackdrop addTarget:self action:@selector(dismissActionMenu) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_actionBackdrop];

        _actionCard = [[UIView alloc] initWithFrame:CGRectZero];
        _actionCard.clipsToBounds = YES;
        _actionCard.layer.cornerRadius = 16.0;
        _actionCard.layer.borderWidth = 1.0;
        _actionCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        _actionCard.hidden = YES;
        [self addSubview:_actionCard];

        _actionBlur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
        _actionBlur.userInteractionEnabled = NO;
        [_actionCard addSubview:_actionBlur];

        _actionTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _actionTitleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
        _actionTitleLabel.textColor = [UIColor whiteColor];
        _actionTitleLabel.textAlignment = NSTextAlignmentCenter;
        [_actionCard addSubview:_actionTitleLabel];
    }
    return self;
}

#pragma mark - Unified App Discovery (Native CarPlay + Tweak UI-Phone)

static NSSet<NSString *> *CPSDefaultKnownNativeCarPlayBundleIDs(void) {
    static NSSet<NSString *> *sSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sSet = [NSSet setWithArray:@[
            @"vn.vietmap.live",
            @"com.vietmap.live",
            @"com.google.Maps",
            @"com.waze.iphone",
            @"com.apple.Maps",
            @"com.apple.mobilephone",
            @"com.apple.MobileSMS",
            @"com.apple.Music",
            @"com.apple.mobilecal",
            @"com.apple.podcasts",
            @"com.apple.iBooks",
            @"com.apple.CarPlaySettings",
            @"com.spotify.client",
            @"vn.com.vng.zingmp3",
            @"vn.com.vng.zalo",
            @"com.nhaccuatui.nct"
        ]];
    });
    return sSet;
}

static NSString *CPSFallbackDisplayNameForBundleID(NSString *bid) {
    static NSDictionary<NSString *, NSString *> *sNames = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sNames = @{
            @"com.apple.mobilephone": @"Điện thoại",
            @"com.apple.MobileSMS": @"Tin nhắn",
            @"com.apple.Maps": @"Bản đồ",
            @"com.apple.Music": @"Nhạc",
            @"com.apple.mobilecal": @"Lịch",
            @"com.apple.podcasts": @"Podcast",
            @"com.apple.iBooks": @"Sách",
            @"com.apple.CarPlaySettings": @"Cài đặt",
            @"com.apple.mobilesafari": @"Safari",
            @"vn.vietmap.live": @"VietMap LIVE",
            @"com.google.Maps": @"Google Maps",
            @"com.google.ios.youtube": @"YouTube",
            @"com.waze.iphone": @"Waze"
        };
    });
    return sNames[bid] ?: ([[bid componentsSeparatedByString:@"."] lastObject] ?: bid);
}

static UIImage *CPSFallbackSymbolIconForBundleID(NSString *bid) {
    NSString *sym = @"app.fill";
    UIColor *bg = [UIColor colorWithRed:0.18 green:0.24 blue:0.36 alpha:1.0];
    if ([bid isEqualToString:@"com.apple.CarPlaySettings"] || [bid isEqualToString:@"com.apple.Preferences"]) {
        sym = @"gearshape.fill";
        bg = [UIColor colorWithWhite:0.34 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.mobilephone"]) {
        sym = @"phone.fill";
        bg = [UIColor colorWithRed:0.16 green:0.78 blue:0.35 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.MobileSMS"]) {
        sym = @"message.fill";
        bg = [UIColor colorWithRed:0.16 green:0.78 blue:0.35 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.Maps"]) {
        sym = @"map.fill";
        bg = [UIColor colorWithRed:0.15 green:0.55 blue:0.95 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.Music"]) {
        sym = @"music.note";
        bg = [UIColor colorWithRed:0.95 green:0.20 blue:0.34 alpha:1.0];
    } else if ([bid isEqualToString:@"com.apple.mobilecal"]) {
        sym = @"calendar";
        bg = [UIColor colorWithRed:0.90 green:0.26 blue:0.24 alpha:1.0];
    }

    CGSize sz = CGSizeMake(64.0, 64.0);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 2.0);
    [bg setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:14.0] fill];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:28.0 weight:UIImageSymbolWeightSemibold];
    UIImage *glyph = [[UIImage systemImageNamed:sym withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [[UIColor whiteColor] setFill];
    [[UIColor whiteColor] setStroke];
    CGSize gsz = glyph.size;
    [glyph drawInRect:CGRectMake((sz.width - gsz.width) * 0.5, (sz.height - gsz.height) * 0.5, gsz.width, gsz.height)];
    UIImage *outImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return outImg;
}

static NSInteger CPSHomePriorityRankForBundleID(NSString *bid, BOOL isNative) {
    static NSArray<NSString *> *sOrder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sOrder = @[
            @"vn.vietmap.live",
            @"com.vietmap.live",
            @"com.google.Maps",
            @"com.google.ios.youtube",
            @"com.waze.iphone",
            @"com.apple.Maps",
            @"com.apple.mobilephone",
            @"com.apple.MobileSMS",
            @"com.apple.Music",
            @"com.zhiliaoapp.musically",
            @"com.ss.iphone.ugc.Ame",
            @"com.apple.mobilesafari",
            @"vn.com.vng.zalo",
            @"com.spotify.client",
            @"vn.com.vng.zingmp3",
            @"com.apple.mobilecal",
            @"com.apple.CarPlaySettings"
        ];
    });
    NSUInteger idx = [sOrder indexOfObject:bid];
    if (idx != NSNotFound) return (NSInteger)idx;
    return isNative ? 100 : 200;
}

- (void)reloadAppsWithNativeBundleIDs:(NSSet<NSString *> *)nativeBundleIDs {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    NSMutableSet<NSString *> *nativeSet = [NSMutableSet setWithSet:CPSDefaultKnownNativeCarPlayBundleIDs()];
    if (nativeBundleIDs.count > 0) {
        [nativeSet unionSet:nativeBundleIDs];
    } else if (prefs.cachedNativeCarPlayBundleIDs.count > 0) {
        [nativeSet addObjectsFromArray:prefs.cachedNativeCarPlayBundleIDs];
    }

    NSSet<NSString *> *excludedSet = [NSSet setWithArray:prefs.excludedBundleIDs ?: @[]];
    NSSet<NSString *> *hiddenSet = [NSSet setWithArray:prefs.carPlayHiddenBundleIDs ?: @[]];
    NSArray<NSString *> *savedOrder = prefs.carPlayAppOrderBundleIDs ?: @[];
    NSMutableDictionary<NSString *, NSNumber *> *orderMap = [NSMutableDictionary dictionaryWithCapacity:savedOrder.count];
    for (NSUInteger i = 0; i < savedOrder.count; i++) {
        orderMap[savedOrder[i]] = @(i);
    }

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    BOOL hasIconSel = [[UIImage class] respondsToSelector:iconSel];
    CGFloat scale = [UIScreen mainScreen].scale;

    NSMutableDictionary<NSString *, CPSHomeAppEntry *> *byBundle = [NSMutableDictionary dictionary];

    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length || [excludedSet containsObject:bid] || [hiddenSet containsObject:bid] || [bid isEqualToString:@"com.carplaysplit.app"]) continue;
        if (CPSSafeInvokeBool(p, @"isPlaceholder", NO) || CPSSafeInvokeBool(p, @"isLaunchProhibited", NO)) continue;
        NSArray *tags = CPSSafeInvoke(p, @"appTags");
        if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) continue;

        BOOL isNative = [nativeSet containsObject:bid];
        BOOL isAppleStock = [bid hasPrefix:@"com.apple."];
        BOOL allowApple = (isNative ||
                           [bid isEqualToString:@"com.apple.Maps"] ||
                           [bid isEqualToString:@"com.apple.mobilesafari"] ||
                           [bid isEqualToString:@"com.apple.Music"] ||
                           [bid isEqualToString:@"com.apple.MobileSMS"] ||
                           [bid isEqualToString:@"com.apple.mobilephone"] ||
                           [bid isEqualToString:@"com.apple.mobilecal"]);
        if (isAppleStock && !allowApple) continue;

        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = CPSFallbackDisplayNameForBundleID(bid);

        UIImage *icon = nil;
        if (hasIconSel) {
            icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 2, scale);
        }
        if (!icon) icon = CPSFallbackSymbolIconForBundleID(bid);

        CPSHomeAppEntry *entry = [[CPSHomeAppEntry alloc] init];
        entry.bundleID = bid;
        entry.displayName = name;
        entry.iconImage = icon;
        entry.isNativeCarPlay = isNative;
        entry.priorityRank = CPSHomePriorityRankForBundleID(bid, isNative);
        byBundle[bid] = entry;
    }

    // Include any native CarPlay-only stock apps reported by CarPlayApp (e.g. com.apple.CarPlaySettings) not in LS proxies
    for (NSString *nbid in nativeBundleIDs) {
        if (!nbid.length || byBundle[nbid] || [excludedSet containsObject:nbid] || [hiddenSet containsObject:nbid]) continue;
        UIImage *icon = nil;
        if (hasIconSel) {
            icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, nbid, 2, scale);
        }
        if (!icon) icon = CPSFallbackSymbolIconForBundleID(nbid);
        CPSHomeAppEntry *entry = [[CPSHomeAppEntry alloc] init];
        entry.bundleID = nbid;
        entry.displayName = CPSFallbackDisplayNameForBundleID(nbid);
        entry.iconImage = icon;
        entry.isNativeCarPlay = YES;
        entry.priorityRank = CPSHomePriorityRankForBundleID(nbid, YES);
        byBundle[nbid] = entry;
    }

    NSMutableArray<CPSHomeAppEntry *> *sorted = [[byBundle allValues] mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(CPSHomeAppEntry *a, CPSHomeAppEntry *b) {
        NSNumber *oa = orderMap[a.bundleID];
        NSNumber *ob = orderMap[b.bundleID];
        if (oa && ob && oa.unsignedIntegerValue != ob.unsignedIntegerValue) {
            return (oa.unsignedIntegerValue < ob.unsignedIntegerValue) ? NSOrderedAscending : NSOrderedDescending;
        }
        if (oa && !ob) return NSOrderedAscending;
        if (!oa && ob) return NSOrderedDescending;
        if (a.priorityRank != b.priorityRank) {
            return (a.priorityRank < b.priorityRank) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    self.entries = sorted;
    [self rebuildPages];
    CPSLog(@"HOME", @"Unified Home loaded %lu apps (%lu pages, 2x4 grid, hidden=%lu)",
           (unsigned long)sorted.count, (unsigned long)self.pageViews.count, (unsigned long)hiddenSet.count);
}

- (void)rebuildPages {
    for (UIView *pv in self.pageViews) {
        [pv removeFromSuperview];
    }
    [self.pageViews removeAllObjects];

    NSUInteger count = self.entries.count;
    NSUInteger pageCount = (count == 0) ? 1 : ((count + kCPSHomePerPage - 1) / kCPSHomePerPage);

    for (NSUInteger p = 0; p < pageCount; p++) {
        UIView *pageView = [[UIView alloc] initWithFrame:CGRectZero];
        pageView.backgroundColor = [UIColor clearColor];

        if (count == 0) {
            UILabel *emptyLbl = [[UILabel alloc] initWithFrame:CGRectInset(pageView.bounds, 24.0, 16.0)];
            emptyLbl.tag = 999;
            emptyLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            emptyLbl.numberOfLines = 0;
            emptyLbl.textAlignment = NSTextAlignmentCenter;
            emptyLbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
            emptyLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
            emptyLbl.text = @"Bạn đang ẩn tất cả ứng dụng.\nMở CarPlaySplit trên iPhone → Màn hình → Quản lý ứng dụng trên CarPlay để bật lại.";
            [pageView addSubview:emptyLbl];
        } else {
            NSUInteger start = p * kCPSHomePerPage;
            NSUInteger end = MIN(count, start + kCPSHomePerPage);
            for (NSUInteger idx = start; idx < end; idx++) {
                CPSHomeAppEntry *entry = self.entries[idx];
                CPSHomeAppTileControl *tile = [[CPSHomeAppTileControl alloc] initWithEntry:entry];
                tile.tag = (NSInteger)(idx - start); // 0..7 slot index within page
                [tile addTarget:self action:@selector(handleTileTap:) forControlEvents:UIControlEventTouchUpInside];

                UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTileLongPress:)];
                lp.minimumPressDuration = 0.42;
                [tile addGestureRecognizer:lp];
                [pageView addSubview:tile];
            }
        }

        [self.pagerScrollView addSubview:pageView];
        [self.pageViews addObject:pageView];
    }

    self.pageControl.numberOfPages = (NSInteger)pageCount;
    if (self.savedPageIndex >= (NSInteger)pageCount) {
        self.savedPageIndex = MAX(0, (NSInteger)pageCount - 1);
    }
    self.pageControl.currentPage = self.savedPageIndex;
    [self setNeedsLayout];
    [self layoutIfNeeded];
}

#pragma mark - Layout (Exact 2 Rows x 4 Columns Per Page)

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (b.size.width < 60.0 || b.size.height < 60.0) return;

    self.bgBlur.frame = b;
    self.bgTint.frame = b;

    // Reserve subtle breathing room for top-center "Bố cục" button and bottom page dots
    CGFloat topPad = (b.size.height < 320.0) ? 26.0 : 34.0;
    CGFloat botPad = (self.pageViews.count > 1) ? 24.0 : 10.0;
    CGFloat sidePad = (b.size.width < 520.0) ? 10.0 : 18.0;

    CGRect pagerF = CGRectMake(0.0, topPad, b.size.width, MAX(80.0, b.size.height - topPad - botPad));
    self.pagerScrollView.frame = pagerF;

    NSUInteger pageCount = MAX((NSUInteger)1, self.pageViews.count);
    self.pagerScrollView.contentSize = CGSizeMake(pagerF.size.width * (CGFloat)pageCount, pagerF.size.height);

    CGFloat gridW = MAX(120.0, pagerF.size.width - sidePad * 2.0);
    CGFloat gridH = pagerF.size.height;
    CGFloat colW = floor(gridW / (CGFloat)kCPSHomeCols);
    CGFloat rowH = floor(gridH / (CGFloat)kCPSHomeRows);
    CGFloat gridStartX = floor((pagerF.size.width - colW * (CGFloat)kCPSHomeCols) * 0.5);
    CGFloat gridStartY = floor((pagerF.size.height - rowH * (CGFloat)kCPSHomeRows) * 0.5);

    for (NSUInteger p = 0; p < self.pageViews.count; p++) {
        UIView *pv = self.pageViews[p];
        pv.frame = CGRectMake(pagerF.size.width * (CGFloat)p, 0.0, pagerF.size.width, pagerF.size.height);
        for (UIView *sub in pv.subviews) {
            if (sub.tag == 999) {
                sub.frame = CGRectInset(pv.bounds, 24.0, 16.0);
                continue;
            }
            NSInteger slot = sub.tag;
            if (slot < 0 || slot >= (NSInteger)kCPSHomePerPage) continue;
            NSInteger row = slot / (NSInteger)kCPSHomeCols;
            NSInteger col = slot % (NSInteger)kCPSHomeCols;
            sub.frame = CGRectMake(gridStartX + colW * (CGFloat)col,
                                   gridStartY + rowH * (CGFloat)row,
                                   colW, rowH);
        }
    }

    if (self.savedPageIndex >= 0 && self.savedPageIndex < (NSInteger)pageCount) {
        CGFloat targetX = pagerF.size.width * (CGFloat)self.savedPageIndex;
        if (!self.pagerScrollView.isDragging && !self.pagerScrollView.isDecelerating &&
            fabs(self.pagerScrollView.contentOffset.x - targetX) > 1.0) {
            self.pagerScrollView.contentOffset = CGPointMake(targetX, 0.0);
        }
    }

    self.pageControl.frame = CGRectMake(0.0, b.size.height - botPad, b.size.width, botPad);

    self.actionBackdrop.frame = b;
    if (!self.actionCard.hidden) {
        [self layoutActionCardForBounds:b];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self syncPageControlFromScrollView:scrollView];
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    [self syncPageControlFromScrollView:scrollView];
}

- (void)syncPageControlFromScrollView:(UIScrollView *)scrollView {
    CGFloat w = MAX(scrollView.bounds.size.width, 1.0);
    NSInteger page = (NSInteger)llround(scrollView.contentOffset.x / w);
    page = MIN(MAX(page, 0), MAX(0, (NSInteger)self.pageViews.count - 1));
    self.savedPageIndex = page;
    self.pageControl.currentPage = page;
}

- (void)handlePageControlChanged:(UIPageControl *)sender {
    NSInteger page = MIN(MAX(sender.currentPage, 0), MAX(0, (NSInteger)self.pageViews.count - 1));
    self.savedPageIndex = page;
    CGFloat x = self.pagerScrollView.bounds.size.width * (CGFloat)page;
    [self.pagerScrollView setContentOffset:CGPointMake(x, 0.0) animated:YES];
}

#pragma mark - Tap & Long-Press Actions

- (void)handleTileTap:(CPSHomeAppTileControl *)sender {
    CPSHomeAppEntry *entry = sender.entry;
    if (!entry || !entry.bundleID.length) return;
    [self dismissActionMenu];
    [self.delegate unifiedHomeView:self
             didTapAppWithBundleID:entry.bundleID
                       displayName:entry.displayName
                   isNativeCarPlay:entry.isNativeCarPlay];
}

- (void)handleTileLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    CPSHomeAppTileControl *tile = (CPSHomeAppTileControl *)gr.view;
    if (![tile isKindOfClass:[CPSHomeAppTileControl class]] || !tile.entry) return;
    [self presentActionMenuForEntry:tile.entry];
}

- (void)presentActionMenuForEntry:(CPSHomeAppEntry *)entry {
    self.actionEntry = entry;
    for (UIButton *b in self.actionButtons) {
        [b removeFromSuperview];
    }
    [self.actionButtons removeAllObjects];

    self.actionTitleLabel.text = [NSString stringWithFormat:@"Mở %@ ở đâu?", entry.displayName ?: entry.bundleID];

    // Strict Native CarPlay vs UI Phone separation
    NSMutableArray<NSDictionary *> *specs = [NSMutableArray array];
    if (entry.isNativeCarPlay) {
        [specs addObject:@{@"title": @"CarPlay gốc", @"tag": @(100), @"bg": [UIColor colorWithRed:0.10 green:0.68 blue:0.46 alpha:0.95]}];
        [specs addObject:@{@"title": @"Hybrid (CarPlay)", @"tag": @(CPSPickerTargetHybridNative), @"bg": [UIColor colorWithRed:0.10 green:0.48 blue:0.64 alpha:0.92]}];
    } else {
        [specs addObject:@{@"title": @"Ô Trái", @"tag": @(CPSPickerTargetLeft), @"bg": [UIColor colorWithWhite:1.0 alpha:0.14]}];
        [specs addObject:@{@"title": @"Ô Phải", @"tag": @(CPSPickerTargetRight), @"bg": [UIColor colorWithWhite:1.0 alpha:0.14]}];
        [specs addObject:@{@"title": @"Hybrid", @"tag": @(CPSPickerTargetHybridRight), @"bg": [UIColor colorWithRed:0.10 green:0.62 blue:0.46 alpha:0.90]}];
        [specs addObject:@{@"title": @"1 Màn", @"tag": @(CPSPickerTargetFull), @"bg": [UIColor colorWithRed:0.16 green:0.52 blue:0.95 alpha:0.90]}];
    }

    for (NSDictionary *sp in specs) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = [sp[@"tag"] integerValue];
        [btn setTitle:sp[@"title"] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
        btn.backgroundColor = sp[@"bg"];
        btn.layer.cornerRadius = 10.0;
        btn.clipsToBounds = YES;
        [btn addTarget:self action:@selector(handleActionButtonTap:) forControlEvents:UIControlEventTouchUpInside];
        [self.actionCard addSubview:btn];
        [self.actionButtons addObject:btn];
    }

    self.actionBackdrop.hidden = NO;
    self.actionCard.hidden = NO;
    [self bringSubviewToFront:self.actionBackdrop];
    [self bringSubviewToFront:self.actionCard];
    [self layoutActionCardForBounds:self.bounds];
}

- (void)layoutActionCardForBounds:(CGRect)b {
    NSUInteger n = self.actionButtons.count;
    if (n == 0) return;
    CGFloat cardW = MIN(b.size.width - 24.0, (n >= 5) ? 450.0 : 370.0);
    CGFloat cardH = 88.0;
    self.actionCard.frame = CGRectMake(floor((b.size.width - cardW) * 0.5),
                                       floor((b.size.height - cardH) * 0.5),
                                       cardW, cardH);
    self.actionBlur.frame = self.actionCard.bounds;
    self.actionTitleLabel.frame = CGRectMake(12.0, 10.0, cardW - 24.0, 20.0);

    CGFloat pad = 10.0;
    CGFloat gap = 6.0;
    CGFloat btnW = floor((cardW - pad * 2.0 - gap * (CGFloat)(n - 1)) / (CGFloat)n);
    CGFloat btnY = 38.0;
    CGFloat btnH = 38.0;
    for (NSUInteger i = 0; i < n; i++) {
        self.actionButtons[i].frame = CGRectMake(pad + (btnW + gap) * (CGFloat)i, btnY, btnW, btnH);
    }
}

- (void)handleActionButtonTap:(UIButton *)sender {
    CPSHomeAppEntry *entry = self.actionEntry;
    NSInteger tag = sender.tag;
    [self dismissActionMenu];
    if (!entry || !entry.bundleID.length) return;

    BOOL launchNative = (tag == 100);
    CPSPickerTarget target = launchNative ? CPSPickerTargetFull : (CPSPickerTarget)tag;
    [self.delegate unifiedHomeView:self
        didChooseTargetForBundleID:entry.bundleID
                       displayName:entry.displayName
                            target:target
                      launchNative:launchNative];
}

- (void)dismissActionMenu {
    self.actionBackdrop.hidden = YES;
    self.actionCard.hidden = YES;
    self.actionEntry = nil;
}

@end
