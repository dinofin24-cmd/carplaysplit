#import "CPSAppPickerView.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"

@interface CPSAppItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@property (nonatomic, assign) BOOL isNativeCarPlay;
@property (nonatomic, assign) NSInteger priorityRank;
@end

@implementation CPSAppItem
@end

@interface CPSAppPickerCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIView *nativeBadgeBg;
@property (nonatomic, strong) UIImageView *nativeBadgeIcon;
@property (nonatomic, strong) UILabel *nameLabel;
@end

@implementation CPSAppPickerCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        self.contentView.layer.cornerRadius = 12.0;

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.layer.cornerRadius = 11.0;
        _iconView.clipsToBounds = YES;
        [self.contentView addSubview:_iconView];

        _nativeBadgeBg = [[UIView alloc] initWithFrame:CGRectZero];
        _nativeBadgeBg.backgroundColor = [UIColor colorWithRed:0.08 green:0.62 blue:0.44 alpha:0.95];
        _nativeBadgeBg.layer.borderWidth = 1.0;
        _nativeBadgeBg.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
        _nativeBadgeBg.hidden = YES;
        [self.contentView addSubview:_nativeBadgeBg];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:7.0 weight:UIImageSymbolWeightBold];
        _nativeBadgeIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"car.fill" withConfiguration:cfg]];
        _nativeBadgeIcon.tintColor = [UIColor whiteColor];
        _nativeBadgeIcon.contentMode = UIViewContentModeScaleAspectFit;
        [_nativeBadgeBg addSubview:_nativeBadgeIcon];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        _nameLabel.textColor = [UIColor whiteColor];
        _nameLabel.textAlignment = NSTextAlignmentCenter;
        _nameLabel.numberOfLines = 1;
        [self.contentView addSubview:_nameLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat sz = MIN(w - 18.0, 46.0);
    self.iconView.frame = CGRectMake((w - sz) / 2.0, 7.0, sz, sz);
    CGFloat bsz = 14.0;
    self.nativeBadgeBg.frame = CGRectMake(CGRectGetMaxX(self.iconView.frame) - bsz + 2.0,
                                          CGRectGetMaxY(self.iconView.frame) - bsz + 2.0,
                                          bsz, bsz);
    self.nativeBadgeBg.layer.cornerRadius = bsz * 0.5;
    self.nativeBadgeIcon.frame = CGRectInset(self.nativeBadgeBg.bounds, 2.0, 2.0);
    self.nameLabel.frame = CGRectMake(3.0, CGRectGetMaxY(self.iconView.frame) + 4.0, w - 6.0, 16.0);
}

@end

static NSSet<NSString *> *CPSPickerKnownNativeCarPlayBundleIDs(void) {
    static NSSet<NSString *> *sKnown = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sKnown = [NSSet setWithArray:@[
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
            @"vn.com.vng.zalo"
        ]];
    });
    return sKnown;
}

static NSString *CPSPickerFallbackDisplayName(NSString *bid) {
    static NSDictionary<NSString *, NSString *> *sNames = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sNames = @{
            @"com.apple.CarPlaySettings": @"Cài đặt",
            @"com.apple.mobilephone": @"Điện thoại",
            @"com.apple.MobileSMS": @"Tin nhắn",
            @"com.apple.Maps": @"Bản đồ",
            @"com.apple.Music": @"Nhạc",
            @"com.apple.mobilecal": @"Lịch",
            @"com.apple.podcasts": @"Podcasts",
            @"com.apple.iBooks": @"Sách",
            @"com.apple.mobilesafari": @"Safari",
            @"com.google.Maps": @"Google Maps",
            @"com.google.ios.youtube": @"YouTube",
            @"vn.vietmap.live": @"VIETMAP LIVE",
            @"com.vietmap.live": @"VIETMAP LIVE",
            @"com.waze.iphone": @"Waze"
        };
    });
    return sNames[bid] ?: ([[bid componentsSeparatedByString:@"."] lastObject] ?: bid);
}

