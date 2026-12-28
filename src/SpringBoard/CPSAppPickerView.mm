#import "CPSAppPickerView.h"
#import "CPSPreferences.h"
#import "CPSLogger.h"

@interface CPSAppItem : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImage *iconImage;
@end

@implementation CPSAppItem
@end

@interface CPSAppPickerCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *iconView;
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
    self.nameLabel.frame = CGRectMake(3.0, CGRectGetMaxY(self.iconView.frame) + 4.0, w - 6.0, 16.0);
}

@end

@interface CPSAppPickerView () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (nonatomic, strong) UIVisualEffectView *blurBg;
@property (nonatomic, strong) UISegmentedControl *targetControl;
@property (nonatomic, strong) UILabel *targetHintLabel;
@property (nonatomic, strong) UIButton *swapBtn;
@property (nonatomic, strong) UIButton *killMapsBtn;
@property (nonatomic, strong) UIButton *exitSplitBtn;
@property (nonatomic, strong) UIButton *closeBtn;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *flowLayout;
@property (nonatomic, strong) NSArray<CPSAppItem *> *apps;
@end

@implementation CPSAppPickerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _selectedTarget = CPSPickerTargetLeft;
        _apps = @[];
        self.clipsToBounds = YES;
        self.layer.cornerRadius = 14.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;

        _blurBg = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        [self addSubview:_blurBg];

        _targetControl = [[UISegmentedControl alloc] initWithItems:@[@"Ô Trái", @"Ô Phải", @"Hybrid", @"1 Màn"]];
        _targetControl.selectedSegmentIndex = _selectedTarget;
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

        [self updateTargetHintText];
    }
    return self;
}

- (void)updateTargetHintText {
    switch (self.selectedTarget) {
        case CPSPickerTargetLeft:
            self.targetHintLabel.text = @"Mở vào: Ô Trái";
            break;
        case CPSPickerTargetRight:
            self.targetHintLabel.text = @"Mở vào: Ô Phải";
            break;
        case CPSPickerTargetHybridRight:
            self.targetHintLabel.text = @"Hybrid: CarPlay Trái + Phải";
            break;
        case CPSPickerTargetFull:
            self.targetHintLabel.text = @"Mở 1 Màn hình";
            break;
    }
}

- (void)setSelectedTarget:(CPSPickerTarget)selectedTarget {
    _selectedTarget = selectedTarget;
    self.targetControl.selectedSegmentIndex = selectedTarget;
    [self updateTargetHintText];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    self.blurBg.frame = self.bounds;

    // Row 1: Full-width target mode selector (never truncates even on 384pt Desk Simulator)
    CGFloat row1Y = 6.0;
    CGFloat row1H = 28.0;
    self.targetControl.frame = CGRectMake(8.0, row1Y, MAX(120.0, w - 16.0), row1H);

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
    self.swapBtn.frame = CGRectMake(rx - 50.0, row2Y, 50.0, row2H);
    rx -= 54.0;
    self.targetHintLabel.frame = CGRectMake(10.0, row2Y, MAX(0.0, rx - 10.0), row2H);

    CGFloat listY = row2Y + row2H + 4.0;
    self.collectionView.frame = CGRectMake(0, listY, w, MAX(0, h - listY));

    CGSize desired = (w < 460.0) ? CGSizeMake(68.0, 70.0) : CGSizeMake(76.0, 78.0);
    if (!CGSizeEqualToSize(self.flowLayout.itemSize, desired)) {
        self.flowLayout.itemSize = desired;
        [self.flowLayout invalidateLayout];
    }
}

- (void)reloadInstalledApps {
    NSMutableArray<CPSAppItem *> *list = [NSMutableArray array];
    NSArray<NSString *> *excluded = [CPSPreferences sharedInstance].excludedBundleIDs ?: @[];

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    id ws = CPSSafeInvoke(wsCls, @"defaultWorkspace");
    NSArray *proxies = CPSSafeInvoke(ws, @"allInstalledApplications");

    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    BOOL hasIconSel = [[UIImage class] respondsToSelector:iconSel];
    CGFloat scale = [UIScreen mainScreen].scale;

    for (id p in proxies) {
        NSString *bid = CPSSafeInvoke(p, @"applicationIdentifier");
        if (!bid.length || [excluded containsObject:bid] || [bid isEqualToString:@"com.carplaysplit.app"]) continue;
        if (CPSSafeInvokeBool(p, @"isPlaceholder", NO) || CPSSafeInvokeBool(p, @"isLaunchProhibited", NO)) continue;
        NSArray *tags = CPSSafeInvoke(p, @"appTags");
        if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) continue;

        NSString *type = CPSSafeInvoke(p, @"applicationType") ?: @"User";
        BOOL isAppleStock = [bid hasPrefix:@"com.apple."];
        BOOL allowApple = ([bid isEqualToString:@"com.apple.Maps"] ||
                           [bid isEqualToString:@"com.apple.mobilesafari"] ||
                           [bid isEqualToString:@"com.apple.Music"] ||
                           [bid isEqualToString:@"com.apple.MobileSMS"]);
        if (isAppleStock && !allowApple) continue;
        if (![type isEqualToString:@"User"] && isAppleStock && !allowApple) continue;

        NSString *name = CPSSafeInvoke(p, @"localizedName");
        if (!name.length) name = [[bid componentsSeparatedByString:@"."] lastObject] ?: bid;

        CPSAppItem *item = [[CPSAppItem alloc] init];
        item.bundleID = bid;
        item.displayName = name;
        if (hasIconSel) {
            item.iconImage = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)([UIImage class], iconSel, bid, 2, scale);
        }
        [list addObject:item];
    }

    // Prioritize popular driving & media apps near the top
    [list sortUsingComparator:^NSComparisonResult(CPSAppItem *a, CPSAppItem *b) {
        BOOL aFav = CPSIsNavigationBundleID(a.bundleID) || CPSIsMediaBundleID(a.bundleID);
        BOOL bFav = CPSIsNavigationBundleID(b.bundleID) || CPSIsMediaBundleID(b.bundleID);
        if (aFav != bFav) return aFav ? NSOrderedAscending : NSOrderedDescending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    self.apps = list;
    [self.collectionView reloadData];
    CPSLog(@"PICKER", @"Loaded %lu installed apps into CarPlaySplit picker", (unsigned long)list.count);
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

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.apps.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    CPSAppPickerCell *cell = [cv dequeueReusableCellWithReuseIdentifier:@"Cell" forIndexPath:indexPath];
    CPSAppItem *item = self.apps[(NSUInteger)indexPath.item];
    cell.nameLabel.text = item.displayName;
    cell.iconView.image = item.iconImage ?: [UIImage systemImageNamed:@"app.fill"];
    return cell;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    CPSAppItem *item = self.apps[(NSUInteger)indexPath.item];
    if ([self.delegate respondsToSelector:@selector(appPicker:didSelectBundleID:displayName:target:)]) {
        [self.delegate appPicker:self didSelectBundleID:item.bundleID displayName:item.displayName target:self.selectedTarget];
    }
}

@end