static UIImage *CPSPickerFallbackIcon(NSString *bid) {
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
    CGSize sz = CGSizeMake(56.0, 56.0);
    UIGraphicsBeginImageContextWithOptions(sz, NO, 2.0);
    [bg setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:12.0] fill];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:24.0 weight:UIImageSymbolWeightSemibold];
    UIImage *glyph = [[UIImage systemImageNamed:sym withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [[UIColor whiteColor] setFill];
    [[UIColor whiteColor] setStroke];
    CGSize gsz = glyph.size;
    [glyph drawInRect:CGRectMake((sz.width - gsz.width) * 0.5, (sz.height - gsz.height) * 0.5, gsz.width, gsz.height)];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static NSInteger CPSPickerPriorityRank(NSString *bid, BOOL isNative) {
    static NSArray<NSString *> *sOrder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sOrder = @[
            @"com.google.Maps",
            @"vn.vietmap.live",
            @"com.vietmap.live",
            @"com.waze.iphone",
            @"com.apple.Maps",
            @"com.google.ios.youtube",
            @"com.zhiliaoapp.musically",
            @"com.ss.iphone.ugc.Ame",
            @"com.apple.mobilesafari",
            @"com.apple.mobilephone",
            @"com.apple.MobileSMS",
            @"com.apple.Music",
            @"com.spotify.client",
            @"vn.com.vng.zingmp3",
            @"vn.com.vng.zalo",
            @"com.apple.mobilecal",
            @"com.apple.CarPlaySettings"
        ];
    });
    NSUInteger idx = [sOrder indexOfObject:bid];
    if (idx != NSNotFound) return (NSInteger)idx;
    return isNative ? 100 : 200;
}

@interface CPSAppPickerView () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) UIVisualEffectView *blurBg;
@property (nonatomic, strong) UISegmentedControl *targetControl;
@property (nonatomic, strong) UIView *modePillView;
@property (nonatomic, strong) UIImageView *modePillIcon;
@property (nonatomic, strong) UILabel *modePillLabel;
@property (nonatomic, strong) UILabel *targetHintLabel;
@property (nonatomic, strong) UIButton *swapBtn;
@property (nonatomic, strong) UIButton *killMapsBtn;
@property (nonatomic, strong) UIButton *exitSplitBtn;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong) UIButton *infoWidgetBtn;
@property (nonatomic, strong) UIButton *musicWidgetBtn;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *flowLayout;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSArray<CPSAppItem *> *apps;
@end

@implementation CPSAppPickerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _selectedTarget = CPSPickerTargetLeft;
        _filterMode = CPSAppPickerFilterUIPhone;
        _allowSwapAction = YES;
        _apps = @[];
        self.clipsToBounds = YES;
        self.layer.cornerRadius = 14.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;

        _blurBg = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        [self addSubview:_blurBg];

        _targetControl = [[UISegmentedControl alloc] initWithItems:@[@"Ô Trái", @"Ô Phải", @"Hybrid", @"1 Màn"]];
        _targetControl.selectedSegmentIndex = 0;
        _targetControl.selectedSegmentTintColor = [UIColor colorWithRed:0.12 green:0.74 blue:0.52 alpha:0.95];
        [_targetControl setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor colorWithWhite:0.90 alpha:1.0],
            NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold]
        } forState:UIControlStateNormal];
        [_targetControl setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor blackColor],
            NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold]
        } forState:UIControlStateSelected];
        [_targetControl addTarget:self action:@selector(targetChanged:) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_targetControl];

        // Focused header badge shown when locked to Native CarPlay or UI Phone pane
        _modePillView = [[UIView alloc] initWithFrame:CGRectZero];
        _modePillView.layer.cornerRadius = 10.0;
        _modePillView.layer.borderWidth = 1.0;
        [self addSubview:_modePillView];

        _modePillIcon = [[UIImageView alloc] initWithFrame:CGRectZero];
        _modePillIcon.contentMode = UIViewContentModeScaleAspectFit;
        [_modePillView addSubview:_modePillIcon];

        _modePillLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _modePillLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
        _modePillLabel.textColor = [UIColor whiteColor];
        [_modePillView addSubview:_modePillLabel];

        _targetHintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _targetHintLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        _targetHintLabel.textColor = [UIColor colorWithRed:0.45 green:0.95 blue:0.78 alpha:1.0];
        [self addSubview:_targetHintLabel];

        _swapBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_swapBtn setTitle:@"Đổi bên" forState:UIControlStateNormal];
        _swapBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        _swapBtn.tintColor = [UIColor systemCyanColor];
        [_swapBtn addTarget:self action:@selector(handleSwap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_swapBtn];

        _killMapsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_killMapsBtn setTitle:@"Tắt Map ẩn" forState:UIControlStateNormal];
        _killMapsBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        _killMapsBtn.tintColor = [UIColor systemYellowColor];
        [_killMapsBtn addTarget:self action:@selector(handleKillMaps) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_killMapsBtn];

        _exitSplitBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_exitSplitBtn setTitle:@"Tắt Split" forState:UIControlStateNormal];
        _exitSplitBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        _exitSplitBtn.tintColor = [UIColor systemOrangeColor];
        [_exitSplitBtn addTarget:self action:@selector(handleExitSplit) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_exitSplitBtn];

        _closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_closeBtn setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
        _closeBtn.tintColor = [UIColor whiteColor];
        [_closeBtn addTarget:self action:@selector(handleClose) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_closeBtn];

        UIImageSymbolConfiguration *wCfg = [UIImageSymbolConfiguration configurationWithPointSize:11.5 weight:UIImageSymbolWeightBold];
        _infoWidgetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_infoWidgetBtn setImage:[UIImage systemImageNamed:@"clock.badge.checkmark.fill" withConfiguration:wCfg] forState:UIControlStateNormal];
        [_infoWidgetBtn setTitle:@" Thẻ Thông Tin (Giờ · Lịch · Thời tiết)" forState:UIControlStateNormal];
        [_infoWidgetBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _infoWidgetBtn.tintColor = [UIColor colorWithRed:0.98 green:0.78 blue:0.24 alpha:1.0];
        _infoWidgetBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _infoWidgetBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
        _infoWidgetBtn.titleLabel.minimumScaleFactor = 0.78;
        _infoWidgetBtn.backgroundColor = [UIColor colorWithRed:0.06 green:0.18 blue:0.38 alpha:0.94];
        _infoWidgetBtn.layer.cornerRadius = 9.0;
        _infoWidgetBtn.layer.borderWidth = 1.0;
        _infoWidgetBtn.layer.borderColor = [UIColor colorWithRed:0.24 green:0.58 blue:0.98 alpha:0.70].CGColor;
        _infoWidgetBtn.hidden = YES;
        [_infoWidgetBtn addTarget:self action:@selector(handleSelectInfoWidget) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_infoWidgetBtn];

        _musicWidgetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_musicWidgetBtn setImage:[UIImage systemImageNamed:@"music.note.list" withConfiguration:wCfg] forState:UIControlStateNormal];
        [_musicWidgetBtn setTitle:@" Thẻ Phát Nhạc (Now Playing)" forState:UIControlStateNormal];
        [_musicWidgetBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _musicWidgetBtn.tintColor = [UIColor colorWithRed:0.32 green:0.80 blue:1.0 alpha:1.0];
        _musicWidgetBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _musicWidgetBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
        _musicWidgetBtn.titleLabel.minimumScaleFactor = 0.78;
        _musicWidgetBtn.backgroundColor = [UIColor colorWithRed:0.06 green:0.18 blue:0.38 alpha:0.94];
        _musicWidgetBtn.layer.cornerRadius = 9.0;
        _musicWidgetBtn.layer.borderWidth = 1.0;
        _musicWidgetBtn.layer.borderColor = [UIColor colorWithRed:0.24 green:0.58 blue:0.98 alpha:0.70].CGColor;
        _musicWidgetBtn.hidden = YES;
        [_musicWidgetBtn addTarget:self action:@selector(handleSelectMusicWidget) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_musicWidgetBtn];

        _flowLayout = [[UICollectionViewFlowLayout alloc] init];
        _flowLayout.itemSize = CGSizeMake(72.0, 74.0);
        _flowLayout.minimumInteritemSpacing = 6.0;
        _flowLayout.minimumLineSpacing = 8.0;
        _flowLayout.sectionInset = UIEdgeInsetsMake(6.0, 8.0, 10.0, 8.0);

        _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_flowLayout];
        _collectionView.backgroundColor = [UIColor clearColor];
        _collectionView.dataSource = self;
        _collectionView.delegate = self;
        [_collectionView registerClass:[CPSAppPickerCell class] forCellWithReuseIdentifier:@"Cell"];
        [self addSubview:_collectionView];

        _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _emptyLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        _emptyLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        _emptyLabel.textAlignment = NSTextAlignmentCenter;
        _emptyLabel.numberOfLines = 2;
        _emptyLabel.hidden = YES;
        [self addSubview:_emptyLabel];

        [self updateTargetHintText];
    }
    return self;
}

- (void)updateTargetHintText {
    BOOL lockedFilter = (self.filterMode != CPSAppPickerFilterAll);
    self.targetControl.hidden = lockedFilter;
    self.modePillView.hidden = !lockedFilter;
    self.swapBtn.hidden = !self.allowSwapAction;

    BOOL isNative = (self.filterMode == CPSAppPickerFilterNativeCarPlay || self.selectedTarget == CPSPickerTargetHybridNative);
    BOOL showWidgets = (self.allowWidgetCards && !isNative && self.selectedTarget != CPSPickerTargetFull);
    self.infoWidgetBtn.hidden = !showWidgets;
    self.musicWidgetBtn.hidden = !showWidgets;

    UIImageSymbolConfiguration *icCfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightBold];

    if (isNative) {
        NSString *sideTxt = self.hybridNativeOnRight ? @"Ô Phải" : @"Ô Trái / Ô Lớn";
        self.modePillView.backgroundColor = [UIColor colorWithRed:0.08 green:0.46 blue:0.34 alpha:0.86];
        self.modePillView.layer.borderColor = [UIColor colorWithRed:0.28 green:0.90 blue:0.68 alpha:0.78].CGColor;
        self.modePillIcon.image = [UIImage systemImageNamed:@"car.fill" withConfiguration:icCfg];
        self.modePillIcon.tintColor = [UIColor colorWithRed:0.48 green:1.0 blue:0.80 alpha:1.0];
        self.modePillLabel.text = [NSString stringWithFormat:@"App CarPlay gốc — %@", sideTxt];
        self.targetHintLabel.text = @"Chỉ hiển thị app CarPlay gốc";
        self.targetHintLabel.textColor = [UIColor colorWithRed:0.42 green:0.96 blue:0.76 alpha:1.0];
    } else {
        NSString *slotTxt = @"UI Phone";
        switch (self.selectedTarget) {
            case CPSPickerTargetLeft:
                slotTxt = @"Ô Trái — App UI Phone hoặc Thẻ";
                break;
            case CPSPickerTargetRight:
                slotTxt = @"Ô Phải — App UI Phone hoặc Thẻ";
                break;
            case CPSPickerTargetHybridRight:
                slotTxt = self.hybridNativeOnRight ? @"Ô Trái — App UI Phone hoặc Thẻ" : @"Ô Phải — App UI Phone hoặc Thẻ";
                break;
            case CPSPickerTargetFull:
                slotTxt = @"App UI Phone — 1 Màn hình";
                break;
            case CPSPickerTargetHybridNative:
                slotTxt = self.hybridNativeOnRight ? @"App CarPlay gốc — Ô Phải" : @"App CarPlay gốc — Ô Trái";
                break;
            case CPSPickerTargetBentoTop:
                slotTxt = @"Bento Ô Trên — App UI Phone hoặc Thẻ";
                break;
            case CPSPickerTargetBentoBottom:
                slotTxt = @"Bento Ô Dưới — App UI Phone hoặc Thẻ";
                break;
        }
        self.modePillView.backgroundColor = [UIColor colorWithRed:0.08 green:0.26 blue:0.48 alpha:0.86];
        self.modePillView.layer.borderColor = [UIColor colorWithRed:0.38 green:0.74 blue:1.0 alpha:0.75].CGColor;
        self.modePillIcon.image = [UIImage systemImageNamed:@"iphone" withConfiguration:icCfg];
        self.modePillIcon.tintColor = [UIColor colorWithRed:0.56 green:0.88 blue:1.0 alpha:1.0];
        self.modePillLabel.text = slotTxt;
        self.targetHintLabel.text = (self.filterMode == CPSAppPickerFilterUIPhone)
            ? @"Chọn thẻ tiện ích hoặc app UI Phone"
            : slotTxt;
        self.targetHintLabel.textColor = [UIColor colorWithRed:0.58 green:0.88 blue:1.0 alpha:1.0];
    }
    [self setNeedsLayout];
}

- (void)setSelectedTarget:(CPSPickerTarget)selectedTarget {
    _selectedTarget = selectedTarget;
    if (selectedTarget <= CPSPickerTargetFull) {
        self.targetControl.selectedSegmentIndex = selectedTarget;
    }
    [self updateTargetHintText];
}

- (void)setFilterMode:(CPSAppPickerFilterMode)filterMode {
    _filterMode = filterMode;
    [self updateTargetHintText];
}

- (void)setHybridNativeOnRight:(BOOL)hybridNativeOnRight {
    _hybridNativeOnRight = hybridNativeOnRight;
    [self updateTargetHintText];
}

- (void)setAllowSwapAction:(BOOL)allowSwapAction {
    _allowSwapAction = allowSwapAction;
    [self updateTargetHintText];
}

- (void)setAllowWidgetCards:(BOOL)allowWidgetCards {
    _allowWidgetCards = allowWidgetCards;
    [self updateTargetHintText];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    self.blurBg.frame = self.bounds;

    CGFloat row1Y = 6.0;
    CGFloat row1H = 28.0;
    self.targetControl.frame = CGRectMake(8.0, row1Y, MAX(120.0, w - 16.0), row1H);
    self.modePillView.frame = CGRectMake(8.0, row1Y, MAX(120.0, w - 16.0), row1H);
    self.modePillIcon.frame = CGRectMake(10.0, (row1H - 16.0) * 0.5, 16.0, 16.0);
    self.modePillLabel.frame = CGRectMake(32.0, 0, MAX(0.0, self.modePillView.bounds.size.width - 42.0), row1H);

    // Row 2: Active target hint + quick actions
    CGFloat row2Y = row1Y + row1H + 4.0;
    CGFloat row2H = 24.0;
    CGFloat rx = w - 6.0;
    self.closeBtn.frame = CGRectMake(rx - 26.0, row2Y, 26.0, row2H);
    rx -= 28.0;
    self.exitSplitBtn.frame = CGRectMake(rx - 54.0, row2Y, 54.0, row2H);
    rx -= 56.0;
    self.killMapsBtn.frame = CGRectMake(rx - 66.0, row2Y, 66.0, row2H);
    rx -= 68.0;
    if (!self.swapBtn.hidden) {
        self.swapBtn.frame = CGRectMake(rx - 50.0, row2Y, 50.0, row2H);
        rx -= 54.0;
    }
    self.targetHintLabel.frame = CGRectMake(10.0, row2Y, MAX(0.0, rx - 10.0), row2H);

    CGFloat listY = row2Y + row2H + 4.0;
    if (!self.infoWidgetBtn.hidden && !self.musicWidgetBtn.hidden) {
        CGFloat wRowH = 28.0;
        CGFloat gap = 6.0;
        CGFloat halfW = floor((w - 16.0 - gap) * 0.5);
        self.infoWidgetBtn.frame = CGRectMake(8.0, listY, halfW, wRowH);
        self.musicWidgetBtn.frame = CGRectMake(8.0 + halfW + gap, listY, halfW, wRowH);
        listY += wRowH + 4.0;
    }
    self.collectionView.frame = CGRectMake(0, listY, w, MAX(0, h - listY));
    self.emptyLabel.frame = CGRectInset(self.collectionView.frame, 18.0, 16.0);

    CGSize desired = (w < 460.0) ? CGSizeMake(68.0, 70.0) : CGSizeMake(76.0, 78.0);
    if (!CGSizeEqualToSize(self.flowLayout.itemSize, desired)) {
        self.flowLayout.itemSize = desired;
        [self.flowLayout invalidateLayout];
    }
}

- (void)reloadInstalledApps {
    CPSPreferences *prefs = [CPSPreferences sharedInstance];
    NSMutableSet<NSString *> *nativeSet = [NSMutableSet setWithSet:CPSPickerKnownNativeCarPlayBundleIDs()];
    if (self.nativeCarPlayBundleIDs.count > 0) {
        [nativeSet unionSet:self.nativeCarPlayBundleIDs];
    } else if (prefs.cachedNativeCarPlayBundleIDs.count > 0) {
        [nativeSet addObjectsFromArray:prefs.cachedNativeCarPlayBundleIDs];
    }

    NSMutableDictionary<NSString *, CPSAppItem *> *byBundle = [NSMutableDictionary dictionary];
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

    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length || [excludedSet containsObject:bid] || [hiddenSet containsObject:bid] || [bid isEqualToString:@"com.carplaysplit.app"]) continue;
        if (CPSSafeInvokeBool(p, @"isPlaceholder", NO) || CPSSafeInvokeBool(p, @"isLaunchProhibited", NO)) continue;
        NSArray *tags = CPSSafeInvoke(p, @"appTags");
        if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) continue;

        BOOL isNative = [nativeSet containsObject:bid];
        if (self.filterMode == CPSAppPickerFilterNativeCarPlay && !isNative) continue;
        if (self.filterMode == CPSAppPickerFilterUIPhone && isNative) continue;

        NSString *type = CPSSafeInvoke(p, @"applicationType") ?: @"User";
        BOOL isAppleStock = [bid hasPrefix:@"com.apple."];
        BOOL allowApple = (isNative ||
                           [bid isEqualToString:@"com.apple.mobilesafari"]);
        if (isAppleStock && !allowApple) continue;
        if (![type isEqualToString:@"User"] && isAppleStock && !allowApple) continue;

        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = CPSPickerFallbackDisplayName(bid);

        UIImage *icon = nil;
        if (hasIconSel) {
            icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 2, scale);
        }
        if (!icon) icon = CPSPickerFallbackIcon(bid);

        CPSAppItem *item = [[CPSAppItem alloc] init];
        item.bundleID = bid;
        item.displayName = name;
        item.iconImage = icon;
        item.isNativeCarPlay = isNative;
        item.priorityRank = CPSPickerPriorityRank(bid, isNative);
        byBundle[bid] = item;
    }

    // Include virtual native CarPlay apps (e.g. CarPlay Settings) when showing Native CarPlay list
    if (self.filterMode == CPSAppPickerFilterNativeCarPlay) {
        NSSet<NSString *> *extraNative = self.nativeCarPlayBundleIDs.count > 0
            ? self.nativeCarPlayBundleIDs
            : [NSSet setWithObject:@"com.apple.CarPlaySettings"];
        for (NSString *nbid in extraNative) {
            if (!nbid.length || byBundle[nbid] || [excludedSet containsObject:nbid] || [hiddenSet containsObject:nbid] || [nbid isEqualToString:@"com.carplaysplit.app"]) continue;
            UIImage *icon = nil;
            if (hasIconSel) {
                icon = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, nbid, 2, scale);
            }
            if (!icon) icon = CPSPickerFallbackIcon(nbid);
            CPSAppItem *item = [[CPSAppItem alloc] init];
            item.bundleID = nbid;
            item.displayName = CPSPickerFallbackDisplayName(nbid);
            item.iconImage = icon;
            item.isNativeCarPlay = YES;
            item.priorityRank = CPSPickerPriorityRank(nbid, YES);
            byBundle[nbid] = item;
        }
    }

    NSMutableArray<CPSAppItem *> *list = [[byBundle allValues] mutableCopy];
    [list sortUsingComparator:^NSComparisonResult(CPSAppItem *a, CPSAppItem *b) {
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

    self.apps = list;
    self.emptyLabel.hidden = (list.count > 0);
    if (list.count == 0) {
        self.emptyLabel.text = (self.filterMode == CPSAppPickerFilterNativeCarPlay)
            ? @"Không có app CarPlay gốc nào đang bật (kiểm tra mục Quản lý ứng dụng trên iPhone)."
            : @"Không có app UI Phone nào đang bật (kiểm tra mục Quản lý ứng dụng trên iPhone).";
    }
    [self.collectionView reloadData];
    CPSLog(@"PICKER", @"Loaded %lu apps (filter=%ld target=%ld hidden=%lu)",
           (unsigned long)list.count, (long)self.filterMode, (long)self.selectedTarget, (unsigned long)hiddenSet.count);
}

- (void)targetChanged:(UISegmentedControl *)sender {
    _selectedTarget = (CPSPickerTarget)sender.selectedSegmentIndex;
    [self updateTargetHintText];
}

- (void)handleSwap {
    if ([self.delegate respondsToSelector:@selector(appPickerDidRequestSwapPanes:)]) {
        [self.delegate appPickerDidRequestSwapPanes:self];
    }
}

- (void)handleKillMaps {
    if ([self.delegate respondsToSelector:@selector(appPickerDidRequestKillBackgroundMaps:)]) {
        [self.delegate appPickerDidRequestKillBackgroundMaps:self];
    }
}

- (void)handleExitSplit {
    if ([self.delegate respondsToSelector:@selector(appPickerDidRequestExitSplit:)]) {
        [self.delegate appPickerDidRequestExitSplit:self];
    }
}

- (void)handleClose {
    if ([self.delegate respondsToSelector:@selector(appPickerDidRequestClose:)]) {
        [self.delegate appPickerDidRequestClose:self];
    }
}

- (void)handleSelectInfoWidget {
    if ([self.delegate respondsToSelector:@selector(appPicker:didSelectWidgetKind:target:)]) {
        [self.delegate appPicker:self didSelectWidgetKind:CPSPresetSlotInfoWidget target:self.selectedTarget];
    }
}

- (void)handleSelectMusicWidget {
    if ([self.delegate respondsToSelector:@selector(appPicker:didSelectWidgetKind:target:)]) {
        [self.delegate appPicker:self didSelectWidgetKind:CPSPresetSlotMusicWidget target:self.selectedTarget];
    }
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.apps.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    CPSAppPickerCell *cell = [cv dequeueReusableCellWithReuseIdentifier:@"Cell" forIndexPath:indexPath];
    CPSAppItem *item = self.apps[(NSUInteger)indexPath.item];
    cell.nameLabel.text = item.displayName;
    cell.iconView.image = item.iconImage ?: [UIImage systemImageNamed:@"app.fill"];
    cell.nativeBadgeBg.hidden = !item.isNativeCarPlay;
    return cell;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    CPSAppItem *item = self.apps[(NSUInteger)indexPath.item];
    if ([self.delegate respondsToSelector:@selector(appPicker:didSelectBundleID:displayName:target:)]) {
        [self.delegate appPicker:self didSelectBundleID:item.bundleID displayName:item.displayName target:self.selectedTarget];
    }
}

@end
